// TLLink – siehe tl_link.h
#include "tl_link.h"
#include "vendor/abl_link/abl_link.h"

#include <atomic>
#include <cmath>
#if defined(__APPLE__)
#include <mach/mach_time.h>
#endif

struct TLLink {
    abl_link link;
    abl_link_session_state app_state;     // nur App-Thread
    abl_link_session_state audio_state;   // nur Audio-Thread
    std::atomic<int> enabled{0};
    double ticks_to_micros = 1.0;
};

extern "C" {

TLLink *tl_link_new(double bpm) {
    auto *l = new TLLink;
    l->link = abl_link_create(bpm);
    l->app_state = abl_link_create_session_state();
    l->audio_state = abl_link_create_session_state();
#if defined(__APPLE__)
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    l->ticks_to_micros = (double)tb.numer / (double)tb.denom / 1000.0;
#endif
    return l;
}

void tl_link_free(TLLink *l) {
    if (!l) return;
    abl_link_enable(l->link, false);
    abl_link_destroy_session_state(l->app_state);
    abl_link_destroy_session_state(l->audio_state);
    abl_link_destroy(l->link);
    delete l;
}

void tl_link_enable(TLLink *l, int on) {
    abl_link_enable(l->link, on != 0);
    l->enabled.store(on != 0 ? 1 : 0);
}

int tl_link_peers(TLLink *l) { return (int)abl_link_num_peers(l->link); }

double tl_link_tempo(TLLink *l) {
    abl_link_capture_app_session_state(l->link, l->app_state);
    return abl_link_tempo(l->app_state);
}

void tl_link_set_tempo(TLLink *l, double bpm) {
    abl_link_capture_app_session_state(l->link, l->app_state);
    abl_link_set_tempo(l->app_state, bpm, abl_link_clock_micros(l->link));
    abl_link_commit_app_session_state(l->link, l->app_state);
}

long tl_link_loop_position(TLLink *l, uint64_t host_time, long loop_length,
                           double loop_beats, double source_bpm, double sample_rate) {
    if (!l || !l->enabled.load() || loop_length <= 0 || loop_beats <= 0 || source_bpm <= 0) return -1;
    abl_link_capture_audio_session_state(l->link, l->audio_state);
    int64_t micros = host_time ? (int64_t)std::llround((double)host_time * l->ticks_to_micros)
                               : abl_link_clock_micros(l->link);
    // Quantum = Loop-Länge: die Loop-Eins fällt auf eine Takt-Eins der Session
    double phase = abl_link_phase_at_time(l->audio_state, micros, loop_beats);
    if (phase < 0) phase += loop_beats;
    double spb = 60.0 * sample_rate / source_bpm;     // Samples pro Schlag im Loop-Material
    long pos = (long)std::llround(phase * spb);
    pos %= loop_length;
    if (pos < 0) pos += loop_length;
    return pos;
}

}
