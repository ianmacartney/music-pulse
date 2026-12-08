#include "PulseRenderer.h"
#include <assert.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static AudioBufferList *list(UInt32 count) {
    AudioBufferList *result = calloc(1, offsetof(AudioBufferList, mBuffers) + count * sizeof(AudioBuffer));
    assert(result);
    result->mNumberBuffers = count;
    return result;
}

static AudioBuffer buffer(UInt32 channels, UInt32 frames, float *samples) {
    return (AudioBuffer){channels, frames * channels * (UInt32)sizeof(float), samples};
}

static void closeEnough(double actual, double expected) {
    assert(fabs(actual - expected) < 0.000002);
}

static void checkOneSecond(unsigned rate) {
    UInt32 channels[] = {2, 1};
    const float depth = PULSE_DEFAULT_DEPTH;
    PulseRenderer r;
    PulseRendererPrepare(&r, rate, 0, 2, channels, depth);
    r.depth = depth; // Measure the steady-state envelope separately from the ramp.
    atomic_store(&r.processing, true);

    AudioBufferList *input = list(2), *output = list(2);
    float stereo[1024], mono[512], stereoOut[1024], monoOut[512];
    for (size_t i = 0; i < 512; ++i) {
        stereo[i * 2] = 0.8f;
        stereo[i * 2 + 1] = -0.4f;
        mono[i] = -0.5f;
    }
    for (unsigned pos = 0; pos < rate;) {
        unsigned frames = pos % 2 ? 512 : 127;
        if (pos + frames > rate) frames = rate - pos;
        input->mBuffers[0] = buffer(2, frames, stereo);
        input->mBuffers[1] = buffer(1, frames, mono);
        output->mBuffers[0] = buffer(2, frames, stereoOut);
        output->mBuffers[1] = buffer(1, frames, monoOut);
        PulseRendererRender(&r, input, output);
        for (unsigned i = 0; i < frames; ++i) {
            double expected = 1 - depth * (1 - cos(2 * M_PI * 16 * (pos + i) / rate)) / 2;
            closeEnough(stereoOut[2*i], 0.8 * expected);
            closeEnough(stereoOut[2*i + 1], -0.4 * expected);
            closeEnough(monoOut[i], -0.5 * expected);
        }
        pos += frames;
    }
    assert(!atomic_load(&r.invalidLayout));
    free(input);
    free(output);
}

static void checkListenAndRoute() {
    UInt32 channels[] = {1};
    PulseRenderer r;
    PulseRendererPrepare(&r, 48000, 1, 1, channels, 0);
    AudioBufferList *input = list(2), *output = list(1);
    float physical[] = {0.5f, 1, -1, 0.1f};
    float music[] = {0, 0, 0, 0};
    float out[4] = {0};
    input->mBuffers[0] = buffer(1, 4, physical);
    input->mBuffers[1] = buffer(1, 4, music);
    output->mBuffers[0] = buffer(1, 4, out);
    PulseRendererRender(&r, input, output);
    assert(!atomic_load(&r.heardAudio)); // A microphone can never arm the route.
    music[0] = -0.5f;
    PulseRendererRender(&r, input, output);
    assert(atomic_load(&r.heardAudio));
    assert(!atomic_load(&r.renderedAudio));
    assert(out[0] == 0); // No second copy while direct playback is still active.

    atomic_store(&r.processing, true);
    PulseRendererRender(&r, input, output);
    assert(atomic_load(&r.renderedAudio));
    assert(!memcmp(music, out, sizeof(out))); // Bit-exact at zero depth.
    input->mBuffers[1].mDataByteSize = sizeof(float);
    memset(out, 0, sizeof(out));
    PulseRendererRender(&r, input, output);
    assert(out[0] == -0.5f && out[1] == 0 && out[3] == 0);
    input->mBuffers[1].mData = NULL;
    memset(out, 0, sizeof(out));
    PulseRendererRender(&r, input, output);
    assert(out[0] == 0);
    closeEnough(r.phase, 12 * r.phaseStep); // Missing input still consumes output time.
    input->mBuffers[1].mNumberChannels = 2;
    PulseRendererRender(&r, input, output);
    assert(atomic_load(&r.invalidLayout));
    free(input);
    free(output);
}

static void checkDepthChanges() {
    PulseRenderer r;
    UInt32 channels = 1;
    PulseRendererPrepare(&r, 48000, 0, 1, &channels, PULSE_MAX_DEPTH);
    atomic_store(&r.processing, true);
    AudioBufferList *input = list(1), *output = list(1);
    float in[512], out[512];
    for (unsigned i = 0; i < 512; ++i) in[i] = 1.0f;
    input->mBuffers[0] = buffer(1, 512, in);
    output->mBuffers[0] = buffer(1, 512, out);
    float previous = 1;
    for (unsigned block = 0; block < 40; ++block) {
        if (block == 20) {
            closeEnough(r.depth, PULSE_MAX_DEPTH);
            atomic_store(&r.targetDepth, 0);
        }
        PulseRendererRender(&r, input, output);
        for (unsigned i = 0; i < 512; ++i) {
            assert(out[i] >= 1.0 - PULSE_MAX_DEPTH && out[i] <= 1.0);
            assert(fabs(out[i] - previous) < 0.002);
            previous = out[i];
        }
    }
    closeEnough(r.depth, 0);
    free(input);
    free(output);
}

int main(void) {
    checkOneSecond(44100);
    checkOneSecond(48000);
    checkOneSecond(96000);
    puts("PASS: 16 Hz and 12% depth across buffer boundaries, with stereo and mono streams in phase, at 44.1/48/96 kHz");
    checkListenAndRoute();
    puts("PASS: silent permission probe, hardware inputs excluded, lossless bypass, truncated input and layout changes");
    checkDepthChanges();
    puts("PASS: bounded, smooth gain on strength changes and release");
    return 0;
}
