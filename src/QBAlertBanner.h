#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface QBAlertBanner : NSObject

@property (nonatomic, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, readonly, getter=isTestPreview) BOOL testPreview;

@property (nonatomic, copy, nullable) BOOL (^onLowerVolume)(int *outNewPercent);
@property (nonatomic, copy, nullable) void (^onSnooze)(void);
@property (nonatomic, copy, nullable) void (^onDismiss)(void);

- (void)showWithDBA:(int)currentDBA
            limitDB:(int)limitDB
       isNightLimit:(BOOL)isNightLimit
       sustainedSec:(int)sustainedSec
             avgDBA:(int)avgDBA
             hasAvg:(BOOL)hasAvg
       avgWindowSec:(int)avgWindowSec
   canControlVolume:(BOOL)canControlVolume
        testPreview:(BOOL)testPreview;

- (void)updateLiveDBA:(int)currentDBA
              limitDB:(int)limitDB
         isNightLimit:(BOOL)isNightLimit
         sustainedSec:(int)sustainedSec
               avgDBA:(int)avgDBA
               hasAvg:(BOOL)hasAvg
         avgWindowSec:(int)avgWindowSec
     canControlVolume:(BOOL)canControlVolume;

- (void)dismiss;

@end

NS_ASSUME_NONNULL_END
