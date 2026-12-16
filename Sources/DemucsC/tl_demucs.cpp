// TLDemucs – siehe tl_demucs.h
// Multithreading: das Signal wird in überlappende Segmente geteilt, jedes läuft
// in einem eigenen Thread durch demucs_inference (das Modell ist dabei nur lesend
// geteilt). Zusammengesetzt wird mit linearen Überblendungen, normiert über die
// Summe der Gewichte pro Sample.
#include "tl_demucs.h"
#include "demucs/model.hpp"
#include "demucs/tensor.hpp"

#include <Eigen/Dense>
#include <algorithm>
#include <cstdlib>
#include <atomic>
#include <cmath>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

struct TLDemucs {
    demucscpp::demucs_model model{};
};

extern "C" {

TLDemucs *tl_demucs_load(const char *path) {
    if (!path) return nullptr;
    // Wir parallelisieren selbst über Segmente: BLAS (Accelerate) pro Thread einspurig,
    // sonst konkurrieren die internen BLAS-Threads mit unseren.
    setenv("VECLIB_MAXIMUM_THREADS", "1", 0);
    auto *m = new TLDemucs;
    bool ok = false;
    try { ok = demucscpp::load_demucs_model(std::string(path), &m->model); } catch (...) { ok = false; }
    if (!ok) { delete m; return nullptr; }
    return m;
}

void tl_demucs_free(TLDemucs *m) { delete m; }

int tl_demucs_sources(const TLDemucs *m) { return m && !m->model.is_4sources ? 6 : 4; }

int tl_demucs_separate(TLDemucs *m, const float *L, const float *R, int n, int threads,
                       float *const *out, tl_demucs_progress_fn progress, void *ctx) {
    if (!m || !L || !out || n <= 0) return -1;
    if (!R) R = L;
    const int S = tl_demucs_sources(m);
    // Demucs rechnet intern in Blöcken von 7,8 s. Segmente werden so gewählt, dass
    // Kern + 2 x Überlappung genau einen Block füllen – so arbeitet jeder Thread
    // einen Block, statt dass ein Thread zwei halbe Blöcke rechnet.
    const int O = TL_DEMUCS_SAMPLE_RATE / 2;                    // 0,5 s Überlappung je Seite
    const int block = (int)(7.8 * TL_DEMUCS_SAMPLE_RATE);
    const int core = block - 2 * O;
    int T = std::max(1, (n + core - 1) / core);
    if (T > threads) T = std::max(1, threads);                  // mehr Material als Threads: längere Segmente
    const int segLen = (n + T - 1) / T;

    std::vector<float> acc((size_t)S * 2 * n, 0.f);
    std::vector<float> wsum((size_t)n, 0.f);
    std::vector<double> prog(T, 0.0);
    std::mutex mtx;
    std::atomic<int> failed{0};

    auto report = [&]() {
        if (!progress) return;
        double p = 0; for (double v : prog) p += v;
        progress(p / T, ctx);
    };

    std::vector<std::thread> pool;
    for (int i = 0; i < T; i++) {
        pool.emplace_back([&, i]() {
            const int core0 = i * segLen, core1 = std::min(n, core0 + segLen);
            const int a = std::max(0, core0 - O), b = std::min(n, core1 + O);
            Eigen::MatrixXf seg(2, b - a);
            for (int k = a; k < b; k++) { seg(0, k - a) = L[k]; seg(1, k - a) = R[k]; }
            demucscpp::ProgressCallback cb = [&, i](float f, const std::string &) {
                std::lock_guard<std::mutex> g(mtx);
                prog[i] = f;
                report();
            };
            Eigen::Tensor3dXf res;
            try { res = demucscpp::demucs_inference(m->model, seg, cb); } catch (...) { failed = 1; return; }
            std::lock_guard<std::mutex> g(mtx);
            for (int k = a; k < b; k++) {
                // Gewicht: 1 im Kern, lineare Rampen in den Überlappungen
                float w = 1.f;
                if (k < core0) w = (float)(k - a + 1) / (float)(core0 - a + 1);
                else if (k >= core1) w = (float)(b - k) / (float)(b - core1 + 1);
                wsum[k] += w;
                for (int s = 0; s < S; s++)
                    for (int c = 0; c < 2; c++)
                        acc[((size_t)s * 2 + c) * n + k] += res(s, c, k - a) * w;
            }
            prog[i] = 1.0;
            report();
        });
    }
    for (auto &t : pool) t.join();
    if (failed) return -2;

    for (int s = 0; s < S && s < 4; s++)
        for (int c = 0; c < 2; c++) {
            float *dst = out[2 * s + c];
            if (!dst) continue;
            const float *src = &acc[((size_t)s * 2 + c) * n];
            for (int k = 0; k < n; k++) dst[k] = wsum[k] > 0 ? src[k] / wsum[k] : 0.f;
        }
    return 0;
}

}
