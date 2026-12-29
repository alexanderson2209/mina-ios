// Steam Cloud saves for a converted game. AppKit_SteamCloudCore.m is Foundation only, so it also builds and
// is tested on a Mac (tools/test_steam_cloud.sh). AppKit_SteamCloud.m is the part the player sees.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One file as one side has it. `sha1` is lower-case hex, `timestamp` is seconds since 1970.
@interface ShimCloudFile : NSObject
@property (nonatomic, copy) NSString *name, *sha1;
@property (nonatomic) uint64_t size, timestamp;
@end

/// What the sync needs from Steam. ShimSteamConnection is the real one; the tests use a made-up one.
@protocol ShimCloudServer <NSObject>
@property (nonatomic, readonly) uint64_t steamID;
/// Every file the account has for the game. `change` counts up whenever any of them changes.
- (nullable NSArray<ShimCloudFile *> *)listFiles:(uint64_t *)change error:(NSError **)error;
- (nullable NSData *)download:(ShimCloudFile *)file error:(NSError **)error;
/// Sends the files as one batch, and gives up if something else changed the cloud since `change`.
- (BOOL)upload:(NSDictionary<NSString *, NSData *> *)files timestamps:(NSDictionary<NSString *, NSNumber *> *)timestamps
     expecting:(uint64_t)change error:(NSError **)error;
@end

typedef NS_ENUM(NSInteger, ShimCloudAction) {
    ShimCloudActionNone,
    ShimCloudActionDownload,     // only Steam Cloud changed
    ShimCloudActionUpload,       // only this device changed
    ShimCloudActionFirstUpload,  // Steam Cloud has no save: the player says yes first
    ShimCloudActionConflict,     // both changed, or they differ and never synced: the player chooses
};

@interface ShimCloudPlan : NSObject
@property (nonatomic) ShimCloudAction action;
@property (nonatomic, copy) NSArray<ShimCloudFile *> *local, *cloud;
@property (nonatomic) uint64_t change;
@end

/// Info.plist SHIMSteamCloud, from convert_app.py --steam-cloud.
@interface ShimCloudConfig : NSObject
@property (nonatomic) uint32_t app;
@property (nonatomic, copy) NSString *game;                // shown to the player, and in Steam's list of devices
@property (nonatomic, copy) NSString *folder;              // where the game keeps the files, from the home folder
@property (nonatomic, copy) NSArray<NSString *> *files;    // synced together; the first is the save itself
@property (nonatomic, copy) NSArray<NSString *> *ignored;  // the game's other cloud files, left alone
@property (nonatomic, copy) NSString *starts, *ends;       // how a complete file starts and ends
@property (nonatomic, copy, nullable) NSString *playtime;  // the save's own name for the seconds played, for the save history
- (BOOL)complete:(nullable NSData *)data;
+ (nullable instancetype)configWith:(nullable NSDictionary *)plist;
@end

/// Keeps the game's files and Steam Cloud in step. It never deletes a save on either side, and copies
/// whatever it replaces to `backups` first. Methods that take a server block: call them off the main thread.
@interface ShimCloudSync : NSObject
- (instancetype)initWithConfig:(ShimCloudConfig *)config home:(NSString *)home;
@property (nonatomic) NSTimeInterval settle;  // a file must stay the same this long before it is sent
@property (nonatomic, readonly) NSString *backups;
@property (nonatomic, readonly, nullable) NSDate *lastSync;
/// The files here differ from the last sync.
@property (nonatomic, readonly) BOOL changedHere;
- (nullable ShimCloudPlan *)planWith:(id<ShimCloudServer>)server error:(NSError **)error;
/// Stops a sync before it writes anything here. NO when it is already writing, which takes a moment.
- (BOOL)cancel;
@property (nonatomic, readonly) BOOL cancelled;
/// Does `action` (the plan's, or the player's choice for a conflict) and remembers the result.
- (BOOL)perform:(ShimCloudAction)action plan:(ShimCloudPlan *)plan server:(id<ShimCloudServer>)server error:(NSError **)error;
@end

enum { ShimCloudErrorSignInAgain = 100, ShimCloudErrorExpired = 101 };

/// A signed-in connection to Steam.
@interface ShimSteamConnection : NSObject <ShimCloudServer>
+ (nullable instancetype)connectWithAccount:(NSString *)account token:(NSString *)token config:(ShimCloudConfig *)config
                                    timeout:(NSTimeInterval)timeout error:(NSError **)error;
- (void)close;
@end

/// Signing in: the Steam app on another device scans a code, or with the account name and password and then an
/// approval or a code from Steam Guard. The Steam app won't approve a link opened on its own phone, so one phone
/// needs the second way. The password goes only to Steam, encrypted with the key Steam gives for it.
/// Methods block: call them off the main thread.
@interface ShimSteamSignIn : NSObject
+ (nullable instancetype)beginWithDeviceName:(NSString *)name error:(NSError **)error;
+ (nullable instancetype)beginWithAccount:(NSString *)account password:(NSString *)password deviceName:(NSString *)name error:(NSError **)error;
@property (atomic, readonly, copy, nullable) NSString *link;  // to show as a QR code; changes now and then
@property (nonatomic, readonly) BOOL approvesInApp, approvesByEmail, takesAppCode, takesEmailCode;
- (BOOL)sendCode:(NSString *)code error:(NSError **)error;
/// {"account", "token"} once approved. nil without an error: not yet. ShimCloudErrorExpired: start again.
- (nullable NSDictionary<NSString *, NSString *> *)poll:(NSError **)error;
@end

/// The password as Steam wants it: RSA with PKCS #1 padding, in base64. `modulus` and `exponent` are hex.
NSString *_Nullable ShimSteamEncrypt(NSString *password, NSString *modulus, NSString *exponent);

extern NSString *const ShimCloudRequestKey;  // marks our own requests for the network block (AppKit_NetworkBlock.m)

NS_ASSUME_NONNULL_END
