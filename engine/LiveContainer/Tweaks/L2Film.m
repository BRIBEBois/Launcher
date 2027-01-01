#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CVMetalTextureCache.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <simd/simd.h>
#import <stdatomic.h>
#import "../../litehook/src/litehook.h"
#import "L2Film.h"

static _Atomic(bool) filming;

#pragma mark - Sound
// Games send their sound to one output unit. While the game starts, its outputs are only remembered and nothing is done to
// them. During a recording iPhone hands each piece of sound to `heard` after the game has filled it in, on a thread that
// mustn't wait for anything, so the pieces go into a ring that the film empties a few times a second.

enum { Slots = 256, SlotFrames = 4096, Outputs = 8 };
typedef struct { AudioUnit unit; AudioStreamBasicDescription form, out; uint64_t began; } Output;   // what the game sends, and what goes on to the speaker
typedef struct { uint64_t host; UInt32 frames; bool out; float sound[SlotFrames * 2]; } Slot;
static Output outputs[Outputs];
static uint64_t outputsBegun;
static os_unfair_lock outputLock = OS_UNFAIR_LOCK_INIT;
static Slot *slots;
static _Atomic(uint32_t) slotHead, slotTail;
static Output * _Atomic speaker;
static _Atomic(bool) strange;       // sound came in a form that isn't known here, and was left out

/// Whether sound that looks like this can be in that form.
static bool fits(const AudioStreamBasicDescription *form, const AudioBufferList *data, UInt32 frames, bool exactly) {
    bool apart = form->mFormatFlags & kAudioFormatFlagIsNonInterleaved;
    return form->mBytesPerFrame && data->mNumberBuffers == (apart ? form->mChannelsPerFrame : 1) && data->mBuffers[0].mNumberChannels == (apart ? 1 : form->mChannelsPerFrame)
        && (exactly ? data->mBuffers[0].mDataByteSize == frames * form->mBytesPerFrame : data->mBuffers[0].mDataByteSize > frames * form->mBytesPerFrame);
}

static float sample(const AudioStreamBasicDescription *form, const void *data, UInt32 bytes, UInt32 at) {
    if (form->mFormatFlags & kAudioFormatFlagIsFloat) return bytes == 4 ? ((const float *)data)[at] : bytes == 8 ? (float)((const double *)data)[at] : 0;
    if (bytes == 4) {
        UInt32 part = (form->mFormatFlags & kLinearPCMFormatFlagsSampleFractionMask) >> kLinearPCMFormatFlagsSampleFractionShift;   // 8.24 numbers
        return ((const SInt32 *)data)[at] / (float)(1u << (part ? part : 31));
    }
    if (bytes == 2) return ((const SInt16 *)data)[at] / 32768.0f;
    return 0;
}

static OSStatus heard(void *from, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data) {
    Output *output = from;
    if (!(*flags & kAudioUnitRenderAction_PostRender) || bus != 0) return noErr;
    if (!atomic_load_explicit(&filming, memory_order_relaxed) || atomic_load(&speaker) != output || !slots || !data || !data->mNumberBuffers || !frames) return noErr;
    uint32_t head = atomic_load_explicit(&slotHead, memory_order_relaxed);
    if (head - atomic_load_explicit(&slotTail, memory_order_acquire) >= Slots) return noErr;   // the film fell behind
    Slot *slot = &slots[head % Slots];
    // iPhone hands it over in the form the speaker takes, whatever the game sends. Read as the game's, it's only noise. The
    // game's own form is there in case that ever changes, and the size of a piece tells which one it is.
    bool out = fits(&output->out, data, frames, true), game = !out && fits(&output->form, data, frames, true);
    if (!game && !out) game = fits(&output->form, data, frames, false);
    const AudioStreamBasicDescription *form = out ? &output->out : &output->form;
    frames = MIN(frames, SlotFrames);
    slot->host = time->mFlags & kAudioTimeStampHostTimeValid ? time->mHostTime : mach_absolute_time();
    slot->frames = frames;
    slot->out = out;
    AudioBuffer left = data->mBuffers[0], right = data->mBuffers[data->mNumberBuffers > 1 ? 1 : 0];
    UInt32 channels = MAX(left.mNumberChannels, 1), bytes = form->mBitsPerChannel / 8, other = data->mNumberBuffers == 1 && channels > 1 ? 1 : 0;
    BOOL silent = !(game || out) || (*flags & kAudioUnitRenderAction_OutputIsSilence) || !left.mData || !right.mData;
    for (UInt32 i = 0; i < frames; i++) {
        slot->sound[i * 2] = silent ? 0 : sample(form, left.mData, bytes, i * channels);
        slot->sound[i * 2 + 1] = silent ? 0 : sample(form, right.mData, bytes, i * channels + other);
    }
    if (!(game || out)) atomic_store_explicit(&strange, true, memory_order_relaxed);
    atomic_store_explicit(&slotHead, head + 1, memory_order_release);
    return noErr;
}

static OSStatus startSound(AudioUnit unit) {
    os_unfair_lock_lock(&outputLock);
    Output *place = NULL;
    for (int i = 0; i < Outputs; i++) if (outputs[i].unit == unit) place = &outputs[i];
    for (int i = 0; i < Outputs && !place; i++) if (!outputs[i].unit) place = &outputs[i];
    if (place) {
        place->unit = unit;
        place->began = ++outputsBegun;
    }
    os_unfair_lock_unlock(&outputLock);
    return AudioOutputUnitStart(unit);
}

static OSStatus dropSound(AudioComponentInstance unit) {
    os_unfair_lock_lock(&outputLock);
    for (int i = 0; i < Outputs; i++) if (outputs[i].unit == unit) {
        if (atomic_load(&speaker) == &outputs[i]) atomic_store(&speaker, NULL);
        outputs[i].unit = NULL;
    }
    os_unfair_lock_unlock(&outputLock);
    return AudioComponentInstanceDispose(unit);
}

/// Only what the game brought itself. iPhone's own libraries are left alone.
static bool partOfGame(const mach_header_u *image) {
    Dl_info about;
    if (!dladdr(image, &about) || !about.dli_fname) return false;
    return !strstr(about.dli_fname, "/System/") && !strstr(about.dli_fname, "/usr/lib/");
}

void L2FilmInit(void) {
    litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, AudioOutputUnitStart, startSound, partOfGame);
    litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, AudioComponentInstanceDispose, dropSound, partOfGame);
}

/// Listens to the output the game started last, out of those that are playing.
static void listen(void) {
    os_unfair_lock_lock(&outputLock);
    Output *newest = NULL;
    for (int i = 0; i < Outputs; i++) {
        UInt32 playing = 0, size = sizeof(playing);
        if (!outputs[i].unit || (newest && newest->began > outputs[i].began)) continue;
        if (AudioUnitGetProperty(outputs[i].unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &playing, &size) == noErr && playing) newest = &outputs[i];
    }
    if (newest) {
        UInt32 size = sizeof(newest->out);
        if (AudioUnitGetProperty(newest->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &newest->out, &size) != noErr) newest->out = (AudioStreamBasicDescription){0};
        size = sizeof(newest->form);
        if (AudioUnitGetProperty(newest->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &newest->form, &size) != noErr
            || AudioUnitAddRenderNotify(newest->unit, heard, newest) != noErr) newest = NULL;
    }
    atomic_store(&speaker, newest);
    os_unfair_lock_unlock(&outputLock);
}

static void stopListening(void) {
    os_unfair_lock_lock(&outputLock);
    Output *output = atomic_exchange(&speaker, NULL);
    if (output && output->unit) AudioUnitRemoveRenderNotify(output->unit, heard, output);
    os_unfair_lock_unlock(&outputLock);
}

#pragma mark - Pictures
// A game asks Metal to show each finished picture. A copy for the film goes onto the game's own queue right after the
// game's work, with the TV filter drawn into it. The game's work itself is left alone: it may still be busy drawing.
// Some games show their pictures in a way that can't be seen there. Those are met where the game gets each empty picture,
// and copied the moment iPhone has shown them.

typedef struct {
    vector_float4 red, green, blue;   // how much of each colour, then what's added
    vector_float4 one;                // lines, mask, grid, edge
    vector_float4 two;                // bend, grain, band, soft
    vector_float4 three;              // time, tape, glass, whether the picture is linear light
    vector_float4 screen;             // its size in points
} FilmLook;

static NSString *const program = @"\
#include <metal_stdlib>\n\
using namespace metal;\n\
struct Look { float4 red, green, blue, one, two, three, screen; };\n\
static float noise(float2 p, float t) { return fract(sin(dot(floor(p), float2(12.9898, 78.233)) + t * 7.13) * 43758.5453); }\n\
// Lines, stripes and grid are a whole number of the film's own dots, or they'd beat against them as wide bands\n\
kernel void film(texture2d<float, access::sample> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]],\n\
                 constant Look &l [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {\n\
    constexpr sampler smooth(coord::normalized, address::clamp_to_edge, filter::linear);\n\
    float2 size = float2(to.get_width(), to.get_height()), own = float2(from.get_width(), from.get_height());\n\
    if (at.x >= to.get_width() || at.y >= to.get_height()) return;\n\
    float2 uv = (float2(at) + 0.5) / size;\n\
    float have = own.x / own.y, want = size.x / size.y;\n\
    if (have > want) uv.y = (uv.y - 0.5) * have / want + 0.5; else uv.x = (uv.x - 0.5) * want / have + 0.5;\n\
    if (any(uv < 0) || any(uv > 1)) { to.write(float4(0, 0, 0, 1), at); return; }\n\
    float2 all = l.screen.xy, p = uv * all;\n\
    float t = l.three.x;\n\
    float3 c = from.sample(smooth, uv).rgb;\n\
    if (l.two.w > 0) {\n\
        float2 d = l.two.w * 1.2 / all;\n\
        c = (c * 2 + from.sample(smooth, uv + float2(d.x, 0)).rgb + from.sample(smooth, uv - float2(d.x, 0)).rgb\n\
             + from.sample(smooth, uv + float2(0, d.y)).rgb + from.sample(smooth, uv - float2(0, d.y)).rgb) / 6;\n\
    }\n\
    if (l.three.w > 0) c = select(1.055 * pow(max(c, 0.0), 1 / 2.4) - 0.055, 12.92 * c, c <= 0.0031308);\n\
    c = clamp(float3(dot(c, l.red.rgb) + l.red.w, dot(c, l.green.rgb) + l.green.w, dot(c, l.blue.rgb) + l.blue.w), 0.0, 1.0);\n\
    if (l.two.y > 0) c = mix(c, float3(noise(p * 1.5, t)), min(1.0, l.two.y * noise(p * 1.5 + 91, t) * 2));\n\
    if (l.two.z > 0) c += l.two.z * max(0.0, 1 - abs(uv.y - (fract(t / 7) * 1.3 - 0.15)) / 0.15) * (1 - c);\n\
    if (l.three.y > 0) {\n\
        float torn = uv.y > 0.964 && uv.y < 0.992 ? 0.42 : (abs(uv.y - (1.03 - fract(t / 11) * 1.06)) < 0.0085 ? 0.22 : 0);\n\
        if (torn > 0) c = mix(c, float3(noise(p * float2(1, 1.5), t)), min(1.0, torn * noise(p + 37, t) * 2));\n\
    }\n\
    float2 spot = float2(at) + 0.5, two = max(float2(2), round(2 * size / all));\n\
    if (l.one.x > 0) {\n\
        float line = abs(fract(spot.y / two.y) - 0.5) * 2;\n\
        c *= 1 - l.one.x * pow(1 - line, 1.6);\n\
        float three = max(3.0, round(two.x / 3) * 3);\n\
        float stripe = floor(fract((spot.x + (fract(spot.y / two.y / 2) < 0.5 ? 0 : floor(three / 2))) / three) * 3);\n\
        c = mix(c, float3(stripe == 0, stripe == 1, stripe == 2), l.one.y);\n\
    }\n\
    if (l.one.z > 0) {\n\
        float2 cell = fract(spot / two);\n\
        c = mix(c, float3(0.55, 0.62, 0.42), l.one.z * (min(cell.x, cell.y) < 0.17 ? 1 : 0.1));\n\
    }\n\
    if (l.three.z > 0 && uv.x / 0.55 + uv.y / 0.8 < 0.9) c += 0.05 * (1 - (uv.x / 0.55 + uv.y / 0.8) / 0.9) * (1 - c) + 0.01;\n\
    if (l.one.w > 0) {\n\
        float r = length((uv - 0.5) / 0.7);\n\
        c *= 1 - l.one.w * (r < 0.78 ? smoothstep(0.5, 0.78, r) * 0.25 : mix(0.25, 1.0, saturate((r - 0.78) / 0.22)));\n\
    }\n\
    if (l.two.x > 0) {\n\
        float in = l.two.x * min(all.x, all.y), round = in * 2.6;\n\
        float2 side = 2 * uv - 1, bow = in * side.yx * side.yx;\n\
        float2 away = min(p, all - p) - bow;\n\
        float edge = away.x < round && away.y < round ? round - length(round - away) : min(away.x, away.y);\n\
        c *= smoothstep(0.0, 1.0, edge);\n\
    }\n\
    to.write(float4(saturate(c), 1), at);\n\
}\n";

@interface L2Film ()
- (void)take:(id<CAMetalDrawable>)picture from:(id<MTLCommandBuffer>)work;
- (void)takeOnceShown:(id<CAMetalDrawable>)picture;
@end

enum { ByWork, ByLayer, ByLink, Ways };
static _Atomic(int) met[Ways];       // pictures seen in each way since the recording started
static _Atomic(bool) others;         // nothing came by the first way, so the other two count

static void take(id work, id picture) { if (atomic_load(&filming)) [L2Film.shared take:picture from:work]; }
static void (*showBefore)(id, SEL, id), (*showAtBefore)(id, SEL, id, CFTimeInterval), (*showAfterBefore)(id, SEL, id, CFTimeInterval);
static void showNow(id work, SEL call, id picture) { take(work, picture); showBefore(work, call, picture); }
static void showAt(id work, SEL call, id picture, CFTimeInterval time) { take(work, picture); showAtBefore(work, call, picture, time); }
static void showAfter(id work, SEL call, id picture, CFTimeInterval time) { take(work, picture); showAfterBefore(work, call, picture, time); }

static id (*nextBefore)(id, SEL), (*linkBefore)(id, SEL);
static void gotEmpty(id picture, int way) {
    static char key;
    if (!picture || !atomic_load(&filming) || objc_getAssociatedObject(picture, &key)) return;
    objc_setAssociatedObject(picture, &key, @YES, OBJC_ASSOCIATION_RETAIN);
    atomic_fetch_add(&met[way], 1);
    if (atomic_load(&others)) [L2Film.shared takeOnceShown:picture];
}
static id nextPicture(id layer, SEL call) { id picture = nextBefore(layer, call); gotEmpty(picture, ByLayer); return picture; }
static id linkPicture(id update, SEL call) { id picture = linkBefore(update, call); gotEmpty(picture, ByLink); return picture; }

static void replace(Class owner, SEL call, IMP with, IMP *before) {
    Method method = class_getInstanceMethod(owner, call);
    if (!method) return;
    *before = method_getImplementation(method);
    if (!class_addMethod(owner, call, with, method_getTypeEncoding(method))) method_setImplementation(method, with);
}

@implementation L2Film {
    NSLock *lock;
    dispatch_queue_t writing;
    dispatch_source_t emptying;
    id<MTLDevice> gpu;
    id<MTLComputePipelineState> pipe;
    CVMetalTextureCacheRef cache;
    AVAssetWriter *writer;
    AVAssetWriterInput *pictures, *sound;
    AVAssetWriterInputPixelBufferAdaptor *adaptor;
    CMAudioFormatDescriptionRef soundForm;
    double rate;
    CMTime soundNext;
    int pieces[3];
    NSString *soundNote;
    CFTypeRef screen;                 // the layer being filmed, only ever compared
    CMTime first, last;
    int taken, waiting, turn, made, drawn;
    id<MTLCommandQueue> own;
    NSString *surfaces;
    NSError *writerError, *gpuError;
    BOOL stuck;                       // the film couldn't be set up, and trying again for every picture won't help
    NSURL *file;
    NSString *key, *title;
    NSDate *began;
    L2TVStyle (^style)(void);
    void (^started)(BOOL);
}

+ (L2Film *)shared {
    static L2Film *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [L2Film new]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        lock = [NSLock new];
        writing = dispatch_queue_create("launcher2.film", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (!self.running) return;
            UIApplication *app = UIApplication.sharedApplication;
            __block UIBackgroundTaskIdentifier time = [app beginBackgroundTaskWithName:@"Finishing a recording" expirationHandler:nil];
            [self stop:^(NSString *words) { [app endBackgroundTask:time]; }];
        }];
    }
    return self;
}

- (BOOL)running { return atomic_load(&filming); }

- (BOOL)prepare {
    if (pipe) return YES;
    gpu = MTLCreateSystemDefaultDevice();
    MTLCompileOptions *options = [MTLCompileOptions new];
    options.languageVersion = MTLLanguageVersion2_4;   // or it goes by what the game was built for, which can be too old
    id<MTLLibrary> library = [gpu newLibraryWithSource:program options:options error:nil];
    id<MTLFunction> film = [library newFunctionWithName:@"film"];
    pipe = film ? [gpu newComputePipelineStateWithFunction:film error:nil] : nil;
    if (!pipe || CVMetalTextureCacheCreate(NULL, NULL, gpu, NULL, &cache) != kCVReturnSuccess) { pipe = nil; return NO; }
    // Every game's work is an object of the same private class
    Class work = object_getClass([[gpu newCommandQueue] commandBuffer]);
    replace(work, @selector(presentDrawable:), (IMP)showNow, (IMP *)&showBefore);
    replace(work, @selector(presentDrawable:atTime:), (IMP)showAt, (IMP *)&showAtBefore);
    replace(work, @selector(presentDrawable:afterMinimumDuration:), (IMP)showAfter, (IMP *)&showAfterBefore);
    replace(CAMetalLayer.class, @selector(nextDrawable), (IMP)nextPicture, (IMP *)&nextBefore);
    Class link = NSClassFromString(@"CAMetalDisplayLinkUpdate");
    if (link) replace(link, @selector(drawable), (IMP)linkPicture, (IMP *)&linkBefore);
    own = [gpu newCommandQueue];
    return showBefore != NULL;
}

/// What the game draws on. Most games keep their pictures closed to anything but the screen, which is opened up here.
static void openUp(CALayer *layer, NSMutableArray<NSString *> *found) {
    if ([layer isKindOfClass:CAMetalLayer.class]) {
        CAMetalLayer *metal = (CAMetalLayer *)layer;
        [found addObject:[NSString stringWithFormat:@"%@ %.0fx%.0f, format %lu%@", layer.class, metal.drawableSize.width, metal.drawableSize.height, (unsigned long)metal.pixelFormat, metal.framebufferOnly ? @", closed" : @""]];
        metal.framebufferOnly = NO;
    } else if ([NSStringFromClass(layer.class) containsString:@"EAGL"]) [found addObject:NSStringFromClass(layer.class)];
    for (CALayer *inner in layer.sublayers) openUp(inner, found);
}

- (NSString *)whatHappened {
    NSString *writing = !writer && !writerError ? @"no film" : writerError || writer.error ? [NSString stringWithFormat:@"film error %ld", (long)(writerError ?: writer.error).code] : @"film open";
    return [NSString stringWithFormat:@"pictures %d/%d/%d, %@, made %d, drawn %d, kept %d%@, on %@", met[ByWork], met[ByLayer], met[ByLink], writing, made, drawn, taken,
            gpuError ? [NSString stringWithFormat:@", graphics error %ld", (long)gpuError.code] : @"", surfaces.length ? surfaces : @"nothing it knows"];
}

- (void)startIn:(NSURL *)folder game:(NSString *)newKey title:(NSString *)newTitle style:(L2TVStyle (^)(void))newStyle started:(void (^)(BOOL))newStarted {
    if (self.running) return;
    _trouble = nil;
    if (![self prepare]) { _trouble = @"iPhone's graphics couldn't be set up for it"; newStarted(NO); return; }
    // Whatever a game that ended in the middle of a recording left behind can't be played
    for (NSURL *old in [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil]) {
        if ([old.pathExtension isEqualToString:@"unfinished"]) [NSFileManager.defaultManager removeItemAtURL:old error:nil];
    }
    [lock lock];
    file = [folder URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"unfinished"]];
    key = newKey;
    title = newTitle;
    style = newStyle;
    started = newStarted;
    began = NSDate.date;
    screen = NULL;
    writer = nil;
    sound = nil;
    taken = waiting = made = drawn = 0;
    stuck = NO;
    writerError = gpuError = nil;
    for (int i = 0; i < Ways; i++) atomic_store(&met[i], 0);
    atomic_store(&others, false);
    first = last = soundNext = kCMTimeInvalid;
    rate = 0;
    pieces[0] = pieces[1] = pieces[2] = 0;
    soundNote = nil;
    atomic_store(&strange, false);
    int now = ++turn;
    if (!slots) slots = calloc(Slots, sizeof(Slot));
    atomic_store(&slotTail, atomic_load(&slotHead));
    [lock unlock];
    NSMutableArray<NSString *> *found = [NSMutableArray new];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) for (UIWindow *window in ((UIWindowScene *)scene).windows) openUp(window.layer, found);
    }
    surfaces = [found componentsJoinedByString:@"; "];
    listen();
    atomic_store(&filming, true);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (now == self->turn && atomic_load(&met[ByWork]) == 0) atomic_store(&others, true);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (now != self->turn || !self->started) return;
        atomic_store(&filming, false);
        stopListening();
        void (^tell)(BOOL) = self->started;
        self->started = nil;
        self->_trouble = [self whatHappened];
        dispatch_async(self->writing, ^{
            if (self->writer.status == AVAssetWriterStatusWriting) [self->writer cancelWriting];
            self->writer = nil;
            [NSFileManager.defaultManager removeItemAtURL:self->file error:nil];
        });
        tell(NO);
    });
}

/// Sets the film up for the size of the first picture, no more than 1920 across.
- (BOOL)openFor:(id<MTLTexture>)picture {
    if ([self openFor:picture codec:AVVideoCodecTypeHEVC]) return YES;
    writerError = writer.error ?: writerError;
    [NSFileManager.defaultManager removeItemAtURL:file error:nil];
    if ([self openFor:picture codec:AVVideoCodecTypeH264]) return YES;
    writerError = writer.error ?: writerError;
    stuck = YES;
    return NO;
}

- (BOOL)openFor:(id<MTLTexture>)picture codec:(AVVideoCodecType)codec {
    double most = MAX(picture.width, picture.height), scale = MIN(1, 1920 / most);
    int w = (int)round(picture.width * scale / 2) * 2, h = (int)round(picture.height * scale / 2) * 2;
    NSError *error = nil;
    writer = [[AVAssetWriter alloc] initWithURL:file fileType:AVFileTypeMPEG4 error:&error];
    if (!writer) { writerError = error; return NO; }
    NSMutableDictionary *settings = @{AVVideoCodecKey: codec, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h),
        AVVideoColorPropertiesKey: @{AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2},
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(w * h * 6.0), AVVideoExpectedSourceFrameRateKey: @60, AVVideoMaxKeyFrameIntervalDurationKey: @2}}.mutableCopy;
    if (![writer canApplyOutputSettings:settings forMediaType:AVMediaTypeVideo]) settings[AVVideoCodecKey] = AVVideoCodecTypeH264;
    pictures = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    pictures.expectsMediaDataInRealTime = YES;
    adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:pictures sourcePixelBufferAttributes:@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(w), (id)kCVPixelBufferHeightKey: @(h),
        (id)kCVPixelBufferMetalCompatibilityKey: @YES, (id)kCVPixelBufferIOSurfacePropertiesKey: @{}}];
    [writer addInput:pictures];
    if (atomic_load(&speaker)) {
        sound = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @192000}];
        sound.expectsMediaDataInRealTime = YES;
        if ([writer canAddInput:sound]) [writer addInput:sound];
        else sound = nil;
    }
    return [writer startWriting];
}

/// On the game's own drawing thread, so it does as little as it can.
- (void)take:(id<CAMetalDrawable>)picture from:(id<MTLCommandBuffer>)work {
    if (![self canRead:picture]) return;
    atomic_fetch_add(&met[ByWork], 1);
    id<MTLCommandBuffer> after = [self copyOf:picture on:work.commandQueue keep:nil];
    if (after) [work addScheduledHandler:^(id<MTLCommandBuffer> scheduled) { [after commit]; }];
}

/// An empty picture the game is about to draw. iPhone says when it has been on screen, and by then it's finished.
- (void)takeOnceShown:(id<CAMetalDrawable>)picture {
    if (![self canRead:picture]) return;
    SEL tell = sel_registerName("addPresentedHandler:");
    if ([picture respondsToSelector:tell]) {
        // The handler gets the picture handed to it. Keeping it here as well would keep both forever if it's never shown.
        ((void (*)(id, SEL, id))objc_msgSend)(picture, tell, ^(id shown) { [[self copyOf:shown on:self->own keep:shown] commit]; });
    } else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_MSEC), writing, ^{ [[self copyOf:picture on:self->own keep:picture] commit]; });
}

- (BOOL)canRead:(id<CAMetalDrawable>)picture {
    if (![picture respondsToSelector:@selector(texture)] || ![picture respondsToSelector:@selector(layer)]) return NO;
    id<MTLTexture> from = picture.texture;
    if (!from || from.textureType != MTLTextureType2D || from.width < 200 || from.height < 200) return NO;
    if (!from.framebufferOnly) return YES;
    picture.layer.framebufferOnly = NO;   // the next one can be read
    return NO;
}

/// The work that puts one picture into the film, ready to be committed.
- (id<MTLCommandBuffer>)copyOf:(id<CAMetalDrawable>)picture on:(id<MTLCommandQueue>)queue keep:(id)kept {
    CAMetalLayer *layer = picture.layer;
    id<MTLTexture> from = picture.texture;
    CMTime now = CMClockGetTime(CMClockGetHostTimeClock());
    [lock lock];
    BOOL wanted = atomic_load(&filming) && !stuck && (!screen || screen == (__bridge CFTypeRef)layer) && waiting < 5
        && (CMTIME_IS_INVALID(last) || CMTimeGetSeconds(CMTimeSubtract(now, last)) > 0.012);
    if (wanted && !writer) {
        wanted = [self openFor:from];
        if (wanted) {
            screen = (__bridge CFTypeRef)layer;
            first = now;
            [writer startSessionAtSourceTime:now];
        } else writer = nil;
    }
    CVPixelBufferRef page = NULL;
    if (wanted) CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &page);
    if (page) { last = now; waiting++; }
    CMTime start = first;
    [lock unlock];
    if (!page) return nil;
    made++;

    CVMetalTextureRef held = NULL;
    NSDictionary *use = @{(id)kCVMetalTextureUsage: @(MTLTextureUsageShaderWrite | MTLTextureUsageShaderRead)};
    CVMetalTextureCacheCreateTextureFromImage(NULL, cache, page, (__bridge CFDictionaryRef)use, MTLPixelFormatBGRA8Unorm, CVPixelBufferGetWidth(page), CVPixelBufferGetHeight(page), 0, &held);
    id<MTLTexture> to = held ? CVMetalTextureGetTexture(held) : nil;
    id<MTLCommandBuffer> after = to ? [queue commandBuffer] : nil;
    id<MTLComputeCommandEncoder> copy = [after computeCommandEncoder];
    if (!copy) {
        if (held) CFRelease(held);
        CVPixelBufferRelease(page);
        [lock lock]; waiting--; [lock unlock];
        return nil;
    }
    L2TVLook l = L2TVLookFor(style ? style() : L2TVNormal);
    float grey[3] = {0.2126f, 0.7152f, 0.0722f}, c = l.colour;
    vector_float4 rows[3];
    for (int i = 0; i < 3; i++) {
        for (int n = 0; n < 3; n++) rows[i][n] = l.strong[i] * ((1 - c) * grey[n] + (i == n ? c : 0));
        rows[i][3] = l.lift[i];
    }
    MTLPixelFormat format = from.pixelFormat;
    BOOL linear = format == MTLPixelFormatBGRA8Unorm_sRGB || format == MTLPixelFormatRGBA8Unorm_sRGB || format == MTLPixelFormatRGBA16Float
        || format == MTLPixelFormatBGR10_XR_sRGB || format == MTLPixelFormatBGRA10_XR_sRGB;
    CGSize points = layer.bounds.size;
    if (points.width < 10 || points.height < 10) points = CGSizeMake(from.width / 3.0, from.height / 3.0);
    FilmLook look = { .red = rows[0], .green = rows[1], .blue = rows[2], .one = {l.lines, l.mask, l.grid, l.edge}, .two = {l.bend, l.grain, l.band, l.soft},
        .three = {(float)fmod(CMTimeGetSeconds(CMTimeSubtract(now, start)), 600), l.tape, l.glass, linear}, .screen = {(float)points.width, (float)points.height, 0, 0} };
    [copy setComputePipelineState:pipe];
    [copy setTexture:from atIndex:0];
    [copy setTexture:to atIndex:1];
    [copy setBytes:&look length:sizeof(look) atIndex:0];
    MTLSize group = MTLSizeMake(pipe.threadExecutionWidth, pipe.maxTotalThreadsPerThreadgroup / pipe.threadExecutionWidth, 1);
    [copy dispatchThreadgroups:MTLSizeMake((to.width + group.width - 1) / group.width, (to.height + group.height - 1) / group.height, 1) threadsPerThreadgroup:group];
    [copy endEncoding];
    int mine = turn;
    [after addCompletedHandler:^(id<MTLCommandBuffer> finished) {
        CFRelease(held);
        (void)kept;   // so the game doesn't get this picture back while it's being copied
        if (finished.error) self->gpuError = finished.error;
        dispatch_async(self->writing, ^{
            self->drawn++;
            [self->lock lock]; self->waiting--; [self->lock unlock];
            if (mine == self->turn && self->writer.status == AVAssetWriterStatusWriting && self->pictures.readyForMoreMediaData && [self->adaptor appendPixelBuffer:page withPresentationTime:now]) {
                if (self->taken++ == 0) [self running:mine];
            }
            CVPixelBufferRelease(page);
        });
    }];
    return after;
}

/// The first picture is in, so it works.
- (void)running:(int)which {
    emptying = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, writing);
    dispatch_source_set_timer(emptying, DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC, 20 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(emptying, ^{ [self empty]; });
    dispatch_resume(emptying);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (which != self->turn || !self->started) return;
        void (^tell)(BOOL) = self->started;
        self->started = nil;
        tell(YES);
    });
}

/// How many pieces of sound there are in a second of time. What the output says about itself goes, unless the clock shows
/// that it's the other one of the two.
- (BOOL)timeSound:(uint32_t)tail until:(uint32_t)head now:(BOOL)now {
    if (rate > 0) return YES;
    Output *from = atomic_load(&speaker);
    if (!from) return NO;
    Slot *begin = &slots[tail % Slots], *end = &slots[(head - 1) % Slots];
    double frames = 0, seconds = head - tail > 1 ? CMTimeGetSeconds(CMTimeSubtract(CMClockMakeHostTimeFromSystemUnits(end->host), CMClockMakeHostTimeFromSystemUnits(begin->host))) : 0;
    if (seconds < 0.3 && !now) return NO;
    for (uint32_t i = tail; i + 1 < head; i++) frames += slots[i % Slots].frames;
    double said = begin->out ? from->out.mSampleRate : from->form.mSampleRate, other = begin->out ? from->form.mSampleRate : from->out.mSampleRate, real = seconds > 0.1 ? frames / seconds : 0;
    if (said <= 0) said = other > 0 ? other : 48000;
    rate = real > 0 && other > 0 && fabs(other - real) < fabs(said - real) * 0.5 ? other : said;
    AudioStreamBasicDescription plain = { .mSampleRate = rate, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = 8, .mFramesPerPacket = 1, .mBytesPerFrame = 8, .mChannelsPerFrame = 2, .mBitsPerChannel = 32 };
    if (soundForm) { CFRelease(soundForm); soundForm = NULL; }
    CMAudioFormatDescriptionCreate(NULL, &plain, 0, NULL, 0, NULL, NULL, &soundForm);
    soundNote = [NSString stringWithFormat:@"%.0f Hz from the game, %.0f Hz to the speaker, heard %@ at %.0f a second, filmed as %.0f", from->form.mSampleRate, from->out.mSampleRate,
        begin->out ? @"on its way to the speaker" : @"as the game sent it", real, rate];
    return soundForm != NULL;
}

/// Moves the sound that's waiting into the film. Each piece goes right behind the one before it. iPhone's word on when a
/// piece plays is off by a little every time, and a film that goes by it has a tiny hole or an overlap at every piece,
/// which sounds like crackling. Only a real pause in the sound is kept as one.
- (void)empty { [self empty:NO]; }
- (void)empty:(BOOL)now {
    uint32_t head = atomic_load_explicit(&slotHead, memory_order_acquire), tail = atomic_load_explicit(&slotTail, memory_order_relaxed);
    if (tail == head || (sound && ![self timeSound:tail until:head now:now])) return;
    for (; tail != head; tail++) {
        Slot *slot = &slots[tail % Slots];
        CMTime time = CMClockMakeHostTimeFromSystemUnits(slot->host);
        if (!sound || writer.status != AVAssetWriterStatusWriting || CMTimeCompare(time, first) < 0) continue;
        if (!sound.readyForMoreMediaData) break;
        double late = CMTIME_IS_VALID(soundNext) ? CMTimeGetSeconds(CMTimeSubtract(time, soundNext)) : 0;
        if (late < -0.25) { pieces[2]++; continue; }   // more sound than time
        if (CMTIME_IS_INVALID(soundNext) || late > 0.08) {
            soundNext = CMTimeConvertScale(time, (int32_t)lround(rate), kCMTimeRoundingMethod_RoundHalfAwayFromZero);
            pieces[1]++;
        }
        pieces[0]++;
        size_t size = slot->frames * 2 * sizeof(float);
        CMBlockBufferRef block = NULL;
        CMSampleBufferRef piece = NULL;
        if (CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, kCMBlockBufferAssureMemoryNowFlag, &block) == noErr
            && CMBlockBufferReplaceDataBytes(slot->sound, block, 0, size) == noErr
            && CMAudioSampleBufferCreateReadyWithPacketDescriptions(NULL, block, soundForm, slot->frames, soundNext, NULL, &piece) == noErr) [sound appendSampleBuffer:piece];
        soundNext = CMTimeAdd(soundNext, CMTimeMake(slot->frames, (int32_t)lround(rate)));
        if (piece) CFRelease(piece);
        if (block) CFRelease(block);
    }
    atomic_store_explicit(&slotTail, tail, memory_order_release);
}

- (NSString *)soundNote {
    return [NSString stringWithFormat:@"%@; %d pieces, %d pauses, %d too many%@", soundNote ?: @"no sound came", pieces[0], MAX(0, pieces[1] - 1), pieces[2], atomic_load(&strange) ? @", in an unknown form" : @""];
}

- (void)stop:(void (^)(NSString *))done {
    void (^say)(NSString *) = ^(NSString *note) { dispatch_async(dispatch_get_main_queue(), ^{ done(note); }); };
    if (!atomic_exchange(&filming, false)) { say(nil); return; }
    started = nil;
    // The pictures that are still being drawn get in first
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), writing, ^{
        if (self->emptying) { dispatch_source_cancel(self->emptying); self->emptying = nil; }
        [self empty:YES];
        stopListening();
        self->turn++;
        AVAssetWriter *closing = self->writer;
        NSURL *made = self->file;
        BOOL silent = self->sound == nil;
        NSDictionary *about = @{@"game": self->key ?: @"", @"title": self->title ?: @"", @"began": @(self->began.timeIntervalSince1970)};
        self->writer = nil;
        if (!closing || closing.status != AVAssetWriterStatusWriting || self->taken < 2) {
            [closing cancelWriting];
            [NSFileManager.defaultManager removeItemAtURL:made error:nil];
            say([@"The recording wasn't saved" stringByAppendingString:closing.error ? [@": " stringByAppendingString:closing.error.localizedDescription] : @"."]);
            return;
        }
        [self->pictures markAsFinished];
        [self->sound markAsFinished];
        [closing finishWritingWithCompletionHandler:^{
            NSURL *base = made.URLByDeletingPathExtension;
            NSError *error = closing.error;
            BOOL fine = closing.status == AVAssetWriterStatusCompleted;
            if (fine) {
                [[NSJSONSerialization dataWithJSONObject:about options:0 error:nil] writeToURL:[base URLByAppendingPathExtension:@"json"] atomically:YES];
                fine = [NSFileManager.defaultManager moveItemAtURL:made toURL:[base URLByAppendingPathExtension:@"mp4"] error:&error];
            }
            if (!fine) [NSFileManager.defaultManager removeItemAtURL:made error:nil];
            say(fine ? (silent ? @"Saved to Recordings, but without sound" : @"Saved to Recordings in the launcher")
                     : [@"The recording wasn't saved: " stringByAppendingString:error.localizedDescription ?: @"no reason given"]);
        }];
    });
}
@end
