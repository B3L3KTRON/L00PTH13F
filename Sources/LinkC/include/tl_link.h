// Schmale C-Schnittstelle zu Ableton Link für L00P//TH13F
#ifndef TL_LINK_H
#define TL_LINK_H
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TLLink TLLink;

TLLink *tl_link_new(double bpm);
void    tl_link_free(TLLink *l);
void    tl_link_enable(TLLink *l, int on);
int     tl_link_peers(TLLink *l);

// App-Thread
double  tl_link_tempo(TLLink *l);
void    tl_link_set_tempo(TLLink *l, double bpm);

// Audio-Thread (echtzeitsicher): Soll-Position im Loop in Samples für den
// Host-Zeitpunkt (mach_absolute_time-Ticks) oder -1, wenn Link aus ist.
//  loop_beats  Länge des Loops in Schlägen (Takte * 4)
//  source_bpm  Tempo des Loop-Materials (vor Warp)
long    tl_link_loop_position(TLLink *l, uint64_t host_time, long loop_length,
                              double loop_beats, double source_bpm, double sample_rate);

#ifdef __cplusplus
}
#endif
#endif
