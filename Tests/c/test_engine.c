// Tests für TLEngine: Slicer, Stutter, Effekte, Sampler, Offline-Render, Echtzeitfaktor
#include "tl_engine.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
#define SR 48000

static int fails = 0;
#define CHECK(cond, ...) do { if (cond) printf("  ok   "); else { printf("  FAIL "); fails++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static void sine(float *x, long n, double f, float a) { for (long i = 0; i < n; i++) x[i] = a * (float)sin(2 * M_PI * f * i / SR); }
static float maxdiff(const float *x, long n) { float m = 0; for (long i = 1; i < n; i++) { float d = fabsf(x[i] - x[i - 1]); if (d > m) m = d; } return m; }
static float peak(const float *x, long n) { float m = 0; for (long i = 0; i < n; i++) if (fabsf(x[i]) > m) m = fabsf(x[i]); return m; }
static double rms(const float *x, long n) { double s = 0; for (long i = 0; i < n; i++) s += (double)x[i] * x[i]; return sqrt(s / n); }
static int finite_all(const float *x, long n) { for (long i = 0; i < n; i++) if (!isfinite(x[i])) return 0; return 1; }

int main(void) {
    const double bpm = 120;
    const long len = 192000;                 // 2 Takte bei 120 BPM
    float *L = malloc(sizeof(float) * len), *R = malloc(sizeof(float) * len);
    float *oL = malloc(sizeof(float) * len * 4), *oR = malloc(sizeof(float) * len * 4);
    for (long i = 0; i < len; i++) { L[i] = (float)i / len - 0.5f; R[i] = L[i]; }   // Rampe = Position ablesbar
    TLEngine *e = tl_engine_new(SR);
    tl_engine_set_tempo(e, bpm);

    printf("Slicer\n");
    {   // Identität: Ausgang == Eingang
        long pos = 0; tl_engine_process(e, L, R, len, &pos, oL, oR, (int)len);
        double err = 0; for (long i = 0; i < len; i++) err = fmax(err, fabs(oL[i] - L[i]));
        CHECK(err < 1e-6, "Slicer aus: bitgenau durchgereicht (max Abw. %.2e)", err);
        TLSliceStep st[8]; tl_slicer_identity(st, 8);
        tl_engine_set_slicer(e, 1, 8, st);
        pos = 0; tl_engine_process(e, L, R, len, &pos, oL, oR, (int)len);
        err = 0; for (long i = 0; i < len; i++) err = fmax(err, fabs(oL[i] - L[i]));
        CHECK(err < 1e-6, "Slicer an, Identitätsmuster: unverändert (max Abw. %.2e)", err);
        // Slice 3 spielt Slice 0, Slice 5 rückwärts
        st[3].src = 0; st[5].reverse = 1;
        tl_engine_set_slicer(e, 1, 8, st);
        pos = 0; tl_engine_process(e, L, R, len, &pos, oL, oR, (int)len);
        long sl = len / 8, mid3 = 3 * sl + sl / 2, mid5 = 5 * sl + sl / 2;
        CHECK(fabsf(oL[mid3] - L[sl / 2]) < 1e-4, "Slice 3 spielt Slice 0 (%.4f vs %.4f)", oL[mid3], L[sl / 2]);
        CHECK(oL[mid5 + 100] < oL[mid5], "Slice 5 läuft rückwärts");
        // Klickfreiheit mit zufälligem Muster auf einem Sinus
        float *S = malloc(sizeof(float) * len); sine(S, len, 220, 0.5f);
        float natural = maxdiff(S, len);
        int worst_seed = 0; float worst = 0;
        for (unsigned seed = 1; seed <= 40; seed++) {
            tl_slicer_randomize(st, 16, 1.0f, seed);
            tl_engine_set_slicer(e, 1, 16, st);
            pos = 0; tl_engine_process(e, S, S, len, &pos, oL, oR, (int)len);
            float md = maxdiff(oL, len);
            if (md > worst) { worst = md; worst_seed = (int)seed; }
        }
        CHECK(worst < natural * 2.2f, "40 Zufallsmuster ohne Klicks: max Sprung %.4f (Sinus selbst %.4f, Seed %d)", worst, natural, worst_seed);
        free(S);
        tl_slicer_identity(st, 16); tl_engine_set_slicer(e, 0, 8, st);
    }

    printf("Stutter\n");
    {
        long pos = 0;
        tl_engine_process(e, L, R, len, &pos, oL, oR, 30000);      // bis 30000 normal
        tl_engine_stutter(e, 1, 16, 0, 0);
        tl_engine_process(e, L, R, len, &pos, oL, oR, 30000);      // 30000..60000 stottern
        long S = 96000 / 16;                                        // 1/16 bei 120 BPM = 6000
        // Periodizität: nach Einschwingen wiederholt sich das Signal alle S Samples
        double err = 0; for (long i = 8000; i < 20000; i++) err = fmax(err, fabs(oL[i] - oL[i + S]));
        CHECK(err < 1e-3, "1/16-Stutter wiederholt sich exakt alle %ld Samples (max Abw. %.2e)", S, err);
        CHECK(pos == 60000, "Transport läuft während des Stutters weiter (pos %ld)", pos);
        tl_engine_stutter(e, 0, 16, 0, 0);
        tl_engine_process(e, L, R, len, &pos, oL, oR, 30000);      // 60000..90000
        double err2 = 0; for (long i = 2000; i < 30000; i++) err2 = fmax(err2, fabs(oL[i] - L[60000 + i]));
        CHECK(err2 < 1e-5, "nach dem Loslassen wieder taktgenau an der richtigen Stelle (Abw. %.2e)", err2);
        float *S2 = malloc(sizeof(float) * len); sine(S2, len, 220, 0.5f);
        pos = 0; tl_engine_stutter(e, 1, 32, 1, 0.5f);
        tl_engine_process(e, S2, S2, len, &pos, oL, oR, 48000);
        tl_engine_stutter(e, 0, 32, 1, 0.5f);
        tl_engine_process(e, S2, S2, len, &pos, oL + 48000, oR + 48000, 48000);
        CHECK(maxdiff(oL, 96000) < maxdiff(S2, len) * 2.5f, "Stutter mit Ramp + Pitch-Drop klickfrei (max Sprung %.4f)", maxdiff(oL, 96000));
        free(S2);
    }

    printf("Effekte\n");
    {
        float *S = malloc(sizeof(float) * len);
        TLFXParams fx;
        // Tiefpass 500 Hz dämpft 5 kHz um > 20 dB
        sine(S, len, 5000, 0.5f);
        tl_fx_default(&fx); fx.filter_mix = 1; fx.filter_cutoff = 500; fx.filter_res = 0.1f; fx.filter_mode = 0;
        tl_engine_set_fx(e, &fx); tl_engine_reset(e);
        long pos = 0; tl_engine_process(e, S, S, len, &pos, oL, oR, 48000);
        double att = 20 * log10(rms(oL + 24000, 24000) / rms(S, 24000));
        CHECK(att < -20, "Tiefpass 500 Hz: 5 kHz um %.1f dB gedämpft", att);
        // Hochpass lässt 5 kHz durch
        fx.filter_mode = 2; tl_engine_set_fx(e, &fx); tl_engine_reset(e);
        pos = 0; tl_engine_process(e, S, S, len, &pos, oL, oR, 48000);
        att = 20 * log10(rms(oL + 24000, 24000) / rms(S, 24000));
        CHECK(fabs(att) < 1.0, "Hochpass 500 Hz: 5 kHz fast unverändert (%.2f dB)", att);
        // Delay 1/8 bei 120 BPM = 12000 Samples
        memset(S, 0, sizeof(float) * len); S[1000] = 1.f;
        tl_fx_default(&fx); fx.delay_mix = 1; fx.delay_fb = 0; fx.delay_div = 8; fx.delay_pingpong = 0; fx.delay_damp = 0;
        tl_engine_set_fx(e, &fx); tl_engine_reset(e);
        pos = 0; tl_engine_process(e, S, S, len, &pos, oL, oR, 30000);
        long at = 0; float best = 0; for (long i = 2000; i < 30000; i++) if (fabsf(oL[i]) > best) { best = fabsf(oL[i]); at = i; }
        CHECK(labs(at - 13000) <= 1, "Delay 1/8 trifft bei %ld (soll 13000), Pegel %.2f", at, best);
        // Alle Effekte voll auf Rauschen: endlich, begrenzt
        unsigned r = 1; for (long i = 0; i < len; i++) { r = r * 1103515245u + 12345u; S[i] = ((r >> 8) & 0xFFFF) / 65536.f - 0.5f; }
        tl_fx_default(&fx);
        fx.filter_mix = 1; fx.filter_cutoff = 2000; fx.filter_res = 1; fx.drive = 1; fx.chorus_mix = 1; fx.phaser_mix = 1; fx.phaser_fb = 0.9f;
        fx.delay_mix = 1; fx.delay_fb = 0.95f; fx.reverb_mix = 1; fx.reverb_size = 1;
        tl_engine_set_fx(e, &fx); tl_engine_reset(e);
        pos = 0;
        clock_t t0 = clock();
        for (int rep = 0; rep < 4; rep++) tl_engine_process(e, S, S, len, &pos, oL + rep * len, oR + rep * len, (int)len);
        double secs = (double)(clock() - t0) / CLOCKS_PER_SEC;
        CHECK(finite_all(oL, len * 4) && peak(oL, len * 4) < 20, "alle 6 Effekte voll + max. Rückkopplung: stabil (Spitze %.2f)", peak(oL, len * 4));
        CHECK(secs < 16.0 / 20, "Echtzeitfaktor mit allen Effekten: %.0fx (16 s Audio in %.3f s)", 16.0 / secs, secs);
        // Zufalls-FX
        int okr = 1; for (unsigned sd = 1; sd < 30; sd++) { tl_fx_randomize(&fx, -1, 1, sd); tl_engine_set_fx(e, &fx); tl_engine_reset(e); pos = 0; tl_engine_process(e, S, S, len, &pos, oL, oR, 20000); okr &= finite_all(oL, 20000) && peak(oL, 20000) < 20; }
        CHECK(okr, "30 zufällige FX-Einstellungen stabil");
        free(S);
        tl_fx_default(&fx); tl_engine_set_fx(e, &fx); tl_engine_reset(e);
    }

    printf("Offline-Render\n");
    {
        float *S = malloc(sizeof(float) * len); sine(S, len, 250, 0.4f);   // 250 Hz passt exakt in 4 s
        TLFXParams fx; tl_fx_default(&fx); fx.reverb_mix = 0.5f; fx.delay_mix = 0.4f; fx.delay_fb = 0.6f;
        tl_engine_set_fx(e, &fx);
        tl_engine_render(e, S, S, len, oL, oR);
        float seam = fabsf(oL[0] - oL[len - 1]), nat = maxdiff(oL, len);
        CHECK(seam <= nat * 1.05f, "Loop mit Delay/Reverb-Fahne nahtlos (Naht %.4f, sonst max %.4f)", seam, nat);
        tl_fx_default(&fx); tl_engine_set_fx(e, &fx);
        free(S);
    }

    printf("Sampler\n");
    {
        TLSamplerParams sp; tl_sampler_default(&sp);
        sp.enabled = 1; sp.mode = 0; sp.pad[0] = 2; sp.vel[0] = 1; sp.loop_level = 0;
        tl_engine_set_slice_count(e, 16);
        tl_engine_set_sampler(e, &sp); tl_engine_reset(e);
        long pos = 0; tl_engine_process(e, L, R, len, &pos, oL, oR, 20000);
        long sl = len / 16;
        CHECK(fabsf(oL[500] - L[2 * sl + 500]) < 1e-3, "Step 1 spielt Pad 3 (%.4f vs %.4f)", oL[500], L[2 * sl + 500]);
        CHECK(fabsf(oL[14000]) < 1e-6, "nach dem Slice-Ende und in Pausen-Steps still");
        // Melody: +12 Halbtöne = doppelte Geschwindigkeit
        sp.mode = 1; sp.pitch[0] = 12; tl_engine_set_sampler(e, &sp); tl_engine_reset(e);
        pos = 0; tl_engine_process(e, L, R, len, &pos, oL, oR, 20000);
        CHECK(fabsf(oL[1000] - L[2 * sl + 2000]) < 1e-3, "Melody +12 spielt doppelt so schnell");
        // Swing verschiebt ungerade Steps
        sp.mode = 0; sp.pitch[0] = 0; sp.pad[0] = -1; sp.pad[1] = 0; sp.swing = 0.5f;
        tl_engine_set_sampler(e, &sp); tl_engine_reset(e);
        pos = 0; tl_engine_process(e, L, R, len, &pos, oL, oR, 20000);
        long first = -1; for (long i = 0; i < 20000; i++) if (fabsf(oL[i]) > 1e-6) { first = i; break; }
        CHECK(labs(first - (6000 + 3000)) <= 1, "Swing 50 %%: Step 2 startet bei %ld (soll 9000)", first);
        sp.enabled = 0; tl_engine_set_sampler(e, &sp);
    }

    tl_engine_free(e);
    free(L); free(R); free(oL); free(oR);
    printf(fails ? "FAIL (%d)\n" : "PASS\n", fails);
    return fails != 0;
}
