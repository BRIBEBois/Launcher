#import "L2Trail.h"
#import "LCSharedUtils.h"
#import "utils.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/CAMetalLayer.h>
#import <execinfo.h>
#import <mach/mach.h>
#import <objc/runtime.h>
#import <os/proc.h>
#import <signal.h>
#import <stdatomic.h>
#import <sys/time.h>
#import <unistd.h>

NSString *const L2TrailWindow = @"The game's window is up";
static int trail = -1;

static NSURL *place(NSURL *root, NSString *name) {
    NSURL *folder = [root URLByAppendingPathComponent:@"Library/Launcher2" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return [folder URLByAppendingPathComponent:name];
}
static NSURL *root(void) { return LCSharedUtils.appGroupPath ?: [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].lastObject; }

void L2TrailAdd(NSString *step) {
    if (trail < 0 || !step.length) return;
    struct timeval now;
    gettimeofday(&now, NULL);
    struct tm t;
    localtime_r(&now.tv_sec, &t);
    if (step.length > 1500) step = [step substringToIndex:1500];
    step = [[step componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" | "];
    const char *line = [NSString stringWithFormat:@"%02d:%02d:%02d.%d  %@\n", t.tm_hour, t.tm_min, t.tm_sec, (int)(now.tv_usec / 100000), step].UTF8String;
    if (line) write(trail, line, strlen(line));
}

#pragma mark - In the launcher

void L2TrailBegin(NSString *game) {
    if (trail >= 0) close(trail);
    // New files, so a game that's still open keeps writing to its own
    const char *file = place(root(), @"last-start.txt").fileSystemRepresentation;
    unlink(file);
    unlink(place(root(), @"last-output.txt").fileSystemRepresentation);
    trail = open(file, O_WRONLY | O_CREAT | O_APPEND, 0600);
    L2TrailAdd([NSString stringWithFormat:@"Opening %@ beside the launcher. iOS %@, Launcher 2 build %@", game, UIDevice.currentDevice.systemVersion, NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"?"]);
}

NSString *L2TrailSteps(void) {
    NSData *data = [NSData dataWithContentsOfURL:place(root(), @"last-start.txt")];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"" : @"";
}

NSString *L2TrailText(void) {
    NSString *steps = L2TrailSteps();
    NSFileHandle *file = [NSFileHandle fileHandleForReadingFromURL:place(root(), @"last-output.txt") error:nil];
    unsigned long long length = 0;
    [file seekToEndReturningOffset:&length error:nil];
    [file seekToOffset:length > 12000 ? length - 12000 : 0 error:nil];
    NSData *data = [file readDataToEndOfFileAndReturnError:nil];
    [file closeAndReturnError:nil];
    if (!data.length) return steps;
    // The cut can land inside a character
    NSString *printed = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    return [NSString stringWithFormat:@"%@\nWhat the game printed last:\n%@", steps, printed];
}

#pragma mark - In the game's process

static void crashed(int number, siginfo_t *info, void *context) {
    signal(number, SIG_DFL);
    signal(SIGALRM, SIG_DFL);
    alarm(3);   // in case naming the places below gets stuck
    char line[96];
    int count = snprintf(line, sizeof(line), "Crashed with signal %d at %p\n", number, info ? info->si_addr : NULL);
    if (count > 0) write(trail, line, MIN((size_t)count, sizeof(line) - 1));
    void *places[24];
    backtrace_symbols_fd(places, backtrace(places, 24), trail);
    raise(number);
}

static void closedItself(void) { L2TrailAdd(@"The game closed itself"); }

/// What it prints goes to a file for the first minutes, then back to where it went before.
static void keepOutput(NSURL *file) {
    int output = open(file.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND, 0600);
    if (output < 0) return;
    setenv("CFLOG_FORCE_STDERR", "1", 1);
    int before[2] = { dup(STDOUT_FILENO), dup(STDERR_FILENO) };
    for (int i = 0; i < 2; i++) if (before[i] < 0) before[i] = open("/dev/null", O_WRONLY);
    dup2(output, STDOUT_FILENO);
    dup2(output, STDERR_FILENO);
    if (output > STDERR_FILENO) close(output);
    setvbuf(stdout, NULL, _IOLBF, 0);
    int first = before[0], second = before[1];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        dup2(first, STDOUT_FILENO);
        dup2(second, STDERR_FILENO);
    });
}

/// Memory when it has moved a lot, and a main thread that has been stuck for a while.
static void keepWatch(void) {
    static dispatch_source_t timer;
    static _Atomic(uint64_t) answered;
    answered = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    __block double noted = -1;
    __block BOOL stuck = NO;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
    dispatch_source_set_event_handler(timer, ^{
        @autoreleasepool {
            task_vm_info_data_t vm = {0};
            mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
            if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) == KERN_SUCCESS) {
                double used = vm.phys_footprint / 1048576.0;
                if (noted < 0 || fabs(used - noted) > 400) {
                    noted = used;
                    L2TrailAdd([NSString stringWithFormat:@"Memory: %.0f MB used, %.0f MB left", used, os_proc_available_memory() / 1048576.0]);
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{ answered = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); });
            uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), last = answered;
            BOOL quiet = now > last && now - last > 8 * NSEC_PER_SEC;
            if (quiet != stuck) {
                stuck = quiet;
                L2TrailAdd(quiet ? @"The game's main thread hasn't answered for 8 seconds" : @"The main thread answers again");
            }
        }
    });
    dispatch_resume(timer);
}

static void note(NSString *name, NSString *words) {
    __block int times = 0;
    [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (times++ < 3) L2TrailAdd(words);
    }];
}

static NSURL *attempt;
static void gotGoing(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ if (attempt) [NSFileManager.defaultManager removeItemAtURL:attempt error:nil]; });
}

BOOL L2StartCarefully(NSString *game) {
    // A game's process runs from the extension inside the launcher, which has a version of its own
    NSString *app = NSUserDefaults.lcMainBundle.bundlePath;
    if ([app.pathExtension isEqualToString:@"appex"]) app = app.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    NSString *build = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Info.plist"]][@"CFBundleVersion"] ?: @"?";
    NSString *trying = [build stringByAppendingString:@" trying"], *careful = [build stringByAppendingString:@" careful"];
    NSURL *file = place(root(), [NSString stringWithFormat:@"start-%@.txt", [game stringByReplacingOccurrencesOfString:@"/" withString:@"-"]]);
    NSString *before = [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil];
    if ([before isEqualToString:careful] || [before isEqualToString:trying]) {
        // It stays that way until the next version of the launcher
        [careful writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
        L2TrailAdd(@"Its last start ended early, so this one leaves out the sound for recordings");
        return YES;
    }
    if ([trying writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil]) attempt = file;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ gotGoing(); });
    return NO;
}

static IMP drawableBefore;
/// Notes the first picture, then takes itself out.
static id drawable(id layer, SEL call) {
    id picture = ((id (*)(id, SEL))drawableBefore)(layer, call);
    static atomic_int asked, given;
    int number = ++asked;
    if (picture) given++;
    if (number == 1) L2TrailAdd(picture ? @"First picture drawn" : @"Asked to draw its first picture, and iPhone gave it no room to");
    if (number == 60) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ gotGoing(); });
        L2TrailAdd([NSString stringWithFormat:@"%d of the first 60 pictures drawn", (int)given]);
        method_setImplementation(class_getInstanceMethod(CAMetalLayer.class, @selector(nextDrawable)), drawableBefore);
    }
    return picture;
}

void L2TrailJoin(NSString *group) {
    if (trail >= 0) return;
    NSURL *shared = (group.length ? [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group] : nil) ?: root();
    trail = open(place(shared, @"last-start.txt").fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (trail < 0) return;
    L2TrailAdd([NSString stringWithFormat:@"The game's process is running (%d)", getpid()]);
    keepOutput(place(shared, @"last-output.txt"));
    struct sigaction action = {0};
    action.sa_sigaction = crashed;
    action.sa_flags = SA_SIGINFO;
    int signals[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGTRAP, SIGFPE, SIGSYS };
    for (size_t i = 0; i < sizeof(signals) / sizeof(*signals); i++) sigaction(signals[i], &action, NULL);
    atexit(closedItself);
    keepWatch();
    note(UIApplicationDidFinishLaunchingNotification, @"The game finished launching");
    note(UISceneWillConnectNotification, @"iPhone gave it a screen");
    note(UISceneDidActivateNotification, @"Its screen is active");
    note(UIApplicationDidReceiveMemoryWarningNotification, @"iPhone warned it about memory");
    __block int windows = 0;
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        UIWindow *window = note.object;
        if (![window isKindOfClass:UIWindow.class] || [NSStringFromClass(window.class) hasPrefix:@"Strata"] || windows++ > 2) return;
        L2TrailAdd([NSString stringWithFormat:@"%@: %@ %@%@", L2TrailWindow, window.class, NSStringFromCGSize(window.bounds.size), window.windowScene ? @"" : @", without a screen"]);
    }];
    Method method = class_getInstanceMethod(CAMetalLayer.class, @selector(nextDrawable));
    if (method) drawableBefore = method_setImplementation(method, (IMP)drawable);
}
