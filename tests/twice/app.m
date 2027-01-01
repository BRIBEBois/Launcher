// Opens the same extension again and again, the way the launcher opens a game beside itself, and sees what closing one
// run does to the next. A game that's opened again soon after Close must not be ended by the first run's clean-up.
@import UIKit;
#import <signal.h>
#import <unistd.h>

@interface NSExtension : NSObject
+ (instancetype)extensionWithIdentifier:(NSString *)identifier error:(NSError **)error;
- (void)beginExtensionRequestWithInputItems:(NSArray *)items completion:(void (^)(NSUUID *))done;
- (void)setRequestInterruptionBlock:(void (^)(NSUUID *))block;
- (void)setRequestCancellationBlock:(void (^)(NSUUID *, NSError *))block;
- (int)pidForRequestIdentifier:(NSUUID *)identifier;
- (void)_kill:(int)signal;
@end

static NSFileHandle *progress;
static void say(NSString *line) {
    line = [line stringByAppendingString:@"\n"];
    [progress writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
}

/// One run of the game.
@interface Run : NSObject
@property NSExtension *extension;
@property int pid;
@property BOOL ended;
@end
@implementation Run
- (BOOL)alive { return self.pid > 0 && getpgid(self.pid) > 0; }
@end

static Run *begin(NSString *name) {
    Run *run = [Run new];
    dispatch_semaphore_t up = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSError *error = nil;
        run.extension = [NSExtension extensionWithIdentifier:[NSBundle.mainBundle.bundleIdentifier stringByAppendingString:@".Game"] error:&error];
        if (!run.extension) { say([NSString stringWithFormat:@"%@: no extension (%@)", name, error]); dispatch_semaphore_signal(up); return; }
        __weak Run *weak = run;
        [run.extension setRequestInterruptionBlock:^(NSUUID *uuid) { weak.ended = YES; }];
        [run.extension setRequestCancellationBlock:^(NSUUID *uuid, NSError *e) { weak.ended = YES; }];
        NSExtensionItem *item = [NSExtensionItem new];
        item.userInfo = @{@"name": name};
        [run.extension beginExtensionRequestWithInputItems:@[item] completion:^(NSUUID *identifier) {
            if (identifier) run.pid = [run.extension pidForRequestIdentifier:identifier];
            dispatch_semaphore_signal(up);
        }];
    });
    if (dispatch_semaphore_wait(up, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC))) say([name stringByAppendingString:@": never started"]);
    say([NSString stringWithFormat:@"%@ runs as %d", name, run.pid]);
    return run;
}
static void hold(double seconds) { usleep((useconds_t)(seconds * 1e6)); }

static void check(void) {
    NSMutableArray *failed = [NSMutableArray array];
    // What the system's own call ends: the run it's asked on, or whichever started last
    Run *first = begin(@"First"), *second = begin(@"Second");
    say([NSString stringWithFormat:@"Two at once: %@, same object: %@", first.pid != second.pid ? @"yes" : @"NO", first.extension == second.extension ? @"YES" : @"no"]);
    hold(1);
    [first.extension _kill:SIGTERM];
    hold(1);
    say([NSString stringWithFormat:@"After asking the first to end: first %@, second %@", first.alive ? @"alive" : @"gone", second.alive ? @"alive" : @"gone"]);
    [second.extension _kill:SIGKILL];
    [first.extension _kill:SIGKILL];
    hold(1);
    say([NSString stringWithFormat:@"After both: first %@, second %@", first.alive ? @"alive" : @"gone", second.alive ? @"alive" : @"gone"]);

    // Close, Play again a second later, and the first run's late SIGKILL, like builds 20 to 29
    for (int round = 1; round <= 3; round++) {
        Run *old = begin([NSString stringWithFormat:@"Round %d, old", round]);
        hold(0.7);
        [old.extension _kill:SIGTERM];
        hold(1);
        BOOL gone = !old.alive;
        Run *new = begin([NSString stringWithFormat:@"Round %d, new", round]);
        hold(1);
        BOOL before = new.alive;
        [old.extension _kill:SIGKILL];
        hold(1);
        say([NSString stringWithFormat:@"Round %d: old %@, new %@ before the late kill and %@ after it", round, gone ? @"gone" : @"STILL THERE", before ? @"alive" : @"GONE", new.alive ? @"alive" : @"GONE"]);
        if (!new.alive) [failed addObject:[NSString stringWithFormat:@"Round %d: the late kill ended the new run", round]];
        // By process number, which is what the launcher does now
        errno = 0;
        int answer = kill(new.pid, SIGKILL);
        hold(0.5);
        say([NSString stringWithFormat:@"Round %d: ending the new one by its number: %d %s, %@", round, answer, answer ? strerror(errno) : "", new.alive ? @"STILL ALIVE" : @"gone"]);
    }
    say(failed.count ? [failed componentsJoinedByString:@"\n"] : @"The late kill left every new run alone");
    say(@"done");
    [@"1" writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/done"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

@interface Delegate : UIResponder <UIApplicationDelegate>
@property UIWindow *window;
@end
@implementation Delegate
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [UIViewController new];
    [self.window makeKeyAndVisible];
    NSString *file = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/progress.log"];
    [NSFileManager.defaultManager createFileAtPath:file contents:nil attributes:nil];
    progress = [NSFileHandle fileHandleForWritingAtPath:file];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ check(); });
    return YES;
}
@end
int main(int argc, char *argv[]) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"Delegate"); } }
