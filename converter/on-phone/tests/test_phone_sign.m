// Checks LocalSign.m on the Mac; test_phone_sign.sh makes the certificates and runs this.
#import "../LocalSign.m"
#import <dlfcn.h>
static int failures;
static void Check(BOOL ok, NSString *what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String); failures += !ok; }
static NSData *File(NSString *p) { return [NSData dataWithContentsOfFile:p]; }

/// Damaged signatures: any answer is fine, a crash isn't.
static void Damage(int seed, NSData *ours, NSData *apples) {
    srandom(seed);
    int n = 0, read = 0;
    for (NSData *base in @[ours, apples]) {
        uint32_t at = 0; for (NSData *c in Commands(base)) if (Kind(c) == LC_CODE_SIGNATURE) at = ((const struct linkedit_data_command *)c.bytes)->dataoff;
        for (int i = 0; i < 5000; i++, n++) @autoreleasepool {
            NSMutableData *bad = [base mutableCopy]; uint8_t *b = bad.mutableBytes; Item f[4], d[2];
            for (int k = random() % 4; k >= 0; k--) b[i % 3 ? at + random() % MIN(6000, bad.length - at) : random() % 2048] = random();
            for (NSData *c in SignedBy(bad)) if (Certificate(c, f)) { read++; NamePart(f[3], @"2.5.4.11"); if (Inside(f[2], d, 2) == 2) Time(d[1]); }
        }
    }
    printf("%s %d damaged signatures read without a crash (%d certificates still readable)\n", read ? "ok  " : "FAIL", n, read);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *dir = @(argv[1]), *(^in)(NSString *) = ^(NSString *n) { return [dir stringByAppendingPathComponent:n]; };
        if (argc > 3) { Damage(atoi(argv[3]), File(in(@"small.dylib.rsa")), File(@(argv[2]))); return 0; }
        NSError *e;
        for (NSString *n in @[@"rsa.p12", @"rsa-old.p12", @"ec.p12", @"nokey.p12", @"expired.p12"]) Check(File(in(n)).length > 0, [n stringByAppendingString:@" was made for this test"]);
        NSArray *issuers = @[File(in(@"middle.der")), File(in(@"root.der"))];
        NSMutableDictionary<NSString *, LocalIdentity *> *people = [NSMutableDictionary new];
        for (NSString *n in @[@"rsa", @"rsa-old", @"ec"]) {
            LocalIdentity *i = people[n] = [LocalIdentity identityWithP12:File(in([n stringByAppendingString:@".p12"])) password:@"test" error:&e];
            Check([i.team isEqual:@"TEAM123456"] && [i.name hasPrefix:@"Made Up"] && i.expires.timeIntervalSinceNow > 86400, [NSString stringWithFormat:@"%@.p12 opens, with its team, name and date %@", n, e.localizedDescription ?: @""]);
            i.issuers = issuers;
        }
        NSInteger (^code)(NSData *, NSString *) = ^NSInteger(NSData *d, NSString *password) { NSError *x; return [LocalIdentity identityWithP12:d password:password error:&x] ? 0 : x.code; };
        Check(code(File(in(@"rsa.p12")), @"nope") == LocalConvertWrongPassword, @"wrong password is recognised");
        Check(code(File(in(@"rsa.p12")), nil) == LocalConvertWrongPassword, @"missing password is recognised");
        Check(code(File(in(@"nokey.p12")), @"test") == LocalConvertBadCertificate, @"a file without the private key is refused");
        Check(code(File(in(@"expired.p12")), @"test") == LocalConvertBadCertificate, @"an expired certificate is refused");
        Check(code([@"hello" dataUsingEncoding:NSUTF8StringEncoding], @"test") == LocalConvertBadCertificate && code([NSData data], @"") == LocalConvertBadCertificate && code(nil, @"") == LocalConvertBadCertificate, @"other files are refused, also empty ones");

        for (NSString *n in @[@"MinaTheHollower", @"libsteam_api.dylib", @"small.dylib"]) {
            NSData *plain = File(in(n));
            NSData *adhoc = LocalSign(plain, @"test.id", nil, &e);
            Check(adhoc && [adhoc writeToFile:in([n stringByAppendingString:@".adhoc"]) atomically:YES], [n stringByAppendingString:@" signed ad hoc"]);
            Check(!LocalSign(adhoc, @"test.id", nil, &e) && e.code == LocalConvertBadFile, @"  not signed twice");
            for (NSString *p in people) {
                CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
                NSData *signedFile = LocalSign(plain, @"test.id", people[p], &e);
                Check(signedFile && [signedFile writeToFile:in([NSString stringWithFormat:@"%@.%@", n, p]) atomically:YES], [NSString stringWithFormat:@"%@ signed with %@ in %.2f s %@", n, p, CFAbsoluteTimeGetCurrent() - t, signedFile ? @"" : e.localizedDescription]);
                LocalIdentity *again = [LocalIdentity identityWithP12:File(in([p stringByAppendingString:@".p12"])) password:@"test" error:&e];
                Check([again matchesProgram:signedFile error:&e] && [again.issuers isEqual:issuers], @"  its own certificate is recognised, with the ones above it");
                LocalIdentity *other = people[[p isEqual:@"ec"] ? @"rsa" : @"ec"];
                Check(![other matchesProgram:signedFile error:&e] && e.code == LocalConvertOtherCertificate && [other.issuers isEqual:issuers], @"  another certificate is refused");
            }
            Check(![people[@"ec"] matchesProgram:plain error:&e] && ![people[@"ec"] matchesProgram:adhoc error:&e], @"  no match with an unsigned file");
        }
        // Apple's own tool made this one.
        NSData *apple = File(@(argv[2]));
        NSArray *chain = SignedBy(apple);
        Item f[4];
        BOOL real = chain.count == 3; for (NSData *c in chain) real &= Certificate(c, f);
        Check(real, [NSString stringWithFormat:@"certificates read from a file signed by codesign (%lu)", chain.count]);
        Check(![people[@"rsa"] matchesProgram:apple error:&e] && e.code == LocalConvertOtherCertificate, @"  and a made-up one doesn't match it");

        // This Mac's kernel checks every page of what it loads.
        int (*answer)(void); void *h = dlopen(in(@"small.dylib.adhoc").UTF8String, RTLD_NOW);
        answer = h ? dlsym(h, "answer") : NULL;
        Check(answer && answer() == 42, [NSString stringWithFormat:@"the signed library runs on this Mac %s", h ? "" : dlerror()]);
        printf("%d failures\n", failures);
    }
    return failures != 0;
}
