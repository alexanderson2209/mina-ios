// What LocalConvert.m and LocalSign.m share for taking a program file apart.
#import "LocalConvert.h"
#import <mach-o/loader.h>

id Fail(NSError **error, LocalConvertError code, NSString *format, ...) NS_FORMAT_FUNCTION(3, 4);
/// The arm64 part of a file for several kinds of Mac, or the file itself if it only has that.
NSData *Arm64Part(NSData *file);
/// The load commands as separate pieces that can be changed and put back. nil if they don't add up.
NSMutableArray<NSMutableData *> *Commands(NSData *file);
/// Puts the commands back at the start of the file. NO if they no longer fit in front of the code.
BOOL PutCommands(NSMutableData *file, NSArray<NSData *> *all);
uint32_t Kind(NSData *command);
struct segment_command_64 *Segment(NSMutableData *command, const char *name);
/// The certificates in the signature of a program file (LocalSign.m).
NSArray<NSData *> *SignedBy(NSData *program);
