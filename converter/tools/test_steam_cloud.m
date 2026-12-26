// See test_steam_cloud.sh.
#import "fake_steam.h"

static int gFailed, gChecks;
#define CHECK(condition) do { gChecks++; if (!(condition)) { gFailed++; printf("FAILED %s:%d %s\n", gTest, __LINE__, #condition); } } while (0)
static const char *gTest;

static NSData *D(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static NSData *Save(NSString *what) { return D([NSString stringWithFormat:@"[YCD %@};\n", what]); }
static NSString *gRoot, *gHome;
static FakeSteam *steam;
static ShimCloudSync *Sync(void) {
    ShimCloudConfig *c = [ShimCloudConfig configWith:@{@"app": @1, @"game": @"Test", @"folder": @"Library/Saves", @"files": @[@"save.yc", @"save.bak.yc"], @"ignored": @[@"input.yc"], @"starts": @"[YCD", @"ends": @"};\n"}];
    ShimCloudSync *s = [[ShimCloudSync alloc] initWithConfig:c home:gHome];
    s.settle = 0;
    return s;
}
static NSString *Path(NSString *n) { return [gHome stringByAppendingPathComponent:[@"Library/Saves/" stringByAppendingString:n]]; }
static void Put(NSString *n, NSData *d) { [d writeToFile:Path(n) atomically:YES]; }
static NSData *Here(NSString *n) { return [NSData dataWithContentsOfFile:Path(n)]; }
/// The contents of every backed-up file, joined.
static NSString *Backups(void) {
    NSMutableArray *all = [NSMutableArray new]; NSString *dir = Sync().backups;
    for (NSString *p in [[NSFileManager.defaultManager subpathsAtPath:dir] sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *t = [p hasSuffix:@".yc"] ? [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:p] encoding:NSUTF8StringEncoding error:NULL] : nil;
        if (t) [all addObject:t];
    }
    return [all componentsJoinedByString:@"|"];
}
static ShimCloudAction Plan(void) { NSError *e; ShimCloudPlan *p = [Sync() planWith:steam error:&e]; return p ? p.action : -1; }
/// Plans and does what the plan says. `choice` is the player's, for a first upload or a conflict.
static BOOL Run(ShimCloudAction choice) {
    NSError *e; ShimCloudSync *s = Sync(); ShimCloudPlan *p = [s planWith:steam error:&e];
    if (!p) return NO;
    BOOL asks = p.action == ShimCloudActionConflict || p.action == ShimCloudActionFirstUpload;
    if (asks && !choice) return NO;
    BOOL ok = [s perform:asks ? choice : p.action plan:p server:steam error:&e];
    if (ok == (e != nil)) { printf("FAILED %s: result %d but error %s\n", gTest, ok, e.description.UTF8String); gFailed++; }
    return ok;
}
static void Fresh(const char *name) {
    gTest = name; static int n;
    gHome = [gRoot stringByAppendingFormat:@"/home%d", n++];
    [NSFileManager.defaultManager createDirectoryAtPath:Path(@"") withIntermediateDirectories:YES attributes:nil error:NULL];
    steam = [FakeSteam new];
}
/// This device and Steam Cloud both hold save A, and know it.
static void InStep(const char *name) { Fresh(name); Put(@"save.yc", Save(@"A")); Put(@"save.bak.yc", Save(@"a")); CHECK(Run(ShimCloudActionFirstUpload)); }

int main(int argc, char **argv) { @autoreleasepool {
    gRoot = @(argv[1]);
    NSData *A = Save(@"A"), *B = Save(@"B"), *C = Save(@"C");

    Fresh("empty cloud: asks, then uploads both files"); Put(@"save.yc", A); Put(@"save.bak.yc", Save(@"a"));
    CHECK(Plan() == ShimCloudActionFirstUpload); CHECK(!Run(0)); CHECK(steam.uploads == 0);
    CHECK(Run(ShimCloudActionFirstUpload)); CHECK([steam.files[@"save.yc"] isEqual:A]); CHECK(steam.files.count == 2); CHECK(Plan() == ShimCloudActionNone);
    Fresh("nothing anywhere"); CHECK(Plan() == ShimCloudActionNone); CHECK(Run(0)); CHECK(steam.uploads == 0);
    Fresh("new device gets the cloud's save"); [steam put:@"save.yc" :A]; CHECK(Plan() == ShimCloudActionDownload); CHECK(Run(0)); CHECK([Here(@"save.yc") isEqual:A]); CHECK(Plan() == ShimCloudActionNone);
    Fresh("same save, never synced"); Put(@"save.yc", A); [steam put:@"save.yc" :A]; CHECK(Plan() == ShimCloudActionNone); CHECK(Run(0)); Put(@"save.yc", B); CHECK(Plan() == ShimCloudActionUpload);
    Fresh("different, never synced: asks"); Put(@"save.yc", A); [steam put:@"save.yc" :B]; CHECK(Plan() == ShimCloudActionConflict); CHECK(!Run(0)); CHECK([Here(@"save.yc") isEqual:A]); CHECK([steam.files[@"save.yc"] isEqual:B]);

    InStep("played here: uploads, keeps the cloud's old copy"); Put(@"save.yc", B); CHECK(Sync().changedHere); CHECK(Run(0)); CHECK([steam.files[@"save.yc"] isEqual:B]); CHECK([Backups() isEqual:@"[YCD A};\n"]); CHECK(!Sync().changedHere); CHECK(Plan() == ShimCloudActionNone);
    InStep("played elsewhere: downloads, keeps the old copy here"); [steam put:@"save.yc" :B]; CHECK(Plan() == ShimCloudActionDownload); CHECK(Run(0)); CHECK([Here(@"save.yc") isEqual:B]); CHECK([Backups() containsString:@"[YCD A};"]); CHECK(Plan() == ShimCloudActionNone);
    InStep("both changed, keep this device's"); Put(@"save.yc", B); [steam put:@"save.yc" :C]; CHECK(Plan() == ShimCloudActionConflict); CHECK(Run(ShimCloudActionUpload)); CHECK([steam.files[@"save.yc"] isEqual:B]); CHECK([Backups() containsString:@"[YCD C};"]);
    InStep("both changed, keep the cloud's"); Put(@"save.yc", B); [steam put:@"save.yc" :C]; CHECK(Run(ShimCloudActionDownload)); CHECK([Here(@"save.yc") isEqual:C]); CHECK([Backups() containsString:@"[YCD B};"]);
    InStep("both changed to the same save"); Put(@"save.yc", B); [steam put:@"save.yc" :B]; CHECK(Plan() == ShimCloudActionNone); CHECK(Run(0)); CHECK(steam.uploads == 1);

    InStep("cloud emptied: the save here stays"); [steam.files removeAllObjects]; steam.change++; CHECK(Plan() == ShimCloudActionFirstUpload); CHECK(!Run(0)); CHECK([Here(@"save.yc") isEqual:A]);
    InStep("save here gone: comes back from the cloud"); [NSFileManager.defaultManager removeItemAtPath:Path(@"save.yc") error:NULL]; [NSFileManager.defaultManager removeItemAtPath:Path(@"save.bak.yc") error:NULL]; CHECK(Plan() == ShimCloudActionDownload); CHECK(Run(0)); CHECK([Here(@"save.yc") isEqual:A]); CHECK(steam.files.count == 2);
    InStep("cloud lost the backup file: the one here stays"); [steam.files removeObjectForKey:@"save.bak.yc"]; [steam put:@"save.yc" :B]; CHECK(Run(0)); CHECK(Here(@"save.bak.yc") != nil); CHECK([Here(@"save.yc") isEqual:B]); CHECK(Plan() == ShimCloudActionNone);
    InStep("another account: asks"); steam = [FakeSteam new]; steam.steamID = 2; [steam put:@"save.yc" :B]; CHECK(Plan() == ShimCloudActionConflict);
    InStep("another account with an empty cloud: asks"); steam = [FakeSteam new]; steam.steamID = 2; CHECK(Plan() == ShimCloudActionFirstUpload);

    Fresh("unknown names in the cloud: stops"); Put(@"save.yc", A); [steam put:@"remote/save.yc" :B]; CHECK(Plan() == -1); CHECK(steam.uploads == 0);
    Fresh("only ignored files in the cloud"); Put(@"save.yc", A); [steam put:@"input.yc" :B]; CHECK(Plan() == ShimCloudActionFirstUpload); CHECK(Run(ShimCloudActionFirstUpload)); CHECK([steam.files[@"input.yc"] isEqual:B]); CHECK(Here(@"input.yc") == nil);
    Fresh("only the backup file in the cloud: stops"); Put(@"save.yc", A); [steam put:@"save.bak.yc" :B]; CHECK(Plan() == -1);
    Fresh("unfinished save here: stops"); Put(@"save.yc", D(@"[YCD A")); CHECK(Plan() == -1); Put(@"save.yc", NSData.data); CHECK(Plan() == -1);
    InStep("damaged save in the cloud: stops"); [steam put:@"save.yc" :D(@"junk")]; CHECK(!Run(0)); CHECK([Here(@"save.yc") isEqual:A]);
    InStep("skipped: nothing here changes"); [steam put:@"save.yc" :B]; { NSError *e; ShimCloudSync *s = Sync(); ShimCloudPlan *p = [s planWith:steam error:&e]; CHECK([s cancel]); CHECK(![s perform:p.action plan:p server:steam error:&e]); } CHECK([Here(@"save.yc") isEqual:A]); CHECK(Plan() == ShimCloudActionDownload);
    InStep("offline"); Put(@"save.yc", B); steam.offline = YES; CHECK(Plan() == -1); CHECK([Here(@"save.yc") isEqual:B]); steam.offline = NO; CHECK(Plan() == ShimCloudActionUpload);
    InStep("download fails"); [steam put:@"save.yc" :B]; steam.badDownload = YES; CHECK(!Run(0)); CHECK([Here(@"save.yc") isEqual:A]); steam.badDownload = NO; CHECK(Plan() == ShimCloudActionDownload);
    InStep("no backup of the cloud's copy, no upload"); Put(@"save.yc", B); steam.badDownload = YES; CHECK(!Run(0)); CHECK([steam.files[@"save.yc"] isEqual:A]);
    InStep("the game saves during a download: its save stays"); [steam put:@"save.yc" :B]; { NSError *e; ShimCloudSync *s = Sync(); ShimCloudPlan *p = [s planWith:steam error:&e]; Put(@"save.yc", C); CHECK(![s perform:p.action plan:p server:steam error:&e]); CHECK(e != nil); } CHECK([Here(@"save.yc") isEqual:C]); CHECK(Plan() == ShimCloudActionConflict);
    InStep("the game saves while settling: nothing half-written goes up"); Put(@"save.yc", B); { NSError *e; ShimCloudSync *s = Sync(); s.settle = 0.3; ShimCloudPlan *p = [s planWith:steam error:&e]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), ^{ Put(@"save.yc", C); }); CHECK(![s perform:p.action plan:p server:steam error:&e]); } CHECK([steam.files[@"save.yc"] isEqual:A]);
    InStep("another device saves before the upload"); Put(@"save.yc", B); { int start = steam.lists; steam.onList = ^(int n) { if (n == start + 2) [steam put:@"save.yc" :C]; }; } CHECK(!Run(0)); CHECK([steam.files[@"save.yc"] isEqual:C]); steam.onList = nil; CHECK(Plan() == ShimCloudActionConflict);
    InStep("another device saves as the batch starts"); Put(@"save.yc", B); steam.beforeUpload = ^{ [steam put:@"save.yc" :C]; }; CHECK(!Run(0)); CHECK([steam.files[@"save.yc"] isEqual:C]); steam.beforeUpload = nil;
    InStep("Steam loses the upload: tried again later"); Put(@"save.yc", B); steam.dropsUpload = YES; CHECK(!Run(0)); steam.dropsUpload = NO; CHECK(Plan() == ShimCloudActionUpload); CHECK(Run(0)); CHECK([steam.files[@"save.yc"] isEqual:B]);
    InStep("a damaged record counts as none"); [D(@"{") writeToFile:[gHome stringByAppendingPathComponent:@"Library/Application Support/SteamCloud/last-sync.json"] atomically:YES]; CHECK(Plan() == ShimCloudActionNone); Put(@"save.yc", B); CHECK(Plan() == ShimCloudActionConflict);

    InStep("the password is encrypted for the key Steam gives");
    for (NSNumber *bits in @[@1024, @2048]) {
        SecKeyRef mine = SecKeyCreateRandomKey((__bridge CFDictionaryRef)@{(id)kSecAttrKeyType: (id)kSecAttrKeyTypeRSA, (id)kSecAttrKeySizeInBits: bits}, NULL), pub = SecKeyCopyPublicKey(mine);
        const uint8_t *der = [CFBridgingRelease(SecKeyCopyExternalRepresentation(pub, NULL)) bytes];
        size_t length = bits.unsignedLongValue / 8, start = length == 128 ? 7 : 9;  // after the headers and the leading zero
        NSMutableString *modulus = [NSMutableString new];
        for (size_t i = 0; i < length; i++) [modulus appendFormat:@"%02X", der[start + i]];
        NSString *(^back)(NSString *) = ^(NSString *secret) {
            NSData *d = secret ? [[NSData alloc] initWithBase64EncodedString:secret options:0] : nil;
            NSData *plain = d ? CFBridgingRelease(SecKeyCreateDecryptedData(mine, kSecKeyAlgorithmRSAEncryptionPKCS1, (__bridge CFDataRef)d, NULL)) : nil;
            return plain ? [[NSString alloc] initWithData:plain encoding:NSUTF8StringEncoding] : nil;
        };
        CHECK([back(ShimSteamEncrypt(@"p&ss +/=w0rd", modulus, @"010001")) isEqual:@"p&ss +/=w0rd"]);
        CHECK([back(ShimSteamEncrypt(@"p\u00e4ss\U0001F600", modulus, @"10001")) isEqual:@"pss"]);
        CFRelease(mine); CFRelease(pub);
    }
    CHECK(ShimSteamEncrypt(@"x", @"", @"010001") == nil); CHECK(ShimSteamEncrypt(@"x", @"zz", @"010001") == nil);

    if (argc > 2 && !strcmp(argv[2], "--steam")) {
        gTest = "real Steam"; NSError *e;
        ShimSteamSignIn *s = [ShimSteamSignIn beginWithDeviceName:@"Test" error:&e];
        CHECK([s.link hasPrefix:@"https://s.team/q/"]); CHECK([s poll:&e] == nil); CHECK(e == nil);
        NSString *nobody = [@"zz" stringByAppendingString:[[NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""] substringToIndex:24]];
        CHECK([ShimSteamSignIn beginWithAccount:nobody password:@"made-up" deviceName:@"Test" error:&e] == nil);
        printf("a made-up password gets: %s (%ld)\n", e.localizedDescription.UTF8String, (long)e.code);
        CHECK([e.localizedDescription containsString:@"account name and password"]);
        ShimCloudConfig *c = [ShimCloudConfig configWith:@{@"app": @1, @"game": @"Test", @"folder": @"x", @"files": @[@"a"]}];
        CHECK([ShimSteamConnection connectWithAccount:@"nobody" token:@"not-a-token" config:c timeout:10 error:&e] == nil);
        printf("a made-up sign-in gets: %s (%ld)\n", e.localizedDescription.UTF8String, (long)e.code);
        CHECK([e.domain isEqual:@"ShimCloud"] && (e.code == ShimCloudErrorSignInAgain || e.code == 14));
    }
    printf("%d checks, %d failed\n", gChecks, gFailed);
    return gFailed != 0;
} }
