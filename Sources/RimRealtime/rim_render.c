#include "rim_render.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

/// Above this a boosted signal is bent towards full scale instead of clipping.
static const float kKnee = 0.9f;

struct RimRender {
    UInt32 tapBuffer;
    _Atomic float gain;
    _Atomic float peak;
    _Atomic bool active;
    // Touched only by the IO thread.
    float applied;
    bool wasActive;
};

RimRender *rim_render_create(UInt32 tapBuffer) {
    RimRender *render = calloc(1, sizeof(RimRender));
    if (!render) return NULL;
    render->tapBuffer = tapBuffer;
    atomic_init(&render->gain, 1.0f);
    atomic_init(&render->peak, 0.0f);
    atomic_init(&render->active, false);
    render->applied = 1.0f;
    return render;
}

void rim_render_destroy(RimRender *render) { free(render); }

void rim_render_set_gain(RimRender *render, float gain) {
    if (!(gain >= 0.0f)) gain = 0.0f;  // also catches NaN
    if (gain > 2.0f) gain = 2.0f;
    atomic_store_explicit(&render->gain, gain, memory_order_relaxed);
}

void rim_render_set_active(RimRender *render, bool active) {
    atomic_store_explicit(&render->active, active, memory_order_release);
}

float rim_render_take_peak(RimRender *render) {
    return atomic_exchange_explicit(&render->peak, 0.0f, memory_order_relaxed);
}

static inline float soften(float sample) {
    float magnitude = fabsf(sample);
    if (magnitude <= kKnee) return sample;
    float room = 1.0f - kKnee;
    return copysignf(kKnee + room * tanhf((magnitude - kKnee) / room), sample);
}

static UInt32 frames_in(const AudioBuffer *buffer) {
    if (!buffer->mData || buffer->mNumberChannels == 0) return 0;
    return buffer->mDataByteSize / (buffer->mNumberChannels * (UInt32)sizeof(float));
}

void rim_render_process(RimRender *render, const AudioBufferList *input, AudioBufferList *output) {
    for (UInt32 i = 0; i < output->mNumberBuffers; i++) {
        if (output->mBuffers[i].mData) memset(output->mBuffers[i].mData, 0, output->mBuffers[i].mDataByteSize);
    }
    if (render->tapBuffer >= input->mNumberBuffers || output->mNumberBuffers == 0) return;

    const AudioBuffer *source = &input->mBuffers[render->tapBuffer];
    UInt32 sourceFrames = frames_in(source);
    if (sourceFrames == 0) return;
    const float *in = source->mData;
    UInt32 inChannels = source->mNumberChannels;

    float loudest = 0.0f;
    for (UInt32 i = 0; i < sourceFrames * inChannels; i++) {
        float magnitude = fabsf(in[i]);
        if (magnitude > loudest) loudest = magnitude;
    }
    if (loudest > atomic_load_explicit(&render->peak, memory_order_relaxed)) {
        atomic_store_explicit(&render->peak, loudest, memory_order_relaxed);
    }

    bool active = atomic_load_explicit(&render->active, memory_order_acquire);
    // The app was audible at full level until now, so ramp from there.
    if (active && !render->wasActive) render->applied = 1.0f;
    render->wasActive = active;
    if (!active) return;

    AudioBuffer *destination = &output->mBuffers[0];
    UInt32 frames = frames_in(destination);
    if (frames > sourceFrames) frames = sourceFrames;
    if (frames == 0) return;
    float *out = destination->mData;
    UInt32 outChannels = destination->mNumberChannels;

    float from = render->applied;
    float to = atomic_load_explicit(&render->gain, memory_order_relaxed);
    float step = (to - from) / (float)frames;
    UInt32 shared = inChannels < outChannels ? inChannels : outChannels;
    for (UInt32 frame = 0; frame < frames; frame++) {
        float gain = from + step * (float)(frame + 1);
        for (UInt32 channel = 0; channel < shared; channel++) {
            float sample = in[frame * inChannels + channel] * gain;
            // At or below unity the signal cannot exceed what the app sent.
            out[frame * outChannels + channel] = gain > 1.0f ? soften(sample) : sample;
        }
    }
    render->applied = to;
}

OSStatus rim_render_io(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                       const AudioTimeStamp *inputTime, AudioBufferList *output,
                       const AudioTimeStamp *outputTime, void *clientData) {
    if (clientData) rim_render_process(clientData, input, output);
    return noErr;
}
