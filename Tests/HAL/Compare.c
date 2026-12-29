// Measure both revisions with the same producer, reader phase and input.
#include <stdint.h>
#ifdef VM_BASELINE
typedef uint8_t UInt8;
typedef uint32_t UInt32;
#endif
#include <Buffer.h>
#include <assert.h>
#include <stdio.h>

static void simulate(unsigned burst, unsigned render, int ppm) {
    VMQueue queue = {0};
    float input[VM_MAX_CAPTURE], output[4096];
    for (unsigned i = 0; i < burst; ++i) input[i] = .25f;
    unsigned produced = 0, first = UINT32_MAX, unexpected = 0;
    for (unsigned time = 0; time < VM_RATE * 120; time += render) {
        while (produced < time * (1 + ppm / 1e6) + 180 * sin(produced * .00113)) {
            for (unsigned offset = 0; offset < burst; offset += VM_MAX_SAMPLES) {
                unsigned size = burst - offset;
                if (size > VM_MAX_SAMPLES) size = VM_MAX_SAMPLES;
                const uint8_t *data = (const uint8_t *)(input + offset);
#ifdef VM_BASELINE
                push(&queue, data, size);
#else
                push(&queue, data, size, produced, VM_RATE * VM_STREAM_GAP_MS / 1000);
#endif
            }
            produced += burst;
        }
        pull(&queue, output, render);
        assert(queue.tail <= queue.head && queue.head - queue.tail <= Capacity);
        for (unsigned i = 0; i < render; ++i) {
            if (first == UINT32_MAX && output[i] != 0) first = time + i;
            if (first != UINT32_MAX && output[i] != .25f) ++unexpected;
        }
    }
    assert(first != UINT32_MAX);
    printf("%u,%u,%d,%u,%u\n", burst, render, ppm, first, unexpected);
}

int main(void) {
    const unsigned sizes[] = {960, 1200, 1920, 2048, 3840, 4096, 8192};
    for (unsigned i = 0; i < sizeof sizes / sizeof *sizes; ++i)
        for (unsigned n = 128; n <= 4096; n *= 2)
            for (int ppm = -200; ppm <= 200; ppm += 400) simulate(sizes[i], n, ppm);
    return 0;
}
