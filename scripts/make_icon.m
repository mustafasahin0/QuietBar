#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdio.h>

static void draw_icon(CGContextRef ctx, CGFloat size) {
    CGFloat s = size / 1024.0;
    CGContextSaveGState(ctx);
    CGContextScaleCTM(ctx, s, s);
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

    // Standard macOS squircle geometry (824x824 centered in 1024x1024)
    CGRect sqRect = CGRectMake(100.0, 100.0, 824.0, 824.0);
    CGFloat radius = 186.0;
    CGPathRef sqPath = CGPathCreateWithRoundedRect(sqRect, radius, radius, NULL);

    // 1. Soft outer drop shadow
    CGContextSaveGState(ctx);
    CGColorRef shadowColor = CGColorCreateSRGB(0.0, 0.0, 0.0, 0.38);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0.0, -14.0 * s), 26.0 * s, shadowColor);
    CGContextSetRGBFillColor(ctx, 0.09, 0.095, 0.11, 1.0);
    CGContextAddPath(ctx, sqPath);
    CGContextFillPath(ctx);
    CGColorRelease(shadowColor);
    CGContextRestoreGState(ctx);

    // 2. Clip to squircle & draw dark obsidian vertical gradient (matching BasicTimer)
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, sqPath);
    CGContextClip(ctx);

    CGFloat bgComps[8] = {
        0.165, 0.170, 0.195, 1.0,
        0.075, 0.078, 0.092, 1.0
    };
    CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgComps, NULL, 2);
    CGContextDrawLinearGradient(ctx, bgGrad, CGPointMake(512, 924), CGPointMake(512, 100), 0);
    CGGradientRelease(bgGrad);

    // Subtle top sheen
    CGFloat sheenComps[8] = {
        1.0, 1.0, 1.0, 0.07,
        1.0, 1.0, 1.0, 0.00
    };
    CGGradientRef sheen = CGGradientCreateWithColorComponents(cs, sheenComps, NULL, 2);
    CGContextDrawRadialGradient(ctx, sheen, CGPointMake(512, 820), 0, CGPointMake(512, 760), 560, 0);
    CGGradientRelease(sheen);

    // Subtle red ambient glow near the right danger arc
    CGFloat glowComps[8] = {
        1.0, 0.271, 0.227, 0.24,
        1.0, 0.271, 0.227, 0.00
    };
    CGGradientRef redGlow = CGGradientCreateWithColorComponents(cs, glowComps, NULL, 2);
    CGContextDrawRadialGradient(ctx, redGlow, CGPointMake(710, 560), 0, CGPointMake(710, 560), 220, 0);
    CGGradientRelease(redGlow);

    // 3. Minimalist acoustic dB meter gauge (open-bottom 240-degree arc)
    CGPoint center = CGPointMake(512.0, 488.0);
    CGFloat dialR = 250.0;
    CGFloat ringW = 42.0;

    CGFloat startDeg = 210.0; // bottom-left
    CGFloat endDeg   = -30.0; // bottom-right (clockwise sweep = 240 deg)

    // Recessed gauge track
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineWidth(ctx, ringW);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.085);
    CGContextAddArc(ctx, center.x, center.y, dialR,
                    startDeg * M_PI / 180.0, endDeg * M_PI / 180.0, 1);
    CGContextStrokePath(ctx);

    // Quiet safe arc (crisp luminous white/emerald from 210 deg clockwise to 70 deg)
    CGContextSetRGBStrokeColor(ctx, 0.94, 0.96, 0.98, 0.96);
    CGContextAddArc(ctx, center.x, center.y, dialR,
                    210.0 * M_PI / 180.0, 72.0 * M_PI / 180.0, 1);
    CGContextStrokePath(ctx);

    // Approaching amber zone (56 deg to 24 deg)
    CGContextSetRGBStrokeColor(ctx, 1.0, 0.624, 0.039, 0.98);
    CGContextAddArc(ctx, center.x, center.y, dialR,
                    54.0 * M_PI / 180.0, 22.0 * M_PI / 180.0, 1);
    CGContextStrokePath(ctx);

    // Too-loud Apple systemRed danger arc (6 deg to -30 deg)
    CGContextSetRGBStrokeColor(ctx, 1.0, 0.271, 0.227, 1.0);
    CGContextAddArc(ctx, center.x, center.y, dialR,
                    4.0 * M_PI / 180.0, -30.0 * M_PI / 180.0, 1);
    CGContextStrokePath(ctx);

    // 5 crisp equalizer / acoustic wave bars centered inside the gauge
    const CGFloat barW = 30.0;
    const CGFloat barGap = 24.0;
    const CGFloat heights[5] = { 86.0, 164.0, 232.0, 146.0, 76.0 };
    CGFloat totalW = 5.0 * barW + 4.0 * barGap;
    CGFloat x0 = center.x - totalW * 0.5;
    for (int i = 0; i < 5; i++) {
        CGFloat bx = x0 + (CGFloat)i * (barW + barGap);
        CGFloat bh = heights[i];
        CGFloat by = center.y - bh * 0.5 - 12.0;
        CGRect br = CGRectMake(bx, by, barW, bh);
        CGPathRef bp = CGPathCreateWithRoundedRect(br, barW * 0.5, barW * 0.5, NULL);
        if (i == 2) {
            CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.98);
        } else if (i == 3) {
            CGContextSetRGBFillColor(ctx, 1.0, 0.271, 0.227, 0.96);
        } else {
            CGContextSetRGBFillColor(ctx, 0.94, 0.96, 0.98, 0.78);
        }
        CGContextAddPath(ctx, bp);
        CGContextFillPath(ctx);
        CGPathRelease(bp);
    }

    // 4. Subtle glass inner rim on squircle
    CGPathRef rimPath = CGPathCreateWithRoundedRect(CGRectInset(sqRect, 2.5, 2.5), radius - 2.5, radius - 2.5, NULL);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.14);
    CGContextSetLineWidth(ctx, 4.5);
    CGContextAddPath(ctx, rimPath);
    CGContextStrokePath(ctx);
    CGPathRelease(rimPath);

    CGContextRestoreGState(ctx);
    CGPathRelease(sqPath);
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(ctx);
}

static BOOL write_png(const char *path, int px) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:px
                      pixelsHigh:px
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
    CGContextClearRect(ctx, CGRectMake(0, 0, px, px));
    draw_icon(ctx, (CGFloat)px);
    [NSGraphicsContext restoreGraphicsState];

    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 3) {
            fprintf(stderr, "Usage: make_icon <iconset_dir> <preview_png>\n");
            return 1;
        }
        const char *dir = argv[1];
        const char *preview = argv[2];

        struct { const char *name; int px; } specs[] = {
            { "icon_16x16.png",       16 },
            { "icon_16x16@2x.png",    32 },
            { "icon_32x32.png",       32 },
            { "icon_32x32@2x.png",    64 },
            { "icon_128x128.png",    128 },
            { "icon_128x128@2x.png", 256 },
            { "icon_256x256.png",    256 },
            { "icon_256x256@2x.png", 512 },
            { "icon_512x512.png",    512 },
            { "icon_512x512@2x.png",1024 }
        };

        for (size_t i = 0; i < sizeof(specs) / sizeof(specs[0]); i++) {
            char path[512];
            snprintf(path, sizeof(path), "%s/%s", dir, specs[i].name);
            if (!write_png(path, specs[i].px)) {
                fprintf(stderr, "Failed writing %s\n", path);
                return 1;
            }
        }
        if (!write_png(preview, 512)) {
            fprintf(stderr, "Failed writing %s\n", preview);
            return 1;
        }
    }
    return 0;
}
