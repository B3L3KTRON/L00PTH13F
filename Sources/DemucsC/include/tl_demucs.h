// Schmale C-Schnittstelle zu demucs.cpp (HTDemucs v4) für L00P//TH13F
#ifndef TL_DEMUCS_H
#define TL_DEMUCS_H

#ifdef __cplusplus
extern "C" {
#endif

#define TL_DEMUCS_SAMPLE_RATE 44100

typedef struct TLDemucs TLDemucs;
typedef void (*tl_demucs_progress_fn)(double fraction, void *ctx);

// Lädt die ggml-Gewichte (z. B. ggml-model-htdemucs-4s-f16.bin). NULL bei Fehler.
TLDemucs *tl_demucs_load(const char *path);
void      tl_demucs_free(TLDemucs *m);
int       tl_demucs_sources(const TLDemucs *m);   // 4 oder 6

// Trennt Stereo-Audio (44,1 kHz, n Samples pro Kanal).
// out[2*s + c]: Quelle s in Demucs-Reihenfolge (0 Drums, 1 Bass, 2 Other, 3 Vocals),
// Kanal c; jeder Puffer n Samples. threads >= 1. Rückgabe 0 = ok.
int tl_demucs_separate(TLDemucs *m, const float *L, const float *R, int n, int threads,
                       float *const *out, tl_demucs_progress_fn progress, void *ctx);

#ifdef __cplusplus
}
#endif
#endif
