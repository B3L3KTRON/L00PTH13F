// TLCore – siehe tl_core.h
#include "tl_core.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* ------------------------------------------------------------------ FFT */

// In-place radix-2 FFT, n = Zweierpotenz.
static void fft(float *re, float *im, int n) {
    for (int i = 1, j = 0; i < n; i++) {
        int bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) {
            float t = re[i]; re[i] = re[j]; re[j] = t;
            t = im[i]; im[i] = im[j]; im[j] = t;
        }
    }
    for (int len = 2; len <= n; len <<= 1) {
        double ang = -2.0 * M_PI / len;
        float wr = (float)cos(ang), wi = (float)sin(ang);
        for (int i = 0; i < n; i += len) {
            float cr = 1.f, ci = 0.f;
            for (int k = 0; k < len / 2; k++) {
                int a = i + k, b = a + len / 2;
                float xr = re[b] * cr - im[b] * ci;
                float xi = re[b] * ci + im[b] * cr;
                re[b] = re[a] - xr; im[b] = im[a] - xi;
                re[a] += xr;        im[a] += xi;
                float ncr = cr * wr - ci * wi;
                ci = cr * wi + ci * wr; cr = ncr;
            }
        }
    }
}

// Betragsspektren eines Signals; Frames zentriert auf i*hop.
// Rückgabe: Array frames x (fsize/2+1), Aufrufer gibt frei.
static float *stft_mag(const float *x, int n, int fsize, int hop, int *frames_out) {
    int frames = n / hop + 1;
    int bins = fsize / 2 + 1;
    float *mag = (float *)malloc(sizeof(float) * (size_t)frames * bins);
    float *re = (float *)malloc(sizeof(float) * fsize);
    float *im = (float *)malloc(sizeof(float) * fsize);
    float *win = (float *)malloc(sizeof(float) * fsize);
    if (!mag || !re || !im || !win) { free(mag); free(re); free(im); free(win); return NULL; }
    for (int i = 0; i < fsize; i++) win[i] = 0.5f - 0.5f * (float)cos(2.0 * M_PI * i / fsize);
    for (int f = 0; f < frames; f++) {
        int start = f * hop - fsize / 2;
        for (int i = 0; i < fsize; i++) {
            int k = start + i;
            re[i] = (k >= 0 && k < n) ? x[k] * win[i] : 0.f;
            im[i] = 0.f;
        }
        fft(re, im, fsize);
        float *m = mag + (size_t)f * bins;
        for (int b = 0; b < bins; b++) m[b] = sqrtf(re[b] * re[b] + im[b] * im[b]);
    }
    free(re); free(im); free(win);
    *frames_out = frames;
    return mag;
}

/* ------------------------------------------------------- Onset-Hüllkurve */

// Spektraler Fluss (log-komprimiert) zwischen bin_lo..bin_hi, danach
// Hochpass (gleitender Mittelwert abgezogen) und Halbwellengleichrichtung.
static void onset_env(const float *mag, int frames, int bins, int bin_lo, int bin_hi, float *env) {
    env[0] = 0.f;
    for (int f = 1; f < frames; f++) {
        const float *a = mag + (size_t)(f - 1) * bins, *b = mag + (size_t)f * bins;
        double s = 0;
        for (int k = bin_lo; k <= bin_hi && k < bins; k++) {
            double d = log1p(100.0 * b[k]) - log1p(100.0 * a[k]);
            if (d > 0) s += d;
        }
        env[f] = (float)s;
    }
    // gleitenden Mittelwert (~0.5 s bei 94 fps) abziehen
    const int w = 24;
    float *tmp = (float *)malloc(sizeof(float) * frames);
    if (!tmp) return;
    double acc = 0; int cnt = 0;
    for (int f = 0; f < frames && f <= w; f++) { acc += env[f]; cnt++; }
    for (int f = 0; f < frames; f++) {
        float v = env[f] - (float)(acc / cnt);
        tmp[f] = v > 0 ? v : 0;
        int add = f + w + 1, rem = f - w;
        if (add < frames) { acc += env[add]; cnt++; }
        if (rem >= 0) { acc -= env[rem]; cnt--; }
    }
    // leicht glätten (3-Tap)
    for (int f = 0; f < frames; f++) {
        float p = f > 0 ? tmp[f - 1] : tmp[f], q = f + 1 < frames ? tmp[f + 1] : tmp[f];
        env[f] = 0.25f * p + 0.5f * tmp[f] + 0.25f * q;
    }
    free(tmp);
}

static inline double interp(const float *e, int n, double pos) {
    if (pos < 0 || pos >= n - 1) return 0;
    int i = (int)pos; double fr = pos - i;
    return e[i] * (1 - fr) + e[i + 1] * fr;
}

// Mittlere Hüllkurve auf dem Raster phase + k*period.
static double grid_score(const float *e, int n, double period, double phase) {
    double s = 0; int c = 0;
    for (double p = phase; p < n - 1; p += period) { s += interp(e, n, p); c++; }
    return c ? s / c : 0;
}

/* ---------------------------------------------------------------- Tonart */

static const double KK_MAJ[12] = {6.35,2.23,3.48,2.33,4.38,4.09,2.52,5.19,2.39,3.66,2.29,2.88};
static const double KK_MIN[12] = {6.33,2.68,3.52,5.38,2.60,3.53,2.54,4.75,3.98,2.69,3.34,3.17};

static double pearson(const double *a, const double *b, int rot) {
    double ma = 0, mb = 0;
    for (int i = 0; i < 12; i++) { ma += a[i]; mb += b[i]; }
    ma /= 12; mb /= 12;
    double num = 0, da = 0, db = 0;
    for (int i = 0; i < 12; i++) {
        double x = a[(i + rot) % 12] - ma, y = b[i] - mb;
        num += x * y; da += x * x; db += y * y;
    }
    return (da > 0 && db > 0) ? num / sqrt(da * db) : 0;
}

static void detect_key(const float *x, int n, int sr, TLAnalysis *out) {
    const int fsize = 8192, hop = 4096;
    int frames;
    float *mag = stft_mag(x, n, fsize, hop, &frames);
    out->key_root = 0; out->key_minor = 0; out->key_confidence = 0;
    if (!mag) return;
    int bins = fsize / 2 + 1;
    double chroma[12] = {0};
    double binhz = (double)sr / fsize;
    int lo = (int)ceil(100.0 / binhz), hi = (int)floor(2500.0 / binhz);
    if (hi >= bins) hi = bins - 1;
    for (int f = 0; f < frames; f++) {
        const float *m = mag + (size_t)f * bins;
        double c[12] = {0}, mx = 0;
        for (int k = lo; k <= hi; k++) {
            // nur lokale Spektralspitzen zählen -> weniger Leckage
            if (!(m[k] > m[k - 1] && m[k] >= m[k + 1])) continue;
            // parabolische Interpolation der Spitzenfrequenz
            double a = m[k - 1], b = m[k], g = m[k + 1];
            double den = a - 2 * b + g;
            double off = den != 0 ? 0.5 * (a - g) / den : 0;
            double hz = (k + off) * binhz;
            double midi = 69 + 12 * log2(hz / 440.0);
            int pc = ((int)lround(midi) % 12 + 12) % 12;
            c[pc] += b * b;
        }
        for (int i = 0; i < 12; i++) if (c[i] > mx) mx = c[i];
        if (mx <= 0) continue;
        for (int i = 0; i < 12; i++) chroma[i] += sqrt(c[i] / mx);
    }
    free(mag);
    double best = -2, second = -2; int broot = 0, bmin = 0;
    for (int r = 0; r < 12; r++) for (int mo = 0; mo < 2; mo++) {
        double s = pearson(chroma, mo ? KK_MIN : KK_MAJ, r);
        if (s > best) { second = best; best = s; broot = r; bmin = mo; }
        else if (s > second) second = s;
    }
    out->key_root = broot; out->key_minor = bmin;
    double conf = (best - second) * 5.0;
    out->key_confidence = conf < 0 ? 0 : conf > 1 ? 1 : conf;
}

/* ------------------------------------------------------------- Analyse */

int tl_analyze(const float *x, int n, int sr, double min_bpm, double max_bpm, TLAnalysis *out) {
    memset(out, 0, sizeof(*out));
    if (!x || sr <= 0 || n < sr * 4) return -1;
    if (min_bpm <= 0) min_bpm = 70;
    if (max_bpm <= 0) max_bpm = 180;

    const int fsize = 2048, hop = 512;
    const int bins = fsize / 2 + 1;
    int frames;
    float *mag = stft_mag(x, n, fsize, hop, &frames);
    if (!mag) return -2;
    float *env = (float *)malloc(sizeof(float) * frames);
    float *low = (float *)malloc(sizeof(float) * frames);
    float *mid = (float *)malloc(sizeof(float) * frames);
    float *high = (float *)malloc(sizeof(float) * frames);
    if (!env || !low || !mid || !high) { free(mag); free(env); free(low); free(mid); free(high); return -2; }
    double binhz = (double)sr / fsize;
    onset_env(mag, frames, bins, 1, (int)(8000 / binhz), env);
    onset_env(mag, frames, bins, 1, (int)(160 / binhz) + 1, low);
    onset_env(mag, frames, bins, (int)(200 / binhz), (int)(1500 / binhz), mid);
    onset_env(mag, frames, bins, (int)(2500 / binhz), (int)(10000 / binhz), high);
    free(mag);
    const double fps = (double)sr / hop;

    // 1) grobe Periode per Autokorrelation mit Tempo-Prior (log-Gauß um 120)
    int lmin = (int)floor(fps * 60.0 / max_bpm), lmax = (int)ceil(fps * 60.0 / min_bpm);
    if (lmax >= frames / 2) lmax = frames / 2 - 1;
    double bestv = -1, bestl = lmin, sumv = 0; int nv = 0;
    for (int l = lmin; l <= lmax; l++) {
        double r = 0;
        for (int i = 0; i + l < frames; i++) r += (double)env[i] * env[i + l];
        r /= (frames - l);
        double bpm = 60.0 * fps / l;
        double oct = log2(bpm / 120.0);
        double w = exp(-0.5 * oct * oct / (0.9 * 0.9));
        double v = r * w;
        sumv += v; nv++;
        if (v > bestv) { bestv = v; bestl = l; }
    }
    double rough_bpm = 60.0 * fps / bestl;

    // 2) feine Suche: Tempo ±4 %, Phase über eine Periode
    double best_s = -1, best_bpm = rough_bpm, best_ph = 0;
    for (double b = rough_bpm * 0.96; b <= rough_bpm * 1.04; b += 0.02) {
        if (b < min_bpm || b > max_bpm) continue;
        double P = 60.0 * fps / b;
        for (double ph = 0; ph < P; ph += 0.5) {
            double s = grid_score(env, frames, P, ph);
            if (s > best_s) { best_s = s; best_bpm = b; best_ph = ph; }
        }
    }
    // Studio-Tempi sind meist ganzzahlig -> sanft einrasten
    double rb = round(best_bpm);
    if (fabs(best_bpm - rb) < 0.15) {
        double P = 60.0 * fps / rb, bs = -1, bp = 0;
        for (double ph = 0; ph < P; ph += 0.25) {
            double s = grid_score(env, frames, P, ph);
            if (s > bs) { bs = s; bp = ph; }
        }
        if (bs >= best_s * 0.97) { best_bpm = rb; best_ph = bp; best_s = bs; }
    }
    double P = 60.0 * fps / best_bpm;

    // Oktav-Korrektur über das Bassband:
    //  schnelles Tempo, aber jeder zweite Schlag ohne Bass -> halbieren
    //  langsames Tempo, aber Bass auch auf den Zwischenschlägen -> verdoppeln
    {
        double even = fmax(grid_score(low, frames, 2 * P, best_ph), grid_score(low, frames, 2 * P, best_ph + P));
        double odd  = fmin(grid_score(low, frames, 2 * P, best_ph), grid_score(low, frames, 2 * P, best_ph + P));
        double on  = grid_score(low, frames, P, best_ph);
        double off = grid_score(low, frames, P, best_ph + P / 2);
        if (best_bpm > 115 && best_bpm / 2 >= min_bpm && even > 0 && odd < 0.3 * even) {
            if (grid_score(low, frames, 2 * P, best_ph + P) > grid_score(low, frames, 2 * P, best_ph)) best_ph += P;
            best_bpm /= 2; P *= 2;
        } else if (best_bpm < 100 && best_bpm * 2 <= max_bpm && on > 0 && off > 0.7 * on) {
            best_bpm *= 2; P /= 2;
            while (best_ph >= P) best_ph -= P;
        }
    }

    double mean_env = 0;
    for (int i = 0; i < frames; i++) mean_env += env[i];
    mean_env /= frames;
    out->tempo_confidence = mean_env > 0 ? fmin(1.0, (best_s / mean_env - 1.0) / 3.0) : 0;
    if (out->tempo_confidence < 0) out->tempo_confidence = 0;

    // 3) Downbeat: Bass- und Harmoniewechsel zählen, Backbeat (Snare auf
    //    2 und 4, hohes Band) zählt dagegen. Jedes Band wird über die vier
    //    Phasen normiert, damit kein Band nur wegen seiner Lautstärke gewinnt.
    int best_m = 0;
    {
        double sl[4], sm[4], sh[4], ml = 0, mm = 0, mh = 0;
        for (int m = 0; m < 4; m++) {
            double ph = best_ph + m * P;
            sl[m] = grid_score(low, frames, P * 4, ph);
            sm[m] = grid_score(mid, frames, P * 4, ph);
            sh[m] = grid_score(high, frames, P * 4, ph);
            ml += sl[m]; mm += sm[m]; mh += sh[m];
        }
        double best_ms = -1e30;
        for (int m = 0; m < 4; m++) {
            double s = (ml > 0 ? sl[m] / ml : 0) + (mm > 0 ? sm[m] / mm : 0) - 0.7 * (mh > 0 ? sh[m] / mh : 0);
            if (s > best_ms) { best_ms = s; best_m = m; }
        }
    }
    free(env); free(low); free(mid); free(high);

    // 4) Feinjustage des Rasters auf Sample-Ebene (Hüllkurve mit 64er-Hop)
    double period = 60.0 * sr / best_bpm;
    double phase = best_ph * hop;
    {
        const int fh = 64, wn = 256;
        int nf = n / fh;
        float *fe = (float *)malloc(sizeof(float) * nf);
        if (fe) {
            double prev = 0;
            for (int f = 0; f < nf; f++) {
                double e = 0; int s0 = f * fh;
                for (int i = 0; i < wn && s0 + i < n; i++) e += (double)x[s0 + i] * x[s0 + i];
                e = log1p(1000.0 * e / wn);
                double d = e - prev; prev = e;
                fe[f] = d > 0 ? (float)d : 0;
            }
            double bshift = 0, bs = -1;
            // Frame f springt, sobald der Einsatz das Fenster
            // [f*fh, f*fh+wn) gerade betritt -> Rasterposition p gehört zu
            // Frame (p - (wn - fh)) / fh (am Einzel-Kick gemessen).
            for (double sh = -1.5 * hop; sh <= 1.5 * hop; sh += fh / 4.0) {
                double s = grid_score(fe, nf, period / fh, (phase + sh - (wn - fh)) / fh);
                if (s > bs) { bs = s; bshift = sh; }
            }
            phase += bshift;
            free(fe);
        }
    }
    // Downbeat VOR dem Umbrechen der Phase bestimmen, sonst verrutscht er
    // um einen Schlag, wenn die Feinjustage über die Beatgrenze schiebt.
    double bar = 4 * period;
    double db = fmod(phase + best_m * period, bar);
    if (db < 0) db += bar;
    phase = fmod(phase, period);
    if (phase < 0) phase += period;

    out->bpm = best_bpm;
    out->beat_period = period;
    out->first_beat = phase;
    out->first_downbeat = db;

    detect_key(x, n, sr, out);
    return 0;
}

double tl_loop_length(double bpm, int sr, int bars, int bpb) {
    if (bpm <= 0) return 0;
    return 60.0 * sr / bpm * bars * bpb;
}

double tl_snap_to_grid(const TLAnalysis *a, double pos, int bpb, int downbeat_only) {
    if (!a || a->beat_period <= 0) return pos;
    double step = downbeat_only ? a->beat_period * (bpb > 0 ? bpb : 4) : a->beat_period;
    double origin = downbeat_only ? a->first_downbeat : a->first_beat;
    double k = round((pos - origin) / step);
    double p = origin + k * step;
    if (p < 0) p += step * ceil(-p / step);
    return p;
}

long tl_cut_loop(const float *L, const float *R, long n, int sr, double start, long len,
                 double snap_ms, double xfade_ms, float *oL, float *oR) {
    if (!L || !oL || len <= 0 || len > n) return -1;
    if (!R) R = L;
    long s = (long)llround(start);
    if (s < 0) s = 0;
    if (s + len > n) s = n - len;
    // auf Nulldurchgang ziehen (Summe L+R, nächster Vorzeichenwechsel)
    long snap = (long)(snap_ms * sr / 1000.0);
    long best = s; double bestd = 1e30;
    for (long i = s - snap; i <= s + snap; i++) {
        if (i < 1 || i + len > n) continue;
        float a = L[i - 1] + R[i - 1], b = L[i] + R[i];
        if ((a <= 0 && b > 0) || (a >= 0 && b < 0)) {
            double d = labs(i - s);
            if (d < bestd) { bestd = d; best = i; }
        }
    }
    s = best;
    memcpy(oL, L + s, sizeof(float) * len);
    if (oR) memcpy(oR, R + s, sizeof(float) * len);

    long xf = (long)(xfade_ms * sr / 1000.0);
    if (xf > len / 4) xf = len / 4;
    if (xf > 0 && s + len + xf <= n) {
        // Naht: Fortsetzung nach dem Loopende wird in den Anfang geblendet
        for (long i = 0; i < xf; i++) {
            double g = (double)i / xf;
            float fi = (float)sin(g * M_PI / 2), fo = (float)cos(g * M_PI / 2);
            oL[i] = L[s + i] * fi + L[s + len + i] * fo;
            if (oR) oR[i] = R[s + i] * fi + R[s + len + i] * fo;
        }
    } else {
        // kein Material hinter dem Loop: kurze Ein-/Ausblendung
        long f = (long)(0.002 * sr);
        if (f > len / 4) f = len / 4;
        for (long i = 0; i < f; i++) {
            float g = (float)i / f;
            oL[i] *= g; oL[len - 1 - i] *= g;
            if (oR) { oR[i] *= g; oR[len - 1 - i] *= g; }
        }
    }
    return s;
}

void tl_key_name(int root, int minor, char *buf, int buflen) {
    static const char *names[12] = {"C","C#","D","D#","E","F","F#","G","G#","A","A#","B"};
    if (!buf || buflen <= 0) return;
    snprintf(buf, buflen, "%s %s", names[((root % 12) + 12) % 12], minor ? "min" : "maj");
}
