#include "../src/QBAudioMath.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static int gFailures = 0;

#define EXPECT_EQ_INT(expr, expected) do { \
    int _got = (expr); \
    int _exp = (expected); \
    if (_got != _exp) { \
        fprintf(stderr, "FAIL %s:%d: %s -> got %d, expected %d\n", __FILE__, __LINE__, #expr, _got, _exp); \
        gFailures++; \
    } \
} while (0)

#define EXPECT_NEAR(expr, expected, tol) do { \
    double _got = (expr); \
    double _exp = (expected); \
    if (!isfinite(_got) || fabs(_got - _exp) > (tol)) { \
        fprintf(stderr, "FAIL %s:%d: %s -> got %.3f, expected %.3f (±%.3f)\n", \
                __FILE__, __LINE__, #expr, _got, _exp, (double)(tol)); \
        gFailures++; \
    } \
} while (0)

#define EXPECT_EQ_STR(got, expected) do { \
    if (strcmp((got), (expected)) != 0) { \
        fprintf(stderr, "FAIL %s:%d: got \"%s\", expected \"%s\"\n", __FILE__, __LINE__, (got), (expected)); \
        gFailures++; \
    } \
} while (0)

#define EXPECT_TRUE(expr) do { \
    if (!(expr)) { \
        fprintf(stderr, "FAIL %s:%d: expected true: %s\n", __FILE__, __LINE__, #expr); \
        gFailures++; \
    } \
} while (0)

#define EXPECT_FALSE(expr) do { \
    if ((expr)) { \
        fprintf(stderr, "FAIL %s:%d: expected false: %s\n", __FILE__, __LINE__, #expr); \
        gFailures++; \
    } \
} while (0)

static double measure_aweight_gain_db(double freqHz, double sampleRate) {
    QBAWeightFilter f;
    qb_aweight_init(&f, sampleRate);

    // Warm up filter to eliminate startup transient (0.25s)
    size_t warmup = (size_t)(sampleRate * 0.25);
    size_t measure = (size_t)(sampleRate * 0.25);
    double w = 2.0 * M_PI * freqHz / sampleRate;
    for (size_t i = 0; i < warmup; i++) {
        (void)qb_aweight_process_sample(&f, sin(w * (double)i));
    }

    double inSq = 0.0, outSq = 0.0;
    for (size_t i = warmup; i < warmup + measure; i++) {
        double x = sin(w * (double)i);
        double y = qb_aweight_process_sample(&f, x);
        inSq += x * x;
        outSq += y * y;
    }
    return 10.0 * log10(outSq / inSq);
}

static void test_aweighting_iec61672(void) {
    const double rates[2] = { 48000.0, 44100.0 };
    for (int r = 0; r < 2; r++) {
        double sr = rates[r];
        // Reference IEC 61672-1 Class 1 A-weighting response
        EXPECT_NEAR(measure_aweight_gain_db(1000.0, sr),   0.0, 0.15);
        EXPECT_NEAR(measure_aweight_gain_db(500.0,  sr),  -3.2, 0.35);
        EXPECT_NEAR(measure_aweight_gain_db(250.0,  sr),  -8.6, 0.45);
        EXPECT_NEAR(measure_aweight_gain_db(100.0,  sr), -19.1, 0.65);
        EXPECT_NEAR(measure_aweight_gain_db(4000.0, sr),  +1.0, 0.45);
        EXPECT_NEAR(measure_aweight_gain_db(8000.0, sr),  -1.1, 0.85);
    }

    // Verify float, int16, int32 batch helpers at 1 kHz produce consistent RMS
    QBAWeightFilter ff, f16, f32;
    qb_aweight_init(&ff, 48000.0);
    qb_aweight_init(&f16, 48000.0);
    qb_aweight_init(&f32, 48000.0);

    enum { N = 4800 };
    float *bufF = (float *)malloc(sizeof(float) * N * 2);
    int16_t *buf16 = (int16_t *)malloc(sizeof(int16_t) * N);
    int32_t *buf32 = (int32_t *)malloc(sizeof(int32_t) * N);
    for (int i = 0; i < N; i++) {
        double s = 0.5 * sin(2.0 * M_PI * 1000.0 * (double)i / 48000.0);
        bufF[i * 2] = (float)s;
        bufF[i * 2 + 1] = (float)s;
        buf16[i] = (int16_t)llround(s * 32767.0);
        buf32[i] = (int32_t)llround(s * 2147483647.0);
    }
    double msF  = qb_aweight_process_float(&ff, bufF, N, 2, 2) / (double)N;
    double ms16 = qb_aweight_process_int16(&f16, buf16, N, 1) / (double)N;
    double ms32 = qb_aweight_process_int32(&f32, buf32, N, 1) / (double)N;
    // Expected mean-square of 0.5 * sin(wt) is 0.125
    EXPECT_NEAR(msF,  0.125, 0.01);
    EXPECT_NEAR(ms16, 0.125, 0.01);
    EXPECT_NEAR(ms32, 0.125, 0.01);

    // NaN/Inf resilience
    double yNan = qb_aweight_process_sample(&ff, NAN);
    EXPECT_TRUE(isfinite(yNan));

    free(bufF);
    free(buf16);
    free(buf32);
}

static void test_dba_conversion_and_clamps(void) {
    EXPECT_NEAR(qb_rms_to_dba(0.0, 100.0), kQBMinDisplayDBA, 0.01);
    EXPECT_NEAR(qb_rms_to_dba(-1.0, 100.0), kQBMinDisplayDBA, 0.01);
    EXPECT_NEAR(qb_rms_to_dba(NAN, 100.0), kQBMinDisplayDBA, 0.01);
    EXPECT_NEAR(qb_rms_to_dba(1.0, 100.0), 100.0, 0.01);
    EXPECT_NEAR(qb_rms_to_dba(0.0001, 100.0), 60.0, 0.01); // -40 dBFS + 100 = 60 dBA
    EXPECT_NEAR(qb_rms_to_dba(0.0001, 94.0),  54.0, 0.01); // -6 dB trim
    EXPECT_NEAR(qb_rms_to_dba(100.0, 100.0), kQBMaxDisplayDBA, 0.01);

    EXPECT_EQ_INT(qb_clamp_threshold_db(20), kQBMinThresholdDB);
    EXPECT_EQ_INT(qb_clamp_threshold_db(65), 65);
    EXPECT_EQ_INT(qb_clamp_threshold_db(99), kQBMaxThresholdDB);
    EXPECT_EQ_INT(qb_clamp_calibration_db(-30), kQBMinCalibrationTrimDB);
    EXPECT_EQ_INT(qb_clamp_calibration_db(25), kQBMaxCalibrationTrimDB);
    EXPECT_EQ_INT(qb_clamp_hour(-1), 23);
    EXPECT_EQ_INT(qb_clamp_hour(25), 1);

    // Near-field MacBook speaker room compensation (-12 dB) + mic gain compensation
    EXPECT_NEAR(qb_effective_calibration_offset_db(0, 0.0, false),  100.0, 0.01);
    EXPECT_NEAR(qb_effective_calibration_offset_db(0, 0.0, true),    88.0, 0.01);
    EXPECT_NEAR(qb_effective_calibration_offset_db(-5, 6.0, true),   77.0, 0.01);
    EXPECT_NEAR(qb_effective_calibration_offset_db(4, -6.0, false), 110.0, 0.01);
}

static void test_alert_state_machine(void) {
    QBAlertTracker t;
    qb_tracker_init(&t);
    double now = 100.0;

    // Permission denied state
    qb_tracker_step(&t, 70.0, 0.25, now, 60, false, true);
    EXPECT_EQ_INT(t.state, QBMonitorStatePermissionNeeded);

    // Standby state
    now += 0.25;
    qb_tracker_step(&t, 70.0, 0.25, now, 60, false, false);
    EXPECT_EQ_INT(t.state, QBMonitorStateStandby);
    EXPECT_FALSE(t.hasReading);

    // Quiet baseline (45 dB)
    for (int i = 0; i < 8; i++) {
        now += 0.25;
        qb_tracker_step(&t, 45.0, 0.25, now, 60, true, false);
    }
    EXPECT_EQ_INT(t.state, QBMonitorStateQuiet);
    EXPECT_TRUE(t.hasReading);
    EXPECT_NEAR(t.slowDBA, 45.0, 0.5);

    // Brief spike (72 dB for 1.0s) must NOT trigger Warning
    for (int i = 0; i < 4; i++) {
        now += 0.25;
        qb_tracker_step(&t, 72.0, 0.25, now, 60, true, false);
        EXPECT_FALSE(t.warningJustTriggered);
        EXPECT_TRUE(t.state != QBMonitorStateWarning);
    }

    // Drop back to quiet -> decays cleanly to Quiet
    for (int i = 0; i < 16; i++) {
        now += 0.25;
        qb_tracker_step(&t, 45.0, 0.25, now, 60, true, false);
    }
    EXPECT_EQ_INT(t.state, QBMonitorStateQuiet);

    // Sustained loudness (74 dB over 60 dB limit) triggers Warning after ~3s above limit
    bool triggered = false;
    for (int i = 0; i < 24; i++) { // 6 seconds max
        now += 0.25;
        qb_tracker_step(&t, 74.0, 0.25, now, 60, true, false);
        if (t.warningJustTriggered) {
            triggered = true;
            break;
        }
    }
    EXPECT_TRUE(triggered);
    EXPECT_EQ_INT(t.state, QBMonitorStateWarning);

    // Hysteresis test: 58 dB is only 2 dB below 60 dB (needs <= 56 dB) -> must remain Warning
    for (int i = 0; i < 20; i++) {
        now += 0.25;
        qb_tracker_step(&t, 58.0, 0.25, now, 60, true, false);
    }
    EXPECT_EQ_INT(t.state, QBMonitorStateWarning);

    // Dropping to 48 dB (well below 56 dB) auto-clears Warning after 3s
    bool cleared = false;
    for (int i = 0; i < 24; i++) {
        now += 0.25;
        qb_tracker_step(&t, 48.0, 0.25, now, 60, true, false);
        if (t.warningJustCleared) {
            cleared = true;
            break;
        }
    }
    EXPECT_TRUE(cleared);
    EXPECT_EQ_INT(t.state, QBMonitorStateQuiet);

    // Re-trigger and test Dismiss Cooldown (45s)
    for (int i = 0; i < 24 && t.state != QBMonitorStateWarning; i++) {
        now += 0.25;
        qb_tracker_step(&t, 76.0, 0.25, now, 60, true, false);
    }
    EXPECT_EQ_INT(t.state, QBMonitorStateWarning);

    qb_tracker_dismiss_warning(&t, now);
    EXPECT_EQ_INT(t.state, QBMonitorStateQuiet);

    // During 45s cooldown, sustained 78 dB does NOT re-trigger
    for (int i = 0; i < 40; i++) { // 10 seconds inside cooldown
        now += 0.25;
        qb_tracker_step(&t, 78.0, 0.25, now, 60, true, false);
        EXPECT_FALSE(t.warningJustTriggered);
    }

    // Advance past 45s cooldown -> warning triggers again
    now += 40.0;
    bool retriggered = false;
    for (int i = 0; i < 20; i++) {
        now += 0.25;
        qb_tracker_step(&t, 78.0, 0.25, now, 60, true, false);
        if (t.warningJustTriggered) {
            retriggered = true;
            break;
        }
    }
    EXPECT_TRUE(retriggered);

    // Snooze 15m suppresses warning and reports remaining seconds
    qb_tracker_snooze(&t, now, 900.0);
    EXPECT_EQ_INT(t.state, QBMonitorStateSnoozed);
    EXPECT_EQ_INT(qb_tracker_snooze_remaining_sec(&t, now + 300.0), 600);

    qb_tracker_step(&t, 82.0, 0.25, now + 300.0, 60, true, false);
    EXPECT_EQ_INT(t.state, QBMonitorStateSnoozed);
    EXPECT_FALSE(t.warningJustTriggered);

    // Resume immediately un-snoozes
    qb_tracker_resume(&t);
    EXPECT_EQ_INT(qb_tracker_snooze_remaining_sec(&t, now + 301.0), 0);
    EXPECT_EQ_INT(t.state, QBMonitorStateQuiet);
}

static void test_quiet_hours_and_boundaries(void) {
    // Overnight 22:00 - 08:00
    EXPECT_TRUE(qb_is_quiet_hours(22, 22, 8));
    EXPECT_TRUE(qb_is_quiet_hours(23, 22, 8));
    EXPECT_TRUE(qb_is_quiet_hours(0,  22, 8));
    EXPECT_TRUE(qb_is_quiet_hours(7,  22, 8));
    EXPECT_FALSE(qb_is_quiet_hours(8,  22, 8));
    EXPECT_FALSE(qb_is_quiet_hours(14, 22, 8));
    EXPECT_FALSE(qb_is_quiet_hours(21, 22, 8));

    // Same-day window 01:00 - 06:00
    EXPECT_TRUE(qb_is_quiet_hours(1, 1, 6));
    EXPECT_TRUE(qb_is_quiet_hours(5, 1, 6));
    EXPECT_FALSE(qb_is_quiet_hours(6, 1, 6));
    EXPECT_FALSE(qb_is_quiet_hours(23, 1, 6));

    // Effective limit uses night threshold when stricter, never relaxes a stricter manual limit
    bool nightActive = false;
    EXPECT_EQ_INT(qb_effective_threshold_db(65, 55, true, 23, 22, 8, &nightActive), 55);
    EXPECT_TRUE(nightActive);
    EXPECT_EQ_INT(qb_effective_threshold_db(48, 55, true, 23, 22, 8, &nightActive), 48);
    EXPECT_TRUE(nightActive);
    EXPECT_EQ_INT(qb_effective_threshold_db(65, 55, true, 15, 22, 8, &nightActive), 65);
    EXPECT_FALSE(nightActive);
    EXPECT_EQ_INT(qb_effective_threshold_db(65, 55, false, 23, 22, 8, &nightActive), 65);
    EXPECT_FALSE(nightActive);

    // Seconds until next boundary
    EXPECT_EQ_INT(qb_seconds_until_next_boundary(21, 30, 0, 22, 8), 1800);  // 30m to 22:00
    EXPECT_EQ_INT(qb_seconds_until_next_boundary(23, 0,  0, 22, 8), 32400); // 9h to 08:00
    EXPECT_EQ_INT(qb_seconds_until_next_boundary(7,  59, 45, 22, 8), 15);   // 15s to 08:00

    // Quiet Hours window IDs (overnight, midnight, New Year, leap day, schedule change, same-day)
    EXPECT_TRUE(qb_quiet_window_id(2026, 12, 20, 14, 22, 8) == 0);
    EXPECT_TRUE(qb_quiet_window_id(2026, 12, 21, 8,  22, 8) == 0);
    EXPECT_TRUE(qb_quiet_window_id(2026, 12, 20, 22, 22, 22) == 0);

    int64_t wDec20Eve = qb_quiet_window_id(2026, 12, 20, 23, 22, 8);
    int64_t wDec21Morn = qb_quiet_window_id(2026, 12, 21, 2, 22, 8);
    int64_t wDec21Eve = qb_quiet_window_id(2026, 12, 21, 22, 22, 8);
    EXPECT_TRUE(wDec20Eve > 0);
    EXPECT_TRUE(wDec20Eve == wDec21Morn);
    EXPECT_TRUE(wDec21Eve > 0 && wDec21Eve != wDec20Eve);

    // New Year's Eve overnight rollover
    int64_t wNyeEve = qb_quiet_window_id(2026, 12, 31, 23, 22, 8);
    int64_t wNydMorn = qb_quiet_window_id(2027, 1, 1, 3, 22, 8);
    int64_t wNydEve = qb_quiet_window_id(2027, 1, 1, 22, 22, 8);
    EXPECT_TRUE(wNyeEve > 0 && wNyeEve == wNydMorn);
    EXPECT_TRUE(wNydEve > 0 && wNydEve != wNyeEve);

    // Leap day & non-leap Feb->Mar rollovers
    int64_t wLeapEve = qb_quiet_window_id(2024, 2, 29, 23, 22, 8);
    int64_t wLeapMorn = qb_quiet_window_id(2024, 3, 1, 1, 22, 8);
    int64_t wPreLeapEve = qb_quiet_window_id(2024, 2, 28, 23, 22, 8);
    EXPECT_TRUE(wLeapEve > 0 && wLeapEve == wLeapMorn);
    EXPECT_TRUE(wPreLeapEve > 0 && wPreLeapEve != wLeapEve);

    int64_t wNonLeapEve = qb_quiet_window_id(2025, 2, 28, 23, 22, 8);
    int64_t wNonLeapMorn = qb_quiet_window_id(2025, 3, 1, 1, 22, 8);
    EXPECT_TRUE(wNonLeapEve > 0 && wNonLeapEve == wNonLeapMorn);

    // Same-day quiet window (01:00 - 06:00) & schedule-change invalidation
    int64_t wSame1 = qb_quiet_window_id(2026, 12, 20, 1, 1, 6);
    int64_t wSame5 = qb_quiet_window_id(2026, 12, 20, 5, 1, 6);
    int64_t wSameNext = qb_quiet_window_id(2026, 12, 21, 1, 1, 6);
    EXPECT_TRUE(wSame1 > 0 && wSame1 == wSame5);
    EXPECT_TRUE(wSameNext > 0 && wSameNext != wSame1);
    EXPECT_TRUE(qb_quiet_window_id(2026, 12, 20, 6, 1, 6) == 0);
    EXPECT_TRUE(qb_quiet_window_id(2026, 12, 20, 23, 23, 8) != wDec20Eve);

    // Window-scoped temporary tonight override resolution
    bool isNight = false, isOverridden = false;
    EXPECT_EQ_INT(qb_resolve_threshold_db(65, 55, true, wDec20Eve, 0, 0, &isNight, &isOverridden), 55);
    EXPECT_TRUE(isNight); EXPECT_FALSE(isOverridden);

    EXPECT_EQ_INT(qb_resolve_threshold_db(48, 55, true, wDec20Eve, 0, 0, &isNight, &isOverridden), 48);
    EXPECT_TRUE(isNight); EXPECT_FALSE(isOverridden);

    // Override tonight to Apt 65 or Day 75 (works across midnight in same window)
    EXPECT_EQ_INT(qb_resolve_threshold_db(65, 55, true, wDec21Morn, wDec20Eve, 65, &isNight, &isOverridden), 65);
    EXPECT_FALSE(isNight); EXPECT_TRUE(isOverridden);

    EXPECT_EQ_INT(qb_resolve_threshold_db(65, 55, true, wDec20Eve, wDec20Eve, 75, &isNight, &isOverridden), 75);
    EXPECT_FALSE(isNight); EXPECT_TRUE(isOverridden);

    // Stricter tonight adjustment (48 dB) stays Night-active without clobbering daytime 65 dB
    EXPECT_EQ_INT(qb_resolve_threshold_db(65, 55, true, wDec20Eve, wDec20Eve, 48, &isNight, &isOverridden), 48);
    EXPECT_TRUE(isNight); EXPECT_FALSE(isOverridden);

    // Raising tonight from strict base 45 dB up to Night 55 dB is a temporary override
    EXPECT_EQ_INT(qb_resolve_threshold_db(45, 55, true, wDec20Eve, wDec20Eve, 55, &isNight, &isOverridden), 55);
    EXPECT_FALSE(isNight); EXPECT_TRUE(isOverridden);

    // Next night automatically ignores prior night's override and re-engages 55 dB
    EXPECT_EQ_INT(qb_resolve_threshold_db(65, 55, true, wDec21Eve, wDec20Eve, 75, &isNight, &isOverridden), 55);
    EXPECT_TRUE(isNight); EXPECT_FALSE(isOverridden);

    // Daytime (window == 0) or Quiet Hours disabled restores saved daytime base 65 dB
    EXPECT_EQ_INT(qb_resolve_threshold_db(65, 55, true, 0, wDec20Eve, 75, &isNight, &isOverridden), 65);
    EXPECT_FALSE(isNight); EXPECT_FALSE(isOverridden);

    EXPECT_EQ_INT(qb_resolve_threshold_db(65, 55, false, wDec20Eve, wDec20Eve, 75, &isNight, &isOverridden), 65);
    EXPECT_FALSE(isNight); EXPECT_FALSE(isOverridden);
}

static void test_headphone_classifier(void) {
    EXPECT_FALSE(qb_is_headphone_device(0x626C746Eu, 0x6973706Bu, "MacBook Pro Speakers"));
    EXPECT_TRUE(qb_is_headphone_device(0x626C746Eu,  0x6864706Eu, "External Headphones"));
    EXPECT_TRUE(qb_is_headphone_device(0x626C7565u,  0,           "Mustafa's AirPods Pro"));
    EXPECT_TRUE(qb_is_headphone_device(0x626C7565u,  0,           "WH-1000XM5"));
    EXPECT_TRUE(qb_is_headphone_device(0x626C7565u,  0,           "Beats Studio3"));
    EXPECT_FALSE(qb_is_headphone_device(0x626C7565u, 0,           "JBL Flip 6 Speaker"));
    EXPECT_FALSE(qb_is_headphone_device(0,           0,           "HomePod mini"));
    EXPECT_FALSE(qb_is_headphone_device(0,           0,           "Sonos Era 100"));
    EXPECT_FALSE(qb_is_headphone_device(0,           0,           "LG HDR 4K"));
}

static void test_formatting_url_and_lock(void) {
    char txt[8];
    EXPECT_EQ_INT(qb_format_menubar_db(54, true, false, txt), 5);
    EXPECT_EQ_STR(txt, "54 dB");
    EXPECT_EQ_INT(qb_format_menubar_db(0, false, false, txt), 5);
    EXPECT_EQ_STR(txt, "-- dB");
    EXPECT_EQ_INT(qb_format_menubar_db(54, false, true, txt), 4);
    EXPECT_EQ_STR(txt, "mic?");

    QBURLAction act = QBURLActionNone;
    int val = 0;

    EXPECT_TRUE(qb_parse_url_command("quietbar://open", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionOpen);

    EXPECT_TRUE(qb_parse_url_command("quietbar://snooze", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSnooze); EXPECT_EQ_INT(val, 900);

    EXPECT_TRUE(qb_parse_url_command("quietbar://snooze/30m", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSnooze); EXPECT_EQ_INT(val, 1800);

    EXPECT_TRUE(qb_parse_url_command("quietbar://resume", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionResume);

    EXPECT_TRUE(qb_parse_url_command("quietbar://limit/55", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetLimit); EXPECT_EQ_INT(val, 55);

    EXPECT_TRUE(qb_parse_url_command("quietbar://preset/night", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetPreset); EXPECT_EQ_INT(val, kQBPresetNightDB);

    EXPECT_TRUE(qb_parse_url_command("quietbar://mode/always", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetMode); EXPECT_EQ_INT(val, 1);

    EXPECT_TRUE(qb_parse_url_command("quietbar://mode/auto", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetMode); EXPECT_EQ_INT(val, 0);

    EXPECT_TRUE(qb_parse_url_command("quietbar://lower", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionLowerVol);

    EXPECT_TRUE(qb_parse_url_command("quietbar://avg/30s", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetAvgWindow); EXPECT_EQ_INT(val, kQBAvgWindow30s);
    EXPECT_TRUE(qb_parse_url_command("quietbar://avg/1m", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetAvgWindow); EXPECT_EQ_INT(val, kQBAvgWindow1m);
    EXPECT_TRUE(qb_parse_url_command("quietbar://avg/5m", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetAvgWindow); EXPECT_EQ_INT(val, kQBAvgWindow5m);
    EXPECT_TRUE(qb_parse_url_command("quietbar://bar/avg", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetBarSource); EXPECT_EQ_INT(val, 1);
    EXPECT_TRUE(qb_parse_url_command("quietbar://bar/live", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetBarSource); EXPECT_EQ_INT(val, 0);
    EXPECT_TRUE(qb_parse_url_command("quietbar://autovol/on", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetAutoVol); EXPECT_EQ_INT(val, 1);
    EXPECT_TRUE(qb_parse_url_command("quietbar://autovol/off", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetAutoVol); EXPECT_EQ_INT(val, 0);
    EXPECT_TRUE(qb_parse_url_command("quietbar://autovol/toggle", &act, &val));
    EXPECT_EQ_INT(act, QBURLActionSetAutoVol); EXPECT_EQ_INT(val, 2);

    // Rejections
    EXPECT_FALSE(qb_parse_url_command("quietbar://quit", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("quietbar://limit/99", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("quietbar://limit/10", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("quietbar://snooze/0m", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("quietbar://avg/2h", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("quietbar://bar/other", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("quietbar://autovol", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("quietbar://autovol/maybe", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("quietbar://limit/55%00", &act, &val));
    EXPECT_FALSE(qb_parse_url_command("https://example.com", &act, &val));

    char lockPath[320];
    qb_build_lock_path(lockPath, sizeof(lockPath));
    EXPECT_TRUE(lockPath[0] == '/');
    EXPECT_TRUE(strstr(lockPath, "quietbar") != NULL);
    EXPECT_TRUE(strstr(lockPath, ".lock") != NULL);
}

static void test_rolling_laeq_average(void) {
    QBRollingAverage avg;
    qb_avg_init(&avg);

    double outDB = 0.0;
    int validSec = 0;
    EXPECT_FALSE(qb_avg_compute(&avg, 100.0, kQBAvgWindow1m, &outDB, &validSec));
    EXPECT_EQ_INT(validSec, 0);

    // Window formatting & clamping
    char winLbl[8];
    qb_format_avg_window(30, winLbl);  EXPECT_EQ_STR(winLbl, "30s");
    qb_format_avg_window(60, winLbl);  EXPECT_EQ_STR(winLbl, "1m");
    qb_format_avg_window(300, winLbl); EXPECT_EQ_STR(winLbl, "5m");
    EXPECT_EQ_INT(qb_clamp_avg_window_sec(15), 30);
    EXPECT_EQ_INT(qb_clamp_avg_window_sec(45), 60);
    EXPECT_EQ_INT(qb_clamp_avg_window_sec(900), 300);

    // Immediate availability on first sub-second sample
    qb_avg_push(&avg, 52.0, 100.25);
    EXPECT_TRUE(qb_avg_compute(&avg, 100.25, kQBAvgWindow1m, &outDB, &validSec));
    EXPECT_EQ_INT(validSec, 1);
    EXPECT_NEAR(outDB, 52.0, 0.05);

    // Logarithmic energy average (LAeq): 30s at 40 dB + 30s at 70 dB => 10*log10((10^4 + 10^7)/2) ~= 66.99 dB
    qb_avg_init(&avg);
    for (int s = 0; s < 30; s++) {
        // Push 4 ticks per second to verify sub-second coalescing doesn't distort weighting
        for (int k = 0; k < 4; k++) {
            qb_avg_push(&avg, 40.0, 1000.0 + (double)s + 0.25 * (double)k);
        }
    }
    for (int s = 30; s < 60; s++) {
        // Push 2 ticks per second -> equal 1-second weight to the 4-tick seconds above
        qb_avg_push(&avg, 70.0, 1000.0 + (double)s + 0.0);
        qb_avg_push(&avg, 70.0, 1000.0 + (double)s + 0.5);
    }
    double now = 1059.5;
    EXPECT_TRUE(qb_avg_compute(&avg, now, kQBAvgWindow1m, &outDB, &validSec));
    EXPECT_EQ_INT(validSec, 60);
    EXPECT_NEAR(outDB, 66.99, 0.08);

    // Same ring buffer simultaneously yields 70.0 dB for the last 30s window
    EXPECT_TRUE(qb_avg_compute(&avg, now, kQBAvgWindow30s, &outDB, &validSec));
    EXPECT_EQ_INT(validSec, 30);
    EXPECT_NEAR(outDB, 70.0, 0.05);

    // Calibration shift adjusts existing rolling history immediately by deltaDB
    qb_avg_shift_db(&avg, -5.0);
    EXPECT_TRUE(qb_avg_compute(&avg, now, kQBAvgWindow30s, &outDB, &validSec));
    EXPECT_NEAR(outDB, 65.0, 0.08);
    EXPECT_TRUE(qb_avg_compute(&avg, now, kQBAvgWindow1m, &outDB, &validSec));
    EXPECT_NEAR(outDB, 61.99, 0.08);

    // Ring buffer wraparound past 300s evicts old loud spikes completely
    qb_avg_init(&avg);
    for (int s = 0; s < 10; s++) {
        qb_avg_push(&avg, 85.0, 2000.0 + (double)s);
    }
    for (int s = 10; s < 350; s++) {
        qb_avg_push(&avg, 45.0, 2000.0 + (double)s);
    }
    EXPECT_TRUE(qb_avg_compute(&avg, 2349.5, kQBAvgWindow5m, &outDB, &validSec));
    EXPECT_EQ_INT(validSec, 300);
    EXPECT_NEAR(outDB, 45.0, 0.05);

    // Automatic stale-sample expiration after a 10-minute Standby pause (zero timers needed)
    EXPECT_FALSE(qb_avg_compute(&avg, 2950.0, kQBAvgWindow5m, &outDB, &validSec));
    EXPECT_EQ_INT(validSec, 0);
}

static void test_auto_volume_controller(void) {
    QBAutoVolumeController c;
    qb_autovol_init(&c);
    double now = 100.0;
    float vol = 0.60f;
    float target = vol;

    // 1. Single isolated clap in a quiet room (fast=78, slow=56 << limit-6) must NOT false-trigger at 4 Hz or 2 Hz
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 78.0, 56.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    EXPECT_FALSE(c.isDucking);
    qb_autovol_init(&c);
    now += 0.50;
    EXPECT_EQ_INT(qb_autovol_step(&c, 78.0, 56.0, 0.50, now, 65, true, vol, &target), QBAutoVolActionNone);
    EXPECT_FALSE(c.isDucking);

    // Hold inside comfort band [56..65) decays attack hold without boosting or ducking
    for (int i = 0; i < 20; i++) {
        now += 0.25;
        EXPECT_EQ_INT(qb_autovol_step(&c, 60.0, 60.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    }
    EXPECT_FALSE(c.isDucking);
    EXPECT_FALSE(c.isBoosting);

    // 2. Eager lowering: when active audio crosses limit (fast=70, slow=62 >= limit-6), cuts immediately on 1st tick!
    now += 0.25;
    QBAutoVolAction firstAct = qb_autovol_step(&c, 70.0, 62.0, 0.25, now, 65, true, vol, &target);
    EXPECT_EQ_INT(firstAct, QBAutoVolActionLower);
    EXPECT_TRUE(c.isDucking);
    // hotDBA = 70.0, excess = 70.0 - (65 - 3) = 8.0 -> step = min(0.22, 8.0 * 0.026) = 0.208 -> target ~= 0.392
    EXPECT_NEAR(target, 0.392, 0.01);
    // Slight hardware DAC quantization on read-back must NOT trip manual override
    vol = target - 0.004f;
    qb_autovol_note_app_volume(&c, vol);

    // 3. Fast settling cooldown (0.35s): no double-drop at +0.25s, cuts again at +0.50s
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 69.0, 66.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 69.0, 66.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionLower);
    EXPECT_TRUE(target < vol - 0.05f);
    vol = target;
    qb_autovol_note_app_volume(&c, vol);

    // Post-duck calm wait (4.0s): immediately dropping quiet must NOT rebound-boost within 3.5s
    for (int i = 0; i < 14; i++) { // 3.5s quiet after duck
        now += 0.25;
        EXPECT_EQ_INT(qb_autovol_step(&c, 48.0, 48.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    }

    // 4. Careful raising: brief 2s quiet dip never boosts; fast peak > limit-4 (61 dB) resets quietHoldSec
    qb_autovol_init(&c);
    now = 200.0;
    vol = 0.30f;
    double roomDB = 44.0;
    for (int i = 0; i < 10; i++) { // 2.5s quiet (< 3.0s careful hold) -> zero boost
        now += 0.25;
        EXPECT_EQ_INT(qb_autovol_step(&c, roomDB, roomDB, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    }
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 61.5, roomDB, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    EXPECT_NEAR(c.quietHoldSec, 0.0, 0.001);

    // Sustained quiet audio gently climbs by +2%..+4% every 2.0s into [56..65)
    int boostSteps = 0;
    for (int i = 0; i < 120; i++) { // 30s at 4 Hz
        now += 0.25;
        QBAutoVolAction act = qb_autovol_step(&c, roomDB, roomDB, 0.25, now, 65, true, vol, &target);
        if (act == QBAutoVolActionBoost) {
            float delta = target - vol;
            EXPECT_TRUE(delta >= kQBAutoVolMinUpStep - 0.001f);
            EXPECT_TRUE(delta <= kQBAutoVolMaxUpStep + 0.001f);
            EXPECT_TRUE(target <= kQBAutoVolMaxAutoScalar + 0.001f);
            vol = target;
            qb_autovol_note_app_volume(&c, vol);
            roomDB += (double)delta * 55.0;
            boostSteps++;
        }
    }
    EXPECT_TRUE(boostSteps >= 5);
    EXPECT_TRUE(vol > 0.50f);
    EXPECT_TRUE(roomDB > 56.0 && roomDB < 65.0);
    EXPECT_FALSE(c.isBoosting); // Settled cleanly inside [56..65) comfort zone

    // Independent cooldowns: a boost step MUST NEVER delay an eager lower on the very next tick!
    qb_autovol_init(&c);
    now = 250.0;
    vol = 0.40f;
    bool boostedOnce = false;
    for (int i = 0; i < 14; i++) { // 3.5s quiet -> triggers first careful boost
        now += 0.25;
        if (qb_autovol_step(&c, 48.0, 48.0, 0.25, now, 65, true, vol, &target) == QBAutoVolActionBoost) {
            vol = target;
            qb_autovol_note_app_volume(&c, vol);
            boostedOnce = true;
            break;
        }
    }
    EXPECT_TRUE(boostedOnce);
    // Just 0.25s later (deep inside 2.0s boost cooldown), loud burst hits -> must duck IMMEDIATELY!
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 71.0, 62.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionLower);
    EXPECT_TRUE(target < vol - 0.15f);

    // 5. Silence guard: muted/dead-air stream (flat 32 dB regardless of volume) stalls after 2 gentle nudges
    qb_autovol_init(&c);
    now = 300.0;
    vol = 0.45f;
    int silentBoosts = 0;
    for (int i = 0; i < 80; i++) { // 20s of dead air
        now += 0.25;
        QBAutoVolAction act = qb_autovol_step(&c, 32.0, 32.0, 0.25, now, 65, true, vol, &target);
        if (act == QBAutoVolActionBoost) {
            vol = target;
            qb_autovol_note_app_volume(&c, vol);
            silentBoosts++;
        }
    }
    EXPECT_EQ_INT(silentBoosts, 2);
    EXPECT_TRUE(c.silenceStalled);
    EXPECT_TRUE(vol < 0.53f); // Tiny drift (+6% max) during dead air!
    // Once real audio resumes (+4 dB above 32 dB floor -> 36 dB), silence guard clears and boosts resume after 3s hold
    bool resumedAfterAudio = false;
    double liveAfterSilence = 36.0;
    for (int i = 0; i < 20; i++) {
        now += 0.25;
        QBAutoVolAction act = qb_autovol_step(&c, liveAfterSilence, liveAfterSilence, 0.25, now, 65, true, vol, &target);
        if (act == QBAutoVolActionBoost) {
            resumedAfterAudio = true;
            vol = target;
            qb_autovol_note_app_volume(&c, vol);
            break;
        }
    }
    EXPECT_FALSE(c.silenceStalled);
    EXPECT_TRUE(resumedAfterAudio);

    // 6. Manual Volume Up (F12) from normal listening MUST NOT pause lowering (immediately catches loud audio!)
    qb_autovol_init(&c);
    now = 400.0;
    vol = 0.45f;
    EXPECT_EQ_INT(qb_autovol_step(&c, 55.0, 55.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    vol = 0.78f;
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 74.0, 74.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    EXPECT_FALSE(qb_autovol_is_manual_paused(&c, now));
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 74.0, 74.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionLower);
    vol = target;
    qb_autovol_note_app_volume(&c, vol);
    EXPECT_TRUE(c.isDucking);

    // 7. Manual Volume Up WHILE actively ducking pauses lowering briefly (4s) so we don't fight fingers
    vol = 0.75f;
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 74.0, 74.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    EXPECT_TRUE(qb_autovol_is_manual_paused(&c, now + 2.0));
    EXPECT_FALSE(qb_autovol_suppresses_warning(&c, true, now + 2.0));
    for (int i = 0; i < 12; i++) { // 3s inside 4s pause
        now += 0.25;
        EXPECT_EQ_INT(qb_autovol_step(&c, 75.0, 75.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    }
    now += 1.5; // Past 4s pause
    now += 0.25;
    EXPECT_EQ_INT(qb_autovol_step(&c, 75.0, 75.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionLower);

    // 8. Manual Volume Down pauses auto-boosting carefully for 10s
    qb_autovol_note_manual_lower(&c, 0.30f, now);
    EXPECT_TRUE(qb_autovol_is_manual_paused(&c, now + 8.0));
    vol = 0.30f;
    for (int i = 0; i < 36; i++) { // 9s quiet inside 10s boost pause
        now += 0.25;
        EXPECT_EQ_INT(qb_autovol_step(&c, 44.0, 44.0, 0.25, now, 65, true, vol, &target), QBAutoVolActionNone);
    }

    // 9. Max auto boost ceiling (80%): stops at 0.80f and marks atCeiling
    qb_autovol_init(&c);
    now = 500.0;
    vol = 0.76f;
    double rdb = 44.0;
    for (int i = 0; i < 40; i++) {
        now += 0.25;
        QBAutoVolAction act = qb_autovol_step(&c, rdb, rdb, 0.25, now, 65, true, vol, &target);
        if (act == QBAutoVolActionBoost) {
            vol = target;
            qb_autovol_note_app_volume(&c, vol);
            rdb += 2.0;
        }
    }
    EXPECT_NEAR(vol, kQBAutoVolMaxAutoScalar, 0.005);
    EXPECT_TRUE(c.atCeiling);

    // 10. Floor (5%) + Fallback Warning Banner suppression & trigger
    QBAlertTracker t;
    qb_tracker_init(&t);
    qb_autovol_init(&c);
    now = 600.0;
    vol = 0.14f;
    for (int i = 0; i < 8; i++) {
        now += 0.25;
        qb_tracker_step_ex(&t, 50.0, 0.25, now, 60, true, false,
                           qb_autovol_suppresses_warning(&c, true, now));
        (void)qb_autovol_step(&c, t.fastDBA, t.slowDBA, 0.25, now, 60, true, vol, &target);
    }
    bool hitFloor = false;
    bool fallbackWarned = false;
    for (int i = 0; i < 40; i++) {
        now += 0.25;
        bool suppress = qb_autovol_suppresses_warning(&c, true, now);
        qb_tracker_step_ex(&t, 76.0, 0.25, now, 60, true, false, suppress);
        if (t.warningJustTriggered) {
            EXPECT_TRUE(c.atFloor);
            fallbackWarned = true;
            break;
        }
        QBAutoVolAction act = qb_autovol_step(&c, t.fastDBA, t.slowDBA, 0.25, now, 60, true, vol, &target);
        if (act == QBAutoVolActionLower) {
            EXPECT_TRUE(target >= kQBAutoVolFloorScalar - 0.0001f);
            vol = target;
            qb_autovol_note_app_volume(&c, vol);
        }
        if (c.atFloor) hitFloor = true;
    }
    EXPECT_TRUE(hitFloor);
    EXPECT_NEAR(vol, kQBAutoVolFloorScalar, 0.005);
    EXPECT_TRUE(fallbackWarned);

    // Starting below 5% floor (3%) must never raise on lower and marks atFloor
    qb_autovol_init(&c);
    vol = 0.03f;
    now = 700.0;
    for (int i = 0; i < 4; i++) {
        now += 0.25;
        EXPECT_EQ_INT(qb_autovol_step(&c, 75.0, 75.0, 0.25, now, 60, true, vol, &target), QBAutoVolActionNone);
    }
    EXPECT_TRUE(c.atFloor);
    EXPECT_NEAR(target, 0.03, 0.001);

    // Session reset when canAct == false
    EXPECT_EQ_INT(qb_autovol_step(&c, 75.0, 75.0, 0.25, now + 0.25, 60, false, 0.25f, &target), QBAutoVolActionNone);
    EXPECT_FALSE(c.hasLastSet);
    EXPECT_FALSE(c.isDucking);
    EXPECT_FALSE(c.isBoosting);
}

static void test_update_semver_and_headers(void) {
    EXPECT_TRUE(qb_is_version_newer("v1.1.0", "v1.0.0"));
    EXPECT_TRUE(qb_is_version_newer("v2.0.0", "v1.9.9"));
    EXPECT_FALSE(qb_is_version_newer("v1.0.0", "v1.0.0"));
    EXPECT_FALSE(qb_is_version_newer("v1.0.0", "v1.1.0"));
    EXPECT_FALSE(qb_is_version_newer("not-a-ver", "v1.0.0"));

    char tag[16] = {0};
    const char *validHdr =
        "HTTP/2 302 \r\n"
        "location: https://github.com/mustafasahin0/QuietBar/releases/tag/v1.1.0\r\n\r\n";
    EXPECT_TRUE(qb_extract_github_release_tag(validHdr, tag));
    EXPECT_EQ_STR(tag, "v1.1.0");

    // Reject untrusted redirect host or HTTP downgrade
    const char *evilHdr =
        "HTTP/2 302 \r\n"
        "location: https://evil.example.com/mustafasahin0/QuietBar/releases/tag/v9.9.9\r\n\r\n";
    EXPECT_FALSE(qb_extract_github_release_tag(evilHdr, tag));

    const char *httpHdr =
        "HTTP/1.1 302 Found\r\n"
        "location: http://github.com/mustafasahin0/QuietBar/releases/tag/v9.9.9\r\n\r\n";
    EXPECT_FALSE(qb_extract_github_release_tag(httpHdr, tag));
}

int main(void) {
    test_aweighting_iec61672();
    test_dba_conversion_and_clamps();
    test_alert_state_machine();
    test_quiet_hours_and_boundaries();
    test_headphone_classifier();
    test_formatting_url_and_lock();
    test_rolling_laeq_average();
    test_auto_volume_controller();
    test_update_semver_and_headers();

    if (gFailures > 0) {
        fprintf(stderr, "QuietBar tests FAILED (%d failures)\n", gFailures);
        return 1;
    }
    printf("All QuietBar unit tests passed.\n");
    return 0;
}
