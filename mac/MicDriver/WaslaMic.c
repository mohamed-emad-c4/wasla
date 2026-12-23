// The "Wasla" microphone other Mac apps see: an audio server plug-in with one device.
// Wasla.app plays the phone's sound into its output, and apps record it from its input.
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <string.h>

enum { kPlugIn = kAudioObjectPlugInObject, kDevice = 2, kInput = 3, kOutput = 4 };
#define RATE 48000.0
#define CHANNELS 2
#define RING 16384 // frames; also how often the clock reports a zero time stamp

static AudioServerPlugInHostRef host;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static UInt32 running;
static UInt64 anchor, periods;
static Float64 ticksPerFrame;
static Float32 ring[RING * CHANNELS];
static int64_t written; // one past the last frame written

static HRESULT QueryInterface(void *driver, REFIID uuid, LPVOID *out);
static ULONG AddRef(void *driver) { return 1; }
static ULONG Release(void *driver) { return 1; }

static OSStatus Initialize(AudioServerPlugInDriverRef d, AudioServerPlugInHostRef h) {
    host = h;
    struct mach_timebase_info base;
    mach_timebase_info(&base);
    ticksPerFrame = 1e9 * base.denom / base.numer / RATE;
    return 0;
}
static OSStatus CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef a, const AudioServerPlugInClientInfo *c, AudioObjectID *o) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID o) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus AddClient(AudioServerPlugInDriverRef d, AudioObjectID o, const AudioServerPlugInClientInfo *c) { return 0; }
static OSStatus RemoveClient(AudioServerPlugInDriverRef d, AudioObjectID o, const AudioServerPlugInClientInfo *c) { return 0; }
static OSStatus PerformChange(AudioServerPlugInDriverRef d, AudioObjectID o, UInt64 a, void *i) { return 0; }
static OSStatus AbortChange(AudioServerPlugInDriverRef d, AudioObjectID o, UInt64 a, void *i) { return 0; }

static AudioStreamBasicDescription format(void) {
    AudioStreamBasicDescription f = { RATE, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked,
        sizeof(Float32) * CHANNELS, 1, sizeof(Float32) * CHANNELS, CHANNELS, 32, 0 };
    return f;
}

// Writes the property into `out` and returns its size, or -1 when the object has no such property.
static int property(AudioObjectID object, const AudioObjectPropertyAddress *a, UInt32 qualifierSize, const void *qualifier, void *out) {
#define PUT(type, value) do { type v = (value); memcpy(out, &v, sizeof v); return sizeof v; } while (0)
#define TEXT(value) PUT(CFStringRef, CFSTR(value))
#define NOTHING return 0
    Boolean stream = object == kInput || object == kOutput;
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: PUT(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: PUT(AudioClassID, object == kPlugIn ? kAudioPlugInClassID : object == kDevice ? kAudioDeviceClassID : kAudioStreamClassID);
    case kAudioObjectPropertyOwner: PUT(AudioObjectID, object == kPlugIn ? kAudioObjectUnknown : object == kDevice ? kPlugIn : kDevice);
    }
    if (object == kPlugIn) switch (a->mSelector) {
        case kAudioObjectPropertyManufacturer: TEXT("Wasla");
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList: PUT(AudioObjectID, kDevice);
        case kAudioPlugInPropertyTranslateUIDToDevice:
            PUT(AudioObjectID, qualifierSize == sizeof(CFStringRef) && CFEqual(*(const CFStringRef *)qualifier, CFSTR("dev.wasla.mic")) ? kDevice : kAudioObjectUnknown);
        case kAudioPlugInPropertyResourceBundle: TEXT("");
    }
    if (object == kDevice) switch (a->mSelector) {
        case kAudioObjectPropertyName: TEXT("Wasla");
        case kAudioObjectPropertyManufacturer: TEXT("Wasla");
        case kAudioDevicePropertyDeviceUID: TEXT("dev.wasla.mic");
        case kAudioDevicePropertyModelUID: TEXT("dev.wasla.mic.model");
        case kAudioDevicePropertyTransportType: PUT(UInt32, kAudioDeviceTransportTypeVirtual);
        case kAudioDevicePropertyRelatedDevices: PUT(AudioObjectID, kDevice);
        case kAudioDevicePropertyClockDomain: PUT(UInt32, 0);
        case kAudioDevicePropertyDeviceIsAlive: PUT(UInt32, 1);
        case kAudioDevicePropertyDeviceIsRunning: PUT(UInt32, running > 0);
        // Offered as a microphone, never as the Mac's speaker.
        case kAudioDevicePropertyDeviceCanBeDefaultDevice: PUT(UInt32, a->mScope == kAudioObjectPropertyScopeInput);
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: PUT(UInt32, 0);
        case kAudioDevicePropertyLatency: PUT(UInt32, 0);
        case kAudioDevicePropertySafetyOffset: PUT(UInt32, 0);
        case kAudioDevicePropertyNominalSampleRate: PUT(Float64, RATE);
        case kAudioDevicePropertyAvailableNominalSampleRates: { AudioValueRange r = { RATE, RATE }; PUT(AudioValueRange, r); }
        case kAudioDevicePropertyIsHidden: PUT(UInt32, 0);
        case kAudioDevicePropertyZeroTimeStampPeriod: PUT(UInt32, RING);
        case kAudioObjectPropertyControlList: NOTHING;
        case kAudioDevicePropertyPreferredChannelsForStereo: { UInt32 pair[2] = { 1, 2 }; memcpy(out, pair, sizeof pair); return sizeof pair; }
        case kAudioObjectPropertyOwnedObjects:
        case kAudioDevicePropertyStreams: {
            AudioObjectID ids[2]; int n = 0;
            if (a->mScope != kAudioObjectPropertyScopeOutput) ids[n++] = kInput;
            if (a->mScope != kAudioObjectPropertyScopeInput) ids[n++] = kOutput;
            memcpy(out, ids, n * sizeof *ids); return n * (int)sizeof *ids;
        }
    }
    if (stream) switch (a->mSelector) {
        case kAudioObjectPropertyOwnedObjects: NOTHING;
        case kAudioStreamPropertyIsActive: PUT(UInt32, 1);
        case kAudioStreamPropertyDirection: PUT(UInt32, object == kInput);
        case kAudioStreamPropertyTerminalType: PUT(UInt32, object == kInput ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeSpeaker);
        case kAudioStreamPropertyStartingChannel: PUT(UInt32, 1);
        case kAudioStreamPropertyLatency: PUT(UInt32, 0);
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat: PUT(AudioStreamBasicDescription, format());
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats: { AudioStreamRangedDescription r = { format(), { RATE, RATE } }; PUT(AudioStreamRangedDescription, r); }
    }
    return -1;
}

static Boolean HasProperty(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a) {
    UInt64 space[16];
    CFStringRef none = CFSTR("");
    return o >= kPlugIn && o <= kOutput && property(o, a, sizeof none, &none, space) >= 0;
}
static OSStatus IsSettable(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a, Boolean *out) {
    if (!HasProperty(d, o, p, a)) return kAudioHardwareUnknownPropertyError;
    *out = false;
    return 0;
}
static OSStatus DataSize(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *out) {
    UInt64 space[16];
    CFStringRef none = CFSTR("");
    int size = o >= kPlugIn && o <= kOutput ? property(o, a, sizeof none, &none, space) : -1;
    if (size < 0) return kAudioHardwareUnknownPropertyError;
    *out = size;
    return 0;
}
static OSStatus GetData(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 in, UInt32 *used, void *out) {
    UInt64 space[16];
    int size = o >= kPlugIn && o <= kOutput ? property(o, a, qs, q, space) : -1;
    if (size < 0) return kAudioHardwareUnknownPropertyError;
    // A list may be read short; a single value may not.
    if ((UInt32)size > in) {
        if (a->mSelector != kAudioObjectPropertyOwnedObjects && a->mSelector != kAudioDevicePropertyStreams && a->mSelector != kAudioPlugInPropertyDeviceList) return kAudioHardwareBadPropertySizeError;
        size = in - in % sizeof(AudioObjectID);
    }
    memcpy(out, space, size);
    *used = size;
    return 0;
}
static OSStatus SetData(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 size, const void *data) { return kAudioHardwareUnsupportedOperationError; }

static OSStatus StartIO(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client) {
    pthread_mutex_lock(&lock);
    if (running++ == 0) { anchor = mach_absolute_time(); periods = 0; written = 0; memset(ring, 0, sizeof ring); }
    pthread_mutex_unlock(&lock);
    return 0;
}
static OSStatus StopIO(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client) {
    pthread_mutex_lock(&lock);
    if (running > 0) running--;
    pthread_mutex_unlock(&lock);
    return 0;
}
static OSStatus ZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client, Float64 *sample, UInt64 *time, UInt64 *seed) {
    pthread_mutex_lock(&lock);
    Float64 period = ticksPerFrame * RING;
    while (mach_absolute_time() >= anchor + (UInt64)((periods + 1) * period)) periods++;
    *sample = (Float64)periods * RING;
    *time = anchor + (UInt64)(periods * period);
    *seed = 1;
    pthread_mutex_unlock(&lock);
    return 0;
}
static OSStatus WillDo(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client, UInt32 operation, Boolean *will, Boolean *inPlace) {
    *will = operation == kAudioServerPlugInIOOperationReadInput || operation == kAudioServerPlugInIOOperationWriteMix;
    *inPlace = true;
    return 0;
}
static OSStatus BeginIO(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client, UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *info) { return 0; }
static OSStatus EndIO(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 client, UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *info) { return 0; }

static OSStatus DoIO(AudioServerPlugInDriverRef d, AudioObjectID o, AudioObjectID stream, UInt32 client, UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *info, void *main, void *secondary) {
    Float32 *samples = main;
    pthread_mutex_lock(&lock);
    if (operation == kAudioServerPlugInIOOperationWriteMix) {
        int64_t start = (int64_t)info->mOutputTime.mSampleTime;
        // Silence whatever was skipped, so old sound is not heard again.
        for (int64_t at = written > start - RING ? written : start - RING; at < start; at++) memset(&ring[(at % RING) * CHANNELS], 0, sizeof(Float32) * CHANNELS);
        for (UInt32 i = 0; i < frames; i++) memcpy(&ring[((start + i) % RING) * CHANNELS], &samples[i * CHANNELS], sizeof(Float32) * CHANNELS);
        written = start + frames;
    } else if (operation == kAudioServerPlugInIOOperationReadInput) {
        int64_t start = (int64_t)info->mInputTime.mSampleTime;
        for (UInt32 i = 0; i < frames; i++) {
            int64_t at = start + i;
            if (at >= 0 && at < written && at >= written - RING) memcpy(&samples[i * CHANNELS], &ring[(at % RING) * CHANNELS], sizeof(Float32) * CHANNELS);
            else memset(&samples[i * CHANNELS], 0, sizeof(Float32) * CHANNELS);
        }
    }
    pthread_mutex_unlock(&lock);
    return 0;
}

static AudioServerPlugInDriverInterface interface = {
    NULL, QueryInterface, AddRef, Release, Initialize, CreateDevice, DestroyDevice, AddClient, RemoveClient, PerformChange, AbortChange,
    HasProperty, IsSettable, DataSize, GetData, SetData, StartIO, StopIO, ZeroTimeStamp, WillDo, BeginIO, DoIO, EndIO
};
static AudioServerPlugInDriverInterface *interfacePointer = &interface;
static AudioServerPlugInDriverRef driverRef = &interfacePointer;

static HRESULT QueryInterface(void *driver, REFIID uuid, LPVOID *out) {
    CFUUIDRef asked = CFUUIDCreateFromUUIDBytes(NULL, uuid);
    Boolean ours = CFEqual(asked, IUnknownUUID) || CFEqual(asked, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(asked);
    if (!ours) { *out = NULL; return E_NOINTERFACE; }
    *out = driverRef;
    return S_OK;
}

// Named in the bundle's Info.plist under CFPlugInFactories.
__attribute__((visibility("default"))) void *WaslaMicFactory(CFAllocatorRef allocator, CFUUIDRef type) {
    return CFEqual(type, kAudioServerPlugInTypeUUID) ? driverRef : NULL;
}
