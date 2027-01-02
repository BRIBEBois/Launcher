// Tries the menu and the TV filters from inside a game (engine/LiveContainer/Tweaks/L2Screen.m) on a picture drawn with
// Metal, the way real games draw. Checks where everything sits and what a tap reaches, and asks for pictures.
#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>
#import "L2Curtain.h"
#import "L2Film.h"
#import "L2Screen.h"
#import "L2Memory.h"

@interface GameView : UIView
@property(nonatomic) BOOL paused;
@property(nonatomic) BOOL quietly;  // shows its pictures without asking through its work, as some games do
@property(nonatomic) BOOL plain;   // draws one colour straight into the picture, which most games' screens are set up for
@end
@implementation GameView {
    BOOL plain;
    id<MTLDevice> gpu;
    id<MTLCommandQueue> queue;
    CADisplayLink *link;
    id<MTLBuffer> frame;
    CGSize drawn;
}
+ (Class)layerClass { return CAMetalLayer.class; }
- (BOOL)paused { return link.paused; }
- (void)setPaused:(BOOL)on { link.paused = on; }
- (BOOL)plain { return plain; }
- (void)setPlain:(BOOL)on { plain = on; ((CAMetalLayer *)self.layer).framebufferOnly = on; }

- (instancetype)initWithFrame:(CGRect)rect {
    if ((self = [super initWithFrame:rect])) {
        gpu = MTLCreateSystemDefaultDevice();
        queue = [gpu newCommandQueue];
        CAMetalLayer *layer = (CAMetalLayer *)self.layer;
        layer.device = gpu;
        layer.pixelFormat = MTLPixelFormatRGBA8Unorm;
        layer.framebufferOnly = NO;   // it copies into the picture. Most games draw into it instead, which leaves this on
        layer.opaque = YES;
        layer.contentsScale = UIScreen.mainScreen.scale;
        link = [CADisplayLink displayLinkWithTarget:self selector:@selector(draw)];
        link.preferredFrameRateRange = CAFrameRateRangeMake(10, 30, 20);
        [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    return self;
}

/// A street at dusk with a map, money and buttons, so it shows how well small things can still be read.
- (void)paint:(CGSize)size {
    NSUInteger row = ((NSUInteger)size.width * 4 + 255) / 256 * 256;
    frame = [gpu newBufferWithLength:row * (NSUInteger)size.height options:MTLResourceStorageModeShared];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(frame.contents, size.width, size.height, 8, row, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextTranslateCTM(c, 0, size.height);
    CGContextScaleCTM(c, 1, -1);
    UIGraphicsPushContext(c);
    CGFloat w = size.width, h = size.height, u = MIN(w, h) / 440;
    NSArray *sky = @[(id)[UIColor colorWithRed:0.10 green:0.14 blue:0.42 alpha:1].CGColor, (id)[UIColor colorWithRed:0.86 green:0.40 blue:0.45 alpha:1].CGColor, (id)[UIColor colorWithRed:1 green:0.74 blue:0.42 alpha:1].CGColor];
    CGGradientRef blend = CGGradientCreateWithColors(space, (__bridge CFArrayRef)sky, NULL);
    CGContextDrawLinearGradient(c, blend, CGPointZero, CGPointMake(0, h * 0.66), kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(blend);
    for (int i = 0; i < 9; i++) {
        CGFloat tall = h * (0.22 + 0.13 * ((i * 7) % 4) / 3.0), x = w * i / 9;
        [[UIColor colorWithRed:0.16 + 0.05 * (i % 3) green:0.17 blue:0.30 alpha:1] setFill];
        UIRectFill(CGRectMake(x, h * 0.68 - tall, w / 9 - 4 * u, tall));
        [[UIColor colorWithRed:1 green:0.86 blue:0.45 alpha:1] setFill];
        for (int y = 0; y < 4; y++) for (int n = 0; n < 3; n++) if ((i + y * 2 + n) % 3) UIRectFill(CGRectMake(x + (14 + n * 24) * u, h * 0.68 - tall + (14 + y * 24) * u, 12 * u, 14 * u));
    }
    [[UIColor colorWithRed:0.18 green:0.19 blue:0.22 alpha:1] setFill];
    UIRectFill(CGRectMake(0, h * 0.68, w, h * 0.32));
    [UIColor.whiteColor setFill];
    for (int i = 0; i < 8; i++) UIRectFill(CGRectMake(w * (i + 0.2) / 8, h * 0.83, w / 14, 7 * u));
    [[UIColor colorWithRed:0.85 green:0.16 blue:0.18 alpha:1] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.52, h * 0.70, 150 * u, 46 * u) cornerRadius:14 * u] fill];
    NSDictionary *big = @{NSFontAttributeName: [UIFont boldSystemFontOfSize:22 * u], NSForegroundColorAttributeName: [UIColor colorWithRed:0.4 green:1 blue:0.5 alpha:1]};
    NSDictionary *small = @{NSFontAttributeName: [UIFont systemFontOfSize:13 * u weight:UIFontWeightMedium], NSForegroundColorAttributeName: UIColor.whiteColor};
    [@"$1,250" drawAtPoint:CGPointMake(w * 0.80, h * 0.10) withAttributes:big];
    [@"Meet Benji at the motel" drawAtPoint:CGPointMake(w * 0.70, h * 0.17) withAttributes:small];
    [@"Day 3, 6:42 PM" drawAtPoint:CGPointMake(w * 0.46, h * 0.06) withAttributes:small];
    [[UIColor colorWithWhite:1 alpha:0.35] setFill];
    for (int i = 0; i < 3; i++) [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(w * 0.84 + (i % 2) * 58 * u - 30 * u, h * 0.62 + i * 40 * u, 48 * u, 48 * u)] fill];
    UIGraphicsPopContext();
    CGContextRelease(c);
    CGColorSpaceRelease(space);
    drawn = size;
}

- (void)draw {
    CAMetalLayer *layer = (CAMetalLayer *)self.layer;
    CGSize size = CGSizeMake(floor(self.bounds.size.width * layer.contentsScale), floor(self.bounds.size.height * layer.contentsScale));
    if (size.width < 8) return;
    if (!CGSizeEqualToSize(size, drawn)) { layer.drawableSize = size; [self paint:size]; }
    id<CAMetalDrawable> next = [layer nextDrawable];
    if (!next) return;
    id<MTLCommandBuffer> work = [queue commandBuffer];
    if (self.plain) {
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = next.texture;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(1, 0.5, 0, 1);
        [[work renderCommandEncoderWithDescriptor:pass] endEncoding];
        if (self.quietly) [work addScheduledHandler:^(id<MTLCommandBuffer> done) { [next present]; }];
        else [work presentDrawable:next];
        [work commit];
        return;
    }
    id<MTLBlitCommandEncoder> copy = [work blitCommandEncoder];
    [copy copyFromBuffer:frame sourceOffset:0 sourceBytesPerRow:((NSUInteger)size.width * 4 + 255) / 256 * 256 sourceBytesPerImage:0
              sourceSize:MTLSizeMake(size.width, size.height, 1) toTexture:next.texture destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [copy endEncoding];
    [work presentDrawable:next];
    [work commit];
}
@end

/// A full screen that stays the way the phone is held.
@interface PlainScreen : UIViewController
@property(nonatomic) UIInterfaceOrientationMask way;
@end
@implementation PlainScreen
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return self.way; }
@end

@interface GameScreen : UIViewController
@property(nonatomic) UIInterfaceOrientationMask way;
@end
@implementation GameScreen
- (void)loadView { self.view = [[GameView alloc] initWithFrame:UIScreen.mainScreen.bounds]; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return self.way; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
@end

@interface Tests : UIResponder <UIApplicationDelegate, UIWindowSceneDelegate>
@property(nonatomic) UIWindow *window;
@end

static NSMutableArray<NSString *> *failures;
static int passed, checked;

@implementation Tests {
    GameScreen *screen;
    UIButton *house;
    L2GameMenu *menu;
    NSString *way;
}

- (UISceneConfiguration *)application:(UIApplication *)app configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *made = [[UISceneConfiguration alloc] initWithName:nil sessionRole:session.role];
    made.delegateClass = Tests.class;
    return made;
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    failures = [NSMutableArray new];
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    screen = [GameScreen new];
    screen.way = UIInterfaceOrientationMaskLandscapeRight;
    self.window.rootViewController = screen;
    [self.window makeKeyAndVisible];
    UIButtonConfiguration *look = UIButtonConfiguration.filledButtonConfiguration;
    look.image = [UIImage systemImageNamed:@"house.fill"];
    look.baseBackgroundColor = [UIColor colorWithWhite:0.08 alpha:0.85];
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    house = [UIButton buttonWithConfiguration:look primaryAction:nil];
    house.bounds = CGRectMake(0, 0, 42, 42);
    house.layer.zPosition = 1000;
    [self.window addSubview:house];
    menu = [[L2GameMenu alloc] initWithButton:house];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ [self run]; });
}

- (NSURL *)docs { return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject; }

- (void)log:(NSString *)words {
    NSURL *file = [self.docs URLByAppendingPathComponent:@"progress.log"];
    NSMutableData *all = [NSMutableData dataWithContentsOfURL:file] ?: [NSMutableData new];
    [all appendData:[[words stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
    [all writeToURL:file atomically:YES];
}

- (void)on:(void (^)(void))work { dispatch_sync(dispatch_get_main_queue(), work); }
- (void)wait:(double)seconds { [NSThread sleepForTimeInterval:seconds]; }

- (void)snap:(NSString *)name {
    NSURL *file = [self.docs URLByAppendingPathComponent:@"snap-request"];
    [[NSString stringWithFormat:@"tv-%@-%@", way, name] writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
    for (int i = 0; i < 160 && [NSFileManager.defaultManager fileExistsAtPath:file.path]; i++) [self wait:0.25];
}

- (void)expect:(BOOL)fine or:(NSString *)problem {
    checked++;
    if (fine) { passed++; return; }
    NSString *whole = [NSString stringWithFormat:@"%@ %@: %@", UIDevice.currentDevice.name, way, problem];
    [failures addObject:whole];
    [self log:[@"PROBLEM " stringByAppendingString:whole]];
}

- (NSArray<UIControl *> *)controlsIn:(UIView *)view {
    NSMutableArray *found = [NSMutableArray new];
    for (UIView *each in view.subviews) {
        if ([each isKindOfClass:UIControl.class]) [found addObject:each];
        else [found addObjectsFromArray:[self controlsIn:each]];
    }
    return found;
}

/// Every button is on screen, big enough, clear of the others, and gets its own taps.
- (void)checkCard:(NSString *)what buttons:(NSUInteger)count {
    UIWindow *window = self.window;
    CGRect safe = CGRectInset(UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets), -0.5, -0.5);
    CGRect card = [menu.card convertRect:menu.card.bounds toView:window];
    [self expect:menu.isOpen or:[what stringByAppendingString:@" isn't open"]];
    [self expect:CGRectContainsRect(safe, card) or:[NSString stringWithFormat:@"%@ runs off the screen: %@ in %@", what, NSStringFromCGRect(card), NSStringFromCGRect(safe)]];
    NSArray<UIControl *> *all = [self controlsIn:menu.card];
    [self expect:all.count == count or:[NSString stringWithFormat:@"%@ has %lu buttons, not %lu", what, (unsigned long)all.count, (unsigned long)count]];
    for (UIControl *one in all) {
        CGRect place = [one convertRect:one.bounds toView:window];
        NSString *name = one.accessibilityLabel ?: @"a button";
        [self expect:CGRectContainsRect(CGRectInset(card, -0.5, -0.5), place) or:[name stringByAppendingString:@" sticks out of the menu"]];
        [self expect:place.size.width >= 44 && place.size.height >= 44 or:[name stringByAppendingString:@" is too small"]];
        UIView *hit = [window hitTest:CGPointMake(CGRectGetMidX(place), CGRectGetMidY(place)) withEvent:nil];
        [self expect:hit == one || [hit isDescendantOfView:one] or:[name stringByAppendingString:@" doesn't get its own taps"]];
        for (UIControl *other in all) if (other != one) {
            [self expect:!CGRectIntersectsRect(CGRectInset(place, 0.5, 0.5), [other convertRect:other.bounds toView:window]) or:[NSString stringWithFormat:@"%@ and %@ overlap", name, other.accessibilityLabel]];
        }
    }
}

- (UIButton *)button:(NSString *)label {
    for (UIControl *one in [self controlsIn:menu.card]) if ([one.accessibilityLabel isEqualToString:label] || ([one isKindOfClass:UIButton.class] && [[(UIButton *)one currentTitle] isEqualToString:label])) return (UIButton *)one;
    return nil;
}

- (void)place:(CGPoint)share {
    UIWindow *window = self.window;
    CGRect area = CGRectInset(UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets), 27, 27);
    house.center = CGPointMake(CGRectGetMinX(area) + share.x * area.size.width, CGRectGetMinY(area) + share.y * area.size.height);
}

- (void)turn:(UIInterfaceOrientationMask)mask name:(NSString *)name {
    way = name;
    [self on:^{
        self->screen.way = mask;
        [self->screen setNeedsUpdateOfSupportedInterfaceOrientations];
        [self.window.windowScene requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:mask] errorHandler:^(NSError *error) {}];
    }];
    for (int i = 0; i < 40; i++) {
        __block BOOL there = NO;
        [self on:^{ CGSize size = self.window.bounds.size; there = (size.width > size.height) == (mask != UIInterfaceOrientationMaskPortrait); }];
        if (there) break;
        [self wait:0.25];
    }
    [self wait:1.5];
}

static double tone, toneStep;
static BOOL toneWhole, toneApart;   // whole numbers instead of fractions, and each side in a buffer of its own
static OSStatus hum(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data) {
    for (UInt32 i = 0; i < frames; i++, tone += toneStep) {
        float now = 0.05f * sin(tone);
        for (UInt32 n = 0; n < data->mNumberBuffers; n++) for (UInt32 side = 0; side < (toneApart ? 1 : 2); side++) {
            UInt32 at = toneApart ? i : i * 2 + side;
            if (toneWhole) ((SInt16 *)data->mBuffers[n].mData)[at] = (SInt16)lrintf(now * 32767);
            else ((float *)data->mBuffers[n].mData)[at] = now;
        }
    }
    return noErr;
}

/// A tone through the same kind of output games use. It's started the way a game does it, so this also tries the part
/// that remembers a game's outputs (L2FilmInit).
- (AudioUnit)startSound:(double)rate whole:(BOOL)whole apart:(BOOL)apart {
    AudioComponentDescription want = { kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple, 0, 0 };
    AudioUnit unit = NULL;
    AudioComponent kind = AudioComponentFindNext(NULL, &want);
    if (!kind || AudioComponentInstanceNew(kind, &unit) != noErr) return NULL;
    toneStep = 2 * M_PI * 440 / rate; toneWhole = whole; toneApart = apart;
    UInt32 one = whole ? 2 : 4, frame = apart ? one : one * 2;
    AudioStreamBasicDescription form = { rate, kAudioFormatLinearPCM, (whole ? kAudioFormatFlagIsSignedInteger : kAudioFormatFlagIsFloat) | kAudioFormatFlagIsPacked | (apart ? kAudioFormatFlagIsNonInterleaved : 0),
        frame, 1, frame, 2, one * 8, 0 };
    AURenderCallbackStruct call = { hum, NULL };
    AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &form, sizeof(form));
    AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &call, sizeof(call));
    return AudioUnitInitialize(unit) == noErr && AudioOutputUnitStart(unit) == noErr ? unit : NULL;
}

- (AudioUnit)startSound { return [self startSound:44100 whole:NO apart:YES]; }

// What iPhone hands to someone listening in
static struct { UInt32 buffers, sides, bytes, frames, pieces; double sent, off, worst; uint64_t start; double next; } listened;
static OSStatus listenIn(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data) {
    if (!(*flags & kAudioUnitRenderAction_PostRender) || bus != 0) return noErr;
    listened.buffers = data->mNumberBuffers; listened.sides = data->mBuffers[0].mNumberChannels; listened.bytes = data->mBuffers[0].mDataByteSize; listened.frames = frames;
    if (!listened.start) listened.start = time->mHostTime;
    listened.pieces++;
    listened.sent = CMTimeGetSeconds(CMClockMakeHostTimeFromSystemUnits(time->mHostTime)) - CMTimeGetSeconds(CMClockMakeHostTimeFromSystemUnits(listened.start));
    double off = fabs(listened.sent - listened.next / (toneStep > 0 ? 2 * M_PI * 440 / toneStep : 1));
    listened.worst = MAX(listened.worst, off);
    listened.next += frames;
    return noErr;
}

static NSString *formName(AudioStreamBasicDescription f) {
    return [NSString stringWithFormat:@"%.0f Hz, %u sides, %u bits, %@%@", f.mSampleRate, (unsigned)f.mChannelsPerFrame, (unsigned)f.mBitsPerChannel, f.mFormatFlags & kAudioFormatFlagIsFloat ? @"fractions" : @"whole numbers",
        f.mFormatFlags & kAudioFormatFlagIsNonInterleaved ? @", apart" : @""];
}

/// How much of a film's sound isn't the tone that was played, in pieces of a fiftieth of a second: the average, the worst
/// one, and how many are more than a hundredth off.
- (NSString *)purityOf:(NSURL *)file clean:(BOOL *)clean {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    AVURLAsset *film = [AVURLAsset assetWithURL:file];
    AVAssetTrack *track = [film tracksWithMediaType:AVMediaTypeAudio].firstObject;
#pragma clang diagnostic pop
    *clean = NO;
    AVAssetReader *reader = track ? [AVAssetReader assetReaderWithAsset:film error:nil] : nil;
    if (!reader) return @"no sound";
    AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000,
        AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO}];
    [reader addOutput:output];
    [reader startReading];
    NSMutableData *all = [NSMutableData new];
    for (CMSampleBufferRef piece; (piece = [output copyNextSampleBuffer]); CFRelease(piece)) {
        CMBlockBufferRef block = CMSampleBufferGetDataBuffer(piece);
        size_t size = block ? CMBlockBufferGetDataLength(block) : 0, before = all.length;
        all.length = before + size;
        if (size) CMBlockBufferCopyDataBytes(block, 0, size, (char *)all.mutableBytes + before);
    }
    const float *x = all.bytes;
    NSInteger count = all.length / 4, wide = 960, edge = 48000 * 2 / 5, bad = 0, seen = 0;
    double sum = 0, worst = 0, loudness = 0;
    for (NSInteger from = edge; from + wide < count - edge; from += wide, seen++) {
        // The best fitting tone of 440 Hz, and what's left without it
        double ss = 0, cc = 0, sc = 0, xs = 0, xc = 0, xx = 0;
        for (NSInteger i = 0; i < wide; i++) {
            double s = sin(2 * M_PI * 440 * i / 48000), c = cos(2 * M_PI * 440 * i / 48000), v = x[from + i];
            ss += s * s; cc += c * c; sc += s * c; xs += v * s; xc += v * c; xx += v * v;
        }
        double det = ss * cc - sc * sc, a = (xs * cc - xc * sc) / det, b = (xc * ss - xs * sc) / det;
        double left = xx > 1e-7 ? MAX(0, (xx - a * xs - b * xc) / xx) : 1;
        sum += left; worst = MAX(worst, left); loudness += sqrt(a * a + b * b);
        if (left > 0.01) bad++;
    }
    *clean = seen > 50 && bad * 50 <= seen;
    return [NSString stringWithFormat:@"%.2f s, %.3f%% isn't the tone, %.1f%% in the worst piece, %ld of %ld pieces are off, loudness %.3f", count / 48000.0, seen ? sum / seen * 100 : 0, worst * 100, (long)bad, (long)seen, seen ? loudness / seen : 0];
}

/// Films a tone in every form games send their sound in, and listens to what's in the film.
- (void)sounds {
    L2FilmInit();
    NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"sounds"];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    [self on:^{ ((GameView *)self->screen.view).plain = YES; }];
    struct { double rate; BOOL whole, apart; } forms[] = { { 44100, NO, YES }, { 48000, NO, NO }, { 48000, YES, NO }, { 24000, YES, NO }, { 24000, NO, NO }, { 44100, YES, NO } };
    for (int i = 0; i < 6; i++) {
        NSString *name = [NSString stringWithFormat:@"%.0f Hz %@%@", forms[i].rate, forms[i].whole ? @"whole numbers" : @"fractions", forms[i].apart ? @" apart" : @""];
        __block AudioUnit unit = NULL;
        double rate = forms[i].rate;
        BOOL whole = forms[i].whole, apart = forms[i].apart;
        [self on:^{ unit = [self startSound:rate whole:whole apart:apart]; }];
        if (!unit) { [self log:[name stringByAppendingString:@": this machine has no sound"]]; continue; }
        [self wait:0.7];
        AudioStreamBasicDescription in = {0}, out = {0};
        UInt32 size = sizeof(in);
        AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &in, &size);
        size = sizeof(out);
        AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &out, &size);
        memset(&listened, 0, sizeof(listened));
        AudioUnitAddRenderNotify(unit, listenIn, NULL);
        [self wait:1.5];
        AudioUnitRemoveRenderNotify(unit, listenIn, NULL);
        [self log:[NSString stringWithFormat:@"%@: the game sends %@; the output is %@", name, formName(in), formName(out)]];
        [self log:[NSString stringWithFormat:@"%@: a listener gets %u buffers of %u sides, %u bytes for %u frames, %.0f frames a second, its times %.2f ms off at most", name, (unsigned)listened.buffers, (unsigned)listened.sides, (unsigned)listened.bytes,
            (unsigned)listened.frames, listened.sent > 0 ? (listened.next - listened.frames) / listened.sent : 0, listened.worst * 1000]];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSString *said = nil;
        [self on:^{ [L2Film.shared startIn:folder game:@"test.app" title:@"Test" style:^{ return L2TVNormal; } started:^(BOOL ok) { dispatch_semaphore_signal(done); }]; }];
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC));
        [self wait:4];
        [self on:^{ [L2Film.shared stop:^(NSString *note) { said = note; dispatch_semaphore_signal(done); }]; }];
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
        AudioOutputUnitStop(unit);
        AudioComponentInstanceDispose(unit);
        for (NSURL *file in [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil]) {
            if ([file.pathExtension isEqualToString:@"mp4"]) {
                BOOL clean = NO;
                NSString *found = [self purityOf:file clean:&clean];
                [self log:[NSString stringWithFormat:@"%@: %@ %@", name, clean ? @"CLEAN" : @"DISTORTED", found]];
                [self expect:clean or:[NSString stringWithFormat:@"%@: the film's sound is distorted: %@", name, found]];
            }
            [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        }
        if (![said hasPrefix:@"Saved"]) [self expect:NO or:[NSString stringWithFormat:@"%@: the recording ended with: %@", name, said]];
        if ([L2Film.shared respondsToSelector:NSSelectorFromString(@"soundNote")]) [self log:[NSString stringWithFormat:@"%@: %@", name, [L2Film.shared valueForKey:@"soundNote"]]];
    }
    [self on:^{ ((GameView *)self->screen.view).plain = NO; }];
}

/// Records a few seconds with and without a filter, then opens the films and looks at them.
- (void)films {
    __block BOOL loud = NO;
    __block AudioUnit playing = NULL;
    L2FilmInit();
    [self on:^{
        playing = [self startSound];
        loud = playing != NULL;
        // Games also start outputs they soon throw away, and a recording mustn't go near one of those
        AudioUnit gone = [self startSound];
        if (gone) { AudioOutputUnitStop(gone); AudioComponentInstanceDispose(gone); }
    }];
    [self log:loud ? @"sound is on" : @"this machine has no sound"];
    [self wait:1];
    double heard = tone;
    [self wait:0.5];
    if (tone == heard) { loud = NO; [self log:@"the sound output never asks for anything"]; }
    NSURL *folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"films"];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSNumber *style in @[@(L2TVNormal), @(L2TVArcade), @(L2TVTape), @(L2TVPocket), @-1, @(-1 - L2TVArcade), @(-1 - L2TVPocket), @-100]) {
        BOOL plain = style.integerValue < 0, quietly = style.integerValue == -100;
        L2TVStyle filter = quietly ? L2TVNormal : plain ? (L2TVStyle)(-1 - style.integerValue) : (L2TVStyle)style.integerValue;
        NSString *name = quietly ? @"Shown quietly" : !plain ? L2TVName(filter) : filter == L2TVNormal ? @"One colour" : [@"One colour " stringByAppendingString:L2TVName(filter)];
        [self on:^{ ((GameView *)self->screen.view).plain = plain; ((GameView *)self->screen.view).quietly = quietly; }];
        [self wait:0.3];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block BOOL works = NO;
        __block NSString *said = nil;
        [self on:^{
            [L2Film.shared startIn:folder game:@"test.app" title:@"Test" style:^{ return filter; } started:^(BOOL ok) { works = ok; dispatch_semaphore_signal(done); }];
        }];
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC));
        [self expect:works or:[NSString stringWithFormat:@"%@: the recording didn't start: %@", name, L2Film.shared.trouble]];
        [self wait:3];
        [self on:^{ [L2Film.shared stop:^(NSString *note) { said = note; dispatch_semaphore_signal(done); }]; }];
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
        [self expect:[said hasPrefix:@"Saved to Recordings"] or:[NSString stringWithFormat:@"%@: the recording ended with: %@", name, said]];
        NSMutableArray<NSURL *> *found = [NSMutableArray new];
        for (NSURL *file in [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil]) if ([file.pathExtension isEqualToString:@"mp4"]) [found addObject:file];
        [self expect:found.count == 1 or:[NSString stringWithFormat:@"%@: %lu films in the folder", name, (unsigned long)found.count]];
        if (!found.count) continue;
        NSURL *note = [found[0].URLByDeletingPathExtension URLByAppendingPathExtension:@"json"];
        [self expect:[NSData dataWithContentsOfURL:note].length > 10 or:[name stringByAppendingString:@": the film has no note"]];
        AVURLAsset *film = [AVURLAsset assetWithURL:found[0]];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        AVAssetTrack *picture = [film tracksWithMediaType:AVMediaTypeVideo].firstObject;
        NSUInteger sounds = [film tracksWithMediaType:AVMediaTypeAudio].count;
        double seconds = CMTimeGetSeconds(film.duration);
        CGSize size = CGSizeApplyAffineTransform(picture.naturalSize, picture.preferredTransform);
        AVAssetImageGenerator *look = [AVAssetImageGenerator assetImageGeneratorWithAsset:film];
        CGImageRef frame = [look copyCGImageAtTime:CMTimeMakeWithSeconds(1, 600) actualTime:NULL error:nil];
#pragma clang diagnostic pop
        [self log:[NSString stringWithFormat:@"%@: %.1f s, %@, %.0f pictures a second, %lu sound", name, seconds, NSStringFromCGSize(size), picture.nominalFrameRate, (unsigned long)sounds]];
        [self expect:seconds > 2 && seconds < 6 or:[NSString stringWithFormat:@"%@: the film is %.1f seconds long", name, seconds]];
        [self expect:size.width > size.height or:[name stringByAppendingString:@": the film of a sideways game is upright"]];
        if (loud) [self expect:sounds == 1 or:[name stringByAppendingString:@": the film has no sound"]];
        [self expect:frame != NULL or:[name stringByAppendingString:@": the film can't be played"]];
        if (frame && plain) {
            // One colour has to stay one colour from side to side, or the filter's fine lines are beating into wide bands
            size_t w = CGImageGetWidth(frame), h = CGImageGetHeight(frame);
            CGImageRef middle = CGImageCreateWithImageInRect(frame, CGRectMake(w / 4, h / 4, w / 2, h / 2));
            UInt8 columns[48 * 4] = {0};
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGContextRef small = CGBitmapContextCreate(columns, 48, 1, 8, 48 * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
            CGContextSetInterpolationQuality(small, kCGInterpolationHigh);
            CGContextDrawImage(small, CGRectMake(0, 0, 48, 1), middle);
            int most = 0;
            for (int part = 0; part < 3; part++) {
                int low = 255, high = 0;
                for (int i = 1; i < 47; i++) { low = MIN(low, columns[i * 4 + part]); high = MAX(high, columns[i * 4 + part]); }
                most = MAX(most, high - low);
            }
            [self log:[NSString stringWithFormat:@"%@: the colour changes by %d of 255 from side to side", name, most]];
            [self expect:most < 12 or:[NSString stringWithFormat:@"%@: the film has bands in it, %d of 255 apart", name, most]];
            CGContextRelease(small);
            CGColorSpaceRelease(space);
            CGImageRelease(middle);
        }
        if (frame) {
            UIImage *image = [UIImage imageWithCGImage:frame];
            __block UIImageView *shown = nil;
            [self on:^{
                shown = [[UIImageView alloc] initWithFrame:self.window.bounds];
                shown.image = image;
                shown.contentMode = UIViewContentModeScaleAspectFit;
                shown.backgroundColor = UIColor.blueColor;
                shown.layer.zPosition = 5000;
                [self.window addSubview:shown];
            }];
            [self wait:0.4];
            [self snap:[@"film-" stringByAppendingString:[name stringByReplacingOccurrencesOfString:@" " withString:@"-"]]];
            [self on:^{ [shown removeFromSuperview]; }];
            CGImageRelease(frame);
        }
        [NSFileManager.defaultManager removeItemAtURL:found[0] error:nil];
        [NSFileManager.defaultManager removeItemAtURL:note error:nil];
    }
    // Nothing to film: it has to say why, and leave nothing behind
    __block BOOL still = YES;
    dispatch_semaphore_t told = dispatch_semaphore_create(0);
    [self on:^{
        ((GameView *)self->screen.view).paused = YES;
        [L2Film.shared startIn:folder game:@"test.app" title:@"Test" style:^{ return L2TVNormal; } started:^(BOOL ok) { still = ok; dispatch_semaphore_signal(told); }];
    }];
    dispatch_semaphore_wait(told, dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC));
    [self expect:!still && L2Film.shared.trouble.length && !L2Film.shared.running or:@"a recording with no pictures in it didn't say so"];
    [self log:[@"no pictures: " stringByAppendingString:L2Film.shared.trouble ?: @"?"]];
    [self on:^{ ((GameView *)self->screen.view).paused = NO; ((GameView *)self->screen.view).plain = NO; }];
    [self wait:0.5];
    [self expect:[NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil].count == 0 or:@"recording left files behind"];
    // Two outputs playing at once would share one tone here and spoil it for the sound checks that come next
    if (playing) { AudioOutputUnitStop(playing); AudioComponentInstanceDispose(playing); }
}

/// The change from the launcher to a game, as a strip of frames.
- (void)curtain {
    __block NSMutableArray<UIImage *> *frames = [NSMutableArray new];
    __block UIViewController *game = nil;
    __block double asked = 0, there = 0;
    __block CGSize size = CGSizeZero;
    void (^take)(void) = ^{
        [frames addObject:[[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [self.window drawViewHierarchyInRect:(CGRect){CGPointZero, size} afterScreenUpdates:NO];
        }]];
    };
    [self on:^{
        size = CGSizeMake(self.window.bounds.size.width / 3, self.window.bounds.size.height / 3);
        take();
        PlainScreen *plain = [PlainScreen new];
        plain.way = self->screen.way;
        game = plain;
        game.modalPresentationStyle = UIModalPresentationFullScreen;
        game.view.backgroundColor = UIColor.blackColor;
        UILabel *title = [[UILabel alloc] initWithFrame:game.view.bounds];
        title.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        title.text = @"THE GAME";
        title.textColor = UIColor.whiteColor;
        title.font = [UIFont boldSystemFontOfSize:60];
        title.textAlignment = NSTextAlignmentCenter;
        [game.view addSubview:title];
        asked = CACurrentMediaTime();
        L2Curtain *curtain = [L2Curtain over:self.window];
        [self->screen presentViewController:game animated:NO completion:^{ there = CACurrentMediaTime(); [curtain lift]; }];
    }];
    for (int i = 0; i < 7; i++) { [self wait:0.07]; [self on:take]; }
    [self wait:0.8];
    [self on:^{
        take();
        [self expect:there > 0 && there - asked < 0.2 or:[NSString stringWithFormat:@"the game's screen came %.2f seconds late", there - asked]];
        for (UIView *view in self.window.subviews) [self expect:![view isKindOfClass:L2Curtain.class] or:@"the curtain is still there"];
        UIGraphicsImageRenderer *strip = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size.width * 3 + 8, size.height * 3 + 8)];
        UIImageView *shown = [[UIImageView alloc] initWithFrame:game.view.bounds];
        shown.image = [strip imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [frames enumerateObjectsUsingBlock:^(UIImage *frame, NSUInteger n, BOOL *stop) { [frame drawAtPoint:CGPointMake((n % 3) * (size.width + 4), (n / 3) * (size.height + 4))]; }];
        }];
        shown.backgroundColor = UIColor.darkGrayColor;
        shown.contentMode = UIViewContentModeScaleAspectFit;
        [game.view addSubview:shown];
    }];
    [self wait:0.3];
    [self snap:@"curtain"];
    [self on:^{ [game dismissViewControllerAnimated:NO completion:nil]; }];
    [self wait:0.5];
    // And the one before the launcher starts itself again as a game: black first, and then it always goes on
    __block int went = 0;
    __block NSDate *pressed = nil;
    __block double took = 0;
    [self on:^{ pressed = [NSDate date]; }];
    [L2Curtain closeThen:^{ went++; took = -pressed.timeIntervalSinceNow; }];   // from another thread, as the launcher may
    [self wait:1];
    [self on:^{
        UIView *cover = self.window.subviews.lastObject;
        [self expect:went == 1 && took > 0.2 && took < 0.8 or:[NSString stringWithFormat:@"it went on %d times, after %.2f s", went, took]];
        [self expect:[cover isKindOfClass:L2Curtain.class] && cover.alpha == 1 && CGRectEqualToRect(cover.frame, self.window.bounds) or:@"the screen isn't black before the app starts again"];
        [self expect:[self.window hitTest:CGPointMake(200, 200) withEvent:nil] == cover or:@"something under the black can still be pressed"];
        [cover removeFromSuperview];
    }];
}

/// How much memory the game uses, at the top of its screen.
- (void)memories {
    __block L2MemoryView *shown;
    __block BOOL asked = NO;
    const uint64_t gig = 1ull << 30;
    [self on:^{
        self->menu.showMemory = ^(BOOL show) { asked = show; };
        [self place:CGPointMake(0, 0.3)];
        [self->menu open];
    }];
    [self wait:0.4];
    [self on:^{ [[self button:@"Memory"] sendActionsForControlEvents:UIControlEventTouchUpInside]; }];
    [self wait:0.4];
    [self on:^{
        [self expect:asked && !self->menu.isOpen or:@"Memory in the menu didn't ask for the memory bar"];
        L2Memory now = L2MemoryNow();
        [self expect:now.used > 5000000 && now.used < 4 * gig && now.most >= now.used or:[NSString stringWithFormat:@"this app uses %llu bytes, at most %llu", now.used, now.most]];
        self->menu.memory = YES;
        self->menu.top = shown = [L2MemoryView new];
        self->menu.style = L2TVArcade;
        [shown show:now];
        [shown keepIn:self.window];
        [self expect:![shown.words containsString:@" of "] or:[@"without a limit it says " stringByAppendingString:shown.words]];
    }];
    [self wait:0.5];
    struct { double used, limit; NSString *words, *name; } steps[] = {
        {3.4231, 6.499, @"3.42 of 6.5 GB   Peak 3.42", @"memory"}, {5.61, 6.499, @"5.61 of 6.5 GB   Peak 5.61", @"memory-filling"},
        {7.71, 7.999, @"7.71 of 8.0 GB   Peak 7.71", @"memory-full"}, {0.256, 7.999, @"0.26 of 8.0 GB   Peak 7.71", nil}};
    for (int i = 0; i < 4; i++) {
        NSString *words = steps[i].words, *name = steps[i].name;
        L2Memory memory = { .used = steps[i].used * gig, .most = steps[i].used * gig, .limit = steps[i].limit * gig };
        [self on:^{ [shown show:memory]; [shown keepIn:self.window]; [self->menu keep]; }];
        [self wait:0.2];
        [self on:^{
            UIWindow *window = self.window;
            CGRect safe = CGRectInset(UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets), -0.5, -0.5);
            [self expect:[shown.words isEqualToString:words] or:[NSString stringWithFormat:@"the memory bar says “%@”, not “%@”", shown.words, words]];
            [self expect:CGRectContainsRect(safe, shown.frame) or:[@"the memory bar runs off the screen: " stringByAppendingString:NSStringFromCGRect(shown.frame)]];
            [self expect:fabs(shown.center.x - CGRectGetMidX(window.bounds)) < 1 or:@"the memory bar isn't in the middle"];
            UILabel *label = nil;
            for (UIView *each in shown.subviews) if ([each isKindOfClass:UILabel.class]) label = (UILabel *)each;
            [self expect:label && CGRectContainsRect(shown.bounds, label.frame) && label.frame.size.width + 0.5 >= label.intrinsicContentSize.width or:@"the memory bar cuts its words off"];
            [self expect:[window hitTest:shown.center withEvent:nil] == self->screen.view or:@"the memory bar takes the game's taps"];
            [self expect:shown.layer.zPosition > self->menu.glass.layer.zPosition && shown.layer.zPosition < self->house.layer.zPosition or:@"the memory bar is in the wrong place between the filter and the house"];
        }];
        if (name) [self snap:name];
    }
    [self on:^{ [self->menu open]; }];
    [self wait:0.4];
    [self on:^{ [self expect:([self button:@"Memory"].accessibilityTraits & UIAccessibilityTraitSelected) != 0 or:@"the menu doesn't show that the memory bar is on"]; }];
    [self snap:@"memory-menu"];
    [self on:^{ [self->menu close]; [self->menu say:@"Saved to Recordings in the launcher"]; }];
    [self wait:0.5];
    [self on:^{
        for (UIView *each in self.window.subviews) if ([each isKindOfClass:UILabel.class]) [self expect:!CGRectIntersectsRect(each.frame, shown.frame) or:@"a line covers the memory bar"];
    }];
    [self snap:@"memory-line"];
    [self on:^{ self->menu.memory = NO; self->menu.style = L2TVNormal; [shown leave]; }];
    [self wait:0.5];
    [self on:^{ [self expect:!shown.superview or:@"the memory bar stayed after it was turned off"]; self->menu.top = nil; }];
    [self wait:4];   // until the line has gone
}

- (void)run {
    [self wait:2];
    [self log:[NSString stringWithFormat:@"device %@, iOS %@", UIDevice.currentDevice.name, UIDevice.currentDevice.systemVersion]];
    BOOL justSound = [NSProcessInfo.processInfo.environment[@"ONLY"] isEqualToString:@"sound"];
    if (justSound) { [self turn:UIInterfaceOrientationMaskLandscapeRight name:@"sound"]; [self sounds]; }
    for (NSString *turned in justSound ? @[] : @[@"sideways", @"upright"]) {
        BOOL upright = [turned isEqualToString:@"upright"];
        [self turn:upright ? UIInterfaceOrientationMaskPortrait : UIInterfaceOrientationMaskLandscapeRight name:turned];
        [self curtain];
        if (!upright) { [self films]; [self sounds]; }
        // The house can be dragged anywhere, so the menu has to fit from anywhere
        for (NSValue *spot in @[@(CGPointMake(0, 0)), @(CGPointMake(1, 0)), @(CGPointMake(0.5, 0.5)), @(CGPointMake(0, 1)), @(CGPointMake(1, 1)), @(CGPointMake(0, 0.3))]) {
            [self on:^{ [self place:spot.CGPointValue]; [self->menu open]; }];
            [self wait:0.4];
            [self on:^{
                [self checkCard:[NSString stringWithFormat:@"the menu, opened from %@,", NSStringFromCGPoint(spot.CGPointValue)] buttons:4];
                CGRect card = [self->menu.card convertRect:self->menu.card.bounds toView:self.window];
                [self expect:!CGRectIntersectsRect(card, self->house.frame) or:[@"the menu covers the house at " stringByAppendingString:NSStringFromCGPoint(spot.CGPointValue)]];
            }];
        }
        [self snap:@"menu"];
        [self on:^{ [self->menu close]; }];
        [self memories];
        [self on:^{ self->menu.recording = YES; [self->menu open]; }];
        [self wait:0.4];
        [self on:^{ [self expect:[self button:@"Stop"] != nil or:@"the menu doesn't offer Stop while recording"]; self->menu.recording = NO; }];
        [self on:^{ [self->menu openFilters]; }];
        [self wait:0.5];
        [self on:^{ [self checkCard:@"the filters" buttons:L2TVCount + 2]; }];
        [self on:^{ [self expect:self->menu.style == L2TVNormal && (!self->menu.glass || self->menu.glass.hidden) && !self->screen.view.layer.filters.count or:@"a filter was on before one was picked"]; }];
        [self snap:@"filters"];
        [self on:^{ [[self button:@"Arcade"] sendActionsForControlEvents:UIControlEventTouchUpInside]; }];
        [self wait:0.5];
        [self on:^{ [self expect:self->menu.isOpen && self->menu.style == L2TVArcade or:@"picking a filter didn't put it on with the menu still open"]; }];
        [self snap:@"filters-arcade"];
        [self on:^{ [self->menu close]; }];
        [self wait:0.4];
        for (NSInteger style = L2TVArcade; style < L2TVCount; style++) {
            [self on:^{ self->menu.style = style; }];
            [self wait:0.7];
            [self on:^{
                NSString *name = L2TVName(style);
                UIWindow *window = self.window;
                [self expect:self->screen.view.layer.filters.count > 0 or:[name stringByAppendingString:@" didn't change the game's picture"]];
                [self expect:CGRectEqualToRect(self->menu.glass.frame, window.bounds) && !self->menu.glass.hidden or:[name stringByAppendingString:@" doesn't cover the screen"]];
                [self expect:window.subviews.lastObject == self->house or:[name stringByAppendingString:@" is over the house"]];
                CGPoint middle = CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMidY(window.bounds));
                [self expect:[window hitTest:middle withEvent:nil] == self->screen.view or:[name stringByAppendingString:@" takes the game's taps"]];
                [self expect:[window hitTest:self->house.center withEvent:nil] == self->house or:[name stringByAppendingString:@" takes the house's taps"]];
            }];
            if (!upright || style == L2TVArcade || style == L2TVTape) [self snap:[NSString stringWithFormat:@"style-%@", [L2TVName(style) stringByReplacingOccurrencesOfString:@" " withString:@"-"]]];
        }
        [self on:^{ self->menu.style = L2TVNormal; }];
        [self wait:0.4];
        [self on:^{ [self expect:self->screen.view.layer.filters.count == 0 && self->menu.glass.hidden or:@"Normal left something on the picture"]; }];
        [self on:^{ [self->menu say:@"Saved to Recordings in the launcher"]; }];
        [self wait:0.5];
        [self snap:@"normal"];
    }
    way = @"turning";
    if (!justSound) [self on:^{ self->menu.style = L2TVAnalog; [self->menu open]; }];
    if (!justSound) [self turn:UIInterfaceOrientationMaskLandscapeRight name:@"turning"];
    if (!justSound) [self on:^{ [self->menu keep]; }];
    [self wait:0.6];
    if (!justSound) [self on:^{
        [self expect:!self->menu.isOpen or:@"the menu stayed open in the wrong place after the phone was turned"];
        [self expect:CGRectEqualToRect(self->menu.glass.frame, self.window.bounds) or:@"the filter didn't turn with the phone"];
    }];
    NSDictionary *report = @{@"passed": @(passed), @"failed": @(failures.count), @"failures": failures, @"layoutChecked": @0, @"layoutProblems": @[], @"measures": @[]};
    [[NSJSONSerialization dataWithJSONObject:report options:0 error:nil] writeToURL:[self.docs URLByAppendingPathComponent:@"report.json"] atomically:YES];
    [@"done" writeToURL:[self.docs URLByAppendingPathComponent:@"done"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(Tests.class)); }
}
