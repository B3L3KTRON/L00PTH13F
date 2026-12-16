// TLEngine – siehe tl_engine.h
#include "tl_engine.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define MAX_VOICES   16
#define CHORUS_LEN   4096
#define PHASER_STAGES 6
#define NCOMB 8
#define NAP   4

static inline float clampf(float x, float a, float b) { return x < a ? a : x > b ? b : x; }

/* ------------------------------------------------------- Zufall (xorshift) */
static unsigned rnd_next(unsigned *s) { unsigned x = *s ? *s : 0x9E3779B9u; x ^= x << 13; x ^= x >> 17; x ^= x << 5; return *s = x; }
static float rnd01(unsigned *s) { return (rnd_next(s) >> 8) / 16777216.f; }

/* ------------------------------------------------------------- Strukturen */
typedef struct {
    int    active;
    double phase;     // Samples ab Slice-Start
    double rate;
    long   start, length;
    float  gain;
    long   age;
} Voice;

typedef struct { float *buf; int len, idx; float store; } Comb;
typedef struct { float *buf; int len, idx; } Allpass;

struct TLEngine {
    int    sr;
    double bpm, beat;

    // Slicer
    int         slicer_on, slices;
    TLSliceStep steps[TL_MAX_SLICES];
    int         pad_slices;   // Anzahl Slices für die Pads

    // Stutter
    int    st_on, st_div, st_ramp;
    float  st_drop;
    double st_anchor, st_seg_len, st_seg_t, st_base_len;
    int    st_rep;
    float  st_env;           // Ein-/Ausblendung beim Starten/Loslassen

    // FX
    TLFXParams fx;
    float  cutoff_s;          // geglättete Grenzfrequenz
    float  svf_ic1[2], svf_ic2[2];
    float *ch_buf[2]; int ch_idx; double ch_phase;
    float  ph_z[2][PHASER_STAGES], ph_fbz[2]; double ph_phase;
    float *dl_buf[2]; int dl_len, dl_idx; float dl_lp[2]; float dl_time_s;
    Comb   comb[2][NCOMB];
    Allpass ap[2][NAP];

    // Sampler
    TLSamplerParams sp;
    Voice  voices[MAX_VOICES];
    long   voice_clock;
    int    pending_pad; float pending_semis, pending_vel;
};

/* ------------------------------------------------------------ Defaults */
void tl_slicer_identity(TLSliceStep *s, int n) {
    for (int i = 0; i < n && i < TL_MAX_SLICES; i++) {
        s[i].src = i; s[i].reverse = 0; s[i].repeats = 1; s[i].gate = 1.f; s[i].gain = 1.f;
    }
}

void tl_slicer_randomize(TLSliceStep *s, int n, float amount, unsigned seed) {
    unsigned r = seed * 2654435761u + 1u;
    amount = clampf(amount, 0, 1);
    if (n > TL_MAX_SLICES) n = TL_MAX_SLICES;
    tl_slicer_identity(s, n);
    for (int i = 0; i < n; i++) {
        // Die Eins bleibt meistens, damit der Groove erkennbar bleibt
        if (i == 0 && rnd01(&r) > amount * 0.5f) continue;
        if (rnd01(&r) < amount * 0.8f) s[i].src = (int)(rnd01(&r) * n) % n;
        if (rnd01(&r) < amount * 0.3f) s[i].reverse = 1;
        float q = rnd01(&r);
        if (q < amount * 0.15f) s[i].repeats = 4; else if (q < amount * 0.4f) s[i].repeats = 2;
        if (rnd01(&r) < amount * 0.35f) s[i].gate = 0.35f + 0.5f * rnd01(&r);
        if (rnd01(&r) < amount * 0.12f) s[i].gain = 0.f;   // Pause
    }
}

void tl_fx_default(TLFXParams *p) {
    memset(p, 0, sizeof(*p));
    p->filter_mode = 0; p->filter_cutoff = 20000.f; p->filter_res = 0.2f; p->filter_mix = 0.f;
    p->drive = 0.f;
    p->chorus_mix = 0.f; p->chorus_rate = 0.6f; p->chorus_depth = 0.5f;
    p->phaser_mix = 0.f; p->phaser_rate = 0.3f; p->phaser_depth = 0.7f; p->phaser_fb = 0.4f;
    p->delay_mix = 0.f; p->delay_fb = 0.4f; p->delay_damp = 0.3f; p->delay_div = 6; p->delay_pingpong = 1;
    p->reverb_mix = 0.f; p->reverb_size = 0.6f; p->reverb_damp = 0.4f;
    p->out_gain = 1.f;
}

void tl_fx_randomize(TLFXParams *p, int which, float amount, unsigned seed) {
    unsigned r = seed * 747796405u + 2891336453u;
    amount = clampf(amount, 0.05f, 1);
    #define PICK(k) (which < 0 || which == (k))
    if (PICK(0)) {
        p->filter_mode = (int)(rnd01(&r) * 3) % 3;
        float lo = p->filter_mode == 2 ? 150.f : 300.f, hi = p->filter_mode == 2 ? 3000.f : 9000.f;
        p->filter_cutoff = lo * powf(hi / lo, rnd01(&r));
        p->filter_res = 0.1f + 0.7f * amount * rnd01(&r);
        p->filter_mix = 1.f;
    }
    if (PICK(1)) p->drive = 0.15f + 0.7f * amount * rnd01(&r);
    if (PICK(2)) { p->chorus_mix = 0.25f + 0.4f * rnd01(&r); p->chorus_rate = 0.1f + 2.f * amount * rnd01(&r); p->chorus_depth = 0.2f + 0.8f * rnd01(&r); }
    if (PICK(3)) { p->phaser_mix = 0.3f + 0.4f * rnd01(&r); p->phaser_rate = 0.05f + 1.5f * amount * rnd01(&r); p->phaser_depth = 0.4f + 0.6f * rnd01(&r); p->phaser_fb = 0.2f + 0.5f * amount * rnd01(&r); }
    if (PICK(4)) {
        static const int divs[4] = {4, 6, 8, 16};
        p->delay_div = divs[(int)(rnd01(&r) * 4) % 4];
        p->delay_mix = 0.15f + 0.35f * amount * rnd01(&r);
        p->delay_fb = 0.2f + 0.55f * amount * rnd01(&r);
        p->delay_damp = 0.2f + 0.6f * rnd01(&r);
        p->delay_pingpong = rnd01(&r) < 0.6f;
    }
    if (PICK(5)) { p->reverb_mix = 0.1f + 0.35f * amount * rnd01(&r); p->reverb_size = 0.3f + 0.65f * rnd01(&r); p->reverb_damp = 0.2f + 0.6f * rnd01(&r); }
    #undef PICK
}

void tl_sampler_default(TLSamplerParams *p) {
    memset(p, 0, sizeof(*p));
    p->enabled = 0; p->mode = 0;
    for (int i = 0; i < TL_SEQ_STEPS; i++) {
        p->pad[i] = -1; p->pitch[i] = 0; p->vel[i] = 0.9f;
        p->chord[i][0] = 0; p->chord[i][1] = 4; p->chord[i][2] = 7;
    }
    p->swing = 0.f; p->level = 1.f; p->loop_level = 0.f; p->decay = 1.f;
}

/* ------------------------------------------------------------ Lebenszyklus */
static const int COMB_TUNE[NCOMB] = {1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617};
static const int AP_TUNE[NAP] = {556, 441, 341, 225};

TLEngine *tl_engine_new(int sr) {
    TLEngine *e = (TLEngine *)calloc(1, sizeof(TLEngine));
    if (!e) return NULL;
    e->sr = sr > 0 ? sr : 48000;
    double sc = e->sr / 44100.0;
    int ok = 1;
    for (int c = 0; c < 2; c++) {
        e->ch_buf[c] = (float *)calloc(CHORUS_LEN, sizeof(float));
        ok &= e->ch_buf[c] != NULL;
        for (int i = 0; i < NCOMB; i++) {
            e->comb[c][i].len = (int)((COMB_TUNE[i] + c * 23) * sc);
            e->comb[c][i].buf = (float *)calloc(e->comb[c][i].len, sizeof(float));
            ok &= e->comb[c][i].buf != NULL;
        }
        for (int i = 0; i < NAP; i++) {
            e->ap[c][i].len = (int)((AP_TUNE[i] + c * 23) * sc);
            e->ap[c][i].buf = (float *)calloc(e->ap[c][i].len, sizeof(float));
            ok &= e->ap[c][i].buf != NULL;
        }
    }
    e->dl_len = e->sr * 3;   // reicht für 1/4 bis 20 BPM… praktisch: 1/4 bei >= 60 BPM
    for (int c = 0; c < 2; c++) { e->dl_buf[c] = (float *)calloc(e->dl_len, sizeof(float)); ok &= e->dl_buf[c] != NULL; }
    if (!ok) { tl_engine_free(e); return NULL; }
    tl_engine_set_tempo(e, 120);
    e->slices = 8; e->pad_slices = 16;
    tl_slicer_identity(e->steps, TL_MAX_SLICES);
    tl_fx_default(&e->fx);
    e->cutoff_s = e->fx.filter_cutoff;
    tl_sampler_default(&e->sp);
    e->pending_pad = -1;
    e->st_env = 0;
    return e;
}

void tl_engine_free(TLEngine *e) {
    if (!e) return;
    for (int c = 0; c < 2; c++) {
        free(e->ch_buf[c]); free(e->dl_buf[c]);
        for (int i = 0; i < NCOMB; i++) free(e->comb[c][i].buf);
        for (int i = 0; i < NAP; i++) free(e->ap[c][i].buf);
    }
    free(e);
}

void tl_engine_reset(TLEngine *e) {
    for (int c = 0; c < 2; c++) {
        e->svf_ic1[c] = e->svf_ic2[c] = 0;
        memset(e->ch_buf[c], 0, sizeof(float) * CHORUS_LEN);
        memset(e->ph_z[c], 0, sizeof(e->ph_z[c])); e->ph_fbz[c] = 0;
        memset(e->dl_buf[c], 0, sizeof(float) * e->dl_len); e->dl_lp[c] = 0;
        for (int i = 0; i < NCOMB; i++) { memset(e->comb[c][i].buf, 0, sizeof(float) * e->comb[c][i].len); e->comb[c][i].store = 0; e->comb[c][i].idx = 0; }
        for (int i = 0; i < NAP; i++) { memset(e->ap[c][i].buf, 0, sizeof(float) * e->ap[c][i].len); e->ap[c][i].idx = 0; }
    }
    e->ch_idx = 0; e->ch_phase = 0; e->ph_phase = 0; e->dl_idx = 0;
    e->cutoff_s = e->fx.filter_cutoff;
    e->dl_time_s = 0;
    memset(e->voices, 0, sizeof(e->voices));
    e->st_on = 0; e->st_env = 0;
    e->pending_pad = -1;
}

void tl_engine_copy_settings(TLEngine *d, const TLEngine *s) {
    tl_engine_set_tempo(d, s->bpm);
    tl_engine_set_slicer(d, s->slicer_on, s->slices, s->steps);
    tl_engine_set_fx(d, &s->fx);
    tl_engine_set_sampler(d, &s->sp);
    d->pad_slices = s->pad_slices;
}

void tl_engine_set_tempo(TLEngine *e, double bpm) {
    if (bpm < 20) bpm = 20;
    if (bpm > 400) bpm = 400;
    e->bpm = bpm;
    e->beat = 60.0 * e->sr / bpm;
}

void tl_engine_set_slicer(TLEngine *e, int on, int slices, const TLSliceStep *steps) {
    if (slices < 1) slices = 1;
    if (slices > TL_MAX_SLICES) slices = TL_MAX_SLICES;
    e->slicer_on = on; e->slices = slices;
    if (steps) memcpy(e->steps, steps, sizeof(TLSliceStep) * slices);
    for (int i = 0; i < slices; i++) {
        if (e->steps[i].src < 0 || e->steps[i].src >= slices) e->steps[i].src = i;
        if (e->steps[i].repeats != 2 && e->steps[i].repeats != 4) e->steps[i].repeats = 1;
        e->steps[i].gate = clampf(e->steps[i].gate, 0.05f, 1.f);
        e->steps[i].gain = clampf(e->steps[i].gain, 0.f, 1.f);
    }
}

void tl_engine_set_fx(TLEngine *e, const TLFXParams *p) {
    e->fx = *p;
    e->fx.filter_cutoff = clampf(p->filter_cutoff, 20.f, 0.45f * e->sr);
    e->fx.filter_res = clampf(p->filter_res, 0, 1);
    e->fx.delay_fb = clampf(p->delay_fb, 0, 0.95f);
    e->fx.phaser_fb = clampf(p->phaser_fb, 0, 0.9f);
}

void tl_engine_set_sampler(TLEngine *e, const TLSamplerParams *p) { e->sp = *p; e->sp.swing = clampf(p->swing, 0, 0.6f); }

void tl_engine_set_slice_count(TLEngine *e, int n) { e->pad_slices = n < 1 ? 1 : n > TL_MAX_SLICES ? TL_MAX_SLICES : n; }

void tl_engine_stutter(TLEngine *e, int on, int division, int ramp, float drop) {
    if (on) {
        if (division != 4 && division != 8 && division != 16 && division != 32) division = 16;
        e->st_div = division; e->st_ramp = ramp; e->st_drop = clampf(drop, 0, 1);
        if (!e->st_on) { e->st_anchor = -1; }   // Anker wird im Audio-Thread gesetzt
        e->st_on = 1;
    } else {
        e->st_on = 0;
    }
}

void tl_engine_trigger_pad(TLEngine *e, int pad, float semis, float vel) {
    e->pending_pad = pad; e->pending_semis = semis; e->pending_vel = vel;
}

/* -------------------------------------------------------------- Lesen */
static inline void read_interp(const float *L, const float *R, long len, double p, float *l, float *r) {
    p = fmod(p, (double)len);
    if (p < 0) p += len;
    long i = (long)p; double f = p - i;
    long j = i + 1 >= len ? 0 : i + 1;
    *l = (float)(L[i] + (L[j] - L[i]) * f);
    *r = (float)(R[i] + (R[j] - R[i]) * f);
}

static inline int step_identity(const TLSliceStep *s, int idx) {
    return s->src == idx && !s->reverse && s->repeats == 1 && s->gate >= 0.999f && s->gain >= 0.999f;
}

// Slicer: virtuelle Position v -> Leseposition; env = Klickschutz * Gain
static inline double slicer_map(const TLEngine *e, double v, long len, float *env) {
    if (!e->slicer_on) { *env = 1.f; return v; }
    double sl = (double)len / e->slices;
    int idx = (int)(v / sl);
    if (idx < 0) idx = 0;
    if (idx >= e->slices) idx = e->slices - 1;
    const TLSliceStep *s = &e->steps[idx];
    double off = v - idx * sl;
    double seg = sl / s->repeats;
    double so = fmod(off, seg);
    double audible = seg * s->gate;
    const double F = 0.0025 * e->sr;               // 2,5 ms Mikro-Fades
    int ident = step_identity(s, idx);
    int prev_ident = step_identity(&e->steps[(idx + e->slices - 1) % e->slices], (idx + e->slices - 1) % e->slices);
    int next_ident = step_identity(&e->steps[(idx + 1) % e->slices], (idx + 1) % e->slices);
    float g = s->gain;
    if (so >= audible) { *env = 0.f; return s->src * sl; }
    // Ein-/Ausblenden nur an Stellen mit Sprung
    int first_seg = off < seg, last_seg = off >= sl - seg;
    int fade_in = !ident || (first_seg && !prev_ident);
    int fade_out = !ident || (last_seg && !next_ident) || audible < seg;
    double end = audible;
    float k = 1.f;
    if (fade_in && so < F) k = (float)(so / F);
    if (fade_out && end - so < F) { float k2 = (float)((end - so) / F); if (k2 < k) k = k2; }
    *env = k * g;
    double rp = s->reverse ? (seg - 1 - so) : so;
    return s->src * sl + rp;
}

/* -------------------------------------------------------------- Effekte */
static inline float svf(TLEngine *e, int c, float x, float g, float k, int mode) {
    float a1 = 1.f / (1.f + g * (g + k)), a2 = g * a1, a3 = g * a2;
    float v3 = x - e->svf_ic2[c];
    float v1 = a1 * e->svf_ic1[c] + a2 * v3;
    float v2 = e->svf_ic2[c] + a2 * e->svf_ic1[c] + a3 * v3;
    e->svf_ic1[c] = 2 * v1 - e->svf_ic1[c];
    e->svf_ic2[c] = 2 * v2 - e->svf_ic2[c];
    return mode == 0 ? v2 : mode == 1 ? v1 : x - k * v1 - v2;
}

static inline float comb_tick(Comb *c, float x, float fb, float damp) {
    float y = c->buf[c->idx];
    c->store = y * (1 - damp) + c->store * damp;
    c->buf[c->idx] = x + c->store * fb;
    if (++c->idx >= c->len) c->idx = 0;
    return y;
}

static inline float ap_tick(Allpass *a, float x) {
    float b = a->buf[a->idx];
    float y = -x + b;
    a->buf[a->idx] = x + b * 0.5f;
    if (++a->idx >= a->len) a->idx = 0;
    return y;
}

static void fx_process(TLEngine *e, float *l, float *r) {
    TLFXParams *p = &e->fx;
    float x[2] = {*l, *r};

    // Filter (TPT-SVF), Grenzfrequenz geglättet gegen Zippern
    if (p->filter_mix > 0.001f) {
        e->cutoff_s += (p->filter_cutoff - e->cutoff_s) * 0.002f;
        float g = tanf((float)M_PI * e->cutoff_s / e->sr);
        float k = 2.f - 1.96f * p->filter_res;
        for (int c = 0; c < 2; c++) {
            float y = svf(e, c, x[c], g, k, p->filter_mode);
            x[c] = x[c] + (y - x[c]) * p->filter_mix;
        }
    } else {
        e->cutoff_s = p->filter_cutoff;
    }

    // Drive (Sättigung mit Pegelausgleich)
    if (p->drive > 0.001f) {
        // Einheitsverstärkung bei ~-10 dBFS, darüber zunehmend Sättigung
        float k = 1.f + p->drive * 12.f, norm = 0.3f / tanhf(k * 0.3f);
        for (int c = 0; c < 2; c++) x[c] = tanhf(x[c] * k) * norm;
    }

    // Chorus
    {
        e->ch_buf[0][e->ch_idx] = x[0];
        e->ch_buf[1][e->ch_idx] = x[1];
        if (p->chorus_mix > 0.001f) {
            e->ch_phase += 2 * M_PI * p->chorus_rate / e->sr;
            if (e->ch_phase > 2 * M_PI) e->ch_phase -= 2 * M_PI;
            for (int c = 0; c < 2; c++) {
                double lfo = sin(e->ch_phase + c * M_PI / 2);
                double d = (0.012 + 0.008 * p->chorus_depth * (lfo * 0.5 + 0.5)) * e->sr;
                double rp = e->ch_idx - d;
                while (rp < 0) rp += CHORUS_LEN;
                int i = (int)rp; double f = rp - i; int j = (i + 1) % CHORUS_LEN;
                float w = (float)(e->ch_buf[c][i] * (1 - f) + e->ch_buf[c][j] * f);
                x[c] = x[c] * (1 - 0.5f * p->chorus_mix) + w * p->chorus_mix * 0.7f;
            }
        }
        if (++e->ch_idx >= CHORUS_LEN) e->ch_idx = 0;
    }

    // Phaser (6 Allpässe, exponentiell gewobbelt)
    if (p->phaser_mix > 0.001f) {
        e->ph_phase += 2 * M_PI * p->phaser_rate / e->sr;
        if (e->ph_phase > 2 * M_PI) e->ph_phase -= 2 * M_PI;
        for (int c = 0; c < 2; c++) {
            double lfo = 0.5 + 0.5 * sin(e->ph_phase + c * M_PI / 3);
            double f = 200.0 * pow(20.0, lfo * p->phaser_depth);
            float t = tanf((float)(M_PI * f / e->sr));
            float a = (t - 1.f) / (t + 1.f);
            float y = x[c] + e->ph_fbz[c] * p->phaser_fb;
            for (int s = 0; s < PHASER_STAGES; s++) {
                float o = a * y + e->ph_z[c][s];
                e->ph_z[c][s] = y - a * o;
                y = o;
            }
            e->ph_fbz[c] = y;
            x[c] = x[c] * (1 - 0.5f * p->phaser_mix) + y * 0.5f * p->phaser_mix;
        }
    }

    // Delay (tempo-synchron, optional Ping-Pong, gedämpfte Rückkopplung)
    {
        double beats = p->delay_div == 4 ? 1.0 : p->delay_div == 6 ? 0.75 : p->delay_div == 16 ? 0.25 : 0.5;
        float target = (float)(beats * e->beat);
        if (target > e->dl_len - 4) target = (float)(e->dl_len - 4);
        if (e->dl_time_s <= 0) e->dl_time_s = target;
        e->dl_time_s += (target - e->dl_time_s) * 0.0005f;
        double rp = e->dl_idx - e->dl_time_s;
        while (rp < 0) rp += e->dl_len;
        int i = (int)rp; double f = rp - i; int j = (i + 1) % e->dl_len;
        float d[2];
        for (int c = 0; c < 2; c++) d[c] = (float)(e->dl_buf[c][i] * (1 - f) + e->dl_buf[c][j] * f);
        float damp = clampf(p->delay_damp, 0, 0.95f);
        for (int c = 0; c < 2; c++) e->dl_lp[c] = d[c] * (1 - damp) + e->dl_lp[c] * damp;
        float in_l = p->delay_mix > 0.001f ? x[0] : 0.f, in_r = p->delay_mix > 0.001f ? x[1] : 0.f;
        if (p->delay_pingpong) {
            e->dl_buf[0][e->dl_idx] = 0.5f * (in_l + in_r) + e->dl_lp[1] * p->delay_fb;
            e->dl_buf[1][e->dl_idx] = e->dl_lp[0] * p->delay_fb;
        } else {
            e->dl_buf[0][e->dl_idx] = in_l + e->dl_lp[0] * p->delay_fb;
            e->dl_buf[1][e->dl_idx] = in_r + e->dl_lp[1] * p->delay_fb;
        }
        if (++e->dl_idx >= e->dl_len) e->dl_idx = 0;
        x[0] += d[0] * p->delay_mix;
        x[1] += d[1] * p->delay_mix;
    }

    // Reverb (Freeverb-Topologie)
    {
        float in = (p->reverb_mix > 0.001f ? (x[0] + x[1]) : 0.f) * 0.015f;
        float fb = 0.7f + 0.28f * clampf(p->reverb_size, 0, 1);
        float damp = 0.4f * clampf(p->reverb_damp, 0, 1);
        for (int c = 0; c < 2; c++) {
            float acc = 0;
            for (int i = 0; i < NCOMB; i++) acc += comb_tick(&e->comb[c][i], in, fb, damp);
            for (int i = 0; i < NAP; i++) acc = ap_tick(&e->ap[c][i], acc);
            x[c] += acc * p->reverb_mix * 3.f;
        }
    }

    *l = x[0] * p->out_gain;
    *r = x[1] * p->out_gain;
}

/* -------------------------------------------------------------- Sampler */
static void voice_start(TLEngine *e, long len, int pad, float semis, float vel) {
    int n = e->pad_slices;
    if (pad < 0 || pad >= n || len <= 0) return;
    long sl = len / n;
    int slot = -1;
    for (int i = 0; i < MAX_VOICES; i++) if (!e->voices[i].active) { slot = i; break; }
    if (slot < 0) {   // ältesten Slot stehlen
        long a = e->voices[0].age; slot = 0;
        for (int i = 1; i < MAX_VOICES; i++) if (e->voices[i].age < a) { a = e->voices[i].age; slot = i; }
    }
    Voice *v = &e->voices[slot];
    v->active = 1; v->phase = 0; v->rate = pow(2.0, semis / 12.0);
    v->start = pad * sl;
    v->length = (long)(sl * clampf(e->sp.decay, 0.05f, 1.f));
    if (v->length < 64) v->length = 64;
    v->gain = clampf(vel, 0, 1);
    v->age = ++e->voice_clock;
}

static void trigger_step(TLEngine *e, long len, int st) {
    TLSamplerParams *p = &e->sp;
    int pad = p->pad[st];
    if (pad < 0) return;
    float vel = p->vel[st];
    if (p->mode == 2) {
        for (int k = 0; k < 3; k++) voice_start(e, len, pad, p->pitch[st] + p->chord[st][k], vel * 0.6f);
    } else {
        voice_start(e, len, pad, p->pitch[st], vel);
    }
}

static inline void voices_render(TLEngine *e, const float *L, const float *R, long len, float *l, float *r) {
    const double A = 0.002 * e->sr, Rl = 0.006 * e->sr;
    float sl = 0, sr = 0;
    for (int i = 0; i < MAX_VOICES; i++) {
        Voice *v = &e->voices[i];
        if (!v->active) continue;
        if (v->phase >= v->length) { v->active = 0; continue; }
        float a, b;
        read_interp(L, R, len, v->start + v->phase, &a, &b);
        double env = 1.0;
        if (v->phase < A) env = v->phase / A;
        if (v->length - v->phase < Rl) { double k = (v->length - v->phase) / Rl; if (k < env) env = k; }
        sl += a * (float)env * v->gain;
        sr += b * (float)env * v->gain;
        v->phase += v->rate;
    }
    *l = sl; *r = sr;
}

/* -------------------------------------------------------------- Prozess */
static void process_impl(TLEngine *e, const float *L, const float *R, long len, long *posp,
                         float *oL, float *oR, int n, int realtime) {
    if (!L || len <= 0) { memset(oL, 0, sizeof(float) * n); memset(oR, 0, sizeof(float) * n); return; }
    if (!R) R = L;
    long pos = *posp % len; if (pos < 0) pos += len;
    const double bar = 4 * e->beat;
    const double step_len = e->beat / 4.0;
    const double F = 0.0025 * e->sr;

    if (realtime && e->pending_pad >= 0) {
        voice_start(e, len, e->pending_pad, e->pending_semis, e->pending_vel);
        e->pending_pad = -1;
    }

    for (int k = 0; k < n; k++) {
        // ---- Sampler-Sequencer (16 Steps pro Takt, mit Swing)
        if (e->sp.enabled) {
            double t = fmod((double)pos, bar);
            int st = (int)(t / step_len);
            if (st >= TL_SEQ_STEPS) st = TL_SEQ_STEPS - 1;
            double start = st * step_len + ((st & 1) ? e->sp.swing * step_len : 0);
            if (t >= start && t - start < 1.0) trigger_step(e, len, st);
        }

        // ---- Stutter: Transport läuft weiter, gelesen wird aus dem Anker
        double v = (double)pos;
        float senv = 1.f;
        if (realtime && (e->st_on || e->st_env > 0.f)) {
            if (e->st_on && e->st_anchor < 0) {
                double S = bar / e->st_div;
                e->st_anchor = floor(pos / S) * S;
                e->st_base_len = S; e->st_seg_len = S;
                e->st_seg_t = pos - e->st_anchor;   // im laufenden Segment einsteigen
                e->st_rep = 0;
            }
            if (e->st_anchor >= 0) {
                if (e->st_seg_t >= e->st_seg_len) {
                    e->st_seg_t -= e->st_seg_len;
                    e->st_rep++;
                    if (e->st_ramp && (e->st_rep % 2) == 0 && e->st_seg_len > e->st_base_len / 8 + 1)
                        e->st_seg_len *= 0.5;
                }
                double rate = 1.0 - e->st_drop * 0.08 * e->st_rep;
                if (rate < 0.5) rate = 0.5;
                double sv = e->st_anchor + e->st_seg_t * rate;
                float se = 1.f;
                if (e->st_rep > 0 && e->st_seg_t < F) se = (float)(e->st_seg_t / F);
                if (e->st_seg_len - e->st_seg_t < F) { float q = (float)((e->st_seg_len - e->st_seg_t) / F); if (q < se) se = q; }
                // weich zwischen normal und Stutter wechseln
                float target = e->st_on ? 1.f : 0.f;
                e->st_env += (target - e->st_env) * 0.01f;
                if (!e->st_on && e->st_env < 0.001f) { e->st_env = 0; e->st_anchor = -1; }
                // Mischung: env=1 -> Stutter, env=0 -> normal
                float a1, b1, a2, b2, en1, en2;
                double rp1 = slicer_map(e, fmod(sv, (double)len), len, &en1);
                double rp2 = slicer_map(e, v, len, &en2);
                read_interp(L, R, len, rp1, &a1, &b1);
                read_interp(L, R, len, rp2, &a2, &b2);
                float w = e->st_env;
                float l = a1 * en1 * se * w + a2 * en2 * (1 - w);
                float r = b1 * en1 * se * w + b2 * en2 * (1 - w);
                e->st_seg_t += 1.0;
                senv = -1.f;   // Markierung: schon gelesen
                oL[k] = l; oR[k] = r;
            }
        }
        if (senv >= 0.f) {
            float en, a, b;
            double rp = slicer_map(e, v, len, &en);
            read_interp(L, R, len, rp, &a, &b);
            oL[k] = a * en; oR[k] = b * en;
        }

        // ---- Sampler dazumischen
        if (e->sp.enabled) {
            float sl, sr;
            voices_render(e, L, R, len, &sl, &sr);
            oL[k] = oL[k] * e->sp.loop_level + sl * e->sp.level;
            oR[k] = oR[k] * e->sp.loop_level + sr * e->sp.level;
        } else {
            float sl, sr;
            voices_render(e, L, R, len, &sl, &sr);   // Pad-Vorhören
            oL[k] += sl; oR[k] += sr;
        }

        fx_process(e, &oL[k], &oR[k]);
        if (++pos >= len) pos = 0;
    }
    *posp = pos;
}

void tl_engine_process(TLEngine *e, const float *L, const float *R, long len,
                       long *pos, float *oL, float *oR, int n) {
    process_impl(e, L, R, len, pos, oL, oR, n, 1);
}

void tl_engine_process_pads(TLEngine *e, const float *L, const float *R, long len,
                            float *oL, float *oR, int n) {
    if (!L || len <= 0) { memset(oL, 0, sizeof(float) * n); memset(oR, 0, sizeof(float) * n); return; }
    if (!R) R = L;
    if (e->pending_pad >= 0) { voice_start(e, len, e->pending_pad, e->pending_semis, e->pending_vel); e->pending_pad = -1; }
    for (int k = 0; k < n; k++) {
        voices_render(e, L, R, len, &oL[k], &oR[k]);
        fx_process(e, &oL[k], &oR[k]);
    }
}

void tl_engine_render(TLEngine *e, const float *L, const float *R, long len, float *oL, float *oR) {
    tl_engine_reset(e);
    long pos = 0;
    const int blk = 1024;
    // Vorlauf: ein ganzer Durchlauf, damit Delay/Reverb-Fahnen am Loopanfang stimmen
    for (long done = 0; done < len; done += blk) {
        int m = (int)(len - done < blk ? len - done : blk);
        process_impl(e, L, R, len, &pos, oL, oR, m, 0);
    }
    pos = 0;
    for (long done = 0; done < len; done += blk) {
        int m = (int)(len - done < blk ? len - done : blk);
        process_impl(e, L, R, len, &pos, oL + done, oR + done, m, 0);
    }
}

int tl_engine_current_slice(const TLEngine *e, long pos, long len) {
    if (len <= 0) return 0;
    int s = (int)((double)(pos % len) / ((double)len / e->slices));
    return s < 0 ? 0 : s >= e->slices ? e->slices - 1 : s;
}

int tl_engine_current_step(const TLEngine *e, long pos) {
    double bar = 4 * e->beat;
    int st = (int)(fmod((double)pos, bar) / (e->beat / 4.0));
    return st < 0 ? 0 : st >= TL_SEQ_STEPS ? TL_SEQ_STEPS - 1 : st;
}
