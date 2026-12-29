// The Steam Cloud screens and the list of older saves in the simulator, against a made-up Steam Cloud. See test_cloud_screens.sh.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "fake_steam.h"

void ShimSavesBeforeGame(UIView *root);
void ShimSavesOnLeave(void);
void ShimSavesFromIcon(UIViewController *root);
void ShimCloudBeforeGame(UIView *root);
void ShimCloudOnLeave(void);

static FakeSteam *gSteam;
static NSString *gCase;
static int gSaves;

@interface FakeSteam (Closing)
@end
@implementation FakeSteam (Closing)
- (void)close {}
@end
static id Connect(id self, SEL _cmd, NSString *account, NSString *token, ShimCloudConfig *config, NSTimeInterval timeout, NSError **error) {
    if ([gCase isEqual:@"slow"]) [NSThread sleepForTimeInterval:8];
    if ([gCase isEqual:@"offline"]) { *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:@{NSLocalizedDescriptionKey: @"The Internet connection appears to be offline."}]; return nil; }
    if ([gCase isEqual:@"again"] && [token isEqual:@"old"]) { *error = [NSError errorWithDomain:@"ShimCloud" code:ShimCloudErrorSignInAgain userInfo:@{NSLocalizedDescriptionKey: @"refused"}]; return nil; }
    return gSteam;
}

// Case "password": the account name "tester" with any password, then the code GOOD1 or, after 12 seconds, an approval.
@interface FakeSignIn : ShimSteamSignIn
@end
@implementation FakeSignIn { NSDate *_start; BOOL _coded; }
- (instancetype)init { if ((self = [super init])) _start = [NSDate date]; return self; }
- (BOOL)approvesInApp { return YES; }
- (BOOL)takesAppCode { return YES; }
- (BOOL)sendCode:(NSString *)code error:(NSError **)error {
    _coded = [code isEqual:@"GOOD1"];
    if (!_coded) *error = [NSError errorWithDomain:@"ShimCloud" code:ShimCloudErrorExpired userInfo:@{NSLocalizedDescriptionKey: @"Steam didn't accept that code."}];
    return _coded;
}
- (NSDictionary *)poll:(NSError **)error { return _coded || _start.timeIntervalSinceNow < -12 ? @{@"account": @"tester", @"token": @"new"} : nil; }
@end
static id BeginPassword(id self, SEL _cmd, NSString *account, NSString *password, NSString *name, NSError **error) {
    if ([account isEqual:@"tester"]) return [FakeSignIn new];
    *error = [NSError errorWithDomain:@"ShimCloud" code:ShimCloudErrorExpired userInfo:@{NSLocalizedDescriptionKey: @"Steam doesn't know that account name and password."}];
    return nil;
}

static NSString *Path(NSString *n) { return [NSHomeDirectory() stringByAppendingPathComponent:[@"Library/Saves/" stringByAppendingString:n]]; }
static NSData *Save(NSString *what) { return [[NSString stringWithFormat:@"[YCD %@};\n", what] dataUsingEncoding:NSUTF8StringEncoding]; }
static NSString *Name(NSData *d) { return d ? [[[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] substringFromIndex:5] stringByReplacingOccurrencesOfString:@"};\n" withString:@""] : @"none"; }

@interface Scene : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation Scene { UILabel *_state; }
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)s options:(UISceneConnectionOptions *)o {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [UIViewController new];
    [self.window makeKeyAndVisible];
    CFRunLoopTimerRef t = CFRunLoopTimerCreateWithHandler(NULL, CFAbsoluteTimeGetCurrent() + 0.2, 0, 0, 0, ^(CFRunLoopTimerRef timer) { [self play]; });
    CFRunLoopAddTimer(CFRunLoopGetMain(), t, kCFRunLoopCommonModes);
}
- (void)play {
    UIView *root = self.window.rootViewController.view;
    if ([gCase hasPrefix:@"saves"]) ShimSavesFromIcon(self.window.rootViewController);
    ShimSavesBeforeGame(root);
    ShimCloudBeforeGame(root);
    _state = [[UILabel alloc] initWithFrame:CGRectMake(60, 60, 560, 60)];
    _state.textColor = UIColor.whiteColor;
    [root addSubview:_state];
    UIButton *save = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:@"Save game" image:nil identifier:nil handler:^(UIAction *a) { [Save([NSString stringWithFormat:@"PLAYED%d", ++gSaves]) writeToFile:Path(@"save.yc") atomically:YES]; }]];
    UIButton *quit = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:@"Quit" image:nil identifier:nil handler:^(UIAction *a) { exit(0); }]];
    UIButton *icon = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:@"Restore while playing" image:nil identifier:nil handler:^(UIAction *a) { ShimSavesFromIcon(self.window.rootViewController); }]];
    icon.frame = CGRectMake(340, 140, 200, 44);
    [root addSubview:icon];
    save.frame = CGRectMake(60, 140, 120, 44); quit.frame = CGRectMake(200, 140, 120, 44);
    [root addSubview:save]; [root addSubview:quit];
    [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:YES block:^(NSTimer *t) {
        self->_state.text = [NSString stringWithFormat:@"PLAYING here=%@ cloud=%@ uploads=%d", Name([NSData dataWithContentsOfFile:Path(@"save.yc")]), Name(gSteam.files[@"save.yc"]), gSteam.uploads];
    }];
}
- (void)sceneDidEnterBackground:(UIScene *)scene { ShimSavesOnLeave(); ShimCloudOnLeave(); }
@end

/// Older saves for the list: every seven minutes up to half an hour ago, and one on each of some earlier days.
static void MakeCopies(void) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    f.dateFormat = @"yyyy-MM-dd HH.mm.ss'Z'";
    for (int i = 0; i < 15; i++) {
        double age = i < 10 ? 1800 + i * 420 : (i - 9) * 86400 + 1800;
        NSString *folder = [NSHomeDirectory() stringByAppendingFormat:@"/Documents/Save History/%@%@", [f stringFromDate:[NSDate dateWithTimeIntervalSinceNow:-age]], i == 2 ? @" before restore" : @""];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *slots = i < 12 ? [NSString stringWithFormat:@"OLD%d fPlayTime: %d", i, 9000 - i * 420] : [NSString stringWithFormat:@"OLD%d fPlayTime: %d fPlayTime: 1300", i, 9000 - i * 420];
        [Save(slots) writeToFile:[folder stringByAppendingPathComponent:@"save.yc"] atomically:YES];
    }
}

int main(int argc, char **argv) { @autoreleasepool {
    gCase = NSProcessInfo.processInfo.environment[@"CASE"] ?: @"signin";
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *p in @[@"Library/Saves", @"Library/Application Support/SteamCloud", @"Documents/Cloud Save Backups", @"Documents/Save History"]) [fm removeItemAtPath:[NSHomeDirectory() stringByAppendingPathComponent:p] error:NULL];
    [fm createDirectoryAtPath:Path(@"") withIntermediateDirectories:YES attributes:nil error:NULL];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"ShimCloudDontAsk"];
    NSDictionary *item = @{(id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: @"ShimSteamCloud", (id)kSecAttrAccount: @"steam"};
    SecItemDelete((__bridge CFDictionaryRef)item);
    if (![@[@"signin", @"password", @"saves", @"saves-none"] containsObject:gCase]) {
        NSMutableDictionary *add = [item mutableCopy];
        add[(id)kSecValueData] = [NSJSONSerialization dataWithJSONObject:@{@"account": @"tester", @"token": @"old"} options:0 error:NULL];
        NSLog(@"SCREENS keychain %d", (int)SecItemAdd((__bridge CFDictionaryRef)add, NULL));
    }
    // The converter's network block is on here too: anything but the sync must still be stopped.
    [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:@"https://api.steampowered.com/"] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) { NSLog(@"SCREENS other request: %@", e ? @"blocked" : @"NOT BLOCKED"); }] resume];
    gSteam = [FakeSteam new];
    if ([gCase hasPrefix:@"saves"] && ![gCase isEqual:@"saves-none"]) MakeCopies();
    if (![gCase isEqual:@"download"]) [Save(@"PHONE") writeToFile:Path(@"save.yc") atomically:YES];
    if ([@[@"conflict", @"download", @"slow"] containsObject:gCase]) [gSteam put:@"save.yc" :Save(@"CLOUD")];
    if ([gCase isEqual:@"saves-cloud"]) {
        [gSteam put:@"save.yc" :Save(@"PHONE")];
        ShimCloudSync *sync = [[ShimCloudSync alloc] initWithConfig:[ShimCloudConfig configWith:NSBundle.mainBundle.infoDictionary[@"SHIMSteamCloud"]] home:NSHomeDirectory()];
        ShimCloudPlan *plan = [sync planWith:gSteam error:NULL];
        NSLog(@"SCREENS in step: %d", [sync perform:plan.action plan:plan server:gSteam error:NULL]);
    }
    Method m = class_getClassMethod(ShimSteamConnection.class, @selector(connectWithAccount:token:config:timeout:error:));
    if (![gCase isEqual:@"signin"]) method_setImplementation(m, (IMP)Connect);
    if ([gCase isEqual:@"password"]) method_setImplementation(class_getClassMethod(ShimSteamSignIn.class, @selector(beginWithAccount:password:deviceName:error:)), (IMP)BeginPassword);
    return UIApplicationMain(argc, argv, nil, nil);
} }
