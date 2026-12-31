//
//  main.m
//  LiveProcess
//
//  Created by Duy Tran on 3/5/25.
//

#import <dlfcn.h>
#import <unistd.h>
#import "StrataJITGuestGate.h"
#import "StrataGuestMemory.h"
#import "../LiveContainer/LCSharedUtils.h"
#import "../LiveContainer/L2Trail.h"
#import "../LiveContainer/StrataRuntimePath.h"
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import "../LiveContainer/utils.h"
#import "../LiveContainer/Tweaks/Tweaks.h"
#import "../SideStoreSupport/XPCServer.h"

@interface LiveProcessHandler : NSObject<NSExtensionRequestHandling>
@end
@implementation LiveProcessHandler
static NSExtensionContext *extensionContext;
static NSDictionary *retrievedAppInfo;
+ (NSExtensionContext *)extensionContext {
    return extensionContext;
}

+ (NSDictionary *)retrievedAppInfo {
    return retrievedAppInfo;
}

- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context {
    extensionContext = context;
    retrievedAppInfo = [context.inputItems.firstObject userInfo];
    // Return control to LiveContainerMain
    CFRunLoopStop(CFRunLoopGetMain());
}
@end

extern int LiveContainerMain(int argc, char *argv[]);
static char **_envp, **_apple = NULL;
int LiveProcessMain(int argc, char *argv[]) {
    // Let NSExtensionContext initialize, once it's done it will call CFRunLoopStop
    CFRunLoopRun();
    // Ensure app info is delivered
    NSDictionary *appInfo = LiveProcessHandler.retrievedAppInfo;
    NSCAssert(appInfo, @"Failed to retrieve app info");
    NSDictionary *guestExtension = appInfo[@"LCGuestExtension"];
    if (guestExtension) {
        return LCRunGuestExtension(guestExtension, LiveProcessHandler.extensionContext);
    }
    
    // Check if we received a request to execute a custom payload
    NSString *customPayloadDylib = appInfo[@"customPayloadDylib"];
    if(customPayloadDylib) {
        void *handle = dlopen(customPayloadDylib.fileSystemRepresentation, RTLD_LAZY);
        NSCAssert(appInfo, @"Failed to load custom payload dylib at path: %@", customPayloadDylib);
        
        NSString *customPayloadEntry = appInfo[@"customPayloadEntry"];
        NSCAssert(customPayloadEntry, @"Missing customPayloadEntry");
        int (*payloadEntry)(int, char **, char **, char **) = dlsym(handle, customPayloadEntry.UTF8String);
        return payloadEntry(argc, argv, _envp, _apple);
    }
    

    // Set LiveContainer's home path
    setenv("LP_HOME_PATH", getenv("HOME"), 1);
    const char *overrideHomePath = [appInfo[@"lcHomePath"] fileSystemRepresentation];
    if(overrideHomePath) setenv("LC_HOME_PATH", overrideHomePath, 1);
    // Pass selected app info to user defaults
    NSUserDefaults *lcUserDefaults = NSUserDefaults.standardUserDefaults;
    [lcUserDefaults setObject:appInfo[@"hostUrlScheme"] forKey:@"hostUrlScheme"];
    [lcUserDefaults setObject:appInfo[@"launchAppUrlScheme"] forKey:@"launchAppUrlScheme"];
    [lcUserDefaults setObject:appInfo[@"selected"] forKey:@"selected"];
    [lcUserDefaults setObject:appInfo[@"selectedContainer"] forKey:@"selectedContainer"];
    
    bool opened = false;
    NSArray* bookmarks = appInfo[@"bookmarks"];
    NSMutableArray<NSURL *>* bookmarkedUrls = [NSMutableArray array];
    for(int i = 0; i < bookmarks.count; i++) {
        bool isStale = false;
        NSError* error = nil;
        NSURL *url = [NSURL URLByResolvingBookmarkData:bookmarks[i] options:0 relativeToURL:nil bookmarkDataIsStale:&isStale error:&error];
        if (!url) {
            [LiveProcessHandler.extensionContext cancelRequestWithError:error ?: [NSError errorWithDomain:@"StrataRuntime" code:3 userInfo:@{NSLocalizedDescriptionKey:@"Cannot resolve guest file access. Relaunch from the app library."}]];
            return 1;
        }
        [bookmarkedUrls addObject:url];
        opened = [url startAccessingSecurityScopedResource];
    }
    
    // The game's own folders. The token opens a folder straight away, and the bookmark is the second way in. A folder
    // counts once it can really be read and written.
    L2TrailJoin(appInfo[@"strataDiagnosticsGroup"]);
    int64_t (*consume)(const char *) = dlsym(RTLD_DEFAULT, "sandbox_extension_consume");
    for (NSDictionary *grant in appInfo[@"launcher2Grants"]) {
        NSString *path = grant[@"path"], *name = grant[@"name"], *token = grant[@"token"];
        NSData *bookmark = grant[@"bookmark"];
        BOOL (^open)(void) = ^BOOL { return access(path.fileSystemRepresentation, R_OK | W_OK) == 0; };
        NSString *way = @"already open";
        if (!open() && consume && token.length) { consume(token.UTF8String); way = @"by its token"; }
        __block NSError *error = nil;
        if (!open() && bookmark.length) {
            // Now and then iOS never answers about a bookmark, so this doesn't wait for ever
            way = @"by its bookmark";
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                static NSMutableArray *kept;   // so the access lasts as long as the game does
                static dispatch_once_t once;
                dispatch_once(&once, ^{ kept = [NSMutableArray array]; });
                BOOL stale = NO;
                NSError *trouble = nil;
                NSURL *url = [NSURL URLByResolvingBookmarkData:bookmark options:0 relativeToURL:nil bookmarkDataIsStale:&stale error:&trouble];
                if (url) { [url startAccessingSecurityScopedResource]; @synchronized (kept) { [kept addObject:url]; } }
                else error = trouble;
                dispatch_semaphore_signal(done);
            });
            if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC)) != 0) way = @"its bookmark never answered";
        }
        BOOL ok = open(), reads = access(path.fileSystemRepresentation, R_OK) == 0;
        L2TrailAdd([NSString stringWithFormat:@"Folder %@: %@, %@%@", name, ok ? @"open" : reads ? @"can be read but not changed" : @"CLOSED", way,
                    error ? [NSString stringWithFormat:@" (%@ %ld)", error.domain, (long)error.code] : @""]);
        if (reads || [name isEqualToString:@"tweaks"]) continue;
        NSString *what = [name isEqualToString:@"saves"] ? @"the game's save folder" : @"the game's own files";
        NSString *message = [NSString stringWithFormat:@"iPhone didn't let it open %@. “Give it the whole app”, on its page under Games stored inside, gets round that. (%@ %ld%@)", what,
                             error.domain ?: @"no error", (long)error.code, token.length ? @"" : @", no token"];
        [LiveProcessHandler.extensionContext cancelRequestWithError:[NSError errorWithDomain:@"Launcher2" code:1 userInfo:@{NSLocalizedDescriptionKey:message}]];
        return 1;
    }

    NSString *runtimeName = appInfo[@"strataRuntimeName"];
    if (runtimeName.length) {
        bool shared = false;
        NSBundle *runtime = StrataFind32BitRuntime(runtimeName, [NSURL fileURLWithPath:[NSString stringWithFormat:@"%s/Documents", getenv("LC_HOME_PATH")]], [LCSharedUtils appGroupPath]);
        if (!runtime.executablePath || ![NSFileManager.defaultManager isReadableFileAtPath:runtime.executablePath]) {
            [LiveProcessHandler.extensionContext cancelRequestWithError:[NSError errorWithDomain:@"StrataRuntime" code:4 userInfo:@{NSLocalizedDescriptionKey:@"The guest cannot read its selected 32-bit runtime after granting file access."}]];
            return 1;
        }
    }
    if ([appInfo[@"selected"] isEqualToString:@"builtinSideStore"]) {
        if(opened && bookmarkedUrls.count > 0) {
            [lcUserDefaults setObject:bookmarkedUrls.firstObject.path forKey:@"specifiedSideStoreContainerPath"];
        }
        NSXPCListenerEndpoint* endpoint = appInfo[@"endpoint"];

        NSXPCConnection* connection = [[NSXPCConnection alloc] initWithListenerEndpoint:endpoint];
        connection.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(RefreshServer)];
        connection.interruptionHandler = ^{
            NSLog(@"interrupted!!!");
        };
        
        [connection activate];
        
        NSObject<RefreshServer>* proxy = [connection remoteObjectProxy];
        LiveProcessSideStoreHandler.shared.server = proxy;
        LiveProcessSideStoreHandler.shared.connection = connection;
        
    }

    
    NSString *jitToken = appInfo[@"strataJITToken"];
    if (jitToken) {
        NSString *group = appInfo[@"strataJITGroup"];
        NSURL *root = group ? [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group] : nil;
        NSError *gateError = StrataWaitForGuestDebugger(jitToken, root, 360, ^BOOL(NSError **error) {
            unsigned int flags = 0;
            if (csops(getpid(), 0, &flags, sizeof(flags)) != 0) {
                *error = [NSError errorWithDomain:@"StrataJITGuest" code:13 userInfo:@{NSLocalizedDescriptionKey:@"Cannot read guest debugging status."}];
                return NO;
            }
            return (flags & CS_DEBUGGED) != 0;
        });
        if (gateError) {
            [LiveProcessHandler.extensionContext cancelRequestWithError:gateError];
            return 1;
        }
    }
    StrataStartGuestMemoryDiagnostics(appInfo[@"strataDiagnosticsGroup"], appInfo[@"selected"]);
    return LiveContainerMain(argc, argv);
}

// this is our fake UIApplicationMain called from _xpc_objc_uimain (xpc_main)
__attribute__((visibility("default")))
int UIApplicationMain(int argc, char * argv[], NSString * principalClassName, NSString * delegateClassName) {
    return LiveProcessMain(argc, argv);
}

// NSExtensionMain will load UIKit and call UIApplicationMain, so we need to redirect it to our fake one
static void* (*orig_dlopen)(void* dyldApiInstancePtr, const char* path, int mode);
static void* hook_dlopen(void* dyldApiInstancePtr, const char* path, int mode) {
    const char *UIKitFrameworkPath = "/System/Library/Frameworks/UIKit.framework/UIKit";
    if(path && !strncmp(path, UIKitFrameworkPath, strlen(UIKitFrameworkPath))) {
        // switch back to original dlopen
        performHookDyldApi("dlopen", 2, (void**)&orig_dlopen, orig_dlopen);
        // FIXME: may be incompatible with jailbreak tweaks?
        return RTLD_MAIN_ONLY;
    } else {
        __attribute__((musttail)) return orig_dlopen(dyldApiInstancePtr, path, mode);
    }
}

// Extension entry point
int NSExtensionMain(int argc, char *argv[], char *envp[], char *apple[]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
    method_setImplementation(class_getInstanceMethod(NSClassFromString(@"NSXPCDecoder"), @selector(_validateAllowedClass:forKey:allowingInvocations:)), (IMP)hook_do_nothing);
#pragma clang diagnostic pop
    // hook dlopen UIKit
    performHookDyldApi("dlopen", 2, (void**)&orig_dlopen, hook_dlopen);
    // call the real one
    _envp = envp;
    _apple = apple;
    int (*orig_NSExtensionMain)(int argc, char * argv[]) = dlsym(RTLD_NEXT, "NSExtensionMain");
    return orig_NSExtensionMain(argc, argv);
}
