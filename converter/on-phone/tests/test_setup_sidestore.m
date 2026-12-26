// Stands in for SideStore in the simulator: asks, then opens the caller's link with a made-up certificate in it, as
// SideStore's ExportCertificateDialog does. WRONG=1 sends a link without the caller's ticket first.
#import <UIKit/UIKit.h>
@interface Scene : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation Scene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [UIViewController new];
    self.window.rootViewController.view.backgroundColor = UIColor.systemPurpleColor;
    [self.window makeKeyAndVisible];
    if (options.URLContexts.count) [self scene:scene openURLContexts:options.URLContexts];
}
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)links {
    NSString *template;
    for (NSURLQueryItem *q in [NSURLComponents componentsWithURL:links.anyObject.URL resolvingAgainstBaseURL:NO].queryItems) if ([q.name isEqual:@"callback_template"]) template = q.value;
    NSLog(@"STANDIN asked with %@", template);
    NSString *cert = [[NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"rsa" ofType:@"p12"]] base64EncodedStringWithOptions:0];
    cert = [cert stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Export Certificate" message:@"Stand-in for SideStore" preferredStyle:UIAlertControllerStyleAlert];
    void (^send)(NSString *) = ^(NSString *t) {
        t = [[t stringByReplacingOccurrencesOfString:@"$(BASE64_CERT)" withString:cert] stringByReplacingOccurrencesOfString:@"$(PASSWORD)" withString:@"test"];
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:t] options:@{} completionHandler:nil];
    };
    [a addAction:[UIAlertAction actionWithTitle:@"Export" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { send(template); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Wrong ticket" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { send(@"setup-test://certificate/123?cert=$(BASE64_CERT)&password=$(PASSWORD)"); }]];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self.window.rootViewController presentViewController:a animated:YES completion:nil]; });
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, nil); } }
