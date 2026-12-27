#import "QBAppDelegate.h"
#import "QBAudioEngine.h"
#import "QBAudioMath.h"
#import "QBAlertBanner.h"
#import "QBPopover.h"
#import "QBStatusDisplay.h"

#import <ServiceManagement/ServiceManagement.h>
#include <malloc/malloc.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static NSString *const kPrefThresholdDB      = @"ThresholdDB";
static NSString *const kPrefAlwaysOnMode     = @"AlwaysOnMode";
static NSString *const kPrefQuietHoursOn     = @"QuietHoursEnabled";
static NSString *const kPrefQuietStartHour   = @"QuietStartHour";
static NSString *const kPrefQuietEndHour     = @"QuietEndHour";
static NSString *const kPrefNightOverrideWin = @"NightOverrideWindowId";
static NSString *const kPrefNightOverrideDB  = @"NightOverrideThresholdDB";
static NSString *const kPrefCalibrationTrim  = @"CalibrationTrimDB";
static NSString *const kPrefAvgWindowSec     = @"AvgWindowSec";
static NSString *const kPrefMenuBarShowsAvg  = @"MenuBarShowsAvg";
static NSString *const kPrefAutoVolumeOn     = @"AutoVolumeEnabled";

static double qb_monotonic_now(void) {
    return (double)clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
}

static int qb_current_local_hour_min_sec(int *outMin, int *outSec) {
    time_t nowT = time(NULL);
    struct tm lt;
    if (!localtime_r(&nowT, &lt)) {
        if (outMin) *outMin = 0;
        if (outSec) *outSec = 0;
        return 12;
    }
    if (outMin) *outMin = lt.tm_min;
    if (outSec) *outSec = lt.tm_sec;
    return lt.tm_hour;
}

static int64_t qb_current_quiet_window_id(int startHour, int endHour) {
    time_t nowT = time(NULL);
    struct tm lt;
    if (!localtime_r(&nowT, &lt)) {
        return 0;
    }
    return qb_quiet_window_id(lt.tm_year + 1900, lt.tm_mon + 1, lt.tm_mday, lt.tm_hour,
                              startHour, endHour);
}

@interface QBAppDelegate () <QBPopoverDelegate, NSWindowDelegate>
@end

@implementation QBAppDelegate {
    NSStatusItem *_statusItem;
    QBStatusDisplayView *_displayView;
    QBAudioEngine *_audioEngine;
    QBAlertBanner *_alertBanner;

    QBKeyPanel *_panel;
    BOOL _panelBecameKey;
    id _globalClickMonitor;
    double _lastAutoCloseMonotonic;
    NSPoint _lastAutoCloseMouse;

    dispatch_source_t _uiTickTimer;
    BOOL _uiTickFastMode;
    dispatch_source_t _quietBoundaryTimer;
    dispatch_source_t _snoozeExpiryTimer;

    QBAlertTracker _tracker;
    QBAutoVolumeController _autoVol;
    QBRollingAverage _rollingAvg;
    double _lastTickMonotonic;
    double _lastRawDBA;
    uint64_t _lastSampleSeq;
    BOOL _hasRawSample;
    uint32_t _lastOutputDeviceID;

    // Cached IPC values (avoid querying SMAppService XPC & CoreAudio volume on every tick)
    BOOL _cachedLaunchAtLoginAvailable;
    BOOL _cachedLaunchAtLoginEnabled;
    BOOL _cachedLaunchAtLoginRequiresApproval;
    int _cachedOutputVolumePercent;

    // Persisted preferences
    int _baseThresholdDB;
    BOOL _alwaysOnMode;
    BOOL _autoVolumeEnabled;
    BOOL _quietHoursEnabled;
    int _quietStartHour;
    int _quietEndHour;
    int64_t _nightOverrideWindowId;
    int _nightOverrideThresholdDB;
    int _calibrationTrimDB;
    int _avgWindowSec;
    BOOL _menuBarShowsAvg;
    QBUpdateCheckState _updateState;
    char _versionText[16];
    char _latestVersion[16];
}

// -----------------------------------------------------------------------------
// Application Lifecycle
// -----------------------------------------------------------------------------

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [[NSAppleEventManager sharedAppleEventManager]
        setEventHandler:self
            andSelector:@selector(handleGetURLEvent:withReplyEvent:)
          forEventClass:kInternetEventClass
             andEventID:kAEGetURL];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self loadPreferences];
    [self clearExpiredNightOverrideIfNeeded];
    qb_tracker_init(&_tracker);
    qb_autovol_init(&_autoVol);
    qb_avg_init(&_rollingAvg);

    NSString *ver = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if ([ver isKindOfClass:[NSString class]] && ver.length > 0) {
        snprintf(_versionText, sizeof(_versionText), "v%s", ver.UTF8String);
    } else {
        strlcpy(_versionText, "v1.1.0", sizeof(_versionText));
    }

    // Fixed-width status bar item (zero horizontal jitter)
    _statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:52.0];
    NSStatusBarButton *btn = _statusItem.button;
    if (btn) {
        btn.target = self;
        btn.action = @selector(handleStatusItemClick:);
        [btn sendActionOn:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)];

        _displayView = [[QBStatusDisplayView alloc] initWithFrame:btn.bounds];
        _displayView.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
        [btn addSubview:_displayView];
    }

    _alertBanner = [[QBAlertBanner alloc] init];
    __weak typeof(self) weakSelf = self;
    _alertBanner.onLowerVolume = ^BOOL(int *outNewPercent) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return NO;
        BOOL ok = [s->_audioEngine lowerOutputVolumeByStep:0.15f newVolumePercent:outNewPercent];
        if (ok) {
            qb_autovol_note_manual_lower(&s->_autoVol, s->_audioEngine.outputVolumeScalar);
            if (outNewPercent && *outNewPercent >= 0) {
                s->_cachedOutputVolumePercent = *outNewPercent;
            }
        }
        return ok;
    };
    _alertBanner.onSnooze = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s snoozeForSeconds:kQBSnoozeDefaultSec];
    };
    _alertBanner.onDismiss = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s dismissActiveWarning];
    };

    _audioEngine = [[QBAudioEngine alloc] init];
    _audioEngine.alwaysOnMode = _alwaysOnMode;
    _audioEngine.calibrationTrimDB = _calibrationTrimDB;
    _audioEngine.onStateChanged = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s handleAudioEngineStateChanged];
    };
    _audioEngine.onOutputVolumeChanged = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        float sc = s->_audioEngine.outputVolumeScalar;
        s->_cachedOutputVolumePercent = (sc >= 0.0f) ? (int)lroundf(sc * 100.0f) : -1;
        if (s->_panel != nil) {
            [s refreshAllUI];
        }
    };
    [_audioEngine start];
    _lastOutputDeviceID = _audioEngine.outputDeviceID;

    NSNotificationCenter *wsNC = [[NSWorkspace sharedWorkspace] notificationCenter];
    [wsNC addObserver:self selector:@selector(handleSystemWillSleep:)
                 name:NSWorkspaceWillSleepNotification object:nil];
    [wsNC addObserver:self selector:@selector(handleSystemDidWake:)
                 name:NSWorkspaceDidWakeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleClockDidChange:)
                                                 name:NSSystemClockDidChangeNotification
                                               object:nil];

    _cachedOutputVolumePercent = -1;
    [self refreshLaunchAtLoginCache];
    [self scheduleNextQuietHoursBoundary];
    [self handleAudioEngineStateChanged];
    [self refreshAllUI];

    // Release startup transient allocations so standby footprint settles quickly
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(800 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        malloc_zone_pressure_relief(NULL, 0);
    });

    // Silent one-shot out-of-process update check 8s after launch (zero CFNetwork in RAM)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s checkForUpdatesInteractive:NO];
    });
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self stopUITickTimer];
    [self cancelQuietBoundaryTimer];
    [self cancelSnoozeExpiryTimer];
    [self closePopover];
    [_alertBanner dismiss];
    [_audioEngine stop];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender; (void)flag;
    if (!_panel) {
        [self togglePopover:nil];
    }
    return YES;
}

// -----------------------------------------------------------------------------
// Preferences & Active Limit
// -----------------------------------------------------------------------------

- (void)loadPreferences {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];

    NSNumber *th = [ud objectForKey:kPrefThresholdDB];
    _baseThresholdDB = th ? qb_clamp_threshold_db(th.intValue) : kQBPresetApartmentDB;

    NSNumber *ao = [ud objectForKey:kPrefAlwaysOnMode];
    _alwaysOnMode = ao ? ao.boolValue : NO;

    NSNumber *qh = [ud objectForKey:kPrefQuietHoursOn];
    _quietHoursEnabled = qh ? qh.boolValue : YES;

    NSNumber *qs = [ud objectForKey:kPrefQuietStartHour];
    _quietStartHour = qs ? qb_clamp_hour(qs.intValue) : kQBDefaultQuietStartHr;

    NSNumber *qe = [ud objectForKey:kPrefQuietEndHour];
    _quietEndHour = qe ? qb_clamp_hour(qe.intValue) : kQBDefaultQuietEndHr;

    NSNumber *nowin = [ud objectForKey:kPrefNightOverrideWin];
    _nightOverrideWindowId = nowin ? nowin.longLongValue : 0;

    NSNumber *nodb = [ud objectForKey:kPrefNightOverrideDB];
    _nightOverrideThresholdDB = nodb ? qb_clamp_threshold_db(nodb.intValue) : 0;

    NSNumber *cal = [ud objectForKey:kPrefCalibrationTrim];
    _calibrationTrimDB = cal ? qb_clamp_calibration_db(cal.intValue) : 0;

    NSNumber *aw = [ud objectForKey:kPrefAvgWindowSec];
    _avgWindowSec = aw ? qb_clamp_avg_window_sec(aw.intValue) : kQBAvgWindow1m;

    NSNumber *ba = [ud objectForKey:kPrefMenuBarShowsAvg];
    _menuBarShowsAvg = ba ? ba.boolValue : YES;

    NSNumber *av = [ud objectForKey:kPrefAutoVolumeOn];
    _autoVolumeEnabled = av ? av.boolValue : NO;
}

- (void)savePreferences {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:_baseThresholdDB forKey:kPrefThresholdDB];
    [ud setBool:_alwaysOnMode forKey:kPrefAlwaysOnMode];
    [ud setBool:_quietHoursEnabled forKey:kPrefQuietHoursOn];
    [ud setInteger:_quietStartHour forKey:kPrefQuietStartHour];
    [ud setInteger:_quietEndHour forKey:kPrefQuietEndHour];
    if (_nightOverrideWindowId > 0) {
        [ud setObject:@(_nightOverrideWindowId) forKey:kPrefNightOverrideWin];
        [ud setInteger:_nightOverrideThresholdDB forKey:kPrefNightOverrideDB];
    } else {
        [ud removeObjectForKey:kPrefNightOverrideWin];
        [ud removeObjectForKey:kPrefNightOverrideDB];
    }
    [ud setInteger:_calibrationTrimDB forKey:kPrefCalibrationTrim];
    [ud setInteger:_avgWindowSec forKey:kPrefAvgWindowSec];
    [ud setBool:_menuBarShowsAvg forKey:kPrefMenuBarShowsAvg];
    [ud setBool:_autoVolumeEnabled forKey:kPrefAutoVolumeOn];
}

- (void)clearExpiredNightOverrideIfNeeded {
    if (_nightOverrideWindowId <= 0) return;
    int64_t curWinId = _quietHoursEnabled
        ? qb_current_quiet_window_id(_quietStartHour, _quietEndHour)
        : 0;
    if (curWinId != _nightOverrideWindowId) {
        _nightOverrideWindowId = 0;
        _nightOverrideThresholdDB = 0;
        [self savePreferences];
    }
}

- (int)activeThresholdDBOutIsNight:(BOOL * _Nullable)outIsNight
                     outOverridden:(BOOL * _Nullable)outOverridden {
    int64_t curWinId = _quietHoursEnabled
        ? qb_current_quiet_window_id(_quietStartHour, _quietEndHour)
        : 0;
    bool nightActive = false;
    bool nightOverridden = false;
    int eff = qb_resolve_threshold_db(_baseThresholdDB,
                                      kQBPresetNightDB,
                                      _quietHoursEnabled ? true : false,
                                      curWinId,
                                      _nightOverrideWindowId,
                                      _nightOverrideThresholdDB,
                                      &nightActive,
                                      &nightOverridden);
    if (outIsNight) *outIsNight = nightActive ? YES : NO;
    if (outOverridden) *outOverridden = nightOverridden ? YES : NO;
    return eff;
}

// -----------------------------------------------------------------------------
// Sleep, Wake, Clock & One-Shot Boundary Timers (0.0% Idle CPU)
// -----------------------------------------------------------------------------

- (void)handleSystemWillSleep:(NSNotification *)note {
    (void)note;
    [self stopUITickTimer];
    qb_autovol_reset_session(&_autoVol);
    [_alertBanner dismiss];
    [_audioEngine handleSystemWillSleep];
}

- (void)handleSystemDidWake:(NSNotification *)note {
    (void)note;
    [self clearExpiredNightOverrideIfNeeded];
    [self scheduleNextQuietHoursBoundary];
    [_audioEngine handleSystemDidWake];
    [self syncSnoozeExpiryTimer];
    [self refreshAllUI];
}

- (void)handleClockDidChange:(NSNotification *)note {
    (void)note;
    [self clearExpiredNightOverrideIfNeeded];
    [self scheduleNextQuietHoursBoundary];
    [self refreshAllUI];
}

- (void)cancelQuietBoundaryTimer {
    if (_quietBoundaryTimer) {
        dispatch_source_cancel(_quietBoundaryTimer);
        _quietBoundaryTimer = nil;
    }
}

- (void)scheduleNextQuietHoursBoundary {
    [self cancelQuietBoundaryTimer];
    if (!_quietHoursEnabled || _quietStartHour == _quietEndHour) return;

    int min = 0, sec = 0;
    int hour = qb_current_local_hour_min_sec(&min, &sec);
    int waitSec = qb_seconds_until_next_boundary(hour, min, sec, _quietStartHour, _quietEndHour);
    if (waitSec < 1) waitSec = 1;

    __weak typeof(self) weakSelf = self;
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(t,
                              dispatch_walltime(NULL, (int64_t)((uint64_t)(waitSec + 1) * NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER,
                              (uint64_t)(2ULL * NSEC_PER_SEC));
    dispatch_source_set_event_handler(t, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s clearExpiredNightOverrideIfNeeded];
        [s scheduleNextQuietHoursBoundary];
        [s refreshAllUI];
    });
    _quietBoundaryTimer = t;
    dispatch_resume(t);
}

- (void)cancelSnoozeExpiryTimer {
    if (_snoozeExpiryTimer) {
        dispatch_source_cancel(_snoozeExpiryTimer);
        _snoozeExpiryTimer = nil;
    }
}

- (void)syncSnoozeExpiryTimer {
    [self cancelSnoozeExpiryTimer];
    int remSec = qb_tracker_snooze_remaining_sec(&_tracker, qb_monotonic_now());
    if (remSec <= 0) return;

    __weak typeof(self) weakSelf = self;
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(t,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)((uint64_t)(remSec + 1) * NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER,
                              (uint64_t)(500ULL * NSEC_PER_MSEC));
    dispatch_source_set_event_handler(t, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s cancelSnoozeExpiryTimer];
        [s stepMonitoringTick];
    });
    _snoozeExpiryTimer = t;
    dispatch_resume(t);
}

// -----------------------------------------------------------------------------
// Monitoring Tick Loop (2 Hz menu bar when closed, 4 Hz when popover open, 0 Hz in Standby)
// -----------------------------------------------------------------------------

- (void)refreshLaunchAtLoginCache {
    if (@available(macOS 13.0, *)) {
        BOOL isApp = [[[NSBundle mainBundle] bundleURL].pathExtension isEqualToString:@"app"];
        _cachedLaunchAtLoginAvailable = isApp;
        if (isApp) {
            SMAppServiceStatus st = [SMAppService mainAppService].status;
            _cachedLaunchAtLoginEnabled = (st == SMAppServiceStatusEnabled);
            _cachedLaunchAtLoginRequiresApproval = (st == SMAppServiceStatusRequiresApproval);
        } else {
            _cachedLaunchAtLoginEnabled = NO;
            _cachedLaunchAtLoginRequiresApproval = NO;
        }
    } else {
        _cachedLaunchAtLoginAvailable = NO;
        _cachedLaunchAtLoginEnabled = NO;
        _cachedLaunchAtLoginRequiresApproval = NO;
    }
}

- (void)startUITickTimerFast:(BOOL)fast {
    if (_uiTickTimer && _uiTickFastMode == fast) return;
    [self stopUITickTimer];
    _uiTickFastMode = fast;
    _lastTickMonotonic = qb_monotonic_now();
    uint64_t intervalMs = fast ? 250ULL : 500ULL;
    uint64_t leewayMs   = fast ? 30ULL  : 80ULL;
    __weak typeof(self) weakSelf = self;
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(t,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(intervalMs * NSEC_PER_MSEC)),
                              intervalMs * NSEC_PER_MSEC,
                              leewayMs * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(t, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s stepMonitoringTick];
    });
    _uiTickTimer = t;
    dispatch_resume(t);
}

- (void)stopUITickTimer {
    if (_uiTickTimer) {
        dispatch_source_cancel(_uiTickTimer);
        _uiTickTimer = nil;
    }
}

static BOOL qb_can_autovol_act(BOOL enabled, BOOL monitoring, const QBAlertTracker *tr, QBAudioEngine *eng) {
    return (enabled &&
            monitoring &&
            tr->state != QBMonitorStateSnoozed &&
            eng.outputIsPlaying &&
            !eng.outputIsMuted &&
            !eng.outputIsHeadphones &&
            eng.canControlOutputVolume &&
            eng.outputVolumeScalar >= 0.0f);
}

- (void)handleAudioEngineStateChanged {
    uint32_t devID = _audioEngine.outputDeviceID;
    if (devID != _lastOutputDeviceID) {
        _lastOutputDeviceID = devID;
        qb_autovol_reset_session(&_autoVol);
    }
    if (!_audioEngine.isCapturing ||
        !_audioEngine.outputIsPlaying ||
        _audioEngine.outputIsMuted ||
        _audioEngine.outputIsHeadphones ||
        !_audioEngine.canControlOutputVolume) {
        qb_autovol_reset_session(&_autoVol);
    }

    float volSc = _audioEngine.outputVolumeScalar;
    _cachedOutputVolumePercent = (volSc >= 0.0f) ? (int)lroundf(volSc * 100.0f) : -1;
    if (_panel != nil && _cachedOutputVolumePercent < 0) {
        _cachedOutputVolumePercent = [_audioEngine currentOutputVolumePercent];
    }

    BOOL needTick = _audioEngine.isCapturing || (_panel != nil);
    if (needTick) {
        [self startUITickTimerFast:(_panel != nil)];
    } else {
        [self stopUITickTimer];
        _hasRawSample = NO;
        _lastSampleSeq = 0;
        // Immediately step tracker to Standby/PermissionNeeded so UI and banner clear cleanly
        [self stepMonitoringTick];
        return;
    }
    [self refreshAllUI];
}

- (void)stepMonitoringTick {
    double now = qb_monotonic_now();
    double dt = (_lastTickMonotonic > 0.0) ? (now - _lastTickMonotonic) : 0.25;
    _lastTickMonotonic = now;

    BOOL permDenied = (_audioEngine.permissionStatus != QBMicPermissionAuthorized);
    BOOL capturing = _audioEngine.isCapturing;

    double rawDBA = _lastRawDBA;
    if (capturing) {
        double latest = 0.0;
        uint64_t seq = 0;
        if ([_audioEngine readLatestDBA:&latest sequence:&seq]) {
            rawDBA = latest;
            _lastRawDBA = latest;
            _lastSampleSeq = seq;
            _hasRawSample = YES;
        }
    }

    BOOL isNight = NO;
    int limitDB = [self activeThresholdDBOutIsNight:&isNight outOverridden:NULL];

    BOOL isMonitoringNow = (capturing && _hasRawSample);
    if (isMonitoringNow) {
        qb_avg_push(&_rollingAvg, rawDBA, now);
    }

    BOOL preCanAutoAct = qb_can_autovol_act(_autoVolumeEnabled, isMonitoringNow, &_tracker, _audioEngine);
    bool suppressWarning = qb_autovol_suppresses_warning(&_autoVol, preCanAutoAct ? true : false, now);

    qb_tracker_step_ex(&_tracker,
                       rawDBA,
                       dt,
                       now,
                       limitDB,
                       isMonitoringNow,
                       permDenied,
                       suppressWarning);

    BOOL canAutoAct = qb_can_autovol_act(_autoVolumeEnabled, isMonitoringNow, &_tracker, _audioEngine);
    float prevScalar = _audioEngine.outputVolumeScalar;
    float targetScalar = prevScalar;
    QBAutoVolAction volAction = qb_autovol_step(&_autoVol,
                                                _tracker.fastDBA,
                                                _tracker.slowDBA,
                                                dt,
                                                now,
                                                limitDB,
                                                canAutoAct ? true : false,
                                                prevScalar,
                                                &targetScalar);
    if (volAction != QBAutoVolActionNone) {
        float actualScalar = targetScalar;
        BOOL abortedForExternal = NO;
        if ([_audioEngine setVolumeScalar:targetScalar
                                 expected:prevScalar
                                   actual:&actualScalar
                                  aborted:&abortedForExternal]) {
            qb_autovol_note_app_volume(&_autoVol, actualScalar);
            _cachedOutputVolumePercent = (int)lroundf(actualScalar * 100.0f);
        } else if (abortedForExternal) {
            qb_autovol_handle_external_volume(&_autoVol, prevScalar, actualScalar, now);
            _cachedOutputVolumePercent = (actualScalar >= 0.0f) ? (int)lroundf(actualScalar * 100.0f) : -1;
        } else {
            qb_autovol_reset_session(&_autoVol);
        }
    }

    double avgDBA = kQBMinDisplayDBA;
    bool hasAvg = qb_avg_compute(&_rollingAvg, now, _avgWindowSec, &avgDBA, NULL);

    if (_tracker.warningJustTriggered) {
        [_alertBanner showWithDBA:(int)llround(_tracker.fastDBA)
                          limitDB:limitDB
                     isNightLimit:isNight
                     sustainedSec:(int)llround(_tracker.sustainedWarningSec)
                           avgDBA:(int)llround(avgDBA)
                           hasAvg:(hasAvg ? YES : NO)
                     avgWindowSec:_avgWindowSec
                 canControlVolume:_audioEngine.canControlOutputVolume
                      testPreview:NO];
    } else if (_tracker.warningJustCleared) {
        if (!_alertBanner.isTestPreview) {
            [_alertBanner dismiss];
        }
    } else if (_tracker.state == QBMonitorStateWarning && _alertBanner.isVisible && !_alertBanner.isTestPreview) {
        [_alertBanner updateLiveDBA:(int)llround(_tracker.fastDBA)
                            limitDB:limitDB
                       isNightLimit:isNight
                       sustainedSec:(int)llround(_tracker.sustainedWarningSec)
                             avgDBA:(int)llround(avgDBA)
                             hasAvg:(hasAvg ? YES : NO)
                       avgWindowSec:_avgWindowSec
                   canControlVolume:_audioEngine.canControlOutputVolume];
    }

    [self refreshAllUI];
}

// -----------------------------------------------------------------------------
// Menu Bar & Popover Snapshot Rendering
// -----------------------------------------------------------------------------

- (void)refreshAllUI {
    BOOL isNight = NO;
    BOOL isNightOverridden = NO;
    int activeLimit = [self activeThresholdDBOutIsNight:&isNight outOverridden:&isNightOverridden];
    double now = qb_monotonic_now();

    BOOL permNeeded = (_audioEngine.permissionStatus != QBMicPermissionAuthorized);
    BOOL hasReading = _tracker.hasReading && _audioEngine.isCapturing;
    double avgDBA = kQBMinDisplayDBA;
    bool hasAvg = (!permNeeded) && qb_avg_compute(&_rollingAvg, now, _avgWindowSec, &avgDBA, NULL);

    BOOL useAvgInBar = (_menuBarShowsAvg && hasAvg && hasReading && _tracker.state != QBMonitorStateWarning);
    double barValueDBA = useAvgInBar ? avgDBA : _tracker.fastDBA;
    int roundedLiveDB = hasReading ? (int)llround(_tracker.fastDBA) : 0;
    int roundedAvgDB  = hasAvg ? (int)llround(avgDBA) : 0;
    int roundedBarDB  = hasReading ? (int)llround(barValueDBA) : 0;

    char barText[8];
    int barLen = qb_format_menubar_db(roundedBarDB, hasReading, permNeeded, barText);

    QBDisplayTone tone = QBDisplayToneNormal;
    if (_tracker.state == QBMonitorStateWarning) {
        tone = QBDisplayToneWarning;
    } else if (_tracker.state == QBMonitorStateElevated ||
               (hasReading && barValueDBA >= (double)activeLimit - 5.0)) {
        tone = QBDisplayToneElevated;
    }

    BOOL dimmed = (permNeeded == NO &&
                   (_tracker.state == QBMonitorStateStandby || _tracker.state == QBMonitorStateSnoozed));

    CGFloat levelRatio = -1.0;
    if (hasReading && !dimmed && tone != QBDisplayToneWarning) {
        double denom = MAX(10.0, (double)activeLimit - 30.0);
        levelRatio = (CGFloat)((barValueDBA - 30.0) / denom);
        if (levelRatio < 0.0) levelRatio = 0.0;
        if (levelRatio > 1.0) levelRatio = 1.0;
    }

    [_displayView setDisplayText:barText length:barLen tone:tone];
    [_displayView setLevelRatio:levelRatio tone:tone];
    [_displayView setDimmed:dimmed];

    NSStatusBarButton *btn = _statusItem.button;
    if (btn) {
        char winLbl[8];
        qb_format_avg_window(_avgWindowSec, winLbl);
        NSString *tip;
        if (permNeeded) {
            tip = @"QuietBar — Click to enable Microphone access";
        } else if (_tracker.state == QBMonitorStateWarning) {
            if (hasAvg) {
                tip = [NSString stringWithFormat:@"QuietBar — Too Loud (%d dB · %s avg %d dB / %d dB limit)",
                       roundedLiveDB, winLbl, roundedAvgDB, activeLimit];
            } else {
                tip = [NSString stringWithFormat:@"QuietBar — Too Loud (%d dB / %d dB limit)", roundedLiveDB, activeLimit];
            }
        } else if (_tracker.state == QBMonitorStateSnoozed) {
            int remM = MAX(1, (qb_tracker_snooze_remaining_sec(&_tracker, now) + 59) / 60);
            tip = [NSString stringWithFormat:@"QuietBar — Snoozed (%dm left · ⌥-Click to resume)", remM];
        } else if (!hasReading) {
            if (hasAvg) {
                tip = [NSString stringWithFormat:@"QuietBar — Standby (%s avg %d dB · 0%% CPU)", winLbl, roundedAvgDB];
            } else {
                tip = @"QuietBar — Standby (0% CPU · ⌥-Click to snooze)";
            }
        } else if (useAvgInBar) {
            if (_autoVolumeEnabled && _autoVol.isDucking && _cachedOutputVolumePercent >= 0) {
                tip = [NSString stringWithFormat:@"QuietBar — %d dB (%s avg · Auto Vol ↓ %d%% · Limit %d dB)",
                       roundedAvgDB, winLbl, _cachedOutputVolumePercent, activeLimit];
            } else {
                tip = [NSString stringWithFormat:@"QuietBar — %d dB (%s avg · Live %d dB · Limit %d dB)",
                       roundedAvgDB, winLbl, roundedLiveDB, activeLimit];
            }
        } else if (hasAvg) {
            if (_autoVolumeEnabled && _autoVol.isDucking && _cachedOutputVolumePercent >= 0) {
                tip = [NSString stringWithFormat:@"QuietBar — %d dB (%s avg %d dB · Auto Vol ↓ %d%% · Limit %d dB)",
                       roundedLiveDB, winLbl, roundedAvgDB, _cachedOutputVolumePercent, activeLimit];
            } else {
                tip = [NSString stringWithFormat:@"QuietBar — %d dB (%s avg %d dB · Limit %d dB)",
                       roundedLiveDB, winLbl, roundedAvgDB, activeLimit];
            }
        } else {
            tip = [NSString stringWithFormat:@"QuietBar — %d dB (Limit: %d dB · ⌥-Click to snooze)", roundedLiveDB, activeLimit];
        }
        btn.toolTip = tip;
        [btn setAccessibilityLabel:tip];
    }

    if (_panel && [_panel.contentView isKindOfClass:[QBPopoverView class]]) {
        QBPopoverSnapshot snap;
        memset(&snap, 0, sizeof(snap));
        snap.fastDBA = _tracker.fastDBA;
        snap.slowDBA = _tracker.slowDBA;
        snap.avgDBA = avgDBA;
        snap.hasReading = hasReading ? true : false;
        snap.hasAvgReading = hasAvg;
        snap.avgWindowSec = _avgWindowSec;
        snap.menuBarShowsAvg = _menuBarShowsAvg ? true : false;
        snap.monitorState = _tracker.state;
        snap.permissionStatus = _audioEngine.permissionStatus;
        snap.standbyReason = _audioEngine.standbyReason;
        snap.baseThresholdDB = _baseThresholdDB;
        snap.activeThresholdDB = activeLimit;
        snap.quietHoursEnabled = _quietHoursEnabled ? true : false;
        snap.quietHoursActiveNow = isNight ? true : false;
        snap.nightOverrideActive = isNightOverridden ? true : false;
        snap.quietStartHour = _quietStartHour;
        snap.quietEndHour = _quietEndHour;
        snap.alwaysOnMode = _alwaysOnMode ? true : false;
        snap.calibrationTrimDB = _calibrationTrimDB;
        snap.snoozeRemainingSec = qb_tracker_snooze_remaining_sec(&_tracker, now);
        snap.outputVolumePercent = _cachedOutputVolumePercent;
        snap.canControlVolume = _audioEngine.canControlOutputVolume ? true : false;
        snap.autoVolumeEnabled = _autoVolumeEnabled ? true : false;
        snap.autoVolumeDucking = (_autoVolumeEnabled && _autoVol.isDucking) ? true : false;
        snap.autoVolumeAtFloor = (_autoVolumeEnabled && _autoVol.atFloor) ? true : false;
        snap.autoVolumeManualPaused = (_autoVolumeEnabled && qb_autovol_is_manual_paused(&_autoVol, now)) ? true : false;
        snap.autoVolumeCeilingPercent = (_autoVol.hasCeiling) ? (int)lroundf(_autoVol.ceilingScalar * 100.0f) : 0;
        snap.nearFieldCompActive = _audioEngine.nearFieldCompActive ? true : false;
        snap.launchAtLoginAvailable = _cachedLaunchAtLoginAvailable ? true : false;
        snap.launchAtLoginEnabled = _cachedLaunchAtLoginEnabled ? true : false;
        snap.launchAtLoginRequiresApproval = _cachedLaunchAtLoginRequiresApproval ? true : false;
        snap.updateState = _updateState;
        strlcpy(snap.outputDeviceName, _audioEngine.outputDeviceName.UTF8String ?: "Speakers", sizeof(snap.outputDeviceName));
        strlcpy(snap.versionText, _versionText, sizeof(snap.versionText));
        strlcpy(snap.latestVersion, _latestVersion, sizeof(snap.latestVersion));
        [(QBPopoverView *)_panel.contentView updateWithSnapshot:&snap];
    }
}

// -----------------------------------------------------------------------------
// Warning & Snooze Actions
// -----------------------------------------------------------------------------

- (void)dismissActiveWarning {
    qb_tracker_dismiss_warning(&_tracker, qb_monotonic_now());
    [_alertBanner dismiss];
    [self refreshAllUI];
}

- (void)snoozeForSeconds:(int)seconds {
    qb_autovol_reset_session(&_autoVol);
    qb_tracker_snooze(&_tracker, qb_monotonic_now(), (double)seconds);
    [_alertBanner dismiss];
    [self syncSnoozeExpiryTimer];
    [self refreshAllUI];
}

- (void)resumeFromSnooze {
    qb_tracker_resume(&_tracker);
    [self cancelSnoozeExpiryTimer];
    [self refreshAllUI];
}

// -----------------------------------------------------------------------------
// Menu Bar Click & Ephemeral Popover Lifecycle
// -----------------------------------------------------------------------------

- (void)handleStatusItemClick:(id)sender {
    NSEvent *ev = [NSApp currentEvent];
    BOOL isQuick = ev && (ev.type == NSEventTypeRightMouseDown ||
                          ev.type == NSEventTypeRightMouseUp ||
                          (ev.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagControl)));
    if (isQuick) {
        _lastAutoCloseMonotonic = 0.0;
        [self closePopover];
        if (_tracker.state == QBMonitorStateSnoozed) {
            [self resumeFromSnooze];
        } else {
            [self snoozeForSeconds:kQBSnoozeDefaultSec];
        }
        return;
    }
    [self togglePopover:sender];
}

- (void)autoClosePopover {
    if (!_panel) return;
    _lastAutoCloseMonotonic = qb_monotonic_now();
    _lastAutoCloseMouse = [NSEvent mouseLocation];
    [self closePopover];
}

- (void)togglePopover:(id)sender {
    (void)sender;
    if (_panel) {
        _lastAutoCloseMonotonic = 0.0;
        [self closePopover];
        return;
    }
    if (_lastAutoCloseMonotonic > 0.0) {
        double dt = qb_monotonic_now() - _lastAutoCloseMonotonic;
        NSPoint mouse = [NSEvent mouseLocation];
        _lastAutoCloseMonotonic = 0.0;
        if (dt < 0.30 &&
            fabs(mouse.x - _lastAutoCloseMouse.x) <= 16.0 &&
            fabs(mouse.y - _lastAutoCloseMouse.y) <= 16.0) {
            return;
        }
    }

    NSStatusBarButton *btn = _statusItem.button;
    NSPoint mouse = [NSEvent mouseLocation];
    NSScreen *screen = nil;
    for (NSScreen *s in [NSScreen screens]) {
        if (NSPointInRect(mouse, s.frame)) { screen = s; break; }
    }
    if (!screen) screen = btn.window.screen ?: [NSScreen mainScreen];

    NSRect vf = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1440, 875);
    CGFloat w = 276.0, h = 342.0;

    NSRect btnRect = btn.window ? [btn.window convertRectToScreen:[btn convertRect:btn.bounds toView:nil]] : NSZeroRect;
    CGFloat x, y;
    if (btnRect.size.width > 0 && screen && NSIntersectsRect(btnRect, screen.frame) && btnRect.origin.y >= NSMaxY(vf) - 40.0) {
        x = NSMidX(btnRect) - w * 0.5;
        y = NSMinY(btnRect) - h - 4.0;
    } else {
        x = mouse.x - w * 0.5;
        y = NSMaxY(vf) - h - 4.0;
    }
    if (x + w > NSMaxX(vf) - 4.0) x = NSMaxX(vf) - w - 4.0;
    if (x < vf.origin.x + 4.0) x = vf.origin.x + 4.0;
    if (y + h > NSMaxY(vf) - 2.0) y = NSMaxY(vf) - h - 2.0;
    if (y < vf.origin.y + 4.0) y = vf.origin.y + 4.0;

    QBKeyPanel *panel = [[QBKeyPanel alloc] initWithContentRect:NSMakeRect(x, y, w, h)
                                                      styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                        backing:NSBackingStoreBuffered
                                                          defer:NO];
    panel.level = NSPopUpMenuWindowLevel;
    panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                NSWindowCollectionBehaviorTransient |
                                NSWindowCollectionBehaviorFullScreenAuxiliary);
    panel.hidesOnDeactivate = NO;
    panel.becomesKeyOnlyIfNeeded = NO;
    panel.opaque = NO;
    panel.backgroundColor = [NSColor clearColor];
    panel.hasShadow = YES;
    panel.acceptsMouseMovedEvents = YES;
    panel.releasedWhenClosed = NO;

    QBPopoverView *pv = [[QBPopoverView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    pv.delegate = self;
    panel.contentView = pv;

    _panel = panel;
    _panelBecameKey = NO;
    panel.delegate = self;

    // Refresh cached IPC properties once on popover open (zero polling inside tick loop)
    if (_updateState == QBUpdateStateUpToDate || _updateState == QBUpdateStateOffline) {
        _updateState = QBUpdateStateIdle;
    }
    [self refreshLaunchAtLoginCache];
    _cachedOutputVolumePercent = [_audioEngine currentOutputVolumePercent];

    // Wake live mic meter while popover is open so user sees immediate acoustic feedback
    _audioEngine.popoverForceWake = YES;
    [self handleAudioEngineStateChanged];
    [self refreshAllUI];

    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [NSApp activateIgnoringOtherApps:YES];
    #pragma clang diagnostic pop
    [panel orderFrontRegardless];
    [panel makeKeyAndOrderFront:nil];
    [panel makeFirstResponder:pv];

    __weak typeof(self) weakSelf = self;
    _globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                 handler:^(NSEvent *e) {
        (void)e;
        [weakSelf autoClosePopover];
    }];
}

- (void)closePopover {
    if (!_panel) return;
    if (_globalClickMonitor) {
        [NSEvent removeMonitor:_globalClickMonitor];
        _globalClickMonitor = nil;
    }
    QBKeyPanel *p = _panel;
    _panel = nil;
    _panelBecameKey = NO;
    p.delegate = nil;
    [p orderOut:nil];
    p.contentView = nil;
    [p close];

    _audioEngine.popoverForceWake = NO;
    [self handleAudioEngineStateChanged];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        malloc_zone_pressure_relief(NULL, 0);
    });
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    (void)notification;
    _panelBecameKey = YES;
}

- (void)windowDidResignKey:(NSNotification *)notification {
    (void)notification;
    if (_panelBecameKey) {
        [self autoClosePopover];
    }
}

// -----------------------------------------------------------------------------
// QBPopoverDelegate
// -----------------------------------------------------------------------------

- (void)applyUserThresholdDB:(int)db {
    int clamped = qb_clamp_threshold_db(db);
    int64_t curWinId = _quietHoursEnabled
        ? qb_current_quiet_window_id(_quietStartHour, _quietEndHour)
        : 0;
    if (curWinId > 0) {
        int normalNightEff = (kQBPresetNightDB < _baseThresholdDB) ? kQBPresetNightDB : _baseThresholdDB;
        if (clamped == normalNightEff) {
            _nightOverrideWindowId = 0;
            _nightOverrideThresholdDB = 0;
        } else {
            _nightOverrideWindowId = curWinId;
            _nightOverrideThresholdDB = clamped;
        }
    } else {
        _baseThresholdDB = clamped;
        _nightOverrideWindowId = 0;
        _nightOverrideThresholdDB = 0;
    }
    [self savePreferences];
    [self refreshAllUI];
}

- (void)popoverDidSetThresholdDB:(int)db {
    [self applyUserThresholdDB:db];
}

- (void)popoverDidSelectPresetDB:(int)db {
    [self applyUserThresholdDB:db];
}

- (void)popoverDidCycleAvgWindow {
    if (_avgWindowSec <= kQBAvgWindow30s) {
        _avgWindowSec = kQBAvgWindow1m;
    } else if (_avgWindowSec <= kQBAvgWindow1m) {
        _avgWindowSec = kQBAvgWindow5m;
    } else {
        _avgWindowSec = kQBAvgWindow30s;
    }
    [self savePreferences];
    [self refreshAllUI];
}

- (void)popoverDidToggleMenuBarShowsAvg {
    _menuBarShowsAvg = !_menuBarShowsAvg;
    [self savePreferences];
    [self refreshAllUI];
}

- (void)popoverDidSetAlwaysOn:(BOOL)alwaysOn {
    _alwaysOnMode = alwaysOn;
    _audioEngine.alwaysOnMode = alwaysOn;
    [self savePreferences];
    [self handleAudioEngineStateChanged];
    [self refreshAllUI];
}

- (void)setAutoVolumeEnabled:(BOOL)enabled {
    if (_autoVolumeEnabled == enabled) return;
    _autoVolumeEnabled = enabled;
    if (!enabled) {
        qb_autovol_reset_session(&_autoVol);
    } else {
        _cachedOutputVolumePercent = [_audioEngine currentOutputVolumePercent];
        qb_autovol_reset_session(&_autoVol);
    }
    [self savePreferences];
    [self refreshAllUI];
}

- (void)popoverDidToggleAutoVolume {
    [self setAutoVolumeEnabled:!_autoVolumeEnabled];
}

- (void)popoverDidToggleQuietHours {
    _quietHoursEnabled = !_quietHoursEnabled;
    _nightOverrideWindowId = 0;
    _nightOverrideThresholdDB = 0;
    [self savePreferences];
    [self scheduleNextQuietHoursBoundary];
    [self refreshAllUI];
}

- (void)popoverDidCycleQuietStartHour {
    static const int kStarts[] = { 20, 21, 22, 23, 0 };
    int next = kStarts[0];
    for (size_t i = 0; i < sizeof(kStarts) / sizeof(kStarts[0]); i++) {
        if (_quietStartHour == kStarts[i]) {
            next = kStarts[(i + 1) % (sizeof(kStarts) / sizeof(kStarts[0]))];
            break;
        }
    }
    _quietStartHour = next;
    _nightOverrideWindowId = 0;
    _nightOverrideThresholdDB = 0;
    [self savePreferences];
    [self scheduleNextQuietHoursBoundary];
    [self refreshAllUI];
}

- (void)popoverDidCycleQuietEndHour {
    static const int kEnds[] = { 6, 7, 8, 9, 10 };
    int next = kEnds[0];
    for (size_t i = 0; i < sizeof(kEnds) / sizeof(kEnds[0]); i++) {
        if (_quietEndHour == kEnds[i]) {
            next = kEnds[(i + 1) % (sizeof(kEnds) / sizeof(kEnds[0]))];
            break;
        }
    }
    _quietEndHour = next;
    _nightOverrideWindowId = 0;
    _nightOverrideThresholdDB = 0;
    [self savePreferences];
    [self scheduleNextQuietHoursBoundary];
    [self refreshAllUI];
}

- (void)popoverDidAdjustCalibrationBy:(int)deltaDB {
    int oldTrim = _calibrationTrimDB;
    _calibrationTrimDB = qb_clamp_calibration_db(_calibrationTrimDB + deltaDB);
    int actualDelta = _calibrationTrimDB - oldTrim;
    if (actualDelta != 0) {
        qb_avg_shift_db(&_rollingAvg, (double)actualDelta);
    }
    _audioEngine.calibrationTrimDB = _calibrationTrimDB;
    [self savePreferences];
    [self refreshAllUI];
}

- (void)popoverDidToggleLaunchAtLogin {
    if (@available(macOS 13.0, *)) {
        SMAppService *svc = [SMAppService mainAppService];
        SMAppServiceStatus st = svc.status;
        if (st == SMAppServiceStatusEnabled) {
            [svc unregisterAndReturnError:nil];
        } else if (st == SMAppServiceStatusRequiresApproval) {
            [SMAppService openSystemSettingsLoginItems];
        } else {
            NSError *err = nil;
            if (![svc registerAndReturnError:&err] && svc.status == SMAppServiceStatusRequiresApproval) {
                [SMAppService openSystemSettingsLoginItems];
            }
        }
        [self refreshLaunchAtLoginCache];
        [self refreshAllUI];
    }
}

- (void)popoverDidRequestLowerVolume {
    int newPct = -1;
    if ([_audioEngine lowerOutputVolumeByStep:0.15f newVolumePercent:&newPct]) {
        qb_autovol_note_manual_lower(&_autoVol, _audioEngine.outputVolumeScalar);
        if (newPct >= 0) _cachedOutputVolumePercent = newPct;
        if ([_panel.contentView isKindOfClass:[QBPopoverView class]]) {
            [(QBPopoverView *)_panel.contentView flashVolumeLoweredPercent:newPct];
        }
        [self refreshAllUI];
    }
}

- (void)popoverDidToggleSnooze {
    if (_tracker.state == QBMonitorStateSnoozed) {
        [self resumeFromSnooze];
    } else {
        [self snoozeForSeconds:kQBSnoozeDefaultSec];
    }
}

- (void)popoverDidRequestTestAlert {
    BOOL isNight = NO;
    int limitDB = [self activeThresholdDBOutIsNight:&isNight outOverridden:NULL];
    int sampleDB = _tracker.hasReading ? MAX(limitDB + 6, (int)llround(_tracker.fastDBA)) : (limitDB + 8);
    double avgDBA = kQBMinDisplayDBA;
    bool hasAvg = qb_avg_compute(&_rollingAvg, qb_monotonic_now(), _avgWindowSec, &avgDBA, NULL);
    int bannerAvg = hasAvg ? (int)llround(avgDBA) : (limitDB + 3);
    [self closePopover];
    [_alertBanner showWithDBA:sampleDB
                      limitDB:limitDB
                 isNightLimit:isNight
                 sustainedSec:4
                       avgDBA:bannerAvg
                       hasAvg:YES
                 avgWindowSec:_avgWindowSec
             canControlVolume:_audioEngine.canControlOutputVolume
                  testPreview:YES];
}

- (void)popoverDidRequestMicPermission {
    __weak typeof(self) weakSelf = self;
    [_audioEngine requestMicrophonePermission:^(BOOL granted) {
        (void)granted;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s handleAudioEngineStateChanged];
        [s refreshAllUI];
    }];
}

- (void)checkForUpdatesInteractive:(BOOL)interactive {
    if (_updateState == QBUpdateStateChecking) return;
    if (interactive) {
        _updateState = QBUpdateStateChecking;
        [self refreshAllUI];
    }
    char curVer[16];
    strlcpy(curVer, _versionText, sizeof(curVer));
    NSString *curVerStr = [NSString stringWithUTF8String:curVer];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        char tag[16] = {0};
        bool ok = qb_fetch_latest_version_sync(tag);
        NSString *tagStr = ok ? [NSString stringWithUTF8String:tag] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (ok && tagStr.length > 0) {
                if (qb_is_version_newer(tagStr.UTF8String, curVerStr.UTF8String)) {
                    s->_updateState = QBUpdateStateAvailable;
                    strlcpy(s->_latestVersion, tagStr.UTF8String, sizeof(s->_latestVersion));
                } else {
                    s->_updateState = interactive ? QBUpdateStateUpToDate : QBUpdateStateIdle;
                    s->_latestVersion[0] = '\0';
                }
            } else {
                s->_updateState = interactive ? QBUpdateStateOffline : QBUpdateStateIdle;
            }
            [s refreshAllUI];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                malloc_zone_pressure_relief(NULL, 0);
            });
        });
    });
}

- (void)popoverDidRequestUpdateAction {
    if (_updateState == QBUpdateStateAvailable) {
        [self closePopover];
        NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:kQBReleasesLatestURL]];
        if (url) {
            [[NSWorkspace sharedWorkspace] openURL:url];
        }
    } else {
        [self checkForUpdatesInteractive:YES];
    }
}

- (void)popoverDidRequestQuit {
    [self closePopover];
    [_alertBanner dismiss];
    [_audioEngine stop];
    [NSApp terminate:nil];
}

- (void)popoverDidRequestClose {
    [self closePopover];
}

// -----------------------------------------------------------------------------
// quietbar:// URL Automation
// -----------------------------------------------------------------------------

- (void)handleGetURLEvent:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)reply {
    (void)reply;
    NSString *urlStr = [[event paramDescriptorForKeyword:keyDirectObject] stringValue];
    if (urlStr.length == 0) return;

    QBURLAction act = QBURLActionNone;
    int val = 0;
    if (!qb_parse_url_command(urlStr.UTF8String, &act, &val)) return;

    switch (act) {
        case QBURLActionOpen:
            if (!_panel) [self togglePopover:nil];
            break;
        case QBURLActionSnooze:
            [self snoozeForSeconds:(val > 0 ? val : kQBSnoozeDefaultSec)];
            break;
        case QBURLActionResume:
            [self resumeFromSnooze];
            break;
        case QBURLActionSetLimit:
        case QBURLActionSetPreset:
            [self popoverDidSetThresholdDB:val];
            break;
        case QBURLActionSetMode:
            [self popoverDidSetAlwaysOn:(val != 0)];
            break;
        case QBURLActionLowerVol: {
            int newPct = -1;
            if ([_audioEngine lowerOutputVolumeByStep:0.15f newVolumePercent:&newPct]) {
                qb_autovol_note_manual_lower(&_autoVol, _audioEngine.outputVolumeScalar);
                if (newPct >= 0) _cachedOutputVolumePercent = newPct;
            }
            [self refreshAllUI];
            break;
        }
        case QBURLActionSetAvgWindow:
            _avgWindowSec = qb_clamp_avg_window_sec(val);
            [self savePreferences];
            [self refreshAllUI];
            break;
        case QBURLActionSetBarSource:
            _menuBarShowsAvg = (val != 0);
            [self savePreferences];
            [self refreshAllUI];
            break;
        case QBURLActionSetAutoVol:
            if (val == 2) [self popoverDidToggleAutoVolume];
            else [self setAutoVolumeEnabled:(val != 0)];
            break;
        default:
            break;
    }
}

@end
