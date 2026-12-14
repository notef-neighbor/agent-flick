#include "advp_voice_dsp.h"

#include <math.h>

#define PI_F 3.14159265f

/* RBJ audio EQ cookbook biquads. */
static void biquad(advp_biquad *q, float b0, float b1, float b2, float a0, float a1, float a2)
{
    q->b0 = b0 / a0;
    q->b1 = b1 / a0;
    q->b2 = b2 / a0;
    q->a1 = a1 / a0;
    q->a2 = a2 / a0;
    q->z1 = q->z2 = 0.f;
}

static void highpass(advp_biquad *q, float rate, float hz, float qf)
{
    float w = 2.f * PI_F * hz / rate, c = cosf(w), alpha = sinf(w) / (2.f * qf);
    biquad(q, (1.f + c) / 2.f, -(1.f + c), (1.f + c) / 2.f, 1.f + alpha, -2.f * c, 1.f - alpha);
}

static void lowpass(advp_biquad *q, float rate, float hz, float qf)
{
    float w = 2.f * PI_F * hz / rate, c = cosf(w), alpha = sinf(w) / (2.f * qf);
    biquad(q, (1.f - c) / 2.f, 1.f - c, (1.f - c) / 2.f, 1.f + alpha, -2.f * c, 1.f - alpha);
}

static void peaking(advp_biquad *q, float rate, float hz, float qf, float db)
{
    float a = powf(10.f, db / 40.f), w = 2.f * PI_F * hz / rate, c = cosf(w), alpha = sinf(w) / (2.f * qf);
    biquad(q, 1.f + alpha * a, -2.f * c, 1.f - alpha * a, 1.f + alpha / a, -2.f * c, 1.f - alpha / a);
}

void advp_voice_eq_init(advp_voice_eq *eq, float rate)
{
    highpass(&eq->stage[0], rate, 250.f, 0.7071f);
    peaking(&eq->stage[1], rate, 2800.f, 0.9f, 6.f);
    /* 4th-order Butterworth: two sections with these Q. */
    lowpass(&eq->stage[2], rate, 6500.f, 0.5412f);
    lowpass(&eq->stage[3], rate, 6500.f, 1.3066f);
}

static float run(advp_biquad *q, float x)
{
    float y = q->b0 * x + q->z1;
    q->z1 = q->b1 * x - q->a1 * y + q->z2;
    q->z2 = q->b2 * x - q->a2 * y;
    return y;
}

float advp_voice_eq_run(advp_voice_eq *eq, float x)
{
    for (int i = 0; i < 4; i++) {
        x = run(&eq->stage[i], x);
    }
    return x;
}

float advp_voice_gain(double active_square_sum, size_t active_samples)
{
    if (!active_samples || active_square_sum <= 0.0) {
        return 1.f;
    }
    float rms = (float)sqrt(active_square_sum / (double)active_samples);
    float g = ADVP_VOICE_TARGET_RMS / rms;
    return g > ADVP_VOICE_MAX_GAIN ? ADVP_VOICE_MAX_GAIN : g;
}

float advp_voice_limit(float x)
{
    float m = x < 0 ? -x : x;
    if (m <= ADVP_VOICE_KNEE) {
        return x;
    }
    float room = 1.f - ADVP_VOICE_KNEE;
    float y = ADVP_VOICE_KNEE + room * tanhf((m - ADVP_VOICE_KNEE) / room);
    return x < 0 ? -y : y;
}

void advp_resampler_init(advp_resampler *r, float in_rate, float out_rate)
{
    r->step = (double)in_rate / (double)out_rate;
    r->pos = 0.0;
    r->prev = 0.f;
}

size_t advp_resample(advp_resampler *r, const float *in, size_t n, float *out, size_t out_cap, size_t *in_used)
{
    size_t o = 0;
    /* Position p lies between sample floor(p) - 1 (prev for 0) and floor(p): p = 0 is the previous block's last. */
    while (o < out_cap && r->pos < (double)n) {
        size_t i = (size_t)r->pos;
        float frac = (float)(r->pos - (double)i);
        float a = i ? in[i - 1] : r->prev;
        float b = in[i];
        out[o++] = a + (b - a) * frac;
        r->pos += r->step;
    }
    size_t used = r->pos < (double)n ? (size_t)r->pos : n;
    if (used) {
        r->prev = in[used - 1];
        r->pos -= (double)used;
    }
    *in_used = used;
    return o;
}
