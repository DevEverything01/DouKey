// Host-independent tests of the production ring. No audio devices or sleeps.
#include "Buffer.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>

static void writeBurst(VMQueue *q, const float *data, unsigned count, uint64_t stamp) {
    while (count) {
        unsigned packet = count > VM_MAX_SAMPLES ? VM_MAX_SAMPLES : count;
        push(q, (const uint8_t *)data, packet, stamp, VM_RATE * VM_STREAM_GAP_MS / 1000);
        count -= packet;
        data += packet;
    }
}

static void boundaries(void) {
    VMQueue q = {0};
    float pcm[VM_MAX_CAPTURE], out[1024];
    for (int i = 0; i < VM_MAX_CAPTURE; ++i) pcm[i] = .25f;
    pcm[0] = NAN;
    pcm[1] = INFINITY;
    pcm[2] = 3;
    pcm[3] = -2;
    writeBurst(&q, pcm, 2048, 7);
    pull(&q, out, 1024);
    for (int i = 0; i < 1024; ++i) assert(out[i] == 0);
    pull(&q, out, 512);
    assert(out[0] == 0 && fabsf(out[1]) < .001 && out[2] > .99 && out[3] < -.99);
    flush(&q);
    pull(&q, out, 512);
    for (int i = 0; i < 512; ++i) assert(out[i] == 0);
    assert(q.head == q.tail && q.burst == 0);
    for (int i = 0; i < VM_MAX_CAPTURE; ++i) pcm[i] = .25f;
    writeBurst(&q, pcm, VM_MAX_CAPTURE, 8);
    assert(q.burst == VM_MAX_CAPTURE);
    for (int i = 0; i < 18; ++i) pull(&q, out, 512);
    assert(!q.primed && q.tail == q.head);
    for (int i = 0; i < VM_MAX_CAPTURE; ++i) pcm[i] = -.25f;
    writeBurst(&q, pcm, 2048, 9);
    pull(&q, out, 1024);
    for (int i = 0; i < 1024; ++i) assert(out[i] == 0);
    pull(&q, out, 512);
    for (int i = 0; i < 512; ++i) assert(out[i] == -.25f);
    for (int i = 0; i < Capacity / 2048; ++i) writeBurst(&q, pcm, 2048, 10 + i);
    pull(&q, out, 512);
    assert(q.head == q.tail);
    for (int i = 0; i < 512; ++i) assert(out[i] == 0);
}

// The ingress clock here counts samples. A producer can be silent for
// less than the 500 ms writer lease while 20 ms of old speech is held.
static void partialPrimeAfterPause(void) {
    const unsigned limit = VM_RATE * VM_STREAM_GAP_MS / 1000;
    const unsigned pauses[] = {limit, limit + 1, VM_RATE * 400 / 1000};
    for (unsigned i = 0; i < sizeof pauses / sizeof *pauses; ++i) {
        VMQueue q = {0};
        float pcm[2048], out[1024];
        for (int j = 0; j < 960; ++j) pcm[j] = .25f;
        writeBurst(&q, pcm, 960, 0);
        for (unsigned elapsed = 0; elapsed + 512 <= pauses[i]; elapsed += 512) {
            pull(&q, out, 512);
            for (int j = 0; j < 512; ++j) assert(out[j] == 0);
        }
        for (int j = 0; j < 2048; ++j) pcm[j] = -.25f;
        writeBurst(&q, pcm, 2048, pauses[i]);
        bool expired = pauses[i] > limit;
        assert(q.epoch == (unsigned)expired);
        pull(&q, out, 1024);
        pull(&q, out, 256);
        for (int j = 0; j < 256; ++j) assert(out[j] == (expired ? -.25f : .25f));
    }
}

static VMQueue shared;
static atomic_bool done;
static void *produce(void *unused) {
    (void)unused;
    float pcm[480];
    for (int i = 1; i <= 12000; ++i) {
        if (i % 13 == 0) flush(&shared);
        for (int j = 0; j < 480; ++j) pcm[j] = (i / 13) % 2 ? -.25f : .25f;
        writeBurst(&shared, pcm, 480, i);
    }
    atomic_store(&done, true);
    return NULL;
}

static void concurrentSwitch(void) {
    pthread_t writer;
    assert(pthread_create(&writer, NULL, produce, NULL) == 0);
    do {
        float out[128];
        pull(&shared, out, 128);
        float sign = 0;
        for (int i = 0; i < 128; ++i) {
            if (!out[i]) continue;
            assert(fabsf(out[i]) == .25f && (sign == 0 || out[i] == sign));
            sign = out[i];
        }
    } while (!atomic_load(&done));
    assert(pthread_join(writer, NULL) == 0);
}

// DC exposes even one padded sample. Also verify advancement, since DC
// alone cannot reveal a catch-up skip, discarded writes or a stalled cursor.
// Use both the legacy HAL fixture's phase and end-of-burst delivery.
static void simulate(unsigned block, unsigned burst, int ppm, unsigned offset) {
    VMQueue q = {0};
    float out[MaxRender], pcm[VM_MAX_CAPTURE];
    for (unsigned i = 0; i < burst; ++i) pcm[i] = .25f;
    unsigned produced = 0, first = 0;
    for (unsigned t = 0; t < VM_RATE * 120; t += block) {
        while (produced + offset < t * (1 + ppm / 1e6) + 180 * sin(produced * .00113)) {
            writeBurst(&q, pcm, burst, produced);
            produced += burst;
        }
        uint64_t tail = q.tail;
        assert(q.head == produced && q.epoch == 0);
        pull(&q, out, block);
        unsigned prefix = 0;
        if (!first) {
            while (prefix < block && !out[prefix]) ++prefix;
            if (prefix < block) first = t + prefix;
        }
        unsigned rendered = block - prefix;
        assert(q.tail >= tail && q.tail <= q.head && q.head - q.tail <= Capacity);
        assert(q.tail - tail <= (rendered * 1002 + 999) / 1000);
        assert(q.tail - tail >= rendered * 998 / 1000);
        for (unsigned i = prefix; i < block; ++i) assert(out[i] == .25f);
    }
    assert(first && first <= Prime + 2 * block + offset + burst);
    if (getenv("VM_TIMING")) printf("%u,%u,%d,%u,%u\n", burst, block, ppm, offset, first);
}

// A short packet after a split USB burst must not instantly collapse the
// lag limit and cause the reader to delete thousands of unplayed samples.
static void alternatingBursts(void) {
    VMQueue q = {0};
    float pcm[VM_MAX_CAPTURE], out[128];
    for (int i = 0; i < VM_MAX_CAPTURE; ++i) pcm[i] = .25f;
    unsigned produced = 0, burst = VM_MAX_CAPTURE;
    for (unsigned t = 0; t < VM_RATE * 20; t += 128) {
        while (produced < t) {
            writeBurst(&q, pcm, burst, produced);
            produced += burst;
            burst = burst == VM_MAX_CAPTURE ? 480 : VM_MAX_CAPTURE;
        }
        uint64_t tail = q.tail;
        pull(&q, out, 128);
        assert(q.tail - tail <= 129 && q.epoch == 0);
        if (t > Prime) {
            for (int i = 0; i < 128; ++i) assert(out[i] == .25f);
        }
    }
}

int main(void) {
    boundaries();
    partialPrimeAfterPause();
    concurrentSwitch();
    alternatingBursts();
    const unsigned sizes[] = {960, 1200, 1920, 2048, 3840, 4096, 8192};
    unsigned total = 0;
    for (size_t i = 0; i < sizeof(sizes) / sizeof(sizes[0]); ++i) {
        for (unsigned block = 128; block <= MaxRender; block *= 2) {
            for (int ppm = -200; ppm <= 200; ppm += 400) {
                simulate(block, sizes[i], ppm, 0);
                simulate(block, sizes[i], ppm, sizes[i]);
                total += 2;
            }
        }
    }
    printf("PASS: ring boundaries, partial prime expiry, concurrent flush, alternating bursts and %u timing cases\n", total);
    return 0;
}
