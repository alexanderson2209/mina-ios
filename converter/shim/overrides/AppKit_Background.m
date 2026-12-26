// iOS closes apps that draw while they aren't on the screen, and the Steam Cloud upload keeps this one awake for a while
// after the user leaves. Games like this draw on a thread of their own, so stopping the main thread isn't enough. Every
// picture starts with nextDrawable; here that waits until the app is back. The game's own thread then waits for the
// drawing thread by itself. Files and the network aren't touched, so the upload goes on.
#import "ShimGame.h"
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdatomic.h>

static IMP gNext;
static atomic_bool gPaused;
static int gWaiting;
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t gChanged = PTHREAD_COND_INITIALIZER;

static id NextDrawable(id self, SEL _cmd) {
    // A size change can replace the layer meanwhile, and the game doesn't hold on to it.
    __attribute__((objc_precise_lifetime)) id layer = self;
    if (atomic_load(&gPaused) && !NSThread.isMainThread) {
        pthread_mutex_lock(&gLock);
        gWaiting++;
        pthread_cond_broadcast(&gChanged);
        while (atomic_load(&gPaused)) pthread_cond_wait(&gChanged, &gLock);
        gWaiting--;
        pthread_mutex_unlock(&gLock);
    }
    return ((id (*)(id, SEL))gNext)(layer, _cmd);
}

BOOL ShimDrawingIsPaused(void) { return atomic_load(&gPaused); }

/// SHIM_BACKGROUND_TEST=1 keeps the app awake after the user leaves, as an upload does, so the log shows what still runs.
static void StayAwakeForTest(void) {
    const char *test = getenv("SHIM_BACKGROUND_TEST");
    if (!test || !*test) return;
    static UIBackgroundTaskIdentifier task;
    task = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Test" expirationHandler:^{ [UIApplication.sharedApplication endBackgroundTask:task]; }];
}

/// Returns once the drawing thread waits, so nothing reaches the graphics chip after iOS is told that we're done.
/// Gives up after a quarter of a second: a game that shows a still picture doesn't draw at all.
void ShimPauseDrawing(void) {
    if (!gNext) return;
    StayAwakeForTest();
    struct timespec until;
    clock_gettime(CLOCK_REALTIME, &until);
    until.tv_nsec += 250 * NSEC_PER_MSEC;
    until.tv_sec += until.tv_nsec / NSEC_PER_SEC;
    until.tv_nsec %= NSEC_PER_SEC;
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    pthread_mutex_lock(&gLock);
    atomic_store(&gPaused, true);
    while (!gWaiting && !pthread_cond_timedwait(&gChanged, &gLock, &until)) {}
    BOOL held = gWaiting > 0;
    pthread_mutex_unlock(&gLock);
    NSLog(@"SHIM drawing paused%@ after %.0f ms", held ? @"" : @", though nothing was being drawn,", (CFAbsoluteTimeGetCurrent() - start) * 1000);
}

void ShimResumeDrawing(void) {
    if (!atomic_load(&gPaused)) return;
    pthread_mutex_lock(&gLock);
    atomic_store(&gPaused, false);
    pthread_cond_broadcast(&gChanged);
    pthread_mutex_unlock(&gLock);
    NSLog(@"SHIM drawing goes on");
}

__attribute__((constructor)) static void BackgroundInit(void) {
    gNext = method_setImplementation(class_getInstanceMethod(CAMetalLayer.class, @selector(nextDrawable)), (IMP)NextDrawable);
}
