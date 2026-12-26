// Game controller -> key presses, for games that can't see a controller on iOS. Mac games that
// read controllers through IOHIDManager get nothing here, because iOS doesn't let apps do that.
// Info.plist SHIMControllerKeys (convert_app.py --controller-keys) maps button names to Mac
// virtual key codes, e.g. {"a": 49}. The left stick counts as the d-pad. Off without that key.
#import <GameController/GameController.h>
#import <UIKit/UIKit.h>

@interface NSObject (ShimKeyEvents)  // NSEvent and NSApplication, from AppKit.m
+ (id)keyEventWithType:(NSUInteger)type location:(CGPoint)p modifierFlags:(NSUInteger)flags timestamp:(NSTimeInterval)time windowNumber:(NSInteger)window
               context:(id)context characters:(NSString *)chars charactersIgnoringModifiers:(NSString *)plain isARepeat:(BOOL)repeat keyCode:(unsigned short)code;
- (void)postEvent:(id)event atStart:(BOOL)atStart;
@end

extern id NSApp;
static NSDictionary<NSString *, NSNumber *> *gKeys;
static NSSet<NSNumber *> *gDown;  // key codes the game thinks are held

static void SetKeysDown(NSSet<NSNumber *> *now) {
    NSMutableSet *changed = [NSMutableSet setWithSet:gDown ?: [NSSet set]];
    [changed unionSet:now];
    for (NSNumber *key in changed) {
        BOOL down = [now containsObject:key];
        if (down == [gDown containsObject:key]) continue;
        [NSApp postEvent:[NSClassFromString(@"NSEvent") keyEventWithType:down ? 10 : 11 location:CGPointZero modifierFlags:0
                                                               timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:0 context:nil
                                                              characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:key.unsignedShortValue]
                 atStart:NO];
    }
    gDown = [now copy];
}

static void ReadPad(GCExtendedGamepad *g) {
    NSMutableSet<NSNumber *> *now = [NSMutableSet new];
    void (^add)(NSString *, BOOL) = ^(NSString *name, BOOL on) { if (on && gKeys[name]) [now addObject:gKeys[name]]; };
    const float past = 0.5;
    add(@"up", g.dpad.up.pressed || g.leftThumbstick.yAxis.value > past);
    add(@"down", g.dpad.down.pressed || g.leftThumbstick.yAxis.value < -past);
    add(@"left", g.dpad.left.pressed || g.leftThumbstick.xAxis.value < -past);
    add(@"right", g.dpad.right.pressed || g.leftThumbstick.xAxis.value > past);
    add(@"a", g.buttonA.pressed);
    add(@"b", g.buttonB.pressed);
    add(@"x", g.buttonX.pressed);
    add(@"y", g.buttonY.pressed);
    add(@"lb", g.leftShoulder.pressed);
    add(@"rb", g.rightShoulder.pressed);
    add(@"lt", g.leftTrigger.value > past);
    add(@"rt", g.rightTrigger.value > past);
    add(@"ls", g.leftThumbstickButton.pressed);
    add(@"rs", g.rightThumbstickButton.pressed);
    add(@"start", g.buttonMenu.pressed);
    add(@"back", g.buttonOptions.pressed);
    SetKeysDown(now);
}

static void Listen(GCController *c) {
    GCExtendedGamepad *g = c.extendedGamepad;
    if (!g) { NSLog(@"SHIM controller keys: %@ has no standard layout", c.vendorName); return; }
    NSLog(@"SHIM controller keys: using %@", c.vendorName);
    g.buttonMenu.preferredSystemGestureState = GCSystemGestureStateDisabled;  // or iOS may keep the press
    g.buttonOptions.preferredSystemGestureState = GCSystemGestureStateDisabled;
    g.valueChangedHandler = ^(GCExtendedGamepad *pad, GCControllerElement *element) { ReadPad(pad); };
}

__attribute__((constructor)) static void ControllerKeysInit(void) {
    gKeys = NSBundle.mainBundle.infoDictionary[@"SHIMControllerKeys"];
    if (!gKeys.count) return;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    NSOperationQueue *main = NSOperationQueue.mainQueue;
    [nc addObserverForName:GCControllerDidConnectNotification object:nil queue:main usingBlock:^(NSNotification *n) { Listen(n.object); }];
    // Nothing reports the release after these, and a key left down stays down.
    void (^releaseAll)(NSNotification *) = ^(NSNotification *n) { SetKeysDown([NSSet set]); };
    [nc addObserverForName:GCControllerDidDisconnectNotification object:nil queue:main usingBlock:releaseAll];
    [nc addObserverForName:UISceneWillDeactivateNotification object:nil queue:main usingBlock:releaseAll];
    // Not before UIKit is up. GameController gets button presses through UIApplication, and a game that
    // runs the main queue before its first event poll (Mina) would get here before there is one:
    // controllers then connect, but no press ever arrives.
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:main usingBlock:^(NSNotification *n) {
        for (GCController *c in GCController.controllers) Listen(c);
    }];
}
