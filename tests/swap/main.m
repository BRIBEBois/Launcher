// An app that turns into another one by starting itself again, the way a game gets the whole app. The launcher is red and
// the game is green, so a video of the screen shows what comes between them.
@import UIKit;
@import Darwin;

@interface _LSOpenConfiguration : NSObject
@property(nonatomic, copy) NSDictionary *frontBoardOptions;
@end
@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (void)openApplicationWithBundleIdentifier:(NSString *)identifier configuration:(_LSOpenConfiguration *)configuration completionHandler:(void (^)(BOOL, NSError *))done;
@end

static NSString *path(NSString *name) { return [NSHomeDirectory() stringByAppendingPathComponent:[@"Documents" stringByAppendingPathComponent:name]]; }
static NSString *word(NSString *name) { return [NSString stringWithContentsOfFile:path(name) encoding:NSUTF8StringEncoding error:nil] ?: @""; }
static void put(NSString *words, NSString *name) { [words writeToFile:path(name) atomically:YES encoding:NSUTF8StringEncoding error:nil]; }

@interface App : UIResponder <UIApplicationDelegate, UIWindowSceneDelegate>
@property(nonatomic) UIWindow *window;
@end
@implementation App { UIView *cover; int turn; }
- (UISceneConfiguration *)application:(UIApplication *)app configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *made = [[UISceneConfiguration alloc] initWithName:nil sessionRole:session.role];
    made.delegateClass = App.class;
    return made;
}
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    NSString *given = NSProcessInfo.processInfo.environment[@"WAY"];
    if (given.length) {   // the script's own start, so nothing of the last time counts
        for (NSString *old in @[@"done", @"error", @"up", @"states"]) [NSFileManager.defaultManager removeItemAtPath:path(old) error:nil];
        put(given, @"way");
        put(@"0", @"turn");
    }
    turn = word(@"turn").intValue;
    put([NSString stringWithFormat:@"%d", turn], @"up");
    BOOL game = turn % 2 == 1;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = game ? UIColor.greenColor : UIColor.redColor;
    self.window.rootViewController = root;
    cover = [[UIView alloc] initWithFrame:self.window.bounds];
    cover.backgroundColor = UIColor.blackColor;
    [root.view addSubview:cover];
    [self.window makeKeyAndVisible];
    [UIView animateWithDuration:0.3 delay:0.3 options:0 animations:^{ self->cover.alpha = 0; } completion:nil];
    // What iPhone thinks of the new one, and ways to get it to look again
    NSString *way = word(@"way");
    void (^note)(NSString *) = ^(NSString *when) {
        NSString *now = [NSString stringWithFormat:@"%d %@: screen %ld, app %ld; ", self->turn, when, (long)scene.activationState, (long)UIApplication.sharedApplication.applicationState];
        put([word(@"states") stringByAppendingString:now], @"states");
    };
    note(@"start");
    for (NSNumber *after in @[@0.3, @1, @2]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, after.doubleValue * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ note([after stringValue]); });
    if (turn > 0 && [way containsString:@"again"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        [[NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace] openApplicationWithBundleIdentifier:NSBundle.mainBundle.bundleIdentifier configuration:[NSClassFromString(@"_LSOpenConfiguration") new] completionHandler:^(BOOL worked, NSError *error) { note(worked ? @"asked again, yes" : @"asked again, no"); }];
    });
    if (turn > 0 && [way containsString:@"wake"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        [UIApplication.sharedApplication activateSceneSessionForRequest:[UISceneSessionActivationRequest requestWithSession:session] errorHandler:^(NSError *error) { note([@"wake: " stringByAppendingString:error.localizedDescription]); }];
    });
    if (turn >= 2) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ put(@"1", @"done"); }); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self leave]; });
}
- (void)leave {
    put([NSString stringWithFormat:@"%d", turn + 1], @"turn");
    NSString *way = word(@"way");
    if ([way containsString:@"black"]) {
        [UIView animateWithDuration:0.25 animations:^{ self->cover.alpha = 1; } completion:^(BOOL done) { [self go:way]; }];
    } else [self go:way];
}
- (void)go:(NSString *)way {
    void (^end)(void) = ^{
        if ([way containsString:@"exit"]) exit(0);
        kill(getpid(), SIGKILL);
    };
    _LSOpenConfiguration *configuration = [NSClassFromString(@"_LSOpenConfiguration") new];
    NSMutableDictionary *options = [NSMutableDictionary new];
    for (NSString *part in [way componentsSeparatedByString:@" "]) if ([part hasPrefix:@"__"]) options[part] = @YES;
    if (options.count) configuration.frontBoardOptions = options;
    LSApplicationWorkspace *workspace = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];
    int times = [way containsString:@"once"] ? 1 : 2;
    for (int i = 0; i < times; i++) {
        [workspace openApplicationWithBundleIdentifier:NSBundle.mainBundle.bundleIdentifier configuration:configuration completionHandler:^(BOOL worked, NSError *error) {
            if (error) put([NSString stringWithFormat:@"%@", error], @"error");
            if ([way containsString:@"later"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), end);
            else end();
        }];
    }
    if ([way containsString:@"now"]) end();
    if ([way containsString:@"soon"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), end);
}
@end
int main(int argc, char *argv[]) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"App"); } }
