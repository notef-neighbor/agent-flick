/*
 * The TTS voice made to carry on the Stack-Chan's small speaker: an equalizer that drops what the speaker cannot make
 * and lifts the consonants (crisper speech), a level stage that raises the speech's average, not only its peaks, with
 * a soft limiter, and the step from sanoTTS's 22.05 kHz to the speaker's 16 kHz. Pure C, no ESP-IDF: tested on the host.
 */
#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float b0, b1, b2, a1, a2;
    float z1, z2;
} advp_biquad;

typedef struct {
    advp_biquad stage[4];   /* high-pass, presence peak, low-pass, low-pass */
} advp_voice_eq;

/* High-pass at 250 Hz (the speaker makes almost nothing below; the energy only eats headroom), +6 dB around 2.8 kHz
 * (consonants: the voice sounds clear instead of breathy), 4th-order low-pass at 6.5 kHz (nothing to alias into the
 * 16 kHz output). */
void advp_voice_eq_init(advp_voice_eq *eq, float rate);
float advp_voice_eq_run(advp_voice_eq *eq, float x);

/* The gain that brings speech whose active samples have this mean square to ADVP_VOICE_TARGET_RMS. Samples quieter
 * than ADVP_VOICE_GATE are pauses and count for nothing. */
#define ADVP_VOICE_TARGET_RMS 0.20f   /* -14 dBFS: loud, with the limiter catching the peaks */
#define ADVP_VOICE_GATE 0.01f
#define ADVP_VOICE_MAX_GAIN 16.0f
float advp_voice_gain(double active_square_sum, size_t active_samples);

/* Soft limiter: linear up to the knee, then a smooth curve that never passes full scale. */
#define ADVP_VOICE_KNEE 0.6f
float advp_voice_limit(float x);

/* Linear interpolation from one rate to a lower one, its state carried across calls. */
typedef struct {
    double step;     /* input samples per output sample */
    double pos;      /* position of the next output sample, relative to the start of the next input block */
    float prev;      /* the last sample of the previous block */
} advp_resampler;

void advp_resampler_init(advp_resampler *r, float in_rate, float out_rate);
/* Writes up to out_cap samples; returns how many. in_used says how many inputs were consumed (all, unless out ran
 * out of room). */
size_t advp_resample(advp_resampler *r, const float *in, size_t n, float *out, size_t out_cap, size_t *in_used);

#ifdef __cplusplus
}
#endif
