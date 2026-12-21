#import "QBAlertBanner.h"
#import "QBAudioMath.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#include <malloc/malloc.h>
#include <math.h>
#include <stdio.h>

enum {
    kQBBannerHitNone    = 0,
    kQBBannerHitLower   = 1,
    kQBBannerHitSnooze  = 2,
    kQBBannerHitDismiss = 3
};

static const NSRect kBannerLowerRect   = {{72.0,  12.0}, {132.0, 24.0}};
static const NSRect kBannerSnoozeRect  = {{212.0, 12.0}, {94.0,  24.0}};
static const NSRect kBannerDismissRect = {{356.0, 60.0}, {22.0,  22.0}};

@interface QBAlertBannerContentView : NSView
@property (nonatomic, copy, nullable) void (^onHit)(int hitId);
@property (nonatomic, assign) int currentDBA;
@property (nonatomic, assign) int limitDB;
@property (nonatomic, assign) int sustainedSec;
@property (nonatomic, assign) int avgDBA;
@property (nonatomic, assign) BOOL hasAvg;
@property (nonatomic, assign) int avgWindowSec;
@property (nonatomic, assign) BOOL isNightLimit;
@property (nonatomic, assign) BOOL canControlVolume;
@property (nonatomic, assign) BOOL testPreview;
@property (nonatomic, assign) BOOL loweredFlash;
@property (nonatomic, assign) int loweredPercent;
- (void)renderContents;
@end

@implementation QBAlertBannerContentView {
    int _hoveredHit;
    NSTrackingArea *_trackingArea;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
    }
    return self;
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }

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

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) [self removeTrackingArea:_trackingArea];
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:(NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways)
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (int)hitAtPoint:(NSPoint)pt {
    if (_canControlVolume && NSPointInRect(pt, kBannerLowerRect)) return kQBBannerHitLower;
    NSRect snoozeRect = _canControlVolume ? kBannerSnoozeRect : NSMakeRect(72.0, 12.0, 108.0, 24.0);
    if (NSPointInRect(pt, snoozeRect)) return kQBBannerHitSnooze;
    if (NSPointInRect(pt, kBannerDismissRect)) return kQBBannerHitDismiss;
    return kQBBannerHitNone;
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    int next = [self hitAtPoint:pt];
    if (next != _hoveredHit) {
        _hoveredHit = next;
        [self renderContents];
    }
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (_hoveredHit != kQBBannerHitNone) {
        _hoveredHit = kQBBannerHitNone;
        [self renderContents];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    int hit = [self hitAtPoint:pt];
    if (hit != kQBBannerHitNone && self.onHit) {
        self.onHit(hit);
    }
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
    CGFloat w = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CGFloat capH = CTFontGetCapHeight(font);
    CGFloat x = rect.origin.x + floor((rect.size.width - w) * 0.5);
    CGFloat y = rect.origin.y + floor((rect.size.height - capH) * 0.5) + 0.5;
    CGContextSetTextPosition(ctx, x, y);
    CTLineDraw(line, ctx);
    CFRelease(line);
    CFRelease(astr);
    CFRelease(attrs);
    CFRelease(str);
}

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
    NSAppearance *app = self.effectiveAppearance ?: [NSAppearance currentDrawingAppearance];
    BOOL isDark = [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
                   isEqualToString:NSAppearanceNameDarkAqua];

    CGColorRef fg     = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.96 : 0.92);
    CGColorRef secFG  = CGColorCreateSRGB(isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.68 : 0.62);
    CGColorRef white  = CGColorCreateSRGB(1.0, 1.0, 1.0, 1.0);
    CGColorRef redCG  = CGColorCreateSRGB(1.0, isDark ? 0.271 : 0.231, isDark ? 0.227 : 0.188, 1.0);
    CGColorRef grnCG  = CGColorCreateSRGB(0.19, isDark ? 0.82 : 0.68, 0.35, 1.0);

    // Pure CoreGraphics HUD card (avoids NSVisualEffectView Liquid Glass Metal/MPS ~85 MB GPU pipeline)
    NSRect cardRect = NSInsetRect(self.bounds, 0.75, 0.75);
    CGPathRef cardPath = CGPathCreateWithRoundedRect(cardRect, 16.0, 16.0, NULL);
    CGContextSetRGBFillColor(ctx, isDark ? 0.135 : 0.98, isDark ? 0.135 : 0.98, isDark ? 0.150 : 0.99, 0.96);
    CGContextAddPath(ctx, cardPath);
    CGContextFillPath(ctx);

    CGContextSetRGBStrokeColor(ctx, 1.0, isDark ? 0.271 : 0.231, isDark ? 0.227 : 0.188, isDark ? 0.42 : 0.35);
    CGContextSetLineWidth(ctx, 1.25);
    CGContextAddPath(ctx, cardPath);
    CGContextStrokePath(ctx);
    CGPathRelease(cardPath);

    if (isDark) {
        CGPathRef rim = CGPathCreateWithRoundedRect(NSInsetRect(self.bounds, 2.0, 2.0), 14.8, 14.8, NULL);
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.06);
        CGContextSetLineWidth(ctx, 1.0);
        CGContextAddPath(ctx, rim);
        CGContextStrokePath(ctx);
        CGPathRelease(rim);
    }

    NSFont *titleFont = [NSFont monospacedDigitSystemFontOfSize:14.5 weight:NSFontWeightSemibold];
    NSFont *subFont   = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightRegular];
    NSFont *btnFont   = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightSemibold];
    CTFontRef ctTitle = (__bridge CTFontRef)titleFont;
    CTFontRef ctSub   = (__bridge CTFontRef)subFont;
    CTFontRef ctBtn   = (__bridge CTFontRef)btnFont;

    // Title
    char titleBuf[48];
    if (_testPreview) {
        snprintf(titleBuf, sizeof(titleBuf), "Too Loud (Preview) \xC2\xB7 %d dB", _currentDBA);
    } else {
        snprintf(titleBuf, sizeof(titleBuf), "Too Loud \xC2\xB7 %d dB", _currentDBA);
    }
    [self drawText:titleBuf atPoint:NSMakePoint(72.0, 62.0) font:ctTitle color:fg inContext:ctx];

    // Subtitle
    char subBuf[80];
    int secs = _sustainedSec > 0 ? _sustainedSec : 3;
    if (_hasAvg) {
        char winLbl[8];
        qb_format_avg_window(_avgWindowSec, winLbl);
        if (_isNightLimit) {
            snprintf(subBuf, sizeof(subBuf), "Above %d dB Night limit \xC2\xB7 %s avg %d dB", _limitDB, winLbl, _avgDBA);
        } else {
            snprintf(subBuf, sizeof(subBuf), "Above %d dB limit \xC2\xB7 %s avg %d dB", _limitDB, winLbl, _avgDBA);
        }
    } else if (_isNightLimit) {
        snprintf(subBuf, sizeof(subBuf), "Above %d dB Night limit \xC2\xB7 %ds sustained", _limitDB, secs);
    } else {
        snprintf(subBuf, sizeof(subBuf), "Above %d dB limit \xC2\xB7 %ds sustained", _limitDB, secs);
    }
    [self drawText:subBuf atPoint:NSMakePoint(72.0, 44.0) font:ctSub color:secFG inContext:ctx];

    // Lower Volume pill button
    if (_canControlVolume) {
        CGPathRef lp = CGPathCreateWithRoundedRect(kBannerLowerRect, 7.0, 7.0, NULL);
        CGContextSaveGState(ctx);
        if (_loweredFlash) {
            CGContextSetFillColorWithColor(ctx, grnCG);
            CGContextSetAlpha(ctx, 0.92);
        } else {
            CGContextSetFillColorWithColor(ctx, redCG);
            CGContextSetAlpha(ctx, (_hoveredHit == kQBBannerHitLower) ? 1.0 : 0.88);
        }
        CGContextAddPath(ctx, lp);
        CGContextFillPath(ctx);
        CGContextRestoreGState(ctx);
        CGPathRelease(lp);

        char lowerLbl[28];
        if (_loweredFlash) {
            if (_loweredPercent >= 0) snprintf(lowerLbl, sizeof(lowerLbl), "Lowered \xE2\x86\x92 %d%%", _loweredPercent);
            else strlcpy(lowerLbl, "Volume Lowered", sizeof(lowerLbl));
        } else {
            strlcpy(lowerLbl, "Lower Volume", sizeof(lowerLbl));
        }
        [self drawCenteredText:lowerLbl inRect:kBannerLowerRect font:ctBtn color:white inContext:ctx];
    }

    // Snooze 15m pill button
    NSRect snoozeRect = _canControlVolume ? kBannerSnoozeRect : NSMakeRect(72.0, 12.0, 108.0, 24.0);
    CGPathRef sp = CGPathCreateWithRoundedRect(snoozeRect, 7.0, 7.0, NULL);
    CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0,
                             (_hoveredHit == kQBBannerHitSnooze) ? (isDark ? 0.18 : 0.12) : (isDark ? 0.11 : 0.07));
    CGContextAddPath(ctx, sp);
    CGContextFillPath(ctx);
    CGPathRelease(sp);
    [self drawCenteredText:"Snooze 15m" inRect:snoozeRect font:ctBtn color:(_hoveredHit == kQBBannerHitSnooze ? fg : secFG) inContext:ctx];

    // Dismiss 'x' button top-right
    if (_hoveredHit == kQBBannerHitDismiss) {
        CGPathRef dp = CGPathCreateWithRoundedRect(kBannerDismissRect, 11.0, 11.0, NULL);
        CGContextSetRGBFillColor(ctx, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 1.0 : 0.0, isDark ? 0.14 : 0.09);
        CGContextAddPath(ctx, dp);
        CGContextFillPath(ctx);
        CGPathRelease(dp);
    }
    CGContextSaveGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, (_hoveredHit == kQBBannerHitDismiss) ? fg : secFG);
    CGContextSetLineWidth(ctx, 1.55);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGFloat cx = NSMidX(kBannerDismissRect), cy = NSMidY(kBannerDismissRect), d = 3.8;
    CGContextMoveToPoint(ctx, cx - d, cy - d);
    CGContextAddLineToPoint(ctx, cx + d, cy + d);
    CGContextMoveToPoint(ctx, cx - d, cy + d);
    CGContextAddLineToPoint(ctx, cx + d, cy - d);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    CGColorRelease(fg);
    CGColorRelease(secFG);
    CGColorRelease(white);
    CGColorRelease(redCG);
    CGColorRelease(grnCG);
}

@end

// Circular pulsing red acoustic badge rendered once into CPU bitmap -> CALayer.contents
@interface QBBannerBadgeView : NSView
@end

@implementation QBBannerBadgeView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        [self renderBadge];
    }
    return self;
}
- (BOOL)isOpaque { return NO; }
- (void)renderBadge {
    CGFloat scale = 2.0;
    size_t px = (size_t)(44.0 * scale);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, px, px, 8, px * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return;

    CGContextScaleCTM(ctx, scale, scale);
    CGContextSetAllowsAntialiasing(ctx, true);

    CGContextSetRGBFillColor(ctx, 1.0, 0.25, 0.21, 1.0);
    CGContextAddArc(ctx, 22.0, 22.0, 22.0, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);

    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextSetLineWidth(ctx, 2.0);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    CGContextMoveToPoint(ctx, 12.0, 18.5);
    CGContextAddLineToPoint(ctx, 15.8, 18.5);
    CGContextAddLineToPoint(ctx, 21.2, 13.5);
    CGContextAddLineToPoint(ctx, 21.2, 30.5);
    CGContextAddLineToPoint(ctx, 15.8, 25.5);
    CGContextAddLineToPoint(ctx, 12.0, 25.5);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);

    CGContextAddArc(ctx, 22.0, 22.0, 5.2, -0.78, 0.78, 0);
    CGContextStrokePath(ctx);
    CGContextAddArc(ctx, 22.0, 22.0, 9.2, -0.82, 0.82, 0);
    CGContextStrokePath(ctx);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (img) {
        self.layer.contentsScale = scale;
        self.layer.contents = (__bridge id)img;
        CGImageRelease(img);
    }
}
@end

@implementation QBAlertBanner {
    NSPanel *_panel;
    QBAlertBannerContentView *_contentView;
    QBBannerBadgeView *_badgeView;
    BOOL _testPreview;
    dispatch_source_t _previewAutoDismissTimer;
}

- (BOOL)isVisible {
    return _panel != nil && _panel.isVisible;
}

- (BOOL)isTestPreview {
    return _testPreview && self.isVisible;
}

- (NSRect)targetPanelFrame {
    NSPoint mouseLoc = [NSEvent mouseLocation];
    NSScreen *screen = nil;
    for (NSScreen *candidate in [NSScreen screens]) {
        if (NSPointInRect(mouseLoc, candidate.frame)) {
            screen = candidate;
            break;
        }
    }
    if (!screen) screen = [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
    NSRect visible = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1440, 900);
    CGFloat w = 392.0;
    CGFloat h = 92.0;
    CGFloat x = NSMaxX(visible) - w - 16.0;
    CGFloat y = NSMaxY(visible) - h - 12.0;
    return NSMakeRect(x, y, w, h);
}

- (void)cancelPreviewTimer {
    if (_previewAutoDismissTimer) {
        dispatch_source_cancel(_previewAutoDismissTimer);
        _previewAutoDismissTimer = nil;
    }
}

- (void)buildPanel {
    NSRect frame = [self targetPanelFrame];
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
                                                styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.level = NSStatusWindowLevel;
    panel.opaque = NO;
    panel.backgroundColor = [NSColor clearColor];
    panel.hasShadow = YES;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    panel.movableByWindowBackground = YES;
    panel.acceptsMouseMovedEvents = YES;
    panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                NSWindowCollectionBehaviorFullScreenAuxiliary |
                                NSWindowCollectionBehaviorTransient);

    QBAlertBannerContentView *cv = [[QBAlertBannerContentView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    __weak typeof(self) weakSelf = self;
    cv.onHit = ^(int hitId) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (hitId == kQBBannerHitLower) {
            int newPct = -1;
            BOOL ok = s.onLowerVolume ? s.onLowerVolume(&newPct) : NO;
            if (ok && s->_contentView) {
                s->_contentView.loweredFlash = YES;
                s->_contentView.loweredPercent = newPct;
                [s->_contentView renderContents];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1400 * NSEC_PER_MSEC)),
                               dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s2 = weakSelf;
                    if (!s2 || !s2->_contentView) return;
                    s2->_contentView.loweredFlash = NO;
                    [s2->_contentView renderContents];
                });
            }
        } else if (hitId == kQBBannerHitSnooze) {
            [s dismiss];
            if (s.onSnooze) s.onSnooze();
        } else if (hitId == kQBBannerHitDismiss) {
            [s dismiss];
            if (s.onDismiss) s.onDismiss();
        }
    };

    QBBannerBadgeView *badge = [[QBBannerBadgeView alloc] initWithFrame:NSMakeRect(16.0, 24.0, 44.0, 44.0)];
    badge.wantsLayer = YES;
    if (![NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion) {
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @1.0;
        pulse.toValue = @0.55;
        pulse.duration = 0.65;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        [badge.layer addAnimation:pulse forKey:@"quietbar.bannerPulse"];
    }
    [cv addSubview:badge];

    panel.contentView = cv;
    _panel = panel;
    _contentView = cv;
    _badgeView = badge;
}

- (void)showWithDBA:(int)currentDBA
            limitDB:(int)limitDB
       isNightLimit:(BOOL)isNightLimit
       sustainedSec:(int)sustainedSec
             avgDBA:(int)avgDBA
             hasAvg:(BOOL)hasAvg
       avgWindowSec:(int)avgWindowSec
   canControlVolume:(BOOL)canControlVolume
        testPreview:(BOOL)testPreview {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showWithDBA:currentDBA limitDB:limitDB isNightLimit:isNightLimit
                 sustainedSec:sustainedSec avgDBA:avgDBA hasAvg:hasAvg avgWindowSec:avgWindowSec
             canControlVolume:canControlVolume testPreview:testPreview];
        });
        return;
    }

    _testPreview = testPreview;
    [self cancelPreviewTimer];

    BOOL newlyCreated = NO;
    if (!_panel) {
        [self buildPanel];
        newlyCreated = YES;
    }

    [self updateLiveDBA:currentDBA limitDB:limitDB isNightLimit:isNightLimit
           sustainedSec:sustainedSec avgDBA:avgDBA hasAvg:hasAvg avgWindowSec:avgWindowSec
       canControlVolume:canControlVolume];

    if (testPreview) {
        __weak typeof(self) weakSelf = self;
        dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(t,
                                  dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * (double)NSEC_PER_SEC)),
                                  DISPATCH_TIME_FOREVER,
                                  (uint64_t)(250 * NSEC_PER_MSEC));
        dispatch_source_set_event_handler(t, ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s && s->_testPreview) [s dismiss];
        });
        _previewAutoDismissTimer = t;
        dispatch_resume(t);
    }

    if (newlyCreated) {
        NSRect finalFrame = [self targetPanelFrame];
        if ([NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion) {
            [_panel setFrame:finalFrame display:YES];
            _panel.alphaValue = 1.0;
            [_panel orderFrontRegardless];
        } else {
            NSRect startFrame = finalFrame;
            startFrame.origin.y += 14.0;
            [_panel setFrame:startFrame display:NO];
            _panel.alphaValue = 0.0;
            [_panel orderFrontRegardless];
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
                context.duration = 0.20;
                context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
                [self->_panel.animator setFrame:finalFrame display:YES];
                self->_panel.animator.alphaValue = 1.0;
            } completionHandler:nil];
        }
    }
}

- (void)updateLiveDBA:(int)currentDBA
              limitDB:(int)limitDB
         isNightLimit:(BOOL)isNightLimit
         sustainedSec:(int)sustainedSec
               avgDBA:(int)avgDBA
               hasAvg:(BOOL)hasAvg
         avgWindowSec:(int)avgWindowSec
     canControlVolume:(BOOL)canControlVolume {
    if (!_contentView) return;
    BOOL same = (_contentView.layer.contents != nil &&
                 _contentView.currentDBA == currentDBA &&
                 _contentView.limitDB == limitDB &&
                 _contentView.isNightLimit == isNightLimit &&
                 _contentView.sustainedSec == sustainedSec &&
                 _contentView.avgDBA == avgDBA &&
                 _contentView.hasAvg == hasAvg &&
                 _contentView.avgWindowSec == avgWindowSec &&
                 _contentView.canControlVolume == canControlVolume &&
                 _contentView.testPreview == _testPreview);
    _contentView.currentDBA = currentDBA;
    _contentView.limitDB = limitDB;
    _contentView.isNightLimit = isNightLimit;
    _contentView.sustainedSec = sustainedSec;
    _contentView.avgDBA = avgDBA;
    _contentView.hasAvg = hasAvg;
    _contentView.avgWindowSec = avgWindowSec;
    _contentView.canControlVolume = canControlVolume;
    _contentView.testPreview = _testPreview;
    if (!same) {
        [_contentView renderContents];
    }
}

- (void)dismiss {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self dismiss]; });
        return;
    }

    [self cancelPreviewTimer];
    _testPreview = NO;
    if (!_panel) return;

    NSPanel *closingPanel = _panel;
    [_badgeView.layer removeAllAnimations];
    _panel = nil;
    _contentView = nil;
    _badgeView = nil;

    if ([NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion) {
        [closingPanel orderOut:nil];
        closingPanel.contentView = nil;
        malloc_zone_pressure_relief(NULL, 0);
    } else {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0.16;
            closingPanel.animator.alphaValue = 0.0;
        } completionHandler:^{
            [closingPanel orderOut:nil];
            closingPanel.contentView = nil;
            malloc_zone_pressure_relief(NULL, 0);
        }];
    }
}

@end
