#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#include <math.h>
#include <stdio.h>

static CGFloat measure_str(const char *utf8, CTFontRef font) {
    CFStringRef s = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    const void *keys[1] = { kCTFontAttributeName };
    const void *vals[1] = { font };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 1,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef as = CFAttributedStringCreate(kCFAllocatorDefault, s, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(as);
    CGFloat w = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line); CFRelease(as); CFRelease(attrs); CFRelease(s);
    return w;
}

static void draw_str(CGContextRef ctx, const char *utf8, CGFloat x, CGFloat y, CTFontRef font, CGColorRef color) {
    CFStringRef s = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    const void *keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    const void *vals[2] = { font, color };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 2,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef as = CFAttributedStringCreate(kCFAllocatorDefault, s, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(as);
    CGContextSetTextPosition(ctx, x, y);
    CTLineDraw(line, ctx);
    CFRelease(line); CFRelease(as); CFRelease(attrs); CFRelease(s);
}

static void draw_centered(CGContextRef ctx, const char *utf8, CGRect r, CTFontRef font, CGColorRef color) {
    CGFloat w = measure_str(utf8, font);
    CGFloat cap = CTFontGetCapHeight(font);
    draw_str(ctx, utf8, r.origin.x + floor((r.size.width - w) * 0.5),
             r.origin.y + floor((r.size.height - cap) * 0.5) + 0.5, font, color);
}

static void fill_rrect(CGContextRef ctx, CGRect r, CGFloat rad) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
    CGContextAddPath(ctx, p);
    CGContextFillPath(ctx);
    CGPathRelease(p);
}

static void stroke_rrect(CGContextRef ctx, CGRect r, CGFloat rad, CGFloat lw) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
    CGContextSetLineWidth(ctx, lw);
    CGContextAddPath(ctx, p);
    CGContextStrokePath(ctx);
    CGPathRelease(p);
}

static void draw_card(CGContextRef ctx, CGRect r) {
    CGContextSetRGBFillColor(ctx, 0.088, 0.095, 0.115, 1.0);
    fill_rrect(ctx, r, 14.0);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.11);
    stroke_rrect(ctx, r, 14.0, 1.0);
}

static void draw_menubar(CGContextRef ctx, CGRect card, const char *dbText, BOOL isRed, BOOL isDimmed, CGFloat ratio, CGFloat *outCenterX) {
    CGFloat barH = 28.0;
    CGRect bar = CGRectMake(card.origin.x, CGRectGetMaxY(card) - barH, card.size.width, barH);
    CGContextSaveGState(ctx);
    CGPathRef clip = CGPathCreateWithRoundedRect(card, 14.0, 14.0, NULL);
    CGContextAddPath(ctx, clip);
    CGContextClip(ctx);

    CGContextSetRGBFillColor(ctx, 0.125, 0.132, 0.155, 0.96);
    CGContextFillRect(ctx, bar);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.08);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextMoveToPoint(ctx, bar.origin.x, bar.origin.y + 0.5);
    CGContextAddLineToPoint(ctx, CGRectGetMaxX(bar), bar.origin.y + 0.5);
    CGContextStrokePath(ctx);

    CTFontRef barFont = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightMedium];
    CTFontRef barSemi = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightSemibold];
    CTFontRef sysFont = (__bridge CTFontRef)[NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];

    CGColorRef w95 = CGColorCreateSRGB(1, 1, 1, isDimmed ? 0.48 : 0.96);
    CGColorRef w55 = CGColorCreateSRGB(1, 1, 1, 0.55);
    CGColorRef w100 = CGColorCreateSRGB(1, 1, 1, 1.0);

    CGFloat textY = bar.origin.y + 9.5;
    const char *clk = "22:15";
    CGFloat clkW = measure_str(clk, barFont);
    CGFloat clkX = CGRectGetMaxX(bar) - 14.0 - clkW;
    draw_str(ctx, clk, clkX, textY, barFont, w55);

    CGFloat batX = clkX - 28.0, batY = bar.origin.y + 9.0;
    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 0.45);
    stroke_rrect(ctx, CGRectMake(batX, batY, 18.0, 10.0), 2.5, 1.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.45);
    CGContextFillRect(ctx, CGRectMake(batX + 2.0, batY + 2.0, 12.0, 6.0));
    CGContextFillRect(ctx, CGRectMake(batX + 19.0, batY + 3.0, 1.5, 4.0));

    CGFloat pillW = 52.0;
    CGFloat pillX = batX - 14.0 - pillW;
    if (outCenterX) *outCenterX = pillX + pillW * 0.5;

    if (isRed) {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat gc[8] = { 1.0, 0.271, 0.227, 0.35, 1.0, 0.271, 0.227, 0.0 };
        CGGradientRef g = CGGradientCreateWithColorComponents(cs, gc, NULL, 2);
        CGContextDrawRadialGradient(ctx, g, CGPointMake(pillX + pillW * 0.5, bar.origin.y + barH * 0.5), 0,
                                    CGPointMake(pillX + pillW * 0.5, bar.origin.y + barH * 0.5), 42.0, 0);
        CGGradientRelease(g); CGColorSpaceRelease(cs);

        CGContextSetRGBFillColor(ctx, 1.0, 0.271, 0.227, 1.0);
        fill_rrect(ctx, CGRectMake(pillX + 2.0, bar.origin.y + 5.0, pillW - 4.0, 18.0), 5.0);
        CGFloat tw = measure_str(dbText, barSemi);
        draw_str(ctx, dbText, pillX + floor((pillW - tw) * 0.5), textY, barSemi, w100);
    } else {
        CGFloat tw = measure_str(dbText, barFont);
        draw_str(ctx, dbText, pillX + floor((pillW - tw) * 0.5), textY, barFont, w95);
        if (ratio >= 0.0) {
            CGFloat tx = pillX + 4.0, twBar = pillW - 8.0, by = bar.origin.y + 4.5;
            CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.16);
            fill_rrect(ctx, CGRectMake(tx, by, twBar, 1.5), 0.75);
            CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.74);
            fill_rrect(ctx, CGRectMake(tx, by, MAX(2.0, twBar * ratio), 1.5), 0.75);
        }
    }

    draw_str(ctx, "QuietBar", bar.origin.x + 14.0, textY, sysFont, w55);
    CGColorRelease(w95); CGColorRelease(w55); CGColorRelease(w100);
    CGPathRelease(clip);
    CGContextRestoreGState(ctx);
}

static void draw_popover(CGContextRef ctx, CGFloat ox, CGFloat oy) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, ox, oy);
    CGRect bounds = CGRectMake(0, 0, 276.0, 342.0);

    // Shadow + dark glass card
    CGContextSaveGState(ctx);
    CGColorRef sc = CGColorCreateSRGB(0, 0, 0, 0.58);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -10), 24, sc);
    CGContextSetRGBFillColor(ctx, 0.145, 0.145, 0.157, 0.98);
    fill_rrect(ctx, CGRectInset(bounds, 0.5, 0.5), 12.0);
    CGColorRelease(sc);
    CGContextRestoreGState(ctx);

    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 0.16);
    stroke_rrect(ctx, CGRectInset(bounds, 0.5, 0.5), 12.0, 1.0);
    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 0.05);
    stroke_rrect(ctx, CGRectInset(bounds, 1.5, 1.5), 11.0, 1.0);

    CGColorRef fg     = CGColorCreateSRGB(1, 1, 1, 0.96);
    CGColorRef secFG  = CGColorCreateSRGB(1, 1, 1, 0.64);
    CGColorRef muted  = CGColorCreateSRGB(1, 1, 1, 0.42);
    CGColorRef white  = CGColorCreateSRGB(1, 1, 1, 1.0);
    CGColorRef blue   = CGColorCreateSRGB(0.04, 0.52, 1.0, 1.0);
    CGColorRef green  = CGColorCreateSRGB(0.19, 0.82, 0.35, 1.0);
    CGColorRef indigo = CGColorCreateSRGB(0.46, 0.45, 0.96, 1.0);

    CTFontRef bigF   = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:19.0 weight:NSFontWeightSemibold];
    CTFontRef pillF  = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
    CTFontRef boldF  = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightSemibold];
    CTFontRef smallF = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:10.0 weight:NSFontWeightRegular];

    // Header
    draw_str(ctx, "54 dB", 12.0, 314.0, bigF, fg);
    CGRect stR = CGRectMake(80.0, 311.0, 68.0, 19.0);
    CGContextSetRGBFillColor(ctx, 0.19, 0.82, 0.35, 0.18);
    fill_rrect(ctx, stR, 9.5);
    draw_centered(ctx, "Listening", stR, boldF, green);

    // Header action glyphs (speaker-, bell, x)
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.62);
    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 0.62);
    CGContextSetLineWidth(ctx, 1.35);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    // Speaker-
    CGPoint sc1 = CGPointMake(198.0, 321.0);
    CGContextMoveToPoint(ctx, sc1.x-5.5, sc1.y-2.0); CGContextAddLineToPoint(ctx, sc1.x-3.0, sc1.y-2.0);
    CGContextAddLineToPoint(ctx, sc1.x+0.2, sc1.y-4.6); CGContextAddLineToPoint(ctx, sc1.x+0.2, sc1.y+4.6);
    CGContextAddLineToPoint(ctx, sc1.x-3.0, sc1.y+2.0); CGContextAddLineToPoint(ctx, sc1.x-5.5, sc1.y+2.0);
    CGContextClosePath(ctx); CGContextFillPath(ctx);
    CGContextMoveToPoint(ctx, sc1.x+2.5, sc1.y); CGContextAddLineToPoint(ctx, sc1.x+6.0, sc1.y); CGContextStrokePath(ctx);
    // Bell
    CGPoint bc = CGPointMake(226.0, 321.0);
    CGContextMoveToPoint(ctx, bc.x-4.2, bc.y-2.6); CGContextAddLineToPoint(ctx, bc.x+4.2, bc.y-2.6); CGContextStrokePath(ctx);
    CGContextAddArc(ctx, bc.x, bc.y+0.8, 3.2, 0, M_PI, 0);
    CGContextMoveToPoint(ctx, bc.x-3.2, bc.y+0.8); CGContextAddLineToPoint(ctx, bc.x-3.8, bc.y-2.6);
    CGContextMoveToPoint(ctx, bc.x+3.2, bc.y+0.8); CGContextAddLineToPoint(ctx, bc.x+3.8, bc.y-2.6); CGContextStrokePath(ctx);
    CGContextAddArc(ctx, bc.x, bc.y-4.3, 1.1, 0, 2.0*M_PI, 0); CGContextFillPath(ctx);
    // Quit x
    CGPoint qc = CGPointMake(254.0, 321.0);
    CGContextMoveToPoint(ctx, qc.x-3.8, qc.y-3.8); CGContextAddLineToPoint(ctx, qc.x+3.8, qc.y+3.8);
    CGContextMoveToPoint(ctx, qc.x-3.8, qc.y+3.8); CGContextAddLineToPoint(ctx, qc.x+3.8, qc.y-3.8); CGContextStrokePath(ctx);

    // Live meter bar (54 dB on 30..90 scale = 0.40; Avg 51 = 0.35; Limit 65 = 0.583)
    CGRect mR = CGRectMake(12.0, 286.0, 252.0, 10.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.12);
    fill_rrect(ctx, mR, 5.0);
    CGContextSetRGBFillColor(ctx, 0.19, 0.82, 0.35, 1.0);
    fill_rrect(ctx, CGRectMake(12.0, 286.0, 252.0 * 0.40, 10.0), 5.0);
    CGContextSetRGBFillColor(ctx, 0.04, 0.52, 1.0, 1.0);
    fill_rrect(ctx, CGRectMake(12.0 + 252.0 * 0.35 - 1.5, 287.0, 3.0, 8.0), 1.5);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.96);
    fill_rrect(ctx, CGRectMake(12.0 + 252.0 * 0.583 - 1.0, 284.0, 2.0, 14.0), 1.0);

    // Rolling Avg row
    CGRect avgR = CGRectMake(12.0, 254.0, 160.0, 24.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.07);
    fill_rrect(ctx, avgR, 6.5);
    draw_centered(ctx, "Avg 1m \xC2\xB7 51 dB", avgR, boldF, fg);

    CGRect barR = CGRectMake(178.0, 254.0, 86.0, 24.0);
    CGContextSetRGBFillColor(ctx, 0.04, 0.52, 1.0, 0.22);
    fill_rrect(ctx, barR, 6.5);
    CGContextSetRGBStrokeColor(ctx, 0.04, 0.52, 1.0, 0.55);
    stroke_rrect(ctx, CGRectInset(barR, 0.5, 0.5), 6.5, 1.0);
    draw_centered(ctx, "Bar: Avg", barR, boldF, blue);

    // Slider row
    draw_str(ctx, "Noise Limit", 12.0, 239.0, pillF, secFG);
    CGFloat lw = measure_str("65 dB", boldF);
    draw_str(ctx, "65 dB", 264.0 - lw, 239.0, boldF, fg);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.16);
    fill_rrect(ctx, CGRectMake(12.0, 227.0, 252.0, 4.0), 2.0);
    CGFloat kx = 12.0 + 252.0 * ((65.0 - 35.0) / 55.0);
    CGContextSetRGBFillColor(ctx, 0.04, 0.52, 1.0, 1.0);
    fill_rrect(ctx, CGRectMake(12.0, 227.0, kx - 12.0, 4.0), 2.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1.0);
    CGContextAddArc(ctx, kx, 229.0, 5.5, 0, 2.0 * M_PI, 0); CGContextFillPath(ctx);
    CGContextSetRGBStrokeColor(ctx, 0.04, 0.52, 1.0, 1.0);
    CGContextSetLineWidth(ctx, 1.5);
    CGContextAddArc(ctx, kx, 229.0, 5.5, 0, 2.0 * M_PI, 0); CGContextStrokePath(ctx);

    // Presets
    const char *pLbl[3] = { "Night \xC2\xB7 55", "Apt \xC2\xB7 65", "Day \xC2\xB7 75" };
    for (int i = 0; i < 3; i++) {
        CGRect pr = CGRectMake(12.0 + i * 86.0, 192.0, 80.0, 24.0);
        BOOL sel = (i == 1);
        if (sel) {
            CGContextSetRGBFillColor(ctx, 0.04, 0.52, 1.0, 0.24);
            fill_rrect(ctx, pr, 6.5);
            CGContextSetRGBStrokeColor(ctx, 0.04, 0.52, 1.0, 0.55);
            stroke_rrect(ctx, CGRectInset(pr, 0.5, 0.5), 6.5, 1.0);
        } else {
            CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.07);
            fill_rrect(ctx, pr, 6.5);
        }
        draw_centered(ctx, pLbl[i], pr, sel ? boldF : pillF, sel ? blue : secFG);
    }

    // Dynamic Auto Volume toggle row
    CGRect avR = CGRectMake(12.0, 158.0, 252.0, 24.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.07);
    fill_rrect(ctx, avR, 6.5);
    draw_str(ctx, "Auto Volume", avR.origin.x + 10.0, avR.origin.y + 8.0, boldF, fg);
    CGRect avSwR = CGRectMake(CGRectGetMaxX(avR) - 36.0, avR.origin.y + 5.0, 26.0, 14.0);
    CGContextSetRGBFillColor(ctx, 0.19, 0.82, 0.35, 1.0);
    fill_rrect(ctx, avSwR, 7.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.96);
    CGContextAddArc(ctx, CGRectGetMaxX(avSwR) - 7.0, CGRectGetMidY(avSwR), 5.0, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);

    // Monitor mode segmented pill
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.07);
    fill_rrect(ctx, CGRectMake(12.0, 126.0, 252.0, 24.0), 7.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.16);
    fill_rrect(ctx, CGRectMake(13.5, 127.5, 123.0, 21.0), 5.5);
    draw_centered(ctx, "Auto (Playing)", CGRectMake(12.0, 126.0, 126.0, 24.0), boldF, fg);
    draw_centered(ctx, "Always On", CGRectMake(138.0, 126.0, 126.0, 24.0), pillF, secFG);

    // Night Quiet Hours row
    CGRect qtR = CGRectMake(12.0, 94.0, 126.0, 24.0);
    CGContextSetRGBFillColor(ctx, 0.46, 0.45, 0.96, 0.24);
    fill_rrect(ctx, qtR, 6.5);
    draw_centered(ctx, "\xE2\x98\xBE Night Hours: On", qtR, boldF, indigo);
    CGRect qrR = CGRectMake(144.0, 94.0, 120.0, 24.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.07);
    fill_rrect(ctx, qrR, 6.5);
    draw_centered(ctx, "22:00 \xE2\x80\x93 08:00", qrR, pillF, secFG);

    // Utility row: Calibration + Test Banner
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.07);
    fill_rrect(ctx, CGRectMake(12.0, 62.0, 148.0, 24.0), 6.5);
    draw_centered(ctx, "\xE2\x88\x92", CGRectMake(12.0, 62.0, 26.0, 24.0), boldF, secFG);
    draw_centered(ctx, "Cal 0 dB", CGRectMake(38.0, 62.0, 96.0, 24.0), pillF, secFG);
    draw_centered(ctx, "+", CGRectMake(134.0, 62.0, 26.0, 24.0), boldF, secFG);

    CGRect tsR = CGRectMake(166.0, 62.0, 98.0, 24.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.07);
    fill_rrect(ctx, tsR, 6.5);
    draw_centered(ctx, "Test Banner", tsR, pillF, secFG);

    // Dedicated Launch at Login toggle row
    CGRect lgR = CGRectMake(12.0, 30.0, 252.0, 24.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.07);
    fill_rrect(ctx, lgR, 6.5);
    draw_str(ctx, "Launch at Login", lgR.origin.x + 10.0, lgR.origin.y + 8.0, boldF, fg);
    CGRect swR = CGRectMake(CGRectGetMaxX(lgR) - 36.0, lgR.origin.y + 5.0, 26.0, 14.0);
    CGContextSetRGBFillColor(ctx, 0.19, 0.82, 0.35, 1.0);
    fill_rrect(ctx, swR, 7.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.96);
    CGContextAddArc(ctx, CGRectGetMaxX(swR) - 7.0, CGRectGetMidY(swR), 5.0, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);

    // Footer
    draw_str(ctx, "1m Room Est \xC2\xB7 Vol 45%", 12.0, 9.5, smallF, muted);
    CGFloat uw = measure_str("Up to date", smallF);
    draw_str(ctx, "Up to date", 264.0 - uw, 9.5, smallF, green);

    CGColorRelease(fg); CGColorRelease(secFG); CGColorRelease(muted);
    CGColorRelease(white); CGColorRelease(blue); CGColorRelease(green); CGColorRelease(indigo);
    CGContextRestoreGState(ctx);
}

static void draw_hud_banner(CGContextRef ctx, CGFloat ox, CGFloat oy, CGFloat scale) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, ox, oy);
    CGContextScaleCTM(ctx, scale, scale);
    CGRect bounds = CGRectMake(0, 0, 392.0, 92.0);

    CGContextSaveGState(ctx);
    CGColorRef sc = CGColorCreateSRGB(0, 0, 0, 0.55);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -8), 20, sc);
    CGContextSetRGBFillColor(ctx, 0.135, 0.135, 0.150, 0.97);
    fill_rrect(ctx, CGRectInset(bounds, 0.75, 0.75), 16.0);
    CGColorRelease(sc);
    CGContextRestoreGState(ctx);

    CGContextSetRGBStrokeColor(ctx, 1.0, 0.271, 0.227, 0.45);
    stroke_rrect(ctx, CGRectInset(bounds, 0.75, 0.75), 16.0, 1.25);

    // Red circular acoustic badge
    CGContextSetRGBFillColor(ctx, 1.0, 0.25, 0.21, 1.0);
    CGContextAddArc(ctx, 38.0, 46.0, 22.0, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 1);
    CGContextSetLineWidth(ctx, 2.0);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextMoveToPoint(ctx, 28.0, 42.5); CGContextAddLineToPoint(ctx, 31.8, 42.5);
    CGContextAddLineToPoint(ctx, 37.2, 37.5); CGContextAddLineToPoint(ctx, 37.2, 54.5);
    CGContextAddLineToPoint(ctx, 31.8, 49.5); CGContextAddLineToPoint(ctx, 28.0, 49.5);
    CGContextClosePath(ctx); CGContextFillPath(ctx);
    CGContextAddArc(ctx, 38.0, 46.0, 5.2, -0.78, 0.78, 0); CGContextStrokePath(ctx);
    CGContextAddArc(ctx, 38.0, 46.0, 9.2, -0.82, 0.82, 0); CGContextStrokePath(ctx);

    CTFontRef tF = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:14.5 weight:NSFontWeightSemibold];
    CTFontRef sF = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightRegular];
    CTFontRef bF = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightSemibold];
    CGColorRef fg = CGColorCreateSRGB(1, 1, 1, 0.96);
    CGColorRef sec = CGColorCreateSRGB(1, 1, 1, 0.68);
    CGColorRef w100 = CGColorCreateSRGB(1, 1, 1, 1.0);

    draw_str(ctx, "Too Loud \xC2\xB7 68 dB", 72.0, 62.0, tF, fg);
    draw_str(ctx, "Above 55 dB Night limit \xC2\xB7 1m avg 61 dB", 72.0, 44.0, sF, sec);

    CGRect lR = CGRectMake(72.0, 12.0, 132.0, 24.0);
    CGContextSetRGBFillColor(ctx, 1.0, 0.271, 0.227, 0.92);
    fill_rrect(ctx, lR, 7.0);
    draw_centered(ctx, "Lower Volume", lR, bF, w100);

    CGRect snR = CGRectMake(212.0, 12.0, 94.0, 24.0);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.11);
    fill_rrect(ctx, snR, 7.0);
    draw_centered(ctx, "Snooze 15m", snR, bF, sec);

    CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 0.62);
    CGContextSetLineWidth(ctx, 1.55);
    CGContextMoveToPoint(ctx, 363.2, 67.2); CGContextAddLineToPoint(ctx, 370.8, 74.8);
    CGContextMoveToPoint(ctx, 363.2, 74.8); CGContextAddLineToPoint(ctx, 370.8, 67.2);
    CGContextStrokePath(ctx);

    CGColorRelease(fg); CGColorRelease(sec); CGColorRelease(w100);
    CGContextRestoreGState(ctx);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        const char *outPath = (argc > 1) ? argv[1] : "docs/preview.png";
        CGFloat W = 780.0, H = 476.0, scale = 2.0;

        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL
                          pixelsWide:(NSInteger)(W * scale)
                          pixelsHigh:(NSInteger)(H * scale)
                       bitsPerSample:8
                     samplesPerPixel:4
                            hasAlpha:YES
                            isPlanar:NO
                      colorSpaceName:NSCalibratedRGBColorSpace
                         bytesPerRow:0
                        bitsPerPixel:0];
        NSGraphicsContext *gctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:gctx];
        CGContextRef ctx = gctx.CGContext;
        CGContextScaleCTM(ctx, scale, scale);
        CGContextSetAllowsAntialiasing(ctx, true);
        CGContextSetShouldAntialias(ctx, true);

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat bgc[8] = { 0.065, 0.070, 0.088, 1.0, 0.043, 0.047, 0.058, 1.0 };
        CGGradientRef bg = CGGradientCreateWithColorComponents(cs, bgc, NULL, 2);
        CGContextDrawLinearGradient(ctx, bg, CGPointMake(0, H), CGPointMake(0, 0), 0);
        CGGradientRelease(bg); CGColorSpaceRelease(cs);

        CTFontRef capBold = (__bridge CTFontRef)[NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
        CTFontRef capSub  = (__bridge CTFontRef)[NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        CGColorRef fgMain = CGColorCreateSRGB(0.95, 0.96, 0.98, 0.95);
        CGColorRef fgMute = CGColorCreateSRGB(0.60, 0.63, 0.69, 0.95);

        // Left tall card: Menubar + Live Popover
        CGRect leftCard = CGRectMake(20.0, 20.0, 354.0, 436.0);
        draw_card(ctx, leftCard);
        CGFloat tcx = 0;
        draw_menubar(ctx, leftCard, "51 dB", NO, NO, 0.60, &tcx);
        draw_popover(ctx, floor(leftCard.origin.x + (leftCard.size.width - 276.0) * 0.5),
                     CGRectGetMaxY(leftCard) - 28.0 - 342.0 - 10.0);
        draw_str(ctx, "Live Room dBA + Auto Volume Popover", leftCard.origin.x + 20.0, leftCard.origin.y + 34.0, capBold, fgMain);
        draw_str(ctx, "Zero-Metal UI · Auto-Lower & Restore · Night Hours", leftCard.origin.x + 20.0, leftCard.origin.y + 15.0, capSub, fgMute);

        // Top-right card: Standby 0.0% CPU
        CGRect trCard = CGRectMake(392.0, 302.0, 368.0, 154.0);
        draw_card(ctx, trCard);
        draw_menubar(ctx, trCard, "-- dB", NO, YES, -1.0, NULL);
        draw_str(ctx, "Auto Standby \xC2\xB7 0.0% Idle CPU", trCard.origin.x + 20.0, trCard.origin.y + 72.0, capBold, fgMain);
        draw_str(ctx, "Tears down built-in mic when silent or on headphones", trCard.origin.x + 20.0, trCard.origin.y + 50.0, capSub, fgMute);
        draw_str(ctx, "13.3 MB RAM · Orange mic dot off · Bluetooth-safe", trCard.origin.x + 20.0, trCard.origin.y + 30.0, capSub, fgMute);

        // Bottom-right card: Red Alert Pill + Floating HUD Banner
        CGRect brCard = CGRectMake(392.0, 20.0, 368.0, 264.0);
        draw_card(ctx, brCard);
        draw_menubar(ctx, brCard, "68 dB", YES, NO, -1.0, NULL);
        draw_hud_banner(ctx, brCard.origin.x + 20.0, brCard.origin.y + 92.0, 0.84);
        draw_str(ctx, "Pulsing Red Alert + Floating HUD Banner", brCard.origin.x + 20.0, brCard.origin.y + 42.0, capBold, fgMain);
        draw_str(ctx, "1-click Lower Volume (-15%), Snooze 15m & fallback HUD", brCard.origin.x + 20.0, brCard.origin.y + 22.0, capSub, fgMute);

        CGColorRelease(fgMain); CGColorRelease(fgMute);
        [NSGraphicsContext restoreGraphicsState];

        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (![png writeToFile:[NSString stringWithUTF8String:outPath] atomically:YES]) {
            fprintf(stderr, "Failed writing %s\n", outPath);
            return 1;
        }
    }
    return 0;
}
