#include "QBAudioMath.h"

#include <ctype.h>
#include <fcntl.h>
#include <math.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

const char kQBReleasesLatestURL[] = "https://github.com/mustafasahin0/QuietBar/releases/latest";
static const char kQBReleaseTagPrefix[] = "https://github.com/mustafasahin0/QuietBar/releases/tag/";

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

// CoreAudio FourCC constants duplicated cleanly so QBAudioMath.c has zero framework dependencies
#define QB_TRANSPORT_BUILTIN      0x626C746Eu /* 'bltn' */
#define QB_TRANSPORT_BLUETOOTH    0x626C7565u /* 'blue' */
#define QB_TRANSPORT_BLUETOOTH_LE 0x626C6561u /* 'blea' */
#define QB_DATASOURCE_HEADPHONES  0x6864706Eu /* 'hdpn' */
#define QB_DATASOURCE_INT_SPEAKER 0x6973706Bu /* 'ispk' */

// -----------------------------------------------------------------------------
// IEC 61672-1 A-Weighting 3-Biquad Cascade
// -----------------------------------------------------------------------------

static double biquad_mag_at_omega(const QBBiquad *q, double w) {
    double cw = cos(w), sw = sin(w);
    double c2w = cos(2.0 * w), s2w = sin(2.0 * w);
    double numRe = q->b0 + q->b1 * cw + q->b2 * c2w;
    double numIm = -(q->b1 * sw + q->b2 * s2w);
    double denRe = 1.0 + q->a1 * cw + q->a2 * c2w;
    double denIm = -(q->a1 * sw + q->a2 * s2w);
    double numMag2 = numRe * numRe + numIm * numIm;
    double denMag2 = denRe * denRe + denIm * denIm;
    if (denMag2 <= 1e-30) return 1.0;
    return sqrt(numMag2 / denMag2);
}

static double prewarp_k(double freqHz, double sampleRate) {
    double maxFreq = sampleRate * 0.48;
    if (freqHz > maxFreq) freqHz = maxFreq;
    if (freqHz < 1.0) freqHz = 1.0;
    return tan(M_PI * freqHz / sampleRate);
}

void qb_aweight_init(QBAWeightFilter *f, double sampleRate) {
    if (!f) return;
    memset(f, 0, sizeof(*f));
    if (!isfinite(sampleRate) || sampleRate < 8000.0 || sampleRate > 384000.0) {
        sampleRate = 48000.0;
    }
    f->sampleRate = sampleRate;

    // IEC 61672-1 analog pole frequencies (Hz)
    const double f1 = 20.598997;
    const double f2 = 107.65265;
    const double f3 = 737.86223;
    const double f4 = 12194.217;

    double k1 = prewarp_k(f1, sampleRate);
    double k2 = prewarp_k(f2, sampleRate);
    double k3 = prewarp_k(f3, sampleRate);
    double k4 = prewarp_k(f4, sampleRate);

    // Section 0: H0(s) = s^2 / (s + w1)^2
    {
        double p = 1.0 + k1;
        double q = k1 - 1.0;
        double a0 = p * p;
        f->sec[0].b0 = 1.0 / a0;
        f->sec[0].b1 = -2.0 / a0;
        f->sec[0].b2 = 1.0 / a0;
        f->sec[0].a1 = (2.0 * p * q) / a0;
        f->sec[0].a2 = (q * q) / a0;
    }

    // Section 1: H1(s) = s^2 / ((s + w2)(s + w3))
    {
        double p2 = 1.0 + k2, q2 = k2 - 1.0;
        double p3 = 1.0 + k3, q3 = k3 - 1.0;
        double a0 = p2 * p3;
        f->sec[1].b0 = 1.0 / a0;
        f->sec[1].b1 = -2.0 / a0;
        f->sec[1].b2 = 1.0 / a0;
        f->sec[1].a1 = (p2 * q3 + q2 * p3) / a0;
        f->sec[1].a2 = (q2 * q3) / a0;
    }

    // Section 2: H2(s) = w4^2 / (s + w4)^2
    {
        double p = 1.0 + k4;
        double q = k4 - 1.0;
        double a0 = p * p;
        double k4sq = k4 * k4;
        f->sec[2].b0 = k4sq / a0;
        f->sec[2].b1 = (2.0 * k4sq) / a0;
        f->sec[2].b2 = k4sq / a0;
        f->sec[2].a1 = (2.0 * p * q) / a0;
        f->sec[2].a2 = (q * q) / a0;
    }

    // Normalize overall gain to exactly 0.0 dB (magnitude 1.0) at 1000 Hz
    double w1k = 2.0 * M_PI * 1000.0 / sampleRate;
    double gain1k = biquad_mag_at_omega(&f->sec[0], w1k)
                  * biquad_mag_at_omega(&f->sec[1], w1k)
                  * biquad_mag_at_omega(&f->sec[2], w1k);
    if (isfinite(gain1k) && gain1k > 1e-12) {
        double inv = 1.0 / gain1k;
        f->sec[2].b0 *= inv;
        f->sec[2].b1 *= inv;
        f->sec[2].b2 *= inv;
    }

    f->initialized = true;
}

void qb_aweight_reset(QBAWeightFilter *f) {
    if (!f) return;
    for (int i = 0; i < 3; i++) {
        f->sec[i].z1 = 0.0;
        f->sec[i].z2 = 0.0;
    }
}

double qb_aweight_process_sample(QBAWeightFilter *f, double x) {
    if (!f || !f->initialized) return x;
    if (!isfinite(x)) x = 0.0;
    double y = x;
    for (int i = 0; i < 3; i++) {
        QBBiquad *q = &f->sec[i];
        double out = q->b0 * y + q->z1;
        q->z1 = q->b1 * y - q->a1 * out + q->z2;
        q->z2 = q->b2 * y - q->a2 * out;
        y = out;
    }
    return y;
}

double qb_aweight_process_float(QBAWeightFilter *f,
                                const float *samples,
                                size_t frameCount,
                                uint32_t channelCount,
                                uint32_t channelStride) {
    if (!f || !samples || frameCount == 0) return 0.0;
    if (channelCount == 0) channelCount = 1;
    if (channelStride == 0) channelStride = channelCount;

    double sumSq = 0.0;
    double invCh = 1.0 / (double)channelCount;
    for (size_t i = 0; i < frameCount; i++) {
        const float *frame = samples + i * (size_t)channelStride;
        double mono = 0.0;
        for (uint32_t c = 0; c < channelCount; c++) {
            mono += (double)frame[c];
        }
        mono *= invCh;
        double w = qb_aweight_process_sample(f, mono);
        sumSq += w * w;
    }
    return sumSq;
}

double qb_aweight_process_int16(QBAWeightFilter *f,
                                const int16_t *samples,
                                size_t frameCount,
                                uint32_t channelCount) {
    if (!f || !samples || frameCount == 0) return 0.0;
    if (channelCount == 0) channelCount = 1;

    double sumSq = 0.0;
    double scale = 1.0 / (32768.0 * (double)channelCount);
    for (size_t i = 0; i < frameCount; i++) {
        const int16_t *frame = samples + i * (size_t)channelCount;
        double mono = 0.0;
        for (uint32_t c = 0; c < channelCount; c++) {
            mono += (double)frame[c];
        }
        mono *= scale;
        double w = qb_aweight_process_sample(f, mono);
        sumSq += w * w;
    }
    return sumSq;
}

double qb_aweight_process_int32(QBAWeightFilter *f,
                                const int32_t *samples,
                                size_t frameCount,
                                uint32_t channelCount) {
    if (!f || !samples || frameCount == 0) return 0.0;
    if (channelCount == 0) channelCount = 1;

    double sumSq = 0.0;
    double scale = 1.0 / (2147483648.0 * (double)channelCount);
    for (size_t i = 0; i < frameCount; i++) {
        const int32_t *frame = samples + i * (size_t)channelCount;
        double mono = 0.0;
        for (uint32_t c = 0; c < channelCount; c++) {
            mono += (double)frame[c];
        }
        mono *= scale;
        double w = qb_aweight_process_sample(f, mono);
        sumSq += w * w;
    }
    return sumSq;
}

double qb_rms_to_dba(double meanSq, double calibrationOffsetDB) {
    if (!isfinite(meanSq) || meanSq <= 1e-12) {
        return kQBMinDisplayDBA;
    }
    if (!isfinite(calibrationOffsetDB)) {
        calibrationOffsetDB = kQBBaseCalibrationOffsetDB;
    }
    double dbfs = 10.0 * log10(meanSq);
    double dba = dbfs + calibrationOffsetDB;
    if (dba < kQBMinDisplayDBA) dba = kQBMinDisplayDBA;
    if (dba > kQBMaxDisplayDBA) dba = kQBMaxDisplayDBA;
    return dba;
}

double qb_effective_calibration_offset_db(int userTrimDB,
                                          double micInputGainDB,
                                          bool builtInSpeakerPlaying) {
    double offset = kQBBaseCalibrationOffsetDB + (double)qb_clamp_calibration_db(userTrimDB);
    if (isfinite(micInputGainDB)) {
        if (micInputGainDB < -24.0) micInputGainDB = -24.0;
        if (micInputGainDB > 24.0)  micInputGainDB = 24.0;
        offset -= micInputGainDB;
    }
    if (builtInSpeakerPlaying) {
        offset -= kQBBuiltInSpeakerNearFieldDB;
    }
    return offset;
}

// -----------------------------------------------------------------------------
// Sustained Loudness Alert State Machine
// -----------------------------------------------------------------------------

void qb_tracker_init(QBAlertTracker *t) {
    if (!t) return;
    memset(t, 0, sizeof(*t));
    t->state = QBMonitorStateStandby;
    t->fastDBA = kQBMinDisplayDBA;
    t->slowDBA = kQBMinDisplayDBA;
}

void qb_tracker_step(QBAlertTracker *t,
                     double rawDBA,
                     double dtSec,
                     double nowMonotonic,
                     int activeLimitDB,
                     bool isMonitoring,
                     bool isPermissionDenied) {
    qb_tracker_step_ex(t, rawDBA, dtSec, nowMonotonic, activeLimitDB,
                       isMonitoring, isPermissionDenied, false);
}

void qb_tracker_step_ex(QBAlertTracker *t,
                        double rawDBA,
                        double dtSec,
                        double nowMonotonic,
                        int activeLimitDB,
                        bool isMonitoring,
                        bool isPermissionDenied,
                        bool suppressWarning) {
    if (!t) return;
    t->warningJustTriggered = false;
    t->warningJustCleared = false;

    if (!isfinite(dtSec) || dtSec < 0.0) dtSec = 0.0;
    if (dtSec > 2.0) dtSec = 2.0; // Guard against sleep/clock jumps

    if (isPermissionDenied) {
        if (t->state == QBMonitorStateWarning) t->warningJustCleared = true;
        t->state = QBMonitorStatePermissionNeeded;
        t->hasReading = false;
        t->aboveHoldSec = 0.0;
        t->belowClearSec = 0.0;
        t->sustainedWarningSec = 0.0;
        return;
    }

    if (!isMonitoring) {
        if (t->state == QBMonitorStateWarning) t->warningJustCleared = true;
        if (t->snoozeUntilMonotonic > 0.0 && nowMonotonic >= t->snoozeUntilMonotonic) {
            t->snoozeUntilMonotonic = 0.0;
        }
        t->state = (t->snoozeUntilMonotonic > nowMonotonic) ? QBMonitorStateSnoozed : QBMonitorStateStandby;
        t->hasReading = false;
        t->aboveHoldSec = 0.0;
        t->belowClearSec = 0.0;
        t->sustainedWarningSec = 0.0;
        return;
    }

    if (!isfinite(rawDBA)) rawDBA = kQBMinDisplayDBA;
    if (rawDBA < kQBMinDisplayDBA) rawDBA = kQBMinDisplayDBA;
    if (rawDBA > kQBMaxDisplayDBA) rawDBA = kQBMaxDisplayDBA;

    if (!t->hasReading) {
        t->fastDBA = rawDBA;
        t->slowDBA = rawDBA;
        t->hasReading = true;
    } else if (dtSec > 0.0) {
        double aFast = 1.0 - exp(-dtSec / kQBFastTauSec);
        double aSlow = 1.0 - exp(-dtSec / kQBSlowTauSec);
        t->fastDBA += aFast * (rawDBA - t->fastDBA);
        t->slowDBA += aSlow * (rawDBA - t->slowDBA);
    }

    // Check snooze expiry
    if (t->snoozeUntilMonotonic > 0.0) {
        if (nowMonotonic < t->snoozeUntilMonotonic) {
            if (t->state == QBMonitorStateWarning) t->warningJustCleared = true;
            t->state = QBMonitorStateSnoozed;
            t->aboveHoldSec = 0.0;
            t->belowClearSec = 0.0;
            t->sustainedWarningSec = 0.0;
            return;
        }
        t->snoozeUntilMonotonic = 0.0;
    }

    double limit = (double)qb_clamp_threshold_db(activeLimitDB);

    if (suppressWarning) {
        if (t->state == QBMonitorStateWarning) {
            t->warningJustCleared = true;
        }
        if (t->cooldownUntilMonotonic > 0.0 && nowMonotonic >= t->cooldownUntilMonotonic) {
            t->cooldownUntilMonotonic = 0.0;
        }
        t->aboveHoldSec = 0.0;
        t->belowClearSec = 0.0;
        t->sustainedWarningSec = 0.0;
        t->state = (t->slowDBA >= limit) ? QBMonitorStateElevated : QBMonitorStateQuiet;
        return;
    }

    if (t->state == QBMonitorStateWarning) {
        t->sustainedWarningSec += dtSec;
        if (t->slowDBA <= (limit - kQBClearHysteresisDB)) {
            t->belowClearSec += dtSec;
            if (t->belowClearSec >= kQBClearHoldSec) {
                t->state = QBMonitorStateQuiet;
                t->aboveHoldSec = 0.0;
                t->belowClearSec = 0.0;
                t->sustainedWarningSec = 0.0;
                t->warningJustCleared = true;
            }
        } else {
            t->belowClearSec = 0.0;
        }
        return;
    }

    // Post-dismiss cooldown suppresses immediate banner re-popup while still updating live dB
    if (t->cooldownUntilMonotonic > 0.0) {
        if (nowMonotonic < t->cooldownUntilMonotonic) {
            t->aboveHoldSec = 0.0;
            t->belowClearSec = 0.0;
            t->state = QBMonitorStateQuiet;
            return;
        }
        t->cooldownUntilMonotonic = 0.0;
    }

    if (t->slowDBA >= limit) {
        t->aboveHoldSec += dtSec;
        if (t->aboveHoldSec >= kQBSustainedTriggerSec) {
            t->state = QBMonitorStateWarning;
            t->sustainedWarningSec = t->aboveHoldSec;
            t->belowClearSec = 0.0;
            t->warningJustTriggered = true;
        } else {
            t->state = QBMonitorStateElevated;
        }
    } else {
        // Asymmetric decay: brief drum pauses don't erase a loud chorus, isolated clicks vanish fast
        t->aboveHoldSec -= dtSec * 0.5;
        if (t->aboveHoldSec < 0.0) t->aboveHoldSec = 0.0;
        t->state = (t->aboveHoldSec > 0.25) ? QBMonitorStateElevated : QBMonitorStateQuiet;
    }
}

void qb_tracker_dismiss_warning(QBAlertTracker *t, double nowMonotonic) {
    if (!t) return;
    if (t->state == QBMonitorStateWarning) {
        t->state = QBMonitorStateQuiet;
        t->warningJustCleared = true;
    }
    t->aboveHoldSec = 0.0;
    t->belowClearSec = 0.0;
    t->sustainedWarningSec = 0.0;
    t->cooldownUntilMonotonic = nowMonotonic + (double)kQBDismissCooldownSec;
}

void qb_tracker_snooze(QBAlertTracker *t, double nowMonotonic, double durationSec) {
    if (!t) return;
    if (durationSec < 1.0) durationSec = (double)kQBSnoozeDefaultSec;
    if (t->state == QBMonitorStateWarning) {
        t->warningJustCleared = true;
    }
    t->state = QBMonitorStateSnoozed;
    t->snoozeUntilMonotonic = nowMonotonic + durationSec;
    t->cooldownUntilMonotonic = 0.0;
    t->aboveHoldSec = 0.0;
    t->belowClearSec = 0.0;
    t->sustainedWarningSec = 0.0;
}

void qb_tracker_resume(QBAlertTracker *t) {
    if (!t) return;
    t->snoozeUntilMonotonic = 0.0;
    t->cooldownUntilMonotonic = 0.0;
    t->aboveHoldSec = 0.0;
    t->belowClearSec = 0.0;
    t->sustainedWarningSec = 0.0;
    if (t->state == QBMonitorStateSnoozed) {
        t->state = t->hasReading ? QBMonitorStateQuiet : QBMonitorStateStandby;
    }
}

int qb_tracker_snooze_remaining_sec(const QBAlertTracker *t, double nowMonotonic) {
    if (!t || t->snoozeUntilMonotonic <= nowMonotonic) return 0;
    double rem = t->snoozeUntilMonotonic - nowMonotonic;
    return (int)ceil(rem);
}

// -----------------------------------------------------------------------------
// Dynamic Auto Volume Controller (Bidirectional Auto-Leveler + Silence Guard)
// -----------------------------------------------------------------------------

static double qb_min_d(double a, double b) { return (a < b) ? a : b; }
static float  qb_clamp_f(float v, float lo, float hi) { return (v < lo) ? lo : ((v > hi) ? hi : v); }

static float qb_clamp_vol_scalar(float v) {
    if (!isfinite(v)) return 0.0f;
    return qb_clamp_f(v, 0.0f, 1.0f);
}

static float qb_effective_auto_max(const QBAutoVolumeController *c, float currentScalar) {
    float cap = kQBAutoVolMaxAutoScalar;
    if (c && c->maxAutoScalar > cap) cap = c->maxAutoScalar;
    if (currentScalar > cap) cap = currentScalar;
    if (cap > 1.0f) cap = 1.0f;
    return cap;
}

void qb_autovol_init(QBAutoVolumeController *c) {
    qb_autovol_reset_session(c);
}

void qb_autovol_reset_session(QBAutoVolumeController *c) {
    if (!c) return;
    memset(c, 0, sizeof(*c));
}

void qb_autovol_note_app_volume(QBAutoVolumeController *c, float actualScalar) {
    if (!c || !isfinite(actualScalar) || actualScalar < 0.0f) return;
    float s = qb_clamp_vol_scalar(actualScalar);
    c->lastSetScalar = s;
    c->hasLastSet = true;
    if (s <= kQBAutoVolFloorScalar + 0.005f && c->isDucking) {
        c->atFloor = true;
    }
    float cap = qb_effective_auto_max(c, 0.0f);
    if (s >= cap - 0.005f && c->isBoosting) {
        c->atCeiling = true;
        c->isBoosting = false;
    }
}

static void qb_autovol_clear_motion(QBAutoVolumeController *c, float scalar) {
    c->lastSetScalar = scalar;
    c->hasLastSet = true;
    c->isDucking = false;
    c->isBoosting = false;
    c->atFloor = false;
    c->atCeiling = false;
    c->silenceStalled = false;
    c->hasBoostRef = false;
    c->noResponseBoosts = 0;
    c->overHoldSec = 0.0;
    c->quietHoldSec = 0.0;
    c->nextLowerMonotonic = 0.0;
    c->nextBoostMonotonic = 0.0;
}

void qb_autovol_note_manual_lower(QBAutoVolumeController *c, float actualScalar, double nowMonotonic) {
    if (!c || !isfinite(actualScalar) || actualScalar < 0.0f) return;
    qb_autovol_clear_motion(c, qb_clamp_vol_scalar(actualScalar));
    c->manualLowerPauseUntil = 0.0;
    c->manualBoostPauseUntil = nowMonotonic + kQBAutoVolManualBoostPauseSec;
}

void qb_autovol_handle_external_volume(QBAutoVolumeController *c,
                                       float prevExpectedScalar,
                                       float liveScalar,
                                       double nowMonotonic) {
    if (!c || !isfinite(liveScalar) || liveScalar < 0.0f) return;
    float s = qb_clamp_vol_scalar(liveScalar);
    float prev = isfinite(prevExpectedScalar) ? qb_clamp_vol_scalar(prevExpectedScalar) : s;
    bool wasDucking = c->isDucking;

    qb_autovol_clear_motion(c, s);
    if (s > c->maxAutoScalar) c->maxAutoScalar = s;

    if (s > prev + kQBAutoVolExternalDeltaEps) {
        // User manually raised volume: only yield briefly if overriding an active duck;
        // never block Auto Volume from catching loud audio raised from normal listening!
        c->manualBoostPauseUntil = 0.0;
        if (wasDucking) {
            c->manualLowerPauseUntil = nowMonotonic + kQBAutoVolManualLowerPauseSec;
        }
    } else if (s < prev - kQBAutoVolExternalDeltaEps) {
        // User manually lowered volume: pause auto-boosting briefly so we don't immediately undo it
        c->manualLowerPauseUntil = 0.0;
        c->manualBoostPauseUntil = nowMonotonic + kQBAutoVolManualBoostPauseSec;
    }
}

bool qb_autovol_is_manual_paused(const QBAutoVolumeController *c, double nowMonotonic) {
    if (!c) return false;
    return (c->manualLowerPauseUntil > nowMonotonic || c->manualBoostPauseUntil > nowMonotonic);
}

bool qb_autovol_suppresses_warning(const QBAutoVolumeController *c,
                                   bool canAct,
                                   double nowMonotonic) {
    if (!c || !canAct) return false;
    if (c->atFloor) return false;
    if (c->manualLowerPauseUntil > nowMonotonic) return false;
    return true;
}

QBAutoVolAction qb_autovol_step(QBAutoVolumeController *c,
                                double fastDBA,
                                double slowDBA,
                                double dtSec,
                                double nowMonotonic,
                                int activeLimitDB,
                                bool canAct,
                                float currentVolScalar,
                                float *outTargetScalar) {
    if (outTargetScalar) *outTargetScalar = currentVolScalar;
    if (!c) return QBAutoVolActionNone;

    if (!isfinite(dtSec) || dtSec < 0.0) dtSec = 0.0;
    if (dtSec > 2.0) dtSec = 2.0;

    if (!canAct || !isfinite(currentVolScalar) || currentVolScalar < 0.0f) {
        qb_autovol_reset_session(c);
        return QBAutoVolActionNone;
    }
    currentVolScalar = qb_clamp_vol_scalar(currentVolScalar);
    if (outTargetScalar) *outTargetScalar = currentVolScalar;

    // 1. Detect external manual OS volume adjustments (F11 / F12 / Control Center)
    if (c->hasLastSet) {
        float diff = currentVolScalar - c->lastSetScalar;
        if (fabsf(diff) > kQBAutoVolExternalDeltaEps) {
            qb_autovol_handle_external_volume(c, c->lastSetScalar, currentVolScalar, nowMonotonic);
            return QBAutoVolActionNone;
        }
    } else {
        c->lastSetScalar = currentVolScalar;
        c->hasLastSet = true;
        c->maxAutoScalar = (currentVolScalar > kQBAutoVolMaxAutoScalar)
            ? currentVolScalar
            : kQBAutoVolMaxAutoScalar;
    }

    if (c->manualLowerPauseUntil > 0.0 && nowMonotonic >= c->manualLowerPauseUntil) {
        c->manualLowerPauseUntil = 0.0;
    }
    if (c->manualBoostPauseUntil > 0.0 && nowMonotonic >= c->manualBoostPauseUntil) {
        c->manualBoostPauseUntil = 0.0;
    }

    if (!isfinite(fastDBA)) fastDBA = kQBMinDisplayDBA;
    if (!isfinite(slowDBA)) slowDBA = kQBMinDisplayDBA;
    double limit = (double)qb_clamp_threshold_db(activeLimitDB);
    // Asymmetric detection: eager max(fast, slow) for over-limit protection; calm 1s slowDBA for raising
    double hotDBA  = (fastDBA > slowDBA) ? fastDBA : slowDBA;
    double calmDBA = slowDBA;

    // 2. Above active limit: fast, decisive downward cuts (never blocked by boost cooldown)
    if (hotDBA >= limit) {
        c->quietHoldSec = 0.0;
        c->isBoosting = false;
        c->atCeiling = false;
        c->silenceStalled = false;
        c->hasBoostRef = false;
        c->noResponseBoosts = 0;

        if (c->manualLowerPauseUntil > nowMonotonic) {
            c->overHoldSec = 0.0;
            return QBAutoVolActionNone;
        }

        // Confirm isolated claps (fast jumped while 1s slow is far below limit) across 2 ticks;
        // once room energy is already near/above target, act immediately on the first tick.
        double maxCredit = (slowDBA < limit - 6.0) ? 0.15 : dtSec;
        c->overHoldSec = qb_min_d(c->overHoldSec + qb_min_d(dtSec, maxCredit), kQBAutoVolAttackHoldSec);

        if (c->overHoldSec >= kQBAutoVolAttackHoldSec &&
            nowMonotonic >= c->nextLowerMonotonic) {
            float floorScalar = (currentVolScalar < kQBAutoVolFloorScalar) ? currentVolScalar : kQBAutoVolFloorScalar;
            if (currentVolScalar <= floorScalar + 0.005f) {
                c->atFloor = true;
                return QBAutoVolActionNone;
            }

            double excessDB = hotDBA - (limit - kQBAutoVolTargetMarginDB);
            float step = qb_clamp_f((float)(excessDB * (double)kQBAutoVolDownGainPerDB),
                                    kQBAutoVolMinDownStep, kQBAutoVolMaxDownStep);
            float target = currentVolScalar - step;
            if (target < floorScalar) target = floorScalar;

            if (currentVolScalar - target < 0.005f) {
                c->atFloor = true;
                return QBAutoVolActionNone;
            }

            c->isDucking = true;
            c->atFloor = (target <= floorScalar + 0.005f);
            c->lastSetScalar = target;
            c->nextLowerMonotonic = nowMonotonic + kQBAutoVolDownCooldownSec;
            c->nextBoostMonotonic = nowMonotonic + kQBAutoVolPostDuckBoostWaitSec;
            if (outTargetScalar) *outTargetScalar = target;
            return QBAutoVolActionLower;
        }
        return QBAutoVolActionNone;
    }

    // 3. Below active limit: keep attack primed against repeated loud beats; boost only carefully
    c->overHoldSec -= dtSec;
    if (c->overHoldSec < 0.0) c->overHoldSec = 0.0;

    double boostThreshold = limit - kQBAutoVolBoostOffsetDB;
    if (boostThreshold <= kQBMinDisplayDBA + 2.0) {
        // At minimum 35 dB limit, never boost automatically
        c->quietHoldSec = 0.0;
        c->isBoosting = false;
        if (calmDBA <= (limit - kQBClearHysteresisDB)) c->atFloor = false;
        return QBAutoVolActionNone;
    }

    if (calmDBA <= boostThreshold && fastDBA <= (limit - kQBAutoVolBoostFastMarginDB)) {
        c->atFloor = false;

        if (c->manualBoostPauseUntil > nowMonotonic) {
            c->quietHoldSec = 0.0;
            c->isBoosting = false;
            return QBAutoVolActionNone;
        }

        // Silence guard: if prior boosts produced zero acoustic rise (muted tab / dead air),
        // wait until room loudness rises noticeably before boosting again.
        if (c->silenceStalled) {
            if (fastDBA >= c->stallBaselineDBA + kQBAutoVolSilenceResumeDB ||
                calmDBA >= c->stallBaselineDBA + 1.5) {
                c->silenceStalled = false;
                c->hasBoostRef = false;
                c->noResponseBoosts = 0;
                c->quietHoldSec = 0.0;
            } else {
                if (calmDBA < c->stallBaselineDBA) {
                    c->stallBaselineDBA = calmDBA;
                }
                return QBAutoVolActionNone;
            }
        }

        float maxCap = qb_effective_auto_max(c, currentVolScalar);
        if (currentVolScalar >= maxCap - 0.005f) {
            c->atCeiling = true;
            c->isBoosting = false;
            c->quietHoldSec = 0.0;
            return QBAutoVolActionNone;
        }
        c->atCeiling = false;

        c->quietHoldSec = qb_min_d(c->quietHoldSec + qb_min_d(dtSec, 0.55), kQBAutoVolBoostHoldSec);

        if (c->quietHoldSec >= kQBAutoVolBoostHoldSec &&
            nowMonotonic >= c->nextBoostMonotonic) {
            // Check cumulative acoustic response from previous boost steps to guard against silent streams
            if (c->hasBoostRef) {
                double rise = calmDBA - c->boostRefDBA;
                if (rise >= kQBAutoVolResponseMinDB) {
                    c->noResponseBoosts = 0;
                    c->boostRefDBA = calmDBA;
                } else {
                    c->noResponseBoosts++;
                    uint8_t maxTries = (currentVolScalar < 0.35f) ? 3u : 2u;
                    if (c->noResponseBoosts >= maxTries) {
                        c->silenceStalled = true;
                        c->isBoosting = false;
                        c->stallBaselineDBA = calmDBA;
                        c->quietHoldSec = 0.0;
                        return QBAutoVolActionNone;
                    }
                }
            } else {
                c->boostRefDBA = calmDBA;
                c->hasBoostRef = true;
                c->noResponseBoosts = 0;
            }

            double deficitDB = (boostThreshold + 2.0) - calmDBA;
            float step = qb_clamp_f((float)(deficitDB * (double)kQBAutoVolUpGainPerDB),
                                    kQBAutoVolMinUpStep, kQBAutoVolMaxUpStep);
            if (c->noResponseBoosts > 0) step = kQBAutoVolMinUpStep;

            float target = currentVolScalar + step;
            if (target >= maxCap - 0.005f) {
                target = maxCap;
                c->atCeiling = true;
            }

            c->isDucking = false;
            c->isBoosting = !c->atCeiling;
            c->lastSetScalar = target;
            c->nextBoostMonotonic = nowMonotonic + kQBAutoVolUpCooldownSec;
            if (outTargetScalar) *outTargetScalar = target;
            return QBAutoVolActionBoost;
        }
    } else {
        // Comfort deadband [limit - 9 dB, limit): hold steady to prevent hunting
        c->quietHoldSec = 0.0;
        c->isBoosting = false;
        c->hasBoostRef = false;
        c->noResponseBoosts = 0;
        if (calmDBA <= (limit - kQBClearHysteresisDB)) {
            c->atFloor = false;
        }
    }

    return QBAutoVolActionNone;
}

// -----------------------------------------------------------------------------
// Rolling Acoustic Energy Average (LAeq) — Static 2.4 KB Timestamped Ring Buffer
// -----------------------------------------------------------------------------

static const double kQBAvgEnergyRefDB = 60.0;

static uint32_t qb_mono_whole_sec(double nowMonotonic) {
    if (!isfinite(nowMonotonic) || nowMonotonic < 1.0) return 1u;
    double f = floor(nowMonotonic);
    if (f > (double)UINT32_MAX) return UINT32_MAX;
    return (uint32_t)f;
}

static void qb_avg_commit_current(QBRollingAverage *avg) {
    if (!avg || avg->curSec == 0 || avg->curSampleCount == 0) return;
    double meanEnergy = avg->curEnergySum / (double)avg->curSampleCount;
    if (!isfinite(meanEnergy) || meanEnergy < 1e-10) meanEnergy = 1e-10;
    avg->buckets[avg->writeIdx].monoSec = avg->curSec;
    avg->buckets[avg->writeIdx].relEnergy = (float)meanEnergy;
    avg->writeIdx = (uint16_t)((avg->writeIdx + 1u) % (uint16_t)kQBAvgMaxBuckets);
    if (avg->filledCount < (uint16_t)kQBAvgMaxBuckets) {
        avg->filledCount++;
    }
    avg->curSec = 0;
    avg->curEnergySum = 0.0;
    avg->curSampleCount = 0;
}

void qb_avg_init(QBRollingAverage *avg) {
    if (!avg) return;
    memset(avg, 0, sizeof(*avg));
}

void qb_avg_push(QBRollingAverage *avg, double dba, double nowMonotonic) {
    if (!avg) return;
    if (!isfinite(dba)) dba = kQBMinDisplayDBA;
    if (dba < kQBMinDisplayDBA) dba = kQBMinDisplayDBA;
    if (dba > kQBMaxDisplayDBA) dba = kQBMaxDisplayDBA;

    uint32_t sec = qb_mono_whole_sec(nowMonotonic);
    double relE = pow(10.0, (dba - kQBAvgEnergyRefDB) / 10.0);

    if (avg->curSec == 0) {
        avg->curSec = sec;
        avg->curEnergySum = relE;
        avg->curSampleCount = 1;
        return;
    }

    if (sec == avg->curSec) {
        avg->curEnergySum += relE;
        if (avg->curSampleCount < UINT16_MAX) {
            avg->curSampleCount++;
        }
        return;
    }

    if (sec < avg->curSec) {
        // Defensive guard against non-monotonic test clock
        qb_avg_init(avg);
        avg->curSec = sec;
        avg->curEnergySum = relE;
        avg->curSampleCount = 1;
        return;
    }

    qb_avg_commit_current(avg);
    avg->curSec = sec;
    avg->curEnergySum = relE;
    avg->curSampleCount = 1;
}

bool qb_avg_compute(const QBRollingAverage *avg,
                    double nowMonotonic,
                    int windowSec,
                    double *outAvgDBA,
                    int *outSampleSec) {
    if (outAvgDBA) *outAvgDBA = kQBMinDisplayDBA;
    if (outSampleSec) *outSampleSec = 0;
    if (!avg) return false;

    int win = qb_clamp_avg_window_sec(windowSec);
    uint32_t nowSec = qb_mono_whole_sec(nowMonotonic);

    double energySum = 0.0;
    int validCount = 0;

    for (uint16_t i = 0; i < avg->filledCount; i++) {
        uint32_t bSec = avg->buckets[i].monoSec;
        if (bSec == 0 || bSec > nowSec) continue;
        if ((nowSec - bSec) < (uint32_t)win) {
            energySum += (double)avg->buckets[i].relEnergy;
            validCount++;
        }
    }

    if (avg->curSec > 0 && avg->curSampleCount > 0 && avg->curSec <= nowSec &&
        (nowSec - avg->curSec) < (uint32_t)win) {
        energySum += avg->curEnergySum / (double)avg->curSampleCount;
        validCount++;
    }

    if (validCount == 0 || !isfinite(energySum) || energySum <= 0.0) {
        return false;
    }

    double meanE = energySum / (double)validCount;
    double dba = kQBAvgEnergyRefDB + 10.0 * log10(meanE);
    if (!isfinite(dba) || dba < kQBMinDisplayDBA) dba = kQBMinDisplayDBA;
    if (dba > kQBMaxDisplayDBA) dba = kQBMaxDisplayDBA;

    if (outAvgDBA) *outAvgDBA = dba;
    if (outSampleSec) *outSampleSec = validCount;
    return true;
}

void qb_avg_shift_db(QBRollingAverage *avg, double deltaDB) {
    if (!avg || !isfinite(deltaDB) || fabs(deltaDB) < 1e-6) return;
    double mult = pow(10.0, deltaDB / 10.0);
    if (!isfinite(mult) || mult <= 0.0) return;

    for (uint16_t i = 0; i < avg->filledCount; i++) {
        if (avg->buckets[i].monoSec > 0) {
            double scaled = (double)avg->buckets[i].relEnergy * mult;
            if (scaled < 1e-10) scaled = 1e-10;
            if (scaled > 1e10) scaled = 1e10;
            avg->buckets[i].relEnergy = (float)scaled;
        }
    }
    if (avg->curSampleCount > 0) {
        avg->curEnergySum *= mult;
    }
}

int qb_clamp_avg_window_sec(int sec) {
    if (sec <= kQBAvgWindow30s) return kQBAvgWindow30s;
    if (sec <= kQBAvgWindow1m)  return kQBAvgWindow1m;
    return kQBAvgWindow5m;
}

void qb_format_avg_window(int windowSec, char out[8]) {
    if (!out) return;
    int win = qb_clamp_avg_window_sec(windowSec);
    if (win == kQBAvgWindow30s) {
        strlcpy(out, "30s", 8);
    } else if (win == kQBAvgWindow1m) {
        strlcpy(out, "1m", 8);
    } else {
        strlcpy(out, "5m", 8);
    }
}

// -----------------------------------------------------------------------------
// Thresholds, Night Quiet Hours & Device Classification
// -----------------------------------------------------------------------------

int qb_clamp_threshold_db(int db) {
    if (db < kQBMinThresholdDB) return kQBMinThresholdDB;
    if (db > kQBMaxThresholdDB) return kQBMaxThresholdDB;
    return db;
}

int qb_clamp_calibration_db(int trimDB) {
    if (trimDB < kQBMinCalibrationTrimDB) return kQBMinCalibrationTrimDB;
    if (trimDB > kQBMaxCalibrationTrimDB) return kQBMaxCalibrationTrimDB;
    return trimDB;
}

int qb_clamp_hour(int hour) {
    int h = hour % 24;
    if (h < 0) h += 24;
    return h;
}

bool qb_is_quiet_hours(int hour, int startHour, int endHour) {
    int h = qb_clamp_hour(hour);
    int s = qb_clamp_hour(startHour);
    int e = qb_clamp_hour(endHour);
    if (s == e) return false;
    if (s < e) {
        return (h >= s && h < e);
    }
    // Overnight wraparound (e.g. 22:00 - 08:00)
    return (h >= s || h < e);
}

int qb_effective_threshold_db(int baseThresholdDB,
                               int nightThresholdDB,
                               bool quietHoursEnabled,
                               int nowHour,
                               int startHour,
                               int endHour,
                               bool *outIsQuietHoursActive) {
    int base = qb_clamp_threshold_db(baseThresholdDB);
    int night = qb_clamp_threshold_db(nightThresholdDB);
    bool active = quietHoursEnabled && qb_is_quiet_hours(nowHour, startHour, endHour);
    if (outIsQuietHoursActive) *outIsQuietHoursActive = active;
    if (active) {
        // Never make Night Quiet Hours *louder* than user's manually lowered base limit
        return (night < base) ? night : base;
    }
    return base;
}

static int64_t qb_days_from_civil(int y, int m, int d) {
    if (m < 1) m = 1;
    if (m > 12) m = 12;
    if (d < 1) d = 1;
    if (d > 31) d = 31;
    y -= (m <= 2) ? 1 : 0;
    int64_t era = (y >= 0 ? y : y - 399) / 400;
    int64_t yoe = (int64_t)y - era * 400;
    int64_t mp  = (int64_t)m + (m > 2 ? -3 : 9);
    int64_t doy = (153 * mp + 2) / 5 + (int64_t)d - 1;
    int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}

int64_t qb_quiet_window_id(int year, int month, int day, int hour,
                           int startHour, int endHour) {
    int h = qb_clamp_hour(hour);
    int s = qb_clamp_hour(startHour);
    int e = qb_clamp_hour(endHour);
    if (!qb_is_quiet_hours(h, s, e)) return 0;

    int64_t daySerial = qb_days_from_civil(year, month, day);
    if (s > e && h < e) {
        // Morning half of an overnight window belongs to the evening it started
        daySerial -= 1;
    }
    int64_t packedDay = daySerial + 100000;
    if (packedDay < 1) packedDay = 1;
    if (packedDay > 0x001FFFFFFFFFFFFFLL) packedDay = 0x001FFFFFFFFFFFFFLL;
    return (packedDay << 10) | ((int64_t)s << 5) | (int64_t)e;
}

int qb_resolve_threshold_db(int baseThresholdDB,
                            int nightThresholdDB,
                            bool quietHoursEnabled,
                            int64_t currentWindowId,
                            int64_t overrideWindowId,
                            int overrideThresholdDB,
                            bool *outIsNightLimitActive,
                            bool *outIsNightOverridden) {
    int base  = qb_clamp_threshold_db(baseThresholdDB);
    int night = qb_clamp_threshold_db(nightThresholdDB);
    bool inWindow = quietHoursEnabled && (currentWindowId > 0);

    if (!inWindow) {
        if (outIsNightLimitActive) *outIsNightLimitActive = false;
        if (outIsNightOverridden)  *outIsNightOverridden  = false;
        return base;
    }

    int normalNightEff = (night < base) ? night : base;
    if (overrideWindowId > 0 && overrideWindowId == currentWindowId) {
        int ov = qb_clamp_threshold_db(overrideThresholdDB);
        if (ov > normalNightEff) {
            if (outIsNightLimitActive) *outIsNightLimitActive = false;
            if (outIsNightOverridden)  *outIsNightOverridden  = true;
            return ov;
        }
        if (outIsNightLimitActive) *outIsNightLimitActive = true;
        if (outIsNightOverridden)  *outIsNightOverridden  = false;
        return ov;
    }

    if (outIsNightLimitActive) *outIsNightLimitActive = true;
    if (outIsNightOverridden)  *outIsNightOverridden  = false;
    return normalNightEff;
}

int qb_seconds_until_next_boundary(int nowHour, int nowMin, int nowSec,
                                   int startHour, int endHour) {
    int s = qb_clamp_hour(startHour);
    int e = qb_clamp_hour(endHour);
    if (s == e) return 3600;

    int nowTotal = qb_clamp_hour(nowHour) * 3600 + nowMin * 60 + nowSec;
    int sTotal = s * 3600;
    int eTotal = e * 3600;

    int dStart = sTotal - nowTotal;
    if (dStart <= 0) dStart += 86400;
    int dEnd = eTotal - nowTotal;
    if (dEnd <= 0) dEnd += 86400;

    return (dStart < dEnd) ? dStart : dEnd;
}

static bool str_contains_ci(const char *haystack, const char *needle) {
    if (!haystack || !needle || !needle[0]) return false;
    size_t nLen = strlen(needle);
    for (const char *p = haystack; *p; p++) {
        size_t i = 0;
        while (i < nLen && p[i] &&
               tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == nLen) return true;
    }
    return false;
}

bool qb_is_headphone_device(uint32_t transportType,
                            uint32_t dataSource,
                            const char *deviceName) {
    // Wired 3.5mm headphones on built-in audio jack
    if (transportType == QB_TRANSPORT_BUILTIN) {
        if (dataSource == QB_DATASOURCE_HEADPHONES) return true;
        if (dataSource == QB_DATASOURCE_INT_SPEAKER) return false;
    }

    if (!deviceName || !deviceName[0]) return false;

    // Explicit speaker terms override ambiguous names
    if (str_contains_ci(deviceName, "speaker") ||
        str_contains_ci(deviceName, "soundbar") ||
        str_contains_ci(deviceName, "homepod") ||
        str_contains_ci(deviceName, "sonos")) {
        return false;
    }

    // Explicit headphone / earbud names (works across Built-in, USB-C, and Bluetooth)
    static const char *const kHeadphoneKeywords[] = {
        "airpods", "headphone", "headset", "earpods", "earbud", "buds",
        "beats", "qc35", "qc45", "quietcomfort", "wh-1000", "wf-1000",
        "momentum", "bose nc", "studio3", "solo3", "solo4", "shokz",
        "jabra", "ath-m", "hd 6", "hd 5", "dt 770", "dt 990"
    };
    for (size_t i = 0; i < sizeof(kHeadphoneKeywords) / sizeof(kHeadphoneKeywords[0]); i++) {
        if (str_contains_ci(deviceName, kHeadphoneKeywords[i])) {
            return true;
        }
    }

    (void)QB_TRANSPORT_BLUETOOTH;
    (void)QB_TRANSPORT_BLUETOOTH_LE;
    return false;
}

// -----------------------------------------------------------------------------
// Formatting, URL Commands & Lock Path
// -----------------------------------------------------------------------------

int qb_format_menubar_db(int roundedDB, bool hasReading, bool permNeeded, char out[8]) {
    if (!out) return 0;
    if (permNeeded) {
        memcpy(out, "mic?", 5);
        return 4;
    }
    if (!hasReading) {
        memcpy(out, "-- dB", 6);
        return 5;
    }
    if (roundedDB < 0) roundedDB = 0;
    if (roundedDB > 120) roundedDB = 120;
    return snprintf(out, 8, "%d dB", roundedDB);
}

static int hex_nibble(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
    return -1;
}

static bool percent_decode_strict(const char *src, size_t srcLen, char *dst, size_t dstCap) {
    if (!src || !dst || dstCap == 0) return false;
    size_t outLen = 0;
    for (size_t i = 0; i < srcLen; i++) {
        unsigned char ch = (unsigned char)src[i];
        if (ch == '%') {
            if (i + 2 >= srcLen) return false;
            int hi = hex_nibble(src[i + 1]);
            int lo = hex_nibble(src[i + 2]);
            if (hi < 0 || lo < 0) return false;
            ch = (unsigned char)((hi << 4) | lo);
            i += 2;
        }
        if (ch < 0x20 || ch >= 0x7F) return false;
        if (outLen + 1 >= dstCap) return false;
        dst[outLen++] = (char)ch;
    }
    dst[outLen] = '\0';
    return true;
}

static bool parse_strict_int(const char *s, int minVal, int maxVal, int *outVal) {
    if (!s || !s[0] || !outVal) return false;
    char *end = NULL;
    long v = strtol(s, &end, 10);
    if (end == s || *end != '\0' || v < minVal || v > maxVal) return false;
    *outVal = (int)v;
    return true;
}

bool qb_parse_url_command(const char *urlStr, QBURLAction *outAction, int *outValue) {
    if (outAction) *outAction = QBURLActionNone;
    if (outValue) *outValue = 0;
    if (!urlStr) return false;

    while (*urlStr && isspace((unsigned char)*urlStr)) urlStr++;
    if (strncasecmp(urlStr, "quietbar://", 11) != 0) return false;

    const char *rest = urlStr + 11;
    while (*rest == '/') rest++;
    if (*rest == '\0') return false;

    const char *limit = rest + strlen(rest);
    const char *hash = strchr(rest, '#');
    if (hash && hash < limit) limit = hash;
    const char *qmark = strchr(rest, '?');
    if (qmark && qmark < limit) limit = qmark;
    while (limit > rest && (isspace((unsigned char)limit[-1]) || limit[-1] == '/')) limit--;
    if (limit == rest) return false;

    const char *slash = memchr(rest, '/', (size_t)(limit - rest));
    const char *cmdEnd = slash ? slash : limit;
    const char *argStart = slash ? (slash + 1) : NULL;
    size_t argLen = slash ? (size_t)(limit - argStart) : 0;

    char cmd[32];
    if (!percent_decode_strict(rest, (size_t)(cmdEnd - rest), cmd, sizeof(cmd))) return false;

    char arg[32];
    arg[0] = '\0';
    if (argLen > 0) {
        if (!percent_decode_strict(argStart, argLen, arg, sizeof(arg))) return false;
    }

    if (strcasecmp(cmd, "open") == 0) {
        if (argLen > 0) return false;
        if (outAction) *outAction = QBURLActionOpen;
        return true;
    }
    if (strcasecmp(cmd, "resume") == 0) {
        if (argLen > 0) return false;
        if (outAction) *outAction = QBURLActionResume;
        return true;
    }
    if (strcasecmp(cmd, "lower") == 0) {
        if (argLen > 0) return false;
        if (outAction) *outAction = QBURLActionLowerVol;
        return true;
    }
    if (strcasecmp(cmd, "snooze") == 0) {
        int secs = kQBSnoozeDefaultSec;
        if (argLen > 0) {
            // Accept minutes ("15", "15m", "30m") bounded 1..240 minutes
            size_t len = strlen(arg);
            if (len > 0 && (arg[len - 1] == 'm' || arg[len - 1] == 'M')) {
                arg[len - 1] = '\0';
            }
            int mins = 0;
            if (!parse_strict_int(arg, 1, 240, &mins)) return false;
            secs = mins * 60;
        }
        if (outAction) *outAction = QBURLActionSnooze;
        if (outValue) *outValue = secs;
        return true;
    }
    if (strcasecmp(cmd, "limit") == 0) {
        int db = 0;
        if (!parse_strict_int(arg, kQBMinThresholdDB, kQBMaxThresholdDB, &db)) return false;
        if (outAction) *outAction = QBURLActionSetLimit;
        if (outValue) *outValue = db;
        return true;
    }
    if (strcasecmp(cmd, "preset") == 0) {
        int db = 0;
        if (strcasecmp(arg, "night") == 0) db = kQBPresetNightDB;
        else if (strcasecmp(arg, "apt") == 0 || strcasecmp(arg, "apartment") == 0) db = kQBPresetApartmentDB;
        else if (strcasecmp(arg, "day") == 0 || strcasecmp(arg, "daytime") == 0) db = kQBPresetDaytimeDB;
        else return false;
        if (outAction) *outAction = QBURLActionSetPreset;
        if (outValue) *outValue = db;
        return true;
    }
    if (strcasecmp(cmd, "mode") == 0) {
        int mode = -1;
        if (strcasecmp(arg, "auto") == 0) mode = 0;
        else if (strcasecmp(arg, "always") == 0) mode = 1;
        else return false;
        if (outAction) *outAction = QBURLActionSetMode;
        if (outValue) *outValue = mode;
        return true;
    }
    if (strcasecmp(cmd, "avg") == 0) {
        int win = 0;
        if (strcasecmp(arg, "30s") == 0 || strcmp(arg, "30") == 0) win = kQBAvgWindow30s;
        else if (strcasecmp(arg, "1m") == 0 || strcmp(arg, "60") == 0) win = kQBAvgWindow1m;
        else if (strcasecmp(arg, "5m") == 0 || strcmp(arg, "300") == 0) win = kQBAvgWindow5m;
        else return false;
        if (outAction) *outAction = QBURLActionSetAvgWindow;
        if (outValue) *outValue = win;
        return true;
    }
    if (strcasecmp(cmd, "bar") == 0) {
        int src = -1;
        if (strcasecmp(arg, "live") == 0) src = 0;
        else if (strcasecmp(arg, "avg") == 0) src = 1;
        else return false;
        if (outAction) *outAction = QBURLActionSetBarSource;
        if (outValue) *outValue = src;
        return true;
    }
    if (strcasecmp(cmd, "autovol") == 0) {
        int mode = -1;
        if (strcasecmp(arg, "off") == 0) mode = 0;
        else if (strcasecmp(arg, "on") == 0) mode = 1;
        else if (strcasecmp(arg, "toggle") == 0) mode = 2;
        else return false;
        if (outAction) *outAction = QBURLActionSetAutoVol;
        if (outValue) *outValue = mode;
        return true;
    }

    return false;
}

void qb_build_lock_path(char *out, size_t cap) {
    if (!out || cap == 0) return;
    char tmpDir[256];
    size_t n = confstr(_CS_DARWIN_USER_TEMP_DIR, tmpDir, sizeof(tmpDir));
    if (n > 0 && n < sizeof(tmpDir)) {
        size_t len = strlen(tmpDir);
        while (len > 1 && tmpDir[len - 1] == '/') tmpDir[--len] = '\0';
        snprintf(out, cap, "%s/quietbar.lock", tmpDir);
    } else {
        snprintf(out, cap, "/tmp/quietbar-%u.lock", (unsigned)getuid());
    }
}

// -----------------------------------------------------------------------------
// Pure-C Out-of-Process Update Check (zero CFNetwork / NSURLSession in RAM)
// -----------------------------------------------------------------------------

bool qb_parse_semver(const char *s, int *maj, int *min, int *pat) {
    if (!s || !maj || !min || !pat) return false;
    if (*s == 'v' || *s == 'V') s++;
    char *e1 = NULL, *e2 = NULL, *e3 = NULL;
    long a = strtol(s, &e1, 10);
    if (e1 == s || *e1 != '.' || a < 0 || a > 999) return false;
    long b = strtol(e1 + 1, &e2, 10);
    if (e2 == e1 + 1 || b < 0 || b > 999) return false;
    long c = 0;
    if (*e2 == '.') {
        c = strtol(e2 + 1, &e3, 10);
        if (e3 == e2 + 1 || (*e3 != '\0' && *e3 != '\r' && *e3 != '\n') || c < 0 || c > 999) return false;
    } else if (*e2 != '\0' && *e2 != '\r' && *e2 != '\n') {
        return false;
    }
    *maj = (int)a;
    *min = (int)b;
    *pat = (int)c;
    return true;
}

bool qb_is_version_newer(const char *candidate, const char *current) {
    int c1 = 0, c2 = 0, c3 = 0, r1 = 0, r2 = 0, r3 = 0;
    if (!qb_parse_semver(candidate, &c1, &c2, &c3) || !qb_parse_semver(current, &r1, &r2, &r3)) {
        return false;
    }
    if (c1 != r1) return c1 > r1;
    if (c2 != r2) return c2 > r2;
    return c3 > r3;
}

bool qb_extract_github_release_tag(const char *headers, char outTag[16]) {
    if (!headers || !outTag) return false;
    const size_t prefixLen = sizeof(kQBReleaseTagPrefix) - 1;
    const char *p = headers;
    while (*p) {
        const char *lineEnd = strchr(p, '\n');
        size_t lineLen = lineEnd ? (size_t)(lineEnd - p) : strlen(p);
        if (lineLen > 9 && strncasecmp(p, "location:", 9) == 0) {
            const char *v = p + 9;
            const char *limit = p + lineLen;
            while (v < limit && (*v == ' ' || *v == '\t')) v++;
            if ((size_t)(limit - v) > prefixLen && strncmp(v, kQBReleaseTagPrefix, prefixLen) == 0) {
                const char *tagStart = v + prefixLen;
                size_t tagLen = 0;
                while (tagStart + tagLen < limit) {
                    char ch = tagStart[tagLen];
                    if (ch == '\r' || ch == '\n' || ch == ' ' || ch == '?' || ch == '#' || ch == '/') break;
                    tagLen++;
                }
                if (tagLen > 0 && tagLen < 16) {
                    char tmp[16];
                    memcpy(tmp, tagStart, tagLen);
                    tmp[tagLen] = '\0';
                    int a = 0, b = 0, c = 0;
                    if (qb_parse_semver(tmp, &a, &b, &c)) {
                        snprintf(outTag, 16, "v%d.%d.%d", a, b, c);
                        return true;
                    }
                }
            }
        }
        if (!lineEnd) break;
        p = lineEnd + 1;
    }
    return false;
}

bool qb_fetch_latest_version_sync(char outTag[16]) {
    if (!outTag) return false;
    int fds[2];
    if (pipe(fds) != 0) return false;

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&actions, fds[0]);
    posix_spawn_file_actions_addclose(&actions, fds[1]);

    char *const argv[] = {
        (char *)"curl",
        (char *)"--proto", (char *)"=https",
        (char *)"--max-redirs", (char *)"0",
        (char *)"--connect-timeout", (char *)"4",
        (char *)"--max-time", (char *)"6",
        (char *)"-sI",
        (char *)kQBReleasesLatestURL,
        NULL
    };

    pid_t pid = 0;
    int rc = posix_spawn(&pid, "/usr/bin/curl", &actions, NULL, argv, NULL);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[1]);

    if (rc != 0) {
        close(fds[0]);
        return false;
    }

    char buf[2048];
    size_t total = 0;
    while (total < sizeof(buf) - 1) {
        ssize_t n = read(fds[0], buf + total, sizeof(buf) - 1 - total);
        if (n <= 0) break;
        total += (size_t)n;
    }
    buf[total] = '\0';
    close(fds[0]);

    int status = 0;
    waitpid(pid, &status, 0);
    return qb_extract_github_release_tag(buf, outTag);
}
