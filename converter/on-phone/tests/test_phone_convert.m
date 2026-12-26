// Runs LocalConvert.m on the Mac: test_phone_convert <Mac.app> <recipe.plist> <out folder>
#import "../LocalConvert.h"
#import <sys/resource.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *app = @(argv[1]), *out = @(argv[3]);
        for (NSDictionary *f in [NSDictionary dictionaryWithContentsOfFile:@(argv[2])][@"files"]) {
            NSError *e;
            NSData *original = [NSData dataWithContentsOfFile:[app stringByAppendingPathComponent:f[@"path"]]];
            if (!original.length) { printf("FAIL can't read %s in %s\n", [f[@"path"] UTF8String], argv[1]); return 1; }
            CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
            NSData *done = LocalConvert(original, f, &e);
            printf("%s %s: %lu -> %lu bytes in %.2f s %s\n", done ? "ok  " : "FAIL", [f[@"path"] lastPathComponent].UTF8String, original.length, done.length, CFAbsoluteTimeGetCurrent() - t, e.localizedDescription.UTF8String ?: "");
            [done writeToFile:[out stringByAppendingPathComponent:[f[@"path"] lastPathComponent]] atomically:YES];
            // A damaged or updated file must be refused, whatever the damage.
            NSMutableData *other = [original mutableCopy];
            ((char *)other.mutableBytes)[other.length / 2] ^= 1;
            e = nil;
            if (LocalConvert(other, f, &e) || e.code != LocalConvertOtherVersion) printf("FAIL a changed file was accepted\n");
            // With the checksum out of the way, broken files must give an error, not a crash.
            int refused = 0, tried = 0;
            for (NSUInteger cut = 0; cut < 200; cut++) {
                NSMutableData *bad = [[original subdataWithRange:NSMakeRange(0, cut < 100 ? cut * 97 : original.length - (cut - 99) * 4099)] mutableCopy];
                NSMutableDictionary *r = [f mutableCopy];
                unsigned char h[32]; extern unsigned char *CC_SHA256(const void *, uint32_t, unsigned char *); CC_SHA256(bad.bytes, (uint32_t)bad.length, h);
                NSMutableString *s = [NSMutableString new]; for (int i = 0; i < 32; i++) [s appendFormat:@"%02x", h[i]];
                r[@"sha256"] = s; tried++; refused += !LocalConvert(bad, r, NULL);
                if (cut >= 40 && cut < 100) cut += 9; else if (cut >= 110) cut += 29;  // hashing 17 MB each time adds up
            }
            printf("%s cut-off files refused: %d of %d\n", refused == tried ? "ok  " : "FAIL", refused, tried);
        }
    }
    return 0;
}
