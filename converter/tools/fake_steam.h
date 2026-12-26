// A made-up Steam Cloud, for test_steam_cloud.m and test_cloud_screens.m.
#import "ShimCloud.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *Sha(NSData *d) {
    unsigned char h[20]; CC_SHA1(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *s = [NSMutableString new]; for (int i = 0; i < 20; i++) [s appendFormat:@"%02x", h[i]]; return s;
}

@interface FakeSteam : NSObject <ShimCloudServer>
@property (nonatomic) uint64_t steamID, change;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSData *> *files;
@property (nonatomic) BOOL offline, badDownload, dropsUpload;
@property (nonatomic, copy) void (^beforeUpload)(void), (^onList)(int n);
@property (nonatomic) int uploads, lists;
@end
@implementation FakeSteam
- (instancetype)init { if ((self = [super init])) { _steamID = 1; _files = [NSMutableDictionary new]; } return self; }
- (void)put:(NSString *)name :(NSData *)d { self.files[name] = d; self.change++; }
- (NSError *)no { return [NSError errorWithDomain:@"fake" code:1 userInfo:nil]; }
- (NSArray<ShimCloudFile *> *)listFiles:(uint64_t *)change error:(NSError **)error {
    if (self.onList) self.onList(++_lists);
    if (self.offline) { *error = self.no; return nil; }
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *n in self.files) { ShimCloudFile *f = [ShimCloudFile new]; f.name = n; f.sha1 = Sha(self.files[n]); f.size = self.files[n].length; f.timestamp = 1000; [out addObject:f]; }
    *change = self.change;
    return out;
}
- (NSData *)download:(ShimCloudFile *)file error:(NSError **)error {
    if (self.badDownload) { *error = self.no; return nil; }
    return self.files[file.name];
}
- (BOOL)upload:(NSDictionary *)files timestamps:(NSDictionary *)t expecting:(uint64_t)change error:(NSError **)error {
    if (self.beforeUpload) self.beforeUpload();
    if (self.change != change) { *error = self.no; return NO; }
    self.uploads++; self.change++;
    if (!self.dropsUpload) [self.files addEntriesFromDictionary:files];
    return YES;
}
@end
