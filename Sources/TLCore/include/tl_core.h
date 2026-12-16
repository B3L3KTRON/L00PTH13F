// TLCore – DSP-Kern: Tempo, Beat-Raster, Downbeat, Tonart, Loop-Schnitt.
// Reines C99, keine Abhängigkeiten. Wird von Swift (macOS) und von den
// Linux-Tests gleichermaßen benutzt.
#ifndef TL_CORE_H
#define TL_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    double bpm;               // erkanntes Tempo (z. B. 121.0)
    double beat_period;       // Beatlänge in Samples (Originalrate)
    double first_beat;        // Position des ersten Beats im Clip (Samples)
    double first_downbeat;    // Position der ersten "Eins" (Samples)
    double tempo_confidence;  // 0..1
    int    key_root;          // 0 = C, 1 = C#, ... 11 = B
    int    key_minor;         // 0 = Dur, 1 = Moll
    double key_confidence;    // 0..1 (Abstand zur zweitbesten Tonart)
} TLAnalysis;

// Analysiert ein Mono-Signal. Gibt 0 bei Erfolg zurück, <0 wenn der Clip zu
// kurz ist (< 4 s) oder kein Speicher verfügbar war.
// min_bpm/max_bpm begrenzen die Suche (0/0 = Standard 70..180).
int tl_analyze(const float *mono, int n, int sample_rate,
               double min_bpm, double max_bpm, TLAnalysis *out);

// Länge eines Loops in Samples für bpm, Takte, Schläge pro Takt.
double tl_loop_length(double bpm, int sample_rate, int bars, int beats_per_bar);

// Schneidet einen nahtlosen Loop aus einem (Stereo-)Clip.
//  start          gewünschter Startpunkt (Samples, wird auf Nulldurchgang
//                 innerhalb ±snap_ms gezogen)
//  length         exakte Loop-Länge in Samples (bleibt unverändert, damit das
//                 Tempo im DAW stimmt)
//  xfade_ms       Länge der Naht-Überblendung (Audio nach dem Loopende wird
//                 in den Loopanfang geblendet)
//  out_l/out_r    Ziel, mindestens (int)length Samples groß
// Rückgabe: tatsächlicher Startpunkt (Samples) oder <0 bei Fehler.
long tl_cut_loop(const float *in_l, const float *in_r, long n, int sample_rate,
                 double start, long length, double snap_ms, double xfade_ms,
                 float *out_l, float *out_r);

// Nächster Beat (bzw. Downbeat wenn downbeat_only) zu pos, Raster aus a.
double tl_snap_to_grid(const TLAnalysis *a, double pos, int beats_per_bar,
                       int downbeat_only);

// Name der Tonart in buf, z. B. "A min" / "C# maj".
void tl_key_name(int root, int minor, char *buf, int buflen);

#ifdef __cplusplus
}
#endif
#endif
