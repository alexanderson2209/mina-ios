// Starts a game that isn't part of the installed app but lies in the app's own storage, where a download would put it:
// Application Support/Game/<SHIMMacRoot>/Contents, as on the Mac. The app holds only our own code: this folder and
// the libShim_ libraries. With a recipe.plist in the app, Setup.m first converts the game's program files into
// Game/iOS and signs them. Without one they have to be in Game already, converted and signed on the Mac
// (tests/run_from_storage.sh).
#import "Setup.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <sys/stat.h>

typedef int (*Start)(int, char **, char **, char **);

// Where the program at this path begins, from its LC_MAIN.
static Start EntryPoint(const char *path) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct mach_header_64 *mh = (const void *)_dyld_get_image_header(i);
        struct stat a, b;
        if (mh->filetype != MH_BUNDLE || stat(_dyld_get_image_name(i), &a) || stat(path, &b) || a.st_ino != b.st_ino) continue;
        const struct load_command *lc = (const void *)(mh + 1);
        for (uint32_t c = 0; c < mh->ncmds; c++, lc = (const void *)((const char *)lc + lc->cmdsize))
            if (lc->cmd == LC_MAIN) return (Start)((char *)mh + ((const struct entry_point_command *)lc)->entryoff);
    }
    return NULL;
}

/// Runs the setup on the shim's screen, which is up before the game is.
static BOOL Prepare(LocalSetup *setup, NSString *frameworks) {
    __block BOOL ok = NO;
    if (!dlopen([frameworks stringByAppendingPathComponent:@"libShim_AppKit.dylib"].fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL)) { NSLog(@"LOADER %s", dlerror()); return NO; }
    void (*prepareGame)(void (^)(UIViewController *)) = dlsym(RTLD_DEFAULT, "ShimPrepareGame");
    prepareGame(^(UIViewController *root) {
        ShimCloudScreen *screen = [[NSClassFromString(@"ShimCloudScreen") alloc] initOver:root.view];
        ok = [setup prepareOn:screen];
        if (!ok) RunUntil(^{ return NO; });  // the reason stays on the screen
        [screen removeFromSuperview];
    });
    return ok;
}

int main(int argc, char **argv, char **envp, char **apple) {
    @autoreleasepool {
        // The shims change what NSBundle says, so read everything first.
        NSBundle *app = NSBundle.mainBundle;
        NSString *executable = app.executablePath, *frameworks = app.privateFrameworksPath;
        NSDictionary *recipe = [NSDictionary dictionaryWithContentsOfURL:[app URLForResource:@"recipe" withExtension:@"plist"]];
        NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)[0];
        NSString *folder = [support stringByAppendingPathComponent:@"Game"];
        NSString *ready = recipe ? [folder stringByAppendingPathComponent:@"iOS"] : folder;
        NSString *program = [ready stringByAppendingPathComponent:executable.lastPathComponent];
        setenv("SHIM_GAME_DIR", folder.fileSystemRepresentation, 1);  // before the shims load, which happens with the game
        if (recipe) {
            LocalSetup *setup = [[LocalSetup alloc] initWithRecipe:recipe mac:[folder stringByAppendingPathComponent:app.infoDictionary[@"SHIMMacRoot"]] ready:ready
                                                           program:[NSData dataWithContentsOfFile:executable] scheme:[app.infoDictionary[@"CFBundleURLTypes"] firstObject][@"CFBundleURLSchemes"][0]];
            if (!setup.upToDate && !Prepare(setup, frameworks)) return 1;
        }
        CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
        if (!dlopen(program.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL)) { NSLog(@"LOADER refused: %s", dlerror()); return 1; }
        Start start = EntryPoint(program.fileSystemRepresentation);
        NSLog(@"LOADER game loaded from storage in %.2f s, entry point %@", CFAbsoluteTimeGetCurrent() - t, start ? @"found" : @"missing");
        return start ? start(argc, argv, envp, apple) : 1;
    }
}
