// Converting and signing a Mac game's program files on the phone. Plain Foundation and Security code, so the same
// source is tested on the Mac (tests/test_phone_convert.m).
#import <Foundation/Foundation.h>
#import <Security/Security.h>

extern NSErrorDomain const LocalConvertErrorDomain;
typedef NS_ENUM(NSInteger, LocalConvertError) {
    LocalConvertOtherVersion = 1,  // not the file the recipe was made for, e.g. after a game update
    LocalConvertBadFile,           // damaged, or built in a way this code doesn't know
    LocalConvertBadCertificate,    // can't be opened, or no use for signing
    LocalConvertWrongPassword,
    LocalConvertOtherCertificate,  // fine, but not the one this app is signed with
};

/// Makes one program file run on iOS, following its entry in the recipe that convert_app.py --recipe writes:
/// sha256 of the original, libraries (old name -> new name), patches, program (YES for the game itself).
/// The result has no signature.
NSData *LocalConvert(NSData *original, NSDictionary *recipe, NSError **error);

/// A signing certificate with its private key, from the .p12 file the person exports.
@interface LocalIdentity : NSObject
@property (nonatomic, readonly) NSData *certificate;            // DER
@property (nonatomic, readonly) NSString *team, *name;
@property (nonatomic, readonly) NSDate *expires;
@property (nonatomic, copy) NSArray<NSData *> *issuers;         // the certificates above it, which iOS wants to see too
+ (instancetype)identityWithP12:(NSData *)p12 password:(NSString *)password error:(NSError **)error;
/// Checks that `app`, this app's own program file, is signed with this certificate, and takes the issuers from there.
- (BOOL)matchesProgram:(NSData *)app error:(NSError **)error;
@end

/// Signs a converted file. A nil identity signs ad hoc, which iOS refuses; it is there for the tests.
NSData *LocalSign(NSData *file, NSString *identifier, LocalIdentity *identity, NSError **error);
