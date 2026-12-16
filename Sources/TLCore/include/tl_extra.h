// TLCore-Extras: MIDI-Export des Sampler-Patterns und Stem-Trennung (DSP)
#ifndef TL_EXTRA_H
#define TL_EXTRA_H

#include "tl_engine.h"

#ifdef __cplusplus
extern "C" {
#endif

// Schreibt das Sampler-Pattern als Standard-MIDI-Datei (Format 0, 96 PPQ).
// Rhythm: Pad n -> Note 36+n (Drum-Rack-Belegung ab C1).
// Melody/Chords: Note 60 + Tonhöhe (+ Akkordtöne).
// Rückgabe: Anzahl Bytes (0 wenn buf zu klein). Mit buf=NULL: benötigte Größe.
int tl_midi_write(const TLSamplerParams *p, double bpm, int bars, unsigned char *buf, int cap);

// Stem-Trennung "light" (kein KI-Modell):
//   0 Drums  – perkussive Anteile (Median-Filter HPSS)
//   1 Bass   – harmonisch, unter ~160 Hz
//   2 Vocals – harmonisch, 180 Hz–8 kHz, mittig im Stereobild
//   3 Other  – der Rest (Summe aller Stems = Original)
// out[2*s + 0] = links, out[2*s + 1] = rechts von Stem s, je n Samples (vom Aufrufer).
// progress (optional) wird mit 0..1 aufgerufen. Rückgabe 0 = ok.
typedef void (*tl_progress_fn)(double fraction, void *ctx);
int tl_stems(const float *L, const float *R, int n, int sample_rate,
             float *const *out, tl_progress_fn progress, void *ctx);

#ifdef __cplusplus
}
#endif
#endif
