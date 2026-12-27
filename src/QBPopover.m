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
        strlcpy(_snap.versionText, "v1.1.0", sizeof(_snap.versionText));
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
                 snap->autoVolumeAtFloor == _snap.autoVolumeAtFloor &&
                 snap->autoVolumeManualPaused == _snap.autoVolumeManualPaused &&
                 snap->autoVolumeCeilingPercent == _snap.autoVolumeCeilingPercent &&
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
// Pure CoreText & Vector Drawing Helpers
// -----------------------------------------------------------------------------

- (CGFloat)measureText:(const char *)utf8 font:(CTFontRef)font {
    if (!utf8 || !utf8[0]) return 0.0;
    CFStringRef str = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    if (!str) return 0.0;
    const void *keys[1] = { kCTFontAttributeName };
    const void *vals[1] = { font };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 1,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef astr = CFAttributedStringCreate(kCFAllocatorDefault, str, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(astr);
    CGFloat w = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    CFRelease(astr);
    CFRelease(attrs);
    CFRelease(str);
    return w;
}

- (void)drawText:(const char *)utf8 atPoint:(NSPoint)pt font:(CTFontRef)font color:(CGColorRef)color inContext:(CGContextRef)ctx {
    if (!utf8 || !utf8[0] || !ctx) return;
    CFStringRef str = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    if (!str) return;
    const void *keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    const void *vals[2] = { font, color };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 2,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef astr = CFAttributedStringCreate(kCFAllocatorDefault, str, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(astr);
    CGContextSetTextPosition(ctx, pt.x, pt.y);
    CTLineDraw(line, ctx);
    CFRelease(line);
    CFRelease(astr);
    CFRelease(attrs);
    CFRelease(str);
}

- (void)drawCenteredText:(const char *)utf8 inRect:(NSRect)rect font:(CTFontRef)font color:(CGColorRef)color inContext:(CGContextRef)ctx {
    CGFloat w = [self measureText:utf8 font:font];
    CGFloat capH = CTFontGetCapHeight(font);
    CGFloat x = rect.origin.x + floor((rect.size.width - w) * 0.5);
    CGFloat y = rect.origin.y + floor((rect.size.height - capH) * 0.5) + 0.5;
    [self drawText:utf8 atPoint:NSMakePoint(x, y) font:font color:color inContext:ctx];
}

- (void)fillRoundedRect:(NSRect)r radius:(CGFloat)rad inContext:(CGContextRef)ctx {
    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
    CGContextAddPath(ctx, p);
    CGContextFillPath(ctx);
    CGPathRelease(p);
}

- (void)strokeRoundedRect:(NSRect)r radius:(CGFloat)rad width:(CGFloat)lw inContext:(CGContextRef)ctx {
    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
    CGContextSetLineWidth(ctx, lw);
    CGContextAddPath(ctx, p);
    CGContextStrokePath(ctx);
    CGPathRelease(p);
}

- (void)drawSwitchInRect:(NSRect)swRect on:(BOOL)on avail:(BOOL)avail onCol:(CGColorRef)onCol white:(CGColorRef)white dark:(BOOL)isDark ctx:(CGContextRef)ctx {
    if (on) {
        CGContextSetFillColorWithColor(ctx, onCol);
    } else {
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                 avail ? (isDark ? 0.22 : 0.18) : (isDark ? 0.10 : 0.08));
    }
    [self fillRoundedRect:swRect radius:7.0 inContext:ctx];

    CGFloat knobCX = on ? (NSMaxX(swRect) - 7.0) : (NSMinX(swRect) + 7.0);
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, avail ? 0.96 : 0.45);
    CGContextSetFillColorWithColor(ctx, white);
    CGContextAddArc(ctx, knobCX, NSMidY(swRect), 5.0, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);
}

- (void)drawSpeakerDownIcon:(CGContextRef)ctx center:(CGPoint)c color:(CGColorRef)color {
    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, color);
    CGContextSetStrokeColorWithColor(ctx, color);
    CGContextSetLineWidth(ctx, 1.35);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    // Compact speaker body on left
    CGContextMoveToPoint(ctx, c.x - 5.5, c.y - 2.0);
    CGContextAddLineToPoint(ctx, c.x - 3.0, c.y - 2.0);
    CGContextAddLineToPoint(ctx, c.x + 0.2, c.y - 4.6);
    CGContextAddLineToPoint(ctx, c.x + 0.2, c.y + 4.6);
    CGContextAddLineToPoint(ctx, c.x - 3.0, c.y + 2.0);
    CGContextAddLineToPoint(ctx, c.x - 5.5, c.y + 2.0);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    // Minus sign on right
    CGContextMoveToPoint(ctx, c.x + 2.5, c.y);
    CGContextAddLineToPoint(ctx, c.x + 6.0, c.y);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
}

- (void)drawBellIcon:(CGContextRef)ctx center:(CGPoint)c color:(CGColorRef)color slashed:(BOOL)slashed {
    CGContextSaveGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, color);
    CGContextSetFillColorWithColor(ctx, color);
    CGContextSetLineWidth(ctx, 1.35);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    // Simple bell dome
    CGContextMoveToPoint(ctx, c.x - 4.2, c.y - 2.6);
    CGContextAddLineToPoint(ctx, c.x + 4.2, c.y - 2.6);
    CGContextStrokePath(ctx);

    CGContextAddArc(ctx, c.x, c.y + 0.8, 3.2, 0, M_PI, 0);
    CGContextMoveToPoint(ctx, c.x - 3.2, c.y + 0.8);
    CGContextAddLineToPoint(ctx, c.x - 3.8, c.y - 2.6);
    CGContextMoveToPoint(ctx, c.x + 3.2, c.y + 0.8);
    CGContextAddLineToPoint(ctx, c.x + 3.8, c.y - 2.6);
    CGContextStrokePath(ctx);

    // Clapper dot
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

- (void)drawQuitIcon:(CGContextRef)ctx center:(CGPoint)c color:(CGColorRef)color {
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

    // 1. Outer popover card (matching BasicTimer dark/light glass styling)
    CGContextSetRGBFillColor(ctx, isDark ? 0.145 : 0.975, isDark ? 0.145 : 0.975, isDark ? 0.157 : 0.985, 0.97);
    [self fillRoundedRect:NSInsetRect(bounds, 0.5, 0.5) radius:12.0 inContext:ctx];

    CGContextSetRGBStrokeColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.16 : 0.12);
    [self strokeRoundedRect:NSInsetRect(bounds, 0.5, 0.5) radius:12.0 width:1.0 inContext:ctx];

    if (isDark) {
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.05);
        [self strokeRoundedRect:NSInsetRect(bounds, 1.5, 1.5) radius:11.0 width:1.0 inContext:ctx];
    }

    // Palette
    CGColorRef fg       = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.96 : 0.90);
    CGColorRef secFG    = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.64 : 0.58);
    CGColorRef mutedFG  = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.42 : 0.44);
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

    [self drawText:dbBuf atPoint:NSMakePoint(12.0, 314.0) font:ctBig color:dbColor inContext:ctx];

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
    } else if (_snap.autoVolumeEnabled && _snap.autoVolumeDucking && _snap.outputVolumePercent >= 0) {
        snprintf(statusBuf, sizeof(statusBuf), "Auto \xE2\x86\x93 %d%%", _snap.outputVolumePercent);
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

    CGFloat stW = [self measureText:statusBuf font:ctBold] + 14.0;
    if (stW > 98.0) stW = 98.0;
    NSRect statusRect = NSMakeRect(80.0, 311.0, stW, 19.0);
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, badgeAlpha);
    CGContextSetFillColorWithColor(ctx, badgeTint);
    [self fillRoundedRect:statusRect radius:9.5 inContext:ctx];
    CGContextRestoreGState(ctx);
    [self drawCenteredText:statusBuf inRect:statusRect font:ctBold color:badgeTint inContext:ctx];

    // Header vector icon buttons: Lower Volume, Snooze, Quit
    BOOL isSnoozed = (_snap.monitorState == QBMonitorStateSnoozed);
    if (_hoveredHit == kQBHitLowerVol && _snap.canControlVolume) {
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.12 : 0.07);
        [self fillRoundedRect:kLowerVolRect radius:7.0 inContext:ctx];
    } else if (_hoveredHit == kQBHitSnooze) {
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.12 : 0.07);
        [self fillRoundedRect:kSnoozeBtnRect radius:7.0 inContext:ctx];
    } else if (_hoveredHit == kQBHitQuit) {
        CGContextSetRGBFillColor(ctx, 1.0, 0.27, 0.23, isDark ? 0.22 : 0.14);
        [self fillRoundedRect:kQuitBtnRect radius:7.0 inContext:ctx];
    }

    CGColorRef volCol = _volFlash ? greenCG : (!_snap.canControlVolume ? mutedFG : (_hoveredHit == kQBHitLowerVol ? fg : secFG));
    [self drawSpeakerDownIcon:ctx center:CGPointMake(NSMidX(kLowerVolRect), NSMidY(kLowerVolRect)) color:volCol];

    CGColorRef snoozeCol = isSnoozed ? amberCG : (_hoveredHit == kQBHitSnooze ? fg : secFG);
    [self drawBellIcon:ctx center:CGPointMake(NSMidX(kSnoozeBtnRect), NSMidY(kSnoozeBtnRect)) color:snoozeCol slashed:isSnoozed];

    CGColorRef quitCol = (_hoveredHit == kQBHitQuit) ? redCG : secFG;
    [self drawQuitIcon:ctx center:CGPointMake(NSMidX(kQuitBtnRect), NSMidY(kQuitBtnRect)) color:quitCol];

    // 3. Live Acoustic Meter Bar OR Microphone Permission CTA
    if (_snap.permissionStatus != QBMicPermissionAuthorized) {
        CGContextSetFillColorWithColor(ctx, blueCG);
        CGContextSaveGState(ctx);
        CGContextSetAlpha(ctx, (_hoveredHit == kQBHitPermission) ? 1.0 : 0.88);
        [self fillRoundedRect:kPermBtnRect radius:7.0 inContext:ctx];
        CGContextRestoreGState(ctx);
        const char *cta = (_snap.permissionStatus == QBMicPermissionDenied)
            ? "Open Microphone Settings…"
            : "Allow Microphone Access";
        [self drawCenteredText:cta inRect:kPermBtnRect font:ctBold color:whiteCG inContext:ctx];
    } else {
        // Track (30 dB to 90 dB display scale)
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.12 : 0.08);
        [self fillRoundedRect:kMeterBarRect radius:5.0 inContext:ctx];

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
                [self fillRoundedRect:NSMakeRect(kMeterBarRect.origin.x, kMeterBarRect.origin.y, fillW, kMeterBarRect.size.height)
                               radius:5.0 inContext:ctx];
            }
        }

        // Subtle average marker dot/tick on the live meter bar
        if (_snap.hasAvgReading) {
            CGFloat avgNorm = (CGFloat)((_snap.avgDBA - 30.0) / 60.0);
            if (avgNorm < 0.0) avgNorm = 0.0;
            if (avgNorm > 1.0) avgNorm = 1.0;
            CGFloat avgX = round(kMeterBarRect.origin.x + avgNorm * kMeterBarRect.size.width) - 1.5;
            CGContextSaveGState(ctx);
            CGContextSetFillColorWithColor(ctx, blueCG);
            [self fillRoundedRect:NSMakeRect(avgX, kMeterBarRect.origin.y + 1.0, 3.0, kMeterBarRect.size.height - 2.0)
                           radius:1.5 inContext:ctx];
            CGContextRestoreGState(ctx);
        }

        // Crisp threshold pin marker on the meter bar
        CGFloat limNorm = (CGFloat)(((double)_snap.activeThresholdDB - 30.0) / 60.0);
        if (limNorm < 0.0) limNorm = 0.0;
        if (limNorm > 1.0) limNorm = 1.0;
        CGFloat pinX = round(kMeterBarRect.origin.x + limNorm * kMeterBarRect.size.width) - 1.0;
        CGContextSetFillColorWithColor(ctx, fg);
        [self fillRoundedRect:NSMakeRect(pinX, kMeterBarRect.origin.y - 2.0, 2.0, kMeterBarRect.size.height + 4.0)
                       radius:1.0 inContext:ctx];
    }

    // 3b. Rolling Average Row: [ Avg 1m · 51 dB ]  [ Bar: Live / Avg ]
    {
        BOOL avgHov = (_hoveredHit == kQBHitAvgWindow);
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                 avgHov ? (isDark ? 0.13 : 0.09) : (isDark ? 0.07 : 0.05));
        [self fillRoundedRect:kAvgWindowRect radius:6.5 inContext:ctx];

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
        [self drawCenteredText:avgBuf inRect:kAvgWindowRect font:(_snap.hasAvgReading ? ctBold : ctPill) color:avgTextCol inContext:ctx];

        BOOL barAvg = _snap.menuBarShowsAvg;
        BOOL barHov = (_hoveredHit == kQBHitBarSource);
        if (barAvg) {
            CGContextSaveGState(ctx);
            CGContextSetAlpha(ctx, isDark ? 0.24 : 0.16);
            CGContextSetFillColorWithColor(ctx, blueCG);
            [self fillRoundedRect:kBarSourceRect radius:6.5 inContext:ctx];
            CGContextRestoreGState(ctx);
            CGContextSaveGState(ctx);
            CGContextSetAlpha(ctx, 0.55);
            CGContextSetStrokeColorWithColor(ctx, blueCG);
            [self strokeRoundedRect:NSInsetRect(kBarSourceRect, 0.5, 0.5) radius:6.5 width:1.0 inContext:ctx];
            CGContextRestoreGState(ctx);
        } else {
            CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                     barHov ? (isDark ? 0.13 : 0.09) : (isDark ? 0.07 : 0.05));
            [self fillRoundedRect:kBarSourceRect radius:6.5 inContext:ctx];
        }
        [self drawCenteredText:(barAvg ? "Bar: Avg" : "Bar: Live")
                        inRect:kBarSourceRect
                          font:(barAvg ? ctBold : ctPill)
                         color:(barAvg ? blueCG : (barHov ? fg : secFG))
                     inContext:ctx];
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
    [self drawText:limTitle atPoint:NSMakePoint(12.0, 239.0) font:ctPill color:limTitleCol inContext:ctx];

    char limVal[24];
    if ((_snap.quietHoursActiveNow || _snap.nightOverrideActive) &&
        _snap.activeThresholdDB != _snap.baseThresholdDB) {
        snprintf(limVal, sizeof(limVal), "%d dB (Day %d)", _snap.activeThresholdDB, _snap.baseThresholdDB);
    } else {
        snprintf(limVal, sizeof(limVal), "%d dB", _snap.activeThresholdDB);
    }
    CGFloat lvW = [self measureText:limVal font:ctBold];
    [self drawText:limVal atPoint:NSMakePoint(264.0 - lvW, 239.0) font:ctBold color:fg inContext:ctx];

    // Slider track & fill (synced to activeThresholdDB, indigo during Night enforcement)
    CGColorRef activeAccent = _snap.quietHoursActiveNow ? indigoCG : blueCG;
    CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.16 : 0.12);
    [self fillRoundedRect:kSliderTrackRect radius:2.0 inContext:ctx];

    CGFloat sliderNorm = (CGFloat)(_snap.activeThresholdDB - kQBMinThresholdDB) /
                         (CGFloat)(kQBMaxThresholdDB - kQBMinThresholdDB);
    if (sliderNorm < 0.0) sliderNorm = 0.0;
    if (sliderNorm > 1.0) sliderNorm = 1.0;

    CGFloat knobX = kSliderTrackRect.origin.x + sliderNorm * kSliderTrackRect.size.width;
    CGContextSetFillColorWithColor(ctx, activeAccent);
    [self fillRoundedRect:NSMakeRect(kSliderTrackRect.origin.x, kSliderTrackRect.origin.y,
                                     MAX(4.0, knobX - kSliderTrackRect.origin.x), kSliderTrackRect.size.height)
                   radius:2.0 inContext:ctx];

    // Subtle saved Daytime limit marker tick when active limit differs from saved Daytime limit
    if (_snap.activeThresholdDB != _snap.baseThresholdDB) {
        CGFloat dayNorm = (CGFloat)(_snap.baseThresholdDB - kQBMinThresholdDB) /
                          (CGFloat)(kQBMaxThresholdDB - kQBMinThresholdDB);
        if (dayNorm < 0.0) dayNorm = 0.0;
        if (dayNorm > 1.0) dayNorm = 1.0;
        CGFloat dayX = round(kSliderTrackRect.origin.x + dayNorm * kSliderTrackRect.size.width) - 1.0;
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                 isDark ? 0.36 : 0.28);
        [self fillRoundedRect:NSMakeRect(dayX, kSliderTrackRect.origin.y - 2.0,
                                         2.0, kSliderTrackRect.size.height + 4.0)
                       radius:1.0 inContext:ctx];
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
            CGContextSaveGState(ctx);
            CGContextSetAlpha(ctx, isDark ? 0.24 : 0.16);
            CGContextSetFillColorWithColor(ctx, activeAccent);
            [self fillRoundedRect:kPresetRects[i] radius:6.5 inContext:ctx];
            CGContextRestoreGState(ctx);
            CGContextSaveGState(ctx);
            CGContextSetAlpha(ctx, 0.55);
            CGContextSetStrokeColorWithColor(ctx, activeAccent);
            [self strokeRoundedRect:NSInsetRect(kPresetRects[i], 0.5, 0.5) radius:6.5 width:1.0 inContext:ctx];
            CGContextRestoreGState(ctx);
        } else {
            CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                     hovered ? (isDark ? 0.13 : 0.09) : (isDark ? 0.07 : 0.05));
            [self fillRoundedRect:kPresetRects[i] radius:6.5 inContext:ctx];
        }
        [self drawCenteredText:kPresetTitles[i]
                        inRect:kPresetRects[i]
                          font:(selected ? ctBold : ctPill)
                         color:(selected ? activeAccent : (hovered ? fg : secFG))
                     inContext:ctx];
    }

    // 5b. Dedicated Auto Volume Toggle Row (Auto-Lower + Gentle Restore)
    {
        BOOL avOn = _snap.autoVolumeEnabled;
        BOOL avHov = (_hoveredHit == kQBHitAutoVol);
        if (avOn && _snap.autoVolumeDucking) {
            CGContextSaveGState(ctx);
            CGContextSetAlpha(ctx, isDark ? 0.20 : 0.13);
            CGContextSetFillColorWithColor(ctx, blueCG);
            [self fillRoundedRect:kAutoVolRect radius:6.5 inContext:ctx];
            CGContextRestoreGState(ctx);
        } else {
            CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                     avHov ? (isDark ? 0.13 : 0.09) : (isDark ? 0.07 : 0.05));
            [self fillRoundedRect:kAutoVolRect radius:6.5 inContext:ctx];
        }

        CGFloat capH = CTFontGetCapHeight(ctPill);
        CGFloat textY = kAutoVolRect.origin.y + floor((kAutoVolRect.size.height - capH) * 0.5) + 0.5;
        [self drawText:"Auto Volume"
               atPoint:NSMakePoint(kAutoVolRect.origin.x + 10.0, textY)
                  font:(avOn ? ctBold : ctPill)
                 color:((avOn || avHov) ? fg : secFG)
             inContext:ctx];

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
            } else if (_snap.autoVolumeDucking && _snap.outputVolumePercent >= 0 && _snap.autoVolumeCeilingPercent > 0) {
                snprintf(avStatus, sizeof(avStatus), "\xE2\x86\x93 %d%% / %d%%",
                         _snap.outputVolumePercent, _snap.autoVolumeCeilingPercent);
                avCol = blueCG;
                avFont = ctBold;
            }
            if (avStatus[0]) {
                CGFloat swTextW = [self measureText:avStatus font:avFont];
                CGFloat stCapH = CTFontGetCapHeight(avFont);
                CGFloat stY = kAutoVolRect.origin.y + floor((kAutoVolRect.size.height - stCapH) * 0.5) + 0.5;
                [self drawText:avStatus
                       atPoint:NSMakePoint(NSMinX(swRect) - 8.0 - swTextW, stY)
                          font:avFont
                         color:avCol
                     inContext:ctx];
            }
        }

        [self drawSwitchInRect:swRect on:avOn avail:YES onCol:(_snap.autoVolumeDucking ? blueCG : greenCG) white:whiteCG dark:isDark ctx:ctx];
    }

    // 6. Monitor Mode Segmented Pill (Auto vs Always On)
    NSRect segBg = NSMakeRect(12.0, 126.0, 252.0, 24.0);
    CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.07 : 0.05);
    [self fillRoundedRect:segBg radius:7.0 inContext:ctx];

    NSRect activeSeg = _snap.alwaysOnMode ? kModeAlwaysRect : kModeAutoRect;
    CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 1.0, isDark ? 1.0 : 1.0, isDark ? 1.0 : 1.0, isDark ? 0.16 : 0.92);
    [self fillRoundedRect:NSInsetRect(activeSeg, 1.5, 1.5) radius:5.5 inContext:ctx];

    [self drawCenteredText:"Auto (Playing)" inRect:kModeAutoRect
                      font:(!_snap.alwaysOnMode ? ctBold : ctPill)
                     color:(!_snap.alwaysOnMode ? fg : (_hoveredHit == kQBHitModeAuto ? fg : secFG))
                 inContext:ctx];
    [self drawCenteredText:"Always On" inRect:kModeAlwaysRect
                      font:(_snap.alwaysOnMode ? ctBold : ctPill)
                     color:(_snap.alwaysOnMode ? fg : (_hoveredHit == kQBHitModeAlways ? fg : secFG))
                 inContext:ctx];

    // 7. Night Quiet Hours Row
    {
        BOOL qOn = _snap.quietHoursEnabled;
        BOOL qHov = (_hoveredHit == kQBHitQuietToggle);
        if (qOn) {
            CGContextSaveGState(ctx);
            CGContextSetAlpha(ctx, isDark ? 0.24 : 0.15);
            CGContextSetFillColorWithColor(ctx, indigoCG);
            [self fillRoundedRect:kQuietToggleRect radius:6.5 inContext:ctx];
            CGContextRestoreGState(ctx);
        } else {
            CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                     qHov ? (isDark ? 0.13 : 0.09) : (isDark ? 0.07 : 0.05));
            [self fillRoundedRect:kQuietToggleRect radius:6.5 inContext:ctx];
        }
        [self drawCenteredText:qOn ? "\xE2\x98\xBE Night Hours: On" : "\xE2\x98\xBE Night Hours: Off"
                        inRect:kQuietToggleRect
                          font:(qOn ? ctBold : ctPill)
                         color:(qOn ? indigoCG : (qHov ? fg : secFG))
                     inContext:ctx];

        BOOL rHov = (_hoveredHit == kQBHitQuietHours);
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                 rHov ? (isDark ? 0.13 : 0.09) : (isDark ? 0.07 : 0.05));
        [self fillRoundedRect:kQuietRangeRect radius:6.5 inContext:ctx];
        char rangeBuf[24];
        snprintf(rangeBuf, sizeof(rangeBuf), "%02d:00 \xE2\x80\x93 %02d:00", _snap.quietStartHour, _snap.quietEndHour);
        [self drawCenteredText:rangeBuf
                        inRect:kQuietRangeRect
                          font:ctPill
                         color:(qOn ? (rHov ? fg : secFG) : mutedFG)
                     inContext:ctx];
    }

    // 8. Utility Row: Calibration Trim (- / +) + Test Banner
    {
        // Calibration pill container
        NSRect calOuter = NSMakeRect(12.0, 62.0, 148.0, 24.0);
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.07 : 0.05);
        [self fillRoundedRect:calOuter radius:6.5 inContext:ctx];

        if (_hoveredHit == kQBHitCalMinus) {
            CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.14 : 0.09);
            [self fillRoundedRect:kCalMinusRect radius:6.0 inContext:ctx];
        } else if (_hoveredHit == kQBHitCalPlus) {
            CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.14 : 0.09);
            [self fillRoundedRect:kCalPlusRect radius:6.0 inContext:ctx];
        }
        [self drawCenteredText:"\xE2\x88\x92" inRect:kCalMinusRect font:ctBold color:(_hoveredHit == kQBHitCalMinus ? fg : secFG) inContext:ctx];
        [self drawCenteredText:"+" inRect:kCalPlusRect font:ctBold color:(_hoveredHit == kQBHitCalPlus ? fg : secFG) inContext:ctx];

        char calBuf[24];
        if (_snap.calibrationTrimDB > 0) snprintf(calBuf, sizeof(calBuf), "Cal +%d dB", _snap.calibrationTrimDB);
        else snprintf(calBuf, sizeof(calBuf), "Cal %d dB", _snap.calibrationTrimDB);
        [self drawCenteredText:calBuf inRect:NSMakeRect(38.0, 62.0, 96.0, 24.0) font:ctPill color:secFG inContext:ctx];

        // Test Banner pill
        BOOL testHov = (_hoveredHit == kQBHitTestAlert);
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                 testHov ? (isDark ? 0.14 : 0.09) : (isDark ? 0.07 : 0.05));
        [self fillRoundedRect:kTestRect radius:6.5 inContext:ctx];
        [self drawCenteredText:"Test Banner" inRect:kTestRect font:ctPill color:(testHov ? fg : secFG) inContext:ctx];
    }

    // 8b. Dedicated Launch at Login Toggle Row
    {
        BOOL loginOn = _snap.launchAtLoginEnabled && _snap.launchAtLoginAvailable;
        BOOL needsApprove = _snap.launchAtLoginRequiresApproval && _snap.launchAtLoginAvailable;
        BOOL loginHov = (_hoveredHit == kQBHitLogin && _snap.launchAtLoginAvailable);
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                                 loginHov ? (isDark ? 0.13 : 0.09) : (isDark ? 0.07 : 0.05));
        [self fillRoundedRect:kLoginRect radius:6.5 inContext:ctx];

        CGFloat capH = CTFontGetCapHeight(ctPill);
        CGFloat textY = kLoginRect.origin.y + floor((kLoginRect.size.height - capH) * 0.5) + 0.5;
        [self drawText:"Launch at Login"
               atPoint:NSMakePoint(kLoginRect.origin.x + 10.0, textY)
                  font:(loginOn ? ctBold : ctPill)
                 color:(_snap.launchAtLoginAvailable ? ((loginOn || loginHov) ? fg : secFG) : mutedFG)
             inContext:ctx];

        if (needsApprove) {
            const char *appLbl = "Approve \xE2\x86\x97";
            CGFloat aw = [self measureText:appLbl font:ctBold];
            [self drawText:appLbl atPoint:NSMakePoint(NSMaxX(kLoginRect) - 10.0 - aw, textY)
                      font:ctBold color:amberCG inContext:ctx];
        } else {
            // Native-style pill toggle switch
            CGFloat swW = 26.0, swH = 14.0;
            NSRect swRect = NSMakeRect(NSMaxX(kLoginRect) - 10.0 - swW,
                                       kLoginRect.origin.y + (kLoginRect.size.height - swH) * 0.5,
                                       swW, swH);
            [self drawSwitchInRect:swRect on:loginOn avail:_snap.launchAtLoginAvailable onCol:greenCG white:whiteCG dark:isDark ctx:ctx];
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
            strlcpy(hintBuf, "Auto-lower loud audio & restore", sizeof(hintBuf));
        } else if (!_snap.canControlVolume) {
            strlcpy(hintBuf, "No output volume control", sizeof(hintBuf));
        } else if (_snap.autoVolumeManualPaused) {
            strlcpy(hintBuf, "Paused after manual volume raise", sizeof(hintBuf));
        } else if (_snap.autoVolumeAtFloor) {
            strlcpy(hintBuf, "At 5% floor \xC2\xB7 banner fallback", sizeof(hintBuf));
        } else if (_snap.autoVolumeDucking && _snap.outputVolumePercent >= 0 && _snap.autoVolumeCeilingPercent > 0) {
            snprintf(hintBuf, sizeof(hintBuf), "Ducked %d%% \xC2\xB7 restores to %d%%",
                     _snap.outputVolumePercent, _snap.autoVolumeCeilingPercent);
        } else {
            snprintf(hintBuf, sizeof(hintBuf), "Auto-lowering above %d dB", _snap.activeThresholdDB);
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
    [self drawText:hintBuf atPoint:NSMakePoint(12.0, 9.5) font:ctSmall color:(_volFlash ? greenCG : mutedFG) inContext:ctx];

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
    CGFloat updW = [self measureText:updBuf font:updFont];
    [self drawText:updBuf atPoint:NSMakePoint(264.0 - updW, 9.5) font:updFont color:updCol inContext:ctx];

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
