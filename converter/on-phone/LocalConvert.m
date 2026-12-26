#import "LocalMachO.h"
#import <CommonCrypto/CommonDigest.h>
#import <mach-o/fat.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>

NSErrorDomain const LocalConvertErrorDomain = @"LocalConvert";

id Fail(NSError **error, LocalConvertError code, NSString *format, ...) {
    va_list args; va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (error) *error = [NSError errorWithDomain:LocalConvertErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: text}];
    return nil;
}

static NSString *SHA256Hex(NSData *d) {
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *s = [NSMutableString new];
    for (int i = 0; i < sizeof h; i++) [s appendFormat:@"%02x", h[i]];
    return s;
}

NSData *Arm64Part(NSData *file) {
    const struct fat_header *fat = file.bytes;
    if (file.length < sizeof *fat || OSSwapBigToHostInt32(fat->magic) != FAT_MAGIC) return file;
    uint32_t n = OSSwapBigToHostInt32(fat->nfat_arch);
    const struct fat_arch *a = (const void *)(fat + 1);
    if (n > 16 || sizeof *fat + n * sizeof *a > file.length) return nil;
    for (uint32_t i = 0; i < n; i++) {
        uint64_t offset = OSSwapBigToHostInt32(a[i].offset), size = OSSwapBigToHostInt32(a[i].size);
        if (OSSwapBigToHostInt32(a[i].cputype) == CPU_TYPE_ARM64 && offset + size <= file.length) return [file subdataWithRange:NSMakeRange(offset, size)];
    }
    return nil;
}

NSMutableArray<NSMutableData *> *Commands(NSData *file) {
    const struct mach_header_64 *mh = file.bytes;
    if (file.length < sizeof *mh || mh->magic != MH_MAGIC_64 || mh->cputype != CPU_TYPE_ARM64 || sizeof *mh + (uint64_t)mh->sizeofcmds > file.length) return nil;
    NSMutableArray *all = [NSMutableArray new];
    uint64_t at = sizeof *mh, end = at + mh->sizeofcmds;
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *lc = (const void *)((const char *)file.bytes + at);
        if (at + sizeof *lc > end || lc->cmdsize < sizeof *lc || lc->cmdsize % 8 || at + lc->cmdsize > end) return nil;
        // Everything read below is at least this big.
        uint32_t least = lc->cmd == LC_SEGMENT_64 ? sizeof(struct segment_command_64) : lc->cmd == LC_SYMTAB ? sizeof(struct symtab_command)
            : lc->cmd == LC_BUILD_VERSION ? sizeof(struct build_version_command) : lc->cmd == LC_CODE_SIGNATURE ? sizeof(struct linkedit_data_command)
            : lc->cmd == LC_LOAD_DYLIB || lc->cmd == LC_LOAD_WEAK_DYLIB ? sizeof(struct dylib_command) + 1 : lc->cmd == LC_RPATH ? sizeof(struct rpath_command) + 1 : 8;
        if (lc->cmdsize < least) return nil;
        [all addObject:[NSMutableData dataWithBytes:lc length:lc->cmdsize]];
        at += lc->cmdsize;
    }
    return at == end ? all : nil;
}

uint32_t Kind(NSData *command) { return ((const struct load_command *)command.bytes)->cmd; }
struct segment_command_64 *Segment(NSMutableData *command, const char *name) {
    struct segment_command_64 *s = command.mutableBytes;
    return s->cmd == LC_SEGMENT_64 && !strncmp(s->segname, name, 16) ? s : NULL;
}
/// Checked version of (section *)(segment + 1): NULL when the segment claims more sections than it has room for.
static const struct section_64 *Sections(NSData *command) {
    const struct segment_command_64 *s = command.bytes;
    return sizeof *s + (uint64_t)s->nsects * sizeof(struct section_64) <= command.length ? (const void *)(s + 1) : NULL;
}

BOOL PutCommands(NSMutableData *file, NSArray<NSData *> *all) {
    uint64_t size = 0, room = UINT64_MAX;
    for (NSData *c in all) {
        size += c.length;
        if (Kind(c) != LC_SEGMENT_64) continue;
        const struct section_64 *s = Sections(c);
        if (!s) return NO;
        for (uint32_t i = 0; i < ((const struct segment_command_64 *)c.bytes)->nsects; i++) if (s[i].offset && s[i].size) room = MIN(room, s[i].offset);
    }
    struct mach_header_64 *mh = file.mutableBytes;
    uint64_t start = sizeof *mh, before = start + mh->sizeofcmds;
    if (room > file.length || start + size > room || before > room) return NO;
    memset((char *)file.mutableBytes + start, 0, MAX(before, start + size) - start);
    mh->ncmds = (uint32_t)all.count;
    mh->sizeofcmds = (uint32_t)size;
    for (NSData *c in all) { memcpy((char *)file.mutableBytes + start, c.bytes, c.length); start += c.length; }
    return YES;
}

/// A load command that ends in a text: the libraries to load and the places to look for them.
static NSMutableData *TextCommand(NSData *like, uint32_t kind, uint32_t head, NSString *text) {
    const char *t = text.UTF8String;
    uint32_t size = (uint32_t)(head + strlen(t) + 1 + 7) / 8 * 8;
    NSMutableData *c = [NSMutableData dataWithLength:size];
    if (like) memcpy(c.mutableBytes, like.bytes, head);
    uint32_t *w = c.mutableBytes;
    w[0] = kind; w[1] = size; w[2] = head;
    strcpy((char *)c.mutableBytes + head, t);
    return c;
}
static NSString *TextOf(NSData *command) {
    uint32_t at = ((const uint32_t *)command.bytes)[2];
    if (at >= command.length) return nil;
    const char *t = (const char *)command.bytes + at;
    return [[NSString alloc] initWithBytes:t length:strnlen(t, command.length - at) encoding:NSUTF8StringEncoding];
}

/// iOS wants the table of names to start on a multiple of 8. Uses the empty bytes after it; see align_string_pool in macho.py.
static BOOL AlignNames(NSMutableData *file, struct symtab_command *symbols) {
    uint32_t shift = -symbols->stroff % 8;
    if (!symbols->strsize || !shift) return YES;
    uint64_t end = (uint64_t)symbols->stroff + symbols->strsize;
    if (file.length != (end + 7) / 8 * 8 || end + shift > file.length) return NO;
    char *b = file.mutableBytes;
    for (uint64_t i = end; i < file.length; i++) if (b[i]) return NO;
    memmove(b + symbols->stroff + shift, b + symbols->stroff, symbols->strsize);
    memset(b + symbols->stroff, 0, shift);
    symbols->stroff += shift;
    return YES;
}

/// Replaces instructions inside one function, only if the old ones are there exactly once; see patch_instruction in macho.py.
static BOOL Patch(NSMutableData *file, NSArray<NSData *> *all, NSString *function, NSArray<NSNumber *> *old, NSArray<NSNumber *> *new) {
    const struct symtab_command *symbols = NULL;
    NSMutableData *sections = [NSMutableData new];
    for (NSData *c in all) {
        if (Kind(c) == LC_SYMTAB) symbols = c.bytes;
        if (Kind(c) != LC_SEGMENT_64) continue;
        const struct section_64 *s = Sections(c);
        if (!s) return NO;
        [sections appendBytes:s length:((const struct segment_command_64 *)c.bytes)->nsects * sizeof *s];
    }
    if (!symbols || !old.count || old.count != new.count) return NO;
    if (symbols->symoff + (uint64_t)symbols->nsyms * sizeof(struct nlist_64) > file.length || (uint64_t)symbols->stroff + symbols->strsize > file.length) return NO;
    char *b = file.mutableBytes;
    const struct nlist_64 *list = (const void *)(b + symbols->symoff);
    const char *name = function.UTF8String;
    size_t length = strlen(name) + 1;
    uint64_t start = 0; int section = 0;
    for (uint32_t i = 0; i < symbols->nsyms; i++) {
        if (list[i].n_type & N_STAB || (list[i].n_type & N_TYPE) != N_SECT) continue;
        if (list[i].n_un.n_strx + length <= symbols->strsize && !memcmp(b + symbols->stroff + list[i].n_un.n_strx, name, length)) { start = list[i].n_value; section = list[i].n_sect; }
    }
    if (!section || section > sections.length / sizeof(struct section_64)) return NO;
    const struct section_64 *s = (const struct section_64 *)sections.bytes + section - 1;
    uint64_t end = s->addr + s->size;
    for (uint32_t i = 0; i < symbols->nsyms; i++)
        if (!(list[i].n_type & N_STAB) && (list[i].n_type & N_TYPE) == N_SECT && list[i].n_value > start) end = MIN(end, list[i].n_value);
    if (start < s->addr || end - s->addr + s->offset > file.length) return NO;
    uint32_t want[old.count], put[old.count], *found = NULL;
    for (NSUInteger i = 0; i < old.count; i++) { want[i] = old[i].unsignedIntValue; put[i] = new[i].unsignedIntValue; }
    for (uint64_t at = start; at + sizeof want <= end; at += 4) {
        uint32_t *here = (uint32_t *)(b + (at - s->addr + s->offset));
        if (memcmp(here, want, sizeof want)) continue;
        if (found) return NO;
        found = here;
    }
    if (!found) return NO;
    memcpy(found, put, sizeof put);
    return YES;
}

NSData *LocalConvert(NSData *original, NSDictionary *recipe, NSError **error) {
    if (![SHA256Hex(original) isEqual:recipe[@"sha256"]]) return Fail(error, LocalConvertOtherVersion, @"This isn't the version of the game this app was made for.");
    NSMutableData *file = [Arm64Part(original) mutableCopy];
    NSMutableArray<NSMutableData *> *all = file ? Commands(file) : nil;
    if (!all) return Fail(error, LocalConvertBadFile, @"The file isn't an arm64 Mac program.");

    // The Mac signature is at the very end and can't stay valid. Cut it off.
    struct segment_command_64 *names = NULL;
    for (NSMutableData *c in all) names = Segment(c, SEG_LINKEDIT) ?: names;
    for (NSMutableData *c in [all copy]) {
        if (Kind(c) != LC_CODE_SIGNATURE) continue;
        const struct linkedit_data_command *signature = c.bytes;
        uint64_t end = (uint64_t)signature->dataoff + signature->datasize;
        if (!names || end != file.length || signature->dataoff < names->fileoff || names->fileoff + names->filesize != end) return Fail(error, LocalConvertBadFile, @"The Mac signature isn't where it should be.");
        file.length = signature->dataoff;
        names->filesize = file.length - names->fileoff;
        [all removeObject:c];
    }

    NSDictionary *libraries = recipe[@"libraries"];
    NSMutableSet *left = [NSMutableSet setWithArray:libraries.allKeys];
    BOOL program = [recipe[@"program"] boolValue], relabelled = NO, frameworks = NO;
    uint64_t code = 0;
    struct segment_command_64 *zero = NULL;
    for (NSUInteger i = 0; i < all.count; i++) {
        NSMutableData *c = all[i];
        switch (Kind(c)) {
            case LC_BUILD_VERSION: {  // "made for the Mac" -> "made for iOS"
                struct build_version_command v = {LC_BUILD_VERSION, sizeof v, PLATFORM_IOS, [recipe[@"minos"] unsignedIntValue], [recipe[@"sdk"] unsignedIntValue], 0};
                all[i] = [NSMutableData dataWithBytes:&v length:sizeof v];
                relabelled = YES;
                break;
            }
            case LC_LOAD_DYLIB: case LC_LOAD_WEAK_DYLIB: {
                NSString *old = TextOf(c), *new = old ? libraries[old] : nil;
                if (new) { all[i] = TextCommand(c, Kind(c), sizeof(struct dylib_command), new); [left removeObject:old]; }
                break;
            }
            case LC_RPATH: frameworks |= [TextOf(c) isEqual:@"@executable_path/Frameworks"]; break;
            case LC_SYMTAB: if (!AlignNames(file, c.mutableBytes)) return Fail(error, LocalConvertBadFile, @"The table of names can't be moved."); break;
            case LC_SEGMENT_64:
                if (Segment(c, SEG_PAGEZERO)) zero = Segment(c, SEG_PAGEZERO);
                else if (!code) code = ((struct segment_command_64 *)c.mutableBytes)->vmaddr;
        }
    }
    if (!relabelled || left.count) return Fail(error, LocalConvertBadFile, @"The file doesn't have what the recipe changes (%@).", relabelled ? left.anyObject : @"platform");
    if (!frameworks) [all addObject:TextCommand(nil, LC_RPATH, sizeof(struct rpath_command), @"@executable_path/Frameworks")];

    for (NSDictionary *p in recipe[@"patches"])
        if (!Patch(file, all, p[@"function"], p[@"old"], p[@"new"])) return Fail(error, LocalConvertBadFile, @"The code to change in %@ isn't there.", p[@"function"]);

    if (program) {  // see as_library in macho.py
        struct mach_header_64 *mh = file.mutableBytes;
        if (mh->filetype != MH_EXECUTE || !zero || code < 0x4000) return Fail(error, LocalConvertBadFile, @"The game's program has an unknown layout.");
        zero->vmaddr = code - 0x4000;
        zero->vmsize = 0x4000;
        mh->filetype = MH_BUNDLE;
        mh->flags &= ~MH_PIE;
    }
    if (!PutCommands(file, all)) return Fail(error, LocalConvertBadFile, @"The file has no room for the changes.");
    return file;
}
