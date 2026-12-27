#import "QBPopover.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

@implementation QBKeyPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

// Hit target IDs
enum {
    kQBHitNone         = 0,
    kQBHitLowerVol     = 1,
    kQBHitSnooze       = 2,
    kQBHitQuit         = 3,
    kQBHitPermission   = 4,
    kQBHitSlider       = 5,
    kQBHitAvgWindow    = 6,
    kQBHitBarSource    = 7,
    kQBHitPresetNight  = 10,
    kQBHitPresetApt    = 11,
    kQBHitPresetDay    = 12,
    kQBHitAutoVol      = 15,
    kQBHitModeAuto     = 20,
    kQBHitModeAlways   = 21,
    kQBHitQuietToggle  = 30,
    kQBHitQuietHours   = 31,
    kQBHitCalMinus     = 40,
    kQBHitCalPlus      = 41,
    kQBHitLogin        = 42,
    kQBHitTestAlert    = 43,
    kQBHitUpdate       = 50
};

static const NSRect kLowerVolRect    = {{186.0, 309.0}, {24.0, 24.0}};
static const NSRect kSnoozeBtnRect   = {{214.0, 309.0}, {24.0, 24.0}};
static const NSRect kQuitBtnRect     = {{242.0, 309.0}, {24.0, 24.0}};

static const NSRect kMeterBarRect    = {{12.0,  286.0}, {252.0, 10.0}};
static const NSRect kPermBtnRect     = {{12.0,  280.0}, {252.0, 24.0}};

static const NSRect kAvgWindowRect   = {{12.0,  254.0}, {160.0, 24.0}};
static const NSRect kBarSourceRect   = {{178.0, 254.0}, {86.0,  24.0}};

static const NSRect kSliderHitRect   = {{10.0,  220.0}, {256.0, 18.0}};
static const NSRect kSliderTrackRect = {{12.0,  227.0}, {252.0, 4.0}};

static const NSRect kPresetRects[3] = {
    {{12.0,  192.0}, {80.0, 24.0}},
    {{98.0,  192.0}, {80.0, 24.0}},
    {{184.0, 192.0}, {80.0, 24.0}}
};

static const NSRect kAutoVolRect     = {{12.0,  158.0}, {252.0, 24.0}};

static const NSRect kModeAutoRect    = {{12.0,  126.0}, {126.0, 24.0}};
static const NSRect kModeAlwaysRect  = {{138.0, 126.0}, {126.0, 24.0}};

static const NSRect kQuietToggleRect = {{12.0,  94.0}, {126.0, 24.0}};
static const NSRect kQuietRangeRect  = {{144.0, 94.0}, {120.0, 24.0}};

static const NSRect kCalMinusRect    = {{12.0,  62.0}, {26.0,  24.0}};
static const NSRect kCalPlusRect     = {{134.0, 62.0}, {26.0,  24.0}};
static const NSRect kTestRect        = {{166.0, 62.0}, {98.0,  24.0}};

static const NSRect kLoginRect       = {{12.0,  30.0}, {252.0, 24.0}};
static const NSRect kUpdateRect      = {{156.0, 4.0},  {110.0, 18.0}};

@implementation QBPopoverView {
    QBPopoverSnapshot _snap;
    int _hoveredHit;
    BOOL _draggingSlider;
    BOOL _volFlash;
    int _volFlashPct;
    NSTrackingArea *_trackingArea;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        memset(&_snap, 0, sizeof(_snap));
        _snap.baseThresholdDB = kQBPresetApartmentDB;
        _snap.activeThresholdDB = kQBPresetApartmentDB;
        _snap.avgWindowSec = kQBAvgWindow1m;
        _snap.menuBarShowsAvg = true;
        _snap.quietStartHour = kQBDefaultQuietStartHr;
        _snap.quietEndHour = kQBDefaultQuietEndHr;
        strlcpy(_snap.versionText, "v1.1.1", sizeof(_snap.versionText));
    }
    return self;
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (BOOL)isOpaque { return NO; }

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) [self renderContents];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self renderContents];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self renderContents];
}

- (void)updateWithSnapshot:(const QBPopoverSnapshot *)snap {
    if (!snap) return;
    // Skip redundant CoreGraphics repaints when visible values haven't changed
    BOOL same = (self.layer.contents != nil &&
                 snap->hasReading == _snap.hasReading &&
                 snap->hasAvgReading == _snap.hasAvgReading &&
                 llround(snap->fastDBA * 2.0) == llround(_snap.fastDBA * 2.0) &&
                 llround(snap->avgDBA * 2.0) == llround(_snap.avgDBA * 2.0) &&
                 snap->avgWindowSec == _snap.avgWindowSec &&
                 snap->menuBarShowsAvg == _snap.menuBarShowsAvg &&
                 snap->monitorState == _snap.monitorState &&
                 snap->permissionStatus == _snap.permissionStatus &&
                 snap->standbyReason == _snap.standbyReason &&
                 snap->baseThresholdDB == _snap.baseThresholdDB &&
                 snap->activeThresholdDB == _snap.activeThresholdDB &&
                 snap->quietHoursEnabled == _snap.quietHoursEnabled &&
                 snap->quietHoursActiveNow == _snap.quietHoursActiveNow &&
                 snap->nightOverrideActive == _snap.nightOverrideActive &&
                 snap->quietStartHour == _snap.quietStartHour &&
                 snap->quietEndHour == _snap.quietEndHour &&
                 snap->alwaysOnMode == _snap.alwaysOnMode &&
                 snap->calibrationTrimDB == _snap.calibrationTrimDB &&
                 (snap->snoozeRemainingSec / 30) == (_snap.snoozeRemainingSec / 30) &&
                 snap->outputVolumePercent == _snap.outputVolumePercent &&
                 snap->canControlVolume == _snap.canControlVolume &&
                 snap->autoVolumeEnabled == _snap.autoVolumeEnabled &&
                 snap->autoVolumeDucking == _snap.autoVolumeDucking &&
                 snap->autoVolumeBoosting == _snap.autoVolumeBoosting &&
                 snap->autoVolumeAtFloor == _snap.autoVolumeAtFloor &&
                 snap->autoVolumeAtCeiling == _snap.autoVolumeAtCeiling &&
                 snap->autoVolumeSilenceStalled == _snap.autoVolumeSilenceStalled &&
                 snap->autoVolumeManualPaused == _snap.autoVolumeManualPaused &&
                 snap->nearFieldCompActive == _snap.nearFieldCompActive &&
                 snap->launchAtLoginEnabled == _snap.launchAtLoginEnabled &&
                 snap->launchAtLoginAvailable == _snap.launchAtLoginAvailable &&
                 snap->launchAtLoginRequiresApproval == _snap.launchAtLoginRequiresApproval &&
                 snap->updateState == _snap.updateState &&
                 strcmp(snap->latestVersion, _snap.latestVersion) == 0 &&
                 strcmp(snap->outputDeviceName, _snap.outputDeviceName) == 0);
    _snap = *snap;
    if (!same) {
        [self renderContents];
    }
}

- (void)flashVolumeLoweredPercent:(int)pct {
    _volFlash = YES;
    _volFlashPct = pct;
    [self renderContents];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1200 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s->_volFlash = NO;
        [s renderContents];
    });
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) [self removeTrackingArea:_trackingArea];
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:(NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways)
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

// -----------------------------------------------------------------------------
// Pure C CoreText & Vector Drawing Helpers (zero ObjC dispatch / metadata bloat)
// -----------------------------------------------------------------------------

static CTLineRef qb_create_line(const char *utf8, CTFontRef font, CGColorRef color) {
    if (!utf8 || !utf8[0]) return NULL;
    CFStringRef str = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    if (!str) return NULL;
    const void *keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    const void *vals[2] = { font, color };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, color ? 2 : 1,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef astr = CFAttributedStringCreate(kCFAllocatorDefault, str, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(astr);
    CFRelease(astr);
    CFRelease(attrs);
    CFRelease(str);
    return line;
}

static CGFloat qb_measure_text(const char *utf8, CTFontRef font) {
    CTLineRef line = qb_create_line(utf8, font, NULL);
    if (!line) return 0.0;
    CGFloat w = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    return w;
}

static void qb_draw_text(CGContextRef ctx, const char *utf8, CGFloat x, CGFloat y, CTFontRef font, CGColorRef color) {
    if (!ctx) return;
    CTLineRef line = qb_create_line(utf8, font, color);
    if (!line) return;
    CGContextSetTextPosition(ctx, x, y);
    CTLineDraw(line, ctx);
    CFRelease(line);
}

static void qb_draw_centered(CGContextRef ctx, const char *utf8, NSRect rect, CTFontRef font, CGColorRef color) {
    if (!ctx) return;
    CTLineRef line = qb_create_line(utf8, font, color);
    if (!line) return;
    CGFloat w = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CGFloat capH = CTFontGetCapHeight(font);
    CGContextSetTextPosition(ctx, rect.origin.x + floor((rect.size.width - w) * 0.5),
                             rect.origin.y + floor((rect.size.height - capH) * 0.5) + 0.5);
    CTLineDraw(line, ctx);
    CFRelease(line);
}

static void qb_fill_rrect(CGContextRef ctx, NSRect r, CGFloat rad) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
    CGContextAddPath(ctx, p);
    CGContextFillPath(ctx);
    CGPathRelease(p);
}

static void qb_stroke_rrect(CGContextRef ctx, NSRect r, CGFloat rad, CGFloat lw) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
    CGContextSetLineWidth(ctx, lw);
    CGContextAddPath(ctx, p);
    CGContextStrokePath(ctx);
    CGPathRelease(p);
}

static void qb_fill_tint(CGContextRef ctx, BOOL isDark, CGFloat darkA, CGFloat lightA, NSRect r, CGFloat rad) {
    CGFloat v = isDark ? 1.0 : 0.0;
    CGContextSetRGBFillColor(ctx, v, v, v, isDark ? darkA : lightA);
    qb_fill_rrect(ctx, r, rad);
}

static void qb_fill_pill_bg(CGContextRef ctx, BOOL isDark, BOOL hovered, NSRect r, CGFloat rad) {
    qb_fill_tint(ctx, isDark, hovered ? 0.13 : 0.07, hovered ? 0.09 : 0.05, r, rad);
}

static void qb_fill_alpha_rrect(CGContextRef ctx, CGColorRef col, CGFloat alpha, NSRect r, CGFloat rad) {
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, alpha);
    CGContextSetFillColorWithColor(ctx, col);
    qb_fill_rrect(ctx, r, rad);
    CGContextRestoreGState(ctx);
}

static void qb_stroke_alpha_rrect(CGContextRef ctx, CGColorRef col, CGFloat alpha, NSRect r, CGFloat rad, CGFloat lw) {
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, alpha);
    CGContextSetStrokeColorWithColor(ctx, col);
    qb_stroke_rrect(ctx, r, rad, lw);
    CGContextRestoreGState(ctx);
}

static void qb_draw_switch(CGContextRef ctx, NSRect swRect, BOOL on, BOOL avail, CGColorRef onCol, CGColorRef white, BOOL isDark) {
    if (on) {
        CGContextSetFillColorWithColor(ctx, onCol);
        qb_fill_rrect(ctx, swRect, 7.0);
    } else {
        qb_fill_tint(ctx, isDark, avail ? 0.22 : 0.10, avail ? 0.18 : 0.08, swRect, 7.0);
    }

    CGFloat knobCX = on ? (NSMaxX(swRect) - 7.0) : (NSMinX(swRect) + 7.0);
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, avail ? 0.96 : 0.45);
    CGContextSetFillColorWithColor(ctx, white);
    CGContextAddArc(ctx, knobCX, NSMidY(swRect), 5.0, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);
}

static void qb_draw_speaker_down(CGContextRef ctx, CGPoint c, CGColorRef color) {
    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, color);
    CGContextSetStrokeColorWithColor(ctx, color);
    CGContextSetLineWidth(ctx, 1.35);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    CGContextMoveToPoint(ctx, c.x - 5.5, c.y - 2.0);
    CGContextAddLineToPoint(ctx, c.x - 3.0, c.y - 2.0);
    CGContextAddLineToPoint(ctx, c.x + 0.2, c.y - 4.6);
    CGContextAddLineToPoint(ctx, c.x + 0.2, c.y + 4.6);
    CGContextAddLineToPoint(ctx, c.x - 3.0, c.y + 2.0);
    CGContextAddLineToPoint(ctx, c.x - 5.5, c.y + 2.0);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    CGContextMoveToPoint(ctx, c.x + 2.5, c.y);
    CGContextAddLineToPoint(ctx, c.x + 6.0, c.y);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
}

static void qb_draw_bell(CGContextRef ctx, CGPoint c, CGColorRef color, BOOL slashed) {
    CGContextSaveGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, color);
    CGContextSetFillColorWithColor(ctx, color);
    CGContextSetLineWidth(ctx, 1.35);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    CGContextMoveToPoint(ctx, c.x - 4.2, c.y - 2.6);
    CGContextAddLineToPoint(ctx, c.x + 4.2, c.y - 2.6);
    CGContextStrokePath(ctx);

    CGContextAddArc(ctx, c.x, c.y + 0.8, 3.2, 0, M_PI, 0);
    CGContextMoveToPoint(ctx, c.x - 3.2, c.y + 0.8);
    CGContextAddLineToPoint(ctx, c.x - 3.8, c.y - 2.6);
    CGContextMoveToPoint(ctx, c.x + 3.2, c.y + 0.8);
    CGContextAddLineToPoint(ctx, c.x + 3.8, c.y - 2.6);
    CGContextStrokePath(ctx);

    CGContextAddArc(ctx, c.x, c.y - 4.3, 1.1, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);

    if (slashed) {
        CGContextSetLineWidth(ctx, 1.5);
        CGContextMoveToPoint(ctx, c.x - 5.0, c.y + 4.8);
        CGContextAddLineToPoint(ctx, c.x + 5.0, c.y - 4.8);
        CGContextStrokePath(ctx);
    }
    CGContextRestoreGState(ctx);
}

static void qb_draw_quit(CGContextRef ctx, CGPoint c, CGColorRef color) {
    CGContextSaveGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, color);
    CGContextSetLineWidth(ctx, 1.5);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGFloat d = 3.8;
    CGContextMoveToPoint(ctx, c.x - d, c.y - d);
    CGContextAddLineToPoint(ctx, c.x + d, c.y + d);
    CGContextMoveToPoint(ctx, c.x - d, c.y + d);
    CGContextAddLineToPoint(ctx, c.x + d, c.y - d);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
}

// -----------------------------------------------------------------------------
// Pure CPU CGBitmapContext -> CALayer.contents Render Pass (zero Metal/AGX bloat)
// -----------------------------------------------------------------------------

- (void)renderContents {
    NSRect bounds = self.bounds;
    if (bounds.size.width <= 0.0 || bounds.size.height <= 0.0) return;
    CGFloat scale = self.window.backingScaleFactor;
    if (scale < 1.0) scale = 2.0;
    size_t pxW = (size_t)ceil(bounds.size.width * scale);
    size_t pxH = (size_t)ceil(bounds.size.height * scale);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, pxW, pxH, 8, pxW * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return;

    CGContextScaleCTM(ctx, scale, scale);
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetAllowsFontSmoothing(ctx, false);
    CGContextSetAllowsFontSubpixelPositioning(ctx, true);

    [self renderInContext:ctx];

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!img) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.contentsScale = scale;
    self.layer.contents = (__bridge id)img;
    [CATransaction commit];
    CGImageRelease(img);
}

- (void)renderInContext:(CGContextRef)ctx {
    NSRect bounds = self.bounds;
    NSAppearance *app = self.effectiveAppearance ?: [NSAppearance currentDrawingAppearance];
    BOOL isDark = [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
                   isEqualToString:NSAppearanceNameDarkAqua];
    CGFloat bw = isDark ? 1.0 : 0.0;

    // 1. Outer popover card (matching BasicTimer dark/light glass styling)
    CGContextSetRGBFillColor(ctx, isDark ? 0.145 : 0.975, isDark ? 0.145 : 0.975, isDark ? 0.157 : 0.985, 0.97);
    qb_fill_rrect(ctx, NSInsetRect(bounds, 0.5, 0.5), 12.0);

    CGContextSetRGBStrokeColor(ctx, bw, bw, bw, isDark ? 0.16 : 0.12);
    qb_stroke_rrect(ctx, NSInsetRect(bounds, 0.5, 0.5), 12.0, 1.0);

    if (isDark) {
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.05);
        qb_stroke_rrect(ctx, NSInsetRect(bounds, 1.5, 1.5), 11.0, 1.0);
    }

    // Palette
    CGColorRef fg       = CGColorCreateSRGB(bw, bw, bw, isDark ? 0.96 : 0.90);
    CGColorRef secFG    = CGColorCreateSRGB(bw, bw, bw, isDark ? 0.64 : 0.58);
    CGColorRef mutedFG  = CGColorCreateSRGB(bw, bw, bw, isDark ? 0.42 : 0.44);
    CGColorRef whiteCG  = CGColorCreateSRGB(1.0, 1.0, 1.0, 1.0);
    CGColorRef blueCG   = CGColorCreateSRGB(0.04, 0.52, 1.0, 1.0);
    CGColorRef greenCG  = CGColorCreateSRGB(0.19, isDark ? 0.82 : 0.72, 0.35, 1.0);
    CGColorRef amberCG  = CGColorCreateSRGB(1.0, isDark ? 0.62 : 0.54, 0.04, 1.0);
    CGColorRef redCG    = CGColorCreateSRGB(1.0, isDark ? 0.271 : 0.231, isDark ? 0.227 : 0.188, 1.0);
    CGColorRef indigoCG = CGColorCreateSRGB(isDark ? 0.46 : 0.35, isDark ? 0.45 : 0.34, 0.96, 1.0);

    NSFont *bigFont   = [NSFont monospacedDigitSystemFontOfSize:19.0 weight:NSFontWeightSemibold];
    NSFont *pillFont  = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
    NSFont *boldPill  = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightSemibold];
    NSFont *smallFont = [NSFont monospacedDigitSystemFontOfSize:10.0 weight:NSFontWeightRegular];

    CTFontRef ctBig   = (__bridge CTFontRef)bigFont;
    CTFontRef ctPill  = (__bridge CTFontRef)pillFont;
    CTFontRef ctBold  = (__bridge CTFontRef)boldPill;
    CTFontRef ctSmall = (__bridge CTFontRef)smallFont;

    // 2. Header row: large dB readout + status pill + action icons
    char dbBuf[16];
    if (_snap.hasReading) {
        snprintf(dbBuf, sizeof(dbBuf), "%d dB", (int)llround(_snap.fastDBA));
    } else {
        strlcpy(dbBuf, "-- dB", sizeof(dbBuf));
    }
    CGColorRef dbColor = fg;
    if (_snap.monitorState == QBMonitorStateWarning) dbColor = redCG;
    else if (_snap.monitorState == QBMonitorStateElevated) dbColor = amberCG;
    else if (!_snap.hasReading) dbColor = mutedFG;

    qb_draw_text(ctx, dbBuf, 12.0, 314.0, ctBig, dbColor);

    // Status pill right next to readout
    char statusBuf[28];
    CGColorRef badgeTint = secFG;
    CGFloat badgeAlpha = isDark ? 0.14 : 0.08;
    if (_snap.permissionStatus != QBMicPermissionAuthorized) {
        strlcpy(statusBuf, "Mic Needed", sizeof(statusBuf));
        badgeTint = amberCG;
        badgeAlpha = 0.22;
    } else if (_snap.monitorState == QBMonitorStateWarning) {
        strlcpy(statusBuf, "Too Loud", sizeof(statusBuf));
        badgeTint = redCG;
        badgeAlpha = 0.24;
    } else if (_snap.monitorState == QBMonitorStateSnoozed) {
        int mins = (_snap.snoozeRemainingSec + 59) / 60;
        if (mins < 1) mins = 1;
        snprintf(statusBuf, sizeof(statusBuf), "Snoozed %dm", mins);
        badgeTint = amberCG;
        badgeAlpha = 0.18;
    } else if (_snap.monitorState == QBMonitorStateStandby) {
        if (_snap.standbyReason == QBStandbyReasonHeadphones) {
            strlcpy(statusBuf, "Headphones", sizeof(statusBuf));
        } else if (_snap.standbyReason == QBStandbyReasonOutputMuted) {
            strlcpy(statusBuf, "Muted", sizeof(statusBuf));
        } else {
            strlcpy(statusBuf, "Standby", sizeof(statusBuf));
        }
    } else if (_snap.autoVolumeEnabled && (_snap.autoVolumeDucking || _snap.autoVolumeBoosting) && _snap.outputVolumePercent >= 0) {
        snprintf(statusBuf, sizeof(statusBuf), _snap.autoVolumeDucking ? "Auto \xE2\x86\x93 %d%%" : "Auto \xE2\x86\x91 %d%%",
                 _snap.outputVolumePercent);
        badgeTint = blueCG;
        badgeAlpha = 0.22;
    } else if (_snap.monitorState == QBMonitorStateElevated) {
        if (_snap.autoVolumeEnabled && _snap.canControlVolume &&
            !_snap.autoVolumeAtFloor && !_snap.autoVolumeManualPaused) {
            strlcpy(statusBuf, "Auto Vol", sizeof(statusBuf));
            badgeTint = blueCG;
            badgeAlpha = 0.20;
        } else {
            strlcpy(statusBuf, "Rising", sizeof(statusBuf));
            badgeTint = amberCG;
            badgeAlpha = 0.20;
        }
    } else {
        strlcpy(statusBuf, _snap.alwaysOnMode ? "Always On" : "Listening", sizeof(statusBuf));
        badgeTint = greenCG;
        badgeAlpha = 0.18;
    }

    CGFloat stW = qb_measure_text(statusBuf, ctBold) + 14.0;
    if (stW > 98.0) stW = 98.0;
    NSRect statusRect = NSMakeRect(80.0, 311.0, stW, 19.0);
    qb_fill_alpha_rrect(ctx, badgeTint, badgeAlpha, statusRect, 9.5);
    qb_draw_centered(ctx, statusBuf, statusRect, ctBold, badgeTint);

    // Header vector icon buttons: Lower Volume, Snooze, Quit
    BOOL isSnoozed = (_snap.monitorState == QBMonitorStateSnoozed);
    if (_hoveredHit == kQBHitLowerVol && _snap.canControlVolume) {
        qb_fill_tint(ctx, isDark, 0.12, 0.07, kLowerVolRect, 7.0);
    } else if (_hoveredHit == kQBHitSnooze) {
        qb_fill_tint(ctx, isDark, 0.12, 0.07, kSnoozeBtnRect, 7.0);
    } else if (_hoveredHit == kQBHitQuit) {
        qb_fill_alpha_rrect(ctx, redCG, isDark ? 0.22 : 0.14, kQuitBtnRect, 7.0);
    }

    CGColorRef volCol = _volFlash ? greenCG : (!_snap.canControlVolume ? mutedFG : (_hoveredHit == kQBHitLowerVol ? fg : secFG));
    qb_draw_speaker_down(ctx, CGPointMake(NSMidX(kLowerVolRect), NSMidY(kLowerVolRect)), volCol);

    CGColorRef snoozeCol = isSnoozed ? amberCG : (_hoveredHit == kQBHitSnooze ? fg : secFG);
    qb_draw_bell(ctx, CGPointMake(NSMidX(kSnoozeBtnRect), NSMidY(kSnoozeBtnRect)), snoozeCol, isSnoozed);

    CGColorRef quitCol = (_hoveredHit == kQBHitQuit) ? redCG : secFG;
    qb_draw_quit(ctx, CGPointMake(NSMidX(kQuitBtnRect), NSMidY(kQuitBtnRect)), quitCol);

    // 3. Live Acoustic Meter Bar OR Microphone Permission CTA
    if (_snap.permissionStatus != QBMicPermissionAuthorized) {
        qb_fill_alpha_rrect(ctx, blueCG, (_hoveredHit == kQBHitPermission) ? 1.0 : 0.88, kPermBtnRect, 7.0);
        const char *cta = (_snap.permissionStatus == QBMicPermissionDenied)
            ? "Open Microphone Settings…"
            : "Allow Microphone Access";
        qb_draw_centered(ctx, cta, kPermBtnRect, ctBold, whiteCG);
    } else {
        // Track (30 dB to 90 dB display scale)
        qb_fill_tint(ctx, isDark, 0.12, 0.08, kMeterBarRect, 5.0);

        if (_snap.hasReading) {
            CGFloat norm = (CGFloat)((_snap.fastDBA - 30.0) / 60.0);
            if (norm < 0.0) norm = 0.0;
            if (norm > 1.0) norm = 1.0;
            CGFloat fillW = norm * kMeterBarRect.size.width;
            if (fillW > 0.0) {
                if (fillW < 6.0) fillW = 6.0;
                CGColorRef fillCol = greenCG;
                if (_snap.fastDBA >= (double)_snap.activeThresholdDB) {
                    fillCol = redCG;
                } else if (_snap.fastDBA >= (double)_snap.activeThresholdDB - 6.0) {
                    fillCol = amberCG;
                }
                CGContextSetFillColorWithColor(ctx, fillCol);
                qb_fill_rrect(ctx, NSMakeRect(kMeterBarRect.origin.x, kMeterBarRect.origin.y, fillW, kMeterBarRect.size.height), 5.0);
            }
        }

        // Subtle average marker dot/tick on the live meter bar
        if (_snap.hasAvgReading) {
            CGFloat avgNorm = (CGFloat)((_snap.avgDBA - 30.0) / 60.0);
            if (avgNorm < 0.0) avgNorm = 0.0;
            if (avgNorm > 1.0) avgNorm = 1.0;
            CGFloat avgX = round(kMeterBarRect.origin.x + avgNorm * kMeterBarRect.size.width) - 1.5;
            CGContextSetFillColorWithColor(ctx, blueCG);
            qb_fill_rrect(ctx, NSMakeRect(avgX, kMeterBarRect.origin.y + 1.0, 3.0, kMeterBarRect.size.height - 2.0), 1.5);
        }

        // Crisp threshold pin marker on the meter bar
        CGFloat limNorm = (CGFloat)(((double)_snap.activeThresholdDB - 30.0) / 60.0);
        if (limNorm < 0.0) limNorm = 0.0;
        if (limNorm > 1.0) limNorm = 1.0;
        CGFloat pinX = round(kMeterBarRect.origin.x + limNorm * kMeterBarRect.size.width) - 1.0;
        CGContextSetFillColorWithColor(ctx, fg);
        qb_fill_rrect(ctx, NSMakeRect(pinX, kMeterBarRect.origin.y - 2.0, 2.0, kMeterBarRect.size.height + 4.0), 1.0);
    }

    // 3b. Rolling Average Row: [ Avg 1m · 51 dB ]  [ Bar: Live / Avg ]
    {
        BOOL avgHov = (_hoveredHit == kQBHitAvgWindow);
        qb_fill_pill_bg(ctx, isDark, avgHov, kAvgWindowRect, 6.5);

        char winLbl[8];
        qb_format_avg_window(_snap.avgWindowSec, winLbl);
        char avgBuf[32];
        CGColorRef avgTextCol = avgHov ? fg : secFG;
        if (_snap.hasAvgReading) {
            int roundedAvg = (int)llround(_snap.avgDBA);
            snprintf(avgBuf, sizeof(avgBuf), "Avg %s \xC2\xB7 %d dB", winLbl, roundedAvg);
            if (_snap.avgDBA >= (double)_snap.activeThresholdDB) {
                avgTextCol = redCG;
            } else if (_snap.avgDBA >= (double)_snap.activeThresholdDB - 5.0) {
                avgTextCol = amberCG;
            } else {
                avgTextCol = fg;
            }
        } else {
            snprintf(avgBuf, sizeof(avgBuf), "Avg %s \xC2\xB7 -- dB", winLbl);
        }
        qb_draw_centered(ctx, avgBuf, kAvgWindowRect, (_snap.hasAvgReading ? ctBold : ctPill), avgTextCol);

        BOOL barAvg = _snap.menuBarShowsAvg;
        BOOL barHov = (_hoveredHit == kQBHitBarSource);
        if (barAvg) {
            qb_fill_alpha_rrect(ctx, blueCG, isDark ? 0.24 : 0.16, kBarSourceRect, 6.5);
            qb_stroke_alpha_rrect(ctx, blueCG, 0.55, NSInsetRect(kBarSourceRect, 0.5, 0.5), 6.5, 1.0);
        } else {
            qb_fill_pill_bg(ctx, isDark, barHov, kBarSourceRect, 6.5);
        }
        qb_draw_centered(ctx, barAvg ? "Bar: Avg" : "Bar: Live", kBarSourceRect,
                         barAvg ? ctBold : ctPill, barAvg ? blueCG : (barHov ? fg : secFG));
    }

    // 4. Custom Threshold Label + Slider (35 - 90 dB)
    const char *limTitle;
    CGColorRef limTitleCol;
    if (_snap.quietHoursActiveNow) {
        limTitle = "Night Limit Active";
        limTitleCol = indigoCG;
    } else if (_snap.nightOverrideActive) {
        limTitle = "Night Overridden";
        limTitleCol = amberCG;
    } else {
        limTitle = "Noise Limit";
        limTitleCol = secFG;
    }
    qb_draw_text(ctx, limTitle, 12.0, 239.0, ctPill, limTitleCol);

    char limVal[24];
    if ((_snap.quietHoursActiveNow || _snap.nightOverrideActive) &&
        _snap.activeThresholdDB != _snap.baseThresholdDB) {
        snprintf(limVal, sizeof(limVal), "%d dB (Day %d)", _snap.activeThresholdDB, _snap.baseThresholdDB);
    } else {
        snprintf(limVal, sizeof(limVal), "%d dB", _snap.activeThresholdDB);
    }
    CGFloat lvW = qb_measure_text(limVal, ctBold);
    qb_draw_text(ctx, limVal, 264.0 - lvW, 239.0, ctBold, fg);

    // Slider track & fill (synced to activeThresholdDB, indigo during Night enforcement)
    CGColorRef activeAccent = _snap.quietHoursActiveNow ? indigoCG : blueCG;
    qb_fill_tint(ctx, isDark, 0.16, 0.12, kSliderTrackRect, 2.0);

    CGFloat sliderNorm = (CGFloat)(_snap.activeThresholdDB - kQBMinThresholdDB) /
                         (CGFloat)(kQBMaxThresholdDB - kQBMinThresholdDB);
    if (sliderNorm < 0.0) sliderNorm = 0.0;
    if (sliderNorm > 1.0) sliderNorm = 1.0;

    CGFloat knobX = kSliderTrackRect.origin.x + sliderNorm * kSliderTrackRect.size.width;
    CGContextSetFillColorWithColor(ctx, activeAccent);
    qb_fill_rrect(ctx, NSMakeRect(kSliderTrackRect.origin.x, kSliderTrackRect.origin.y,
                                  MAX(4.0, knobX - kSliderTrackRect.origin.x), kSliderTrackRect.size.height), 2.0);

    // Subtle saved Daytime limit marker tick when active limit differs from saved Daytime limit
    if (_snap.activeThresholdDB != _snap.baseThresholdDB) {
        CGFloat dayNorm = (CGFloat)(_snap.baseThresholdDB - kQBMinThresholdDB) /
                          (CGFloat)(kQBMaxThresholdDB - kQBMinThresholdDB);
        if (dayNorm < 0.0) dayNorm = 0.0;
        if (dayNorm > 1.0) dayNorm = 1.0;
        CGFloat dayX = round(kSliderTrackRect.origin.x + dayNorm * kSliderTrackRect.size.width) - 1.0;
        qb_fill_tint(ctx, isDark, 0.36, 0.28,
                     NSMakeRect(dayX, kSliderTrackRect.origin.y - 2.0, 2.0, kSliderTrackRect.size.height + 4.0), 1.0);
    }

    // Slider thumb
    CGFloat knobR = (_draggingSlider || _hoveredHit == kQBHitSlider) ? 6.5 : 5.5;
    CGContextSetFillColorWithColor(ctx, whiteCG);
    CGContextAddArc(ctx, knobX, NSMidY(kSliderTrackRect), knobR, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);
    CGContextSetStrokeColorWithColor(ctx, activeAccent);
    CGContextSetLineWidth(ctx, 1.5);
    CGContextAddArc(ctx, knobX, NSMidY(kSliderTrackRect), knobR, 0, 2.0 * M_PI, 0);
    CGContextStrokePath(ctx);

    // 5. 3 Quick Preset Pills (Night 55 / Apt 65 / Day 75)
    static const int kPresetVals[3] = { kQBPresetNightDB, kQBPresetApartmentDB, kQBPresetDaytimeDB };
    static const char *const kPresetTitles[3] = { "Night \xC2\xB7 55", "Apt \xC2\xB7 65", "Day \xC2\xB7 75" };
    for (int i = 0; i < 3; i++) {
        BOOL selected = (_snap.activeThresholdDB == kPresetVals[i]);
        BOOL hovered = (_hoveredHit == (kQBHitPresetNight + i));
        if (selected) {
            qb_fill_alpha_rrect(ctx, activeAccent, isDark ? 0.24 : 0.16, kPresetRects[i], 6.5);
            qb_stroke_alpha_rrect(ctx, activeAccent, 0.55, NSInsetRect(kPresetRects[i], 0.5, 0.5), 6.5, 1.0);
        } else {
            qb_fill_pill_bg(ctx, isDark, hovered, kPresetRects[i], 6.5);
        }
        qb_draw_centered(ctx, kPresetTitles[i], kPresetRects[i],
                         selected ? ctBold : ctPill, selected ? activeAccent : (hovered ? fg : secFG));
    }

    // 5b. Dedicated Auto Volume Toggle Row (Bidirectional Auto-Leveler)
    {
        BOOL avOn = _snap.autoVolumeEnabled;
        BOOL avActive = avOn && (_snap.autoVolumeDucking || _snap.autoVolumeBoosting);
        BOOL avHov = (_hoveredHit == kQBHitAutoVol);
        if (avActive) {
            qb_fill_alpha_rrect(ctx, blueCG, isDark ? 0.20 : 0.13, kAutoVolRect, 6.5);
        } else {
            qb_fill_pill_bg(ctx, isDark, avHov, kAutoVolRect, 6.5);
        }

        CGFloat capH = CTFontGetCapHeight(ctPill);
        CGFloat textY = kAutoVolRect.origin.y + floor((kAutoVolRect.size.height - capH) * 0.5) + 0.5;
        qb_draw_text(ctx, "Auto Volume", kAutoVolRect.origin.x + 10.0, textY,
                     avOn ? ctBold : ctPill, (avOn || avHov) ? fg : secFG);

        CGFloat swW = 26.0, swH = 14.0;
        NSRect swRect = NSMakeRect(NSMaxX(kAutoVolRect) - 10.0 - swW,
                                   kAutoVolRect.origin.y + (kAutoVolRect.size.height - swH) * 0.5,
                                   swW, swH);

        if (avOn) {
            char avStatus[24] = {0};
            CGColorRef avCol = secFG;
            CTFontRef avFont = ctSmall;
            if (!_snap.canControlVolume) {
                strlcpy(avStatus, "No Vol Ctrl", sizeof(avStatus));
                avCol = mutedFG;
            } else if (_snap.autoVolumeAtFloor) {
                strlcpy(avStatus, "Floor 5%", sizeof(avStatus));
                avCol = amberCG;
                avFont = ctBold;
            } else if (_snap.autoVolumeManualPaused) {
                strlcpy(avStatus, "Paused", sizeof(avStatus));
                avCol = amberCG;
                avFont = ctPill;
            } else if (_snap.autoVolumeDucking && _snap.outputVolumePercent >= 0) {
                snprintf(avStatus, sizeof(avStatus), "\xE2\x86\x93 %d%%", _snap.outputVolumePercent);
                avCol = blueCG;
                avFont = ctBold;
            } else if (_snap.autoVolumeBoosting && _snap.outputVolumePercent >= 0) {
                snprintf(avStatus, sizeof(avStatus), "\xE2\x86\x91 %d%%", _snap.outputVolumePercent);
                avCol = blueCG;
                avFont = ctBold;
            } else if (_snap.autoVolumeSilenceStalled) {
                strlcpy(avStatus, "Silent", sizeof(avStatus));
                avCol = mutedFG;
            } else if (_snap.autoVolumeAtCeiling) {
                strlcpy(avStatus, "Max 80%", sizeof(avStatus));
                avCol = mutedFG;
            }
            if (avStatus[0]) {
                CGFloat swTextW = qb_measure_text(avStatus, avFont);
                CGFloat stCapH = CTFontGetCapHeight(avFont);
                CGFloat stY = kAutoVolRect.origin.y + floor((kAutoVolRect.size.height - stCapH) * 0.5) + 0.5;
                qb_draw_text(ctx, avStatus, NSMinX(swRect) - 8.0 - swTextW, stY, avFont, avCol);
            }
        }

        qb_draw_switch(ctx, swRect, avOn, YES, avActive ? blueCG : greenCG, whiteCG, isDark);
    }

    // 6. Monitor Mode Segmented Pill (Auto vs Always On)
    NSRect segBg = NSMakeRect(12.0, 126.0, 252.0, 24.0);
    qb_fill_pill_bg(ctx, isDark, NO, segBg, 7.0);

    NSRect activeSeg = _snap.alwaysOnMode ? kModeAlwaysRect : kModeAutoRect;
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, isDark ? 0.16 : 0.92);
    qb_fill_rrect(ctx, NSInsetRect(activeSeg, 1.5, 1.5), 5.5);

    qb_draw_centered(ctx, "Auto (Playing)", kModeAutoRect,
                     !_snap.alwaysOnMode ? ctBold : ctPill,
                     !_snap.alwaysOnMode ? fg : (_hoveredHit == kQBHitModeAuto ? fg : secFG));
    qb_draw_centered(ctx, "Always On", kModeAlwaysRect,
                     _snap.alwaysOnMode ? ctBold : ctPill,
                     _snap.alwaysOnMode ? fg : (_hoveredHit == kQBHitModeAlways ? fg : secFG));

    // 7. Night Quiet Hours Row
    {
        BOOL qOn = _snap.quietHoursEnabled;
        BOOL qHov = (_hoveredHit == kQBHitQuietToggle);
        if (qOn) {
            qb_fill_alpha_rrect(ctx, indigoCG, isDark ? 0.24 : 0.15, kQuietToggleRect, 6.5);
        } else {
            qb_fill_pill_bg(ctx, isDark, qHov, kQuietToggleRect, 6.5);
        }
        qb_draw_centered(ctx, qOn ? "\xE2\x98\xBE Night Hours: On" : "\xE2\x98\xBE Night Hours: Off",
                         kQuietToggleRect, qOn ? ctBold : ctPill, qOn ? indigoCG : (qHov ? fg : secFG));

        BOOL rHov = (_hoveredHit == kQBHitQuietHours);
        qb_fill_pill_bg(ctx, isDark, rHov, kQuietRangeRect, 6.5);
        char rangeBuf[24];
        snprintf(rangeBuf, sizeof(rangeBuf), "%02d:00 \xE2\x80\x93 %02d:00", _snap.quietStartHour, _snap.quietEndHour);
        qb_draw_centered(ctx, rangeBuf, kQuietRangeRect, ctPill, qOn ? (rHov ? fg : secFG) : mutedFG);
    }

    // 8. Utility Row: Calibration Trim (- / +) + Test Banner
    {
        NSRect calOuter = NSMakeRect(12.0, 62.0, 148.0, 24.0);
        qb_fill_pill_bg(ctx, isDark, NO, calOuter, 6.5);

        if (_hoveredHit == kQBHitCalMinus) {
            qb_fill_tint(ctx, isDark, 0.14, 0.09, kCalMinusRect, 6.0);
        } else if (_hoveredHit == kQBHitCalPlus) {
            qb_fill_tint(ctx, isDark, 0.14, 0.09, kCalPlusRect, 6.0);
        }
        qb_draw_centered(ctx, "\xE2\x88\x92", kCalMinusRect, ctBold, _hoveredHit == kQBHitCalMinus ? fg : secFG);
        qb_draw_centered(ctx, "+", kCalPlusRect, ctBold, _hoveredHit == kQBHitCalPlus ? fg : secFG);

        char calBuf[24];
        if (_snap.calibrationTrimDB > 0) snprintf(calBuf, sizeof(calBuf), "Cal +%d dB", _snap.calibrationTrimDB);
        else snprintf(calBuf, sizeof(calBuf), "Cal %d dB", _snap.calibrationTrimDB);
        qb_draw_centered(ctx, calBuf, NSMakeRect(38.0, 62.0, 96.0, 24.0), ctPill, secFG);

        BOOL testHov = (_hoveredHit == kQBHitTestAlert);
        qb_fill_pill_bg(ctx, isDark, testHov, kTestRect, 6.5);
        qb_draw_centered(ctx, "Test Banner", kTestRect, ctPill, testHov ? fg : secFG);
    }

    // 8b. Dedicated Launch at Login Toggle Row
    {
        BOOL loginOn = _snap.launchAtLoginEnabled && _snap.launchAtLoginAvailable;
        BOOL needsApprove = _snap.launchAtLoginRequiresApproval && _snap.launchAtLoginAvailable;
        BOOL loginHov = (_hoveredHit == kQBHitLogin && _snap.launchAtLoginAvailable);
        qb_fill_pill_bg(ctx, isDark, loginHov, kLoginRect, 6.5);

        CGFloat capH = CTFontGetCapHeight(ctPill);
        CGFloat textY = kLoginRect.origin.y + floor((kLoginRect.size.height - capH) * 0.5) + 0.5;
        qb_draw_text(ctx, "Launch at Login", kLoginRect.origin.x + 10.0, textY,
                     loginOn ? ctBold : ctPill,
                     _snap.launchAtLoginAvailable ? ((loginOn || loginHov) ? fg : secFG) : mutedFG);

        if (needsApprove) {
            const char *appLbl = "Approve \xE2\x86\x97";
            CGFloat aw = qb_measure_text(appLbl, ctBold);
            qb_draw_text(ctx, appLbl, NSMaxX(kLoginRect) - 10.0 - aw, textY, ctBold, amberCG);
        } else {
            CGFloat swW = 26.0, swH = 14.0;
            NSRect swRect = NSMakeRect(NSMaxX(kLoginRect) - 10.0 - swW,
                                       kLoginRect.origin.y + (kLoginRect.size.height - swH) * 0.5,
                                       swW, swH);
            qb_draw_switch(ctx, swRect, loginOn, _snap.launchAtLoginAvailable, greenCG, whiteCG, isDark);
        }
    }

    // 9. Footer contextual hint + version
    char hintBuf[64];
    if (_volFlash) {
        snprintf(hintBuf, sizeof(hintBuf), "Volume lowered to %d%%", _volFlashPct);
    } else if (_hoveredHit == kQBHitLowerVol) {
        strlcpy(hintBuf, _snap.canControlVolume ? "Lower speaker volume (-15%)" : "Output volume not controllable", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitSnooze) {
        strlcpy(hintBuf, isSnoozed ? "Resume noise alerts" : "Snooze alerts for 15 min", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitQuit) {
        strlcpy(hintBuf, "Quit QuietBar", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitAvgWindow) {
        strlcpy(hintBuf, "Click to cycle avg window (30s / 1m / 5m)", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitBarSource) {
        strlcpy(hintBuf, _snap.menuBarShowsAvg ? "Menu bar shows rolling Avg (click for Live)" : "Menu bar shows Live dB (click for Avg)", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitSlider) {
        if (_snap.quietHoursActiveNow || _snap.nightOverrideActive) {
            strlcpy(hintBuf, "Drag to set limit for tonight", sizeof(hintBuf));
        } else {
            strlcpy(hintBuf, "Drag to set custom dBA limit", sizeof(hintBuf));
        }
    } else if (_hoveredHit == kQBHitPresetNight && _snap.nightOverrideActive) {
        snprintf(hintBuf, sizeof(hintBuf), "Resume %d dB Night limit", kQBPresetNightDB);
    } else if ((_hoveredHit == kQBHitPresetApt || _hoveredHit == kQBHitPresetDay) && _snap.quietHoursActiveNow) {
        strlcpy(hintBuf, "Override Night for tonight", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitAutoVol) {
        if (!_snap.autoVolumeEnabled) {
            strlcpy(hintBuf, "Auto-level quiet & loud speakers", sizeof(hintBuf));
        } else if (!_snap.canControlVolume) {
            strlcpy(hintBuf, "No output volume control", sizeof(hintBuf));
        } else if (_snap.autoVolumeManualPaused) {
            strlcpy(hintBuf, "Paused after manual volume change", sizeof(hintBuf));
        } else if (_snap.autoVolumeAtFloor) {
            strlcpy(hintBuf, "At 5% floor \xC2\xB7 banner fallback", sizeof(hintBuf));
        } else if (_snap.autoVolumeDucking && _snap.outputVolumePercent >= 0) {
            snprintf(hintBuf, sizeof(hintBuf), "Lowering loud audio (%d%%)", _snap.outputVolumePercent);
        } else if (_snap.autoVolumeBoosting && _snap.outputVolumePercent >= 0) {
            snprintf(hintBuf, sizeof(hintBuf), "Boosting quiet audio (%d%%)", _snap.outputVolumePercent);
        } else if (_snap.autoVolumeSilenceStalled) {
            strlcpy(hintBuf, "Waiting for audio (silent stream)", sizeof(hintBuf));
        } else if (_snap.autoVolumeAtCeiling) {
            strlcpy(hintBuf, "At max auto boost (80%)", sizeof(hintBuf));
        } else {
            int low = _snap.activeThresholdDB - (int)kQBAutoVolBoostOffsetDB;
            if (low < 25) low = 25;
            snprintf(hintBuf, sizeof(hintBuf), "Leveling around %d\xE2\x80\x93%d dB", low, _snap.activeThresholdDB);
        }
    } else if (_hoveredHit == kQBHitModeAuto) {
        strlcpy(hintBuf, "0% CPU standby when silent/headphones", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitModeAlways) {
        strlcpy(hintBuf, "Monitor room noise continuously", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitQuietToggle) {
        if (_snap.nightOverrideActive) {
            strlcpy(hintBuf, "Overridden tonight \xC2\xB7 click Off", sizeof(hintBuf));
        } else {
            snprintf(hintBuf, sizeof(hintBuf), "Auto-enforce %d dB during night", kQBPresetNightDB);
        }
    } else if (_hoveredHit == kQBHitQuietHours) {
        strlcpy(hintBuf, "Click: start hr · Right-click: end hr", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitCalMinus || _hoveredHit == kQBHitCalPlus) {
        strlcpy(hintBuf, "Trim room dBA offset (-25..+15 dB)", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitLogin) {
        if (_snap.launchAtLoginRequiresApproval) {
            strlcpy(hintBuf, "Approve in System Settings \xE2\x86\x92 Login Items", sizeof(hintBuf));
        } else {
            strlcpy(hintBuf, _snap.launchAtLoginEnabled ? "QuietBar starts at macOS login" : "Start QuietBar automatically at login", sizeof(hintBuf));
        }
    } else if (_hoveredHit == kQBHitTestAlert) {
        strlcpy(hintBuf, "Preview floating warning banner", sizeof(hintBuf));
    } else if (_hoveredHit == kQBHitUpdate) {
        if (_snap.updateState == QBUpdateStateAvailable) {
            strlcpy(hintBuf, "Open GitHub Releases to download", sizeof(hintBuf));
        } else {
            strlcpy(hintBuf, "Check GitHub Releases for updates", sizeof(hintBuf));
        }
    } else {
        const char *dev = _snap.outputDeviceName[0] ? _snap.outputDeviceName : "Speakers";
        if (_snap.nearFieldCompActive && _snap.outputVolumePercent >= 0) {
            snprintf(hintBuf, sizeof(hintBuf), "1m Room Est \xC2\xB7 Vol %d%%", _snap.outputVolumePercent);
        } else if (_snap.outputVolumePercent >= 0) {
            snprintf(hintBuf, sizeof(hintBuf), "%.20s \xC2\xB7 Vol %d%%", dev, _snap.outputVolumePercent);
        } else {
            snprintf(hintBuf, sizeof(hintBuf), "%.24s", dev);
        }
    }
    qb_draw_text(ctx, hintBuf, 12.0, 9.5, ctSmall, _volFlash ? greenCG : mutedFG);

    // Right footer: version & zero-overhead update checker
    char updBuf[28];
    CGColorRef updCol = (_hoveredHit == kQBHitUpdate) ? blueCG : mutedFG;
    CTFontRef updFont = ctSmall;
    if (_snap.updateState == QBUpdateStateChecking) {
        strlcpy(updBuf, "Checking\xE2\x80\xA6", sizeof(updBuf));
        updCol = secFG;
    } else if (_snap.updateState == QBUpdateStateUpToDate) {
        strlcpy(updBuf, "Up to date", sizeof(updBuf));
        updCol = greenCG;
    } else if (_snap.updateState == QBUpdateStateAvailable && _snap.latestVersion[0]) {
        snprintf(updBuf, sizeof(updBuf), "Update %s \xE2\x86\x97", _snap.latestVersion);
        updCol = blueCG;
        updFont = ctBold;
    } else if (_snap.updateState == QBUpdateStateOffline) {
        strlcpy(updBuf, "Offline \xC2\xB7 Retry", sizeof(updBuf));
        updCol = amberCG;
    } else {
        snprintf(updBuf, sizeof(updBuf), "%s \xC2\xB7 Update", _snap.versionText);
    }
    CGFloat updW = qb_measure_text(updBuf, updFont);
    qb_draw_text(ctx, updBuf, 264.0 - updW, 9.5, updFont, updCol);

    CGColorRelease(fg);
    CGColorRelease(secFG);
    CGColorRelease(mutedFG);
    CGColorRelease(whiteCG);
    CGColorRelease(blueCG);
    CGColorRelease(greenCG);
    CGColorRelease(amberCG);
    CGColorRelease(redCG);
    CGColorRelease(indigoCG);
}

// -----------------------------------------------------------------------------
// Hit Testing & Mouse / Keyboard Handling
// -----------------------------------------------------------------------------

- (int)hitTargetAtPoint:(NSPoint)pt {
    if (NSPointInRect(pt, kLowerVolRect)) return kQBHitLowerVol;
    if (NSPointInRect(pt, kSnoozeBtnRect)) return kQBHitSnooze;
    if (NSPointInRect(pt, kQuitBtnRect)) return kQBHitQuit;
    if (_snap.permissionStatus != QBMicPermissionAuthorized && NSPointInRect(pt, kPermBtnRect)) {
        return kQBHitPermission;
    }
    if (NSPointInRect(pt, kAvgWindowRect)) return kQBHitAvgWindow;
    if (NSPointInRect(pt, kBarSourceRect)) return kQBHitBarSource;
    if (NSPointInRect(pt, kSliderHitRect)) return kQBHitSlider;
    for (int i = 0; i < 3; i++) {
        if (NSPointInRect(pt, kPresetRects[i])) return kQBHitPresetNight + i;
    }
    if (NSPointInRect(pt, kAutoVolRect)) return kQBHitAutoVol;
    if (NSPointInRect(pt, kModeAutoRect)) return kQBHitModeAuto;
    if (NSPointInRect(pt, kModeAlwaysRect)) return kQBHitModeAlways;
    if (NSPointInRect(pt, kQuietToggleRect)) return kQBHitQuietToggle;
    if (NSPointInRect(pt, kQuietRangeRect)) return kQBHitQuietHours;
    if (NSPointInRect(pt, kCalMinusRect)) return kQBHitCalMinus;
    if (NSPointInRect(pt, kCalPlusRect)) return kQBHitCalPlus;
    if (NSPointInRect(pt, kLoginRect)) return kQBHitLogin;
    if (NSPointInRect(pt, kTestRect)) return kQBHitTestAlert;
    if (NSPointInRect(pt, kUpdateRect)) return kQBHitUpdate;
    return kQBHitNone;
}

- (int)thresholdForSliderX:(CGFloat)x {
    CGFloat norm = (x - kSliderTrackRect.origin.x) / kSliderTrackRect.size.width;
    if (norm < 0.0) norm = 0.0;
    if (norm > 1.0) norm = 1.0;
    int db = (int)llround((double)kQBMinThresholdDB + norm * (double)(kQBMaxThresholdDB - kQBMinThresholdDB));
    return qb_clamp_threshold_db(db);
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    int next = [self hitTargetAtPoint:pt];
    if (next != _hoveredHit) {
        _hoveredHit = next;
        [self renderContents];
    }
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (_hoveredHit != kQBHitNone) {
        _hoveredHit = kQBHitNone;
        [self renderContents];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    int hit = [self hitTargetAtPoint:pt];
    BOOL altOrCtrl = ((event.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagControl)) != 0);

    if (hit == kQBHitSlider) {
        _draggingSlider = YES;
        int db = [self thresholdForSliderX:pt.x];
        if (db != _snap.activeThresholdDB) {
            [self.delegate popoverDidSetThresholdDB:db];
        } else {
            [self renderContents];
        }
        return;
    }

    switch (hit) {
        case kQBHitLowerVol:
            if (_snap.canControlVolume) [self.delegate popoverDidRequestLowerVolume];
            break;
        case kQBHitSnooze:
            [self.delegate popoverDidToggleSnooze];
            break;
        case kQBHitQuit:
            [self.delegate popoverDidRequestQuit];
            break;
        case kQBHitPermission:
            [self.delegate popoverDidRequestMicPermission];
            break;
        case kQBHitAvgWindow:
            [self.delegate popoverDidCycleAvgWindow];
            break;
        case kQBHitBarSource:
            [self.delegate popoverDidToggleMenuBarShowsAvg];
            break;
        case kQBHitPresetNight:
            [self.delegate popoverDidSelectPresetDB:kQBPresetNightDB];
            break;
        case kQBHitPresetApt:
            [self.delegate popoverDidSelectPresetDB:kQBPresetApartmentDB];
            break;
        case kQBHitPresetDay:
            [self.delegate popoverDidSelectPresetDB:kQBPresetDaytimeDB];
            break;
        case kQBHitAutoVol:
            [self.delegate popoverDidToggleAutoVolume];
            break;
        case kQBHitModeAuto:
            [self.delegate popoverDidSetAlwaysOn:NO];
            break;
        case kQBHitModeAlways:
            [self.delegate popoverDidSetAlwaysOn:YES];
            break;
        case kQBHitQuietToggle:
            [self.delegate popoverDidToggleQuietHours];
            break;
        case kQBHitQuietHours:
            if (altOrCtrl) [self.delegate popoverDidCycleQuietEndHour];
            else [self.delegate popoverDidCycleQuietStartHour];
            break;
        case kQBHitCalMinus:
            [self.delegate popoverDidAdjustCalibrationBy:-1];
            break;
        case kQBHitCalPlus:
            [self.delegate popoverDidAdjustCalibrationBy:+1];
            break;
        case kQBHitLogin:
            if (_snap.launchAtLoginAvailable) [self.delegate popoverDidToggleLaunchAtLogin];
            break;
        case kQBHitTestAlert:
            [self.delegate popoverDidRequestTestAlert];
            break;
        case kQBHitUpdate:
            [self.delegate popoverDidRequestUpdateAction];
            break;
        default:
            break;
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    int hit = [self hitTargetAtPoint:pt];
    if (hit == kQBHitQuietHours) {
        [self.delegate popoverDidCycleQuietEndHour];
    }
}

- (void)mouseDragged:(NSEvent *)event {
    if (!_draggingSlider) return;
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    int db = [self thresholdForSliderX:pt.x];
    if (db != _snap.activeThresholdDB) {
        [self.delegate popoverDidSetThresholdDB:db];
    }
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    if (_draggingSlider) {
        _draggingSlider = NO;
        [self renderContents];
    }
}

- (void)keyDown:(NSEvent *)event {
    unsigned short keyCode = event.keyCode;
    NSString *chars = event.charactersIgnoringModifiers.lowercaseString;

    if (keyCode == 53) { // Esc
        [self.delegate popoverDidRequestClose];
        return;
    }
    if (keyCode == 126 || keyCode == 124) { // Up / Right
        [self.delegate popoverDidSetThresholdDB:qb_clamp_threshold_db(_snap.activeThresholdDB + 1)];
        return;
    }
    if (keyCode == 125 || keyCode == 123) { // Down / Left
        [self.delegate popoverDidSetThresholdDB:qb_clamp_threshold_db(_snap.activeThresholdDB - 1)];
        return;
    }
    if ([chars isEqualToString:@"q"]) {
        [self.delegate popoverDidRequestQuit];
        return;
    }
    if ([chars isEqualToString:@"s"]) {
        [self.delegate popoverDidToggleSnooze];
        return;
    }
    if ([chars isEqualToString:@"t"]) {
        [self.delegate popoverDidRequestTestAlert];
        return;
    }
    if ([chars isEqualToString:@"a"]) {
        [self.delegate popoverDidCycleAvgWindow];
        return;
    }
    if ([chars isEqualToString:@"m"]) {
        [self.delegate popoverDidToggleMenuBarShowsAvg];
        return;
    }
    if ([chars isEqualToString:@"l"]) {
        if (_snap.launchAtLoginAvailable) [self.delegate popoverDidToggleLaunchAtLogin];
        return;
    }
    if ([chars isEqualToString:@"v"]) {
        [self.delegate popoverDidToggleAutoVolume];
        return;
    }
    if ([chars isEqualToString:@"1"]) {
        [self.delegate popoverDidSelectPresetDB:kQBPresetNightDB];
        return;
    }
    if ([chars isEqualToString:@"2"]) {
        [self.delegate popoverDidSelectPresetDB:kQBPresetApartmentDB];
        return;
    }
    if ([chars isEqualToString:@"3"]) {
        [self.delegate popoverDidSelectPresetDB:kQBPresetDaytimeDB];
        return;
    }
}

@end
