/*
 * Muse's text replies, spoken on the gadget with sanoTTS-jp (ayutaz/sanoTTS-jp: a 559 K-parameter Japanese TTS whose
 * kanji reading and accents run on the ESP32-S3). Provides muse_local_tts.h for the chat session.
 *
 * One task synthesizes sentence by sentence into a PCM ring; the chat session drains it like decoded MP3. The model
 * and the dictionary are flash partitions ("model", "dict": partitions_muse_tts.csv), mapped, not copied. Everything
 * that is large lives in PSRAM: internal RAM is what Wi-Fi, BLE, the camera and the wake word share.
 */
#include <math.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>

#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_partition.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/idf_additions.h"
#include "freertos/semphr.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"

#include "advp_voice_dsp.h"
#include "muse_local_tts.h"
#include "saan_dict.h"
#include "saan_kanji.h"
#include "saanotts.h"
#include "saanotts_stream.h"

static const char *TAG = "advp_tts";

/* sanoTTS's own sizes (esp32/main/main.c): the arena that both the kanji analysis and the synthesis borrow, and the
 * longest utterance the student was trained on. */
#define ARENA_BYTES (136 * 1024)
#define MAX_IDS 350
/* A sentence is cut at this many bytes (about 30 Japanese characters): the analysis takes at most 44 morphemes. */
#define SENTENCE_MAX 96
#define IDS_CAP (2 * SENTENCE_MAX + 3)
/* The speaker's rate: the voice is resampled here, after the equalizer has taken out what would alias. */
#define OUT_RATE 16000
/* What may wait to be played: 16 s at 16 kHz (512 KB of PSRAM). Synthesis runs at about half of real time here (its
 * arena is in PSRAM), so a reply is held back until enough of it is ready to play through without a pause. */
#define RING_BYTES (16 * OUT_RATE * 2)
#define TEXT_CAP 4096
/* One sentence's speech is gathered before it is queued; a longer one goes out in parts of this length (8 s). */
#define SENTENCE_PCM_FRAMES (8 * SAAN_SR)
/* The equalized voice is kept at this scale until its level is known: room for peaks the presence lift adds. */
#define HEADROOM 16384.f
/* Durations relative to sanoTTS's own pace (SAAN_S_V): a little brisker than its calm default. 0.8...1.0. */
#define PACE 0.9f
/* Seconds held in hand beyond the estimate before playing starts. */
#define START_MARGIN_S 0.6f

static TaskHandle_t s_task;
static StreamBufferHandle_t s_ring;
static SemaphoreHandle_t s_ring_lock;
static uint8_t *s_arena;
static int16_t *s_sentence_pcm;
static size_t s_sentence_cap;
static advp_voice_eq s_eq;
static advp_resampler s_resampler;
static double s_active_sq;
static size_t s_active_n;
static char *s_text;
static size_t s_text_len;
static atomic_uint s_gen;        /* advanced by every start and stop: older work is dropped */
static atomic_uint s_done_gen;   /* the generation whose text has all been handed to the ring */
/* The current generation's progress, for when to start playing (muse_local_tts_read). */
static atomic_uint s_bytes_total, s_bytes_done, s_frames_done, s_synth_ms;
static bool s_playing;           /* reader side: the current generation has started to play */
static saan_weights s_weights;
static jdict_t s_dict;
static bool s_ready, s_failed;
static int32_t s_ids[IDS_CAP];

/* ---- Text: Muse's markdown-ish reply into sentences sanoTTS can read ---- */

static size_t utf8_decode(const uint8_t *s, size_t n, uint32_t *cp)
{
    uint8_t c = s[0];
    size_t len = c < 0x80 ? 1 : (c >> 5) == 0x6 ? 2 : (c >> 4) == 0xE ? 3 : (c >> 3) == 0x1E ? 4 : 1;
    if (len > n) {
        len = n;
    }
    uint32_t v = len == 1 ? c : len == 2 ? c & 0x1F : len == 3 ? c & 0x0F : c & 0x07;
    for (size_t i = 1; i < len; i++) {
        v = (v << 6) | (s[i] & 0x3F);
    }
    *cp = v;
    return len;
}

static size_t utf8_encode(uint32_t cp, char *out)
{
    if (cp < 0x80) {
        out[0] = (char)cp;
        return 1;
    }
    if (cp < 0x800) {
        out[0] = (char)(0xC0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        out[0] = (char)(0xE0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | (cp >> 18));
    out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    out[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

/* Pictographs, their joiners and variation selectors: nothing to say. */
static bool is_pictograph(uint32_t cp)
{
    return (cp >= 0x1F000 && cp <= 0x1FAFF) || (cp >= 0x2600 && cp <= 0x27BF) || (cp >= 0x2B00 && cp <= 0x2BFF) ||
           (cp >= 0xFE00 && cp <= 0xFE0F) || cp == 0x200D || cp == 0x20E3 || cp >= 0xE0000;
}

static bool ends_sentence(uint32_t cp)
{
    return cp == 0x3002 || cp == 0xFF01 || cp == 0xFF1F || cp == '\n';   /* 。！？ and a line break */
}

/* The reader of the dictionary works on full-width text (Open JTalk's text2mecab does the same): ASCII letters, digits
 * and the punctuation that is read become their full-width forms; markdown marks and URLs are dropped. */
static uint32_t normalize(uint32_t cp, uint32_t prev, uint32_t next)
{
    if ((cp >= '0' && cp <= '9') || (cp >= 'A' && cp <= 'Z') || (cp >= 'a' && cp <= 'z')) {
        return cp + 0xFEE0;
    }
    switch (cp) {
    case '.':
        return (prev >= '0' && prev <= '9' && next >= '0' && next <= '9') ? 0xFF0E : 0x3002;   /* ．in 3.5, else 。 */
    case ',':
        return 0x3001;
    case '!':
        return 0xFF01;
    case '?':
        return 0xFF1F;
    case ':':
    case ';':
        return 0x3001;
    case '%':
        return 0xFF05;
    case '+':
        return 0xFF0B;
    case '/':
        return 0xFF0F;
    case '&':
        return 0xFF06;
    case '(':
        return 0xFF08;
    case ')':
        return 0xFF09;
    case ' ':
    case '\t':
        return 0x3000;
    case '\n':
    case '\r':
        return '\n';
    case '-':
        return (prev >= '0' && prev <= '9' && next >= '0' && next <= '9') ? 0xFF0D : 0x3001;
    default:
        return cp < 0x80 ? 0 : cp;   /* * _ ` # > | ~ [ ] { } < = ^ \ " ' and the like */
    }
}

/* Writes the next sentence of text[*pos..] into out (NUL-terminated, at most SENTENCE_MAX bytes); 0 when none is
 * left. A sentence ends at 。！？ or a line break, or, too long, at the last 、 or space before the limit. */
static size_t next_sentence(const char *text, size_t len, size_t *pos, char *out)
{
    size_t o = 0, cut = 0, cut_pos = 0;
    uint32_t prev = 0;
    while (*pos < len) {
        const uint8_t *s = (const uint8_t *)text + *pos;
        uint32_t cp;
        size_t n = utf8_decode(s, len - *pos, &cp);
        if ((cp == 'h' && *pos + 8 <= len && (!strncmp((const char *)s, "https://", 8) || !strncmp((const char *)s, "http://", 7)))) {
            while (*pos < len && text[*pos] != ' ' && text[*pos] != '\n' && text[*pos] != ')') {
                (*pos)++;   /* a link is not read out */
            }
            continue;
        }
        uint32_t next = 0;
        if (*pos + n < len) {
            utf8_decode((const uint8_t *)text + *pos + n, len - *pos - n, &next);
        }
        size_t at = *pos;
        *pos += n;
        if (is_pictograph(cp)) {
            continue;
        }
        uint32_t w = normalize(cp, prev, next);
        prev = cp;
        if (!w) {
            continue;
        }
        if (w == '\n' || (ends_sentence(w) && o == 0)) {
            if (o) {
                break;
            }
            continue;
        }
        if ((w == 0x3000 || w == 0x3001) && o == 0) {
            continue;   /* nothing to pause after yet */
        }
        char buf[4];
        size_t bn = utf8_encode(w, buf);
        if (o + bn > SENTENCE_MAX) {
            if (cut) {
                *pos = cut_pos;   /* go on after the last pause that fit */
                o = cut;
            } else {
                *pos = at;        /* no pause to cut at: this character starts the next piece */
            }
            break;
        }
        memcpy(out + o, buf, bn);
        o += bn;
        if (ends_sentence(w)) {
            break;
        }
        if (w == 0x3001 || w == 0x3000) {
            cut = o;
            cut_pos = *pos;
        }
    }
    out[o] = '\0';
    return o;
}

/* ---- Synthesis ---- */

static bool open_model(void)
{
    const esp_partition_t *part = esp_partition_find_first(ESP_PARTITION_TYPE_DATA, 0x40, "model");
    if (!part) {
        ESP_LOGE(TAG, "no \"model\" partition: flash partitions_muse_tts.csv and the weights (build-stackchan.sh flash-tts)");
        return false;
    }
    const void *ptr = NULL;
    esp_partition_mmap_handle_t handle;
    if (esp_partition_mmap(part, 0, part->size, ESP_PARTITION_MMAP_DATA, &ptr, &handle) != ESP_OK || !ptr ||
        ((uintptr_t)ptr & 15u)) {
        ESP_LOGE(TAG, "the model partition could not be mapped on a 16-byte boundary");
        return false;
    }
    saan_status s = saan_weights_open(&s_weights, ptr, part->size);
    if (s != SAAN_OK) {
        ESP_LOGE(TAG, "weights: %s (the partition holds no sanoTTS blob?)", saan_strerror(s));
        return false;
    }
    return true;
}

static bool bring_up(void)
{
    int64_t t0 = esp_timer_get_time();
    s_arena = heap_caps_aligned_alloc(16, ARENA_BYTES, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    s_sentence_cap = SENTENCE_PCM_FRAMES;
    s_sentence_pcm = heap_caps_malloc(s_sentence_cap * sizeof(int16_t), MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (!s_arena || !s_sentence_pcm) {
        ESP_LOGE(TAG, "no PSRAM for the arena");
        return false;
    }
    if (!open_model() || !saan_dict_open(&s_dict) || !saan_kanji_init()) {
        return false;
    }
    ESP_LOGI(TAG, "ready in %lld ms (internal RAM free %u B)", (long long)(esp_timer_get_time() - t0) / 1000,
             (unsigned)heap_caps_get_free_size(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT));
    return true;
}

/* Mapping a partition freezes the caches, which no task whose stack is in PSRAM may do: the chat session's and the
 * speech task's both are. So the mapping is done once by a short-lived task with an internal stack. */
static SemaphoreHandle_t s_brought_up;

static void bring_up_task(void *arg)
{
    (void)arg;
    s_ready = bring_up();
    xSemaphoreGive(s_brought_up);
    vTaskDelete(NULL);
}

static bool bring_up_on_internal_stack(void)
{
    s_brought_up = xSemaphoreCreateBinary();
    if (!s_brought_up || xTaskCreate(bring_up_task, "advp_tts_map", 4096, NULL, 5, NULL) != pdPASS) {
        ESP_LOGE(TAG, "no internal RAM to map the model and the dictionary");
        return false;
    }
    xSemaphoreTake(s_brought_up, portMAX_DELAY);
    vSemaphoreDelete(s_brought_up);
    return s_ready;
}

static bool ring_put(const int16_t *pcm, size_t frames, unsigned gen)
{
    const uint8_t *p = (const uint8_t *)pcm;
    size_t left = frames * sizeof(int16_t);
    while (left) {
        if (atomic_load(&s_gen) != gen) {
            return false;
        }
        xSemaphoreTake(s_ring_lock, portMAX_DELAY);
        size_t room = xStreamBufferSpacesAvailable(s_ring) & ~(size_t)1;
        size_t n = room < left ? room : left;
        if (n && atomic_load(&s_gen) == gen) {
            n = xStreamBufferSend(s_ring, p, n, 0);
        }
        xSemaphoreGive(s_ring_lock);
        p += n;
        left -= n;
        if (left) {
            vTaskDelay(pdMS_TO_TICKS(20));
        }
    }
    return true;
}

/* The sentence buffer's first `frames` (equalized, at HEADROOM), raised to the speech level the speaker needs, limited,
 * resampled to OUT_RATE and queued. */
static bool put_voice(size_t frames, unsigned gen)
{
    static float level[256], out[256];
    static int16_t pcm[256];
    float gain = advp_voice_gain(s_active_sq, s_active_n) / HEADROOM;
    size_t i = 0;
    while (i < frames) {
        size_t n = frames - i < 256 ? frames - i : 256;
        for (size_t k = 0; k < n; k++) {
            level[k] = advp_voice_limit(s_sentence_pcm[i + k] * gain);
        }
        size_t done = 0;
        while (done < n) {
            size_t used = 0;
            size_t o = advp_resample(&s_resampler, level + done, n - done, out, 256, &used);
            for (size_t k = 0; k < o; k++) {
                pcm[k] = (int16_t)(out[k] * 32767.f);
            }
            if (!ring_put(pcm, o, gen)) {
                return false;
            }
            done += used;
        }
        i += n;
    }
    return true;
}

/* One sentence: kanji analysis, then the whole sentence synthesized before any of it is queued, so that it plays
 * without a gap of its own even where synthesis runs slower than real time (the arena is in PSRAM). */
static bool speak_sentence(const char *sentence, size_t n, unsigned gen)
{
    int32_t n_ids = 0;
    int n_tok = 0;
    int64_t t0 = esp_timer_get_time();
    saan_kanji_status ks =
        saan_kanji_to_ids(&s_dict, sentence, n, s_arena, ARENA_BYTES, s_ids, IDS_CAP, &n_ids, &n_tok);
    if (ks != SAAN_KANJI_OK || n_ids <= 0 || n_ids > MAX_IDS) {
        ESP_LOGW(TAG, "a sentence of %u bytes is not read: %s (%d ids)", (unsigned)n,
                 ks == SAAN_KANJI_OK ? "too long" : saan_kanji_strerror(ks), (int)n_ids);
        return true;   /* the rest of the reply is still read */
    }
    saan_arena a;
    saan_arena_init(&a, s_arena, ARENA_BYTES);
    saan_stream st;
    saan_status s = saan_stream_init(&st, &s_weights, &a, s_ids, n_ids, SAAN_S_V * PACE);
    if (s != SAAN_OK) {
        ESP_LOGW(TAG, "synthesis: %s", saan_strerror(s));
        return true;
    }
    size_t frames = 0, total = 0;
    float peak = 0.f;
    advp_voice_eq_init(&s_eq, SAAN_SR);
    advp_resampler_init(&s_resampler, SAAN_SR, OUT_RATE);
    s_active_sq = 0;
    s_active_n = 0;
    for (;;) {
        if (atomic_load(&s_gen) != gen) {
            return false;
        }
        const float *pcm = NULL;
        int32_t hops = 0;
        if (saan_stream_pull_ptr(&st, &pcm, &hops) != SAAN_OK || hops <= 0) {
            break;
        }
        size_t samples = (size_t)hops * SAAN_HOP;
        if (frames + samples > s_sentence_cap) {
            if (!put_voice(frames, gen)) {
                return false;
            }
            total += frames;
            frames = 0;
        }
        for (size_t i = 0; i < samples; i++) {
            float m = pcm[i] < 0 ? -pcm[i] : pcm[i];
            if (m > peak) {
                peak = m;
            }
            float y = advp_voice_eq_run(&s_eq, pcm[i]);
            if (y > ADVP_VOICE_GATE || y < -ADVP_VOICE_GATE) {
                s_active_sq += (double)y * y;
                s_active_n++;
            }
            float v = y * HEADROOM;
            s_sentence_pcm[frames + i] = (int16_t)(v > 32767.f ? 32767.f : v < -32768.f ? -32768.f : v);
        }
        frames += samples;
    }
    total += frames;
    int64_t took = esp_timer_get_time() - t0;
    ESP_LOGI(TAG, "sentence: %d morphemes, %d ids, %.2f s of speech in %.2f s, peak %.2f, gain %.1f dB", n_tok,
             (int)n_ids, (double)total / SAAN_SR, (double)took / 1e6, (double)peak,
             20.0 * log10((double)advp_voice_gain(s_active_sq, s_active_n)));
    atomic_fetch_add(&s_frames_done, (unsigned)total);
    atomic_fetch_add(&s_synth_ms, (unsigned)(took / 1000));
    return put_voice(frames, gen);
}

static void tts_task(void *arg)
{
    (void)arg;
    char sentence[SENTENCE_MAX + 1];
    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        unsigned gen = atomic_load(&s_gen);
        if (!s_ready) {
            atomic_store(&s_done_gen, gen);
            continue;
        }
        size_t pos = 0, n;
        unsigned total = 0;
        while ((n = next_sentence(s_text, s_text_len, &pos, sentence)) > 0) {
            total += (unsigned)n;
        }
        atomic_store(&s_bytes_total, total);
        pos = 0;
        while (atomic_load(&s_gen) == gen && (n = next_sentence(s_text, s_text_len, &pos, sentence)) > 0) {
            if (!speak_sentence(sentence, n, gen)) {
                break;
            }
            atomic_fetch_add(&s_bytes_done, (unsigned)n);
        }
        if (atomic_load(&s_gen) == gen) {
            atomic_store(&s_done_gen, gen);
        }
    }
}

/* ---- muse_local_tts.h ---- */

bool muse_local_tts_start(const char *text, size_t len)
{
    if (s_failed || !text || !len) {
        return false;
    }
    if (!s_ready && !bring_up_on_internal_stack()) {
        s_failed = true;
        return false;
    }
    if (!s_task) {
        s_ring = xStreamBufferCreateWithCaps(RING_BYTES, 2, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
        s_ring_lock = xSemaphoreCreateMutex();
        s_text = heap_caps_malloc(TEXT_CAP, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
        if (!s_ring || !s_ring_lock || !s_text ||
            xTaskCreatePinnedToCoreWithCaps(tts_task, "advp_tts", 16384, NULL, 4, &s_task, tskNO_AFFINITY,
                                            MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT) != pdPASS) {
            ESP_LOGE(TAG, "could not start the speech task");
            s_failed = true;
            return false;
        }
    }
    unsigned gen = atomic_fetch_add(&s_gen, 1) + 1;
    xSemaphoreTake(s_ring_lock, portMAX_DELAY);
    xStreamBufferReset(s_ring);
    xSemaphoreGive(s_ring_lock);
    if (len >= TEXT_CAP) {
        len = TEXT_CAP - 1;
    }
    atomic_store(&s_bytes_total, 0);
    atomic_store(&s_bytes_done, 0);
    atomic_store(&s_frames_done, 0);
    atomic_store(&s_synth_ms, 0);
    s_playing = false;
    memcpy(s_text, text, len);
    s_text[len] = '\0';
    s_text_len = len;
    (void)gen;
    xTaskNotifyGive(s_task);
    return true;
}

/* Whether enough is ready to play the rest without a pause: what is buffered covers what synthesis, at the pace
 * measured so far, still lags behind for the text that is left. */
static bool ready_to_play(void)
{
    if (atomic_load(&s_done_gen) == atomic_load(&s_gen)) {
        return true;
    }
    size_t buffered = xStreamBufferBytesAvailable(s_ring);
    if (buffered >= RING_BYTES * 9 / 10) {
        return true;
    }
    unsigned frames = atomic_load(&s_frames_done), bytes = atomic_load(&s_bytes_done);
    unsigned total = atomic_load(&s_bytes_total), ms = atomic_load(&s_synth_ms);
    if (!frames || !bytes) {
        return false;
    }
    float audio_s = (float)frames / SAAN_SR;
    float slowness = (float)ms / 1000.f / audio_s;   /* seconds of work per second of speech */
    float left_s = (float)(total > bytes ? total - bytes : 0) * audio_s / (float)bytes;
    float need_s = (slowness > 1.f ? (slowness - 1.f) * left_s : 0.f) + START_MARGIN_S;
    return (float)buffered / 2.f / OUT_RATE >= need_s;
}

size_t muse_local_tts_read(int16_t *pcm, size_t max, bool *done)
{
    *done = false;
    if (!s_ring) {
        *done = true;
        return 0;
    }
    if (!s_playing) {
        if (!ready_to_play()) {
            return 0;
        }
        s_playing = true;
        ESP_LOGI(TAG, "playing starts with %.1f s ready", (double)xStreamBufferBytesAvailable(s_ring) / 2 / OUT_RATE);
    }
    xSemaphoreTake(s_ring_lock, portMAX_DELAY);
    size_t got = xStreamBufferReceive(s_ring, pcm, max * sizeof(int16_t), 0) / sizeof(int16_t);
    bool empty = xStreamBufferIsEmpty(s_ring);
    xSemaphoreGive(s_ring_lock);
    *done = !got && empty && atomic_load(&s_done_gen) == atomic_load(&s_gen);
    return got;
}

void muse_local_tts_stop(void)
{
    atomic_fetch_add(&s_gen, 1);
    if (s_ring) {
        xSemaphoreTake(s_ring_lock, portMAX_DELAY);
        xStreamBufferReset(s_ring);
        xSemaphoreGive(s_ring_lock);
    }
}

int muse_local_tts_rate(void)
{
    return OUT_RATE;
}
