#import "PulseRoute.h"
#import "PulseRenderer.h"
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <os/log.h>
#include <math.h>
#include <unistd.h>

static AudioObjectPropertyAddress Address(AudioObjectPropertySelector selector, AudioObjectPropertyScope scope) {
    return (AudioObjectPropertyAddress){ selector, scope, kAudioObjectPropertyElementMain };
}

static OSStatus ReadValue(AudioObjectID object, AudioObjectPropertySelector selector, void *value, UInt32 size) {
    AudioObjectPropertyAddress address = Address(selector, kAudioObjectPropertyScopeGlobal);
    return AudioObjectGetPropertyData(object, &address, 0, NULL, &size, value);
}

static NSString *ReadString(AudioObjectID object, AudioObjectPropertySelector selector) {
    CFStringRef value = NULL;
    if (ReadValue(object, selector, &value, sizeof(value)) != noErr) return nil;
    return CFBridgingRelease(value);
}

AudioDeviceID PulseDefaultOutput(void) {
    AudioDeviceID device = kAudioObjectUnknown;
    ReadValue(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, &device, sizeof(device));
    return device;
}

double PulseSampleRate(AudioDeviceID device) {
    double rate = 0;
    ReadValue(device, kAudioDevicePropertyNominalSampleRate, &rate, sizeof(rate));
    return rate;
}

static AudioObjectID OwnAudioProcess(void) {
    pid_t pid = getpid();
    AudioObjectID process = kAudioObjectUnknown;
    UInt32 size = sizeof(process);
    AudioObjectPropertyAddress address = Address(kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 kAudioObjectPropertyScopeGlobal);
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof(pid), &pid, &size, &process);
    return process;
}

static NSArray<NSNumber *> *Streams(AudioDeviceID device, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress address = Address(kAudioDevicePropertyStreams, scope);
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(device, &address, 0, NULL, &size) != noErr) return nil;
    if (!size) return @[];
    NSMutableData *storage = [NSMutableData dataWithLength:size];
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, storage.mutableBytes) != noErr) return nil;
    const AudioStreamID *ids = storage.bytes;
    NSMutableArray *streams = [NSMutableArray array];
    for (size_t i = 0; i < size / sizeof(*ids); i++) [streams addObject:@(ids[i])];
    return streams;
}

static BOOL FloatStream(AudioStreamID stream, AudioStreamBasicDescription *format) {
    if (ReadValue(stream, kAudioStreamPropertyVirtualFormat, format, sizeof(*format)) != noErr) return NO;
    return format->mFormatID == kAudioFormatLinearPCM &&
           (format->mFormatFlags & kAudioFormatFlagIsFloat) &&
           (format->mFormatFlags & kAudioFormatFlagIsBigEndian) == kAudioFormatFlagsNativeEndian &&
           format->mBitsPerChannel == 32 && format->mChannelsPerFrame > 0 &&
           format->mBytesPerFrame == sizeof(float) * format->mChannelsPerFrame &&
           isfinite(format->mSampleRate) && format->mSampleRate > 0;
}

static BOOL Fail(NSError **error, OSStatus code, NSString *detail) {
    NSString *message = detail;
    if (code == kAudioDevicePermissionsError) {
        message = @"Allow Music Pulse in System Settings → Privacy & Security → Screen & System Audio Recording, then click the waveform again.";
    } else if (code != noErr) {
        message = [NSString stringWithFormat:@"%@ (Core Audio %d)", detail, (int)code];
    }
    if (error) *error = [NSError errorWithDomain:@"MusicPulse.Audio" code:code
                                        userInfo:@{NSLocalizedDescriptionKey: message}];
    return NO;
}

static OSStatus Render(AudioObjectID device, const AudioTimeStamp *now,
                       const AudioBufferList *input, const AudioTimeStamp *inputTime,
                       AudioBufferList *output, const AudioTimeStamp *outputTime, void *context) {
    PulseRendererRender(context, input, output);
    return noErr;
}

@implementation PulseRoute {
    AudioDeviceID _aggregate;
    AudioDeviceIOProcID _ioProc;
    NSMutableArray<NSNumber *> *_tapIDs;
    NSMutableArray<CATapDescription *> *_descriptions;
    NSMutableData *_channelCounts;
    PulseRenderer _renderer;
    BOOL _started;
}

- (instancetype)initWithDevice:(AudioDeviceID)device {
    if ((self = [super init])) {
        _device = device;
        _deviceName = ReadString(device, kAudioObjectPropertyName) ?: @"Current output";
        _tapIDs = [NSMutableArray array];
        _descriptions = [NSMutableArray array];
    }
    return self;
}

- (BOOL)listenWithDepth:(float)depth error:(NSError **)error {
    NSString *uid = ReadString(_device, kAudioDevicePropertyDeviceUID);
    NSArray *outputs = Streams(_device, kAudioObjectPropertyScopeOutput);
    NSArray *inputs = Streams(_device, kAudioObjectPropertyScopeInput);
    if (!uid || !outputs.count || !inputs) return Fail(error, 0, @"The audio output is unavailable.");

    AudioObjectID own = OwnAudioProcess();
    NSMutableArray *tapList = [NSMutableArray array];
    for (NSUInteger i = 0; i < outputs.count; ++i) {
        CATapDescription *desc = [[CATapDescription alloc]
            initExcludingProcesses:own ? @[@(own)] : @[] andDeviceUID:uid withStream:i];
        desc.name = @"Music Pulse";
        desc.privateTap = YES;
        desc.UUID = [NSUUID UUID];
        desc.muteBehavior = CATapUnmuted;
        AudioObjectID tap = kAudioObjectUnknown;
        OSStatus status = AudioHardwareCreateProcessTap(desc, &tap);
        if (status != noErr) return Fail(error, status, @"Couldn’t listen to the system output.");
        [_tapIDs addObject:@(tap)];
        [_descriptions addObject:desc];
        NSString *tapUID = ReadString(tap, kAudioTapPropertyUID);
        if (!tapUID) return Fail(error, 0, @"Core Audio could not identify the new tap.");
        [tapList addObject:@{ @kAudioSubTapUIDKey: tapUID, @kAudioSubTapDriftCompensationKey: @YES }];
    }

    NSDictionary *config = @{
        @kAudioAggregateDeviceNameKey: @"Music Pulse Output",
        @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
        @kAudioAggregateDeviceIsPrivateKey: @YES,
        @kAudioAggregateDeviceIsStackedKey: @NO,
        @kAudioAggregateDeviceTapAutoStartKey: @NO,
        @kAudioAggregateDeviceMainSubDeviceKey: uid,
        @kAudioAggregateDeviceSubDeviceListKey: @[@{ @kAudioSubDeviceUIDKey: uid }],
        @kAudioAggregateDeviceTapListKey: tapList
    };
    OSStatus status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)config, &_aggregate);
    if (status != noErr) return Fail(error, status, @"Couldn’t connect the tap to this output.");

    // The HAL publishes an aggregate's streams asynchronously. The physical
    // device's streams come first, followed by the taps in composition order.
    NSArray<NSNumber *> *aggregateInputs = nil;
    NSArray<NSNumber *> *aggregateOutputs = nil;
    for (int attempt = 0; attempt < 20; ++attempt) {
        aggregateInputs = Streams(_aggregate, kAudioObjectPropertyScopeInput);
        aggregateOutputs = Streams(_aggregate, kAudioObjectPropertyScopeOutput);
        if (aggregateInputs.count == inputs.count + outputs.count && aggregateOutputs.count == outputs.count) break;
        [NSThread sleepForTimeInterval:0.025];
    }
    if (aggregateInputs.count != inputs.count + outputs.count || aggregateOutputs.count != outputs.count)
        return Fail(error, 0, @"Core Audio could not match the tap to this output’s streams.");

    _channelCounts = [NSMutableData dataWithLength:outputs.count * sizeof(UInt32)];
    UInt32 *channels = _channelCounts.mutableBytes;
    double renderRate = 0;
    for (NSUInteger i = 0; i < outputs.count; ++i) {
        AudioStreamBasicDescription src = {0}, dst = {0};
        if (!FloatStream(aggregateInputs[inputs.count + i].unsignedIntValue, &src) ||
            !FloatStream(aggregateOutputs[i].unsignedIntValue, &dst) ||
            src.mChannelsPerFrame != dst.mChannelsPerFrame || src.mSampleRate != dst.mSampleRate ||
            (i && dst.mSampleRate != renderRate))
            return Fail(error, 0, @"This output’s current stream format is unsupported.");
        renderRate = dst.mSampleRate;
        channels[i] = dst.mChannelsPerFrame;
    }
    _sampleRate = PulseSampleRate(_device);
    PulseRendererPrepare(&_renderer, renderRate, (UInt32)inputs.count, (UInt32)outputs.count, channels, depth);
    status = AudioDeviceCreateIOProcID(_aggregate, Render, &_renderer, &_ioProc);
    if (status != noErr) return Fail(error, status, @"Couldn’t attach the audio processor.");

    // Duplex interfaces can contribute hardware inputs as well as the tap.
    // Disable every hardware input for this IOProc; only the tap is read.
    if (inputs.count) {
        UInt32 size = (UInt32)(offsetof(AudioHardwareIOProcStreamUsage, mStreamIsOn) +
                               aggregateInputs.count * sizeof(UInt32));
        NSMutableData *storage = [NSMutableData dataWithLength:size];
        AudioHardwareIOProcStreamUsage *usage = storage.mutableBytes;
        usage->mIOProc = (void *)_ioProc;
        usage->mNumberStreams = (UInt32)aggregateInputs.count;
        for (NSUInteger i = inputs.count; i < aggregateInputs.count; ++i) usage->mStreamIsOn[i] = 1;
        AudioObjectPropertyAddress address = Address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput);
        status = AudioObjectSetPropertyData(_aggregate, &address, 0, NULL, size, usage);
        if (status != noErr) return Fail(error, status, @"Couldn’t isolate the system audio from hardware inputs.");
    }
    return [self startIO:error];
}

- (BOOL)startIO:(NSError **)error {
    OSStatus status = AudioDeviceStart(_aggregate, _ioProc);
    if (status != noErr) return Fail(error, status, @"Couldn’t start the audio output.");
    _started = YES;
    return YES;
}

- (BOOL)startProcessing:(NSError **)error {
    // A signal has now arrived. Install the replacement path while stopped,
    // so there is never a callback playing the dry and processed mixes together.
    AudioObjectID own = OwnAudioProcess();
    if (!own) return Fail(error, 0, @"Core Audio could not identify Music Pulse’s own playback.");
    OSStatus status = AudioDeviceStop(_aggregate, _ioProc);
    if (status != noErr) return Fail(error, status, @"Couldn’t switch the tap to playback.");
    _started = NO;
    AudioObjectPropertyAddress address = Address(kAudioTapPropertyDescription, kAudioObjectPropertyScopeGlobal);
    for (NSUInteger i = 0; i < _tapIDs.count; ++i) {
        CATapDescription *desc = _descriptions[i];
        desc.processes = @[@(own)];
        desc.muteBehavior = CATapMutedWhenTapped;
        void *value = (__bridge void *)desc;
        status = AudioObjectSetPropertyData(_tapIDs[i].unsignedIntValue, &address, 0, NULL, sizeof(value), &value);
        if (status != noErr) return Fail(error, status, @"Couldn’t enable the pulse on this output.");
    }
    atomic_store(&_renderer.processing, true);
    return [self startIO:error];
}

- (BOOL)hasSignal { return atomic_load(&_renderer.heardAudio); }
- (BOOL)hasRenderedSignal { return atomic_load(&_renderer.renderedAudio); }
- (BOOL)isProcessing { return atomic_load(&_renderer.processing); }
- (BOOL)hasInvalidLayout { return atomic_load(&_renderer.invalidLayout); }
- (unsigned)callbacks { return atomic_load_explicit(&_renderer.callbacks, memory_order_relaxed); }
- (void)setDepth:(float)depth { atomic_store_explicit(&_renderer.targetDepth, depth, memory_order_relaxed); }

- (void)closeWithRamp:(BOOL)ramp {
    if (_started) {
        if (ramp && self.isProcessing) {
            [self setDepth:0];
            [NSThread sleepForTimeInterval:0.050];
        }
        AudioDeviceStop(_aggregate, _ioProc);
        _started = NO;
    }
    if (_ioProc) {
        AudioDeviceDestroyIOProcID(_aggregate, _ioProc);
        _ioProc = NULL;
    }
    if (_aggregate) {
        AudioHardwareDestroyAggregateDevice(_aggregate);
        _aggregate = kAudioObjectUnknown;
    }
    for (NSNumber *tap in _tapIDs) AudioHardwareDestroyProcessTap(tap.unsignedIntValue);
    [_tapIDs removeAllObjects];
    [_descriptions removeAllObjects];
}

- (void)dealloc { [self closeWithRamp:NO]; }
@end
