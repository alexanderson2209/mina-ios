// See test_save_history.sh.
#import "ShimSaves.h"

static int gFailed, gChecks;
static const char *gTest;
#define CHECK(condition) do { gChecks++; if (!(condition)) { gFailed++; printf("FAILED %s:%d %s\n", gTest, __LINE__, #condition); } } while (0)

static NSString *gRoot, *gHome;
static NSData *D(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static NSData *Save(NSString *what) { return D([NSString stringWithFormat:@"[YCD %@};\n", what]); }
static ShimSaveHistory *History(void) {
    ShimCloudConfig *c = [ShimCloudConfig configWith:@{@"app": @1, @"game": @"Test", @"folder": @"Library/Saves", @"files": @[@"save.yc", @"save.bak.yc"], @"starts": @"[YCD", @"ends": @"};\n", @"playtime": @"fPlayTime"}];
    return [[ShimSaveHistory alloc] initWithConfig:c home:gHome];
}
static NSString *Path(NSString *n) { return [gHome stringByAppendingPathComponent:[@"Library/Saves/" stringByAppendingString:n]]; }
static NSData *Here(NSString *n) { return [NSData dataWithContentsOfFile:Path(n)]; }
static NSString *Text(NSData *d) { return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil; }
static NSString *Name(NSData *d) { NSString *t = Text(d); return t.length > 8 ? [t substringWithRange:NSMakeRange(5, t.length - 8)] : @"?"; }

// Times count in minutes from noon, 10 March 2026, on this Mac's clock.
static NSDate *At(double minutes) {
    NSDateComponents *c = [NSDateComponents new];
    c.year = 2026; c.month = 3; c.day = 10; c.hour = 12;
    return [[NSCalendar.currentCalendar dateFromComponents:c] dateByAddingTimeInterval:minutes * 60];
}
static const double kDay = 24 * 60;
/// The game writes a save, and the last one becomes its backup.
static void Play(double minutes, NSString *what) {
    NSData *last = Here(@"save.yc");
    if (last) [last writeToFile:Path(@"save.bak.yc") atomically:YES];
    [Save(what) writeToFile:Path(@"save.yc") atomically:YES];
    [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: At(minutes)} ofItemAtPath:Path(@"save.yc") error:NULL];
}
static BOOL Keep(BOOL spaced) {
    NSError *e;
    ShimSaveCopy *made = [History() keep:spaced error:&e];
    if (e) printf("  (%s: %s)\n", gTest, e.localizedDescription.UTF8String);
    return made != nil;
}
/// The saves in the list, oldest first.
static NSString *List(void) {
    NSMutableArray *out = [NSMutableArray new];
    for (ShimSaveCopy *c in History().list.reverseObjectEnumerator) [out addObject:Name([NSData dataWithContentsOfFile:[c.folder stringByAppendingPathComponent:@"save.yc"]])];
    return [out componentsJoinedByString:@" "];
}
static ShimSaveCopy *Find(NSString *what) {
    for (ShimSaveCopy *c in History().list) if ([[NSData dataWithContentsOfFile:[c.folder stringByAppendingPathComponent:@"save.yc"]] isEqual:Save(what)]) return c;
    return nil;
}
static BOOL Restore(NSString *what) { NSError *e; ShimSaveCopy *c = Find(what); return c && [History() restore:c error:&e]; }
static NSArray<NSString *> *Folders(void) { return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:History().copies error:NULL] sortedArrayUsingSelector:@selector(compare:)] ?: @[]; }
static void Fresh(const char *name) {
    static int n;
    gTest = name;
    gHome = [gRoot stringByAppendingFormat:@"/home%d", n++];
    [NSFileManager.defaultManager createDirectoryAtPath:Path(@"") withIntermediateDirectories:YES attributes:nil error:NULL];
}

int main(int argc, char **argv) { @autoreleasepool {
    gRoot = @(argv[1]);

    Fresh("no save yet"); CHECK(!Keep(NO)); CHECK(!Keep(YES)); CHECK(List().length == 0); CHECK(!History().current);
    Fresh("one copy for one save"); Play(0, @"A"); CHECK(Keep(NO)); CHECK(!Keep(NO)); CHECK([List() isEqual:@"A"]); CHECK([History().current.date isEqual:At(0)]);
    Fresh("both files are copied"); Play(0, @"A"); Play(1, @"B"); CHECK(Keep(NO)); CHECK([[NSData dataWithContentsOfFile:[Find(@"B").folder stringByAppendingPathComponent:@"save.bak.yc"]] isEqual:Save(@"A")]);

    Fresh("while playing: five minutes apart");
    for (int i = 0; i <= 20; i++) { Play(i, [NSString stringWithFormat:@"%d", i]); Keep(YES); }
    CHECK([List() isEqual:@"0 5 10 15 20"]);
    Fresh("leaving every minute doesn't push out older saves");
    for (int i = 0; i <= 120; i++) { Play(i, [NSString stringWithFormat:@"%d", i]); CHECK(Keep(NO)); }
    CHECK([List() isEqual:@"75 80 85 90 95 100 105 110 115 120"]);
    Fresh("the newest save always has a copy"); Play(0, @"A"); Keep(NO); Play(1, @"B"); CHECK(Keep(NO)); CHECK([List() isEqual:@"A B"]); Play(2, @"C"); CHECK(Keep(NO)); CHECK([List() isEqual:@"A C"]); Play(5, @"D"); CHECK(Keep(NO)); CHECK([List() isEqual:@"A D"]);

    Fresh("the last ten, and one for each day");
    for (int day = 0; day < 9; day++) for (int i = 0; i < 12; i++) { Play(day * kDay + i * 6, [NSString stringWithFormat:@"%d-%d", day, i]); CHECK(Keep(YES)); }
    CHECK([List() isEqual:@"2-11 3-11 4-11 5-11 6-11 7-11 8-2 8-3 8-4 8-5 8-6 8-7 8-8 8-9 8-10 8-11"]);
    Fresh("days without the game don't count"); for (int week = 0; week < 6; week++) { Play(week * 7 * kDay, [NSString stringWithFormat:@"%d", week]); Keep(NO); }
    CHECK([List() isEqual:@"0 1 2 3 4 5"]);

    Fresh("a new game doesn't push out the old one"); Play(0, @"LONG"); Keep(NO); Play(1, @"LONGER"); Play(1.5, @"NEW"); CHECK(Keep(NO)); CHECK([List() isEqual:@"LONG NEW"]);
    Fresh("the clock went back"); Play(60, @"A"); Keep(NO); Play(0, @"B"); CHECK(Keep(YES)); CHECK([List() isEqual:@"B A"]); Play(1, @"C"); CHECK(Keep(YES)); CHECK(Find(@"C") != nil); CHECK(Find(@"A") != nil);
    Fresh("two saves in the same second"); Play(0, @"A"); Keep(NO); Play(0, @"B"); CHECK(Keep(NO)); CHECK(Find(@"A") && Find(@"B"));

    Fresh("unfinished save: no copy"); [D(@"[YCD A") writeToFile:Path(@"save.yc") atomically:YES]; CHECK(!Keep(NO)); [NSData.data writeToFile:Path(@"save.yc") atomically:YES]; CHECK(!Keep(NO)); CHECK(Folders().count == 0);
    Fresh("damaged backup file: copied without it"); Play(0, @"A"); [D(@"[YCD") writeToFile:Path(@"save.bak.yc") atomically:YES]; CHECK(Keep(NO)); CHECK([[NSFileManager.defaultManager contentsOfDirectoryAtPath:Find(@"A").folder error:NULL] isEqual:@[@"save.yc"]]);
    Fresh("the game finishes writing meanwhile"); [D(@"[YCD A") writeToFile:Path(@"save.yc") atomically:YES];
    { NSString *p = Path(@"save.yc"); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), ^{ [Save(@"A") writeToFile:p atomically:NO]; }); } CHECK(Keep(NO)); CHECK([List() isEqual:@"A"]);
    Fresh("an interrupted copy doesn't count"); Play(0, @"A"); [NSFileManager.defaultManager createDirectoryAtPath:[History().copies stringByAppendingPathComponent:@".unfinished"] withIntermediateDirectories:YES attributes:nil error:NULL]; CHECK(List().length == 0); CHECK(Keep(NO)); CHECK(Folders().count == 1);
    Fresh("other folders are left alone"); { NSString *mine = [History().copies stringByAppendingPathComponent:@"my notes"]; [NSFileManager.defaultManager createDirectoryAtPath:mine withIntermediateDirectories:YES attributes:nil error:NULL];
        for (int i = 0; i < 40; i++) { Play(i * 6, [NSString stringWithFormat:@"%d", i]); Keep(YES); } CHECK([NSFileManager.defaultManager fileExistsAtPath:mine]); CHECK(History().list.count == 10); }

    Fresh("going back"); Play(0, @"A"); Keep(NO); Play(10, @"B"); Play(11, @"C"); Keep(NO);
    CHECK(Restore(@"A")); CHECK([Here(@"save.yc") isEqual:Save(@"A")]); CHECK([List() isEqual:@"A C"]); CHECK([History().current.folder isEqual:Find(@"A").folder]); CHECK(Find(@"C").beforeRestore); CHECK(!Find(@"A").beforeRestore); CHECK(!Keep(NO)); CHECK(!Keep(YES));
    CHECK(Restore(@"C")); CHECK([Here(@"save.yc") isEqual:Save(@"C")]); CHECK([Here(@"save.bak.yc") isEqual:Save(@"B")]); CHECK([List() isEqual:@"A C"]); CHECK(Find(@"A").beforeRestore); CHECK(Restore(@"A")); CHECK([Here(@"save.yc") isEqual:Save(@"A")]);
    Fresh("the save from before stays when newer ones come"); Play(0, @"A"); Keep(NO); Play(20, @"B"); Keep(NO); Play(22, @"C"); Keep(NO); CHECK(Restore(@"A")); Play(23, @"D"); Keep(NO); Play(24, @"E"); Keep(NO); Play(40, @"F"); Keep(NO); CHECK([List() isEqual:@"A B C F"]);
    Fresh("the save from before doesn't take the place of others"); Play(0, @"A"); Keep(NO); Play(3, @"B"); CHECK(Restore(@"A")); Play(6, @"C"); Keep(NO); Play(12, @"D"); Keep(NO); CHECK([List() isEqual:@"A B C D"]);
    Fresh("a save without a copy gets one first"); Play(0, @"A"); Keep(NO); Play(3, @"B"); CHECK(Restore(@"A")); CHECK([List() isEqual:@"A B"]); CHECK(Find(@"B").beforeRestore);
    Fresh("going back from a damaged save"); Play(0, @"A"); Keep(NO); [D(@"[YCD broken") writeToFile:Path(@"save.yc") atomically:YES]; CHECK(!Keep(NO)); CHECK(Restore(@"A")); CHECK([Here(@"save.yc") isEqual:Save(@"A")]); CHECK([List() isEqual:@"A"]);
    { NSString *aside = Folders().lastObject; CHECK([aside hasSuffix:@" damaged"]); CHECK([Text([NSData dataWithContentsOfFile:[NSString pathWithComponents:@[History().copies, aside, @"save.yc"]]]) isEqual:@"[YCD broken"]); Play(10, @"B"); CHECK(Keep(NO)); CHECK([Folders() containsObject:aside]); }
    Fresh("going back when the save is gone"); Play(0, @"A"); Keep(NO); [NSFileManager.defaultManager removeItemAtPath:Path(@"") error:NULL]; CHECK(Restore(@"A")); CHECK([Here(@"save.yc") isEqual:Save(@"A")]);
    Fresh("a damaged copy isn't offered or restored"); Play(0, @"A"); Keep(NO); Play(10, @"B"); Keep(NO); { ShimSaveCopy *a = Find(@"A"); [D(@"junk") writeToFile:[a.folder stringByAppendingPathComponent:@"save.yc"] atomically:YES]; NSError *e; CHECK(![History() restore:a error:&e]); CHECK(e != nil); } CHECK([List() isEqual:@"B"]); CHECK([Here(@"save.yc") isEqual:Save(@"B")]);
    Fresh("nothing changes if the current save can't be kept"); Play(0, @"A"); Keep(NO); Play(10, @"B"); { ShimSaveCopy *a = Find(@"A"); NSFileManager *fm = NSFileManager.defaultManager; [fm setAttributes:@{NSFilePosixPermissions: @0500} ofItemAtPath:History().copies error:NULL]; NSError *e; CHECK(![History() restore:a error:&e]); CHECK(e != nil); [fm setAttributes:@{NSFilePosixPermissions: @0700} ofItemAtPath:History().copies error:NULL]; } CHECK([Here(@"save.yc") isEqual:Save(@"B")]);

    Fresh("time played, one number for each slot"); Play(0, @"\n\tfTotalPlayTime: 9,\n\tfPlayTime: 5214.34194,\n\tfPlayTimeCleared: 1,\n\tfPlayTime: 60,\n"); Keep(NO); CHECK([History().list[0].played isEqual:(@[@5214.34194, @60])]);

    printf("%d checks, %d failed\n", gChecks, gFailed);
    return gFailed ? 1 : 0;
} }
