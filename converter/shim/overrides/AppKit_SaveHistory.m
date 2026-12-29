// The save history, the part the player sees. On with Info.plist SHIMSaveHistory (convert_app.py --save-history). It needs no
// Steam Cloud. Copies are made when the game starts, every minute while playing if the last copy is old enough, and on
// leaving or quitting. Holding the app's icon shows "Restore a Save", which opens a list before the game reads its save.
// Steam Cloud is checked after that, so it gets the restored save like any other change here.
//
// SHIM_SAVES=off skips it all. SHIM_SAVES=restore opens the list at the start, and SHIM_SAVES=restore:2 also picks the third
// row and restores it, three seconds apart (both for scripted runs). With SHIM_SAVE_TEST the copies are those of the test's
// own save, in tmp/save-history.
#import "ShimSaves.h"
#import <UIKit/UIKit.h>
#import <stdatomic.h>

static ShimSaveHistory *gHistory;
static dispatch_queue_t gQueue;  // everything that touches files
static BOOL gPlaying, gFromIcon;

#define LOG(...) NSLog(@"SHIM saves: %@", [NSString stringWithFormat:__VA_ARGS__])

static NSString *Mode(void) { return NSProcessInfo.processInfo.environment[@"SHIM_SAVES"]; }

static BOOL Configured(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ShimCloudConfig *config = [ShimCloudConfig configWith:NSBundle.mainBundle.infoDictionary[@"SHIMSaveHistory"]];
        if (!config || [Mode() isEqual:@"off"]) return;
        NSString *home = NSHomeDirectory(), *test = NSProcessInfo.processInfo.environment[@"SHIM_SAVE_TEST"];
        if (test.length) {  // the same folder that libSystem.m gives the game
            if (![config.folder hasPrefix:test]) return;
            config.folder = [@"../save-test" stringByAppendingString:[config.folder substringFromIndex:test.length]];
            home = [home stringByAppendingPathComponent:@"tmp/save-history"];
            [NSFileManager.defaultManager createDirectoryAtPath:home withIntermediateDirectories:YES attributes:nil error:NULL];
        }
        gQueue = dispatch_queue_create("shim.saves", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_UTILITY, 0));
        gHistory = [[ShimSaveHistory alloc] initWithConfig:config home:home];
    });
    return gHistory != nil;
}

/// On gQueue.
static void Keep(BOOL spaced, NSString *when) {
    NSError *error;
    ShimSaveCopy *made = [gHistory keep:spaced error:&error];
    if (made) LOG(@"%@: copied, %d in the list", when, (int)gHistory.list.count);
    else if (error) LOG(@"%@: no copy: %@", when, error.localizedDescription);
}

// MARK: The list

static NSString *When(NSDate *date) {
    static NSDateFormatter *f;
    if (!f) {
        f = [NSDateFormatter new];
        f.dateStyle = NSDateFormatterMediumStyle;
        f.timeStyle = NSDateFormatterShortStyle;
        f.doesRelativeDateFormatting = YES;
    }
    return [f stringFromDate:date];
}
static NSString *Played(ShimSaveCopy *copy) {
    NSDateComponentsFormatter *f = [NSDateComponentsFormatter new];
    f.unitsStyle = NSDateComponentsFormatterUnitsStyleAbbreviated;
    f.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute;
    NSMutableArray *slots = [NSMutableArray new];
    for (NSNumber *seconds in copy.played) [slots addObject:[f stringFromTimeInterval:seconds.doubleValue]];
    return slots.count ? [NSString stringWithFormat:@"%@ played", [slots componentsJoinedByString:@" + "]] : nil;
}

// The game hasn't started yet and waits on this thread, so the list runs the run loop until the player is done.
static void RunUntil(BOOL (^done)(void)) { while (!done()) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true); }
static void After(NSTimeInterval seconds, void (^then)(void)) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), then); }

@interface ShimSaveList : UIView <UITableViewDataSource, UITableViewDelegate>
@end
@implementation ShimSaveList {
    NSArray<ShimSaveCopy *> *_list;
    ShimSaveCopy *_current;
    UITableView *_table;
    BOOL _done;
}
- (instancetype)initOver:(UIView *)root {
    if (!(self = [super initWithFrame:root.bounds])) return nil;
    self.backgroundColor = UIColor.blackColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dispatch_sync(gQueue, ^{
        self->_list = gHistory.list;
        self->_current = gHistory.current;
    });
    BOOL older = _list.count > (_current ? 1 : 0);
    UILabel *heading = [UILabel new], *message = [UILabel new];
    heading.text = @"Restore a Save";
    heading.font = [UIFont systemFontOfSize:24 weight:UIFontWeightSemibold];
    heading.accessibilityTraits = UIAccessibilityTraitHeader;
    message.text = older ? @"Pick the save you want to go back to. The one you have now stays in this list."
                         : @"There are no older saves yet. While you play, the app keeps a copy of your save every few minutes.";
    message.font = [UIFont systemFontOfSize:16];
    message.textColor = [UIColor colorWithWhite:0.75 alpha:1];
    message.numberOfLines = 0;
    UIButtonConfiguration *look = UIButtonConfiguration.grayButtonConfiguration;
    look.title = older ? @"Cancel" : @"Play";
    __weak ShimSaveList *weak = self;
    UIButton *close = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [weak finish]; }]];
    [close setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [close setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[heading, message]];
    words.axis = UILayoutConstraintAxisVertical;
    words.spacing = 6;
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[words, close]];
    top.alignment = UIStackViewAlignmentCenter;
    top.spacing = 24;
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.backgroundColor = UIColor.clearColor;
    _table.dataSource = self;
    _table.delegate = self;
    _table.sectionHeaderTopPadding = 0;
    _table.tableHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, CGFLOAT_MIN)];  // no gap above the first row
    _table.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0, 20, 0, 20);
    for (UIView *v in @[top, _table]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self addSubview:v]; }
    UILayoutGuide *safe = self.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [top.widthAnchor constraintEqualToConstant:600];
    wide.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        wide, [top.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-48], [top.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [top.topAnchor constraintEqualToAnchor:safe.topAnchor constant:20], [_table.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:16],
        [_table.leadingAnchor constraintEqualToAnchor:top.leadingAnchor constant:-20], [_table.trailingAnchor constraintEqualToAnchor:top.trailingAnchor constant:20],
        [_table.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]]];
    [root addSubview:self];
    return self;
}
- (void)finish { _done = YES; }
- (void)run {
    NSArray<NSString *> *parts = [Mode() componentsSeparatedByString:@":"];
    if (parts.count == 2) After(3, ^{ [self pick:parts[1].integerValue]; });
    RunUntil(^{ return self->_done; });
    [self removeFromSuperview];
}

- (BOOL)isCurrent:(NSInteger)row { return [_list[(NSUInteger)row].folder isEqual:_current.folder]; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)_list.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)at {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"save"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"save"];
    ShimSaveCopy *copy = _list[(NSUInteger)at.row];
    BOOL current = [self isCurrent:at.row];
    UIListContentConfiguration *text = UIListContentConfiguration.subtitleCellConfiguration;
    text.text = When(copy.date);
    NSMutableArray *more = [NSMutableArray new];
    if (Played(copy)) [more addObject:Played(copy)];
    if (current) [more addObject:more.count ? @"the save you have now" : @"The save you have now"];
    else if (copy.beforeRestore) [more addObject:more.count ? @"in use before you restored another save" : @"In use before you restored another save"];
    text.secondaryText = [more componentsJoinedByString:@", "];
    text.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    if (current) text.textProperties.color = UIColor.secondaryLabelColor;
    cell.contentConfiguration = text;
    cell.selectionStyle = current ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    cell.accessibilityTraits = current ? UIAccessibilityTraitNotEnabled : UIAccessibilityTraitButton;
    return cell;
}
- (NSIndexPath *)tableView:(UITableView *)table willSelectRowAtIndexPath:(NSIndexPath *)at { return [self isCurrent:at.row] ? nil : at; }
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)at {
    [table deselectRowAtIndexPath:at animated:YES];
    [self pick:at.row];
}
- (UIViewController *)host { return self.window.rootViewController; }
- (void)pick:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_list.count || [self isCurrent:row]) { LOG(@"row %d can't be restored", (int)row); return; }
    ShimSaveCopy *copy = _list[(NSUInteger)row];
    NSString *played = Played(copy);
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Restore this save?"
        message:[NSString stringWithFormat:@"%@%@\n\nThe game starts with it. You can come back here for the save you have now.", When(copy.date), played ? [@"\n" stringByAppendingString:played] : @""]
        preferredStyle:UIAlertControllerStyleAlert];
    alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIAlertAction *restore = [UIAlertAction actionWithTitle:@"Restore" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self restore:copy]; }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:restore];
    alert.preferredAction = restore;
    [self.host presentViewController:alert animated:YES completion:nil];
    if ([Mode() hasPrefix:@"restore:"]) After(3, ^{ [alert dismissViewControllerAnimated:YES completion:^{ [self restore:copy]; }]; });
}
- (void)restore:(ShimSaveCopy *)copy {
    __block NSError *error;
    __block BOOL ok;
    dispatch_sync(gQueue, ^{ NSError *e; ok = [gHistory restore:copy error:&e]; error = e; });
    LOG(@"%@ %@", ok ? @"restored" : @"couldn't restore", ok ? copy.folder.lastPathComponent : error.localizedDescription);
    if (ok) { [self finish]; return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"The save wasn't restored" message:[error.localizedDescription stringByAppendingString:@"\n\nYou still have the save from before."] preferredStyle:UIAlertControllerStyleAlert];
    alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self.host presentViewController:alert animated:YES completion:nil];
}
@end

// MARK: Called from AppKit.m and libSystem.m

/// Runs once, from atexit or before _Exit.
void ShimSavesBeforeExit(void) {
    static atomic_flag ran = ATOMIC_FLAG_INIT;
    if (!gPlaying || atomic_flag_test_and_set(&ran)) return;
    dispatch_sync(gQueue, ^{ Keep(NO, @"quitting"); });
}

/// Runs once UIKit is up and before the game goes on, on the main thread. Has to come before ShimCloudBeforeGame.
void ShimSavesBeforeGame(UIView *root) {
    if (!Configured() || !root) return;
    dispatch_sync(gQueue, ^{ Keep(NO, @"before play"); });
    if (gFromIcon || [Mode() hasPrefix:@"restore"]) {
        LOG(@"showing the list");
        [[[ShimSaveList alloc] initOver:root] run];
    }
    gPlaying = YES;
    atexit(ShimSavesBeforeExit);
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), 60 * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{ @autoreleasepool { Keep(YES, @"while playing"); } });
    dispatch_resume(timer);
}

void ShimSavesOnLeave(void) {
    if (!gPlaying) return;
    __block UIBackgroundTaskIdentifier task = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Copy the save" expirationHandler:^{
        [UIApplication.sharedApplication endBackgroundTask:task];
        task = UIBackgroundTaskInvalid;
    }];
    dispatch_async(gQueue, ^{
        Keep(NO, @"on leaving");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (task != UIBackgroundTaskInvalid) [UIApplication.sharedApplication endBackgroundTask:task];
            task = UIBackgroundTaskInvalid;
        });
    });
}

/// The "Restore a Save" item on the app's icon.
void ShimSavesFromIcon(UIViewController *root) {
    if (!gPlaying) { gFromIcon = YES; return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Close the game first" message:@"While the game runs, it would overwrite the save you restore. Close it in the app switcher, then hold its icon and pick Restore a Save again."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [root presentViewController:alert animated:YES completion:nil];
}
