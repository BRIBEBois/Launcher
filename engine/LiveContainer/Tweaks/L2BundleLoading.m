#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import "../utils.h"
#import "../L2Trail.h"
#import "Tweaks.h"

// iPhone won't run code from the launcher's storage in a game's own process. Dyld.m gets round that for a game that calls
// dlopen itself. A game that loads its parts as bundles, as every Unity game does from its own main(), goes through
// CoreFoundation instead, and calls inside Apple's own libraries can't be redirected. So each part is loaded here first,
// and CoreFoundation then finds it already in place.

static NSString *trouble;
NSString *L2BundleTrouble(void) { return trouble; }

static void loadFirst(NSBundle *bundle) {
    NSString *program = bundle.executablePath;
    if (![program containsString:@"/Documents/Applications/"]) return;
    static NSMutableSet<NSString *> *tried;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ tried = [NSMutableSet set]; });
    @synchronized (tried) {
        if ([tried containsObject:program]) return;
        [tried addObject:program];
    }
    if (dlopen(program.fileSystemRepresentation, RTLD_LAZY | RTLD_NOLOAD)) return;
    l2Moves = l2MoveTrouble = 0;
    void *part = jitless_hook_dlopen(program.fileSystemRepresentation, RTLD_LAZY | RTLD_GLOBAL);
    const char *reason = part ? NULL : dlerror();
    NSString *name = program.lastPathComponent;
    if (!part) trouble = [NSString stringWithFormat:@"iPhone didn't let its part “%@” load. %s", name, reason ?: "No reason given."];
    L2TrailAdd([NSString stringWithFormat:@"Part %@: %@ (%d moves, trouble %d)", name, part ? @"loaded" : @(reason ?: "didn't load"), l2Moves, l2MoveTrouble]);
}

@implementation NSBundle (Launcher2)
- (BOOL)l2_loadAndReturnError:(NSError **)error {
    loadFirst(self);
    NSError *mine = nil;
    BOOL loaded = [self l2_loadAndReturnError:&mine];
    if (!loaded && [self.bundlePath containsString:@"/Documents/Applications/"]) {
        L2TrailAdd([NSString stringWithFormat:@"Bundle %@ didn't load: %@", self.bundlePath.lastPathComponent, mine.userInfo[@"NSDebugDescription"] ?: mine.localizedDescription ?: @"no reason given"]);
    }
    if (error) *error = mine;
    return loaded;
}
- (BOOL)l2_load {
    loadFirst(self);
    return [self l2_load];
}
- (Class)l2_principalClass {
    loadFirst(self);
    return [self l2_principalClass];
}
@end

void L2BundleLoadingInit(void) {
    swizzle(NSBundle.class, @selector(loadAndReturnError:), @selector(l2_loadAndReturnError:));
    swizzle(NSBundle.class, @selector(load), @selector(l2_load));
    swizzle(NSBundle.class, @selector(principalClass), @selector(l2_principalClass));
}
