// Dated copies of the save on this device, to go back to. AppKit_SaveHistoryCore.m has the rules. It is Foundation only, so
// it also builds and is tested on a Mac (tools/test_save_history.sh). AppKit_SaveHistory.m is the part the player sees.
#import "ShimCloud.h"

NS_ASSUME_NONNULL_BEGIN

@interface ShimSaveCopy : NSObject
@property (nonatomic, copy) NSString *folder;
@property (nonatomic) NSDate *date;           // when the game wrote the save
@property (nonatomic) BOOL beforeRestore;     // the save that was in use when the player went back to another one
@property (nonatomic, copy) NSArray<NSNumber *> *played;  // seconds, one for each slot in use
@end

/// Keeps the last 10 copies that are at least five minutes apart, and the last one of each of the last 7 days with a copy.
/// Works without Steam Cloud and never touches its backups. Not thread-safe: use it from one queue.
@interface ShimSaveHistory : NSObject
- (instancetype)initWithConfig:(ShimCloudConfig *)config home:(NSString *)home;
@property (nonatomic, readonly) NSString *copies;  // the folder
/// Newest first. Only copies that can be put back.
- (NSArray<ShimSaveCopy *> *)list;
/// The copy with the same contents as the save in use, if there is one.
- (nullable ShimSaveCopy *)current;
/// Copies the save if no copy has its contents, and removes copies that are no longer needed. With `spaced` only if the
/// save is at least five minutes newer than the last copy. nil without an error: nothing to do.
- (nullable ShimSaveCopy *)keep:(BOOL)spaced error:(NSError **)error;
/// Puts a copy in the save's place, after making sure that there's a copy of the save in use. Only while the game doesn't run.
- (BOOL)restore:(ShimSaveCopy *)copy error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
