// The setup screens in the simulator, with a made-up certificate and a tiny made-up game; see test_setup.sh.
#import "../Setup.h"
#import "../LocalMachO.h"
@interface Scene : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation Scene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [UIViewController new];
    [self.window makeKeyAndVisible];
    [self performSelector:@selector(run) withObject:nil afterDelay:0];  // not from a main-queue block, which would hold up that queue
}
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)links {
    for (UIOpenURLContext *l in links) [NSNotificationCenter.defaultCenter postNotificationName:@"ShimOpenURL" object:l.URL];
}
- (void)run {
    NSString *app = NSBundle.mainBundle.bundlePath, *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)[0];
    if (strlen(getenv("FORGET") ?: "")) {
        [NSFileManager.defaultManager removeItemAtPath:support error:NULL];
        SecItemDelete((__bridge CFDictionaryRef)@{(id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: @"LocalCertificate"});
    }
    if (strlen(getenv("PICK") ?: "")) [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) {  // the simulator's Files doesn't show our files
        UIDocumentPickerViewController *p = (id)self.window.rootViewController.presentedViewController;
        if (![p isKindOfClass:UIDocumentPickerViewController.class] || p.isBeingPresented) return;
        NSString *copy = [NSTemporaryDirectory() stringByAppendingPathComponent:@"picked.p12"];
        [NSFileManager.defaultManager copyItemAtPath:[app stringByAppendingPathComponent:@(getenv("PICK"))] toPath:copy error:NULL];
        [p.delegate documentPicker:p didPickDocumentsAtURLs:@[[NSURL fileURLWithPath:copy]]];
        [p dismissViewControllerAnimated:YES completion:nil];
    }];
    // AS=other: this app is now signed by someone else
    NSData *me = [NSData dataWithContentsOfFile:[app stringByAppendingPathComponent:[NSString stringWithFormat:@"signed-%s", getenv("AS") ?: "rsa"]]];
    NSString *ready = [support stringByAppendingPathComponent:@"Game/iOS"];
    LocalSetup *s = [[LocalSetup alloc] initWithRecipe:[NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"recipe.plist"]]
                                                   mac:[app stringByAppendingPathComponent:@"Mac"] ready:ready program:me scheme:@"setup-test"];
    NSLog(@"TEST up to date at the start: %d", s.upToDate);
    ShimCloudScreen *screen = [[ShimCloudScreen alloc] initOver:self.window.rootViewController.view];
    BOOL ok = [s prepareOn:screen];
    NSData *made = [NSData dataWithContentsOfFile:[ready stringByAppendingPathComponent:@"tiny"]];
    NSLog(@"TEST ready %d, up to date %d, %lu certificates in the new file, left in the inbox: %@", ok, s.upToDate, SignedBy(made).count,
          [[NSFileManager.defaultManager enumeratorAtPath:NSTemporaryDirectory()].allObjects componentsJoinedByString:@", "]);
    if (ok) [screen show:@"Test finished" message:@"The game would start now." buttons:@[] busy:NO];
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, nil); } }
