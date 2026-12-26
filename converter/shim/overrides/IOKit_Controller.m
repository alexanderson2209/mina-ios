// A game controller for Mac games that look for one through IOHIDManager, which iOS doesn't offer to
// apps. The game is shown one HID game pad: the connected controller, or else the on-screen buttons
// (AppKit_TouchControls.m). It then picks its own button prompts, as on a Mac.
//
// The pads copy real ones that SDL2 already has a Mac layout for. Xbox One pads aren't among them,
// because SDL2 refuses to read those through IOHIDManager; the Xbox 360 pad has the same buttons.
// Off when Info.plist has SHIMControllerKeys, which sends key presses instead.
#import <GameController/GameController.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "ShimPad.h"
#import "ShimLag.h"

#define EXPORT __attribute__((visibility("default")))
typedef int IOReturn_;
enum { kSuccess = 0, kUnsupported = (int)0xe00002c7 };
enum { kPageDesktop = 1, kPageButton = 9, kUsageGamePad = 5, kUsageX = 0x30, kUsageHat = 0x39 };
enum { kTypeAxis = 3, kTypeButton = 2 };  // IOHIDElementType

typedef void (*DeviceCallback)(void *ctx, IOReturn_ result, void *sender, CFTypeRef device);
typedef void (*RemovalCallback)(void *ctx, IOReturn_ result, void *sender);

// What each pad's elements report. Axes are in the order X, Y, Z, Rx, Ry, Rz.
typedef enum { LX, LY, RX, RY, LT, RT } Axis;
typedef struct {
    const char *name, *maker;
    int vendor, product, version;
    Axis axes[6]; int axisCount;
    ShimPadButton buttons[16]; int buttonCount;
    BOOL hat;  // the d-pad is a hat switch, not four buttons
} PadModel;

// Version 1.14, as a real one reports. SDL2 on a Mac takes version 0 for Steam's virtual pad and ignores it.
static const PadModel kXbox = {"Xbox 360 Controller", "Microsoft", 0x045e, 0x028e, 0x114, {LX, LY, LT, RX, RY, RT}, 6,
    {ShimPadA, ShimPadB, ShimPadX, ShimPadY, ShimPadLB, ShimPadRB, ShimPadLS, ShimPadRS, ShimPadStart, ShimPadBack, ShimPadNone,
     ShimPadUp, ShimPadDown, ShimPadLeft, ShimPadRight}, 15, NO};
static const PadModel kPS4 = {"Wireless Controller", "Sony Interactive Entertainment", 0x054c, 0x09cc, 0x100, {LX, LY, RX, LT, RT, RY}, 6,
    {ShimPadX, ShimPadA, ShimPadB, ShimPadY, ShimPadLB, ShimPadRB, ShimPadLT, ShimPadRT, ShimPadBack, ShimPadStart, ShimPadLS, ShimPadRS,
     ShimPadNone, ShimPadNone}, 14, YES};
static const PadModel kSwitch = {"Pro Controller", "Nintendo Co., Ltd.", 0x057e, 0x2009, 0, {LX, LY, RX, RY}, 4,
    {ShimPadA, ShimPadB, ShimPadX, ShimPadY, ShimPadLB, ShimPadRB, ShimPadLT, ShimPadRT, ShimPadBack, ShimPadStart, ShimPadLS, ShimPadRS,
     ShimPadNone}, 13, YES};

@class ShimHIDDevice;
@interface ShimHIDElement : NSObject {
@public
    __weak ShimHIDDevice *device;
    uint32_t cookie, page, usage, type;
    long min, max, value;  // value: the last one read; the element doubles as its IOHIDValueRef
    int index;
}
@end
@implementation ShimHIDElement
@end

@interface ShimHIDDevice : NSObject {
@public
    const PadModel *model;
    GCController *controller;  // nil: the on-screen buttons
    NSArray<ShimHIDElement *> *elements;
    RemovalCallback removed;
    void *removedCtx;
}
@end

@interface ShimHIDManager : NSObject {
@public
    DeviceCallback added;
    void *addedCtx;
    CFRunLoopSourceRef source;
    ShimHIDDevice *shown;  // what the game was last told about
}
@end

static ShimHIDManager *gManager;   // the one that asked to hear about devices
static ShimPadState gTouch;        // on-screen buttons
static GCController *gController;  // nil: none connected
static BOOL gUIKitUp;
_Atomic uint32_t gTestButtons;     // held by the SHIM_PAD_TEST script or the lag test

static ShimPadState ReadController(GCController *c) {
    GCExtendedGamepad *g = c.extendedGamepad;
    __block ShimPadState s = {.lx = g.leftThumbstick.xAxis.value, .ly = g.leftThumbstick.yAxis.value, .rx = g.rightThumbstick.xAxis.value,
                              .ry = g.rightThumbstick.yAxis.value, .lt = g.leftTrigger.value, .rt = g.rightTrigger.value};
    void (^set)(ShimPadButton, BOOL) = ^(ShimPadButton b, BOOL on) { if (on) s.buttons |= 1u << b; };
    set(ShimPadA, g.buttonA.pressed);
    set(ShimPadB, g.buttonB.pressed);
    set(ShimPadX, g.buttonX.pressed);
    set(ShimPadY, g.buttonY.pressed);
    set(ShimPadLB, g.leftShoulder.pressed);
    set(ShimPadRB, g.rightShoulder.pressed);
    set(ShimPadLT, g.leftTrigger.value > 0.5);
    set(ShimPadRT, g.rightTrigger.value > 0.5);
    set(ShimPadLS, g.leftThumbstickButton.pressed);
    set(ShimPadRS, g.rightThumbstickButton.pressed);
    set(ShimPadStart, g.buttonMenu.pressed);
    set(ShimPadBack, g.buttonOptions.pressed);
    set(ShimPadUp, g.dpad.up.pressed);
    set(ShimPadDown, g.dpad.down.pressed);
    set(ShimPadLeft, g.dpad.left.pressed);
    set(ShimPadRight, g.dpad.right.pressed);
    return s;
}

@implementation ShimHIDDevice
- (instancetype)initWithController:(GCController *)c {
    self = [super init];
    controller = c;
    NSString *kind = c.productCategory ?: @"";
    model = [kind containsString:@"DualS"] ? &kPS4 : [kind containsString:@"Switch Pro"] ? &kSwitch : &kXbox;  // DualShock 4, DualSense
    NSMutableArray *all = [NSMutableArray new];
    ShimHIDElement *(^add)(uint32_t, uint32_t, uint32_t, long, long) = ^(uint32_t page, uint32_t usage, uint32_t type, long min, long max) {
        ShimHIDElement *e = [ShimHIDElement new];
        e->device = self;
        e->page = page; e->usage = usage; e->type = type; e->min = min; e->max = max;
        e->cookie = (uint32_t)all.count + 1;
        [all addObject:e];
        return e;
    };
    for (int i = 0; i < model->axisCount; i++) add(kPageDesktop, kUsageX + i, kTypeAxis, -32768, 32767)->index = i;
    for (int i = 0; i < model->buttonCount; i++) add(kPageButton, i + 1, kTypeButton, 0, 1)->index = i;
    if (model->hat) add(kPageDesktop, kUsageHat, kTypeAxis, 0, 7);
    elements = all;
    return self;
}

- (long)valueOf:(ShimHIDElement *)e {
    ShimPadState s = controller ? ReadController(controller) : gTouch;
    s.buttons |= gTestButtons;
    if (e->page == kPageButton) return (s.buttons >> model->buttons[e->index]) & 1;  // ShimPadNone is never set
    if (e->usage == kUsageHat) {
        BOOL up = s.buttons >> ShimPadUp & 1, down = s.buttons >> ShimPadDown & 1, left = s.buttons >> ShimPadLeft & 1, right = s.buttons >> ShimPadRight & 1;
        int x = right - left, y = down - up;
        static const int dir[3][3] = {{7, 0, 1}, {6, 8, 2}, {5, 4, 3}};  // clockwise from up; 8 is centred
        return dir[y + 1][x + 1];
    }
    float v = 0;
    switch (model->axes[e->index]) {
        case LX: v = s.lx; break;
        case LY: v = -s.ly; break;  // HID counts down as positive
        case RX: v = s.rx; break;
        case RY: v = -s.ry; break;
        case LT: v = s.lt * 2 - 1; break;
        case RT: v = s.rt * 2 - 1; break;
    }
    return lroundf(fmaxf(-1, fminf(1, v)) * 32767);
}
@end

@implementation ShimHIDManager
// Runs inside the game's own check for controllers, which is where the real callbacks arrive.
- (void)update {
    if (!added || !gUIKitUp) return;
    if (shown && shown->controller == gController) return;
    if (shown) {
        NSLog(@"SHIM HID pad removed: %s", shown->model->name);
        if (shown->removed) shown->removed(shown->removedCtx, kSuccess, (__bridge void *)shown);
    }
    shown = [[ShimHIDDevice alloc] initWithController:gController];
    NSLog(@"SHIM HID pad added: %s for %@", shown->model->name, gController ? gController.vendorName : @"the on-screen buttons");
    added(addedCtx, kSuccess, (__bridge void *)self, (__bridge CFTypeRef)shown);
}
- (void)dealloc { if (source) { CFRunLoopSourceInvalidate(source); CFRelease(source); } }
@end

static void Perform(void *info) { [(__bridge ShimHIDManager *)info update]; }

static void Changed(void) {
    if (gManager && gManager->source) CFRunLoopSourceSignal(gManager->source);
}

EXPORT void ShimPadSetTouch(const ShimPadState *s) { gTouch = *s; }

static void UseController(GCController *c) {
    if (c && !c.extendedGamepad) { NSLog(@"SHIM HID pad: %@ has no standard layout", c.vendorName); return; }
    c.extendedGamepad.buttonMenu.preferredSystemGestureState = GCSystemGestureStateDisabled;  // or iOS may keep the press
    c.extendedGamepad.buttonOptions.preferredSystemGestureState = GCSystemGestureStateDisabled;
    gController = c;
    Changed();
}

static GCController *AnyController(GCController *except) {
    for (GCController *c in GCController.controllers) if (c != except && c.extendedGamepad) return c;
    return nil;
}

// What a game with SDL2 inside makes of the pad.
static void LogSDLView(void) {
    int (*count)(void) = dlsym(RTLD_DEFAULT, "SDL_NumJoysticks"), (*isPad)(int) = dlsym(RTLD_DEFAULT, "SDL_IsGameController");
    const char *(*name)(int) = dlsym(RTLD_DEFAULT, "SDL_JoystickNameForIndex"), *(*error)(void) = dlsym(RTLD_DEFAULT, "SDL_GetError");
    unsigned (*was)(unsigned) = dlsym(RTLD_DEFAULT, "SDL_WasInit");
    void *(*opened)(int) = dlsym(RTLD_DEFAULT, "SDL_GameControllerFromInstanceID");
    if (!count || !isPad || !name || !error || !was) { NSLog(@"SHIM SDL: not in this game"); return; }
    int n = count();
    NSLog(@"SHIM SDL: %d joysticks, subsystems %#x, last error \"%s\"", n, was(0), error());
    for (int i = 0; i < n; i++) NSLog(@"SHIM SDL: joystick %d is \"%s\", game controller: %d, open: %d", i, name(i), isPad(i), opened && opened(i));
}

static NSArray *PadNames(void) { return [@"a b x y lb rb lt rt ls rs start back up down left right" componentsSeparatedByString:@" "]; }
static void PressForTest(NSUInteger button) {
    NSLog(@"SHIM pad test: %@", PadNames()[button]);
    gTestButtons |= 1u << button;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 15 / 100), dispatch_get_main_queue(), ^{ gTestButtons &= ~(1u << button); });
}
static void LivePress(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef info) {
    NSArray<NSString *> *parts = [(__bridge NSString *)name componentsSeparatedByString:@"."];  // shim.pad.a, shim.pad.right.hold
    NSUInteger button = [PadNames() indexOfObject:parts[2]];
    BOOL hold = [parts.lastObject isEqual:@"hold"], release = [parts.lastObject isEqual:@"release"];
    if (button == NSNotFound) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (hold) gTestButtons |= 1u << button;
        else if (release) gTestButtons &= ~(1u << button);
        else PressForTest(button);
    });
}

// SHIM_PAD_TEST="a@10,down@14": press A 10 seconds after launch, then down at 14. Each lasts 0.15 s.
// SHIM_PAD_TEST=live: press one with "devicectl device notification post --name shim.pad.a". Add .hold and later .release
// to keep it down.
static void RunPadTest(void) {
    const char *spec = getenv("SHIM_PAD_TEST");
    if (!spec || !*spec) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ LogSDLView(); });
    NSArray *names = PadNames();
    if (!strcmp(spec, "live")) {
        for (NSString *name in names) for (NSString *how in @[@"", @".hold", @".release"])
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, LivePress,
                                            (__bridge CFStringRef)[NSString stringWithFormat:@"shim.pad.%@%@", name, how],
                                            NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        return;
    }
    for (NSString *step in [@(spec) componentsSeparatedByString:@","]) {
        NSArray<NSString *> *parts = [step componentsSeparatedByString:@"@"];
        NSUInteger button = [names indexOfObject:parts[0]];
        if (parts.count != 2 || button == NSNotFound) { NSLog(@"SHIM pad test: can't read %@", step); continue; }
        int64_t at = (int64_t)(parts[1].doubleValue * NSEC_PER_SEC);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, at), dispatch_get_main_queue(), ^{ PressForTest(button); });
    }
}

__attribute__((constructor)) static void ControllerInit(void) {
    if ([NSBundle.mainBundle.infoDictionary[@"SHIMControllerKeys"] count]) return;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    NSOperationQueue *main = NSOperationQueue.mainQueue;
    // Not before UIKit is up, or no press ever arrives (see AppKit_ControllerKeys.m).
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:main usingBlock:^(NSNotification *n) {
        gUIKitUp = YES;
        RunPadTest();
        UseController(AnyController(nil));
    }];
    [nc addObserverForName:GCControllerDidConnectNotification object:nil queue:main usingBlock:^(NSNotification *n) {
        if (gUIKitUp) UseController(n.object);
    }];
    [nc addObserverForName:GCControllerDidDisconnectNotification object:nil queue:main usingBlock:^(NSNotification *n) {
        if (n.object == gController) UseController(AnyController(n.object));
    }];
}

// The part of IOHIDManager that SDL2 uses. Its second driver (hidapi) talks to pads in their own
// USB language, so it is told there are none: only the manager with a "matching" callback gets one.
EXPORT CFTypeRef IOHIDManagerCreate(CFAllocatorRef a, uint32_t options) { return CFBridgingRetain([ShimHIDManager new]); }
EXPORT IOReturn_ IOHIDManagerOpen(CFTypeRef m, uint32_t options) { return kSuccess; }
EXPORT IOReturn_ IOHIDManagerClose(CFTypeRef m, uint32_t options) { return kSuccess; }
EXPORT void IOHIDManagerSetDeviceMatching(CFTypeRef m, CFDictionaryRef d) {}
EXPORT void IOHIDManagerSetDeviceMatchingMultiple(CFTypeRef m, CFArrayRef a) {}
EXPORT CFSetRef IOHIDManagerCopyDevices(CFTypeRef m) { return NULL; }
EXPORT void IOHIDManagerRegisterDeviceRemovalCallback(CFTypeRef m, DeviceCallback cb, void *ctx) {}
EXPORT void IOHIDManagerRegisterDeviceMatchingCallback(CFTypeRef m, DeviceCallback cb, void *ctx) {
    if ([NSBundle.mainBundle.infoDictionary[@"SHIMControllerKeys"] count]) return;
    ShimHIDManager *manager = (__bridge ShimHIDManager *)m;
    manager->added = cb;
    manager->addedCtx = ctx;
    gManager = manager;
    NSLog(@"SHIM HID: the game is listening for controllers");
}
EXPORT void IOHIDManagerScheduleWithRunLoop(CFTypeRef m, CFRunLoopRef loop, CFStringRef mode) {
    ShimHIDManager *manager = (__bridge ShimHIDManager *)m;
    if (!manager->source) {
        CFRunLoopSourceContext ctx = {.info = (__bridge void *)manager, .perform = Perform};
        manager->source = CFRunLoopSourceCreate(NULL, 0, &ctx);
    }
    CFRunLoopAddSource(loop, manager->source, mode);
    CFRunLoopSourceSignal(manager->source);
}
EXPORT void IOHIDManagerUnscheduleFromRunLoop(CFTypeRef m, CFRunLoopRef loop, CFStringRef mode) {
    ShimHIDManager *manager = (__bridge ShimHIDManager *)m;
    if (manager->source) CFRunLoopRemoveSource(loop, manager->source, mode);
    if (gManager == manager) gManager = nil;
}

EXPORT CFTypeRef IOHIDDeviceGetProperty(CFTypeRef d, CFStringRef key) {
    const PadModel *m = ((__bridge ShimHIDDevice *)d)->model;
    static NSMutableDictionary *kept;  // the caller doesn't release what it gets
    if (!kept) kept = [NSMutableDictionary new];
    NSDictionary *props = kept[@(m->product)];
    if (!props) kept[@(m->product)] = props = @{@"PrimaryUsagePage": @(kPageDesktop), @"PrimaryUsage": @(kUsageGamePad), @"VendorID": @(m->vendor),
        @"ProductID": @(m->product), @"VersionNumber": @(m->version), @"Manufacturer": @(m->maker), @"Product": @(m->name), @"Transport": @"USB"};
    return (__bridge CFTypeRef)props[(__bridge NSString *)key];
}
EXPORT CFArrayRef IOHIDDeviceCopyMatchingElements(CFTypeRef d, CFDictionaryRef match, uint32_t options) {
    return CFBridgingRetain(((__bridge ShimHIDDevice *)d)->elements);
}
EXPORT IOReturn_ IOHIDDeviceGetValue(CFTypeRef d, CFTypeRef element, CFTypeRef *value) {
    ShimHIDElement *e = (__bridge ShimHIDElement *)element;
    long now = [(__bridge ShimHIDDevice *)d valueOf:e];
    static int reads, presses;
    if (!reads++) NSLog(@"SHIM HID: the game opened the pad and is reading it");
    if (e->page == kPageButton && now > e->value && presses++ < 20) NSLog(@"SHIM HID: the game read a press of button %d", e->index);
    if (gLagTest && now != e->value) {
        static const ShimPadButton hat[] = {ShimPadUp, ShimPadNone, ShimPadRight, ShimPadNone, ShimPadDown, ShimPadNone, ShimPadLeft, ShimPadNone};
        if (e->page == kPageButton && now) ShimLagButtonRead(((__bridge ShimHIDDevice *)d)->model->buttons[e->index], gController);
        if (e->usage == kUsageHat && now < 8) ShimLagButtonRead(hat[now], gController);
    }
    e->value = now;
    *value = element;
    return kSuccess;
}
EXPORT void IOHIDDeviceRegisterRemovalCallback(CFTypeRef d, RemovalCallback cb, void *ctx) {
    ShimHIDDevice *device = (__bridge ShimHIDDevice *)d;
    device->removed = cb;
    device->removedCtx = ctx;
}
EXPORT void IOHIDDeviceScheduleWithRunLoop(CFTypeRef d, CFRunLoopRef loop, CFStringRef mode) {}
EXPORT void IOHIDDeviceUnscheduleFromRunLoop(CFTypeRef d, CFRunLoopRef loop, CFStringRef mode) {}
EXPORT mach_port_t IOHIDDeviceGetService(CFTypeRef d) { return 0; }  // no rumble
EXPORT IOReturn_ IOHIDDeviceOpen(CFTypeRef d, uint32_t options) { return kUnsupported; }
EXPORT IOReturn_ IOHIDDeviceClose(CFTypeRef d, uint32_t options) { return kSuccess; }

EXPORT CFTypeID IOHIDElementGetTypeID(void) {
    static ShimHIDElement *sample;
    if (!sample) sample = [ShimHIDElement new];
    return CFGetTypeID((__bridge CFTypeRef)sample);
}
#define ELEMENT(name, type, field) EXPORT type name(CFTypeRef e) { return (type)((__bridge ShimHIDElement *)e)->field; }
ELEMENT(IOHIDElementGetCookie, uint32_t, cookie)
ELEMENT(IOHIDElementGetType, uint32_t, type)
ELEMENT(IOHIDElementGetUsagePage, uint32_t, page)
ELEMENT(IOHIDElementGetUsage, uint32_t, usage)
ELEMENT(IOHIDElementGetLogicalMin, CFIndex, min)
ELEMENT(IOHIDElementGetLogicalMax, CFIndex, max)
ELEMENT(IOHIDValueGetIntegerValue, CFIndex, value)
EXPORT CFArrayRef IOHIDElementGetChildren(CFTypeRef e) { return NULL; }
