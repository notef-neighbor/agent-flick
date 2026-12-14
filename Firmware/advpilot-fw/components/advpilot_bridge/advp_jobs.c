#include "advp.h"

#include <stdio.h>
#include <string.h>

#include "cJSON.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"

#include "noise_control.h"

/* 20 s: long enough to read the prompt and reach for Enter, short enough that a forgotten one never fires later. */
#define CONFIRM_US (20LL * 1000 * 1000)
/* 30 s for the app to appear (iOS reconnects a bonded phone in a few seconds). */
#define QUEUED_US (30LL * 1000 * 1000)
/* 180 s: the longest plan (16 steps, each checked on screen) stayed under two minutes on the device. */
#define RUN_US (180LL * 1000 * 1000)
/* 6 per minute: a person talking cannot ask faster; a loop on Muse's side is cut off. */
#define RATE_WINDOW_US (60LL * 1000 * 1000)
#define RATE_MAX 6
#define HISTORY 4

typedef struct {
    char id[ADVP_JOB_ID_MAX];
    advp_job_state_t state;
    int64_t created_us, changed_us;
} record_t;

static struct {
    record_t now;                       /* the one job that may be under way */
    char plan[ADVP_PLAN_MAX_BYTES + 1];
    advp_plan_info_t info;
    record_t done[HISTORY];
    unsigned done_next;
    int64_t submits[RATE_MAX];
    struct {
        bool waiting;
        uint64_t generation;
        char request_id[48];
        char id[ADVP_JOB_ID_MAX];
        int64_t deadline_us;
    } waiter;
} s;

static StaticSemaphore_t s_lock_storage;
static SemaphoreHandle_t s_lock;

static void lock(void)
{
    if (!s_lock) s_lock = xSemaphoreCreateMutexStatic(&s_lock_storage);
    xSemaphoreTake(s_lock, portMAX_DELAY);
}

static void unlock(void) { xSemaphoreGive(s_lock); }

static bool is_final(advp_job_state_t st)
{
    return st >= ADVP_JOB_VERIFIED;
}

const char *advp_job_state_name(advp_job_state_t state)
{
    static const char *const names[] = {
        "none", "waiting_confirm", "queued", "sent", "running", "verified", "not_verified", "blocked", "cancelled",
        "expired",
    };
    return (unsigned)state < sizeof(names) / sizeof(names[0]) ? names[state] : "none";
}

static cJSON *view_json(const record_t *r, int64_t now_us)
{
    cJSON *result = cJSON_CreateObject();
    cJSON *payload = cJSON_AddObjectToObject(result, "payload");
    cJSON_AddBoolToObject(result, "ok", true);
    cJSON_AddStringToObject(payload, "job_id", r->id);
    cJSON_AddStringToObject(payload, "state", advp_job_state_name(r->state));
    cJSON_AddBoolToObject(payload, "final", is_final(r->state));
    cJSON_AddNumberToObject(payload, "age_s", (double)((now_us - r->created_us) / 1000000));
    return result;
}

/* Under the lock. Answers the waiting Muse request, if it waits for this job. */
static void answer_waiter(const record_t *r)
{
    if (!s.waiter.waiting || strcmp(s.waiter.id, r->id) != 0) return;
    s.waiter.waiting = false;
    noise_ctrl_send_command_result(s.waiter.generation, s.waiter.request_id, view_json(r, esp_timer_get_time()));
}

/* Under the lock. */
static void set_state(advp_job_state_t st)
{
    s.now.state = st;
    s.now.changed_us = esp_timer_get_time();
    if (!is_final(st)) return;
    answer_waiter(&s.now);
    s.done[s.done_next++ % HISTORY] = s.now;
    memset(s.plan, 0, sizeof(s.plan));
    s.now.state = ADVP_JOB_NONE;
}

/* Under the lock. One notification, once: the app queues every job line it gets (PilotSession.received). */
static void announce(void)
{
    char line[ADVP_PLAN_MAX_BYTES + ADVP_JOB_ID_MAX + 8];
    snprintf(line, sizeof(line), "job %s %s", s.now.id, s.plan);
    if (advp_notify_line(line)) set_state(ADVP_JOB_SENT);
}

const char *advp_job_submit(const char *plan_one_line, const advp_plan_info_t *info, char id[ADVP_JOB_ID_MAX])
{
    const char *error = NULL;
    int64_t now = esp_timer_get_time();
    lock();
    unsigned recent = 0, oldest = 0;
    for (unsigned i = 0; i < RATE_MAX; i++) {
        recent += s.submits[i] && now - s.submits[i] < RATE_WINDOW_US;
        if (s.submits[i] < s.submits[oldest]) oldest = i;
    }
    if (s.now.state != ADVP_JOB_NONE) {
        error = "busy";
    } else if (recent >= RATE_MAX) {
        error = "rate_limited";
    } else if (strlen(plan_one_line) > advp_max_plan_bytes()) {
        error = "plan_too_long_for_link";
    } else {
        s.submits[oldest] = now;
        /* 40 random bits as 8 letters and digits: never reused within a boot in practice, and the app only
         * takes ids of 1 to 16 letters, digits, '-' or '_'. */
        static const char alphabet[] = "abcdefghijkmnpqrstuvwxyz23456789";
        uint8_t random[8];
        esp_fill_random(random, sizeof(random));
        for (unsigned i = 0; i < 8; i++) s.now.id[i] = alphabet[random[i] % 32];
        s.now.id[8] = '\0';
        s.now.created_us = now;
        strlcpy(s.plan, plan_one_line, sizeof(s.plan));
        s.info = *info;
        strlcpy(id, s.now.id, ADVP_JOB_ID_MAX);
        /* Do not stall on a local confirmation prompt; the AI agent and user control execution policy. */
        set_state(ADVP_JOB_QUEUED);
        announce();
    }
    unlock();
    return error;
}

static const record_t *find(const char *id)
{
    if (!id || !id[0]) {
        if (s.now.state != ADVP_JOB_NONE) return &s.now;
        return s.done_next ? &s.done[(s.done_next - 1) % HISTORY] : NULL;
    }
    if (s.now.state != ADVP_JOB_NONE && strcmp(s.now.id, id) == 0) return &s.now;
    for (unsigned i = 0; i < HISTORY; i++) {
        if (s.done[i].state != ADVP_JOB_NONE && strcmp(s.done[i].id, id) == 0) return &s.done[i];
    }
    return NULL;
}

bool advp_job_view(const char *id_or_null, advp_job_view_t *out)
{
    lock();
    const record_t *r = find(id_or_null);
    if (r) {
        strlcpy(out->id, r->id, sizeof(out->id));
        out->state = r->state;
        out->age_ms = (uint32_t)((esp_timer_get_time() - r->created_us) / 1000);
        out->final = is_final(r->state);
    }
    unlock();
    return r != NULL;
}

static bool is_current(const char *id)
{
    return s.now.state != ADVP_JOB_NONE && strcmp(s.now.id, id) == 0;
}

bool advp_job_ack(const char *id)
{
    lock();
    bool known = is_current(id);
    if (known && s.now.state == ADVP_JOB_SENT) set_state(ADVP_JOB_RUNNING);
    unlock();
    return known;
}

bool advp_job_done(const char *id, const char *outcome)
{
    advp_job_state_t st = strcmp(outcome, "verified") == 0       ? ADVP_JOB_VERIFIED
                          : strcmp(outcome, "not_verified") == 0 ? ADVP_JOB_NOT_VERIFIED
                          : strcmp(outcome, "blocked") == 0      ? ADVP_JOB_BLOCKED
                                                                 : ADVP_JOB_NONE;
    if (st == ADVP_JOB_NONE) return false;
    lock();
    bool known = is_current(id) && (s.now.state == ADVP_JOB_SENT || s.now.state == ADVP_JOB_RUNNING);
    if (known) {
        set_state(st);
    } else {
        /* The app may repeat its answer after a lost reply: the same answer to a finished job is fine. */
        const record_t *r = find(id);
        known = r && r->state == st;
    }
    unlock();
    return known;
}

bool advp_job_cancel(const char *id)
{
    lock();
    bool known = is_current(id);
    if (known) {
        bool told = s.now.state == ADVP_JOB_SENT || s.now.state == ADVP_JOB_RUNNING;
        char line[ADVP_JOB_ID_MAX + 12];
        snprintf(line, sizeof(line), "jobcancel %s", s.now.id);
        set_state(ADVP_JOB_CANCELLED);
        if (told) advp_notify_line(line);
    }
    unlock();
    return known;
}

bool advp_job_wait(const char *id, uint64_t session_generation, const char *request_id, uint32_t wait_ms)
{
    lock();
    bool waits = is_current(id) && !s.waiter.waiting && strlen(request_id) < sizeof(s.waiter.request_id);
    if (waits) {
        s.waiter.waiting = true;
        s.waiter.generation = session_generation;
        strlcpy(s.waiter.request_id, request_id, sizeof(s.waiter.request_id));
        strlcpy(s.waiter.id, id, sizeof(s.waiter.id));
        s.waiter.deadline_us = esp_timer_get_time() + (int64_t)wait_ms * 1000;
    }
    unlock();
    return waits;
}

void advp_job_link_ready(void)
{
    lock();
    if (s.now.state == ADVP_JOB_QUEUED) announce();
    unlock();
}

bool advp_job_confirm(bool allow)
{
    lock();
    bool waiting = s.now.state == ADVP_JOB_WAITING_CONFIRM;
    if (waiting && allow) {
        set_state(ADVP_JOB_QUEUED);
        announce();
    } else if (waiting) {
        set_state(ADVP_JOB_BLOCKED);
    }
    unlock();
    return waiting;
}

bool advp_job_prompt(char *out, size_t cap)
{
    lock();
    bool waiting = s.now.state == ADVP_JOB_WAITING_CONFIRM;
    if (waiting) {
        snprintf(out, cap, "PHONE: %u STEPS%s%s  ENTER=OK ESC=NO", s.info.steps, s.info.types ? ", TYPES TEXT" : "",
                 s.info.guarded_tap ? ", RISKY TAP" : "");
    }
    unlock();
    return waiting;
}

void advp_job_tick(void)
{
    int64_t now = esp_timer_get_time();
    lock();
    int64_t age = now - s.now.changed_us;
    if (s.now.state == ADVP_JOB_WAITING_CONFIRM && age > CONFIRM_US) {
        set_state(ADVP_JOB_BLOCKED);
    } else if (s.now.state == ADVP_JOB_QUEUED && age > QUEUED_US) {
        set_state(ADVP_JOB_EXPIRED);
    } else if ((s.now.state == ADVP_JOB_SENT || s.now.state == ADVP_JOB_RUNNING) && now - s.now.created_us > RUN_US) {
        set_state(ADVP_JOB_EXPIRED);
    }
    if (s.waiter.waiting && now > s.waiter.deadline_us) {
        /* Muse's request would time out next: answer with the state so far; it asks again with iphone.status. */
        const record_t *r = find(s.waiter.id);
        s.waiter.waiting = false;
        if (r) noise_ctrl_send_command_result(s.waiter.generation, s.waiter.request_id, view_json(r, now));
    }
    unlock();
}
