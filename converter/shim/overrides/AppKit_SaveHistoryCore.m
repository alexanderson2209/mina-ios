// The rules of the save history, see ShimSaves.h. A copy is a folder named after the time of the save, in UTC, so the names
// sort by age whatever the time zone. It gets that name once it's complete, so an interrupted copy never shows up.
#import "ShimSaves.h"

static const NSTimeInterval kApart = 5 * 60;
static const NSUInteger kRecent = 10, kDays = 7;
static NSString *const kBeforeRestore = @" before restore";

@implementation ShimSaveCopy
@end

@implementation ShimSaveHistory {
    ShimCloudConfig *_config;
    NSString *_folder;
    NSDateFormatter *_names;
}
- (instancetype)initWithConfig:(ShimCloudConfig *)config home:(NSString *)home {
    if ((self = [super init])) {
        _config = config;
        _folder = [home stringByAppendingPathComponent:config.folder];
        _copies = [home stringByAppendingPathComponent:@"Documents/Save History"];
        _names = [NSDateFormatter new];
        _names.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _names.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        _names.dateFormat = @"yyyy-MM-dd HH.mm.ss'Z'";
    }
    return self;
}
static BOOL Fail(NSError **error, NSString *why) {
    if (error) *error = [NSError errorWithDomain:@"ShimSaves" code:1 userInfo:@{NSLocalizedDescriptionKey: why}];
    return NO;
}
static NSData *Read(NSString *folder, NSString *name) { return [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:name]]; }

// MARK: What is there

- (NSArray<NSNumber *> *)playedIn:(NSData *)save {
    NSString *text = _config.playtime ? [[NSString alloc] initWithData:save encoding:NSUTF8StringEncoding] : nil;
    if (!text) return @[];
    NSString *pattern = [NSString stringWithFormat:@"\\b%@: ([0-9.]+)", [NSRegularExpression escapedPatternForString:_config.playtime]];
    NSMutableArray *out = [NSMutableArray new];
    for (NSTextCheckingResult *r in [[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL] matchesInString:text options:0 range:NSMakeRange(0, text.length)])
        [out addObject:@([text substringWithRange:[r rangeAtIndex:1]].doubleValue)];
    return out;
}
/// Newest first, without a look at the contents. Folders with other names aren't ours and are left alone.
- (NSArray<ShimSaveCopy *> *)folders {
    NSMutableArray *out = [NSMutableArray new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:_copies error:NULL]) {
        ShimSaveCopy *c = [ShimSaveCopy new];
        c.beforeRestore = [name hasSuffix:kBeforeRestore];
        c.date = [_names dateFromString:c.beforeRestore ? [name substringToIndex:name.length - kBeforeRestore.length] : name];
        c.folder = [_copies stringByAppendingPathComponent:name];
        if (c.date) [out addObject:c];
    }
    [out sortUsingComparator:^(ShimSaveCopy *a, ShimSaveCopy *b) { return [b.date compare:a.date]; }];
    return out;
}
- (NSArray<ShimSaveCopy *> *)list {
    NSMutableArray *out = [NSMutableArray new];
    for (ShimSaveCopy *c in self.folders) {
        NSData *save = Read(c.folder, _config.files[0]);
        if (![_config complete:save]) continue;
        c.played = [self playedIn:save];
        [out addObject:c];
    }
    return out;
}
- (ShimSaveCopy *)copyOf:(NSData *)save {
    if (save) for (ShimSaveCopy *c in self.folders) if ([Read(c.folder, _config.files[0]) isEqual:save]) return c;
    return nil;
}
- (ShimSaveCopy *)current { return [self copyOf:Read(_folder, _config.files[0])]; }

// MARK: Making copies

/// The game may be writing at this moment, so what counts is a complete save that reads the same twice. nil without an error: no save.
- (NSDictionary<NSString *, NSData *> *)readSave:(NSDate **)date error:(NSError **)error {
    NSString *first = _config.files[0];
    for (int attempt = 0; attempt < 5; attempt++) {
        if (attempt) [NSThread sleepForTimeInterval:0.2];
        NSData *save = Read(_folder, first);
        if (!save && !attempt) return nil;
        if (![_config complete:save]) continue;
        *date = [NSFileManager.defaultManager attributesOfItemAtPath:[_folder stringByAppendingPathComponent:first] error:NULL].fileModificationDate;
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithObject:save forKey:first];
        BOOL whole = YES;
        for (NSString *name in _config.files) {
            NSData *data = Read(_folder, name);
            if ([_config complete:data]) out[name] = data;
            else if (data) whole = NO;
        }
        // The game's own backup may be damaged. It isn't worth losing the copy for.
        if (*date && [out[first] isEqual:save] && (whole || attempt == 4) && [Read(_folder, first) isEqual:save]) return out;
    }
    Fail(error, @"The save on this device looks unfinished.");
    return nil;
}
/// A folder is written and read back under another name before it gets its own.
- (BOOL)write:(NSDictionary<NSString *, NSData *> *)files to:(NSString *)folder error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *unfinished = [_copies stringByAppendingPathComponent:@".unfinished"];
    [fm removeItemAtPath:unfinished error:NULL];
    if (![fm createDirectoryAtPath:unfinished withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    for (NSString *name in files) {
        if (![files[name] writeToFile:[unfinished stringByAppendingPathComponent:name] options:NSDataWritingAtomic error:error]) return NO;
        if (![Read(unfinished, name) isEqual:files[name]]) return Fail(error, @"The copy couldn't be read back.");
    }
    return [fm moveItemAtPath:unfinished toPath:folder error:error];
}
/// A name nothing has yet: the time of the save, or the next free second.
- (NSString *)freeFolder:(NSDate **)date suffix:(NSString *)suffix {
    NSMutableSet *taken = [NSMutableSet new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:_copies error:NULL]) if (name.length >= 20) [taken addObject:[name substringToIndex:20]];
    while ([taken containsObject:[_names stringFromDate:*date]]) *date = [*date dateByAddingTimeInterval:1];
    return [_copies stringByAppendingPathComponent:[[_names stringFromDate:*date] stringByAppendingString:suffix]];
}
- (ShimSaveCopy *)keep:(BOOL)spaced error:(NSError **)error {
    if (error) *error = nil;
    ShimSaveCopy *last = self.folders.firstObject;
    if (spaced && last) {
        NSDate *saved = [NSFileManager.defaultManager attributesOfItemAtPath:[_folder stringByAppendingPathComponent:_config.files[0]] error:NULL].fileModificationDate;
        NSTimeInterval since = [saved timeIntervalSinceDate:last.date];
        if (!saved || (since >= 0 && since < kApart)) return nil;  // before the last copy: the clock was changed
    }
    NSDate *date;
    NSDictionary *files = [self readSave:&date error:error];
    if (!files || [self copyOf:files[_config.files[0]]]) return nil;
    ShimSaveCopy *copy = [ShimSaveCopy new];
    copy.folder = [self freeFolder:&date suffix:@""];
    copy.date = date;
    copy.played = [self playedIn:files[_config.files[0]]];
    if (![self write:files to:copy.folder error:error]) return nil;
    [self removeOldExcept:copy.folder];
    return copy;
}
- (void)removeOldExcept:(NSString *)made {
    // From old to new, a copy stays if the last one that stayed is five minutes older. So of many copies in a row, as when the
    // player leaves the app again and again, some always stay, whatever comes after them.
    NSMutableArray<ShimSaveCopy *> *apart = [NSMutableArray new];
    NSArray<ShimSaveCopy *> *all = self.folders;
    NSDate *stayed;
    for (ShimSaveCopy *c in all.reverseObjectEnumerator) {
        BOOL far = !stayed || [c.date timeIntervalSinceDate:stayed] >= kApart;
        if (!far && !c.beforeRestore && c != all.firstObject && ![c.folder isEqual:made]) continue;
        [apart insertObject:c atIndex:0];
        if (far) stayed = c.date;
    }
    NSMutableSet *keep = [NSMutableSet setWithObject:made], *days = [NSMutableSet new];
    [apart enumerateObjectsUsingBlock:^(ShimSaveCopy *c, NSUInteger i, BOOL *stop) {
        NSDate *day = [NSCalendar.currentCalendar startOfDayForDate:c.date];
        BOOL lastOfDay = ![days containsObject:day] && days.count < kDays;
        if (lastOfDay) [days addObject:day];
        if (i < kRecent || lastOfDay) [keep addObject:c.folder];
    }];
    for (ShimSaveCopy *c in all) if (![keep containsObject:c.folder]) [NSFileManager.defaultManager removeItemAtPath:c.folder error:NULL];
}

// MARK: Going back

/// The save in use has to be in the list afterwards, also when newer copies come. One that is damaged can't be, so it's put aside as it is.
- (BOOL)keepBeforeRestore:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableDictionary *files = [NSMutableDictionary new];
    for (NSString *name in _config.files) files[name] = Read(_folder, name);
    if (!files.count) return YES;
    NSData *save = files[_config.files[0]];
    ShimSaveCopy *copy = [self copyOf:save];
    if (copy.beforeRestore) return YES;
    if (copy) return [fm moveItemAtPath:copy.folder toPath:[copy.folder stringByAppendingString:kBeforeRestore] error:error];
    NSDate *date = [fm attributesOfItemAtPath:[_folder stringByAppendingPathComponent:_config.files[0]] error:NULL].fileModificationDate ?: NSDate.date;
    NSString *folder = [self freeFolder:&date suffix:[_config complete:save] ? kBeforeRestore : @" damaged"];
    return [self write:files to:folder error:error];
}
- (BOOL)restore:(ShimSaveCopy *)copy error:(NSError **)error {
    NSMutableDictionary<NSString *, NSData *> *files = [NSMutableDictionary new], *old = [NSMutableDictionary new];
    for (NSString *name in _config.files) {
        NSData *data = Read(copy.folder, name);
        if ([_config complete:data]) files[name] = data;
        old[name] = Read(_folder, name);
    }
    if (!files[_config.files[0]]) return Fail(error, @"This copy is damaged.");
    if (![self keepBeforeRestore:error]) return NO;
    if (![NSFileManager.defaultManager createDirectoryAtPath:_folder withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    for (NSString *name in _config.files.reverseObjectEnumerator) {  // the save itself last, as the game does it
        if (!files[name]) continue;
        NSString *path = [_folder stringByAppendingPathComponent:name];
        BOOL ok = [files[name] writeToFile:path options:NSDataWritingAtomic error:error];
        if (ok && ![Read(_folder, name) isEqual:files[name]]) ok = Fail(error, @"The save couldn't be read back.");
        if (ok) continue;
        for (NSString *n in old) [old[n] writeToFile:[_folder stringByAppendingPathComponent:n] options:NSDataWritingAtomic error:NULL];
        return NO;
    }
    return YES;
}
@end
