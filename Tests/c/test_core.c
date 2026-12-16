// Tests für TLCore: synthetische Tracks mit bekanntem Tempo, Downbeat, Tonart.
// gcc -O2 -I../../Sources/TLCore/include test_core.c ../../Sources/TLCore/tl_core.c -lm
#include "tl_core.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define SR 48000
static unsigned rs = 12345;
static float rnd(void) { rs = rs * 1103515245u + 12345u; return ((rs >> 8) & 0xFFFF) / 32768.f - 1.f; }
static double mtof(double m) { return 440.0 * pow(2.0, (m - 69) / 12.0); }

// Erzeugt Track; gibt Position des ersten Downbeats nach dem Schnitt zurück.
static double synth(float *x, int n, double bpm, int root, int minor, double crop_beats, int with_bass) {
    memset(x, 0, sizeof(float) * n);
    double beat = 60.0 * SR / bpm;
    double crop = crop_beats * beat;               // so viel vom Anfang abschneiden
    int scale_maj[7] = {0,2,4,5,7,9,11}, scale_min[7] = {0,2,3,5,7,8,10};
    int *sc = minor ? scale_min : scale_maj;
    int prog[4] = {0, 5, 3, 4};                    // Stufen I/i – vi/VI – IV/iv – V/v
    int total_beats = (int)((n + crop) / beat) + 2;
    for (int b = 0; b < total_beats; b++) {
        double t0 = b * beat - crop;
        int bar = b / 4, inbar = b % 4;
        int deg = prog[bar % 4];
        // Kick auf jedem Beat
        for (int i = 0; i < (int)(0.25 * SR); i++) {
            long k = (long)(t0 + i); if (k < 0 || k >= n) continue;
            double t = (double)i / SR;
            double f = 50 + 120 * exp(-t * 40);
            x[k] += 0.8f * (float)(sin(2 * M_PI * f * t) * exp(-t * 12));
        }
        // Snare auf 2 und 4
        if (inbar == 1 || inbar == 3)
            for (int i = 0; i < (int)(0.15 * SR); i++) {
                long k = (long)(t0 + i); if (k < 0 || k >= n) continue;
                x[k] += 0.35f * rnd() * (float)exp(-(double)i / SR * 30);
            }
        // Hats auf Achteln
        for (int h = 0; h < 2; h++)
            for (int i = 0; i < (int)(0.04 * SR); i++) {
                long k = (long)(t0 + h * beat / 2 + i); if (k < 0 || k >= n) continue;
                float v = rnd(); static float pv = 0; float hp = v - pv; pv = v;
                x[k] += 0.12f * hp * (float)exp(-(double)i / SR * 90);
            }
        // Bass: Grundton der Stufe auf der Eins (lang)
        if (with_bass && inbar == 0)
            for (int i = 0; i < (int)(beat * 2); i++) {
                long k = (long)(t0 + i); if (k < 0 || k >= n) continue;
                double f = mtof(36 + root + sc[deg % 7]);
                double t = (double)i / SR;
                x[k] += 0.5f * (float)(sin(2 * M_PI * f * t) * exp(-t * 1.5));
            }
        // Pad: Dreiklang der Stufe, pro Takt
        if (inbar == 0)
            for (int v = 0; v < 3; v++) {
                int d = deg + 2 * v;
                int midi = 60 + root + sc[d % 7] + 12 * (d / 7);
                double f = mtof(midi);
                for (int i = 0; i < (int)(beat * 4); i++) {
                    long k = (long)(t0 + i); if (k < 0 || k >= n) continue;
                    double t = (double)i / SR;
                    double env = fmin(1.0, t * 20) * exp(-t * 0.6);
                    x[k] += 0.08f * (float)(env * (sin(2 * M_PI * f * t) + 0.3 * sin(4 * M_PI * f * t)));
                }
            }
    }
    // erster Downbeat nach Schnitt
    double bar = 4 * beat;
    double first = ceil(crop / bar) * bar - crop;
    return first;
}

int main(int argc, char **argv) {
    struct { double bpm; int root, minor; double crop; } cases[] = {
        {121, 9, 0, 2.3}, {127, 9, 1, 1.0}, {95, 6, 0, 3.6}, {140, 2, 1, 0.4},
        {86.5, 0, 0, 2.0}, {174, 4, 1, 1.7}, {110, 5, 0, 0.0}, {132, 1, 1, 2.9},
        {100, 7, 0, 1.2}, {75, 10, 1, 3.1},
    };
    int nc = sizeof(cases) / sizeof(cases[0]);
    int n = SR * 20;
    float *x = malloc(sizeof(float) * n);
    int ok_t = 0, ok_d = 0, ok_k = 0;
    for (int c = 0; c < nc; c++) {
        double db = synth(x, n, cases[c].bpm, cases[c].root, cases[c].minor, cases[c].crop, 1);
        TLAnalysis a;
        int r = tl_analyze(x, n, SR, 0, 0, &a);
        char kn[16], kt[16];
        tl_key_name(a.key_root, a.key_minor, kn, 16);
        tl_key_name(cases[c].root, cases[c].minor, kt, 16);
        double bar = a.beat_period * 4;
        double derr = fmod(fabs(a.first_downbeat - db) + bar / 2, bar) - bar / 2; // modulo Takt
        int t_ok = fabs(a.bpm - cases[c].bpm) < 0.25;
        int d_ok = fabs(derr) < 0.008 * SR;
        int k_ok = a.key_root == cases[c].root && a.key_minor == cases[c].minor;
        ok_t += t_ok; ok_d += d_ok; ok_k += k_ok;
        printf("r=%d  soll %6.2f bpm %-7s | ist %6.2f bpm (conf %.2f)  downbeat-fehler %+6.1f ms  key %-7s (conf %.2f)  %s%s%s\n",
               r, cases[c].bpm, kt, a.bpm, a.tempo_confidence, derr * 1000.0 / SR, kn, a.key_confidence,
               t_ok ? "T" : "t", d_ok ? "D" : "d", k_ok ? "K" : "k");
    }
    printf("Tempo %d/%d  Downbeat %d/%d  Tonart %d/%d\n", ok_t, nc, ok_d, nc, ok_k, nc);

    // Härtere Fälle: ohne Bass + Rauschen (-20 dB), nur Tempo/Tonart
    int hard_ok = 0;
    for (int c = 0; c < nc; c++) {
        synth(x, n, cases[c].bpm, cases[c].root, cases[c].minor, cases[c].crop, 0);
        for (int i = 0; i < n; i++) x[i] += 0.1f * rnd();
        TLAnalysis a; tl_analyze(x, n, SR, 0, 0, &a);
        int ok = fabs(a.bpm - cases[c].bpm) < 0.25 && a.key_root == cases[c].root && a.key_minor == cases[c].minor;
        hard_ok += ok;
        if (!ok) printf("  hart: soll %.2f/%d%s ist %.2f/%d%s\n", cases[c].bpm, cases[c].root, cases[c].minor ? "m" : "",
                        a.bpm, a.key_root, a.key_minor ? "m" : "");
    }
    printf("Hart (ohne Bass, Rauschen): %d/%d\n", hard_ok, nc);

    // Loop-Schnitt: Länge exakt, Naht ohne Sprung
    synth(x, n, 120, 9, 1, 0, 1);
    TLAnalysis a; tl_analyze(x, n, SR, 0, 0, &a);
    long len = (long)llround(tl_loop_length(a.bpm, SR, 2, 4));
    float *oL = malloc(sizeof(float) * len), *oR = malloc(sizeof(float) * len);
    double st = tl_snap_to_grid(&a, 3.3 * SR, 4, 1);
    long s = tl_cut_loop(x, x, n, SR, st, len, 2.0, 5.0, oL, oR);
    // Mit Überblendung muss der Übergang Ende->Anfang exakt dem natürlichen
    // Signalverlauf hinter dem Loopende entsprechen (keine künstliche Stufe).
    float jump = fabsf((oL[0] - oL[len - 1]) - (x[s + len] - x[s + len - 1]));
    printf("Loop: start %ld (Raster %.0f, Abw. %.2f ms) len %ld (soll %.1f)  Naht-Abweichung %.6f\n",
           s, st, (s - st) * 1000.0 / SR, len, tl_loop_length(120, SR, 2, 4), jump);
    int fail = (ok_t < nc) || (ok_d < nc - 1) || (ok_k < nc - 1) || jump > 1e-4f || len != 192000;

    if (argc > 1) {  // echte Datei (f32le mono 48k)
        FILE *f = fopen(argv[1], "rb");
        if (f) {
            fseek(f, 0, SEEK_END); long bytes = ftell(f); fseek(f, 0, SEEK_SET);
            int m = (int)(bytes / 4); float *y = malloc(bytes);
            if (fread(y, 4, m, f) != (size_t)m) m = 0;
            fclose(f);
            int seg = SR * 20;
            for (int off = 0; off + seg <= m; off += seg) {
                TLAnalysis b; tl_analyze(y + off, seg, SR, 0, 0, &b);
                char kn[16]; tl_key_name(b.key_root, b.key_minor, kn, 16);
                printf("  %s @%3ds: %6.2f bpm (conf %.2f)  %s (conf %.2f)\n", argv[1], off / SR, b.bpm, b.tempo_confidence, kn, b.key_confidence);
            }
            free(y);
        }
    }
    free(x); free(oL); free(oR);
    printf(fail ? "FAIL\n" : "PASS\n");
    return fail;
}
