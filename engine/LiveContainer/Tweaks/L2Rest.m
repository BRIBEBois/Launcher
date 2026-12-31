#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <unistd.h>
#import "../L2Trail.h"
#import "../utils.h"
#import "L2Film.h"
#import "../../litehook/src/litehook.h"
#import "Tweaks.h"

// A game that's put away stays open behind the launcher, so it has to go quiet. The launcher tells iPhone that the game's
// screen has gone to the background, which is what pauses any game (AppSceneViewController setResting:). This is the
// game's own side: it makes sure that it did pause, and that it carries on when it's back.

static BOOL away, inactive, forced, hushed;
static int turn;

/// A Unity game's own switch, which pauses its sound along with everything else.
static id unity(void) {
    Class framework = NSClassFromString(@"UnityFramework");
    SEL get = NSSelectorFromString(@"getInstance"), pause = NSSelectorFromString(@"pause:");
    id game = [framework respondsToSelector:get] ? ((id (*)(id, SEL))objc_msgSend)(framework, get) : nil;
    return [game respondsToSelector:pause] ? game : nil;
}

static void setPaused(BOOL on) {
    id game = unity();
    if (game) {
        ((void (*)(id, SEL, bool))objc_msgSend)(game, NSSelectorFromString(@"pause:"), on);
        return;
    }
    UIApplication *app = UIApplication.sharedApplication;
    id<UIApplicationDelegate> delegate = app.delegate;
    if (on) {
        if ([delegate respondsToSelector:@selector(applicationWillResignActive:)]) [delegate applicationWillResignActive:app];
        if ([delegate respondsToSelector:@selector(applicationDidEnterBackground:)]) [delegate applicationDidEnterBackground:app];
    } else {
        if ([delegate respondsToSelector:@selector(applicationWillEnterForeground:)]) [delegate applicationWillEnterForeground:app];
        if ([delegate respondsToSelector:@selector(applicationDidBecomeActive:)]) [delegate applicationDidBecomeActive:app];
    }
}

static void after(double seconds, void (^work)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}

static void putAway(void) {
    if (away) return;
    away = YES;
    if (L2Film.shared.running) {   // the menu finishes a recording before it goes home, but there are other ways out
        UIApplication *app = UIApplication.sharedApplication;
        __block UIBackgroundTaskIdentifier time = [app beginBackgroundTaskWithName:@"Finishing a recording" expirationHandler:nil];
        [L2Film.shared stop:^(NSString *note) { [app endBackgroundTask:time]; }];
    }
    int now = ++turn;
    after(0.7, ^{
        if (now != turn) return;
        forced = !inactive && UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
        if (forced) setPaused(YES);
        L2TrailAdd(forced ? @"Put away: paused by the launcher" : @"Put away: paused by iPhone");
    });
}

static void bringBack(void) {
    if (!away) return;
    away = NO;
    int now = ++turn;
    if (hushed) {
        hushed = NO;
        [AVAudioSession.sharedInstance setActive:YES error:nil];
    }
    L2TrailAdd(@"Back in front");
    if (!forced) return;
    forced = NO;
    // Once iPhone has made it active again. Not when the player has already gone somewhere else.
    after(0.3, ^{ if (now == turn && !inactive) setPaused(NO); });
}

/// It's been in front for a moment, and iPhone still hasn't made it active.
static void wake(void) {
    if (away || !inactive) return;
    setPaused(NO);
    L2TrailAdd(@"Back in front: woken by the launcher");
}

/// It paused and there's still sound: its sound is switched off until it's back.
static void hush(void) {
    if (!away || hushed) return;
    hushed = YES;
    NSError *error = nil;
    BOOL off = [AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error];
    L2TrailAdd([NSString stringWithFormat:@"Put away: sound switched off%@", off ? @"" : [NSString stringWithFormat:@" (%ld)", (long)error.code]]);
}

static void heard(CFNotificationCenterRef center, void *observer, CFNotificationName name, const void *object, CFDictionaryRef info) {
    NSString *word = [(__bridge NSString *)name pathExtension];
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([word isEqualToString:@"away"]) putAway();
        else if ([word isEqualToString:@"back"]) bringBack();
        else if ([word isEqualToString:@"wake"]) wake();
        else if ([word isEqualToString:@"hush"]) hush();
    });
}

static OSStatus (*soundBefore)(AudioUnit) = AudioOutputUnitStart;
static OSStatus soundStarted(AudioUnit unit) {
    L2FilmHear(unit);
    return soundBefore(unit);
}

void L2FilmInit(void) {
    litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, AudioOutputUnitStart, soundStarted, nil);
}

void L2RestInit(void) {
    static int me;
    for (NSString *word in @[@"away", @"back", @"wake", @"hush"]) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), &me, heard, (__bridge CFStringRef)L2RestName(getpid(), word), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) { inactive = YES; }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) { inactive = NO; }];
}
