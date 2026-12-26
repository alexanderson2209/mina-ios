// Steam Cloud saves, the part the player sees. On with Info.plist SHIMSteamCloud (convert_app.py --steam-cloud).
//  - Before the game starts: the side that changed since the last sync wins. If both did, the player chooses.
//    The first upload to an empty Steam Cloud also asks. Without a connection the game starts with the save here.
//  - While playing, every two minutes, and on leaving or quitting: a save that changed only here goes up.
//    Anything that needs a decision waits for the next start.
// Signing in: see ShimSteamSignIn. The password is never kept or logged. The sign-in Steam gives back is kept in this app's Keychain and is
// never logged. Holding the app's icon shows "Steam Cloud", to sign in or out. SHIM_CLOUD=off skips it all;
// SHIM_CLOUD=tap:1,0 taps those buttons on the first screens, counted from 0, three seconds apart, and
// SHIM_CLOUD=skip leaves out the check before the game (both for scripted runs).
// The order of things follows hades2-ios (MIT, (c) 2026 pythontyphon).
#import <UIKit/UIKit.h>
#import <CoreImage/CoreImage.h>
#import <Security/Security.h>
#import <stdatomic.h>
#import "ShimCloud.h"

static ShimCloudConfig *gConfig;
static NSLock *gBusy;                    // one sync at a time
static BOOL gPlaying, gFromIcon;
static __weak UIView *gRoot;
static _Atomic BOOL gWaitForNextStart;   // something needs a decision
static NSString *const kDontAsk = @"ShimCloudDontAsk";

// Also kept in the app's folder, since the console is only there when the app is started from the Mac.
static void Log(NSString *text) {
    NSLog(@"SHIM cloud: %@", text);
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("shim.cloud.log", NULL); });
    dispatch_sync(queue, ^{
        NSString *folder = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/SteamCloud"], *path = [folder stringByAppendingPathComponent:@"log.txt"];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        NSData *old = [NSData dataWithContentsOfFile:path];
        NSMutableData *all = old.length < 64 << 10 ? [NSMutableData dataWithData:old ?: NSData.data] : [NSMutableData new];
        NSString *now = [NSISO8601DateFormatter stringFromDate:NSDate.date timeZone:NSTimeZone.localTimeZone formatOptions:NSISO8601DateFormatWithInternetDateTime];
        [all appendData:[[NSString stringWithFormat:@"%@ %@\n", now, text] dataUsingEncoding:NSUTF8StringEncoding]];
        [all writeToFile:path atomically:YES];
    });
}
#define LOG(...) Log([NSString stringWithFormat:__VA_ARGS__])

static ShimCloudSync *Sync(void) { return [[ShimCloudSync alloc] initWithConfig:gConfig home:NSHomeDirectory()]; }

static BOOL Configured(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *off = getenv("SHIM_CLOUD");
        gBusy = [NSLock new];
        if (!off || strcmp(off, "off")) gConfig = [ShimCloudConfig configWith:NSBundle.mainBundle.infoDictionary[@"SHIMSteamCloud"]];
    });
    return gConfig != nil;
}

// MARK: The sign-in, in the Keychain

static NSDictionary *Item(void) { return @{(id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: @"ShimSteamCloud", (id)kSecAttrAccount: @"steam"}; }

static NSDictionary *LoadSignIn(void) {
    NSMutableDictionary *query = [Item() mutableCopy];
    query[(id)kSecReturnData] = @YES;
    CFTypeRef found = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &found) != errSecSuccess) return nil;
    return [NSJSONSerialization JSONObjectWithData:CFBridgingRelease(found) options:0 error:NULL];
}
static void Forget(void) { SecItemDelete((__bridge CFDictionaryRef)Item()); }
static BOOL Keep(NSDictionary *signIn) {
    Forget();
    NSMutableDictionary *item = [Item() mutableCopy];
    item[(id)kSecValueData] = [NSJSONSerialization dataWithJSONObject:signIn options:0 error:NULL];
    item[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    if (status) LOG(@"the Keychain didn't take the sign-in (%d)", (int)status);
    return !status;
}

// MARK: The screen

// The game hasn't started yet and waits on this thread, so each step runs the run loop until it is done.
static void RunUntil(BOOL (^done)(void)) { while (!done()) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true); }

@interface ShimCloudScreen : UIView
@end
@implementation ShimCloudScreen {
    UILabel *_heading, *_message;
    UIImageView *_code;
    UIStackView *_buttons;
    UIActivityIndicatorView *_spinner;
    NSInteger _chosen;
}
- (instancetype)initOver:(UIView *)root {
    if (!(self = [super initWithFrame:root.bounds])) return nil;
    self.backgroundColor = UIColor.blackColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _heading = [UILabel new];
    _heading.font = [UIFont systemFontOfSize:24 weight:UIFontWeightSemibold];
    _message = [UILabel new];
    _message.font = [UIFont systemFontOfSize:16];
    _message.textColor = [UIColor colorWithWhite:0.75 alpha:1];
    for (UILabel *l in @[_heading, _message]) l.numberOfLines = 0;
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _buttons = [UIStackView new];
    _buttons.axis = UILayoutConstraintAxisVertical;
    _buttons.spacing = 8;
    UIStackView *words = [[UIStackView alloc] initWithArrangedSubviews:@[_heading, _message, _spinner, _buttons]];
    words.axis = UILayoutConstraintAxisVertical;
    words.alignment = UIStackViewAlignmentLeading;
    words.spacing = 14;
    _code = [UIImageView new];
    _code.layer.magnificationFilter = kCAFilterNearest;
    _code.accessibilityLabel = @"Sign-in code for the Steam app";
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[_code, words]];
    all.alignment = UIStackViewAlignmentCenter;
    all.spacing = 32;
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:all];
    UILayoutGuide *safe = self.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [all.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor], [all.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [all.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-48], [words.widthAnchor constraintLessThanOrEqualToConstant:440],
        [_code.widthAnchor constraintEqualToConstant:200], [_code.heightAnchor constraintEqualToConstant:200]]];
    [root addSubview:self];
    return self;
}
// Side by side where there is little height: a folded or ordinary phone.
- (BOOL)low { return self.bounds.size.height < 500; }
- (void)layoutSubviews {
    [super layoutSubviews];
    _buttons.axis = self.low ? UILayoutConstraintAxisHorizontal : UILayoutConstraintAxisVertical;
}
- (void)show:(NSString *)heading message:(NSString *)message buttons:(NSArray<NSString *> *)titles busy:(BOOL)busy {
    _heading.text = heading;
    _message.text = message;
    _message.hidden = !message.length;
    _code.hidden = YES;
    _spinner.hidden = !busy;
    if (busy) [_spinner startAnimating]; else [_spinner stopAnimating];
    [self setButtons:titles];
    static NSMutableArray<NSString *> *taps;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *mode = NSProcessInfo.processInfo.environment[@"SHIM_CLOUD"];
        if ([mode hasPrefix:@"tap:"]) taps = [[[mode substringFromIndex:4] componentsSeparatedByString:@","] mutableCopy];
    });
    if (!titles.count || !taps.count) return;
    NSInteger tap = taps[0].integerValue;
    [taps removeObjectAtIndex:0];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ self->_chosen = tap; });
}
- (void)setButtons:(NSArray<NSString *> *)titles {
    for (UIView *v in _buttons.arrangedSubviews) [v removeFromSuperview];
    _chosen = -1;
    [titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop) {
        UIButtonConfiguration *look = i ? UIButtonConfiguration.grayButtonConfiguration : UIButtonConfiguration.filledButtonConfiguration;
        look.title = title;
        look.buttonSize = self.low ? UIButtonConfigurationSizeMedium : UIButtonConfigurationSizeLarge;
        __weak ShimCloudScreen *weak = self;
        [self->_buttons addArrangedSubview:[UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
            ShimCloudScreen *me = weak;
            if (me) me->_chosen = (NSInteger)i;
        }]]];
    }];
    _buttons.hidden = !titles.count;
}
- (NSInteger)takeChoice { NSInteger c = _chosen; _chosen = -1; return c; }
- (void)showCode:(NSString *)link {
    CIFilter *f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [f setValue:[link dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    CIImage *code = f.outputImage;
    CGRect edge = CGRectInset(code.extent, -3, -3);  // scanners need a white margin
    CIImage *white = [[CIImage imageWithColor:CIColor.whiteColor] imageByCroppingToRect:edge];
    CGImageRef image = [[CIContext context] createCGImage:[code imageByCompositingOverImage:white] fromRect:edge];
    _code.image = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    _code.hidden = NO;
}
/// Shows a question and waits for the answer: the number of the button.
- (NSInteger)ask:(NSString *)heading message:(NSString *)message buttons:(NSArray<NSString *> *)titles {
    [self show:heading message:message buttons:titles busy:NO];
    __block NSInteger choice = -1;
    RunUntil(^{ choice = [self takeChoice]; return (BOOL)(choice >= 0); });
    return choice;
}
- (void)tell:(NSString *)heading message:(NSString *)message seconds:(NSTimeInterval)seconds {
    [self show:heading message:message buttons:@[] busy:NO];
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    RunUntil(^{ return (BOOL)(until.timeIntervalSinceNow <= 0); });
}
/// Runs `work` off the main thread. After two seconds the player can stop waiting, if `skip` agrees.
/// Returns NO when they did; `work` then finishes on its own, followed by `late`.
- (BOOL)wait:(NSString *)heading skip:(BOOL (^)(void))skip work:(void (^)(void))work late:(void (^)(void))late {
    [self show:heading message:nil buttons:@[] busy:YES];
    __block BOOL done = NO, skipped = NO, offered = NO;
    NSObject *turn = [NSObject new];  // finishing and skipping can't both happen
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        work();
        BOOL alone;
        @synchronized (turn) { done = YES; alone = skipped; }
        if (alone && late) late();
    });
    NSDate *patience = [NSDate dateWithTimeIntervalSinceNow:2];
    RunUntil(^{
        if (!offered && patience.timeIntervalSinceNow <= 0) { offered = YES; [self setButtons:@[@"Play without syncing"]]; }
        @synchronized (turn) {
            if (!done && [self takeChoice] == 0) skipped = skip();
            return (BOOL)(done || skipped);
        }
    });
    return !skipped;
}
@end

// MARK: Before the game

static NSString *Device(void) { return UIDevice.currentDevice.model; }

static NSString *When(NSArray<ShimCloudFile *> *files) {
    uint64_t newest = [[files valueForKeyPath:@"@max.timestamp"] unsignedLongLongValue];
    return [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:newest] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle];
}

static NSString *DeviceName(void) { return [NSString stringWithFormat:@"%@ on %@", gConfig.game, Device()]; }

/// A system dialog with text fields, which looks after the keyboard and saved passwords. nil when cancelled.
/// iOS has two ways to fill in a saved login. Passwords, above the keyboard, fills in both fields and offers "Use & Add App".
/// AutoFill in a field's own menu does one field at a time; leave it there, because for a while after something was
/// copied iOS shows a paste suggestion in place of the Passwords button.
static NSArray<NSString *> *AskFor(ShimCloudScreen *screen, NSString *title, NSString *message, NSString *go, NSArray<void (^)(UITextField *)> *fields) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    for (void (^set)(UITextField *) in fields) [alert addTextFieldWithConfigurationHandler:set];
    __block NSArray *typed;
    __block BOOL done = NO;
    __weak UIAlertController *weak = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { done = YES; }]];
    UIAlertAction *ok = [UIAlertAction actionWithTitle:go style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        typed = [weak.textFields valueForKey:@"text"];
        done = YES;
    }];
    [alert addAction:ok];
    alert.preferredAction = ok;
    [screen.window.rootViewController presentViewController:alert animated:YES completion:nil];
    RunUntil(^{ return done; });
    RunUntil(^{ return (BOOL)(!screen.window.rootViewController.presentedViewController); });
    return typed;
}

/// Asks Steam every three seconds until the sign-in is approved (returned), or it fails or a button is tapped
/// (nil, with the button's number in `choice`, or -1 and the error).
static NSDictionary *WaitForApproval(ShimCloudScreen *screen, ShimSteamSignIn *steam, NSInteger *choice, NSError **error) {
    __block NSDictionary *signIn;
    __block NSError *problem;
    __block _Atomic BOOL done = NO, stop = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:300];
        NSError *e;
        NSDictionary *got = nil;
        while (!stop && !(got = [steam poll:&e]) && deadline.timeIntervalSinceNow > 0) {
            if (e.code == ShimCloudErrorExpired && [e.domain isEqual:@"ShimCloud"]) break;  // other errors: going to the Steam app cuts the connection
            e = nil;
            [NSThread sleepForTimeInterval:3];
        }
        signIn = got;
        problem = e;
        done = YES;
    });
    __block NSInteger tapped = -1;
    __block NSString *shown = steam.link;
    RunUntil(^{
        tapped = [screen takeChoice];
        if (steam.link && ![shown isEqual:steam.link]) [screen showCode:shown = steam.link];
        return (BOOL)(done || tapped >= 0);
    });
    stop = YES;
    *choice = tapped;
    if (tapped < 0) *error = problem;
    return tapped < 0 ? signIn : nil;
}

/// Account name and password, then the Steam app or a code. nil: back to the first sign-in screen.
static NSDictionary *PasswordSignIn(ShimCloudScreen *screen) {
    __block NSString *account = @"";
    for (;;) {
        [screen show:@"Sign in to Steam" message:nil buttons:@[] busy:NO];
        NSArray<NSString *> *typed = AskFor(screen, @"Sign in to Steam", @"Tap Passwords below to fill in both. Your password goes only to Steam.", @"Sign In", @[^(UITextField *f) {
            f.placeholder = @"Steam account name";
            f.text = account;
            f.textContentType = UITextContentTypeUsername;
            f.autocapitalizationType = UITextAutocapitalizationTypeNone;
            f.autocorrectionType = UITextAutocorrectionTypeNo;
        }, ^(UITextField *f) {
            f.placeholder = @"Password";
            f.textContentType = UITextContentTypePassword;
            f.secureTextEntry = YES;
        }]);
        if (!typed) return nil;
        account = [typed[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!account.length || !typed[1].length) continue;
        __block ShimSteamSignIn *steam;
        __block NSError *error;
        if (![screen wait:@"Signing in to Steam…" skip:^{ return YES; } work:^{
            NSError *e;
            steam = [ShimSteamSignIn beginWithAccount:account password:typed[1] deviceName:DeviceName() error:&e];
            error = e;
        } late:nil]) return nil;
        typed = nil;
        BOOL takesCode = steam.takesAppCode || steam.takesEmailCode, approves = steam.approvesInApp || steam.approvesByEmail;
        BOOL askCode = takesCode && !approves;
        if (steam) LOG(@"password accepted; app %d, app code %d, email %d, email code %d", steam.approvesInApp, steam.takesAppCode, steam.approvesByEmail, steam.takesEmailCode);
        while (steam) {
            if (askCode) {
                NSString *where = steam.takesAppCode ? @"The code is in the Steam app, under the shield." : @"Steam has sent the code to your email.";
                NSString *code = [[AskFor(screen, @"Steam Guard code", where, @"Continue", @[^(UITextField *f) {
                    f.textContentType = UITextContentTypeOneTimeCode;
                    f.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
                    f.autocorrectionType = UITextAutocorrectionTypeNo;
                }]).firstObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] uppercaseString];
                __block BOOL accepted = NO;
                __block NSError *refused;
                if (code.length && ![screen wait:@"Checking the code…" skip:^{ return YES; } work:^{
                    NSError *e;
                    accepted = [steam sendCode:code error:&e];
                    refused = e;
                } late:nil]) return nil;
                if (refused) LOG(@"code refused: %@", refused.localizedDescription);
                if (!accepted && !approves) {
                    if ([screen ask:code.length ? @"That didn't work" : @"Steam needs a code" message:refused.localizedDescription buttons:@[@"Enter a code", @"Cancel"]]) return nil;
                    continue;
                }
                if (refused) [screen tell:@"That didn't work" message:refused.localizedDescription seconds:3];
                askCode = NO;
            }
            NSString *how = steam.approvesInApp ? @"Open the Steam app and approve the sign-in there, then come back here. Steam also sends a notification."
                : steam.approvesByEmail ? @"Steam has sent you an email. Approve the sign-in there, then come back here." : nil;
            [screen show:how ? @"Now approve it in Steam" : @"Signing in to Steam…" message:how buttons:takesCode && how ? @[@"Enter a code instead", @"Cancel"] : @[@"Cancel"] busy:YES];
            NSInteger choice;
            NSError *e;
            NSDictionary *signIn = WaitForApproval(screen, steam, &choice, &e);
            if (signIn) return signIn;
            if (choice == 0 && takesCode && how) { askCode = YES; continue; }
            if (choice >= 0) return nil;
            error = e;
            steam = nil;
        }
        LOG(@"password sign-in failed: %@", error.localizedDescription ?: @"not approved in time");
        if ([screen ask:@"The sign-in didn't go through" message:error.localizedDescription ?: @"It wasn't approved within five minutes." buttons:@[@"Try again", @"Cancel"]]) return nil;
    }
}

static NSDictionary *SignIn(ShimCloudScreen *screen) {
    for (;;) {
        __block ShimSteamSignIn *steam;
        __block NSError *error;
        if (![screen wait:@"Asking Steam for a sign-in…" skip:^{ return YES; } work:^{
            NSError *e;
            steam = [ShimSteamSignIn beginWithDeviceName:DeviceName() error:&e];
            error = e;
        } late:nil]) return nil;
        NSDictionary *signIn = nil;
        if (steam) {
            [screen show:@"Sign in to Steam" message:@"If this is the device with your Steam app, use your password. You then approve the sign-in in the Steam app.\n\nIf the Steam app is on another device, scan this code with it."
                 buttons:@[@"Use password", @"Cancel"] busy:NO];
            [screen showCode:steam.link];
            NSInteger choice;
            NSError *e;
            signIn = WaitForApproval(screen, steam, &choice, &e);
            error = e;
            if (choice == 1) return nil;
            if (choice == 0 && !(signIn = PasswordSignIn(screen))) continue;
        }
        if (signIn) { LOG(@"signed in"); return Keep(signIn) ? signIn : nil; }
        LOG(@"sign-in failed: %@", error.localizedDescription ?: @"not approved in time");
        if ([screen ask:@"The sign-in didn't go through" message:error.localizedDescription ?: @"It wasn't approved within five minutes." buttons:@[@"Try again", @"Play without syncing"]]) return nil;
    }
}

/// Returns NO to sign in again.
static BOOL SyncBefore(ShimCloudScreen *screen, NSDictionary *signIn) {
    if (![gBusy tryLock]) return YES;
    ShimCloudSync *sync = Sync();
    __block ShimSteamConnection *steam;
    __block ShimCloudPlan *plan;
    __block NSError *error;
    void (^late)(void) = ^{ [steam close]; [gBusy unlock]; };  // a skipped step holds gBusy until it is through
    if (![screen wait:@"Checking Steam Cloud…" skip:^{ return [sync cancel]; } work:^{
        NSError *e;
        steam = [ShimSteamConnection connectWithAccount:signIn[@"account"] token:signIn[@"token"] config:gConfig timeout:10 error:&e];
        plan = steam ? [sync planWith:steam error:&e] : nil;
        error = e;
    } late:late]) { LOG(@"skipped before play"); return YES; }

    NSString *problem = nil;
    ShimCloudAction action = plan.action;
    if (!plan) {
        LOG(@"before play: %@", error.localizedDescription);
        if (error.code == ShimCloudErrorSignInAgain && [error.domain isEqual:@"ShimCloud"]) {
            [gBusy unlock];
            Forget();
            return [screen ask:@"Sign in to Steam again" message:@"Steam no longer accepts the last sign-in. Your save is still here." buttons:@[@"Sign in", @"Play without syncing"]] != 0;
        }
        problem = error.localizedDescription;
    } else if (action == ShimCloudActionFirstUpload) {
        NSMutableString *files = [NSMutableString new];
        for (ShimCloudFile *f in plan.local) [files appendFormat:@"\n%@, %@, saved %@", f.name, [NSByteCountFormatter stringFromByteCount:(long long)f.size countStyle:NSByteCountFormatterCountStyleFile], When(@[f])];
        LOG(@"Steam Cloud has no save; asking");
        NSString *message = [NSString stringWithFormat:@"Upload the save from this %@? Nothing in Steam Cloud is replaced.\n%@", Device(), files];
        if ([screen ask:@"Steam Cloud has no save for this game" message:message buttons:@[@"Upload", @"Not now"]]) action = -1;
    } else if (action == ShimCloudActionConflict) {
        LOG(@"both sides changed; asking");
        NSString *message = [NSString stringWithFormat:@"The save on this %@ and the one in Steam Cloud are different.\n\nThis %@: saved %@\nSteam Cloud: saved %@\n\nThe one you don't pick is kept as a backup.", Device(), Device(), When(plan.local), When(plan.cloud)];
        NSInteger choice = [screen ask:@"Which save do you want to keep?" message:message buttons:@[[NSString stringWithFormat:@"This %@", Device()], @"Steam Cloud", @"Decide later"]];
        action = choice == 0 ? ShimCloudActionUpload : choice == 1 ? ShimCloudActionDownload : -1;
    }
    if (plan && action < 0) { gWaitForNextStart = YES; LOG(@"left for later"); }
    if (plan && action >= 0) {
        NSString *heading = action == ShimCloudActionDownload ? @"Getting your save from Steam Cloud…" : action == ShimCloudActionNone ? @"Your save is up to date" : @"Sending your save to Steam Cloud…";
        __block BOOL ok = NO;
        if (![screen wait:heading skip:^{ return [sync cancel]; } work:^{
            NSError *e;
            ok = [sync perform:action plan:plan server:steam error:&e];
            error = e;
        } late:late]) { LOG(@"stopped waiting"); return YES; }
        LOG(@"before play: %@", ok ? @[@"already the same", @"downloaded", @"uploaded", @"uploaded for the first time"][action] : error.localizedDescription);
        if (ok && action != ShimCloudActionNone) [screen tell:action == ShimCloudActionDownload ? @"Got your save from Steam Cloud" : @"Your save is in Steam Cloud" message:nil seconds:1.2];
        if (!ok) problem = error.localizedDescription;
    }
    [steam close];
    [gBusy unlock];
    if (!problem) return YES;
    // No connection is ordinary, so it doesn't hold up the game. Anything Steam or the sync itself said does.
    NSString *message = [NSString stringWithFormat:@"%@\n\nYou'll play with the save on this %@.", problem, Device()];
    if ([error.domain isEqual:NSURLErrorDomain]) [screen tell:@"Can't reach Steam Cloud" message:message seconds:2];
    else [screen ask:@"Your save wasn't synced" message:message buttons:@[@"Play"]];
    return YES;
}

// MARK: While playing

/// Sends a save that changed only here. Blocks. Returns what happened, for the log.
static NSString *UploadQuietly(NSTimeInterval timeout, BOOL *worthRetrying) {
    if (worthRetrying) *worthRetrying = NO;
    NSDictionary *signIn = LoadSignIn();
    if (!signIn || gWaitForNextStart || !Sync().changedHere) return nil;
    if (![gBusy tryLock]) return @"a sync is already running";
    ShimCloudSync *sync = Sync();
    NSError *e;
    ShimSteamConnection *steam = [ShimSteamConnection connectWithAccount:signIn[@"account"] token:signIn[@"token"] config:gConfig timeout:timeout error:&e];
    ShimCloudPlan *plan = steam ? [sync planWith:steam error:&e] : nil;
    NSString *result = nil;
    if (plan.action == ShimCloudActionFirstUpload || plan.action == ShimCloudActionConflict || plan.action == ShimCloudActionDownload) {
        gWaitForNextStart = YES;  // the game holds the old save, so nothing here can be replaced now
        result = @"needs a decision, left for the next start";
    } else if (plan && [sync perform:plan.action plan:plan server:steam error:&e]) result = plan.action == ShimCloudActionUpload ? @"uploaded" : @"already the same";
    [steam close];
    [gBusy unlock];
    if (!result && worthRetrying) *worthRetrying = YES;
    return result ?: e.localizedDescription;
}

void ShimCloudOnLeave(void) {
    if (!gPlaying) return;
    __block UIBackgroundTaskIdentifier task = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Send the save to Steam Cloud" expirationHandler:^{
        [UIApplication.sharedApplication endBackgroundTask:task];
        task = UIBackgroundTaskInvalid;
    }];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL again;
        NSString *result = UploadQuietly(8, &again);
        if (again) {  // leaving can cut the first connection
            [NSThread sleepForTimeInterval:2];
            result = UploadQuietly(8, &again);
        }
        if (result) LOG(@"on leaving: %@", result);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (task != UIBackgroundTaskInvalid) [UIApplication.sharedApplication endBackgroundTask:task];
            task = UIBackgroundTaskInvalid;
        });
    });
}

/// Runs once, from atexit or before _Exit (libSystem.m). The game may be half gone, so the run loop stays off
/// and nothing of the game is called; the message is drawn once and the system animates it.
void ShimBeforeExit(void) {
    static atomic_flag ran = ATOMIC_FLAG_INIT;
    if (!gPlaying || atomic_flag_test_and_set(&ran)) return;
    BOOL send = LoadSignIn() && !gWaitForNextStart && Sync().changedHere;
    LOG(@"quitting: %@", send ? @"sending the save" : @"nothing to send");
    if (!send) return;
    UIView *root = gRoot;
    if (NSThread.isMainThread && root) {
        ShimCloudScreen *screen = [[ShimCloudScreen alloc] initOver:root];
        [screen show:@"Sending your save to Steam Cloud…" message:nil buttons:@[] busy:YES];
        [root.window layoutIfNeeded];
        [CATransaction flush];
    }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *result = UploadQuietly(6, NULL);
        if (result) LOG(@"on quitting: %@", result);
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));  // the next start sends the rest
}

static void StartPlaying(void) {
    gPlaying = YES;
    atexit(ShimBeforeExit);
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC), 120 * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{
        NSString *result = UploadQuietly(10, NULL);
        if (result) LOG(@"while playing: %@", result);
    });
    dispatch_resume(timer);
}

// MARK: Called from AppKit.m

/// Runs once UIKit is up and before the game goes on, on the main thread.
void ShimCloudBeforeGame(UIView *root) {
    if (!Configured() || !root) return;
    gRoot = root;
    const char *mode = getenv("SHIM_CLOUD");
    if (mode && !strcmp(mode, "skip")) { StartPlaying(); return; }
    ShimCloudScreen *screen = [[ShimCloudScreen alloc] initOver:root];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *signIn = LoadSignIn();
    if (gFromIcon) {
        NSDate *last = Sync().lastSync;
        NSString *synced = last ? [NSDateFormatter localizedStringFromDate:last dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle] : @"never";
        if (signIn) {
            NSString *message = [NSString stringWithFormat:@"Signed in as %@.\nLast sync: %@", signIn[@"account"], synced];
            if ([screen ask:@"Steam Cloud" message:message buttons:@[@"Sync and play", @"Sign out"]]) { Forget(); signIn = nil; [defaults setBool:YES forKey:kDontAsk]; LOG(@"signed out"); }
        } else signIn = SignIn(screen);
    } else if (!signIn && ![defaults boolForKey:kDontAsk]) {
        LOG(@"not signed in; offering");
        NSString *message = [NSString stringWithFormat:@"Sign in to Steam to back up your save and carry on from it on a computer.\n\nYou can also do this later: hold the app's icon and pick Steam Cloud."];
        NSInteger choice = [screen ask:@"Keep your save in Steam Cloud?" message:message buttons:@[@"Sign in to Steam", @"Not now", @"Don't ask again"]];
        LOG(@"offer answered: %d", (int)choice);
        if (choice == 0) signIn = SignIn(screen);
        if (choice == 2) [defaults setBool:YES forKey:kDontAsk];
    }
    if (signIn) [defaults removeObjectForKey:kDontAsk];
    while (signIn && !SyncBefore(screen, signIn)) signIn = SignIn(screen);
    [screen removeFromSuperview];
    StartPlaying();
}

/// The "Steam Cloud" item on the app's icon.
void ShimCloudFromIcon(UIViewController *root) {
    if (!gPlaying) { gFromIcon = YES; return; }
    NSDictionary *signIn = LoadSignIn();
    NSString *message = signIn ? [NSString stringWithFormat:@"Signed in as %@.", signIn[@"account"]] : @"To sign in, close the game first, then hold its icon and pick Steam Cloud.";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Steam Cloud" message:message preferredStyle:UIAlertControllerStyleAlert];
    if (signIn) [alert addAction:[UIAlertAction actionWithTitle:@"Sign Out" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        Forget();
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:kDontAsk];
        LOG(@"signed out");
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    [root presentViewController:alert animated:YES completion:nil];
}
