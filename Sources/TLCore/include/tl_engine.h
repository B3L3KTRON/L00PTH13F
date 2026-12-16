// TLEngine – Echtzeit-Engine von L00P//TH13F (reines C99, echtzeitsicher)
//
//  Signalfluss pro Sample:
//    Transport (pos) ─► Stutter-Umleitung ─► Slicer-Abbildung ─► Loop lesen
//                                                     + Sampler-Stimmen (16 Pads)
//    ─► Filter ─► Drive ─► Chorus ─► Phaser ─► Delay ─► Reverb ─► Out
//
//  Alle Setter dürfen nur aufgerufen werden, während der Audio-Thread nicht
//  in tl_engine_process steckt (die App schützt das mit einem Lock).
//  tl_engine_process alloziert nichts.
#ifndef TL_ENGINE_H
#define TL_ENGINE_H

#ifdef __cplusplus
extern "C" {
#endif

#define TL_MAX_SLICES 16
#define TL_SEQ_STEPS  16

typedef struct TLEngine TLEngine;

// ---------------------------------------------------------------- Slicer
typedef struct {
    int   src;      // welcher Slice gespielt wird (0..slices-1)
    int   reverse;  // rückwärts
    int   repeats;  // 1, 2, 4 = Slice in Teilen wiederholen (Ratchet)
    float gate;     // 0..1 Anteil, der klingt
    float gain;     // 0..1
} TLSliceStep;

void tl_slicer_identity(TLSliceStep *steps, int slices);
// amount 0 = Original, 1 = wild. Deterministisch über seed.
void tl_slicer_randomize(TLSliceStep *steps, int slices, float amount, unsigned seed);

// ------------------------------------------------------------------- FX
typedef struct {
    int   filter_mode;    // 0 LP, 1 BP, 2 HP
    float filter_cutoff;  // Hz (20..20000)
    float filter_res;     // 0..1
    float filter_mix;     // 0 = aus
    float drive;          // 0..1 (0 = aus)
    float chorus_mix, chorus_rate, chorus_depth;          // rate Hz, depth 0..1
    float phaser_mix, phaser_rate, phaser_depth, phaser_fb;
    float delay_mix, delay_fb, delay_damp;  // 0..1
    int   delay_div;      // 4 = 1/4, 6 = 1/8 punktiert, 8 = 1/8, 16 = 1/16
    int   delay_pingpong;
    float reverb_mix, reverb_size, reverb_damp;
    float out_gain;       // linear
} TLFXParams;

void tl_fx_default(TLFXParams *p);
void tl_fx_randomize(TLFXParams *p, int which /*-1 = alle, 0..5 einzeln*/, float amount, unsigned seed);

// --------------------------------------------------------------- Sampler
typedef struct {
    int   enabled;
    int   mode;                 // 0 Rhythm, 1 Melody, 2 Chords
    int   pad[TL_SEQ_STEPS];    // Pad pro Step, -1 = Pause
    float pitch[TL_SEQ_STEPS];  // Halbtöne pro Step (Melody/Chords: Grundton)
    float vel[TL_SEQ_STEPS];    // 0..1
    int   chord[TL_SEQ_STEPS][3]; // Chords: Intervalle (Halbtöne) über dem Grundton
    float swing;                // 0..0.6 (Verzögerung ungerader 16tel, Anteil eines 16tels)
    float level;                // Sampler-Lautstärke
    float loop_level;           // Loop-Lautstärke während der Sampler läuft
    float decay;                // 0..1: 1 = ganzer Slice, kleiner = kürzer
} TLSamplerParams;

void tl_sampler_default(TLSamplerParams *p);

// ---------------------------------------------------------------- Engine
TLEngine *tl_engine_new(int sample_rate);
void tl_engine_free(TLEngine *e);
void tl_engine_reset(TLEngine *e);                 // Effektspeicher, Stimmen, Stutter leeren
void tl_engine_copy_settings(TLEngine *dst, const TLEngine *src);

void tl_engine_set_tempo(TLEngine *e, double bpm);
void tl_engine_set_slicer(TLEngine *e, int on, int slices, const TLSliceStep *steps);
void tl_engine_set_fx(TLEngine *e, const TLFXParams *p);
void tl_engine_set_sampler(TLEngine *e, const TLSamplerParams *p);
void tl_engine_set_slice_count(TLEngine *e, int slices);  // Pads = Slices

// Stutter halten: on=1 startet (Raster division = 4/8/16/32 pro Takt),
// on=0 lässt los – die Wiedergabe ist dann sofort wieder an der Stelle, an
// der sie ohne Stutter wäre.
void tl_engine_stutter(TLEngine *e, int on, int division, int ramp, float pitch_drop);

// Pad anspielen (Vorhören/Live): Halbtöne, Velocity
void tl_engine_trigger_pad(TLEngine *e, int pad, float semis, float vel);

// Rendert n Samples. pos = Transportposition im Loop (wird fortgeschrieben).
void tl_engine_process(TLEngine *e, const float *L, const float *R, long len,
                       long *pos, float *outL, float *outR, int n);

// Nur Pads + Effekte (Vorhören, wenn der Loop nicht läuft)
void tl_engine_process_pads(TLEngine *e, const float *L, const float *R, long len,
                            float *outL, float *outR, int n);

// Offline: rendert einen nahtlosen Loop inkl. Effekt-Fahnen (ein Durchlauf
// Vorlauf, dann der eigentliche). Stutter und Pad-Vorhören zählen nicht.
void tl_engine_render(TLEngine *e, const float *L, const float *R, long len,
                      float *outL, float *outR);

// Für die Anzeige: aktueller Slice (0..slices-1) und ob Stutter aktiv ist
int tl_engine_current_slice(const TLEngine *e, long pos, long len);
int tl_engine_current_step(const TLEngine *e, long pos);

#ifdef __cplusplus
}
#endif
#endif
