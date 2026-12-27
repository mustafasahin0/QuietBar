#import "QBAudioEngine.h"
#import "QBAudioMath.h"

#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreAudio/CoreAudio.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    QBAWeightFilter filter;
    double sampleRate;
    uint32_t channels;
    uint32_t bitsPerChannel;
    uint32_t formatFlags;
    uint32_t windowFrames;
    double accSumSq;
    uint32_t accFrames;
    _Atomic uint32_t calOffsetBits; // IEEE-754 float bits
    _Atomic uint32_t latestDBABits; // IEEE-754 float bits
    _Atomic uint64_t sampleSeq;
} QBHalaudioContext;

static inline uint32_t qb_float_to_bits(float v) {
    uint32_t bits = 0;
    memcpy(&bits, &v, sizeof(bits));
    return bits;
}

static inline float qb_bits_to_float(uint32_t bits) {
    float v = 0.0f;
    memcpy(&v, &bits, sizeof(v));
    return v;
}

// Real-time CoreAudio HAL input callback: pure C, zero ObjC, zero heap allocations, zero locks
static OSStatus qb_input_io_proc(AudioObjectID inDevice,
                                 const AudioTimeStamp *inNow,
                                 const AudioBufferList *inInputData,
                                 const AudioTimeStamp *inInputTime,
                                 AudioBufferList *outOutputData,
                                 const AudioTimeStamp *inOutputTime,
                                 void *inClientData) {
    (void)inDevice; (void)inNow; (void)inInputTime;
    (void)outOutputData; (void)inOutputTime;

    QBHalaudioContext *ctx = (QBHalaudioContext *)inClientData;
    if (!ctx || !inInputData || inInputData->mNumberBuffers == 0) {
        return noErr;
    }

    const AudioBuffer *buf = &inInputData->mBuffers[0];
    if (!buf->mData || buf->mDataByteSize == 0) {
        return noErr;
    }

    uint32_t bufChannels = buf->mNumberChannels > 0 ? buf->mNumberChannels : 1;
    uint32_t bytesPerSample = ctx->bitsPerChannel / 8;
    if (bytesPerSample == 0) bytesPerSample = 4;
    uint32_t bytesPerFrame = bytesPerSample * bufChannels;
    if (bytesPerFrame == 0) return noErr;

    size_t frameCount = buf->mDataByteSize / bytesPerFrame;
    if (frameCount == 0) return noErr;

    double sumSq = 0.0;
    if ((ctx->formatFlags & kAudioFormatFlagIsFloat) && ctx->bitsPerChannel == 32) {
        sumSq = qb_aweight_process_float(&ctx->filter,
                                         (const float *)buf->mData,
                                         frameCount,
                                         bufChannels,
                                         bufChannels);
    } else if ((ctx->formatFlags & kAudioFormatFlagIsSignedInteger) && ctx->bitsPerChannel == 16) {
        sumSq = qb_aweight_process_int16(&ctx->filter,
                                         (const int16_t *)buf->mData,
                                         frameCount,
                                         bufChannels);
    } else if ((ctx->formatFlags & kAudioFormatFlagIsSignedInteger) && ctx->bitsPerChannel == 32) {
        sumSq = qb_aweight_process_int32(&ctx->filter,
                                         (const int32_t *)buf->mData,
                                         frameCount,
                                         bufChannels);
    } else {
        return noErr;
    }

    ctx->accSumSq += sumSq;
    ctx->accFrames += (uint32_t)frameCount;

    if (ctx->accFrames >= ctx->windowFrames && ctx->accFrames > 0) {
        double meanSq = ctx->accSumSq / (double)ctx->accFrames;
        float calOffset = qb_bits_to_float(atomic_load_explicit(&ctx->calOffsetBits, memory_order_relaxed));
        double dba = qb_rms_to_dba(meanSq, (double)calOffset);
        atomic_store_explicit(&ctx->latestDBABits, qb_float_to_bits((float)dba), memory_order_relaxed);
        atomic_fetch_add_explicit(&ctx->sampleSeq, 1ULL, memory_order_release);
        ctx->accSumSq = 0.0;
        ctx->accFrames = 0;
    }

    return noErr;
}

@implementation QBAudioEngine {
    BOOL _started;
    BOOL _sleeping;
    QBMicPermissionStatus _permissionStatus;
    BOOL _isCapturing;
    BOOL _outputIsPlaying;
    BOOL _outputIsMuted;
    BOOL _outputIsHeadphones;
    BOOL _outputIsBuiltInSpeakers;
    BOOL _canControlOutputVolume;
    float _outputVolumeScalar;
    double _micInputGainDB;
    QBStandbyReason _standbyReason;
    NSString *_outputDeviceName;

    AudioObjectID _watchedOutputDevice;
    BOOL _hasOutputVolListener;
    AudioObjectPropertyElement _watchedVolElement;
    AudioObjectID _activeInputDevice;
    AudioDeviceIOProcID _ioProcID;
    QBHalaudioContext *_halCtx;

    AudioObjectPropertyListenerBlock _systemListenerBlock;
    AudioObjectPropertyListenerBlock _outputListenerBlock;
    AudioObjectPropertyListenerBlock _inputDeviceListenerBlock;

    dispatch_source_t _stopGraceTimer;
}

@synthesize permissionStatus = _permissionStatus;
@synthesize isCapturing = _isCapturing;
@synthesize outputIsPlaying = _outputIsPlaying;
@synthesize outputIsMuted = _outputIsMuted;
@synthesize outputIsHeadphones = _outputIsHeadphones;
@synthesize outputIsBuiltInSpeakers = _outputIsBuiltInSpeakers;
@synthesize canControlOutputVolume = _canControlOutputVolume;
@synthesize outputVolumeScalar = _outputVolumeScalar;
@synthesize standbyReason = _standbyReason;
@synthesize outputDeviceName = _outputDeviceName;

- (uint32_t)outputDeviceID {
    return (uint32_t)_watchedOutputDevice;
}

- (BOOL)nearFieldCompActive {
    return _outputIsBuiltInSpeakers && _outputIsPlaying && !_outputIsMuted;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _outputDeviceName = @"Speakers";
        _outputVolumeScalar = -1.0f;
        _watchedOutputDevice = kAudioObjectUnknown;
        _activeInputDevice = kAudioObjectUnknown;
        _permissionStatus = [self refreshPermissionStatus];
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

// -----------------------------------------------------------------------------
// Microphone Permission (static AVCaptureDevice queries only — zero AVAudioEngine)
// -----------------------------------------------------------------------------

- (QBMicPermissionStatus)refreshPermissionStatus {
    AVAuthorizationStatus st = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (st == AVAuthorizationStatusAuthorized) {
        _permissionStatus = QBMicPermissionAuthorized;
    } else if (st == AVAuthorizationStatusNotDetermined) {
        _permissionStatus = QBMicPermissionNotDetermined;
    } else {
        _permissionStatus = QBMicPermissionDenied;
    }
    return _permissionStatus;
}

- (void)requestMicrophonePermission:(void (^ _Nullable)(BOOL granted))completion {
    QBMicPermissionStatus cur = [self refreshPermissionStatus];
    if (cur == QBMicPermissionAuthorized) {
        [self evaluateCaptureStateImmediate:NO];
        if (completion) completion(YES);
        return;
    }
    if (cur == QBMicPermissionDenied) {
        [self openMicrophonePrivacySettings];
        if (completion) completion(NO);
        return;
    }
    __weak typeof(self) weakSelf = self;
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s refreshPermissionStatus];
            [s evaluateCaptureStateImmediate:NO];
            if (s.onStateChanged) s.onStateChanged();
            if (completion) completion(granted);
        });
    }];
}

- (void)openMicrophonePrivacySettings {
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"];
    if (url) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

// -----------------------------------------------------------------------------
// Properties
// -----------------------------------------------------------------------------

- (void)setAlwaysOnMode:(BOOL)alwaysOnMode {
    if (_alwaysOnMode == alwaysOnMode) return;
    _alwaysOnMode = alwaysOnMode;
    [self evaluateCaptureStateImmediate:NO];
}

- (void)setPopoverForceWake:(BOOL)popoverForceWake {
    if (_popoverForceWake == popoverForceWake) return;
    _popoverForceWake = popoverForceWake;
    [self evaluateCaptureStateImmediate:NO];
}

- (void)updateHalCalibrationOffset {
    if (!_halCtx) return;
    double offset = qb_effective_calibration_offset_db(_calibrationTrimDB,
                                                       _micInputGainDB,
                                                       self.nearFieldCompActive ? true : false);
    atomic_store_explicit(&_halCtx->calOffsetBits, qb_float_to_bits((float)offset), memory_order_relaxed);
}

- (void)setCalibrationTrimDB:(int)calibrationTrimDB {
    _calibrationTrimDB = qb_clamp_calibration_db(calibrationTrimDB);
    [self updateHalCalibrationOffset];
}

// -----------------------------------------------------------------------------
// Lifecycle & HAL Listeners
// -----------------------------------------------------------------------------

static void qb_cancel_grace(dispatch_source_t __strong *t) {
    if (t && *t) {
        dispatch_source_cancel(*t);
        *t = nil;
    }
}

- (void)start {
    if (_started) return;
    _started = YES;
    _sleeping = NO;
    [self refreshPermissionStatus];
    [self installSystemListeners];
    [self refreshDefaultOutputDeviceAndState];
    [self evaluateCaptureStateImmediate:NO];
}

- (void)stop {
    if (!_started) return;
    _started = NO;
    qb_cancel_grace(&_stopGraceTimer);
    [self stopCapture];
    [self removeOutputListeners];
    [self removeSystemListeners];
}

- (void)handleSystemWillSleep {
    _sleeping = YES;
    qb_cancel_grace(&_stopGraceTimer);
    [self stopCapture];
    _standbyReason = QBStandbyReasonSleeping;
    if (self.onStateChanged) self.onStateChanged();
}

- (void)handleSystemDidWake {
    _sleeping = NO;
    if (!_started) return;
    [self refreshPermissionStatus];
    [self refreshDefaultOutputDeviceAndState];
    [self evaluateCaptureStateImmediate:NO];
    if (self.onStateChanged) self.onStateChanged();
}

- (void)installSystemListeners {
    __weak typeof(self) weakSelf = self;
    _systemListenerBlock = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        (void)inNumberAddresses; (void)inAddresses;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s->_started) return;
        [s refreshDefaultOutputDeviceAndState];
        [s evaluateCaptureStateImmediate:NO];
        if (s.onStateChanged) s.onStateChanged();
    };

    AudioObjectPropertyAddress defaultOutAddr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &defaultOutAddr,
                                        dispatch_get_main_queue(), _systemListenerBlock);

    AudioObjectPropertyAddress devicesAddr = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &devicesAddr,
                                        dispatch_get_main_queue(), _systemListenerBlock);
}

- (void)removeSystemListeners {
    if (!_systemListenerBlock) return;
    AudioObjectPropertyAddress defaultOutAddr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &defaultOutAddr,
                                           dispatch_get_main_queue(), _systemListenerBlock);

    AudioObjectPropertyAddress devicesAddr = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &devicesAddr,
                                           dispatch_get_main_queue(), _systemListenerBlock);
    _systemListenerBlock = nil;
}

static const AudioObjectPropertyAddress kQBWatchedOutAddrs[3] = {
    { kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
    { kAudioDevicePropertyMute,                     kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain },
    { kAudioDevicePropertyDataSource,               kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain }
};

- (void)removeOutputListeners {
    if (_watchedOutputDevice == kAudioObjectUnknown || !_outputListenerBlock) {
        _watchedOutputDevice = kAudioObjectUnknown;
        _outputListenerBlock = nil;
        _hasOutputVolListener = NO;
        return;
    }
    AudioObjectID dev = _watchedOutputDevice;
    AudioObjectPropertyListenerBlock blk = _outputListenerBlock;
    BOOL hadVol = _hasOutputVolListener;
    AudioObjectPropertyElement volElem = _watchedVolElement;
    _watchedOutputDevice = kAudioObjectUnknown;
    _outputListenerBlock = nil;
    _hasOutputVolListener = NO;

    for (int i = 0; i < 3; i++) {
        AudioObjectRemovePropertyListenerBlock(dev, &kQBWatchedOutAddrs[i], dispatch_get_main_queue(), blk);
    }
    if (hadVol) {
        AudioObjectPropertyAddress volAddr = {
            kAudioDevicePropertyVolumeScalar,
            kAudioObjectPropertyScopeOutput,
            volElem
        };
        AudioObjectRemovePropertyListenerBlock(dev, &volAddr, dispatch_get_main_queue(), blk);
    }
}

- (void)installOutputListenersForDevice:(AudioObjectID)dev {
    [self removeOutputListeners];
    if (dev == kAudioObjectUnknown) return;

    __weak typeof(self) weakSelf = self;
    _outputListenerBlock = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s->_started) return;

        // Fast path: volume-only notification (zero string allocations, zero capture re-evaluation)
        BOOL volumeOnly = (inNumberAddresses > 0 && inAddresses != NULL);
        for (UInt32 i = 0; i < inNumberAddresses && volumeOnly; i++) {
            if (inAddresses[i].mSelector != kAudioDevicePropertyVolumeScalar) {
                volumeOnly = NO;
            }
        }
        if (volumeOnly) {
            float scalar = -1.0f;
            if (!qb_get_output_volume_scalar(s->_watchedOutputDevice, &scalar)) scalar = -1.0f;
            if (fabsf(scalar - s->_outputVolumeScalar) > 0.0005f) {
                s->_outputVolumeScalar = scalar;
                if (s.onOutputVolumeChanged) s.onOutputVolumeChanged();
            }
            return;
        }

        [s refreshOutputPropertiesForDevice:s->_watchedOutputDevice];
        [s evaluateCaptureStateImmediate:NO];
        if (s.onStateChanged) s.onStateChanged();
    };
    _watchedOutputDevice = dev;

    for (int i = 0; i < 3; i++) {
        if (AudioObjectHasProperty(dev, &kQBWatchedOutAddrs[i])) {
            AudioObjectAddPropertyListenerBlock(dev, &kQBWatchedOutAddrs[i], dispatch_get_main_queue(), _outputListenerBlock);
        }
    }

    static const AudioObjectPropertyElement kVolElems[2] = { kAudioObjectPropertyElementMain, 1 };
    for (int i = 0; i < 2; i++) {
        AudioObjectPropertyAddress volAddr = {
            kAudioDevicePropertyVolumeScalar,
            kAudioObjectPropertyScopeOutput,
            kVolElems[i]
        };
        if (AudioObjectHasProperty(dev, &volAddr)) {
            AudioObjectAddPropertyListenerBlock(dev, &volAddr, dispatch_get_main_queue(), _outputListenerBlock);
            _hasOutputVolListener = YES;
            _watchedVolElement = kVolElems[i];
            break;
        }
    }
}

// -----------------------------------------------------------------------------
// HAL Device Queries
// -----------------------------------------------------------------------------

static AudioObjectID qb_default_device(AudioObjectPropertySelector selector) {
    AudioObjectPropertyAddress addr = {
        selector,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectID dev = kAudioObjectUnknown;
    UInt32 size = sizeof(dev);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &size, &dev) != noErr) {
        return kAudioObjectUnknown;
    }
    return dev;
}

static NSString *qb_device_name(AudioObjectID dev) {
    if (dev == kAudioObjectUnknown) return @"Speakers";
    AudioObjectPropertyAddress addr = {
        kAudioObjectPropertyName,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFStringRef nameRef = NULL;
    UInt32 size = sizeof(nameRef);
    if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &nameRef) == noErr && nameRef) {
        NSString *s = (__bridge_transfer NSString *)nameRef;
        return s.length > 0 ? s : @"Speakers";
    }
    return @"Speakers";
}

static uint32_t qb_device_channel_count(AudioObjectID dev, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyStreamConfiguration,
        scope,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(dev, &addr, 0, NULL, &size) != noErr || size == 0) {
        return 0;
    }
    AudioBufferList *list = (AudioBufferList *)malloc(size);
    if (!list) return 0;
    uint32_t channels = 0;
    if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, list) == noErr) {
        for (UInt32 i = 0; i < list->mNumberBuffers; i++) {
            channels += list->mBuffers[i].mNumberChannels;
        }
    }
    free(list);
    return channels;
}

static uint32_t qb_device_transport(AudioObjectID dev) {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyTransportType,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    uint32_t transport = 0;
    UInt32 size = sizeof(transport);
    if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &transport) != noErr) {
        return 0;
    }
    return transport;
}

static BOOL qb_device_is_muted(AudioObjectID dev) {
    if (dev == kAudioObjectUnknown) return NO;
    AudioObjectPropertyElement elems[2] = { kAudioObjectPropertyElementMain, 1 };
    for (int i = 0; i < 2; i++) {
        AudioObjectPropertyAddress addr = {
            kAudioDevicePropertyMute,
            kAudioObjectPropertyScopeOutput,
            elems[i]
        };
        if (AudioObjectHasProperty(dev, &addr)) {
            UInt32 muted = 0;
            UInt32 size = sizeof(muted);
            if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &muted) == noErr) {
                return muted != 0;
            }
        }
    }
    return NO;
}

static BOOL qb_get_output_volume_scalar(AudioObjectID dev, float *outScalar) {
    if (dev == kAudioObjectUnknown || !outScalar) return NO;
    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    for (int i = 0; i < 3; i++) {
        AudioObjectPropertyAddress addr = {
            kAudioDevicePropertyVolumeScalar,
            kAudioObjectPropertyScopeOutput,
            elems[i]
        };
        if (AudioObjectHasProperty(dev, &addr)) {
            Float32 val = 0.0f;
            UInt32 size = sizeof(val);
            if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &val) == noErr) {
                *outScalar = val;
                return YES;
            }
        }
    }
    return NO;
}

static BOOL qb_output_can_set_volume(AudioObjectID dev) {
    if (dev == kAudioObjectUnknown) return NO;
    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    for (int i = 0; i < 3; i++) {
        AudioObjectPropertyAddress addr = {
            kAudioDevicePropertyVolumeScalar,
            kAudioObjectPropertyScopeOutput,
            elems[i]
        };
        if (AudioObjectHasProperty(dev, &addr)) {
            Boolean settable = false;
            if (AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr && settable) {
                return YES;
            }
        }
    }
    return NO;
}

- (void)refreshDefaultOutputDeviceAndState {
    AudioObjectID outDev = qb_default_device(kAudioHardwarePropertyDefaultOutputDevice);
    if (outDev != _watchedOutputDevice) {
        [self installOutputListenersForDevice:outDev];
    }
    [self refreshOutputPropertiesForDevice:outDev];
}

- (void)refreshOutputPropertiesForDevice:(AudioObjectID)dev {
    if (dev == kAudioObjectUnknown) {
        _outputIsPlaying = NO;
        _outputIsMuted = NO;
        _outputIsHeadphones = NO;
        _outputIsBuiltInSpeakers = NO;
        _canControlOutputVolume = NO;
        _outputVolumeScalar = -1.0f;
        _outputDeviceName = @"No Output";
        return;
    }

    UInt32 running = 0;
    UInt32 size = sizeof(running);
    AudioObjectPropertyAddress runAddr = {
        kAudioDevicePropertyDeviceIsRunningSomewhere,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(dev, &runAddr, 0, NULL, &size, &running) != noErr) {
        running = 0;
    }

    uint32_t transport = qb_device_transport(dev);
    uint32_t dataSource = 0;
    size = sizeof(dataSource);
    AudioObjectPropertyAddress dsAddr = {
        kAudioDevicePropertyDataSource,
        kAudioObjectPropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectHasProperty(dev, &dsAddr)) {
        AudioObjectGetPropertyData(dev, &dsAddr, 0, NULL, &size, &dataSource);
    }

    NSString *name = qb_device_name(dev);
    _outputDeviceName = name;
    _outputIsPlaying = (running != 0);
    _outputIsMuted = qb_device_is_muted(dev);
    _outputIsHeadphones = qb_is_headphone_device(transport, dataSource, name.UTF8String);
    _outputIsBuiltInSpeakers = (transport == kAudioDeviceTransportTypeBuiltIn && !_outputIsHeadphones);
    _canControlOutputVolume = qb_output_can_set_volume(dev);
    float volScalar = -1.0f;
    _outputVolumeScalar = qb_get_output_volume_scalar(dev, &volScalar) ? volScalar : -1.0f;
    [self updateHalCalibrationOffset];
}

static double qb_read_input_gain_db(AudioObjectID dev) {
    if (dev == kAudioObjectUnknown) return 0.0;
    AudioObjectPropertyElement elems[2] = { kAudioObjectPropertyElementMain, 1 };
    for (int i = 0; i < 2; i++) {
        AudioObjectPropertyAddress addr = {
            kAudioDevicePropertyVolumeDecibels,
            kAudioObjectPropertyScopeInput,
            elems[i]
        };
        if (AudioObjectHasProperty(dev, &addr)) {
            Float32 db = 0.0f;
            UInt32 size = sizeof(db);
            if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &db) == noErr && isfinite(db)) {
                return (double)db;
            }
        }
    }
    return 0.0;
}

// Explicitly prefer the built-in MacBook mic (never hijack Bluetooth headphones into HFP call mode)
- (AudioObjectID)selectBuiltInMicrophone {
    AudioObjectPropertyAddress devsAddr = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 dataSize = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &devsAddr, 0, NULL, &dataSize) == noErr &&
        dataSize >= sizeof(AudioObjectID)) {
        UInt32 count = dataSize / (UInt32)sizeof(AudioObjectID);
        AudioObjectID *devs = (AudioObjectID *)malloc(dataSize);
        if (devs) {
            AudioObjectID builtInMic = kAudioObjectUnknown;
            AudioObjectID nonBtFallback = kAudioObjectUnknown;
            if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &devsAddr, 0, NULL, &dataSize, devs) == noErr) {
                for (UInt32 i = 0; i < count; i++) {
                    AudioObjectID d = devs[i];
                    if (qb_device_channel_count(d, kAudioObjectPropertyScopeInput) == 0) continue;
                    uint32_t transport = qb_device_transport(d);
                    if (transport == kAudioDeviceTransportTypeBuiltIn) {
                        builtInMic = d;
                        break;
                    }
                    if (nonBtFallback == kAudioObjectUnknown &&
                        transport != kAudioDeviceTransportTypeBluetooth &&
                        transport != kAudioDeviceTransportTypeBluetoothLE) {
                        nonBtFallback = d;
                    }
                }
            }
            free(devs);
            if (builtInMic != kAudioObjectUnknown) return builtInMic;
            if (nonBtFallback != kAudioObjectUnknown) return nonBtFallback;
        }
    }

    AudioObjectID defIn = qb_default_device(kAudioHardwarePropertyDefaultInputDevice);
    if (defIn != kAudioObjectUnknown) {
        uint32_t t = qb_device_transport(defIn);
        if (t != kAudioDeviceTransportTypeBluetooth && t != kAudioDeviceTransportTypeBluetoothLE) {
            return defIn;
        }
    }
    return kAudioObjectUnknown;
}

static BOOL qb_query_input_stream_format(AudioObjectID dev, AudioStreamBasicDescription *outAsbd) {
    if (dev == kAudioObjectUnknown || !outAsbd) return NO;
    memset(outAsbd, 0, sizeof(*outAsbd));

    // Modern non-deprecated path: query first input AudioStream's virtual format
    AudioObjectPropertyAddress streamsAddr = {
        kAudioDevicePropertyStreams,
        kAudioObjectPropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(dev, &streamsAddr, 0, NULL, &size) == noErr &&
        size >= sizeof(AudioObjectID)) {
        AudioObjectID *streams = (AudioObjectID *)malloc(size);
        if (streams) {
            BOOL ok = NO;
            if (AudioObjectGetPropertyData(dev, &streamsAddr, 0, NULL, &size, streams) == noErr) {
                AudioObjectPropertyAddress fmtAddr = {
                    kAudioStreamPropertyVirtualFormat,
                    kAudioObjectPropertyScopeGlobal,
                    kAudioObjectPropertyElementMain
                };
                UInt32 fmtSize = sizeof(*outAsbd);
                if (AudioObjectGetPropertyData(streams[0], &fmtAddr, 0, NULL, &fmtSize, outAsbd) == noErr &&
                    outAsbd->mSampleRate > 0.0) {
                    ok = YES;
                }
            }
            free(streams);
            if (ok) return YES;
        }
    }

    // Fallback: query nominal sample rate and assume standard macOS HAL float32 mono
    AudioObjectPropertyAddress srAddr = {
        kAudioDevicePropertyNominalSampleRate,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    Float64 sr = 48000.0;
    UInt32 srSize = sizeof(sr);
    AudioObjectGetPropertyData(dev, &srAddr, 0, NULL, &srSize, &sr);
    outAsbd->mSampleRate = (sr > 0.0) ? sr : 48000.0;
    outAsbd->mChannelsPerFrame = 1;
    outAsbd->mBitsPerChannel = 32;
    outAsbd->mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    return YES;
}

// -----------------------------------------------------------------------------
// Event-Driven Capture Start / Stop (0.0% Idle CPU)
// -----------------------------------------------------------------------------

- (void)evaluateCaptureStateImmediate:(BOOL)immediateStop {
    if (!_started) return;

    BOOL prevCapturing = _isCapturing;
    QBStandbyReason prevReason = _standbyReason;

    if (_sleeping) {
        _standbyReason = QBStandbyReasonSleeping;
        qb_cancel_grace(&_stopGraceTimer);
        [self stopCapture];
        goto notify;
    }

    [self refreshPermissionStatus];
    if (_permissionStatus != QBMicPermissionAuthorized) {
        _standbyReason = QBStandbyReasonPermissionRequired;
        qb_cancel_grace(&_stopGraceTimer);
        [self stopCapture];
        goto notify;
    }

    BOOL wantsCapture = NO;
    QBStandbyReason reason = QBStandbyReasonNone;
    if (_popoverForceWake || _alwaysOnMode) {
        wantsCapture = YES;
    } else if (_outputIsHeadphones) {
        wantsCapture = NO;
        reason = QBStandbyReasonHeadphones;
        immediateStop = YES; // Stop immediately on headphones connect
    } else if (_outputIsMuted) {
        wantsCapture = NO;
        reason = QBStandbyReasonOutputMuted;
    } else if (_outputIsPlaying) {
        wantsCapture = YES;
    } else {
        wantsCapture = NO;
        reason = QBStandbyReasonNoAudioPlaying;
    }

    if (wantsCapture) {
        qb_cancel_grace(&_stopGraceTimer);
        if (!_isCapturing) {
            if ([self startCapture]) {
                _standbyReason = QBStandbyReasonNone;
            } else {
                _standbyReason = QBStandbyReasonNoMicrophone;
            }
        } else {
            _standbyReason = QBStandbyReasonNone;
        }
    } else {
        _standbyReason = reason;
        if (_isCapturing) {
            if (immediateStop) {
                qb_cancel_grace(&_stopGraceTimer);
                [self stopCapture];
            } else if (!_stopGraceTimer) {
                // 3.0s grace period avoids flapping the mic between podcast chapters or tracks
                __weak typeof(self) weakSelf = self;
                dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
                dispatch_source_set_timer(t,
                                          dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * (double)NSEC_PER_SEC)),
                                          DISPATCH_TIME_FOREVER,
                                          (uint64_t)(250 * NSEC_PER_MSEC));
                dispatch_source_set_event_handler(t, ^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s) return;
                    qb_cancel_grace(&s->_stopGraceTimer);
                    [s evaluateCaptureStateImmediate:YES];
                });
                _stopGraceTimer = t;
                dispatch_resume(t);
            }
        }
    }

notify:
    if ((prevCapturing != _isCapturing || prevReason != _standbyReason) && self.onStateChanged) {
        self.onStateChanged();
    }
}

- (BOOL)startCapture {
    if (_isCapturing) return YES;

    AudioObjectID micDev = [self selectBuiltInMicrophone];
    if (micDev == kAudioObjectUnknown) {
        return NO;
    }

    AudioStreamBasicDescription asbd;
    if (!qb_query_input_stream_format(micDev, &asbd)) {
        return NO;
    }

    QBHalaudioContext *ctx = (QBHalaudioContext *)calloc(1, sizeof(QBHalaudioContext));
    if (!ctx) return NO;

    ctx->sampleRate = (asbd.mSampleRate >= 8000.0) ? asbd.mSampleRate : 48000.0;
    ctx->channels = asbd.mChannelsPerFrame > 0 ? asbd.mChannelsPerFrame : 1;
    ctx->bitsPerChannel = asbd.mBitsPerChannel > 0 ? asbd.mBitsPerChannel : 32;
    ctx->formatFlags = asbd.mFormatFlags;
    ctx->windowFrames = (uint32_t)(ctx->sampleRate * 0.20); // ~200ms energy accumulation window
    if (ctx->windowFrames < 512) ctx->windowFrames = 512;

    qb_aweight_init(&ctx->filter, ctx->sampleRate);
    _micInputGainDB = qb_read_input_gain_db(micDev);
    double calOffset = qb_effective_calibration_offset_db(_calibrationTrimDB,
                                                          _micInputGainDB,
                                                          self.nearFieldCompActive ? true : false);
    atomic_init(&ctx->calOffsetBits, qb_float_to_bits((float)calOffset));
    atomic_init(&ctx->latestDBABits, qb_float_to_bits((float)kQBMinDisplayDBA));
    atomic_init(&ctx->sampleSeq, 0ULL);

    AudioDeviceIOProcID procID = NULL;
    OSStatus err = AudioDeviceCreateIOProcID(micDev, qb_input_io_proc, ctx, &procID);
    if (err != noErr || !procID) {
        free(ctx);
        return NO;
    }

    err = AudioDeviceStart(micDev, procID);
    if (err != noErr) {
        AudioDeviceDestroyIOProcID(micDev, procID);
        free(ctx);
        return NO;
    }

    _activeInputDevice = micDev;
    _ioProcID = procID;
    _halCtx = ctx;
    _isCapturing = YES;

    // Watch for hardware disconnect or macOS Input Volume changes
    __weak typeof(self) weakSelf = self;
    _inputDeviceListenerBlock = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        (void)inNumberAddresses; (void)inAddresses;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s->_isCapturing) return;
        UInt32 alive = 1;
        UInt32 sz = sizeof(alive);
        AudioObjectPropertyAddress aliveAddr = {
            kAudioDevicePropertyDeviceIsAlive,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        if (AudioObjectGetPropertyData(s->_activeInputDevice, &aliveAddr, 0, NULL, &sz, &alive) != noErr || alive == 0) {
            [s stopCapture];
            [s evaluateCaptureStateImmediate:NO];
            return;
        }
        s->_micInputGainDB = qb_read_input_gain_db(s->_activeInputDevice);
        [s updateHalCalibrationOffset];
    };
    AudioObjectPropertyAddress inAddrs[2] = {
        { kAudioDevicePropertyDeviceIsAlive,   kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
        { kAudioDevicePropertyVolumeDecibels,  kAudioObjectPropertyScopeInput,  kAudioObjectPropertyElementMain }
    };
    for (int i = 0; i < 2; i++) {
        if (AudioObjectHasProperty(micDev, &inAddrs[i])) {
            AudioObjectAddPropertyListenerBlock(micDev, &inAddrs[i], dispatch_get_main_queue(), _inputDeviceListenerBlock);
        }
    }

    return YES;
}

- (void)stopCapture {
    if (!_isCapturing) return;

    AudioObjectID dev = _activeInputDevice;
    AudioDeviceIOProcID procID = _ioProcID;
    QBHalaudioContext *ctx = _halCtx;

    if (dev != kAudioObjectUnknown && _inputDeviceListenerBlock) {
        AudioObjectPropertyAddress inAddrs[2] = {
            { kAudioDevicePropertyDeviceIsAlive,   kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
            { kAudioDevicePropertyVolumeDecibels,  kAudioObjectPropertyScopeInput,  kAudioObjectPropertyElementMain }
        };
        for (int i = 0; i < 2; i++) {
            AudioObjectRemovePropertyListenerBlock(dev, &inAddrs[i], dispatch_get_main_queue(), _inputDeviceListenerBlock);
        }
    }
    _inputDeviceListenerBlock = nil;

    _isCapturing = NO;
    _activeInputDevice = kAudioObjectUnknown;
    _ioProcID = NULL;
    _halCtx = NULL;

    if (dev != kAudioObjectUnknown && procID != NULL) {
        AudioDeviceStop(dev, procID);
        AudioDeviceDestroyIOProcID(dev, procID);
    }
    if (ctx) {
        free(ctx);
    }
}

- (BOOL)readLatestDBA:(double *)outDBA sequence:(uint64_t *)outSeq {
    if (!_isCapturing || !_halCtx) return NO;
    uint64_t seq = atomic_load_explicit(&_halCtx->sampleSeq, memory_order_acquire);
    if (seq == 0) return NO;
    float val = qb_bits_to_float(atomic_load_explicit(&_halCtx->latestDBABits, memory_order_relaxed));
    if (outDBA) *outDBA = (double)val;
    if (outSeq) *outSeq = seq;
    return YES;
}

// -----------------------------------------------------------------------------
// Output Volume Control (Pure CoreAudio HAL, zero AudioToolbox)
// -----------------------------------------------------------------------------

static BOOL qb_set_output_volume_scalar(AudioObjectID dev, float target, float *outActual) {
    if (dev == kAudioObjectUnknown || !isfinite(target)) return NO;
    if (target < 0.0f) target = 0.0f;
    if (target > 1.0f) target = 1.0f;

    BOOL changed = NO;
    static const AudioObjectPropertyElement kElems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    for (int i = 0; i < 3; i++) {
        AudioObjectPropertyAddress addr = {
            kAudioDevicePropertyVolumeScalar,
            kAudioObjectPropertyScopeOutput,
            kElems[i]
        };
        Boolean settable = false;
        Float32 v = target;
        if (AudioObjectHasProperty(dev, &addr) &&
            AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr &&
            settable &&
            AudioObjectSetPropertyData(dev, &addr, 0, NULL, sizeof(v), &v) == noErr) {
            changed = YES;
            if (i == 0) break; // Main scalar set; no need to write per-channel L/R
        }
    }

    if (changed) {
        float actual = target;
        (void)qb_get_output_volume_scalar(dev, &actual);
        if (outActual) *outActual = actual;
    }
    return changed;
}

- (int)currentOutputVolumePercent {
    AudioObjectID dev = (_watchedOutputDevice != kAudioObjectUnknown)
        ? _watchedOutputDevice
        : qb_default_device(kAudioHardwarePropertyDefaultOutputDevice);
    float scalar = -1.0f;
    if (!qb_get_output_volume_scalar(dev, &scalar)) {
        _outputVolumeScalar = -1.0f;
        return -1;
    }
    _outputVolumeScalar = scalar;
    int pct = (int)lroundf(scalar * 100.0f);
    return (pct < 0) ? 0 : ((pct > 100) ? 100 : pct);
}

- (BOOL)setVolumeScalar:(float)target expected:(float)expected actual:(float * _Nullable)outActual aborted:(BOOL * _Nullable)outAborted {
    if (outAborted) *outAborted = NO;
    AudioObjectID dev = (_watchedOutputDevice != kAudioObjectUnknown)
        ? _watchedOutputDevice
        : qb_default_device(kAudioHardwarePropertyDefaultOutputDevice);
    if (dev == kAudioObjectUnknown) return NO;

    float live = -1.0f;
    if (!qb_get_output_volume_scalar(dev, &live)) {
        _outputVolumeScalar = -1.0f;
        return NO;
    }

    if (expected >= 0.0f && fabsf(live - expected) > kQBAutoVolExternalDeltaEps) {
        _outputVolumeScalar = live;
        if (outActual) *outActual = live;
        if (outAborted) *outAborted = YES;
        return NO;
    }

    float actual = target;
    BOOL changed = qb_set_output_volume_scalar(dev, target, &actual);
    if (changed) {
        _outputVolumeScalar = actual;
        if (outActual) *outActual = actual;
    }
    return changed;
}

- (BOOL)lowerOutputVolumeByStep:(float)step newVolumePercent:(int * _Nullable)outPercent {
    if (step <= 0.0f) step = 0.15f;
    AudioObjectID dev = (_watchedOutputDevice != kAudioObjectUnknown)
        ? _watchedOutputDevice
        : qb_default_device(kAudioHardwarePropertyDefaultOutputDevice);
    if (dev == kAudioObjectUnknown) return NO;

    float cur = 0.0f;
    if (!qb_get_output_volume_scalar(dev, &cur)) return NO;

    float next = cur - step;
    if (cur > 0.06f && next < 0.05f) {
        next = 0.05f; // Gently step down to quiet floor without unexpected hard silence
    } else if (next < 0.0f) {
        next = 0.0f;
    }

    float actual = next;
    BOOL changed = qb_set_output_volume_scalar(dev, next, &actual);
    if (changed) {
        _outputVolumeScalar = actual;
        if (outPercent) {
            *outPercent = (int)lroundf(actual * 100.0f);
        }
    }
    return changed;
}

@end
