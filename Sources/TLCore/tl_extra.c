// TLCore-Extras – siehe tl_extra.h
#include "tl_extra.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* ================================================================ MIDI */

typedef struct { long t; int on; int note; int vel; } Ev;

static int ev_cmp(const void *a, const void *b) {
    const Ev *x = a, *y = b;
    if (x->t != y->t) return x->t < y->t ? -1 : 1;
    return x->on - y->on;            // Note-Off vor Note-On
}

static int put_vlq(unsigned char *b, int cap, int pos, unsigned long v) {
    unsigned char tmp[5]; int n = 0;
    tmp[n++] = v & 0x7F;
    while ((v >>= 7)) tmp[n++] = 0x80 | (v & 0x7F);
    for (int i = n - 1; i >= 0; i--) { if (b && pos < cap) b[pos] = tmp[i]; pos++; }
    return pos;
}

static int put(unsigned char *b, int cap, int pos, int byte) { if (b && pos < cap) b[pos] = (unsigned char)byte; return pos + 1; }

int tl_midi_write(const TLSamplerParams *p, double bpm, int bars, unsigned char *buf, int cap) {
    const int PPQ = 96, STEP = PPQ / 4;
    if (bars < 1) bars = 1;
    if (bars > 64) bars = 64;
    Ev *ev = (Ev *)malloc(sizeof(Ev) * TL_SEQ_STEPS * 3 * 2 * bars);
    if (!ev) return 0;
    int ne = 0;
    for (int bar = 0; bar < bars; bar++) {
        for (int s = 0; s < TL_SEQ_STEPS; s++) {
            if (p->pad[s] < 0) continue;
            long t0 = (long)bar * 16 * STEP + s * STEP + ((s & 1) ? (long)lround(p->swing * STEP) : 0);
            long dur = STEP - 2;
            int vel = (int)lround(p->vel[s] * 127); vel = vel < 1 ? 1 : vel > 127 ? 127 : vel;
            int notes[3], nn = 0;
            if (p->mode == 0) notes[nn++] = 36 + p->pad[s] + (int)lround(p->pitch[s]);
            else if (p->mode == 1) notes[nn++] = 60 + (int)lround(p->pitch[s]);
            else for (int k = 0; k < 3; k++) notes[nn++] = 60 + (int)lround(p->pitch[s]) + p->chord[s][k];
            for (int k = 0; k < nn; k++) {
                int note = notes[k] < 0 ? 0 : notes[k] > 127 ? 127 : notes[k];
                ev[ne++] = (Ev){t0, 1, note, vel};
                ev[ne++] = (Ev){t0 + dur, 0, note, 0};
            }
        }
    }
    qsort(ev, ne, sizeof(Ev), ev_cmp);

    // Track zusammenbauen
    int pos = 0;
    unsigned char *b = buf;
    pos = put(b, cap, pos, 'M'); pos = put(b, cap, pos, 'T'); pos = put(b, cap, pos, 'h'); pos = put(b, cap, pos, 'd');
    pos = put(b, cap, pos, 0); pos = put(b, cap, pos, 0); pos = put(b, cap, pos, 0); pos = put(b, cap, pos, 6);
    pos = put(b, cap, pos, 0); pos = put(b, cap, pos, 0);      // Format 0
    pos = put(b, cap, pos, 0); pos = put(b, cap, pos, 1);      // 1 Track
    pos = put(b, cap, pos, PPQ >> 8); pos = put(b, cap, pos, PPQ & 0xFF);
    pos = put(b, cap, pos, 'M'); pos = put(b, cap, pos, 'T'); pos = put(b, cap, pos, 'r'); pos = put(b, cap, pos, 'k');
    int len_pos = pos; pos += 4;
    int start = pos;
    // Tempo
    unsigned long uspq = (unsigned long)lround(60000000.0 / (bpm > 0 ? bpm : 120));
    pos = put_vlq(b, cap, pos, 0); pos = put(b, cap, pos, 0xFF); pos = put(b, cap, pos, 0x51); pos = put(b, cap, pos, 3);
    pos = put(b, cap, pos, (int)(uspq >> 16) & 0xFF); pos = put(b, cap, pos, (int)(uspq >> 8) & 0xFF); pos = put(b, cap, pos, (int)uspq & 0xFF);
    // Taktart 4/4
    pos = put_vlq(b, cap, pos, 0); pos = put(b, cap, pos, 0xFF); pos = put(b, cap, pos, 0x58); pos = put(b, cap, pos, 4);
    pos = put(b, cap, pos, 4); pos = put(b, cap, pos, 2); pos = put(b, cap, pos, 24); pos = put(b, cap, pos, 8);
    // Name
    const char *name = "L00P//TH13F";
    pos = put_vlq(b, cap, pos, 0); pos = put(b, cap, pos, 0xFF); pos = put(b, cap, pos, 0x03); pos = put(b, cap, pos, (int)strlen(name));
    for (const char *c = name; *c; c++) pos = put(b, cap, pos, *c);
    long last = 0;
    int ch = p->mode == 0 ? 9 : 0;   // Rhythm auf Kanal 10
    for (int i = 0; i < ne; i++) {
        pos = put_vlq(b, cap, pos, (unsigned long)(ev[i].t - last));
        last = ev[i].t;
        pos = put(b, cap, pos, (ev[i].on ? 0x90 : 0x80) | ch);
        pos = put(b, cap, pos, ev[i].note);
        pos = put(b, cap, pos, ev[i].vel);
    }
    // Ende am Taktende
    long end = (long)bars * 16 * STEP;
    pos = put_vlq(b, cap, pos, (unsigned long)(end > last ? end - last : 0));
    pos = put(b, cap, pos, 0xFF); pos = put(b, cap, pos, 0x2F); pos = put(b, cap, pos, 0);
    int tl = pos - start;
    if (b && len_pos + 4 <= cap) { b[len_pos] = (tl >> 24) & 0xFF; b[len_pos + 1] = (tl >> 16) & 0xFF; b[len_pos + 2] = (tl >> 8) & 0xFF; b[len_pos + 3] = tl & 0xFF; }
    free(ev);
    if (b && pos > cap) return 0;
    return pos;
}

/* =============================================================== Stems */

static void fft_c(float *re, float *im, int n, int inverse) {
    for (int i = 1, j = 0; i < n; i++) {
        int bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) { float t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
    }
    for (int len = 2; len <= n; len <<= 1) {
        double ang = (inverse ? 2.0 : -2.0) * M_PI / len;
        float wr = (float)cos(ang), wi = (float)sin(ang);
        for (int i = 0; i < n; i += len) {
            float cr = 1.f, ci = 0.f;
            for (int k = 0; k < len / 2; k++) {
                int a = i + k, b = a + len / 2;
                float xr = re[b] * cr - im[b] * ci, xi = re[b] * ci + im[b] * cr;
                re[b] = re[a] - xr; im[b] = im[a] - xi; re[a] += xr; im[a] += xi;
                float ncr = cr * wr - ci * wi; ci = cr * wi + ci * wr; cr = ncr;
            }
        }
    }
    if (inverse) for (int i = 0; i < n; i++) { re[i] /= n; im[i] /= n; }
}

static float median17(float *v, int n) {  // Insertion-Sort für kleine n
    for (int i = 1; i < n; i++) { float x = v[i]; int j = i - 1; while (j >= 0 && v[j] > x) { v[j + 1] = v[j]; j--; } v[j + 1] = x; }
    return v[n / 2];
}

static float ramp(double f, double a, double b) {   // 0 unter a, 1 über b, Cosinus dazwischen
    if (f <= a) return 0.f;
    if (f >= b) return 1.f;
    return (float)(0.5 - 0.5 * cos(M_PI * (f - a) / (b - a)));
}

int tl_stems(const float *L, const float *R, int n, int sr, float *const *out, tl_progress_fn progress, void *ctx) {
    const int N = 2048, H = 512, B = N / 2 + 1, MED = 17;
    if (!L || !out || n <= 0) return -1;
    if (!R) R = L;
    int frames = (n + N) / H + 1;
    size_t cells = (size_t)frames * B;
    float *lr = malloc(sizeof(float) * cells), *li = malloc(sizeof(float) * cells);
    float *rr = malloc(sizeof(float) * cells), *ri = malloc(sizeof(float) * cells);
    float *mag = malloc(sizeof(float) * cells);
    float *mh = malloc(sizeof(float) * cells);
    float *mv = malloc(sizeof(float) * cells);
    float *win = malloc(sizeof(float) * N), *re = malloc(sizeof(float) * N), *im = malloc(sizeof(float) * N);
    float *acc[3][2]; int ok = lr && li && rr && ri && mag && mh && mv && win && re && im;
    for (int s = 0; s < 3; s++) for (int c = 0; c < 2; c++) { acc[s][c] = calloc((size_t)n + 2 * N, sizeof(float)); ok &= acc[s][c] != NULL; }
    if (!ok) {
        free(lr); free(li); free(rr); free(ri); free(mag); free(mh); free(mv); free(win); free(re); free(im);
        for (int s = 0; s < 3; s++) for (int c = 0; c < 2; c++) free(acc[s][c]);
        return -2;
    }
    for (int i = 0; i < N; i++) win[i] = (float)(0.5 - 0.5 * cos(2 * M_PI * i / N));   // periodisches Hann

    // ---- Analyse (Frames zentriert auf f*H - N/2)
    for (int f = 0; f < frames; f++) {
        for (int ch = 0; ch < 2; ch++) {
            const float *x = ch ? R : L;
            for (int i = 0; i < N; i++) { long k = (long)f * H - N / 2 + i; re[i] = (k >= 0 && k < n) ? x[k] * win[i] : 0; im[i] = 0; }
            fft_c(re, im, N, 0);
            float *dr = ch ? rr : lr, *di = ch ? ri : li;
            memcpy(dr + (size_t)f * B, re, sizeof(float) * B);
            memcpy(di + (size_t)f * B, im, sizeof(float) * B);
        }
        size_t o = (size_t)f * B;
        for (int k = 0; k < B; k++)
            mag[o + k] = sqrtf(lr[o + k] * lr[o + k] + li[o + k] * li[o + k] + rr[o + k] * rr[o + k] + ri[o + k] * ri[o + k]);
        if (progress && (f & 255) == 0) progress(0.25 * f / frames, ctx);
    }

    // ---- HPSS: Median quer (Zeit) = harmonisch, Median längs (Frequenz) = perkussiv
    float tmp[MED];
    for (int f = 0; f < frames; f++) {
        size_t o = (size_t)f * B;
        for (int k = 0; k < B; k++) {
            int c = 0;
            for (int d = -MED / 2; d <= MED / 2; d++) { int ff = f + d; if (ff >= 0 && ff < frames) tmp[c++] = mag[(size_t)ff * B + k]; }
            float h = median17(tmp, c);
            c = 0;
            for (int d = -MED / 2; d <= MED / 2; d++) { int kk = k + d; if (kk >= 0 && kk < B) tmp[c++] = mag[o + kk]; }
            float p = median17(tmp, c);
            float h2 = h * h, p2 = p * p;
            mh[o + k] = (h2 + p2) > 1e-20f ? h2 / (h2 + p2) : 0.5f;
        }
        if (progress && (f & 127) == 0) progress(0.25 + 0.45 * f / frames, ctx);
    }

    // ---- Vocal-Maske: harmonisch, Stimmband, Mitte des Stereobilds (geglättet)
    double binhz = (double)sr / N;
    for (int f = 0; f < frames; f++) {
        size_t o = (size_t)f * B;
        for (int k = 0; k < B; k++) {
            float mr = 0.5f * (lr[o + k] + rr[o + k]), mi = 0.5f * (li[o + k] + ri[o + k]);
            float sr_ = 0.5f * (lr[o + k] - rr[o + k]), si = 0.5f * (li[o + k] - ri[o + k]);
            float pm = mr * mr + mi * mi, ps = sr_ * sr_ + si * si;
            float c = pm + ps > 1e-20f ? pm / (pm + ps) : 0;
            float cw = c < 0.75f ? 0 : (c - 0.75f) / 0.25f;
            double hz = k * binhz;
            float band = ramp(hz, 160, 260) * (1.f - ramp(hz, 6000, 9000));
            mv[o + k] = mh[o + k] * band * cw;
        }
    }
    // 3x3-Glättung gegen "musical noise"
    float *mv2 = mag;   // Speicher wiederverwenden
    for (int f = 0; f < frames; f++) for (int k = 0; k < B; k++) {
        float s = 0; int c = 0;
        for (int df = -1; df <= 1; df++) for (int dk = -1; dk <= 1; dk++) {
            int ff = f + df, kk = k + dk;
            if (ff >= 0 && ff < frames && kk >= 0 && kk < B) { s += mv[(size_t)ff * B + kk]; c++; }
        }
        mv2[(size_t)f * B + k] = s / c;
    }

    // ---- Synthese: Drums, Bass, Vocals; Overlap-Add mit Hann² (Summe = 1,5)
    const float norm = 1.f / 1.5f;
    for (int f = 0; f < frames; f++) {
        size_t o = (size_t)f * B;
        for (int s = 0; s < 3; s++) {
            for (int ch = 0; ch < 2; ch++) {
                const float *sr0 = ch ? rr : lr, *si0 = ch ? ri : li;
                for (int k = 0; k < B; k++) {
                    double hz = k * binhz;
                    float h = mh[o + k], m;
                    float xr = sr0[o + k], xi = si0[o + k];
                    if (s == 0) m = 1.f - h;                                   // Drums
                    else if (s == 1) m = h * (1.f - ramp(hz, 110, 190));       // Bass
                    else {                                                     // Vocals aus der Mitte
                        m = mv2[o + k];
                        xr = 0.5f * (lr[o + k] + rr[o + k]); xi = 0.5f * (li[o + k] + ri[o + k]);
                    }
                    re[k] = xr * m; im[k] = xi * m;
                }
                for (int k = 1; k < N / 2; k++) { re[N - k] = re[k]; im[N - k] = -im[k]; }
                fft_c(re, im, N, 1);
                long base = (long)f * H - N / 2;
                for (int i = 0; i < N; i++) {
                    long t = base + i;
                    if (t >= 0 && t < n) acc[s][ch][t] += re[i] * win[i] * norm;
                }
            }
        }
        if (progress && (f & 127) == 0) progress(0.7 + 0.3 * f / frames, ctx);
    }

    // ---- Ausgabe; Other = Original minus Rest (Summe exakt)
    for (int ch = 0; ch < 2; ch++) {
        const float *x = ch ? R : L;
        for (int i = 0; i < n; i++) {
            float d = acc[0][ch][i], b = acc[1][ch][i], v = acc[2][ch][i];
            if (out[0 + ch]) out[0 + ch][i] = d;
            if (out[2 + ch]) out[2 + ch][i] = b;
            if (out[4 + ch]) out[4 + ch][i] = v;
            if (out[6 + ch]) out[6 + ch][i] = x[i] - d - b - v;
        }
    }
    if (progress) progress(1.0, ctx);
    free(lr); free(li); free(rr); free(ri); free(mag); free(mh); free(mv); free(win); free(re); free(im);
    for (int s = 0; s < 3; s++) for (int c = 0; c < 2; c++) free(acc[s][c]);
    return 0;
}
