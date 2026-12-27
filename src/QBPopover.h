#import <AppKit/AppKit.h>
#import "QBAudioMath.h"
#import "QBAudioEngine.h"

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    double fastDBA;
    double slowDBA;
    double avgDBA;
    bool hasReading;
    bool hasAvgReading;
    int avgWindowSec;
    bool menuBarShowsAvg;
    QBMonitorState monitorState;
    QBMicPermissionStatus permissionStatus;
    QBStandbyReason standbyReason;
    int baseThresholdDB;
    int activeThresholdDB;
    bool quietHoursEnabled;
    bool quietHoursActiveNow;
    bool nightOverrideActive;
    int quietStartHour;
    int quietEndHour;
    bool alwaysOnMode;
    int calibrationTrimDB;
    int snoozeRemainingSec;
    int outputVolumePercent;
    bool canControlVolume;
    bool autoVolumeEnabled;
    bool autoVolumeDucking;
    bool autoVolumeBoosting;
    bool autoVolumeAtFloor;
    bool autoVolumeAtCeiling;
    bool autoVolumeSilenceStalled;
    bool autoVolumeManualPaused;
    bool nearFieldCompActive;
    bool launchAtLoginEnabled;
    bool launchAtLoginAvailable;
    bool launchAtLoginRequiresApproval;
    QBUpdateCheckState updateState;
    char outputDeviceName[48];
    char versionText[16];
    char latestVersion[16];
} QBPopoverSnapshot;

@protocol QBPopoverDelegate <NSObject>
- (void)popoverDidSetThresholdDB:(int)db;
- (void)popoverDidSelectPresetDB:(int)db;
- (void)popoverDidCycleAvgWindow;
- (void)popoverDidToggleMenuBarShowsAvg;
- (void)popoverDidSetAlwaysOn:(BOOL)alwaysOn;
- (void)popoverDidToggleAutoVolume;
- (void)popoverDidToggleQuietHours;
- (void)popoverDidCycleQuietStartHour;
- (void)popoverDidCycleQuietEndHour;
- (void)popoverDidAdjustCalibrationBy:(int)deltaDB;
- (void)popoverDidToggleLaunchAtLogin;
- (void)popoverDidRequestLowerVolume;
- (void)popoverDidToggleSnooze;
- (void)popoverDidRequestTestAlert;
- (void)popoverDidRequestMicPermission;
- (void)popoverDidRequestUpdateAction;
- (void)popoverDidRequestQuit;
- (void)popoverDidRequestClose;
@end

@interface QBKeyPanel : NSPanel
@end

@interface QBPopoverView : NSView
@property (nonatomic, weak) id<QBPopoverDelegate> delegate;
- (void)updateWithSnapshot:(const QBPopoverSnapshot *)snap;
- (void)flashVolumeLoweredPercent:(int)pct;
@end

NS_ASSUME_NONNULL_END
