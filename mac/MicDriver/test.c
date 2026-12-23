// Loads the built driver without installing it, and checks what coreaudiod would ask of it.
//   clang mac/MicDriver/test.c -framework CoreAudio -framework CoreFoundation -o t && ./t path/to/Wasla.driver
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <assert.h>
#include <stdio.h>

int main(int argc, char **argv) {
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[1], strlen(argv[1]), true);
    CFPlugInRef plugin = CFPlugInCreate(NULL, url);
    assert(plugin);
    CFArrayRef factories = CFPlugInFindFactoriesForPlugInTypeInPlugIn(kAudioServerPlugInTypeUUID, plugin);
    assert(factories && CFArrayGetCount(factories) == 1);
    IUnknownVTbl **unknown = CFPlugInInstanceCreate(NULL, CFArrayGetValueAtIndex(factories, 0), kAudioServerPlugInTypeUUID);
    assert(unknown);
    AudioServerPlugInDriverRef d = NULL;
    assert((*unknown)->QueryInterface(unknown, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID), (LPVOID *)&d) == 0);
    assert((*d)->Initialize(d, NULL) == 0);

    AudioObjectPropertyAddress a = { kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput, 0 };
    AudioObjectID ids[4]; UInt32 size = 0;
    assert((*d)->GetPropertyData(d, 2, 0, &a, 0, NULL, sizeof ids, &size, ids) == 0 && size == 4 && ids[0] == 3);
    a.mScope = kAudioObjectPropertyScopeGlobal;
    assert((*d)->GetPropertyData(d, 2, 0, &a, 0, NULL, sizeof ids, &size, ids) == 0 && size == 8);
    a.mSelector = kAudioDevicePropertyDeviceUID;
    CFStringRef uid = NULL;
    assert((*d)->GetPropertyData(d, 2, 0, &a, 0, NULL, sizeof uid, &size, &uid) == 0 && CFEqual(uid, CFSTR("dev.wasla.mic")));

    // What is written comes back; what was never written is silent.
    Float32 in[1024], out[1024];
    for (int i = 0; i < 1024; i++) in[i] = i / 1024.0f;
    AudioServerPlugInIOCycleInfo info = {0};
    info.mOutputTime.mSampleTime = info.mInputTime.mSampleTime = 16000; // wraps round the ring
    assert((*d)->StartIO(d, 2, 1) == 0);
    (*d)->DoIOOperation(d, 2, 4, 1, kAudioServerPlugInIOOperationWriteMix, 512, &info, in, NULL);
    (*d)->DoIOOperation(d, 2, 3, 2, kAudioServerPlugInIOOperationReadInput, 512, &info, out, NULL);
    assert(memcmp(in, out, sizeof in) == 0);
    info.mInputTime.mSampleTime = 16512;
    (*d)->DoIOOperation(d, 2, 3, 2, kAudioServerPlugInIOOperationReadInput, 512, &info, out, NULL);
    for (int i = 0; i < 1024; i++) assert(out[i] == 0);
    Float64 sample; UInt64 time, seed;
    assert((*d)->GetZeroTimeStamp(d, 2, 1, &sample, &time, &seed) == 0 && sample == 0);
    assert((*d)->StopIO(d, 2, 1) == 0);
    puts("microphone driver: ok");
    return 0;
}
