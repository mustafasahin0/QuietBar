#ifndef QB_AUDIO_MATH_H
#define QB_AUDIO_MATH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Threshold & calibration bounds (dBA)
enum {
    kQBMinThresholdDB       = 35,
    kQBMaxThresholdDB       = 90,
    kQBPresetNightDB        = 55,
    kQBPresetApartmentDB    = 65,
    kQBPresetDaytimeDB      = 75,
    kQBMinCalibrationTrimDB = -25,
    kQBMaxCalibrationTrimDB = 15,
    kQBDefaultQuietStartHr  = 22,
    kQBDefaultQuietEndHr    = 8,
    kQBSnoozeDefaultSec     = 900, // 15 minutes
    kQBDismissCooldownSec   = 45,
    kQBAvgMaxBuckets        = 300, // 5 minutes at 1-second resolution
    kQBAvgWindow30s         = 30,
    kQBAvgWindow1m          = 60,
    kQBAvgWindow5m          = 300
};

static const double kQBBaseCalibrationOffsetDB   = 100.0; // 0 dBFS ~= 100 dB SPL on Apple MEMS mic at 0 dB gain
static const double kQBBuiltInSpeakerNearFieldDB = 12.0;  // ~15 cm chassis mic -> ~1 m room SPL compensation
static const double kQBMinDisplayDBA           = 25.0;
static const double kQBMaxDisplayDBA           = 110.0;
static const double kQBFastTauSec              = 0.125; // IEC 61672 Fast time weighting
static const double kQBSlowTauSec              = 1.000; // IEC 61672 Slow time weighting
static const double kQBSustainedTriggerSec     = 3.0;   // Sustained seconds above limit before alerting
static const double kQBClearHoldSec            = 3.0;   // Sustained quiet seconds before auto-clearing warning
static const double kQBClearHysteresisDB       = 4.0;   // Drop below (limit - 4 dB) to auto-clear warning

// Dynamic Auto Volume controller bounds & dynamics (Eager-Lower / Careful-Boost Leveler)
static const float  kQBAutoVolFloorScalar          = 0.05f;  // Never mute below 5% unless already lower
static const float  kQBAutoVolMaxAutoScalar        = 0.80f;  // Max automatic boost ceiling (80%)
static const float  kQBAutoVolMinDownStep          = 0.06f;  // 6% decisive minimum downward cut
static const float  kQBAutoVolMaxDownStep          = 0.22f;  // 22% maximum single downward cut on blasts
static const float  kQBAutoVolDownGainPerDB        = 0.026f; // Eager proportional scalar drop per dB excess
static const double kQBAutoVolTargetMarginDB       = 3.0;    // Aim 3 dB below limit for clean clearance
static const double kQBAutoVolAttackHoldSec        = 0.24;   // Fast attack (1 tick active / 2-tick clap guard)
static const double kQBAutoVolDownCooldownSec      = 0.35;   // Fast acoustic settling between downward cuts
static const double kQBAutoVolPostDuckBoostWaitSec = 4.0;    // Calm wait after ducking before any boost
static const float  kQBAutoVolMinUpStep            = 0.02f;  // 2% gentle minimum upward nudge
static const float  kQBAutoVolMaxUpStep            = 0.04f;  // 4% gentle maximum upward nudge
static const float  kQBAutoVolUpGainPerDB          = 0.003f; // Careful proportional boost per dB deficit
static const double kQBAutoVolBoostOffsetDB        = 9.0;    // Boost only when slowDBA <= (limit - 9 dB)
static const double kQBAutoVolBoostFastMarginDB    = 4.0;    // Fast peaks must also stay <= (limit - 4 dB)
static const double kQBAutoVolBoostHoldSec         = 3.0;    // Sustained quiet time before careful boosting
static const double kQBAutoVolUpCooldownSec        = 2.0;    // Slow settling between upward nudges
static const double kQBAutoVolResponseMinDB        = 0.7;    // Min cumulative room dB rise confirming live audio
static const double kQBAutoVolSilenceResumeDB      = 2.5;    // Fast dB rise above stall floor to resume boost
static const double kQBAutoVolManualLowerPauseSec  = 4.0;    // Brief pause if user raises during active duck
static const double kQBAutoVolManualBoostPauseSec  = 10.0;   // Respect manual volume-down longer before boost
static const float  kQBAutoVolExternalDeltaEps     = 0.012f; // Detect manual OS volume changes (>1.2%)

typedef enum {
    QBMonitorStateStandby          = 0,
    QBMonitorStatePermissionNeeded = 1,
    QBMonitorStateQuiet            = 2,
    QBMonitorStateElevated         = 3,
    QBMonitorStateWarning          = 4,
    QBMonitorStateSnoozed          = 5
} QBMonitorState;

typedef enum {
    QBUpdateStateIdle      = 0,
    QBUpdateStateChecking  = 1,
    QBUpdateStateUpToDate  = 2,
    QBUpdateStateAvailable = 3,
    QBUpdateStateOffline   = 4
} QBUpdateCheckState;

typedef enum {
    QBURLActionNone       = 0,
    QBURLActionOpen       = 1,
    QBURLActionSnooze     = 2,
    QBURLActionResume     = 3,
    QBURLActionSetLimit   = 4,
    QBURLActionSetPreset  = 5, // value = preset dB (52/62/72)
    QBURLActionSetMode       = 6, // value = 0 (auto), 1 (always on)
    QBURLActionLowerVol      = 7,
    QBURLActionSetAvgWindow  = 8, // value = 30, 60, or 300
    QBURLActionSetBarSource  = 9, // value = 0 (live), 1 (avg)
    QBURLActionSetAutoVol    = 10 // value = 0 (off), 1 (on), 2 (toggle)
} QBURLAction;

typedef enum {
    QBAutoVolActionNone  = 0,
    QBAutoVolActionLower = 1,
    QBAutoVolActionBoost = 2
} QBAutoVolAction;

// Single Direct Form II Transposed biquad section
typedef struct {
    double b0, b1, b2;
    double a1, a2;
    double z1, z2;
} QBBiquad;

// 3-section cascaded IEC 61672-1 A-weighting digital filter
typedef struct {
    QBBiquad sec[3];
    double sampleRate;
    bool initialized;
} QBAWeightFilter;

// Sustained loudness & hysteresis alert state machine
typedef struct {
    QBMonitorState state;
    bool hasReading;
    double fastDBA;
    double slowDBA;
    double aboveHoldSec;
    double belowClearSec;
    double sustainedWarningSec;
    double snoozeUntilMonotonic;
    double cooldownUntilMonotonic;
    bool warningJustTriggered;
    bool warningJustCleared;
} QBAlertTracker;

// Pure-C closed-loop bidirectional volume leveler (~80 bytes, zero heap allocations)
typedef struct {
    bool    isDucking;
    bool    isBoosting;
    bool    atFloor;
    bool    atCeiling;
    bool    silenceStalled;
    bool    hasLastSet;
    bool    hasBoostRef;
    uint8_t noResponseBoosts;
    float   maxAutoScalar;
    float   lastSetScalar;
    double  boostRefDBA;
    double  stallBaselineDBA;
    double  overHoldSec;
    double  quietHoldSec;
    double  nextLowerMonotonic;
    double  nextBoostMonotonic;
    double  manualLowerPauseUntil;
    double  manualBoostPauseUntil;
} QBAutoVolumeController;

// Timestamped 1-second energy bucket (~2.4 KB static ring buffer for 30s/1m/5m LAeq)
typedef struct {
    uint32_t monoSec;  // Whole monotonic second (0 = empty)
    float relEnergy;   // Mean linear energy: 10^((dBA - 60.0) / 10.0)
} QBAvgBucket;

typedef struct {
    QBAvgBucket buckets[kQBAvgMaxBuckets];
    uint16_t writeIdx;
    uint16_t filledCount;
    uint32_t curSec;
    double curEnergySum;
    uint16_t curSampleCount;
} QBRollingAverage;

// IEC 61672-1 A-weighting filter API
void qb_aweight_init(QBAWeightFilter *f, double sampleRate);
void qb_aweight_reset(QBAWeightFilter *f);
double qb_aweight_process_sample(QBAWeightFilter *f, double x);
double qb_aweight_process_float(QBAWeightFilter *f,
                                const float *samples,
                                size_t frameCount,
                                uint32_t channelCount,
                                uint32_t channelStride);
double qb_aweight_process_int16(QBAWeightFilter *f,
                                const int16_t *samples,
                                size_t frameCount,
                                uint32_t channelCount);
double qb_aweight_process_int32(QBAWeightFilter *f,
                                const int32_t *samples,
                                size_t frameCount,
                                uint32_t channelCount);
double qb_rms_to_dba(double meanSq, double calibrationOffsetDB);
double qb_effective_calibration_offset_db(int userTrimDB,
                                          double micInputGainDB,
                                          bool builtInSpeakerPlaying);

// Alert state machine API
void qb_tracker_init(QBAlertTracker *t);
void qb_tracker_step(QBAlertTracker *t,
                     double rawDBA,
                     double dtSec,
                     double nowMonotonic,
                     int activeLimitDB,
                     bool isMonitoring,
                     bool isPermissionDenied);
void qb_tracker_step_ex(QBAlertTracker *t,
                        double rawDBA,
                        double dtSec,
                        double nowMonotonic,
                        int activeLimitDB,
                        bool isMonitoring,
                        bool isPermissionDenied,
                        bool suppressWarning);
void qb_tracker_dismiss_warning(QBAlertTracker *t, double nowMonotonic);
void qb_tracker_snooze(QBAlertTracker *t, double nowMonotonic, double durationSec);
void qb_tracker_resume(QBAlertTracker *t);
int  qb_tracker_snooze_remaining_sec(const QBAlertTracker *t, double nowMonotonic);

// Dynamic Auto Volume controller API (zero heap allocations, zero extra timers)
void qb_autovol_init(QBAutoVolumeController *c);
void qb_autovol_reset_session(QBAutoVolumeController *c);
void qb_autovol_note_app_volume(QBAutoVolumeController *c, float actualScalar);
void qb_autovol_note_manual_lower(QBAutoVolumeController *c, float actualScalar, double nowMonotonic);
void qb_autovol_handle_external_volume(QBAutoVolumeController *c,
                                       float prevExpectedScalar,
                                       float liveScalar,
                                       double nowMonotonic);
bool qb_autovol_is_manual_paused(const QBAutoVolumeController *c, double nowMonotonic);
bool qb_autovol_suppresses_warning(const QBAutoVolumeController *c,
                                   bool canAct,
                                   double nowMonotonic);
QBAutoVolAction qb_autovol_step(QBAutoVolumeController *c,
                                double fastDBA,
                                double slowDBA,
                                double dtSec,
                                double nowMonotonic,
                                int activeLimitDB,
                                bool canAct,
                                float currentVolScalar,
                                float *outTargetScalar);

// Rolling acoustic average (LAeq) API (zero heap allocations, 2.4 KB static ring buffer)
void qb_avg_init(QBRollingAverage *avg);
void qb_avg_push(QBRollingAverage *avg, double dba, double nowMonotonic);
bool qb_avg_compute(const QBRollingAverage *avg,
                    double nowMonotonic,
                    int windowSec,
                    double *outAvgDBA,
                    int *outSampleSec);
void qb_avg_shift_db(QBRollingAverage *avg, double deltaDB);
int  qb_clamp_avg_window_sec(int sec);
void qb_format_avg_window(int windowSec, char out[8]);

// Threshold, Quiet Hours & device classification helpers
int  qb_clamp_threshold_db(int db);
int  qb_clamp_calibration_db(int trimDB);
int  qb_clamp_hour(int hour);
bool qb_is_quiet_hours(int hour, int startHour, int endHour);
int  qb_effective_threshold_db(int baseThresholdDB,
                               int nightThresholdDB,
                               bool quietHoursEnabled,
                               int nowHour,
                               int startHour,
                               int endHour,
                               bool *outIsQuietHoursActive);
int64_t qb_quiet_window_id(int year, int month, int day, int hour,
                           int startHour, int endHour);
int  qb_resolve_threshold_db(int baseThresholdDB,
                             int nightThresholdDB,
                             bool quietHoursEnabled,
                             int64_t currentWindowId,
                             int64_t overrideWindowId,
                             int overrideThresholdDB,
                             bool *outIsNightLimitActive,
                             bool *outIsNightOverridden);
int  qb_seconds_until_next_boundary(int nowHour, int nowMin, int nowSec,
                                    int startHour, int endHour);
bool qb_is_headphone_device(uint32_t transportType,
                            uint32_t dataSource,
                            const char *deviceName);

// Formatting, URL automation, update check, and single-instance lock helpers
int  qb_format_menubar_db(int roundedDB, bool hasReading, bool permNeeded, char out[8]);
bool qb_parse_url_command(const char *urlStr, QBURLAction *outAction, int *outValue);
void qb_build_lock_path(char *out, size_t cap);

// Pure-C out-of-process GitHub Releases update check (zero CFNetwork/NSURLSession in RAM)
extern const char kQBReleasesLatestURL[];
bool qb_parse_semver(const char *s, int *maj, int *min, int *pat);
bool qb_is_version_newer(const char *candidate, const char *current);
bool qb_extract_github_release_tag(const char *headers, char outTag[16]);
bool qb_fetch_latest_version_sync(char outTag[16]);

#ifdef __cplusplus
}
#endif

#endif /* QB_AUDIO_MATH_H */
