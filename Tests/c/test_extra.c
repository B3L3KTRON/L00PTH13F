// Tests: MIDI-Export und Stem-Trennung
#include "tl_extra.h"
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

static double dot(const float *a, const float *b, int n) { double s = 0; for (int i = 0; i < n; i++) s += (double)a[i] * b[i]; return s; }

// Mini-SMF-Parser: zählt Note-On-Events eines Status-Bytes
static void count_notes(const unsigned char *b, int n, int status, int *ons, int *c36, int *c37, int *v64) {
    *ons = *c36 = *c37 = *v64 = 0;
    int i = 22;
    while (i < n) {
        while (b[i] & 0x80) i++;    // Delta-Zeit (VLQ)
        i++;
        int st = b[i++];
        if (st == 0xFF) { i++; int len = b[i++]; i += len; continue; }
        int note = b[i++], vel = b[i++];
        if (st == status) { (*ons)++; if (note == 36) (*c36)++; if (note == 37) { (*c37)++; if (vel == 64) (*v64)++; } }
    }
}

int main(void) {
    printf("MIDI-Export\n");
    {
        TLSamplerParams p; tl_sampler_default(&p);
        p.mode = 0; p.pad[0] = 0; p.pad[4] = 1; p.pad[8] = 0; p.pad[12] = 1; p.vel[4] = 0.5f;
        int need = tl_midi_write(&p, 121, 2, NULL, 0);
        unsigned char *b = malloc(need);
        int got = tl_midi_write(&p, 121, 2, b, need);
        CHECK(got == need && memcmp(b, "MThd", 4) == 0 && memcmp(b + 14, "MTrk", 4) == 0, "gültiger SMF-Kopf (%d Bytes)", got);
        int tl = (b[18] << 24) | (b[19] << 16) | (b[20] << 8) | b[21];
        CHECK(22 + tl == got, "Track-Länge stimmt (%d)", tl);
        int ons = 0, kick = 0, snare = 0, v64 = 0;
        count_notes(b, got, 0x99, &ons, &kick, &snare, &v64);
        CHECK(ons == 8 && kick == 4 && snare == 4 && v64 == 2, "2 Takte: 8 Noten auf Kanal 10 (C1/C#1), Velocity übernommen");
        CHECK(b[got - 3] == 0xFF && b[got - 2] == 0x2F && b[got - 1] == 0, "End-of-Track vorhanden");
        free(b);
        p.mode = 2; for (int i = 0; i < 16; i++) { p.chord[i][0] = 0; p.chord[i][1] = 3; p.chord[i][2] = 7; }
        need = tl_midi_write(&p, 121, 1, NULL, 0); b = malloc(need); tl_midi_write(&p, 121, 1, b, need);
        { int k1, k2, k3; count_notes(b, need, 0x90, &ons, &k1, &k2, &k3); }
        CHECK(ons == 12, "Chords: 4 Steps x 3 Töne = %d Noten", ons);
        free(b);
    }

    printf("Stems\n");
    {
        int n = SR * 12;
        float *src[4][2];
        for (int s = 0; s < 4; s++) for (int c = 0; c < 2; c++) src[s][c] = calloc(n, sizeof(float));
        double beat = SR * 0.5;
        unsigned r = 7;
        for (int b = 0; b * beat < n; b++) {
            long t0 = (long)(b * beat);
            for (int i = 0; i < SR / 5 && t0 + i < n; i++) {            // Kick
                double t = (double)i / SR, f = 50 + 110 * exp(-t * 35);
                float v = 0.7f * (float)(sin(2 * M_PI * f * t) * exp(-t * 18));
                src[0][0][t0 + i] += v; src[0][1][t0 + i] += v;
            }
            for (int h = 0; h < 2; h++) for (int i = 0; i < SR / 30; i++) {   // Hats
                long k = t0 + h * (long)(beat / 2) + i; if (k >= n) break;
                r = r * 1103515245u + 12345u; float w = (((r >> 8) & 0xFFFF) / 32768.f - 1.f) * 0.15f * (float)exp(-(double)i / SR * 80);
                src[0][0][k] += w; src[0][1][k] += w * 0.8f;
            }
        }
        double vph = 0;
        for (int i = 0; i < n; i++) {
            double t = (double)i / SR;
            double bf = (int)(t / 2) % 2 ? 55.0 : 73.4;                          // Bass, Mitte
            float bv = 0.35f * (float)sin(2 * M_PI * bf * t);
            src[1][0][i] = bv; src[1][1][i] = bv;
            double vf = 440 * pow(2, (((int)(t / 1.5)) % 3) * 2 / 12.0) * (1 + 0.006 * sin(2 * M_PI * 5.5 * t));  // "Stimme", Mitte, mit Vibrato
            vph += 2 * M_PI * vf / SR;                                                // Phase aufintegrieren
            float vv = 0.18f * (float)(sin(vph) + 0.5 * sin(2 * vph) + 0.25 * sin(3 * vph));
            src[2][0][i] = vv; src[2][1][i] = vv;
            float pl = 0.08f * (float)(sin(2 * M_PI * 329.6 * t) + sin(2 * M_PI * 392.0 * t + 1) + sin(2 * M_PI * 523.3 * t));   // Pad, breit
            float pr = 0.08f * (float)(sin(2 * M_PI * 330.4 * t + 2) + sin(2 * M_PI * 391.2 * t) + sin(2 * M_PI * 524.1 * t + 0.5));
            src[3][0][i] = pl; src[3][1][i] = pr;
        }
        float *L = calloc(n, sizeof(float)), *R = calloc(n, sizeof(float));
        for (int s = 0; s < 4; s++) for (int i = 0; i < n; i++) { L[i] += src[s][0][i]; R[i] += src[s][1][i]; }
        float *outp[8]; for (int k = 0; k < 8; k++) outp[k] = calloc(n, sizeof(float));
        clock_t t0 = clock();
        int rc = tl_stems(L, R, n, SR, outp, NULL, NULL);
        double secs = (double)(clock() - t0) / CLOCKS_PER_SEC;
        CHECK(rc == 0, "Trennung läuft (12 s Audio in %.2f s)", secs);
        double err = 0; for (int i = 0; i < n; i++) { double s = outp[0][i] + outp[2][i] + outp[4][i] + outp[6][i]; err = fmax(err, fabs(s - L[i])); }
        CHECK(err < 1e-5, "Summe aller Stems = Original (max Abw. %.1e)", err);
        const char *names[4] = {"Drums", "Bass", "Vocals", "Other"};
        // Anteil der richtigen Quelle in jedem Stem (Projektion, linker Kanal)
        for (int s = 0; s < 4; s++) {
            double e_st = dot(outp[2 * s], outp[2 * s], n);
            double share[4], best = -1; int bi = 0;
            for (int q = 0; q < 4; q++) { share[q] = dot(outp[2 * s], src[q][0], n) / (e_st + 1e-12); if (share[q] > best) { best = share[q]; bi = q; } }
            double recall = dot(outp[2 * s], src[s][0], n) / dot(src[s][0], src[s][0], n);
            CHECK(bi == s, "%-6s: stärkste Quelle = %-6s (Anteil %.0f %%, erfasst %.0f %% der Quelle)", names[s], names[bi], 100 * share[bi], 100 * recall);
        }
        for (int k = 0; k < 8; k++) free(outp[k]);
        for (int s = 0; s < 4; s++) for (int c = 0; c < 2; c++) free(src[s][c]);
        free(L); free(R);
    }
    printf(fails ? "FAIL (%d)\n" : "PASS\n", fails);
    return fails != 0;
}
