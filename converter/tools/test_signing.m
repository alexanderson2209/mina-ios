// Will this iPhone run code that isn't part of the installed app? Run by test_signing.sh, which puts the files in Documents.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>

static NSString *Documents(void) { return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]; }

static void Library(NSString *label, NSString *path) {
    void *h = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    int (*answer)(void) = h ? dlsym(h, "payload_answer") : NULL;
    if (answer) printf("RUNS     %s (answer %d)\n", label.UTF8String, answer());
    else printf("REFUSED  %s: %.230s\n", label.UTF8String, dlerror() ?: "no message");
}

// A program made loadable by macho.as_library: load it, find its LC_MAIN and call that.
static void Program(NSString *label, NSString *path) {
    uint32_t before = _dyld_image_count();
    if (!dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL)) { printf("REFUSED  %s: %.230s\n", label.UTF8String, dlerror()); return; }
    for (uint32_t i = before; i < _dyld_image_count(); i++) {
        if (![@(_dyld_get_image_name(i)).lastPathComponent isEqual:path.lastPathComponent]) continue;
        const struct mach_header_64 *mh = (const void *)_dyld_get_image_header(i);
        const struct load_command *lc = (const void *)(mh + 1);
        for (uint32_t c = 0; c < mh->ncmds; c++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
            if (lc->cmd != LC_MAIN) continue;
            int (*start)(int, const char **, const char **, const char **) = (void *)((char *)mh + ((const struct entry_point_command *)lc)->entryoff);
            const char *argv[] = {"mina", NULL}, *none[] = {NULL};
            int code = start(1, argv, none, none);
            printf("%s %s (returned %d)\n", code == 7 ? "RUNS    " : "WRONG   ", label.UTF8String, code);
            return;
        }
    }
    printf("WRONG    %s: loaded, but no entry point found\n", label.UTF8String);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        sleep(1);  // devicectl misses what an app prints in its first moments
        NSString *docs = Documents(), *home = NSHomeDirectory();
        if (argc > 1 && !strcmp(argv[1], "changed")) {  // on its own: iOS may stop the app instead of answering
            Library(@"signed by us, then one byte changed", [docs stringByAppendingPathComponent:@"changed.dylib"]);
            return 0;
        }
        Library(@"signed by us, copied in from the Mac", [docs stringByAppendingPathComponent:@"signed.dylib"]);
        // What a download looks like: the app itself writes the file.
        NSData *file = [NSData dataWithContentsOfFile:[docs stringByAppendingPathComponent:@"signed.dylib"]];
        for (NSString *folder in @[@"Documents", @"Library/Application Support", @"Library/Caches", @"tmp"]) {
            NSString *dir = [home stringByAppendingPathComponent:folder], *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"written%u.dylib", arc4random()]];
            [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            [file writeToFile:path atomically:YES];
            Library([@"signed by us, written by the app in " stringByAppendingString:folder], path);
            [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        }
        Library(@"signed by nobody in particular (ad hoc)", [docs stringByAppendingPathComponent:@"adhoc.dylib"]);
        Library(@"not signed", [docs stringByAppendingPathComponent:@"unsigned.dylib"]);
        Program(@"a Mac program, converted, signed by us", [docs stringByAppendingPathComponent:@"program"]);
        printf("DONE\n");
    }
    return 0;
}
