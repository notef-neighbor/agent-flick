/* cc -O2 -I../components/advpilot_tts test_voice_dsp.c ../components/advpilot_tts/advp_voice_dsp.c -lm && ./a.out */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "advp_voice_dsp.h"

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

/* The equalizer's gain at one frequency, in dB, measured on a steady sine. */
static double eq_gain_db(float hz)
{
    advp_voice_eq eq;
    advp_voice_eq_init(&eq, 22050.f);
    double in = 0, out = 0;
    for (int i = 0; i < 22050; i++) {
        float x = sinf(2.f * 3.14159265f * hz * i / 22050.f);
        float y = advp_voice_eq_run(&eq, x);
        if (i > 11025) {   /* after the filters settle */
            in += x * x;
            out += y * y;
        }
    }
    return 10.0 * log10(out / in);
}

int main(void)
{
    double g100 = eq_gain_db(100), g1k = eq_gain_db(1000), g3k = eq_gain_db(2800), g9k = eq_gain_db(9000);
    printf("eq: 100 Hz %.1f dB, 1 kHz %.1f dB, 2.8 kHz %.1f dB, 9 kHz %.1f dB\n", g100, g1k, g3k, g9k);
    CHECK(g100 < -12, "100 Hz is cut (%.1f dB)", g100);
    CHECK(fabs(g1k) < 1.5, "1 kHz passes (%.1f dB)", g1k);
    CHECK(g3k > 4 && g3k < 7, "2.8 kHz is lifted by about 6 dB (%.1f dB)", g3k);
    CHECK(g9k < -12, "9 kHz, which would alias at 16 kHz, is cut (%.1f dB)", g9k);

    /* Level: speech-like bursts at -26 dBFS RMS come out at the target. */
    double sum = 0;
    size_t active = 0;
    float rms_in = 0.05f;
    for (int i = 0; i < 22050; i++) {
        float x = (i / 2205) % 2 ? rms_in * 1.41421356f * sinf(2.f * 3.14159265f * 440.f * i / 22050.f) : 0.f;
        if (fabsf(x) > ADVP_VOICE_GATE) { sum += (double)x * x; active++; }
    }
    float g = advp_voice_gain(sum, active);
    printf("gain for -26 dBFS speech: %.2f (%.1f dB)\n", g, 20 * log10(g));
    CHECK(g > 3.5f && g < 5.5f, "quiet speech is raised towards %.2f RMS (gain %.2f)", ADVP_VOICE_TARGET_RMS, g);
    CHECK(advp_voice_gain(0, 0) == 1.f, "silence is left alone");
    CHECK(advp_voice_gain(1e-12 * 1000, 1000) == ADVP_VOICE_MAX_GAIN, "near-silence is not raised past the cap");

    /* Limiter: transparent below the knee, smooth above, never past full scale. */
    CHECK(advp_voice_limit(0.5f) == 0.5f && advp_voice_limit(-0.5f) == -0.5f, "below the knee nothing changes");
    float prev = 0;
    for (float x = 0; x <= 8.f; x += 0.01f) {
        float y = advp_voice_limit(x);
        CHECK(y <= 1.f, "never passes full scale (%.3f -> %.5f)", x, y);
        CHECK(y >= prev, "monotonic at %.2f", x);
        prev = y;
    }
    CHECK(advp_voice_limit(-3.f) == -advp_voice_limit(3.f), "symmetric");

    /* Resampler: a 1 kHz sine stays 1 kHz, the length scales with the rates, and block boundaries leave no seam. */
    advp_resampler r;
    advp_resampler_init(&r, 22050.f, 16000.f);
    static float in[22050], out[17000];
    for (int i = 0; i < 22050; i++) in[i] = sinf(2.f * 3.14159265f * 1000.f * i / 22050.f);
    size_t o = 0, done = 0;
    while (done < 22050) {
        size_t n = 22050 - done < 777 ? 22050 - done : 777, used = 0;   /* odd blocks */
        o += advp_resample(&r, in + done, n, out + o, 300, &used);       /* and a small output room */
        done += used;
    }
    printf("resampled %zu samples\n", o);
    CHECK(o >= 15998 && o <= 16001, "one second in, one second out (%zu)", o);
    int crossings = 0;
    for (size_t i = 1; i < o; i++) if ((out[i - 1] < 0) != (out[i] < 0)) crossings++;
    CHECK(crossings >= 1996 && crossings <= 2002, "still 1 kHz (%d zero crossings)", crossings);
    double err = 0;
    for (size_t i = 10; i < o; i++) {
        double t = (double)i * 22050.0 / 16000.0 - 1.0;   /* output i sits at input position i*step, i.e. sample pos-1 */
        double want = sin(2 * 3.141592653589793 * 1000.0 * t / 22050.0);
        double e = fabs(out[i] - want);
        if (e > err) err = e;
    }
    printf("largest deviation from the ideal sine: %.4f\n", err);
    CHECK(err < 0.03, "linear interpolation of a 1 kHz sine stays within 0.03 (%.4f)", err);

    if (failures) { printf("%d failed\n", failures); return 1; }
    printf("voice dsp: all checks pass\n");
    return 0;
}
