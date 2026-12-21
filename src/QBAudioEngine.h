#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, QBMicPermissionStatus) {
    QBMicPermissionNotDetermined = 0,
    QBMicPermissionAuthorized    = 1,
    QBMicPermissionDenied        = 2
};

typedef NS_ENUM(NSInteger, QBStandbyReason) {
    QBStandbyReasonNone               = 0,
    QBStandbyReasonNoAudioPlaying     = 1,
    QBStandbyReasonOutputMuted        = 2,
    QBStandbyReasonHeadphones         = 3,
    QBStandbyReasonSleeping           = 4,
    QBStandbyReasonNoMicrophone       = 5,
    QBStandbyReasonPermissionRequired = 6
};

@interface QBAudioEngine : NSObject

@property (nonatomic, readonly) QBMicPermissionStatus permissionStatus;
@property (nonatomic, readonly) BOOL isCapturing;
@property (nonatomic, readonly) BOOL outputIsPlaying;
@property (nonatomic, readonly) BOOL outputIsMuted;
@property (nonatomic, readonly) BOOL outputIsHeadphones;
@property (nonatomic, readonly) BOOL outputIsBuiltInSpeakers;
@property (nonatomic, readonly) BOOL nearFieldCompActive;
@property (nonatomic, readonly) BOOL canControlOutputVolume;
@property (nonatomic, readonly) QBStandbyReason standbyReason;
@property (nonatomic, readonly, copy) NSString *outputDeviceName;

@property (nonatomic, assign) BOOL alwaysOnMode;
@property (nonatomic, assign) BOOL popoverForceWake;
@property (nonatomic, assign) int calibrationTrimDB;

// Invoked on main queue whenever capture state, permission, or output status changes
@property (nonatomic, copy, nullable) void (^onStateChanged)(void);

- (void)start;
- (void)stop;

- (QBMicPermissionStatus)refreshPermissionStatus;
- (void)requestMicrophonePermission:(void (^ _Nullable)(BOOL granted))completion;
- (void)openMicrophonePrivacySettings;

- (void)handleSystemWillSleep;
- (void)handleSystemDidWake;

// Lock-free atomic read of latest ~200ms A-weighted dBA sample
- (BOOL)readLatestDBA:(double *)outDBA sequence:(uint64_t *)outSeq;

// Steps default output device volume down by `step` (e.g. 0.15f = 15%)
- (BOOL)lowerOutputVolumeByStep:(float)step newVolumePercent:(int * _Nullable)outPercent;
- (int)currentOutputVolumePercent;

@end

NS_ASSUME_NONNULL_END
