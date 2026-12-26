// Gets a downloaded game ready to start: converts its program files and signs them with the person's own certificate,
// which it asks for once. After that it only checks that nothing changed.
#import "LocalConvert.h"
#import "../shim/overrides/ShimScreen.h"

@interface LocalSetup : NSObject
/// `recipe` is what convert_app.py --recipe wrote, `mac` the folder with the game's Contents, `ready` where the finished
/// files go, `program` this app's own program file, `scheme` the URL scheme SideStore answers to.
- (instancetype)initWithRecipe:(NSDictionary *)recipe mac:(NSString *)mac ready:(NSString *)ready program:(NSData *)program scheme:(NSString *)scheme;
/// The finished files are there, and made from this recipe for the certificate this app is signed with now.
@property (nonatomic, readonly) BOOL upToDate;
/// Does what is needed, with questions on `screen`. NO when the game can't start; the screen then says why.
- (BOOL)prepareOn:(ShimCloudScreen *)screen;
@end
