// A small game for the reopening test. It starts the way Unity's games do: no scenes, a Metal view, sound, and a picture
// for every frame.
@import UIKit;
@import Metal;
@import QuartzCore;
@import AVFoundation;

/// Who sent it somewhere else, and what its screen was told. Only the first times, because it's a lot.
static void why(NSString *what) {
    static int times;
    NSLog(@"GAME %@", what);
    if (times++ > 1) return;
    id scene = [UIApplication.sharedApplication.connectedScenes.anyObject valueForKey:@"_FBSScene"], settings = [scene valueForKey:@"settings"];
    printf("WHY front %s, reasons %s\n", [[settings valueForKey:@"foreground"] description].UTF8String, [[settings valueForKey:@"deactivationReasons"] description].UTF8String);
    for (NSString *line in NSThread.callStackSymbols) printf("WHY %s\n", [line stringByReplacingOccurrencesOfString:@"   " withString:@" "].UTF8String);
}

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
    return YES;
}
- (void)applicationDidBecomeActive:(UIApplication *)app {
    NSLog(@"GAME active");
    if (self.clock) return;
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
- (void)applicationWillResignActive:(UIApplication *)app { why(@"inactive"); }
- (void)applicationDidEnterBackground:(UIApplication *)app { why(@"background"); self.clock.paused = YES; }
- (void)applicationWillEnterForeground:(UIApplication *)app { NSLog(@"GAME foreground"); self.clock.paused = NO; }
- (void)applicationWillTerminate:(UIApplication *)app { NSLog(@"GAME will terminate"); }
- (void)draw {
    if (self.frames++ % 60 == 0) NSLog(@"GAME frame %d, state %ld", self.frames, (long)UIApplication.sharedApplication.applicationState);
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
