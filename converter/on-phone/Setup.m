#import "Setup.h"
#import "LocalMachO.h"
#import <CommonCrypto/CommonDigest.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

/// Lets the person pick a file. iOS makes a copy for this app, which is deleted once read: it holds the private key.
@interface LocalFilePicker : NSObject <UIDocumentPickerDelegate>
@property (nonatomic) NSData *data;
@property (nonatomic) BOOL done;
@end
@implementation LocalFilePicker
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    self.data = [NSData dataWithContentsOfURL:urls.firstObject] ?: [NSData data];
    [NSFileManager.defaultManager removeItemAtURL:urls.firstObject error:NULL];
    self.done = YES;
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)picker { self.done = YES; }
@end

@implementation LocalSetup {
    NSDictionary *_recipe;
    NSString *_mac, *_ready, *_scheme;
    NSData *_program;
    LocalIdentity *_identity;
    NSString *_problem;
}
- (instancetype)initWithRecipe:(NSDictionary *)recipe mac:(NSString *)mac ready:(NSString *)ready program:(NSData *)program scheme:(NSString *)scheme {
    if ((self = [super init])) { _recipe = recipe; _mac = mac; _ready = ready; _program = program; _scheme = scheme; }
    return self;
}

// MARK: Is it done already?

/// Changes when the app's certificate or the recipe does.
- (NSString *)mark {
    NSMutableData *all = [[NSPropertyListSerialization dataWithPropertyList:_recipe format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL] mutableCopy];
    for (NSData *c in SignedBy(_program)) [all appendData:c];
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(all.bytes, (CC_LONG)all.length, h);
    return [[NSData dataWithBytes:h length:sizeof h] base64EncodedStringWithOptions:0];
}
- (NSString *)markFile { return [_ready stringByAppendingPathComponent:@"made-for.plist"]; }
- (BOOL)upToDate {
    NSDictionary *made = [NSDictionary dictionaryWithContentsOfFile:self.markFile];
    if (![made[@"mark"] isEqual:self.mark]) return NO;
    for (NSDictionary *f in _recipe[@"files"]) {
        NSString *name = [f[@"path"] lastPathComponent];
        if (![[NSFileManager.defaultManager attributesOfItemAtPath:[_ready stringByAppendingPathComponent:name] error:NULL][NSFileSize] isEqual:made[@"sizes"][name]]) return NO;
    }
    return YES;
}

// MARK: The certificate, kept in this app's Keychain on this device only

static NSDictionary *Item(void) { return @{(id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: @"LocalCertificate", (id)kSecAttrAccount: @"signing"}; }
static void Keep(NSData *p12, NSString *password) {
    NSMutableDictionary *add = [Item() mutableCopy];
    add[(id)kSecValueData] = [NSPropertyListSerialization dataWithPropertyList:@{@"p12": p12, @"password": password ?: @""} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    add[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
    SecItemDelete((__bridge CFDictionaryRef)Item());
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    if (status) NSLog(@"SETUP the certificate can't be kept (%d); it will be asked for again", (int)status);
}
static NSDictionary *Kept(void) {
    NSMutableDictionary *q = [Item() mutableCopy]; q[(id)kSecReturnData] = @YES;
    CFTypeRef found = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &found)) return nil;
    return [NSPropertyListSerialization propertyListWithData:CFBridgingRelease(found) options:0 format:NULL error:NULL];
}

/// Opens the certificate and checks that it's this app's own.
- (BOOL)take:(NSData *)p12 password:(NSString *)password error:(NSError **)error {
    LocalIdentity *i = [LocalIdentity identityWithP12:p12 password:password error:error];
    if (!i || ![i matchesProgram:_program error:error]) return NO;
    _identity = i;
    return YES;
}

/// Asks SideStore, which asks the person and then opens our link with the certificate in it. Only the link made
/// for this question counts, so no other app or web page can hand us something else.
- (void)fromSideStore:(ShimCloudScreen *)screen {
    NSString *ticket = NSUUID.UUID.UUIDString;
    NSString *template = [NSString stringWithFormat:@"%@://certificate/%@?cert=$(BASE64_CERT)&password=$(PASSWORD)", _scheme, ticket];
    NSURLComponents *link = [NSURLComponents componentsWithString:@"sidestore://certificate"];
    link.percentEncodedQuery = [@"callback_template=" stringByAppendingString:[template stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet]];
    __block NSURL *answer;
    __block BOOL failed = NO;
    id watch = [NSNotificationCenter.defaultCenter addObserverForName:@"ShimOpenURL" object:nil queue:nil usingBlock:^(NSNotification *n) {
        if ([[n.object path] isEqual:[@"/" stringByAppendingString:ticket]]) answer = n.object;
    }];
    [screen show:@"Waiting for SideStore" message:@"Tap Export in SideStore. This app then opens again." buttons:@[@"Cancel"] busy:YES];
    [UIApplication.sharedApplication openURL:link.URL options:@{} completionHandler:^(BOOL ok) { failed = !ok; }];
    RunUntil(^{ return (BOOL)(answer || failed || screen.takeChoice == 0); });
    [NSNotificationCenter.defaultCenter removeObserver:watch];
    if (failed) { _problem = @"SideStore isn't on this device."; return; }
    if (!answer) return;
    NSString *cert, *password = @"";
    for (NSURLQueryItem *q in [NSURLComponents componentsWithURL:answer resolvingAgainstBaseURL:NO].queryItems) {
        if ([q.name isEqual:@"cert"]) cert = [q.value.stringByRemovingPercentEncoding ?: q.value stringByReplacingOccurrencesOfString:@" " withString:@"+"];
        if ([q.name isEqual:@"password"]) password = q.value ?: @"";
    }
    NSData *p12 = cert ? [[NSData alloc] initWithBase64EncodedString:cert options:NSDataBase64DecodingIgnoreUnknownCharacters] : nil;
    NSError *e;
    if ([self take:p12 password:password error:&e]) Keep(p12, password); else _problem = e.localizedDescription;
}

- (void)fromFile:(ShimCloudScreen *)screen {
    LocalFilePicker *chosen = [LocalFilePicker new];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePKCS12] asCopy:YES];
    picker.delegate = chosen;
    [screen.window.rootViewController presentViewController:picker animated:YES completion:nil];
    RunUntil(^{ return chosen.done; });
    RunUntil(^{ return (BOOL)(!screen.window.rootViewController.presentedViewController); });
    if (!chosen.data) return;
    NSString *message = @"The one you chose when you exported the certificate. Leave it empty if there is none.";
    for (;;) {
        NSArray<NSString *> *typed = [screen askFor:@"Password of the file" message:message go:@"Continue" fields:@[^(UITextField *f) { f.secureTextEntry = YES; f.placeholder = @"Password"; }]];
        if (!typed) return;
        NSError *e;
        if ([self take:chosen.data password:typed[0] error:&e]) { Keep(chosen.data, typed[0]); return; }
        if (e.code != LocalConvertWrongPassword) { _problem = e.localizedDescription; return; }
        message = @"That password doesn't open the file. Try again.";
    }
}

- (void)askForCertificate:(ShimCloudScreen *)screen {
    NSString *device = UIDevice.currentDevice.model;
    while (!_identity) {
        NSString *why = [NSString stringWithFormat:@"iOS only runs a game that is signed with the same certificate as this app. This %@ does the signing, so the app needs that certificate once. It never leaves this %@.", device, device];
        NSString *message = _problem ? [NSString stringWithFormat:@"%@\n\n%@", _problem, why] : why;
        _problem = nil;
        NSInteger choice = [screen ask:@"Add your certificate" message:message buttons:@[@"Get it from SideStore", @"Choose a file", @"Where do I find it?"]];
        if (choice == 0) [self fromSideStore:screen];
        if (choice == 1) [self fromFile:screen];
        if (choice == 2) [screen ask:@"Where to find it" message:[NSString stringWithFormat:@"It's the certificate you installed this app with, in a file that ends in .p12.\n\nSideStore: go back and tap Get it from SideStore.\n\nXcode: Settings, Accounts, your team, Manage Certificates. Control-click your certificate, export it with a password, and send the file to this %@.", device] buttons:@[@"Back"]];
        NSLog(@"SETUP certificate: %@", _identity ? @"accepted" : _problem ?: @"still needed");
    }
}

// MARK: The work

- (BOOL)convert:(NSError **)error {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *new = [_ready stringByAppendingString:@".new"];  // so a half-finished set is never used
    [files removeItemAtPath:new error:NULL];
    if (![files createDirectoryAtPath:new withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSMutableDictionary *sizes = [NSMutableDictionary new];
    for (NSDictionary *f in _recipe[@"files"]) {
        NSString *name = [f[@"path"] lastPathComponent];
        NSData *original = [NSData dataWithContentsOfFile:[_mac stringByAppendingPathComponent:f[@"path"]] options:NSDataReadingMappedIfSafe error:error];
        NSData *converted = original ? LocalConvert(original, f, error) : nil;
        NSData *done = converted ? LocalSign(converted, name.stringByDeletingPathExtension, _identity, error) : nil;
        if (![done writeToFile:[new stringByAppendingPathComponent:name] options:0 error:error] || !done) return NO;
        sizes[name] = @(done.length);
    }
    if (![@{@"mark": self.mark, @"sizes": sizes} writeToFile:[new stringByAppendingPathComponent:@"made-for.plist"] atomically:NO]) return NO;
    [files removeItemAtPath:_ready error:NULL];
    return [files moveItemAtPath:new toPath:_ready error:error];
}

- (BOOL)prepareOn:(ShimCloudScreen *)screen {
    if (self.upToDate) return YES;
    NSDictionary *kept = Kept();
    if (kept && ![self take:kept[@"p12"] password:kept[@"password"] error:NULL]) _problem = @"This app is now signed with a different certificate than last time.";
    [self askForCertificate:screen];
    [screen show:@"Getting the game ready" message:nil buttons:@[] busy:YES];
    __block BOOL ok = NO;
    __block NSError *e;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *problem;
        ok = [self convert:&problem];
        e = problem;
        dispatch_semaphore_signal(done);
    });
    RunUntil(^{ return (BOOL)!dispatch_semaphore_wait(done, DISPATCH_TIME_NOW); });
    NSLog(@"SETUP converted and signed: %@ in %.2f s", ok ? @"yes" : e, CFAbsoluteTimeGetCurrent() - t);
    if (!ok) [screen show:@"The game can't be prepared" message:e.localizedDescription ?: @"Something unexpected went wrong." buttons:@[] busy:NO];
    return ok;
}
@end
