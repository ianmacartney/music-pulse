#pragma once

#include <CoreAudio/CoreAudio.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>

#define PULSE_RATE_HZ 16.0
#define PULSE_DEFAULT_DEPTH 0.12f
#define PULSE_MAX_DEPTH 0.50f

typedef struct {
    // Written during setup and held constant while the I/O callback is running.
    UInt32 firstTapBuffer;
    UInt32 streamCount;
    const UInt32 *channelCounts;
    double phaseStep;
    double smoothing;

    // Owned by the audio thread.
    double phase;
    double depth;

    // The control queue and the audio thread share only lock-free values.
    atomic_bool processing;
    atomic_bool heardAudio;
    atomic_bool renderedAudio;
    atomic_bool invalidLayout;
    atomic_uint callbacks;
    _Atomic(float) targetDepth;
} PulseRenderer;

void PulseRendererPrepare(PulseRenderer *renderer, double sampleRate,
                          UInt32 firstTapBuffer, UInt32 streamCount,
                          const UInt32 *channelCounts, float depth);

// The HAL provides freshly zeroed output buffers for every callback.
void PulseRendererRender(PulseRenderer *renderer, const AudioBufferList *input,
                         AudioBufferList *output);
