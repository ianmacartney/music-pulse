#include "PulseRenderer.h"
#include <math.h>

void PulseRendererPrepare(PulseRenderer *r, double sampleRate, UInt32 firstTapBuffer,
                          UInt32 streamCount, const UInt32 *channelCounts, float depth) {
    r->firstTapBuffer = firstTapBuffer;
    r->streamCount = streamCount;
    r->channelCounts = channelCounts;
    r->phaseStep = 2.0 * M_PI * PULSE_RATE_HZ / sampleRate;
    r->smoothing = -expm1(-1.0 / (0.008 * sampleRate));
    r->phase = 0;
    r->depth = 0;
    atomic_init(&r->targetDepth, depth);
    atomic_init(&r->processing, false);
    atomic_init(&r->heardAudio, false);
    atomic_init(&r->renderedAudio, false);
    atomic_init(&r->invalidLayout, false);
    atomic_init(&r->callbacks, 0);
}

static bool hasSignal(const float *samples, UInt32 count) {
    for (UInt32 i = 0; i < count; ++i) {
        if (fabsf(samples[i]) > 0.000001f) return true;
    }
    return false;
}

void PulseRendererRender(PulseRenderer *r, const AudioBufferList *input, AudioBufferList *output) {
    atomic_fetch_add_explicit(&r->callbacks, 1, memory_order_relaxed);
    if (!input || !output || input->mNumberBuffers != r->firstTapBuffer + r->streamCount ||
        output->mNumberBuffers != r->streamCount) {
        atomic_store(&r->invalidLayout, true);
        return;
    }

    bool processing = atomic_load(&r->processing);
    float target = atomic_load_explicit(&r->targetDepth, memory_order_relaxed);
    double nextPhase = r->phase;
    double nextDepth = r->depth;
    UInt32 elapsedFrames = 0;
    for (UInt32 stream = 0; stream < r->streamCount; ++stream) {
        const AudioBuffer *src = &input->mBuffers[r->firstTapBuffer + stream];
        AudioBuffer *dst = &output->mBuffers[stream];
        UInt32 channels = r->channelCounts[stream];
        if (!channels || src->mNumberChannels != channels || dst->mNumberChannels != channels) {
            atomic_store(&r->invalidLayout, true);
            return;
        }

        const float *in = src->mData;
        float *out = dst->mData;
        UInt32 outputFrames = dst->mDataByteSize / sizeof(float) / channels;
        UInt32 inputFrames = in ? src->mDataByteSize / sizeof(float) / channels : 0;
        UInt32 frames = inputFrames < outputFrames ? inputFrames : outputFrames;
        if (!processing) {
            // Listen before taking over. A denied tap may supply valid, silent buffers.
            if (!atomic_load_explicit(&r->heardAudio, memory_order_relaxed) && hasSignal(in, frames * channels))
                atomic_store(&r->heardAudio, true);
            continue;
        }
        // Start every stream at the same phase. Advance through silent frames
        // too: the 16 Hz oscillator follows the output device's clock.
        double phase = r->phase;
        double depth = r->depth;
        for (UInt32 frame = 0; frame < outputFrames; ++frame) {
            depth += (target - depth) * r->smoothing;
            if (frame < frames && out) {
                float gain = (float)(1.0 - 0.5 * depth * (1.0 - cos(phase)));
                for (UInt32 ch = 0; ch < channels; ++ch) *out++ = *in++ * gain;
            }
            phase += r->phaseStep;
            if (phase >= 2.0 * M_PI) phase -= 2.0 * M_PI;
        }
        if (!atomic_load_explicit(&r->renderedAudio, memory_order_relaxed) && dst->mData &&
            hasSignal(dst->mData, frames * channels)) {
            atomic_store(&r->renderedAudio, true);
        }
        if (outputFrames > elapsedFrames) {
            elapsedFrames = outputFrames;
            nextPhase = phase;
            nextDepth = depth;
        }
    }
    r->phase = nextPhase;
    r->depth = nextDepth;
}
