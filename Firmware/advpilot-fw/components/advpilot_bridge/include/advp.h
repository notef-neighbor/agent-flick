#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Plan text (advp_plan.c): the same grammar the Adv Pilot app parses (Sources/Core/PilotPlan.swift) ---- */

#define ADVP_PLAN_MAX_BYTES 480   /* one command-link line is 510 bytes; "job <id> " takes the rest */
#define ADVP_PLAN_MAX_STEPS 16
#define ADVP_PLAN_MAX_LABEL_CHARS 40
#define ADVP_PLAN_MAX_ALTERNATIVES 4
#define ADVP_PLAN_MAX_TYPED 48

typedef enum {
    ADVP_PLAN_OK = 0,
    ADVP_PLAN_EMPTY,
    ADVP_PLAN_TOO_LONG,
    ADVP_PLAN_BAD_BYTE,
    ADVP_PLAN_MISSING_HEADER,
    ADVP_PLAN_UNSUPPORTED_VERSION,
    ADVP_PLAN_MISSING_END,
    ADVP_PLAN_TEXT_AFTER_END,
    ADVP_PLAN_UNKNOWN_VERB,
    ADVP_PLAN_MISSING_ARGUMENT,
    ADVP_PLAN_UNEXPECTED_ARGUMENT,
    ADVP_PLAN_TOO_MANY_STEPS,
    ADVP_PLAN_LABEL_LENGTH,
    ADVP_PLAN_TOO_MANY_ALTERNATIVES,
    ADVP_PLAN_BAD_NUMBER,
    ADVP_PLAN_NOT_TYPEABLE,
} advp_plan_error_t;

typedef struct {
    unsigned steps;
    bool types;          /* TYPE or ENTER: text goes into whatever has the focus */
    bool guarded_tap;    /* a TAP whose label names something that deletes, pays, sends, signs or grants */
} advp_plan_info_t;

/* Checks text and writes it again as one canonical line ("ADVPILOT 1; OPEN Settings; ...; END") into
 * one_line. Only that line is ever handed on, so nothing outside the grammar reaches the phone. */
advp_plan_error_t advp_plan_check(const char *text, char *one_line, size_t cap, advp_plan_info_t *info);
const char *advp_plan_error_name(advp_plan_error_t error);

/* ---- Jobs (advp_jobs.c): a plan handed to the app on the phone, and what came back ---- */

typedef enum {
    ADVP_JOB_NONE = 0,
    ADVP_JOB_WAITING_CONFIRM,   /* shown on the Cardputer, waiting for Enter */
    ADVP_JOB_QUEUED,            /* accepted, the app has not been told yet (no app link) */
    ADVP_JOB_SENT,              /* announced to the app */
    ADVP_JOB_RUNNING,           /* the app acknowledged it (joback) */
    ADVP_JOB_VERIFIED,
    ADVP_JOB_NOT_VERIFIED,
    ADVP_JOB_BLOCKED,
    ADVP_JOB_CANCELLED,
    ADVP_JOB_EXPIRED,           /* no answer from the app in time */
} advp_job_state_t;

#define ADVP_JOB_ID_MAX 12

typedef struct {
    char id[ADVP_JOB_ID_MAX];
    advp_job_state_t state;
    uint32_t age_ms;
    bool final;
} advp_job_view_t;

const char *advp_job_state_name(advp_job_state_t state);
/* NULL when accepted (id filled in), else a short error code for Muse. */
const char *advp_job_submit(const char *plan_one_line, const advp_plan_info_t *info, char id[ADVP_JOB_ID_MAX]);
bool advp_job_view(const char *id_or_null, advp_job_view_t *out);
/* The app's lines. False for an id this boot never issued. */
bool advp_job_ack(const char *id);
bool advp_job_done(const char *id, const char *outcome);
bool advp_job_cancel(const char *id);
/* One Muse request may wait for a job's end: answered once, at the end or at the deadline, with the job's state. */
bool advp_job_wait(const char *id, uint64_t session_generation, const char *request_id, uint32_t wait_ms);
/* The app link came (again): a job it has not been told about goes out now. */
void advp_job_link_ready(void);
void advp_job_tick(void);
/* Enter (allow) or Esc (deny) on the Cardputer while a job waits for it. False when none does. */
bool advp_job_confirm(bool allow);
/* What the Cardputer shows while a job waits for a key: verbs and counts only, never typed text. */
bool advp_job_prompt(char *out, size_t cap);

/* ---- The link to the phone (advp_ble.c, advp_cmd.c) ---- */

typedef struct {
    bool connected, encrypted, bonded;
    bool app;            /* the app subscribed to replies on a trusted link */
    bool hid;            /* the phone's HID host takes the mouse report */
    uint16_t mtu;
} advp_link_t;

void advp_link(advp_link_t *out);
/* One line to the app on the reply characteristic. False when it does not fit the link or nobody listens. */
bool advp_notify_line(const char *line);
/* Largest plan the link can announce in one notification right now. */
size_t advp_max_plan_bytes(void);

/* The HID worker: one command at a time, in arrival order, whoever sent it (advp_cmd.c). */
void advp_cmd_start(void);
/* An app line "<id> <command>"; its reply goes out as "<id> ok[ text]" or "<id> err <why>". False: queue full. */
bool advp_queue_app_command(const char *line);
/* One of Muse's low-level commands ("move 10 0 9"), under the remote limits; the worker answers the request
 * itself with {"ok":...}. False: queue full or no memory, and the caller answers. */
bool advp_queue_muse_command(const char *line, uint64_t session_generation, const char *request_id);

/* A press on the Cardputer's talk key: remote operation stays allowed for CONFIG_ADVPILOT_ARM_SECONDS. */
void advp_arm(void);
bool advp_armed(void);

/* HID reports (advp_ble.c). False when the phone does not take the report. */
bool advp_hid_mouse(uint8_t buttons, int8_t dx, int8_t dy, int8_t wheel, int8_t pan);
bool advp_hid_keyboard(uint8_t modifiers, const uint8_t keys[6]);
bool advp_hid_consumer(uint16_t usage);

/* Built-in CoreS3 / Stack-Chan GC0308 front camera (advp_camera.c). */
bool advp_camera_queue_capture(uint64_t session_generation, const char *request_id);
void advp_camera_schedule_selftest(void);

#ifdef __cplusplus
}
#endif
