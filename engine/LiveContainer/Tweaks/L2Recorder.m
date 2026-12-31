#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "../L2Trail.h"
#import "../LCSharedUtils.h"
#import "L2Recorder.h"

// ScreenCaptureKit came to iPhone with iOS 27. The app is built for older ones too, so its classes are looked up when
// they're needed, and these are the parts used here.

@class SCStream, SCRecordingOutput;

@interface SCContentFilter : NSObject
@end

@interface SCContentSharingPickerConfiguration : NSObject
@property(nonatomic) BOOL showsMicrophoneControl;
@property(nonatomic) BOOL showsCameraControl;
@end

@interface SCContentSharingPicker : NSObject
@property(class, nonatomic, readonly) SCContentSharingPicker *sharedPicker;
@property(nonatomic, getter=isActive) BOOL active;
@property(nonatomic, readonly, getter=isAvailable) BOOL available;
@property(nonatomic, copy) SCContentSharingPickerConfiguration *defaultConfiguration;
- (void)addObserver:(id)observer;
- (void)removeObserver:(id)observer;
- (void)present;
- (void)presentPickerUsingContentStyle:(NSInteger)style;
@end

@interface SCStreamConfiguration : NSObject
@property(nonatomic) BOOL capturesAudio;
@end

@interface SCRecordingOutputConfiguration : NSObject
@property(nonatomic, copy) NSURL *outputURL;
@property(nonatomic, copy) AVFileType outputFileType;
@property(nonatomic, readonly) NSArray<AVFileType> *availableOutputFileTypes;
@end

@interface SCRecordingOutput : NSObject
- (instancetype)initWithConfiguration:(SCRecordingOutputConfiguration *)configuration delegate:(id)delegate;
@end

@interface SCStream : NSObject
- (instancetype)initWithFilter:(SCContentFilter *)filter configuration:(SCStreamConfiguration *)configuration delegate:(id)delegate;
- (BOOL)addStreamOutput:(id)output type:(NSInteger)type sampleHandlerQueue:(dispatch_queue_t)queue error:(NSError **)error;
- (BOOL)addRecordingOutput:(SCRecordingOutput *)output error:(NSError **)error;
- (BOOL)removeRecordingOutput:(SCRecordingOutput *)output error:(NSError **)error;
- (void)startCaptureWithCompletionHandler:(void (^)(NSError *error))done;
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *error))done;
@end

NSURL *L2RecordingsFolder(void) {
    NSString *group = [LCSharedUtils appGroupID];
    NSURL *root = group ? [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group] : nil;
    if (!root) return nil;
    NSURL *folder = [root URLByAppendingPathComponent:@"Library/Launcher2/Recordings" isDirectory:YES];
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil]) return nil;
    // An hour of play is gigabytes, too much for an iCloud backup
    [folder setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    return folder;
}

static NSString *why(NSError *error) {
    return error ? [NSString stringWithFormat:@"%@ (%@ %ld)", error.localizedDescription, error.domain, (long)error.code] : @"no reason given";
}

typedef NS_ENUM(NSInteger, Stage) { Idle, Asking, Starting, Recording, Stopping };

@implementation L2Recorder {
    Stage stage;
    int turn;   // which recording this is, so a late answer about an older one is ignored
    SCStream *stream;
    SCRecordingOutput *output;
    NSURL *film;
    NSDate *began;
    NSString *key, *title, *up;
    NSError *trouble;
    void (^tell)(NSString *, NSString *);
    NSMutableArray<void (^)(void)> *waiting;
    UIBackgroundTaskIdentifier background;
}

+ (L2Recorder *)shared {
    static L2Recorder *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [L2Recorder new]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        waiting = [NSMutableArray new];
        background = UIBackgroundTaskInvalid;
        // It's for gameplay, so it doesn't go on over other apps
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *note) { [self stopThen:nil]; }];
    }
    return self;
}

- (SCContentSharingPicker *)picker {
    Class picker = NSClassFromString(@"SCContentSharingPicker");
    if (!picker) {
        dlopen("/System/Library/Frameworks/ScreenCaptureKit.framework/ScreenCaptureKit", RTLD_NOW);
        picker = NSClassFromString(@"SCContentSharingPicker");
    }
    return [picker sharedPicker];
}

- (void)toggleFor:(NSString *)newKey title:(NSString *)newTitle tell:(void (^)(NSString *, NSString *))newTell {
    if (stage == Recording) { [self stopThen:nil]; return; }
    if (stage != Idle && stage != Asking) return;
    if (stage == Idle) { key = newKey; title = newTitle; tell = newTell; trouble = nil; turn++; }
    SCContentSharingPicker *picker = [self picker];
    if (!picker || !NSClassFromString(@"SCStream") || !NSClassFromString(@"SCRecordingOutput")) {
        [self end:@"Recording from this menu needs iOS 27. On older ones, use Screen Recording in Control Center."];
        return;
    }
    if (!L2RecordingsFolder()) { [self end:@"Recordings can't be kept, because Launcher 2 was signed without its shared folder."]; return; }
    if ([picker respondsToSelector:@selector(isAvailable)] && !picker.available) {
        L2TrailAdd(@"Recording: iPhone says it isn't available");
        [self end:@"iPhone isn't allowing screen recording right now."];
        return;
    }
    if (stage == Idle) {
        [picker addObserver:self];
        SCContentSharingPickerConfiguration *settings = picker.defaultConfiguration;
        if (settings) {
            // The game's own sound is recorded either way
            if ([settings respondsToSelector:@selector(setShowsMicrophoneControl:)]) settings.showsMicrophoneControl = NO;
            if ([settings respondsToSelector:@selector(setShowsCameraControl:)]) settings.showsCameraControl = NO;
            picker.defaultConfiguration = settings;
        }
        picker.active = YES;
    }
    stage = Asking;
    if ([picker respondsToSelector:@selector(presentPickerUsingContentStyle:)]) [picker presentPickerUsingContentStyle:2];   // the whole screen
    else [picker present];
    L2TrailAdd(@"Recording: asked iPhone");
}

#pragma mark What iPhone's sheet answers

- (void)contentSharingPicker:(SCContentSharingPicker *)picker didCancelForStream:(SCStream *)old {
    dispatch_async(dispatch_get_main_queue(), ^{ if (self->stage == Asking) [self end:nil]; });
}

- (void)contentSharingPickerStartDidFailWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        L2TrailAdd([@"Recording: iPhone's sheet didn't open: " stringByAppendingString:why(error)]);
        if (self->stage == Asking) [self end:[@"Recording didn't start: " stringByAppendingString:why(error)]];
    });
}

- (void)contentSharingPicker:(SCContentSharingPicker *)picker didUpdateWithFilter:(SCContentFilter *)filter forStream:(SCStream *)old {
    dispatch_async(dispatch_get_main_queue(), ^{ if (self->stage == Asking) [self start:filter]; });
}

- (void)start:(SCContentFilter *)filter {
    stage = Starting;
    int now = turn;
    // iPhone writes to the app's own temporary folder, and the finished film is moved from there
    film = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mp4"]];
    SCStreamConfiguration *settings = [NSClassFromString(@"SCStreamConfiguration") new];
    settings.capturesAudio = YES;
    stream = [[NSClassFromString(@"SCStream") alloc] initWithFilter:filter configuration:settings delegate:self];
    SCRecordingOutputConfiguration *file = [NSClassFromString(@"SCRecordingOutputConfiguration") new];
    file.outputURL = film;
    if ([file.availableOutputFileTypes containsObject:AVFileTypeMPEG4]) file.outputFileType = AVFileTypeMPEG4;
    output = [[NSClassFromString(@"SCRecordingOutput") alloc] initWithConfiguration:file delegate:self];
    NSError *error = nil;
    if (![stream addStreamOutput:self type:0 sampleHandlerQueue:dispatch_get_global_queue(QOS_CLASS_UTILITY, 0) error:&error] || ![stream addRecordingOutput:output error:&error]) {
        L2TrailAdd([@"Recording: couldn't set up: " stringByAppendingString:why(error)]);
        [self end:[@"Recording didn't start: " stringByAppendingString:why(error)]];
        return;
    }
    [stream startCaptureWithCompletionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (now != self->turn || self->stage != Starting) return;
            if (error) {
                L2TrailAdd([@"Recording: didn't start: " stringByAppendingString:why(error)]);
                [self end:[@"Recording didn't start: " stringByAppendingString:why(error)]];
                return;
            }
            self->stage = Recording;
            self->began = NSDate.date;
            // iPhone films the screen as if the phone was upright, so the launcher has to know which side was up
            self->up = nil;
            for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState == UISceneActivationStateBackground) continue;
                if (scene.interfaceOrientation == UIInterfaceOrientationLandscapeRight) self->up = @"right";
                if (scene.interfaceOrientation == UIInterfaceOrientationLandscapeLeft) self->up = @"left";
            }
            L2TrailAdd(@"Recording: started");
            if (self->tell) self->tell(@"recording", nil);
            if (self->waiting.count) [self stopThen:nil];   // it was asked to stop while it was starting
        });
    }];
}

/// The frames go straight into the film, so there's nothing to do with them here.
- (void)stream:(SCStream *)from didOutputSampleBuffer:(CMSampleBufferRef)buffer ofType:(NSInteger)type {}

#pragma mark Stopping

- (void)stopThen:(void (^)(void))done {
    if (stage == Idle || stage == Asking) {
        if (stage == Asking) [self end:nil];
        if (done) done();
        return;
    }
    [waiting addObject:done ?: ^{}];
    if (stage != Recording) return;
    stage = Stopping;
    int now = turn;
    if (background == UIBackgroundTaskInvalid) {
        background = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Finishing a recording" expirationHandler:^{ [self finish:now]; }];
    }
    NSError *error = nil;
    // Taking the film off the stream finishes it, and recordingOutputDidFinishRecording: says when
    if (![stream removeRecordingOutput:output error:&error]) {
        L2TrailAdd([@"Recording: " stringByAppendingString:why(error)]);
        [stream stopCaptureWithCompletionHandler:^(NSError *stopped) { dispatch_async(dispatch_get_main_queue(), ^{ [self finish:now]; }); }];
    }
    [self finish:now after:10];
}

- (void)finish:(int)which after:(double)seconds {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self finish:which]; });
}

- (void)recordingOutputDidFinishRecording:(SCRecordingOutput *)from {
    dispatch_async(dispatch_get_main_queue(), ^{ if (from == self->output) [self finish:self->turn]; });
}

- (void)recordingOutput:(SCRecordingOutput *)from didFailWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (from != self->output) return;
        self->trouble = error;
        [self finish:self->turn];
    });
}

/// iPhone's own stop button, a locked screen, or something that went wrong. What was recorded so far is kept.
- (void)stream:(SCStream *)from didStopWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (from != self->stream || self->stage == Idle) return;
        L2TrailAdd([@"Recording: iPhone stopped it: " stringByAppendingString:why(error)]);
        if (self->stage == Starting) { [self end:[@"Recording didn't start: " stringByAppendingString:why(error)]]; return; }
        self->stage = Stopping;
        [self finish:self->turn after:3];
    });
}

/// The film is complete: into the recordings folder with it.
- (void)finish:(int)which {
    if (which != turn || stage != Stopping) return;
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *folder = L2RecordingsFolder();
    unsigned long long size = [[files attributesOfItemAtPath:film.path error:nil] fileSize];
    NSError *error = nil;
    NSString *note;
    if (folder && size > 0) {
        NSMutableDictionary *about = @{@"game": key ?: @"", @"title": title ?: @"", @"began": @((began ?: NSDate.date).timeIntervalSince1970)}.mutableCopy;
        about[@"up"] = up;
        NSURL *final = [folder URLByAppendingPathComponent:film.lastPathComponent];
        [[NSJSONSerialization dataWithJSONObject:about options:0 error:nil] writeToURL:[final.URLByDeletingPathExtension URLByAppendingPathExtension:@"json"] atomically:YES];
        if ([files moveItemAtURL:film toURL:final error:&error]) note = @"Saved to Recordings in the launcher";
        else [files removeItemAtURL:[final.URLByDeletingPathExtension URLByAppendingPathExtension:@"json"] error:nil];
    }
    if (!note) note = [@"The recording wasn't saved: " stringByAppendingString:why(error ?: trouble)];
    L2TrailAdd([NSString stringWithFormat:@"Recording: %@ (%llu MB)", note, size >> 20]);
    [self end:note];
}

- (void)end:(NSString *)note {
    SCContentSharingPicker *picker = [self picker];
    [picker removeObserver:self];
    if (picker.active) picker.active = NO;
    [stream stopCaptureWithCompletionHandler:^(NSError *error) {}];
    if (film) [NSFileManager.defaultManager removeItemAtURL:film error:nil];   // whatever is left of one that failed
    stage = Idle;
    stream = nil;
    output = nil;
    film = nil;
    began = nil;
    if (tell) tell(@"idle", note);
    tell = nil;
    [NSNotificationCenter.defaultCenter postNotificationName:@"Launcher2Recorded" object:nil userInfo:note ? @{@"note": note} : @{}];
    NSArray *then = waiting.copy;
    [waiting removeAllObjects];
    for (void (^next)(void) in then) next();
    if (background != UIBackgroundTaskInvalid) { [UIApplication.sharedApplication endBackgroundTask:background]; background = UIBackgroundTaskInvalid; }
}
@end
