#include "WavesRealtimeSupport.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>

enum { capacity = 32768 };
struct DeckSamples {
    _Atomic uint64_t read;
    _Atomic uint64_t written;
    _Atomic bool gap;
    float stereo[capacity][2];
};

DeckSamples *DeckSamplesCreate(void) {
    DeckSamples *s = calloc(1, sizeof(*s));
    if (s) {
        atomic_init(&s->read, 0);
        atomic_init(&s->written, 0);
        atomic_init(&s->gap, false);
    }
    return s;
}

void DeckSamplesDestroy(DeckSamples *s) { free(s); }

static float sample(const void *data, size_t i, uint32_t kind) {
    if (kind == 16) return ((const int16_t *)data)[i] / 32768.f;
    if (kind == 32) return ((const int32_t *)data)[i] / 2147483648.f;
    float x = ((const float *)data)[i];
    return isfinite(x) ? fmaxf(-1, fminf(1, x)) : 0;
}

void DeckSamplesPush(DeckSamples *s, const void *left, const void *right,
                     uint32_t stride, uint32_t frames, uint32_t kind) {
    uint64_t w = atomic_load_explicit(&s->written, memory_order_relaxed);
    uint64_t r = atomic_load_explicit(&s->read, memory_order_acquire);
    if (frames > capacity - (w - r)) {
        atomic_store_explicit(&s->gap, true, memory_order_release);
        return;
    }
    for (size_t i = 0; i < frames; ++i) {
        float *out = s->stereo[(w + i) % capacity];
        out[0] = sample(left, i * stride, kind);
        out[1] = sample(right, i * stride, kind);
    }
    atomic_store_explicit(&s->written, w + frames, memory_order_release);
}

uint32_t DeckSamplesTake(DeckSamples *s, float *out, uint32_t limit, bool *gap) {
    uint64_t r = atomic_load_explicit(&s->read, memory_order_relaxed);
    uint64_t w = atomic_load_explicit(&s->written, memory_order_acquire);
    *gap = atomic_exchange_explicit(&s->gap, false, memory_order_acq_rel);
    if (*gap) {
        atomic_store_explicit(&s->read, w, memory_order_release);
        return 0;
    }
    uint32_t count = (uint32_t)(w - r);
    if (count > limit) count = limit;
    for (size_t i = 0; i < count; ++i) {
        const float *in = s->stereo[(r + i) % capacity];
        out[2 * i] = in[0];
        out[2 * i + 1] = in[1];
    }
    atomic_store_explicit(&s->read, r + count, memory_order_release);
    return count;
}
