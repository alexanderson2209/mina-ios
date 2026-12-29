// See ShimCloud.h. The connection and transfers are adapted from hades2-ios (MIT, (c) 2026 pythontyphon); the
// checks around an upload follow Tolkara's (MIT, github.com/tolkara/tolkara). Message and field numbers are
// Steam's, from the SteamDatabase/Protobufs definitions.
#import "ShimCloud.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <zlib.h>

NSString *const ShimCloudRequestKey = @"ShimSteamCloud";
static const uint32_t kProto = 0x80000000u, kProtocolVersion = 65580;
enum { kMulti = 1, kServiceResponse = 147, kServiceCall = 151, kLogonResponse = 751, kLogon = 5514, kHello = 9805 };
static const size_t kLargest = 32 << 20;  // no save or reply is anywhere near this

static NSError *Failure(NSInteger code, NSString *text) {
    return [NSError errorWithDomain:@"ShimCloud" code:code userInfo:@{NSLocalizedDescriptionKey: text}];
}
static BOOL Fail(NSError **error, NSInteger code, NSString *text) {
    if (error) *error = Failure(code, text);
    return NO;
}
static NSData *SHA1(NSData *data) {
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(data.bytes, (CC_LONG)data.length, digest);
    return [NSData dataWithBytes:digest length:sizeof digest];
}
static NSString *Hex(NSData *data) {
    NSMutableString *hex = [NSMutableString new];
    for (NSUInteger i = 0; i < data.length; i++) [hex appendFormat:@"%02x", ((const uint8_t *)data.bytes)[i]];
    return hex;
}

// MARK: The few protobuf pieces these messages need

@interface ShimPB : NSObject
@property (nonatomic, readonly) NSMutableData *data;
@end
@implementation ShimPB
- (instancetype)init { if ((self = [super init])) _data = [NSMutableData new]; return self; }
- (void)varint:(uint64_t)v {
    do {
        uint8_t b = (v & 0x7F) | (v > 0x7F ? 0x80 : 0);
        [_data appendBytes:&b length:1];
    } while (v >>= 7);
}
- (ShimPB *)number:(uint32_t)field :(uint64_t)value { [self varint:(uint64_t)field << 3]; [self varint:value]; return self; }
- (ShimPB *)fixed64:(uint32_t)field :(uint64_t)value {
    [self varint:(uint64_t)field << 3 | 1];
    uint64_t le = NSSwapHostLongLongToLittle(value);
    [_data appendBytes:&le length:8];
    return self;
}
- (ShimPB *)bytes:(uint32_t)field :(NSData *)value {
    [self varint:(uint64_t)field << 3 | 2];
    [self varint:value.length];
    [_data appendData:value];
    return self;
}
- (ShimPB *)text:(uint32_t)field :(NSString *)value { return [self bytes:field :[value dataUsingEncoding:NSUTF8StringEncoding]]; }
@end

typedef NSDictionary<NSNumber *, NSArray *> ShimMessage;  // field -> its values: NSNumber, or NSData for bytes

static BOOL ReadVarint(const uint8_t **p, const uint8_t *end, uint64_t *value) {
    *value = 0;
    for (int shift = 0; *p < end && shift < 64; shift += 7) {
        uint8_t b = *(*p)++;
        *value |= (uint64_t)(b & 0x7F) << shift;
        if (!(b & 0x80)) return YES;
    }
    return NO;
}
static ShimMessage *Parse(NSData *data) {
    NSMutableDictionary *out = [NSMutableDictionary new];
    const uint8_t *p = data.bytes, *end = p + data.length;
    uint64_t key, n;
    while (p < end && ReadVarint(&p, end, &key)) {
        id value = nil;
        if ((key & 7) == 0) { if (!ReadVarint(&p, end, &n)) break; value = @(n); }
        else if ((key & 7) == 1 && end - p >= 8) { memcpy(&n, p, 8); p += 8; value = @(NSSwapLittleLongLongToHost(n)); }
        else if ((key & 7) == 5 && end - p >= 4) { uint32_t v; memcpy(&v, p, 4); p += 4; value = @(NSSwapLittleIntToHost(v)); }
        else if ((key & 7) == 2) {
            if (!ReadVarint(&p, end, &n) || n > (uint64_t)(end - p)) break;
            value = [NSData dataWithBytes:p length:n];
            p += n;
        } else break;
        NSMutableArray *list = out[@(key >> 3)] ?: (out[@(key >> 3)] = [NSMutableArray new]);
        [list addObject:value];
    }
    return out;
}
static uint64_t Number(ShimMessage *m, uint32_t field, uint64_t fallback) {
    NSNumber *n = m[@(field)].firstObject;
    return [n isKindOfClass:NSNumber.class] ? n.unsignedLongLongValue : fallback;
}
static NSData *Bytes(ShimMessage *m, uint32_t field) {
    NSData *d = m[@(field)].firstObject;
    return [d isKindOfClass:NSData.class] ? d : nil;
}
static NSString *Text(ShimMessage *m, uint32_t field) {
    NSData *d = Bytes(m, field);
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
}

static NSData *Inflate(const void *bytes, size_t length, int windowBits, uint64_t size) {
    if (!size || size > kLargest) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:(NSUInteger)size];
    z_stream z = {.next_in = (Bytef *)bytes, .avail_in = (uInt)length, .next_out = out.mutableBytes, .avail_out = (uInt)size};
    if (inflateInit2(&z, windowBits) != Z_OK) return nil;
    int status = inflate(&z, Z_FINISH);
    inflateEnd(&z);
    return status == Z_STREAM_END && z.total_out == size ? out : nil;
}
/// Steam's own client may store a file as a zip with one entry.
static NSData *Unzip(NSData *zip, uint64_t size) {
    const uint8_t *p = zip.bytes;
    if (zip.length < 30 || memcmp(p, "PK\3\4", 4)) return nil;
    size_t start = 30 + (size_t)(p[26] | p[27] << 8) + (size_t)(p[28] | p[29] << 8);
    int method = p[8] | p[9] << 8;
    if (start > zip.length) return nil;
    if (method == 0) return zip.length - start >= size ? [zip subdataWithRange:NSMakeRange(start, (NSUInteger)size)] : nil;
    return method == 8 ? Inflate(p + start, zip.length - start, -MAX_WBITS, size) : nil;
}

// MARK: HTTPS

@interface ShimCloudHTTP : NSObject <NSURLSessionTaskDelegate>
@end
@implementation ShimCloudHTTP
// A redirect could carry the request, and what is in it, to a host Steam didn't name.
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r
        newRequest:(NSURLRequest *)n completionHandler:(void (^)(NSURLRequest *))done { done(nil); }
+ (NSURLSession *)session {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:[self new] delegateQueue:nil];
    });
    return session;
}
+ (NSMutableURLRequest *)request:(NSString *)address timeout:(NSTimeInterval)timeout {
    NSURL *url = [NSURL URLWithString:address];
    if (!url.host.length || !([url.scheme isEqual:@"https"] || [url.scheme isEqual:@"wss"])) return nil;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:timeout];
    [NSURLProtocol setProperty:@YES forKey:ShimCloudRequestKey inRequest:r];
    [r setValue:@"macos-on-ios" forHTTPHeaderField:@"User-Agent"];
    return r;
}
+ (NSData *)fetch:(NSURLRequest *)request response:(NSHTTPURLResponse **)response error:(NSError **)error {
    if (!request) { Fail(error, 10, @"Steam gave an address this app won't use."); return nil; }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSData *result;
    __block NSError *problem;
    __block NSHTTPURLResponse *answer;
    NSURLSessionTask *task = [self.session dataTaskWithRequest:request completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        result = d; problem = e; answer = (NSHTTPURLResponse *)r;
        dispatch_semaphore_signal(done);
    }];
    [task resume];
    // The request's own timeout restarts with every byte; this one doesn't.
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((request.timeoutInterval + 5) * NSEC_PER_SEC)))) {
        [task cancel];
        Fail(error, 11, @"Steam took too long to answer.");
        return nil;
    }
    if (problem) { if (error) *error = problem; return nil; }
    if (answer.statusCode < 200 || answer.statusCode >= 300 || result.length > kLargest) {
        Fail(error, 12, [NSString stringWithFormat:@"Steam answered HTTP %ld.", (long)answer.statusCode]);
        return nil;
    }
    if (response) *response = answer;
    return result ?: NSData.data;
}
/// A transfer to or from the address Steam handed out in `m`.
+ (NSData *)transfer:(ShimMessage *)m host:(uint32_t)host path:(uint32_t)path tls:(uint32_t)tls headers:(uint32_t)headers
              method:(NSString *)method body:(NSData *)body error:(NSError **)error {
    NSString *address = Number(m, tls, 1) ? [NSString stringWithFormat:@"https://%@%@", Text(m, host), Text(m, path)] : @"";
    NSMutableURLRequest *r = [self request:address timeout:30];
    r.HTTPMethod = method;
    r.HTTPBody = body;
    for (NSData *entry in m[@(headers)]) {
        ShimMessage *h = Parse(entry);
        if (Text(h, 1) && Text(h, 2)) [r setValue:Text(h, 2) forHTTPHeaderField:Text(h, 1)];
    }
    return [self fetch:r response:NULL error:error];
}
@end

// MARK: Signing in

NSString *ShimSteamEncrypt(NSString *password, NSString *modulus, NSString *exponent) {
    // The key as DER: a sequence of two integers.
    NSMutableData *parts = [NSMutableData new];
    void (^put)(NSMutableData *, uint8_t, NSData *) = ^(NSMutableData *to, uint8_t tag, NSData *d) {
        uint8_t head[4] = {tag, 0x82, (uint8_t)(d.length >> 8), (uint8_t)d.length};
        [to appendBytes:head length:4];
        [to appendData:d];
    };
    for (NSString *hex in @[modulus, exponent]) {
        NSString *even = hex.length % 2 ? [@"0" stringByAppendingString:hex] : hex;
        if (!even.length || even.length > 2048 || [even rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"].invertedSet].length) return nil;
        NSMutableData *n = [NSMutableData dataWithLength:1];  // a leading zero keeps the number positive
        for (NSUInteger i = 0; i < even.length; i += 2) {
            uint8_t b = (uint8_t)strtoul([even substringWithRange:NSMakeRange(i, 2)].UTF8String, NULL, 16);
            [n appendBytes:&b length:1];
        }
        while (n.length > 1 && !((uint8_t *)n.bytes)[0] && ((uint8_t *)n.bytes)[1] < 0x80) [n replaceBytesInRange:NSMakeRange(0, 1) withBytes:NULL length:0];
        put(parts, 0x02, n);
    }
    NSMutableData *der = [NSMutableData new];
    put(der, 0x30, parts);
    NSDictionary *kind = @{(id)kSecAttrKeyType: (id)kSecAttrKeyTypeRSA, (id)kSecAttrKeyClass: (id)kSecAttrKeyClassPublic};
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)der, (__bridge CFDictionaryRef)kind, NULL);
    if (!key) return nil;
    // Steam's own sign-in leaves out anything that isn't ASCII.
    NSData *plain = [password dataUsingEncoding:NSASCIIStringEncoding] ?: [[[password componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0, 128)].invertedSet] componentsJoinedByString:@""] dataUsingEncoding:NSASCIIStringEncoding];
    NSData *secret = CFBridgingRelease(SecKeyCreateEncryptedData(key, kSecKeyAlgorithmRSAEncryptionPKCS1, (__bridge CFDataRef)plain, NULL));
    CFRelease(key);
    return [secret base64EncodedStringWithOptions:0];
}

@implementation ShimSteamSignIn {
    uint64_t _client, _steamID;
    NSData *_request;
    NSString *_account;
    NSDictionary *_done;
}
+ (ShimMessage *)call:(NSString *)method get:(BOOL)get body:(ShimPB *)body error:(NSError **)error {
    NSString *address = [NSString stringWithFormat:@"https://api.steampowered.com/IAuthenticationService/%@/v1", method];
    NSString *value = [[body.data base64EncodedStringWithOptions:0] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
    NSString *form = [@"input_protobuf_encoded=" stringByAppendingString:value];
    NSMutableURLRequest *r = [ShimCloudHTTP request:get ? [NSString stringWithFormat:@"%@?%@", address, form] : address timeout:15];
    if (!get) {
        r.HTTPMethod = @"POST";
        r.HTTPBody = [form dataUsingEncoding:NSUTF8StringEncoding];
        [r setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    }
    NSHTTPURLResponse *response;
    NSData *reply = [ShimCloudHTTP fetch:r response:&response error:error];
    if (!reply) return nil;
    NSInteger result = [[response valueForHTTPHeaderField:@"x-eresult"] ?: @"1" integerValue];
    if (result == 1) return Parse(reply);
    NSString *text = [NSString stringWithFormat:@"Steam ended the sign-in (code %ld).", (long)result];
    if (result == 5 || result == 18) text = @"Steam doesn't know that account name and password. Use the account name you sign in with, not your email address or profile name.";
    if (result == 65 || result == 88 || result == 71) text = @"Steam didn't accept that code. Codes change every 30 seconds, so try the newest one.";
    if (result == 84 || result == 87) text = @"Steam has had too many sign-in attempts from here. Wait a while before trying again.";
    BOOL passing = result == 2 || result == 3 || result == 16 || result == 20;  // Steam is busy: asking again can work
    Fail(error, passing ? 15 : ShimCloudErrorExpired, text);
    return nil;
}
- (BOOL)takeLink:(NSString *)link {
    if (![link hasPrefix:@"https://s.team/q/"]) return NO;  // the only kind the Steam app approves
    _link = link;
    return YES;
}
+ (ShimPB *)device:(NSString *)name { return [[[ShimPB new] text:1 :name] number:2 :1]; }  // 1: a Steam client, which Steam Cloud needs
+ (instancetype)beginWithDeviceName:(NSString *)name error:(NSError **)error {
    ShimMessage *m = [self call:@"BeginAuthSessionViaQR" get:NO body:[[[[ShimPB new] text:1 :name] number:2 :1] bytes:3 :[self device:name].data] error:error];
    if (!m) return nil;
    ShimSteamSignIn *s = [self new];
    s->_client = Number(m, 1, 0);
    s->_request = Bytes(m, 3);
    if (!s->_client || !s->_request || ![s takeLink:Text(m, 2)]) { Fail(error, 13, @"Steam's sign-in answer made no sense."); return nil; }
    return s;
}
+ (instancetype)beginWithAccount:(NSString *)account password:(NSString *)password deviceName:(NSString *)name error:(NSError **)error {
    ShimMessage *key = [self call:@"GetPasswordRSAPublicKey" get:YES body:[[ShimPB new] text:1 :account] error:error];
    if (!key) return nil;
    NSString *secret = ShimSteamEncrypt(password, Text(key, 1) ?: @"", Text(key, 2) ?: @"");
    if (!secret) { Fail(error, 13, @"Steam's sign-in answer made no sense."); return nil; }
    ShimPB *ask = [[[[ShimPB new] text:1 :name] text:2 :account] text:3 :secret];
    ask = [[[[[[ask number:4 :Number(key, 3, 0)] number:5 :1] number:6 :1] number:7 :1] text:8 :@"Client"] bytes:9 :[self device:name].data];
    ShimMessage *m = [self call:@"BeginAuthSessionViaCredentials" get:NO body:ask error:error];
    if (!m) return nil;
    ShimSteamSignIn *s = [self new];
    s->_account = account;
    s->_client = Number(m, 1, 0);
    s->_request = Bytes(m, 2);
    s->_steamID = Number(m, 5, 0);
    for (NSData *entry in m[@4]) {
        if (![entry isKindOfClass:NSData.class]) continue;
        switch (Number(Parse(entry), 1, 0)) {
            case 2: s->_takesEmailCode = YES; break;
            case 3: s->_takesAppCode = YES; break;
            case 4: s->_approvesInApp = YES; break;
            case 5: s->_approvesByEmail = YES; break;
        }
    }
    if (!s->_client || !s->_request) { Fail(error, 13, @"Steam's sign-in answer made no sense."); return nil; }
    return s;
}
- (BOOL)sendCode:(NSString *)code error:(NSError **)error {
    ShimPB *body = [[[[ShimPB new] number:1 :_client] fixed64:2 :_steamID] text:3 :code];
    return [self.class call:@"UpdateAuthSessionWithSteamGuardCode" get:NO body:[body number:4 :_takesAppCode ? 3 : 2] error:error] != nil;
}
- (NSDictionary *)poll:(NSError **)error {
    @synchronized (self) {
        if (_done) return _done;
        ShimMessage *m = [self.class call:@"PollAuthSessionStatus" get:NO body:[[[ShimPB new] number:1 :_client] bytes:2 :_request] error:error];
        if (Text(m, 2)) [self takeLink:Text(m, 2)];
        _client = Number(m, 1, 0) ?: _client;
        NSString *token = Text(m, 3), *account = Text(m, 6).length ? Text(m, 6) : _account;
        if (token.length && account.length) _done = @{@"account": account, @"token": token};
        return _done;
    }
}
@end

// MARK: The connection

@implementation ShimCloudFile
@end

@interface ShimSteamConnection ()
@property (nonatomic, readwrite) uint64_t steamID;
@end
@implementation ShimSteamConnection {
    ShimCloudConfig *_config;
    NSURLSessionWebSocketTask *_socket;
    NSMutableArray<NSData *> *_pending;
    uint64_t _session, _job;
    NSTimeInterval _timeout;
}

+ (instancetype)connectWithAccount:(NSString *)account token:(NSString *)token config:(ShimCloudConfig *)config timeout:(NSTimeInterval)timeout error:(NSError **)error {
    NSURLRequest *r = [ShimCloudHTTP request:@"https://api.steampowered.com/ISteamDirectory/GetCMListForConnect/v1/?cellid=0&cmtype=websockets" timeout:timeout];
    NSData *body = [ShimCloudHTTP fetch:r response:NULL error:error];
    if (!body) return nil;
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
    NSError *last = Failure(1, @"Steam listed no servers.");
    int tries = 0;
    for (NSDictionary *server in [json valueForKeyPath:@"response.serverlist"]) {
        NSString *endpoint = server[@"endpoint"];
        // The sign-in goes to this server, so only Steam's own will do.
        if (![endpoint isKindOfClass:NSString.class] || ![[endpoint componentsSeparatedByString:@":"][0] hasSuffix:@".steamserver.net"]) continue;
        if (tries++ == 3) break;
        ShimSteamConnection *c = [self new];
        c->_config = config;
        c->_timeout = timeout;
        c->_pending = [NSMutableArray new];
        c->_job = arc4random();
        c.steamID = 76561197960265728ull;  // an individual account without its number yet, as SteamKit logs on
        c->_socket = [ShimCloudHTTP.session webSocketTaskWithRequest:[ShimCloudHTTP request:[NSString stringWithFormat:@"wss://%@/cmsocket/", endpoint] timeout:timeout]];
        c->_socket.maximumMessageSize = kLargest;
        [c->_socket resume];
        if ([c logOn:account token:token error:&last]) return c;
        [c close];
        if (last.code == ShimCloudErrorSignInAgain) break;  // the same answer everywhere
    }
    if (error) *error = last;
    return nil;
}
- (void)close { [_socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil]; }

static uint32_t Word(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }

- (BOOL)send:(uint32_t)type body:(ShimPB *)body method:(NSString *)method job:(uint64_t)job error:(NSError **)error {
    ShimPB *header = [[[ShimPB new] fixed64:1 :self.steamID] number:2 :_session];
    if (method) [[header fixed64:10 :job] text:12 :method];
    uint32_t start[2] = {NSSwapHostIntToLittle(type | kProto), NSSwapHostIntToLittle((uint32_t)header.data.length)};
    NSMutableData *frame = [NSMutableData dataWithBytes:start length:8];
    [frame appendData:header.data];
    [frame appendData:body.data];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError *problem;
    [_socket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithData:frame] completionHandler:^(NSError *e) { problem = e; dispatch_semaphore_signal(done); }];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(_timeout * NSEC_PER_SEC)))) return Fail(error, 11, @"Steam took too long to answer.");
    if (problem && error) *error = problem;
    return !problem;
}
/// Queues the messages in a frame. A Multi holds several, sometimes gzipped.
- (void)unpack:(NSData *)frame depth:(int)depth {
    const uint8_t *p = frame.bytes;
    if (frame.length < 8 || depth > 4 || !(Word(p) & kProto) || Word(p + 4) > frame.length - 8) return;
    if ((Word(p) & ~kProto) != kMulti) { [_pending addObject:frame]; return; }
    ShimMessage *multi = Parse([frame subdataWithRange:NSMakeRange(8 + Word(p + 4), frame.length - 8 - Word(p + 4))]);
    NSData *all = Bytes(multi, 2);
    if (Number(multi, 1, 0)) all = Inflate(all.bytes, all.length, 16 + MAX_WBITS, Number(multi, 1, 0));
    for (size_t i = 0; i + 4 <= all.length;) {
        uint32_t size = Word((const uint8_t *)all.bytes + i);
        if (size > all.length - i - 4) break;
        [self unpack:[all subdataWithRange:NSMakeRange(i + 4, size)] depth:depth + 1];
        i += 4 + size;
    }
}
- (ShimMessage *)waitFor:(uint32_t)type job:(uint64_t)job header:(ShimMessage **)header error:(NSError **)error {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:_timeout];
    while (deadline.timeIntervalSinceNow > 0) {
        for (NSData *frame in _pending.copy) {
            [_pending removeObjectIdenticalTo:frame];  // anything else is news this doesn't follow
            uint32_t length = Word((const uint8_t *)frame.bytes + 4);
            ShimMessage *h = Parse([frame subdataWithRange:NSMakeRange(8, length)]);
            if ((Word(frame.bytes) & ~kProto) != type || (job && Number(h, 11, 0) != job)) continue;
            *header = h;
            return Parse([frame subdataWithRange:NSMakeRange(8 + length, frame.length - 8 - length)]);
        }
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSURLSessionWebSocketMessage *message;
        __block NSError *problem;
        [_socket receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *m, NSError *e) { message = m; problem = e; dispatch_semaphore_signal(done); }];
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0, deadline.timeIntervalSinceNow) * NSEC_PER_SEC)))) break;
        if (problem) { if (error) *error = problem; return nil; }
        if (message.type == NSURLSessionWebSocketMessageTypeData) [self unpack:message.data depth:0];
    }
    Fail(error, 11, @"Steam took too long to answer.");
    return nil;
}
- (BOOL)logOn:(NSString *)account token:(NSString *)token error:(NSError **)error {
    if (![self send:kHello body:[[ShimPB new] number:1 :kProtocolVersion] method:nil job:0 error:error]) return NO;
    ShimPB *logon = [[[[[ShimPB new] number:1 :kProtocolVersion] text:6 :@"english"] number:7 :16] number:8 :1];
    [[[logon text:50 :account] text:96 :[_config.game stringByAppendingString:@" on iPhone"]] text:108 :token];
    if (![self send:kLogon body:logon method:nil job:0 error:error]) return NO;
    ShimMessage *header, *reply = [self waitFor:kLogonResponse job:0 header:&header error:error];
    if (!reply) return NO;
    uint64_t result = Number(reply, 1, 2);
    if (result != 1) {
        // Wrong or withdrawn sign-in, as opposed to Steam being busy: InvalidPassword, AccessDenied, Revoked, Expired.
        BOOL again = result == 5 || result == 15 || result == 26 || result == 27;
        return Fail(error, again ? ShimCloudErrorSignInAgain : 14, [NSString stringWithFormat:@"Steam refused the sign-in (code %llu).", result]);
    }
    self.steamID = Number(header, 1, self.steamID);
    _session = Number(header, 2, 0);
    return YES;
}
- (ShimMessage *)call:(NSString *)method body:(ShimPB *)body code:(uint64_t *)code error:(NSError **)error {
    uint64_t job = ++_job;
    if (![self send:kServiceCall body:body method:[NSString stringWithFormat:@"Cloud.%@#1", method] job:job error:error]) return nil;
    ShimMessage *header, *reply = [self waitFor:kServiceResponse job:job header:&header error:error];
    if (!reply) return nil;
    uint64_t result = Number(header, 13, 1);
    if (code) *code = result;
    if (result == 1) return reply;
    Fail(error, 15, [NSString stringWithFormat:@"Steam Cloud said no to %@ (code %llu).", method, result]);
    return nil;
}

- (NSArray<ShimCloudFile *> *)listFiles:(uint64_t *)change error:(NSError **)error {
    ShimMessage *m = [self call:@"GetAppFileChangelist" body:[[[ShimPB new] number:1 :_config.app] number:2 :0] code:NULL error:error];
    if (!m) return nil;
    if (Number(m, 3, 0)) { Fail(error, 16, @"Steam sent only part of its file list."); return nil; }
    *change = Number(m, 1, 0);
    NSMutableArray *files = [NSMutableArray new];
    for (NSData *entry in m[@2]) {
        ShimMessage *f = Parse(entry);
        if (Number(f, 5, 0)) continue;  // deleted, and only remembered
        NSString *folder = @"";
        if (f[@7]) {
            NSArray *folders = m[@4];
            uint64_t i = Number(f, 7, UINT64_MAX);
            folder = i < folders.count ? [[NSString alloc] initWithData:folders[(NSUInteger)i] encoding:NSUTF8StringEncoding] : nil;
        }
        ShimCloudFile *file = [ShimCloudFile new];
        file.sha1 = Hex(Bytes(f, 2));
        if (!folder || !Text(f, 1).length || file.sha1.length != 40) { Fail(error, 16, @"Steam's file list made no sense."); return nil; }
        file.name = [folder stringByAppendingString:Text(f, 1)];
        file.timestamp = Number(f, 3, 0);
        file.size = Number(f, 4, 0);
        [files addObject:file];
    }
    return files;
}
- (NSData *)download:(ShimCloudFile *)file error:(NSError **)error {
    ShimMessage *m = [self call:@"ClientFileDownload" body:[[[ShimPB new] number:1 :_config.app] text:2 :file.name] code:NULL error:error];
    if (!m) return nil;
    NSData *data = Number(m, 11, 0) ? nil : [ShimCloudHTTP transfer:m host:7 path:8 tls:9 headers:10 method:@"GET" body:nil error:error];
    uint64_t size = Number(m, 3, data.length);
    if (data && size != data.length) data = Unzip(data, size);
    if (![Hex(SHA1(data)) isEqual:file.sha1]) {
        if (error && !*error) Fail(error, 17, [NSString stringWithFormat:@"%@ didn't arrive whole.", file.name]);
        return nil;
    }
    return data;
}
- (BOOL)uploadOne:(NSString *)name data:(NSData *)data timestamp:(uint64_t)timestamp batch:(uint64_t)batch error:(NSError **)error {
    NSData *sha = SHA1(data);
    ShimPB *ask = [[[[[ShimPB new] number:1 :_config.app] number:2 :data.length] number:3 :data.length] bytes:4 :sha];
    [[[[[ask number:5 :timestamp] text:6 :name] number:7 :UINT32_MAX] number:10 :0] number:13 :batch];
    uint64_t code = 0;
    ShimMessage *m = [self call:@"ClientBeginFileUpload" body:ask code:&code error:error];
    if (!m) {
        if (code != 29) return NO;  // 29: Steam already has these exact bytes. The list is checked afterwards
        if (error) *error = nil;
        return YES;
    }
    if (Number(m, 1, 0)) return Fail(error, 18, @"Steam asked for an encrypted save, which this app can't send.");
    BOOL sent = YES;
    for (NSData *entry in m[@2]) {
        ShimMessage *block = Parse(entry);
        uint64_t offset = Number(block, 6, 0), length = Number(block, 7, data.length);
        if (offset > data.length || length > data.length - offset) { sent = Fail(error, 18, @"Steam asked for a part of the save that isn't there."); break; }
        NSData *part = Bytes(block, 8) ?: [data subdataWithRange:NSMakeRange((NSUInteger)offset, (NSUInteger)length)];
        sent = [ShimCloudHTTP transfer:block host:1 path:2 tls:3 headers:5 method:Number(block, 4, 4) == 3 ? @"POST" : @"PUT" body:part error:error] != nil;
        if (!sent) break;
    }
    ShimMessage *done = [self call:@"ClientCommitFileUpload" body:[[[[[ShimPB new] number:1 :sent] number:2 :_config.app] bytes:3 :sha] text:4 :name]
                              code:NULL error:sent ? error : NULL];
    if (!sent || !done) return NO;
    return Number(done, 1, 0) ? YES : Fail(error, 18, [NSString stringWithFormat:@"Steam didn't keep %@.", name]);
}
- (BOOL)upload:(NSDictionary<NSString *, NSData *> *)files timestamps:(NSDictionary<NSString *, NSNumber *> *)timestamps expecting:(uint64_t)change error:(NSError **)error {
    ShimPB *begin = [[[ShimPB new] number:1 :_config.app] text:2 :@"iPhone"];
    for (NSString *name in files) [begin text:3 :name];
    ShimMessage *m = [self call:@"BeginAppUploadBatch" body:begin code:NULL error:error];
    if (!m) return NO;
    uint64_t batch = Number(m, 1, 0);
    // Starting a batch counts as one change. More than that is another device saving at the same moment.
    BOOL ok = Number(m, 4, 0) <= change + 1 || Fail(error, 19, @"Steam Cloud changed while uploading.");
    for (NSString *name in files) ok = ok && [self uploadOne:name data:files[name] timestamp:timestamps[name].unsignedLongLongValue batch:batch error:error];
    ShimPB *end = [[[[ShimPB new] number:1 :_config.app] number:2 :batch] number:3 :ok ? 1 : 2];
    return [self call:@"CompleteAppUploadBatchBlocking" body:end code:NULL error:ok ? error : NULL] && ok;
}
@end

// MARK: What to do, and doing it

@implementation ShimCloudPlan
@end

@implementation ShimCloudConfig
+ (instancetype)configWith:(NSDictionary *)plist {
    ShimCloudConfig *c = [self new];
    c.app = [plist[@"app"] unsignedIntValue];
    c.game = plist[@"game"];
    c.folder = plist[@"folder"];
    c.files = plist[@"files"];
    c.ignored = plist[@"ignored"] ?: @[];
    c.starts = plist[@"starts"] ?: @"";
    c.ends = plist[@"ends"] ?: @"";
    c.playtime = plist[@"playtime"];
    return c.app && c.game && c.folder && c.files.count ? c : nil;
}
- (BOOL)complete:(NSData *)data {
    NSData *starts = [_starts dataUsingEncoding:NSUTF8StringEncoding], *ends = [_ends dataUsingEncoding:NSUTF8StringEncoding];
    return data.length && data.length >= starts.length + ends.length && [[data subdataWithRange:NSMakeRange(0, starts.length)] isEqual:starts]
        && [[data subdataWithRange:NSMakeRange(data.length - ends.length, ends.length)] isEqual:ends];
}
@end

static NSDictionary<NSString *, NSString *> *Hashes(NSArray<ShimCloudFile *> *files) {
    NSMutableDictionary *h = [NSMutableDictionary new];
    for (ShimCloudFile *f in files) h[f.name] = f.sha1;
    return h;
}

@implementation ShimCloudSync {
    ShimCloudConfig *_config;
    NSString *_folder, *_record;
    BOOL _writing;
}
- (BOOL)cancel { @synchronized (self) { if (!_writing) _cancelled = YES; return _cancelled; } }
- (instancetype)initWithConfig:(ShimCloudConfig *)config home:(NSString *)home {
    if ((self = [super init])) {
        _config = config;
        _folder = [home stringByAppendingPathComponent:config.folder];
        _record = [home stringByAppendingPathComponent:@"Library/Application Support/SteamCloud/last-sync.json"];
        _backups = [home stringByAppendingPathComponent:@"Documents/Cloud Save Backups"];
        _settle = 1.5;
    }
    return self;
}
- (NSString *)path:(NSString *)name { return [_folder stringByAppendingPathComponent:name]; }

- (NSArray<ShimCloudFile *> *)local {
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *name in _config.files) {
        NSData *data = [NSData dataWithContentsOfFile:[self path:name]];
        if (!data) continue;
        ShimCloudFile *f = [ShimCloudFile new];
        f.name = name;
        f.sha1 = Hex(SHA1(data));
        f.size = data.length;
        f.timestamp = (uint64_t)[NSFileManager.defaultManager attributesOfItemAtPath:[self path:name] error:NULL].fileModificationDate.timeIntervalSince1970;
        [out addObject:f];
    }
    return out;
}

// The last sync: which account, and what each side had right after it.
- (NSDictionary *)record {
    NSData *data = [NSData dataWithContentsOfFile:_record];
    NSDictionary *r = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    BOOL ok = [r isKindOfClass:NSDictionary.class] && [r[@"local"] isKindOfClass:NSDictionary.class] && [r[@"cloud"] isKindOfClass:NSDictionary.class];
    return ok ? r : nil;
}
- (BOOL)rememberLocal:(NSDictionary *)local cloud:(NSDictionary *)cloud server:(id<ShimCloudServer>)server error:(NSError **)error {
    NSDictionary *r = @{@"account": [@(server.steamID) stringValue], @"local": local, @"cloud": cloud, @"synced": @((uint64_t)NSDate.date.timeIntervalSince1970)};
    [NSFileManager.defaultManager createDirectoryAtPath:_record.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    return [[NSJSONSerialization dataWithJSONObject:r options:NSJSONWritingSortedKeys error:NULL] writeToFile:_record options:NSDataWritingAtomic error:error];
}
- (NSDate *)lastSync {
    NSNumber *synced = self.record[@"synced"];
    return synced ? [NSDate dateWithTimeIntervalSince1970:synced.doubleValue] : nil;
}
- (BOOL)changedHere { return ![Hashes(self.local) isEqual:self.record[@"local"] ?: @{}]; }

- (NSArray<ShimCloudFile *> *)cloudFiles:(id<ShimCloudServer>)server change:(uint64_t *)change error:(NSError **)error {
    NSArray<ShimCloudFile *> *all = [server listFiles:change error:error];
    if (!all) return nil;
    NSMutableArray *ours = [NSMutableArray new], *unknown = [NSMutableArray new];
    for (ShimCloudFile *f in all) {
        if ([_config.files containsObject:f.name]) [ours addObject:f];
        else if (![_config.ignored containsObject:f.name]) [unknown addObject:f.name];
    }
    // Files, but none this knows: the game's saves have other names than expected, so an upload would be wrong.
    if (!ours.count && unknown.count) { Fail(error, 20, [NSString stringWithFormat:@"Steam Cloud has files this app doesn't know: %@.", [unknown componentsJoinedByString:@", "]]); return nil; }
    if (ours.count && !Hashes(ours)[_config.files[0]]) { Fail(error, 20, @"Steam Cloud has only part of the save."); return nil; }
    return ours;
}

- (ShimCloudPlan *)planWith:(id<ShimCloudServer>)server error:(NSError **)error {
    ShimCloudPlan *plan = [ShimCloudPlan new];
    uint64_t change = 0;
    plan.cloud = [self cloudFiles:server change:&change error:error];
    if (!plan.cloud) return nil;
    plan.change = change;
    plan.local = self.local;
    if (plan.local.count && ![_config complete:[NSData dataWithContentsOfFile:[self path:_config.files[0]]]]) {
        Fail(error, 21, @"The save on this device looks unfinished, so nothing was synced.");
        return nil;
    }
    NSDictionary *here = Hashes(plan.local), *there = Hashes(plan.cloud), *record = self.record;
    if (![record[@"account"] isEqual:[@(server.steamID) stringValue]]) record = nil;  // another account's
    BOOL hereChanged = ![here isEqual:record[@"local"]], thereChanged = ![there isEqual:record[@"cloud"]];
    if ([here isEqual:there]) plan.action = ShimCloudActionNone;
    else if (!there.count) plan.action = ShimCloudActionFirstUpload;  // never a reason to remove the save here
    else if (!here.count) plan.action = ShimCloudActionDownload;
    else if (!record || (hereChanged && thereChanged)) plan.action = ShimCloudActionConflict;
    else plan.action = thereChanged ? ShimCloudActionDownload : hereChanged ? ShimCloudActionUpload : ShimCloudActionNone;
    return plan;
}

/// Copies files to a new folder in `backups` and reads them back.
- (BOOL)backUp:(NSDictionary<NSString *, NSData *> *)files from:(NSString *)side error:(NSError **)error {
    if (!files.count) return YES;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH.mm.ss";
    NSString *base = [_backups stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@", [f stringFromDate:NSDate.date], side]], *folder = base;
    for (int n = 2; [fm fileExistsAtPath:folder]; n++) folder = [base stringByAppendingFormat:@" %d", n];
    if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    for (NSString *name in files) {
        NSString *path = [folder stringByAppendingPathComponent:name];
        if (![files[name] writeToFile:path options:NSDataWritingAtomic error:error]) return NO;
        if (![[NSData dataWithContentsOfFile:path] isEqual:files[name]]) return Fail(error, 22, @"The backup couldn't be read back.");
    }
    return YES;
}
- (NSDictionary<NSString *, NSData *> *)read:(NSArray<ShimCloudFile *> *)files error:(NSError **)error {
    NSMutableDictionary *out = [NSMutableDictionary new];
    for (ShimCloudFile *f in files) {
        NSData *data = [NSData dataWithContentsOfFile:[self path:f.name]];
        if (![Hex(SHA1(data)) isEqual:f.sha1]) { Fail(error, 23, @"The save changed while syncing."); return nil; }
        out[f.name] = data;
    }
    return out;
}
- (NSDictionary<NSString *, NSData *> *)fetch:(NSArray<ShimCloudFile *> *)files from:(id<ShimCloudServer>)server error:(NSError **)error {
    NSMutableDictionary *out = [NSMutableDictionary new];
    for (ShimCloudFile *f in files) if (!(out[f.name] = [server download:f error:error])) return nil;
    return out;
}

- (BOOL)downloadPlan:(ShimCloudPlan *)plan server:(id<ShimCloudServer>)server error:(NSError **)error {
    // All of it arrives and is checked before anything here is touched.
    NSDictionary<NSString *, NSData *> *incoming = [self fetch:plan.cloud from:server error:error];
    if (!incoming) return NO;
    for (NSString *name in incoming) if (![_config complete:incoming[name]]) return Fail(error, 24, [NSString stringWithFormat:@"Steam Cloud's %@ looks damaged.", name]);
    NSDictionary<NSString *, NSData *> *old = [self read:plan.local error:error];
    if (!old || ![self backUp:old from:@"this device" error:error]) return NO;
    @synchronized (self) {
        if (_cancelled) return Fail(error, 27, @"Stopped.");
        _writing = YES;
    }
    [NSFileManager.defaultManager createDirectoryAtPath:_folder withIntermediateDirectories:YES attributes:nil error:NULL];
    for (ShimCloudFile *f in plan.cloud) {
        if (![incoming[f.name] writeToFile:[self path:f.name] options:NSDataWritingAtomic error:error]) {
            for (NSString *name in old) [old[name] writeToFile:[self path:name] options:NSDataWritingAtomic error:NULL];
            return NO;
        }
        [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSince1970:f.timestamp]} ofItemAtPath:[self path:f.name] error:NULL];
    }
    return [self rememberLocal:Hashes(self.local) cloud:Hashes(plan.cloud) server:server error:error];
}

- (BOOL)uploadPlan:(ShimCloudPlan *)plan server:(id<ShimCloudServer>)server error:(NSError **)error {
    [NSThread sleepForTimeInterval:_settle];  // a file the game is still writing fails the check in read:
    NSDictionary<NSString *, NSData *> *here = [self read:plan.local error:error];
    if (!here) return NO;
    NSDictionary *there = Hashes(plan.cloud);
    NSMutableDictionary *send = [NSMutableDictionary new], *stamps = [NSMutableDictionary new];
    for (ShimCloudFile *f in plan.local) {
        if (![_config complete:here[f.name]]) return Fail(error, 21, [NSString stringWithFormat:@"%@ on this device looks unfinished.", f.name]);
        if ([there[f.name] isEqual:f.sha1]) continue;
        send[f.name] = here[f.name];
        stamps[f.name] = @(f.timestamp);
    }
    NSMutableArray *replaced = [NSMutableArray new];
    for (ShimCloudFile *f in plan.cloud) if (send[f.name]) [replaced addObject:f];
    NSDictionary *old = [self fetch:replaced from:server error:error];
    if (!old || ![self backUp:old from:@"Steam Cloud" error:error]) return NO;
    uint64_t change = 0;
    NSArray *now = [self cloudFiles:server change:&change error:error];
    if (!now) return NO;
    if (change != plan.change || ![Hashes(now) isEqual:there]) return Fail(error, 19, @"Steam Cloud changed while syncing.");
    if (send.count && ![server upload:send timestamps:stamps expecting:change error:error]) return NO;
    // Only what Steam's own list shows counts as uploaded.
    NSArray *listed = [self cloudFiles:server change:&change error:error];
    if (!listed) return NO;
    NSDictionary *after = Hashes(listed);
    for (NSString *name in send) if (![after[name] isEqual:Hex(SHA1(send[name]))]) {
        return Fail(error, 25, @"Steam Cloud doesn't show the uploaded save.");
    }
    return [self rememberLocal:Hashes(plan.local) cloud:after server:server error:error];
}

- (BOOL)perform:(ShimCloudAction)action plan:(ShimCloudPlan *)plan server:(id<ShimCloudServer>)server error:(NSError **)error {
    if (action == ShimCloudActionDownload && plan.cloud.count) return [self downloadPlan:plan server:server error:error];
    if ((action == ShimCloudActionUpload || action == ShimCloudActionFirstUpload) && plan.local.count) return [self uploadPlan:plan server:server error:error];
    if (action == ShimCloudActionNone) return !plan.local.count || [self rememberLocal:Hashes(plan.local) cloud:Hashes(plan.cloud) server:server error:error];
    return Fail(error, 26, @"Nothing to sync.");
}
@end
