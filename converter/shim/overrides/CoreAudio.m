// CoreAudio's Mac device API. iOS exports these functions, but the Hades II port found that
// calling them crashes the app, so nothing here forwards to the real ones: they describe one
// made-up stereo 48 kHz output device and no input. Sound itself goes through AudioQueue
// (see AudioToolbox.m), which needs no device.
// Adapted from hades2-ios, shims/CoreAudioMac/CoreAudioMac.c (MIT, Copyright (c) 2026 pythontyphon).
#import <Foundation/Foundation.h>
#import <CoreAudioTypes/CoreAudioTypes.h>
#import <AVFAudio/AVFAudio.h>

__asm__(".linker_option \"-framework\", \"AVFAudio\"");

#define EXPORT __attribute__((visibility("default")))
typedef UInt32 AudioObjectID;
typedef struct { UInt32 mSelector, mScope, mElement; } AudioObjectPropertyAddress;
typedef OSStatus (*AudioObjectPropertyListenerProc)(AudioObjectID, UInt32, const AudioObjectPropertyAddress *, void *);
enum { kDevice = 2, kUnknownProperty = 'who?', kBadSize = '!siz' };

// iOS's default category goes quiet with the ring/silent switch; games on a Mac don't.
// Done at the first question about devices, not while libraries are still loading.
static void PlayThroughSilentSwitch(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *e = nil;
        if (![AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:&e]) NSLog(@"SHIM audio category: %@", e);
    });
}

// Reports the property's size, and copies its value when out is set.
static OSStatus Property(AudioObjectID obj, const AudioObjectPropertyAddress *a, UInt32 *size, void *out) {
    PlayThroughSilentSwitch();
    union { UInt32 number; pid_t pid; Float64 rate; CFStringRef string; AudioBufferList buffers; } v;
    memset(&v, 0, sizeof v);
    UInt32 n;
    BOOL isString = NO;
    switch (a->mSelector) {
        case 'dev#':  // kAudioHardwarePropertyDevices
        case 'dOut':  // kAudioHardwarePropertyDefaultOutputDevice
        case 'sOut':  // kAudioHardwarePropertyDefaultSystemOutputDevice
            v.number = kDevice; n = sizeof v.number; break;
        case 'livn':  // kAudioDevicePropertyDeviceIsAlive: SDL2 won't open a device without it
            v.number = 1; n = sizeof v.number; break;
        case 'oink':  // kAudioDevicePropertyHogMode: nobody has exclusive use
            v.pid = -1; n = sizeof v.pid; break;
        case 'nsrt':  // kAudioDevicePropertyNominalSampleRate
            v.rate = 48000; n = sizeof v.rate; break;
        case 'slay':  // kAudioDevicePropertyStreamConfiguration: stereo out, nothing in
            if (a->mScope != 'inpt') { v.buffers.mNumberBuffers = 1; v.buffers.mBuffers[0].mNumberChannels = 2; }
            n = sizeof v.buffers; break;
        case 'uid ':  // kAudioDevicePropertyDeviceUID
            v.string = CFSTR("ShimOutput"); n = sizeof v.string; isString = YES; break;
        case 'lnam':  // kAudioObjectPropertyName
            v.string = CFSTR("Built-in Output"); n = sizeof v.string; isString = YES; break;
        default: {
            UInt32 s = CFSwapInt32HostToBig(a->mSelector);
            NSLog(@"SHIM CoreAudio: no answer for property '%.4s' of object %u", (char *)&s, obj);
            return kUnknownProperty;
        }
    }
    if (out) {
        if (*size < n) return kBadSize;
        if (isString) CFRetain(v.string);  // the caller releases it
        memcpy(out, &v, n);
    }
    *size = n;
    return noErr;
}

EXPORT OSStatus AudioObjectGetPropertyDataSize(AudioObjectID obj, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *size) {
    return Property(obj, a, size, NULL);
}
EXPORT OSStatus AudioObjectGetPropertyData(AudioObjectID obj, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *size, void *data) {
    return Property(obj, a, size, data);
}
EXPORT Boolean AudioObjectHasProperty(AudioObjectID obj, const AudioObjectPropertyAddress *a) {
    UInt32 size = 0;
    return Property(obj, a, &size, NULL) == noErr;
}
EXPORT OSStatus AudioObjectSetPropertyData(AudioObjectID obj, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 size, const void *data) { return noErr; }

// The device never changes, so listeners never fire.
EXPORT OSStatus AudioObjectAddPropertyListener(AudioObjectID obj, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc proc, void *ctx) { return noErr; }
EXPORT OSStatus AudioObjectRemovePropertyListener(AudioObjectID obj, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc proc, void *ctx) { return noErr; }
