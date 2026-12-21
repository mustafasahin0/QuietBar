#import "QBStatusDisplay.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <stdint.h>

static const char kQBGlyphChars[] = "0123456789dB-mic? ";
enum { kQBGlyphCount = 18, kQBMaxDisplayGlyphs = 6 };

static int qb_glyph_index(char c) {
    for (int i = 0; i < kQBGlyphCount; i++) {
        if (kQBGlyphChars[i] == c) return i;
    }
    return -1;
}

@implementation QBStatusDisplayView {
    CGImageRef _normalAtlas;
    CGImageRef _elevatedAtlas;
    CGImageRef _warningAtlas;
    CALayer *_badgeLayer;
    CALayer *_meterTrackLayer;
    CALayer *_meterFillLayer;
    CALayer *_slots[kQBMaxDisplayGlyphs];
    CGFloat _advances[kQBGlyphCount];
    CGFloat _cellW;
    CGFloat _cellH;
    CGFloat _scale;
    CGFloat _levelRatio;
    QBDisplayTone _levelTone;
    int8_t _curGlyphs[kQBMaxDisplayGlyphs];
    int _curLen;
    QBDisplayTone _curTone;
    BOOL _lastDark;
    BOOL _dimmed;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        _cellW = 12.5;
        _cellH = 22.0;
        _scale = 2.0;
        _levelRatio = -1.0;
        _levelTone = QBDisplayToneNormal;
        _curLen = 0;
        _curTone = QBDisplayToneNormal;
        _lastDark = NO;
        _dimmed = NO;

        _badgeLayer = [CALayer layer];
        _badgeLayer.cornerRadius = 5.0;
        _badgeLayer.hidden = YES;
        [self.layer addSublayer:_badgeLayer];

        _meterTrackLayer = [CALayer layer];
        _meterTrackLayer.cornerRadius = 0.75;
        _meterTrackLayer.hidden = YES;
        [self.layer addSublayer:_meterTrackLayer];

        _meterFillLayer = [CALayer layer];
        _meterFillLayer.cornerRadius = 0.75;
        _meterFillLayer.hidden = YES;
        [self.layer addSublayer:_meterFillLayer];

        for (int i = 0; i < kQBMaxDisplayGlyphs; i++) {
            _curGlyphs[i] = -1;
            CALayer *l = [CALayer layer];
            l.hidden = YES;
            l.contentsGravity = kCAGravityResize;
            l.magnificationFilter = kCAFilterLinear;
            l.minificationFilter = kCAFilterLinear;
            [self.layer addSublayer:l];
            _slots[i] = l;
        }
        [self rebuildAtlasesIfNeededForce:YES];
    }
    return self;
}

- (void)dealloc {
    if (_normalAtlas) CGImageRelease(_normalAtlas);
    if (_elevatedAtlas) CGImageRelease(_elevatedAtlas);
    if (_warningAtlas) CGImageRelease(_warningAtlas);
}

- (BOOL)isFlipped { return NO; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self rebuildAtlasesIfNeededForce:NO];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    CGFloat s = self.window.backingScaleFactor;
    if (s >= 1.0 && fabs(s - _scale) > 0.01) {
        _scale = s;
        [self rebuildAtlasesIfNeededForce:YES];
    }
}

- (void)layout {
    [super layout];
    [self relayoutSlots];
}

- (CGImageRef)createAtlasWithColor:(CGColorRef)cgColor font:(CTFontRef)font recordAdvances:(BOOL)recordAdv {
    size_t pxCellW = (size_t)ceil(_cellW * _scale);
    size_t pxW = pxCellW * kQBGlyphCount;
    size_t pxH = (size_t)ceil(_cellH * _scale);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, pxW, pxH, 8, pxW * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;

    CGContextScaleCTM(ctx, _scale, _scale);
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetAllowsFontSmoothing(ctx, false);
    CGContextSetAllowsFontSubpixelPositioning(ctx, true);

    CGFloat capH = CTFontGetCapHeight(font);
    CGFloat baselineY = floor((_cellH - capH) * 0.5) + 0.5;

    const void *keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    const void *vals[2] = { font, cgColor };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 2,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);

    for (int i = 0; i < kQBGlyphCount; i++) {
        UniChar uc = (UniChar)kQBGlyphChars[i];
        CFStringRef str = CFStringCreateWithCharacters(kCFAllocatorDefault, &uc, 1);
        CFAttributedStringRef astr = CFAttributedStringCreate(kCFAllocatorDefault, str, attrs);
        CTLineRef line = CTLineCreateWithAttributedString(astr);

        double adv = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
        if (recordAdv) {
            _advances[i] = (uc == ' ') ? 3.0 : (CGFloat)ceil(adv);
        }
        CGFloat x = (CGFloat)i * _cellW + (_cellW - (CGFloat)adv) * 0.5;

        CGContextSetTextPosition(ctx, x, baselineY);
        CTLineDraw(line, ctx);

        CFRelease(line);
        CFRelease(astr);
        CFRelease(str);
    }

    CFRelease(attrs);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

- (CGImageRef)atlasForTone:(QBDisplayTone)tone {
    if (tone == QBDisplayToneWarning) return _warningAtlas;
    if (tone == QBDisplayToneElevated) return _elevatedAtlas;
    return _normalAtlas;
}

- (void)applyHairlineColorsForDark:(BOOL)isDark {
    CGColorRef trackCG = CGColorCreateSRGB(isDark ? 1.0 : 0.0,
                                           isDark ? 1.0 : 0.0,
                                           isDark ? 1.0 : 0.0,
                                           isDark ? 0.16 : 0.11);
    CGColorRef fillCG = NULL;
    if (_levelTone == QBDisplayToneElevated) {
        fillCG = CGColorCreateSRGB(1.0, isDark ? 0.624 : 0.584, isDark ? 0.039 : 0.0, 0.95);
    } else if (_levelTone == QBDisplayToneWarning) {
        fillCG = CGColorCreateSRGB(1.0, isDark ? 0.271 : 0.231, isDark ? 0.227 : 0.188, 1.0);
    } else {
        fillCG = CGColorCreateSRGB(isDark ? 1.0 : 0.0,
                                   isDark ? 1.0 : 0.0,
                                   isDark ? 1.0 : 0.0,
                                   isDark ? 0.72 : 0.62);
    }
    _meterTrackLayer.backgroundColor = trackCG;
    _meterFillLayer.backgroundColor = fillCG;
    CGColorRelease(trackCG);
    CGColorRelease(fillCG);
}

- (void)rebuildAtlasesIfNeededForce:(BOOL)force {
    NSAppearance *app = self.effectiveAppearance ?: [NSAppearance currentDrawingAppearance];
    NSAppearanceName best = [app bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    BOOL isDark = [best isEqualToString:NSAppearanceNameDarkAqua];
    if (!force && isDark == _lastDark && _normalAtlas != NULL) {
        return;
    }
    _lastDark = isDark;

    CGFloat s = self.window.backingScaleFactor;
    if (s >= 1.0) _scale = s;

    NSFont *normalFont = [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightMedium];
    NSFont *boldFont = [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightSemibold];
    CTFontRef ctNormal = (__bridge CTFontRef)normalFont;
    CTFontRef ctBold = (__bridge CTFontRef)boldFont;

    CGColorRef normalCG = CGColorCreateSRGB(isDark ? 1.0 : 0.0,
                                            isDark ? 1.0 : 0.0,
                                            isDark ? 1.0 : 0.0,
                                            isDark ? 0.96 : 0.88);
    CGColorRef elevCG = CGColorCreateSRGB(1.0,
                                          isDark ? 0.624 : 0.50,
                                          isDark ? 0.039 : 0.0,
                                          1.0);
    CGColorRef warnTextCG = CGColorCreateSRGB(1.0, 1.0, 1.0, 1.0);
    CGColorRef badgeRedCG = CGColorCreateSRGB(1.0,
                                              isDark ? 0.271 : 0.231,
                                              isDark ? 0.227 : 0.188,
                                              1.0);

    CGImageRef newNormal = [self createAtlasWithColor:normalCG font:ctNormal recordAdvances:YES];
    CGImageRef newElev = [self createAtlasWithColor:elevCG font:ctNormal recordAdvances:NO];
    CGImageRef newWarn = [self createAtlasWithColor:warnTextCG font:ctBold recordAdvances:NO];

    CGColorRelease(normalCG);
    CGColorRelease(elevCG);
    CGColorRelease(warnTextCG);

    if (_normalAtlas) CGImageRelease(_normalAtlas);
    if (_elevatedAtlas) CGImageRelease(_elevatedAtlas);
    if (_warningAtlas) CGImageRelease(_warningAtlas);
    _normalAtlas = newNormal;
    _elevatedAtlas = newElev;
    _warningAtlas = newWarn;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _badgeLayer.backgroundColor = badgeRedCG;
    CGColorRelease(badgeRedCG);
    [self applyHairlineColorsForDark:isDark];

    id activeContents = (__bridge id)[self atlasForTone:_curTone];
    for (int i = 0; i < kQBMaxDisplayGlyphs; i++) {
        _slots[i].contents = activeContents;
        _slots[i].contentsScale = _scale;
    }
    [self relayoutSlots];
    [CATransaction commit];
}

- (void)layoutMeterLayers {
    CGFloat bw = self.bounds.size.width;
    CGFloat bh = self.bounds.size.height;
    CGFloat barH = 1.5;
    CGFloat barY = floor((bh - _cellH) * 0.5) + 1.5;
    if (barY < 1.0) barY = 1.0;
    CGFloat trackX = 4.0;
    CGFloat trackW = MAX(0.0, bw - 8.0);
    _meterTrackLayer.frame = CGRectMake(trackX, barY, trackW, barH);
    CGFloat r = (_levelRatio > 0.0) ? MIN(1.0, _levelRatio) : 0.0;
    CGFloat fillW = (r > 0.0 && trackW > 0.0) ? MAX(1.5, round(trackW * r * _scale) / _scale) : 0.0;
    if (fillW > trackW) fillW = trackW;
    _meterFillLayer.frame = CGRectMake(trackX, barY, fillW, barH);
}

- (void)setLevelRatio:(CGFloat)ratio tone:(QBDisplayTone)tone {
    CGFloat next = (ratio < 0.0) ? -1.0 : MIN(1.0, ratio);
    BOOL nextHidden = (next < 0.0 || tone == QBDisplayToneWarning);
    BOOL toneChanged = (tone != _levelTone);
    if (nextHidden == _meterTrackLayer.hidden &&
        !toneChanged &&
        (nextHidden || fabs(next - _levelRatio) < 0.008)) {
        return;
    }
    _levelRatio = next;
    _levelTone = tone;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (toneChanged) {
        [self applyHairlineColorsForDark:_lastDark];
    }
    _meterTrackLayer.hidden = nextHidden;
    _meterFillLayer.hidden = nextHidden;
    if (!nextHidden) {
        [self layoutMeterLayers];
    }
    [CATransaction commit];
}

- (void)relayoutSlots {
    CGFloat bw = self.bounds.size.width;
    CGFloat bh = self.bounds.size.height;
    CGFloat pillH = 18.0;
    _badgeLayer.frame = CGRectMake(2.0, floor((bh - pillH) * 0.5), MAX(0.0, bw - 4.0), pillH);
    [self layoutMeterLayers];

    if (_curLen <= 0) return;
    CGFloat totalW = 0.0;
    for (int i = 0; i < _curLen; i++) {
        int idx = _curGlyphs[i];
        totalW += (idx >= 0 && idx < kQBGlyphCount) ? _advances[idx] : 7.0;
    }
    CGFloat x = floor((bw - totalW) * 0.5);
    CGFloat y = floor((bh - _cellH) * 0.5);

    for (int i = 0; i < _curLen; i++) {
        int idx = _curGlyphs[i];
        CGFloat adv = (idx >= 0 && idx < kQBGlyphCount) ? _advances[idx] : 7.0;
        CGFloat slotX = x - (_cellW - adv) * 0.5;
        _slots[i].frame = CGRectMake(slotX, y, _cellW, _cellH);
        x += adv;
    }
}

- (void)setDisplayText:(const char *)text length:(int)len tone:(QBDisplayTone)tone {
    if (len > kQBMaxDisplayGlyphs) len = kQBMaxDisplayGlyphs;
    int8_t nextGlyphs[kQBMaxDisplayGlyphs];
    for (int i = 0; i < len; i++) {
        nextGlyphs[i] = (int8_t)qb_glyph_index(text[i]);
    }

    BOOL lenChanged = (len != _curLen);
    BOOL toneChanged = (tone != _curTone);
    BOOL anyChanged = lenChanged || toneChanged;
    if (!anyChanged) {
        for (int i = 0; i < len; i++) {
            if (nextGlyphs[i] != _curGlyphs[i]) {
                anyChanged = YES;
                break;
            }
        }
    }
    if (!anyChanged) return;

    CGFloat invCount = 1.0 / (CGFloat)kQBGlyphCount;
    id activeContents = (__bridge id)[self atlasForTone:tone];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (toneChanged) {
        BOOL isWarn = (tone == QBDisplayToneWarning);
        _badgeLayer.hidden = !isWarn;
        for (int i = 0; i < kQBMaxDisplayGlyphs; i++) {
            _slots[i].contents = activeContents;
        }
        _curTone = tone;
        if (isWarn) {
            if (![NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion) {
                CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
                pulse.fromValue = @1.0;
                pulse.toValue = @0.38;
                pulse.duration = 0.55;
                pulse.autoreverses = YES;
                pulse.repeatCount = HUGE_VALF;
                pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
                [self.layer addAnimation:pulse forKey:@"quietbar.warnPulse"];
            }
        } else {
            [self.layer removeAnimationForKey:@"quietbar.warnPulse"];
        }
    }

    BOOL needsRelayout = lenChanged;
    for (int i = 0; i < len; i++) {
        if (lenChanged || nextGlyphs[i] != _curGlyphs[i]) {
            int oldIdx = _curGlyphs[i];
            int newIdx = nextGlyphs[i];
            if (oldIdx < 0 || newIdx < 0 || _advances[oldIdx] != _advances[newIdx]) {
                needsRelayout = YES;
            }
            _curGlyphs[i] = (int8_t)newIdx;
            if (newIdx >= 0) {
                _slots[i].contentsRect = CGRectMake((CGFloat)newIdx * invCount, 0.0, invCount, 1.0);
                _slots[i].hidden = NO;
            } else {
                _slots[i].hidden = YES;
            }
        }
    }
    for (int i = len; i < _curLen; i++) {
        _slots[i].hidden = YES;
        _curGlyphs[i] = -1;
    }
    _curLen = len;

    if (needsRelayout) {
        [self relayoutSlots];
    }

    [CATransaction commit];
}

- (void)setDimmed:(BOOL)dimmed {
    if (_dimmed == dimmed) return;
    _dimmed = dimmed;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.opacity = dimmed ? 0.48f : 1.0f;
    [CATransaction commit];
}

@end
