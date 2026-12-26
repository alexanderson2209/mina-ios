// iOS keeps the screen at 60 pictures a second unless an app asks for more, whatever the game's own setting says.
// This follows that setting (convert_app.py --game-variable fps=...) and asks for the same rate with a display link,
// as the Hades II port does. The link does nothing else and only exists above 60. Info.plist has to allow it too
// (CADisableMinimumFrameDurationOnPhone). SHIM_FPS_TEST=120 in the environment stands in for the setting.
#import "ShimGame.h"
#import <UIKit/UIKit.h>

@interface ShimRateRequest : NSObject
@end
@implementation ShimRateRequest
- (void)tick:(CADisplayLink *)link {}
@end

static void FollowTheGame(int32_t *fps) {
    static CADisplayLink *link;
    static int32_t asked = 60;
    const char *test = getenv("SHIM_FPS_TEST");
    if (test && atoi(test) > 0) *fps = atoi(test);
    int32_t now = *fps;
    if (now == asked) return;
    asked = now;
    [link invalidate];
    link = nil;
    if (now > 60 && now <= 240) {
        link = [CADisplayLink displayLinkWithTarget:[ShimRateRequest new] selector:@selector(tick:)];
        link.preferredFrameRateRange = CAFrameRateRangeMake(now, now, now);
        [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    UIScreen *screen = ((UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject).screen;
    NSLog(@"SHIM the game wants %d fps; this screen can do %ld", now, (long)screen.maximumFramesPerSecond);
}

__attribute__((constructor)) static void FrameRateInit(void) {
    int32_t *fps = ShimGameVariable(@"fps");
    if (!fps) return;
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        [NSRunLoop.mainRunLoop addTimer:[NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) { FollowTheGame(fps); }] forMode:NSRunLoopCommonModes];
    }];
}
