// Picture filters (ShimFilters.h), and a way to switch them in the game's own menu. convert_app.py --filters 256x144 turns
// them on for a game with that many pixels; the variable "rows" (AppKit_Picture.m) goes before the second number.
//
// The filter is added to the finished picture just before it's shown, so it costs nothing while it's off.
//
// The menu: Options > Video has a line for the window's border, which means nothing on a phone. Its class gets two
// functions of ours, for the words it shows and for left, right and A. The game's own function still runs, for the click
// sound, and the border setting is put back afterwards. The lines in a menu look like this, and need a look after an update
// of the game: words on the left at 0x180, on the right at 0x1a0; each with its text at 0x40 and that text's space at 0x194.
#import "ShimFilters.h"
#import "ShimGame.h"
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static const char *const kNames[ShimFilterCount] = {"Off", "CRT", "HD", "LCD"};
static _Atomic int gFilter;
static int gColumns, gOwnRows;
static const int32_t *gRows;  // how many the game draws now, if that can change
static BOOL gMeasure;

/// The choice is in a file of its own. NSUserDefaults wrote it seconds later or never, so closing the game soon after
/// choosing lost it, even with synchronize (seen on the iPhone).
static NSURL *Setting(void) {
    NSURL *folder = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:NULL];
    return [folder URLByAppendingPathComponent:@"filter.txt"];
}

static void Choose(int filter) {
    atomic_store(&gFilter, filter);
    if (filter != ShimFilterOff) ShimPrepareFilters(MTLCreateSystemDefaultDevice());
}

#pragma mark - Picture

typedef void (*Present)(id, SEL, id<MTLDrawable>);
static Present gPresent;
static void ShimPresent(id<MTLCommandBuffer> self, SEL _cmd, id<CAMetalDrawable> drawable) {
    int filter = atomic_load(&gFilter);
    BOOL drawn = NO;
    if (filter != ShimFilterOff) @autoreleasepool { drawn = ShimEncodeFilter(self, drawable.texture, filter, gColumns, gRows ? *gRows : gOwnRows); }
    if (gMeasure) {
        [self addCompletedHandler:^(id<MTLCommandBuffer> done) {
            static double sum;
            static int count, last = -1;
            int now = drawn ? filter : ShimFilterOff;
            if (now != last) { sum = count = 0; last = now; }
            sum += done.GPUEndTime - done.GPUStartTime;
            if (++count == 240) { NSLog(@"SHIM filter %s: %.2f ms per picture on the graphics chip", kNames[now], sum / count * 1000); sum = count = 0; }
        }];
    }
    gPresent(self, _cmd, drawable);
}

#pragma mark - Menu

typedef void (*Words)(uint8_t *line);
typedef int (*Action)(uint8_t *line, uint32_t action);
typedef void (*SetText)(void *text, const char *words, int length, uint32_t space);
typedef void (*UpdateText)(void *text, float seconds);
static Words gWords;
static Action gAction;
static SetText gSetText;
static UpdateText gUpdateText;
static uint8_t **gWindow;

static void Show(uint8_t *line, size_t side, const char *words) {
    uint8_t *component = *(uint8_t **)(line + side);
    gSetText(component + 0x40, words, 0, *(uint32_t *)(component + 0x194));
    gUpdateText(component + 0x40, 0);
}

static void ShimWords(uint8_t *line) {
    gWords(line);
    Show(line, 0x180, "Filter");
    Show(line, 0x1a0, kNames[atomic_load(&gFilter)]);
}

static int ShimAction(uint8_t *line, uint32_t action) {
    int step = action == 0 ? -1 : action == 1 || action == 4 ? 1 : 0;  // left; right and A
    if (step) @autoreleasepool {
        int filter = (atomic_load(&gFilter) + step + ShimFilterCount) % ShimFilterCount;
        Choose(filter);
        NSError *error;
        BOOL kept = [@(kNames[filter]) writeToURL:Setting() atomically:YES encoding:NSUTF8StringEncoding error:&error];
        NSLog(@"SHIM filter: %s%@", kNames[filter], kept ? @"" : [NSString stringWithFormat:@", not kept: %@", error]);
    }
    uint8_t *border = *gWindow + 0x65, was = *border;
    int result = gAction(line, action);  // shows the words again
    *border = was;
    return result;
}

/// Puts our function in the place of the game's in a table that is read-only while the game runs. NO if another one is there.
static BOOL Replace(void **slot, void *expected, void *ours) {
    if (*slot != expected) return NO;
    vm_address_t page = trunc_page((vm_address_t)slot);
    if (vm_protect(mach_task_self(), page, vm_page_size, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return NO;
    *slot = ours;
    vm_protect(mach_task_self(), page, vm_page_size, false, VM_PROT_READ);
    return YES;
}

static BOOL AddToMenu(void) {
    void **line = ShimGameVariable(@"filter-line");
    gWords = (Words)ShimGameVariable(@"filter-line-words");
    gAction = (Action)ShimGameVariable(@"filter-line-action");
    gSetText = (SetText)ShimGameVariable(@"set-text");
    gUpdateText = (UpdateText)ShimGameVariable(@"update-text");
    gWindow = ShimGameVariable(@"window");
    if (!line || !gWords || !gAction || !gSetText || !gUpdateText || !gWindow) return NO;
    line += 2;  // the functions start after two other values
    return line[0xa8 / 8] == (void *)gAction && Replace(&line[0x78 / 8], (void *)gWords, (void *)ShimWords)
        && Replace(&line[0xa8 / 8], (void *)gAction, (void *)ShimAction);
}

__attribute__((constructor)) static void FiltersInit(void) {
    NSDictionary *size = NSBundle.mainBundle.infoDictionary[@"SHIMFilters"];
    if (!size) return;
    gColumns = [size[@"width"] intValue];
    gOwnRows = [size[@"height"] intValue];
    gRows = ShimGameVariable(@"rows");
    const char *test = getenv("SHIM_FILTER_TEST");  // a name from the list, for this start only
    gMeasure = test && *test;

    id<MTLCommandBuffer> commands = [[MTLCreateSystemDefaultDevice() newCommandQueue] commandBuffer];  // its class is private
    Method present = class_getInstanceMethod(object_getClass(commands), @selector(presentDrawable:));
    if (!present) { NSLog(@"SHIM can't add filters to the picture"); return; }
    gPresent = (Present)method_setImplementation(present, (IMP)ShimPresent);

    NSString *name = gMeasure ? @(test) : [NSString stringWithContentsOfURL:Setting() encoding:NSUTF8StringEncoding error:NULL];
    BOOL menu = AddToMenu();
    for (int i = 0; i < ShimFilterCount; i++)
        if ([name isEqual:@(kNames[i])] && (menu || gMeasure)) Choose(i);  // without the menu nobody could turn it off again
    NSLog(@"SHIM filter: %s, %@ the menu", kNames[atomic_load(&gFilter)], menu ? @"in" : @"NOT in");
}
