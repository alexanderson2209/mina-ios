// Input lag: the time from a button press to the moment the screen shows what it did. Only with SHIM_LAG_TEST=1.
//
// "devicectl device notification post --name shim.lag.down.up.60" presses down 40 times at 60 fps and logs each one:
//   read    the game asked for the button and saw it pressed
//   sent    the game handed over the first picture that shows the change
//   shown   iOS put that picture on the screen (MTLDrawable.presentedTime)
// All in milliseconds after the press. The second button undoes the first, so the next press starts from the same picture.
//
// To see the change, a grid of 256x180 dots is copied from every picture. Dots that move by themselves are learned in the
// 0.7 seconds before a press and left out, and a change has to be twice as big as anything seen in the last part of that
// time. Every fourth time nothing is pressed: a change found then ("none") is a false alarm, and many of those mean that
// the scene is too lively to trust the numbers.
//
// Not in these numbers: the controller's own work, its radio, and how fast the display's pixels change. For a real
// controller, "real" is logged with the time from iOS receiving a press to the game reading it. About one in six is
// far too long (80 ms and more): iOS then still gives the time of the button's release before it. The times at which these
// lines appear also show how often the controller reports: the gaps between presses are multiples of that.
//
// Tried in vain: a maximumDrawableCount of 2, so that fewer pictures wait for the screen. It halved the frame rate.
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "ShimLag.h"
#import "ShimPad.h"

enum { kColumns = 256, kRows = 180, kBuffers = 8, kLearn = 700, kEnough = 12 };  // kEnough: dots that have to change at least

bool gLagTest;

typedef struct { uint64_t number; double sent; int changed; } Picture;  // changed: dots outside the ones that move by themselves

static dispatch_queue_t gQueue;     // everything below is only touched here, except where noted
static uint32_t gLast[kRows * kColumns];
static uint8_t gMoving[kRows * kColumns];
static BOOL gLearning, gWatching;
static double gLearned;             // when learning began
static int gNoise;                  // most dots that changed at once in new places, late in the learning
static double gPressed;             // when the current press began
static Picture gFound;              // the first picture that shows it
static double gShown;
static _Atomic uint64_t gReadBits;  // when the game read it, from another thread
static _Atomic int gButton = -1;    // the one being timed

static double Now(void) { return CACurrentMediaTime(); }

void ShimLagButtonRead(int button, GCController *controller) {
    double now = Now();
    if (button == atomic_load(&gButton)) {
        union { double d; uint64_t u; } bits = {.d = now};
        uint64_t none = 0;
        atomic_compare_exchange_strong(&gReadBits, &none, bits.u);
    } else if (controller && !(atomic_load(&gTestButtons) >> button & 1)) {
        if (@available(iOS 17.0, *)) NSLog(@"SHIM LAG real button %d read=%.2f", button, controller.input.lastEventLatency * 1000);
    }
}

static void Look(Picture p, const uint32_t *dots) {
    for (int i = 0; i < kRows * kColumns; i++) {
        if (dots[i] == gLast[i]) continue;
        gLast[i] = dots[i];
        if (!gMoving[i]) p.changed++;
        if (gLearning) gMoving[i] = 1;
    }
    if (gLearning && p.sent > gLearned + kLearn * 0.0006) gNoise = MAX(gNoise, p.changed);
    if (gWatching && !gFound.number && p.sent > gPressed && p.changed >= MAX(kEnough, 2 * gNoise)) gFound = p;
}

typedef void (*Present)(id, SEL, id<MTLDrawable>);
static Present gPresent;
static void ShimPresent(id<MTLCommandBuffer> self, SEL _cmd, id<CAMetalDrawable> drawable) {
    static id<MTLBuffer> buffers[kBuffers];
    static uint64_t number;
    id<MTLTexture> picture = drawable.texture;
    NSUInteger width = picture.width, height = picture.height, row = width * 4;
    static NSUInteger length;
    if (length != row * kRows) {  // the first picture, or another size
        length = row * kRows;
        for (int i = 0; i < kBuffers; i++) buffers[i] = [picture.device newBufferWithLength:length options:MTLResourceStorageModeShared];
    }
    id<MTLBuffer> buffer = buffers[++number % kBuffers];
    id<MTLBlitCommandEncoder> blit = [self blitCommandEncoder];
    for (NSUInteger y = 0; y < kRows; y++)
        [blit copyFromTexture:picture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, (2 * y + 1) * height / (2 * kRows), 0) sourceSize:MTLSizeMake(width, 1, 1)
                     toBuffer:buffer destinationOffset:y * row destinationBytesPerRow:row destinationBytesPerImage:row];
    [blit endEncoding];
    Picture p = {.number = number, .sent = Now()};
    [self addCompletedHandler:^(id<MTLCommandBuffer> done) {
        uint32_t *dots = malloc(kRows * kColumns * 4);
        const uint32_t *all = buffer.contents;
        for (int y = 0; y < kRows; y++) for (int x = 0; x < kColumns; x++) dots[y * kColumns + x] = all[y * width + (2 * x + 1) * width / (2 * kColumns)];
        dispatch_async(gQueue, ^{ Look(p, dots); free(dots); });
    }];
    [drawable addPresentedHandler:^(id<MTLDrawable> d) {
        double shown = d.presentedTime;  // 0 if it never was
        // The dots of this picture may still be on their way, so look a little later.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), gQueue, ^{ if (gFound.number == p.number && !gShown) gShown = shown; });
    }];
    gPresent(self, _cmd, drawable);
}

static void Sleep(double ms) { [NSThread sleepForTimeInterval:ms / 1000]; }

static void Hold(int button, double ms) {
    atomic_fetch_or(&gTestButtons, 1u << button);
    Sleep(ms);
    atomic_fetch_and(&gTestButtons, ~(1u << button));
}

static void Run(int button, int back, int fps, NSString *name) {
    setenv("SHIM_FPS_TEST", @(fps).stringValue.UTF8String, 1);  // AppKit_FrameRate.m reads it twice a second
    Sleep(2000);
    NSLog(@"SHIM LAG start %@", name);
    for (int i = 0; i < 40; i++) {
        BOOL press = i % 4 != 3;
        dispatch_sync(gQueue, ^{ memset(gMoving, 0, sizeof gMoving); gNoise = 0; gLearned = Now(); gLearning = YES; });
        Sleep(kLearn + arc4random_uniform(40));  // at any moment between two pictures
        __block double pressed;
        dispatch_sync(gQueue, ^{
            gLearning = NO;
            gWatching = YES;
            gFound = (Picture){0};
            gShown = 0;
            atomic_store(&gReadBits, 0);
            atomic_store(&gButton, button);
            gPressed = pressed = Now();
            if (press) atomic_fetch_or(&gTestButtons, 1u << button);
        });
        Sleep(90);
        atomic_fetch_and(&gTestButtons, ~(1u << button));
        Sleep(160);
        __block Picture found;
        __block double shown;
        dispatch_sync(gQueue, ^{ gWatching = NO; found = gFound; shown = gShown; });
        atomic_store(&gButton, -1);
        union { uint64_t u; double d; } read = {.u = atomic_load(&gReadBits)};
        #define MS(t) ((t) > 0 ? ((t) - pressed) * 1000 : -1)
        NSLog(@"SHIM LAG %@ %@ read=%.2f sent=%.2f shown=%.2f dots=%d", name, press ? @"press" : @"none", MS(read.d), MS(found.sent), MS(shown), found.changed);
        if (press) Hold(back, 90);
        Sleep(250);
    }
    NSLog(@"SHIM LAG end %@", name);
}

static NSArray<NSString *> *Buttons(void) { return [@"a b x y lb rb lt rt ls rs start back up down left right" componentsSeparatedByString:@" "]; }

static void Start(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef info) {
    static dispatch_queue_t runs;
    if (!runs) runs = dispatch_queue_create("shim.lag.runs", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INTERACTIVE, 0));
    NSString *test = [(__bridge NSString *)name substringFromIndex:strlen("shim.lag.")];
    NSArray<NSString *> *parts = [test componentsSeparatedByString:@"."];  // down.up.60
    dispatch_async(runs, ^{ Run((int)[Buttons() indexOfObject:parts[0]], (int)[Buttons() indexOfObject:parts[1]], parts[2].intValue, test); });
}

__attribute__((constructor)) static void LagInit(void) {
    const char *test = getenv("SHIM_LAG_TEST");
    if (!test || !*test) return;
    gQueue = dispatch_queue_create("shim.lag", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INTERACTIVE, 0));
    id<MTLCommandBuffer> commands = [[MTLCreateSystemDefaultDevice() newCommandQueue] commandBuffer];
    Method present = class_getInstanceMethod(object_getClass(commands), @selector(presentDrawable:));
    if (!present) { NSLog(@"SHIM LAG: can't watch the pictures"); return; }
    gPresent = (Present)method_setImplementation(present, (IMP)ShimPresent);
    gLagTest = true;
    for (NSString *pair in @[@"down.up", @"up.down", @"right.left", @"left.right"]) for (NSString *fps in @[@"60", @"120"])
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, Start,
                                        (__bridge CFStringRef)[NSString stringWithFormat:@"shim.lag.%@.%@", pair, fps], NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    NSLog(@"SHIM LAG ready");
}
