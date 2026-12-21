// ngram-draft-cost.cpp — measure the per-token cost of an ngram-mod draft on THIS machine.
//
// WHY: the Strata depth controller (common/spec_cost.hpp) prices a speculative round as
//   step_ms(k) = dense + cpu_moe + sync + k * draft_ms
// and refuses to speculate unless a depth beats plain decoding by min_gain. For a dense model
// drafted by ngram_mod, two of those three non-dense terms are structurally 0 (no expert tier,
// no sync), so the entire decision rests on DENSE_MS versus DRAFT_MS. Getting DRAFT_MS wrong
// by 10x silently decides the experiment, so it is measured rather than assumed.
//
// This compiles against common/ngram-mod.cpp alone (no llama, no ggml) and times the lookup
// path that draft_one() runs once per drafted token.
//
// WHAT IT IS NOT: a complete draft cost. It times hashing + probe only, so it is a LOWER BOUND
// — the caller's per-token bookkeeping (batch assembly, sampler reset, result push) is not
// included. The bias is toward drafting deeper than optimal, which is the direction an
// under-measured draft cost pushes, and it is recorded as such in spec-cost.env.
#include "ngram-mod.h"

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <vector>

int main(int argc, char ** argv) {
    const uint16_t n     = argc > 1 ? (uint16_t) atoi(argv[1]) : 8;      // ngram order
    const size_t   size  = argc > 2 ? (size_t) strtoull(argv[2], nullptr, 10) : (1u << 22);
    const int      reps  = argc > 3 ? atoi(argv[3]) : 3;                 // timing repetitions

    std::vector<common_ngram_mod::entry_t> toks(size_t(n) + (1u << 21));
    uint64_t s = 0x2545F4914F6CDD1DULL;
    for (auto & t : toks) {   // xorshift64: deterministic corpus, no RNG dependency
        s ^= s << 13; s ^= s >> 7; s ^= s << 17;
        t = (common_ngram_mod::entry_t) (s % 100000);
    }

    common_ngram_mod g(n, size);
    for (size_t i = 0; i + n < toks.size(); ++i) {
        g.add(toks.data() + i);
    }

    double best_us = -1.0;
    for (int r = 0; r < reps; ++r) {
        long long sink = 0;
        const auto t0 = std::chrono::steady_clock::now();
        for (size_t i = 0; i + n < toks.size(); ++i) {
            sink += g.get(toks.data() + i);
        }
        const auto t1 = std::chrono::steady_clock::now();
        const double us = std::chrono::duration<double, std::micro>(t1 - t0).count()
                        / (double) (toks.size() - n);
        if (best_us < 0.0 || us < best_us) { best_us = us; }
        printf("rep %d: %.6f us/lookup (sink %lld)\n", r, us, sink);
    }

    printf("NGRAM_ORDER=%u TABLE=%zu USED=%zu BYTES=%zu\n", n, g.size(), g.get_used(), g.size_bytes());
    printf("DRAFT_US_PER_TOKEN=%.6f\n", best_us);
    printf("LLAMA_SPEC_COST_DRAFT_MS=%.8f\n", best_us / 1000.0);
    return 0;
}
