// SDL2 points its audio queue at a device by ID and gives up on sound if that fails. The only
// device is the made-up one in CoreAudio.m, which the real queue wouldn't recognize. iOS plays
// through the current output anyway, so accept that one property and pass the rest on.
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>

__attribute__((visibility("default")))
OSStatus AudioQueueSetProperty(AudioQueueRef queue, AudioQueuePropertyID property, const void *data, UInt32 size) {
    if (property == 'aqcd') return noErr;  // kAudioQueueProperty_CurrentDevice
    static OSStatus (*real)(AudioQueueRef, AudioQueuePropertyID, const void *, UInt32);
    if (!real) real = dlsym(dlopen("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox", RTLD_LAZY), "AudioQueueSetProperty");
    return real(queue, property, data, size);
}
