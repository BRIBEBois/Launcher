//
//  Tweaks.h
//  LiveContainer
//
//  Created by s s on 2025/2/7.
//

void swizzle(Class class, SEL originalAction, SEL swizzledAction);
bool performHookDyldApi(const char* functionName, uint32_t adrpOffset, void** origFunction, void* hookFunction);

void NUDGuestHooksInit(void);
void SecItemGuestHooksInit(void);
void DyldHooksInit(bool hideLiveContainer, bool hookDlopen, uint32_t spoofSDKVersion);
void NSFMGuestHooksInit(void);
void NSFMGuestExtensionHooksInit(NSString *parentContainerPath);
void NSURLSCGuestHooksInit(void);
void initDead10ccFix(void);
void IDFVHookInit(NSUUID* uuid);
void NSExtensionGuestHooksInit(NSURL *appURL, NSURL *containerURL);
int LCRunGuestExtension(NSDictionary *request, NSExtensionContext *context);
NSString *LCPrepareGuestExtension(NSDictionary *request);

@interface NSBundle(LiveContainer)
- (instancetype)initWithPathForMainBundle:(NSString *)path;
@end


extern uint32_t appMainImageIndex;
extern void* appExecutableHandle;
extern bool tweakLoaderLoaded;
void* getGuestAppHeader(void);
void* getDSCAddr(void);
void* getCachedSymbol(NSString* symbolName, struct mach_header_64* header);
void saveCachedSymbol(NSString* symbolName, struct mach_header_64* header, uint64_t offset);
void* dlopen_nolock(const char *path, int mode);
void bypass_seg_count_check(void (^block)(void));

/// Files moved aside to map them, and what went wrong with the last one that couldn't be.
extern int l2Moves, l2MoveTrouble;
/// Lets games load their own parts as bundles in their own process (L2BundleLoading.m).
void L2BundleLoadingInit(void);
/// Has a game pause when it's put away behind the launcher (L2Rest.m).
void L2RestInit(void);
/// Lets a recording of the game hear it (L2Rest.m, for L2Film.m).
void L2FilmInit(void);
/// Why a part of the game didn't load, if one didn't.
NSString *L2BundleTrouble(void);

static void hook_do_nothing(void) {}
