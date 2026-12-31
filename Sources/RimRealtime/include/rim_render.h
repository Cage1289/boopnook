// The audio IO path, in C so that nothing on the realtime thread can allocate,
// lock or touch a reference count.
#ifndef RIM_RENDER_H
#define RIM_RENDER_H

#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>

typedef struct RimRender RimRender;

/// `tapBuffer` is the index of the tap's stream in the aggregate's input list;
/// streams before it belong to the device (a microphone, say) and are ignored.
RimRender * _Nullable rim_render_create(UInt32 tapBuffer);
/// Only after the IOProc has been destroyed.
void rim_render_destroy(RimRender * _Nonnull render);

void rim_render_set_gain(RimRender * _Nonnull render, float gain);
/// While inactive the output is silent and only the input level is measured.
void rim_render_set_active(RimRender * _Nonnull render, bool active);
/// The loudest input sample since the previous call.
float rim_render_take_peak(RimRender * _Nonnull render);

/// One IO cycle over 32-bit float, interleaved buffers.
void rim_render_process(RimRender * _Nonnull render,
                        const AudioBufferList * _Nonnull input,
                        AudioBufferList * _Nonnull output);

/// `AudioDeviceIOProc`; the client data is a `RimRender`.
OSStatus rim_render_io(AudioObjectID device,
                       const AudioTimeStamp * _Nonnull now,
                       const AudioBufferList * _Nonnull input,
                       const AudioTimeStamp * _Nonnull inputTime,
                       AudioBufferList * _Nonnull output,
                       const AudioTimeStamp * _Nonnull outputTime,
                       void * _Nullable clientData);

#endif
