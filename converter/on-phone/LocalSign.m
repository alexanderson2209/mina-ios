// Apple's code signature, made on the phone: a list of page checksums (the code directory) and a CMS message in which
// the person's certificate vouches for that list. The layout is in Apple's open source cs_blobs.h; the CMS part is RFC 5652.
#import "LocalMachO.h"
#import <CommonCrypto/CommonDigest.h>

enum { kSuperBlob = 0xfade0cc0, kDirectory = 0xfade0c02, kRequirements = 0xfade0c01, kMessage = 0xfade0b01, kMessageSlot = 0x10000, kPageBits = 14 };

static NSData *SHA256(const void *bytes, size_t length) {
    NSMutableData *h = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes, (CC_LONG)length, h.mutableBytes);
    return h;
}

#pragma mark - Reading and writing ASN.1, the format of certificates and CMS messages

typedef struct { uint8_t tag; const uint8_t *start, *body, *bodyEnd, *end; } Item;

/// Reads the item at `at`. Apple's tools also write items without a length, closed by two zero bytes.
static BOOL Read(const uint8_t *at, const uint8_t *end, int depth, Item *out) {
    if (end - at < 2 || (at[0] & 0x1f) == 0x1f || depth > 24) return NO;
    *out = (Item){.tag = at[0], .start = at};
    uint8_t n = at[1];
    at += 2;
    if (n == 0x80) {
        if (!(out->tag & 0x20)) return NO;
        out->body = at;
        for (Item inner;; at = inner.end) {
            if (end - at < 2) return NO;
            if (!at[0] && !at[1]) break;
            if (!Read(at, end, depth + 1, &inner)) return NO;
        }
        out->bodyEnd = at;
        out->end = at + 2;
        return YES;
    }
    size_t length = n;
    if (n > 0x80) {
        n &= 0x7f;
        if (n > 4 || end - at < n) return NO;
        for (length = 0; n--; at++) length = length << 8 | *at;
    }
    if ((size_t)(end - at) < length) return NO;
    out->body = at;
    out->bodyEnd = out->end = at + length;
    return YES;
}
/// The items inside another one, at most `max`.
static int Inside(Item of, Item *items, int max) {
    int n = 0;
    for (const uint8_t *at = of.body; n < max && at < of.bodyEnd && Read(at, of.bodyEnd, 0, &items[n]); at = items[n++].end);
    return n;
}
static NSData *Whole(Item i) { return [NSData dataWithBytes:i.start length:i.end - i.start]; }
static BOOL Is(Item i, uint8_t tag, NSData *body) { return i.tag == tag && (size_t)(i.bodyEnd - i.body) == body.length && !memcmp(i.body, body.bytes, body.length); }

static NSData *Make(uint8_t tag, NSArray<NSData *> *parts) {
    size_t length = 0;
    for (NSData *p in parts) length += p.length;
    uint8_t head[6] = {tag}; int n = 1;
    if (length < 0x80) head[n++] = length;
    else {
        int bytes = length > 0xffffff ? 4 : length > 0xffff ? 3 : length > 0xff ? 2 : 1;
        head[n++] = 0x80 | bytes;
        while (bytes--) head[n++] = length >> 8 * bytes;
    }
    NSMutableData *d = [NSMutableData dataWithBytes:head length:n];
    for (NSData *p in parts) [d appendData:p];
    return d;
}
enum { kInteger = 0x02, kOctets = 0x04, kNull = 0x05, kObject = 0x06, kUTCTime = 0x17, kSequence = 0x30, kSet = 0x31, kChoice0 = 0xa0 };

/// The body of an object identifier, from numbers such as "2.5.4.11".
static NSData *Object(NSString *dotted) {
    NSArray<NSString *> *n = [dotted componentsSeparatedByString:@"."];
    NSMutableData *d = [NSMutableData new];
    for (NSUInteger i = 1; i < n.count; i++) {
        uint32_t v = (uint32_t)n[i].longLongValue + (i == 1 ? 40 * n[0].intValue : 0);
        for (int shift = 28; shift >= 0; shift -= 7) {
            uint8_t b = (v >> shift & 0x7f) | (shift ? 0x80 : 0);
            if (!shift || v >> shift) [d appendBytes:&b length:1];
        }
    }
    return d;
}
static NSData *MakeObject(NSString *dotted) { return Make(kObject, @[Object(dotted)]); }
static NSData *SHA256Name(void) { return Make(kSequence, @[MakeObject(@"2.16.840.1.101.3.4.2.1"), Make(kNull, @[])]); }

/// The parts of a certificate: serial number, issuer, dates, subject. NO if it isn't one.
static BOOL Certificate(NSData *der, Item fields[4]) {
    Item whole, outer[3], in[8];
    const uint8_t *b = der.bytes;
    if (!Read(b, b + der.length, 0, &whole) || whole.tag != kSequence || Inside(whole, outer, 3) != 3 || outer[0].tag != kSequence) return NO;
    int n = Inside(outer[0], in, 8), at = n && in[0].tag == kChoice0;  // the version is optional
    if (n < at + 6 || in[at].tag != kInteger || in[at + 2].tag != kSequence || in[at + 3].tag != kSequence || in[at + 4].tag != kSequence) return NO;
    fields[0] = in[at];
    for (int i = 1; i < 4; i++) fields[i] = in[at + 1 + i];
    return YES;
}
/// One part of a name in a certificate, such as the team ("2.5.4.11").
static NSString *NamePart(Item name, NSString *kind) {
    Item sets[16], one, pair[2];
    for (int i = 0, n = Inside(name, sets, 16); i < n; i++)
        if (Inside(sets[i], &one, 1) == 1 && Inside(one, pair, 2) == 2 && Is(pair[0], kObject, Object(kind)))
            return [[NSString alloc] initWithBytes:pair[1].body length:pair[1].bodyEnd - pair[1].body encoding:NSUTF8StringEncoding];
    return nil;
}
static NSDate *Time(Item i) {
    NSString *s = [[NSString alloc] initWithBytes:i.body length:i.bodyEnd - i.body encoding:NSASCIIStringEncoding];
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    f.dateFormat = i.tag == kUTCTime ? @"yyMMddHHmmss'Z'" : @"yyyyMMddHHmmss'Z'";
    return [f dateFromString:s ?: @""];
}

#pragma mark - The certificate

@implementation LocalIdentity { id _key; }

+ (instancetype)identityWithP12:(NSData *)p12 password:(NSString *)password error:(NSError **)error {
    if (!p12.length) return Fail(error, LocalConvertBadCertificate, @"This file is empty.");  // the import below would crash
    NSMutableDictionary *options = [@{(id)kSecImportExportPassphrase: password ?: @""} mutableCopy];
    // iOS never puts it in the Keychain by itself; a Mac would.
    if (@available(iOS 18, macOS 15, *)) options[(id)kSecImportToMemoryOnly] = @YES;
#if TARGET_OS_OSX
    else return Fail(error, LocalConvertBadCertificate, @"Needs macOS 15.");
#endif
    CFArrayRef list = NULL;
    OSStatus status = SecPKCS12Import((__bridge CFDataRef)p12, (__bridge CFDictionaryRef)options, &list);
    NSArray<NSDictionary *> *found = CFBridgingRelease(list);
    if (status == errSecAuthFailed || status == errSecPkcs12VerifyFailure) return Fail(error, LocalConvertWrongPassword, @"The password doesn't open this certificate file.");
    if (status) return Fail(error, LocalConvertBadCertificate, @"This file can't be opened as a certificate (%d).", (int)status);
    for (NSDictionary *entry in found) {
        SecIdentityRef identity = (__bridge SecIdentityRef)entry[(id)kSecImportItemIdentity];
        SecCertificateRef certificate = NULL; SecKeyRef key = NULL;
        if (!identity || SecIdentityCopyCertificate(identity, &certificate)) continue;
        LocalIdentity *i = [self new];
        i->_certificate = CFBridgingRelease(SecCertificateCopyData(certificate));
        CFRelease(certificate);
        if (SecIdentityCopyPrivateKey(identity, &key)) continue;
        i->_key = CFBridgingRelease(key);
        Item fields[4], dates[2];
        if (!Certificate(i->_certificate, fields) || Inside(fields[2], dates, 2) != 2) continue;
        i->_team = NamePart(fields[3], @"2.5.4.11");
        i->_name = NamePart(fields[3], @"2.5.4.3");
        i->_expires = Time(dates[1]);
        i->_issuers = @[];
        if (!i->_team.length || !i->_expires) continue;
        if (i->_expires.timeIntervalSinceNow < 0) return Fail(error, LocalConvertBadCertificate, @"This certificate has expired.");
        return i;
    }
    return Fail(error, LocalConvertBadCertificate, @"There is no signing certificate with its private key in this file.");
}

/// The certificates in the signature of a program file.
NSArray<NSData *> *SignedBy(NSData *program) {
    NSData *file = Arm64Part(program);
    NSMutableArray *result = [NSMutableArray new];
    for (NSData *c in file ? Commands(file) : nil) {
        if (Kind(c) != LC_CODE_SIGNATURE) continue;
        const struct linkedit_data_command *l = c.bytes;
        if ((uint64_t)l->dataoff + l->datasize > file.length || l->datasize < 12) return nil;
        const uint8_t *b = (const uint8_t *)file.bytes + l->dataoff;
        uint32_t size = l->datasize, count = OSReadBigInt32(b, 8);
        if (OSReadBigInt32(b, 0) != kSuperBlob || count > (size - 12) / 8) return nil;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t at = OSReadBigInt32(b, 16 + 8 * i);
            if (OSReadBigInt32(b, 12 + 8 * i) != kMessageSlot || at > size - 8) continue;
            uint32_t length = OSReadBigInt32(b, at + 4);
            if (length < 8 || length > size - at) return nil;
            Item message, two[2], data, parts[8], certificate;
            if (!Read(b + at + 8, b + at + length, 0, &message) || Inside(message, two, 2) != 2 || Inside(two[1], &data, 1) != 1) return nil;
            for (int p = 0, n = Inside(data, parts, 8); p < n; p++)
                if (parts[p].tag == kChoice0)
                    for (const uint8_t *next = parts[p].body; next < parts[p].bodyEnd && Read(next, parts[p].bodyEnd, 0, &certificate); next = certificate.end)
                        [result addObject:Whole(certificate)];
        }
    }
    return result;
}

- (BOOL)matchesProgram:(NSData *)app error:(NSError **)error {
    NSMutableArray<NSData *> *all = [SignedBy(app) mutableCopy];
    if (![all containsObject:_certificate]) { Fail(error, LocalConvertOtherCertificate, @"This app is signed with a different certificate. Use the one it was installed with."); return NO; }
    [all removeObject:_certificate];
    _issuers = all;
    return YES;
}

/// The CMS message that vouches for a code directory. The four signed attributes are the ones codesign writes.
- (NSData *)messageFor:(NSData *)directory error:(NSError **)error {
    Item fields[4];
    if (!Certificate(_certificate, fields)) return Fail(error, LocalConvertBadCertificate, @"The certificate can't be read.");
    NSData *hash = SHA256(directory.bytes, directory.length);
    NSData *list = [NSPropertyListSerialization dataWithPropertyList:@{@"cdhashes": @[[hash subdataWithRange:NSMakeRange(0, 20)]]}
                                                              format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    f.dateFormat = @"yyMMddHHmmss'Z'";
    NSData *(^attribute)(NSString *, NSData *) = ^(NSString *name, NSData *value) { return Make(kSequence, @[MakeObject(name), Make(kSet, @[value])]); };
    NSArray<NSData *> *attributes = [@[
        attribute(@"1.2.840.113549.1.9.3", MakeObject(@"1.2.840.113549.1.7.1")),
        attribute(@"1.2.840.113549.1.9.5", Make(kUTCTime, @[[[f stringFromDate:NSDate.date] dataUsingEncoding:NSASCIIStringEncoding]])),
        attribute(@"1.2.840.113549.1.9.4", Make(kOctets, @[hash])),
        attribute(@"1.2.840.113635.100.9.2", Make(kSequence, @[MakeObject(@"2.16.840.1.101.3.4.2.1"), Make(kOctets, @[hash])])),
        attribute(@"1.2.840.113635.100.9.1", Make(kOctets, @[list])),
    ] sortedArrayUsingComparator:^NSComparisonResult(NSData *a, NSData *b) {  // the format wants a set in this order
        int d = memcmp(a.bytes, b.bytes, MIN(a.length, b.length));
        return d < 0 ? NSOrderedAscending : d > 0 ? NSOrderedDescending : NSOrderedSame;
    }];

    SecKeyRef key = (__bridge SecKeyRef)_key;
    BOOL rsa = [((NSDictionary *)CFBridgingRelease(SecKeyCopyAttributes(key)))[(id)kSecAttrKeyType] isEqual:(id)kSecAttrKeyTypeRSA];
    CFErrorRef failed = NULL;
    NSData *signature = CFBridgingRelease(SecKeyCreateSignature(key, rsa ? kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256 : kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                                                (__bridge CFDataRef)Make(kSet, attributes), &failed));
    if (!signature) return Fail(error, LocalConvertBadCertificate, @"The certificate's key can't sign: %@", [CFBridgingRelease(failed) localizedDescription]);
    uint8_t one = 1;
    NSData *version = Make(kInteger, @[[NSData dataWithBytes:&one length:1]]);
    NSData *algorithm = rsa ? Make(kSequence, @[MakeObject(@"1.2.840.113549.1.1.11"), Make(kNull, @[])]) : Make(kSequence, @[MakeObject(@"1.2.840.10045.4.3.2")]);
    NSData *signer = Make(kSequence, @[version, Make(kSequence, @[Whole(fields[1]), Whole(fields[0])]), SHA256Name(), Make(kChoice0, attributes), algorithm, Make(kOctets, @[signature])]);
    NSData *data = Make(kSequence, @[version, Make(kSet, @[SHA256Name()]), Make(kSequence, @[MakeObject(@"1.2.840.113549.1.7.1")]),
                                     Make(kChoice0, [@[_certificate] arrayByAddingObjectsFromArray:_issuers]), Make(kSet, @[signer])]);
    return Make(kSequence, @[MakeObject(@"1.2.840.113549.1.7.2"), Make(kChoice0, @[data])]);
}
@end

#pragma mark - The signature

static void Append32(NSMutableData *d, uint32_t v) { v = CFSwapInt32HostToBig(v); [d appendBytes:&v length:4]; }
static void Append64(NSMutableData *d, uint64_t v) { v = CFSwapInt64HostToBig(v); [d appendBytes:&v length:8]; }

static NSData *Directory(NSData *file, uint64_t codeSize, NSString *identifier, NSString *team, NSData *requirements) {
    enum { kHead = 88, kSpecial = 2, kHash = CC_SHA256_DIGEST_LENGTH };
    NSData *name = [NSData dataWithBytes:identifier.UTF8String length:strlen(identifier.UTF8String) + 1];
    NSData *teamName = team ? [NSData dataWithBytes:team.UTF8String length:strlen(team.UTF8String) + 1] : [NSData data];
    uint32_t pages = (uint32_t)((codeSize + (1 << kPageBits) - 1) >> kPageBits), hashes = (uint32_t)(kHead + name.length + teamName.length + kSpecial * kHash);
    NSMutableData *d = [NSMutableData new];
    Append32(d, kDirectory); Append32(d, hashes + pages * kHash); Append32(d, 0x20400);
    Append32(d, team ? 0 : 2);  // 2: signed by nobody
    Append32(d, hashes); Append32(d, kHead); Append32(d, kSpecial); Append32(d, pages); Append32(d, (uint32_t)codeSize);
    [d appendBytes:(uint8_t[]){kHash, 2, 0, kPageBits} length:4];  // 2: SHA-256
    Append32(d, 0); Append32(d, 0); Append32(d, team ? (uint32_t)(kHead + name.length) : 0); Append32(d, 0); Append64(d, 0);
    uint64_t codeStart = 0, codeLength = 0;
    for (NSMutableData *c in Commands(file)) if (Segment(c, SEG_TEXT)) { codeStart = Segment(c, SEG_TEXT)->fileoff; codeLength = Segment(c, SEG_TEXT)->filesize; }
    Append64(d, codeStart); Append64(d, codeLength); Append64(d, 0);
    [d appendData:name]; [d appendData:teamName];
    [d appendData:SHA256(requirements.bytes, requirements.length)];
    [d increaseLengthBy:kHash];  // no Info.plist in it
    for (uint64_t at = 0; at < codeSize; at += 1 << kPageBits) [d appendData:SHA256((const char *)file.bytes + at, MIN(1 << kPageBits, codeSize - at))];
    return d;
}

NSData *LocalSign(NSData *converted, NSString *identifier, LocalIdentity *identity, NSError **error) {
    NSMutableData *file = [converted mutableCopy];
    file.length = (file.length + 15) / 16 * 16;
    uint64_t codeSize = file.length;
    NSMutableArray<NSMutableData *> *all = Commands(file);
    struct segment_command_64 *names = NULL;
    for (NSMutableData *c in all) {
        if (Kind(c) == LC_CODE_SIGNATURE) return Fail(error, LocalConvertBadFile, @"The file is already signed.");
        names = Segment(c, SEG_LINKEDIT) ?: names;
    }
    if (!names || codeSize > UINT32_MAX / 2 || names->fileoff > converted.length || names->fileoff + names->filesize != converted.length) return Fail(error, LocalConvertBadFile, @"The file has an unknown layout.");

    // The room for the signature is part of what gets signed, so it has to be known first.
    NSUInteger certificates = identity.certificate.length;
    for (NSData *c in identity.issuers) certificates += c.length;
    uint32_t room = (uint32_t)((codeSize >> kPageBits) + 8) * CC_SHA256_DIGEST_LENGTH + 4096 + (uint32_t)(identifier.length * 4 + certificates);
    room = (room + 15) / 16 * 16;
    struct linkedit_data_command where = {LC_CODE_SIGNATURE, sizeof where, (uint32_t)codeSize, room};
    names->filesize = codeSize + room - names->fileoff;
    names->vmsize = MAX(names->vmsize, (names->filesize + 0x3fff) / 0x4000 * 0x4000);
    [all addObject:[NSMutableData dataWithBytes:&where length:sizeof where]];
    if (!PutCommands(file, all)) return Fail(error, LocalConvertBadFile, @"The file has no room for a signature.");

    NSMutableData *requirements = [NSMutableData new];
    Append32(requirements, kRequirements); Append32(requirements, 12); Append32(requirements, 0);
    NSData *directory = Directory(file, codeSize, identifier, identity.team, requirements);
    NSData *message = identity ? [identity messageFor:directory error:error] : [NSData data];
    if (!message) return nil;
    NSMutableData *wrapped = [NSMutableData new], *signature = [NSMutableData new];
    Append32(wrapped, kMessage); Append32(wrapped, (uint32_t)message.length + 8); [wrapped appendData:message];
    uint32_t at = 12 + 3 * 8;
    Append32(signature, kSuperBlob); Append32(signature, (uint32_t)(at + directory.length + requirements.length + wrapped.length)); Append32(signature, 3);
    Append32(signature, 0); Append32(signature, at); at += directory.length;
    Append32(signature, 2); Append32(signature, at); at += requirements.length;
    Append32(signature, kMessageSlot); Append32(signature, at);
    [signature appendData:directory]; [signature appendData:requirements]; [signature appendData:wrapped];
    if (signature.length > room) return Fail(error, LocalConvertBadFile, @"The signature is larger than expected.");
    signature.length = room;
    [file appendData:signature];
    return file;
}
