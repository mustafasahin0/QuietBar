#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(int, QBDisplayTone) {
    QBDisplayToneNormal   = 0,
    QBDisplayToneElevated = 1,
    QBDisplayToneWarning  = 2
};

@interface QBStatusDisplayView : NSView

- (void)setDisplayText:(const char *)text length:(int)len tone:(QBDisplayTone)tone;
- (void)setLevelRatio:(CGFloat)ratio tone:(QBDisplayTone)tone; // < 0 hides hairline
- (void)setDimmed:(BOOL)dimmed;

@end

NS_ASSUME_NONNULL_END
