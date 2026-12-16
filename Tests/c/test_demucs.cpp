// Test der KI-Stem-Trennung (demucs.cpp) mit synthetischem Mix.
// Aufruf: test_demucs <modell.bin>   (ohne Modell: übersprungen)
#include "tl_demucs.h"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>

static double dot(const float *a, const float *b, int n) { double s = 0; for (int i = 0; i < n; i++) s += (double)a[i] * b[i]; return s; }

int main(int argc, char **argv) {
    if (argc < 2) { std::printf("kein Modell angegeben – übersprungen\n"); return 0; }
    const int SR = TL_DEMUCS_SAMPLE_RATE, n = SR * 16;
    std::vector<float> src[4][2];
    for (auto &s : src) for (auto &c : s) c.assign(n, 0.f);
    const double beat = SR * 0.5;
    unsigned r = 7;
    for (int b = 0; b * beat < n; b++) {
        long t0 = (long)(b * beat);
        for (int i = 0; i < SR / 5 && t0 + i < n; i++) {             // Kick
            double t = (double)i / SR, f = 50 + 110 * std::exp(-t * 35);
            float v = 0.7f * (float)(std::sin(2 * M_PI * f * t) * std::exp(-t * 18));
            src[0][0][t0 + i] += v; src[0][1][t0 + i] += v;
        }
        if (b % 2 == 1) for (int i = 0; i < SR / 6 && t0 + i < n; i++) {   // Snare
            r = r * 1103515245u + 12345u;
            float w = (((r >> 8) & 0xFFFF) / 32768.f - 1.f) * 0.35f * (float)std::exp(-(double)i / SR * 25);
            src[0][0][t0 + i] += w; src[0][1][t0 + i] += w;
        }
        for (int h = 0; h < 2; h++) for (int i = 0; i < SR / 30; i++) {    // Hats
            long k = t0 + h * (long)(beat / 2) + i; if (k >= n) break;
            r = r * 1103515245u + 12345u;
            float w = (((r >> 8) & 0xFFFF) / 32768.f - 1.f) * 0.12f * (float)std::exp(-(double)i / SR * 80);
            src[0][0][k] += w; src[0][1][k] += w * 0.8f;
        }
    }
    double bph = 0;
    for (int i = 0; i < n; i++) {
        double t = (double)i / SR;
        double bf = ((int)(t / 2) % 2) ? 55.0 : 73.4;                     // Bass mit Obertönen
        bph += 2 * M_PI * bf / SR;
        float bv = 0.3f * (float)(std::sin(bph) + 0.3 * std::sin(2 * bph) + 0.15 * std::sin(3 * bph));
        src[1][0][i] = bv; src[1][1][i] = bv;
        float pl = 0.06f * (float)(std::sin(2 * M_PI * 329.6 * t) + std::sin(2 * M_PI * 392.0 * t + 1) + std::sin(2 * M_PI * 523.3 * t));
        float pr = 0.06f * (float)(std::sin(2 * M_PI * 330.4 * t + 2) + std::sin(2 * M_PI * 391.2 * t) + std::sin(2 * M_PI * 524.1 * t + 0.5));
        src[2][0][i] = pl; src[2][1][i] = pr;                            // "Other": breites Pad
    }
    std::vector<float> L(n), R(n);
    for (int s = 0; s < 3; s++) for (int i = 0; i < n; i++) { L[i] += src[s][0][i]; R[i] += src[s][1][i]; }

    TLDemucs *m = tl_demucs_load(argv[1]);
    if (!m) { std::printf("FAIL Modell nicht ladbar\n"); return 1; }
    std::vector<std::vector<float>> out(8, std::vector<float>(n));
    float *ptr[8]; for (int k = 0; k < 8; k++) ptr[k] = out[k].data();
    auto t0 = std::chrono::steady_clock::now();
    int th = (int)std::thread::hardware_concurrency(); if (th < 1) th = 2;
    int rc = tl_demucs_separate(m, L.data(), R.data(), n, th, ptr, nullptr, nullptr);
    double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    tl_demucs_free(m);
    int fails = 0;
    std::printf("  %s  Trennung: rc=%d, 16 s Audio in %.1f s (%.2fx Echtzeit, %d Threads verfügbar)\n", rc == 0 ? "ok  " : "FAIL", rc, secs, 16.0 / secs, th);
    fails += rc != 0;
    // Demucs-Reihenfolge: 0 Drums, 1 Bass, 2 Other, 3 Vocals
    const char *nm[4] = {"Drums", "Bass", "Other", "Vocals"};
    const int truth[3] = {0, 1, 2};   // unsere Quellen: Drums, Bass, Other(Pad)
    for (int q = 0; q < 3; q++) {
        double e = dot(src[q][0].data(), src[q][0].data(), n);
        int best = 0; double bv = -1e30;
        for (int s = 0; s < 4; s++) { double v = dot(out[2 * s].data(), src[q][0].data(), n) / e; if (v > bv) { bv = v; best = s; } }
        bool ok = best == truth[q];
        if (q < 2) fails += !ok;   // Drums und Bass müssen sitzen, das Pad ist Bonus
        std::printf("  %s  Quelle %-6s landet in Stem %-6s (%.0f %% erfasst)\n", ok ? "ok  " : (q < 2 ? "FAIL" : "info"), nm[truth[q]], nm[best], 100 * bv);
    }
    double err = 0, ref = 0;
    for (int i = 0; i < n; i++) { double s = 0; for (int k = 0; k < 4; k++) s += out[2 * k][i]; err += (s - L[i]) * (s - L[i]); ref += (double)L[i] * L[i]; }
    double db = 10 * std::log10(err / ref + 1e-20);
    std::printf("  %s  Summe der Stems ≈ Mix (Restfehler %.1f dB)\n", db < -15 ? "ok  " : "FAIL", db);
    fails += db >= -15;
    std::printf(fails ? "FAIL (%d)\n" : "PASS\n", fails);
    return fails != 0;
}
