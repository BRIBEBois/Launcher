// A small game for the reopening test. It starts the way Unity's games do: no scenes, a Metal view, sound, and a picture
// for every frame.
@import UIKit;
@import Metal;
@import QuartzCore;
@import AVFoundation;

@interface Picture : UIView
@end
@implementation Picture
+ (Class)layerClass { return CAMetalLayer.class; }
@end

@interface Game : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@property Picture *picture;
@property id<MTLCommandQueue> queue;
@property AVAudioEngine *sound;
@property CADisplayLink *clock;
@property int frames;
@end
@implementation Game
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSLog(@"GAME launched, state %ld", (long)app.applicationState);
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *root = [UIViewController new];
    self.picture = [[Picture alloc] initWithFrame:UIScreen.mainScreen.bounds];
    root.view = self.picture;
    self.window.rootViewController = root;
    [self.window makeKeyAndVisible];
    [self measure];
    return YES;
}
/// Unity's games make their first picture as big as the screen, and end on the spot when that's nothing.
- (void)measure {
    CGSize size = UIScreen.mainScreen.bounds.size, window = self.window.bounds.size, fresh = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds].bounds.size;
    NSLog(@"GAME screen %@, window %@, a new one %@", NSStringFromCGSize(size), NSStringFromCGSize(window), NSStringFromCGSize(fresh));
    if (MIN(size.width, size.height) < 1 || MIN(window.width, window.height) < 1 || MIN(fresh.width, fresh.height) < 1) { NSLog(@"GAME has no size"); abort(); }
}
- (void)applicationDidBecomeActive:(UIApplication *)app {
    NSLog(@"GAME active");
    if (self.clock) return;
    [self measure];
    CAMetalLayer *layer = (id)self.picture.layer;
    layer.device = MTLCreateSystemDefaultDevice();
    layer.drawableSize = CGSizeMake(640, 360);
    self.queue = [layer.device newCommandQueue];
    self.sound = [AVAudioEngine new];
    NSError *error = nil;
    [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryAmbient error:&error];
    [AVAudioSession.sharedInstance setActive:YES error:&error];
    (void)self.sound.mainMixerNode;
    [self.sound startAndReturnError:&error];
    NSLog(@"GAME sound %@", error ?: @"on");
    self.clock = [CADisplayLink displayLinkWithTarget:self selector:@selector(draw)];
    [self.clock addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)applicationWillResignActive:(UIApplication *)app { NSLog(@"GAME inactive"); }
- (void)applicationDidEnterBackground:(UIApplication *)app { NSLog(@"GAME background"); self.clock.paused = YES; }
- (void)applicationWillEnterForeground:(UIApplication *)app { NSLog(@"GAME foreground"); self.clock.paused = NO; }
- (void)applicationWillTerminate:(UIApplication *)app { NSLog(@"GAME will terminate"); }
/// What the launcher's memory bar over this game says, for the test to read.
- (void)bar {
    NSString *words = @"no bar";
    NSMutableArray *seen = [NSMutableArray new];
    for (UIView *each in self.window.subviews) {
        [seen addObject:NSStringFromClass(each.class)];
        if ([each isKindOfClass:NSClassFromString(@"L2MemoryView") ?: NSNull.class]) words = [each valueForKey:@"words"];
    }
    NSString *file = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/bar.txt"];
    // The script says when to go back to the launcher, as if Home was pressed
    if ([NSFileManager.defaultManager removeItemAtPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/home.txt"] error:nil]) [NSNotificationCenter.defaultCenter postNotificationName:@"L2TestHome" object:nil];
    NSError *error = nil;
    [words writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:&error];
    if (self.frames % 180 == 0) NSLog(@"GAME bar “%@” over %@, %@ %@", words, [seen componentsJoinedByString:@" "], error.localizedDescription ?: @"written to", file);
}
- (void)draw {
    if (self.frames++ % 60 == 0) NSLog(@"GAME frame %d, state %ld", self.frames, (long)UIApplication.sharedApplication.applicationState);
    if (self.frames % 60 == 0) [self bar];
    id<CAMetalDrawable> drawable = [(CAMetalLayer *)self.picture.layer nextDrawable];
    if (!drawable) return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0.1, 0.4 + 0.3 * sin(self.frames / 20.0), 0.3, 1);
    id<MTLCommandBuffer> commands = [self.queue commandBuffer];
    [[commands renderCommandEncoderWithDescriptor:pass] endEncoding];
    [commands presentDrawable:drawable];
    [commands commit];
}
@end
int main(int argc, char *argv[]) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"Game"); } }
