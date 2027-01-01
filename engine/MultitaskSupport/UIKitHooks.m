//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
@import ObjectiveC;
#import "utils.h"
#import "UIKitPrivate+MultitaskSupport.h"
#import "../LiveContainer/L2Trail.h"

static BOOL LCHasRemoteSheetProviderSelector;

UIEdgeInsets LCUIEdgeInsetsRotateToOrientation(UIEdgeInsets insets, UIInterfaceOrientation orientation) {
    switch(orientation) {
        case UIInterfaceOrientationLandscapeLeft:
            return UIEdgeInsetsMake(insets.left, 0, insets.right, insets.bottom);
        case UIInterfaceOrientationLandscapeRight:
            return UIEdgeInsetsMake(insets.left, insets.bottom, insets.right, 0);
        default:
            return insets;
    }
}

// Fix _UIPrototypingMenuSlider not continually updating its value on iOS 17+
API_AVAILABLE(ios(17.0))
@implementation _UIFluidSliderInteraction(Hook)
- (NSInteger)_state {
    return 2;
}
@end

@interface FBScene(hooks)
- (void)hook__performUpdateWithoutActivation:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
@end

static const void *L2SceneBack = &L2SceneBack, *L2SceneFront = &L2SceneFront;
void L2KeepSceneBack(FBScene *scene, BOOL back) {
    objc_setAssociatedObject(scene, L2SceneBack, back ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Moving a game's view to the full screen and turning it makes UIKit send the game to the background for a moment. A game
// that's just starting can be holding files open then, and iOS ends a process that does so in the background without a word.
// Played again, a game starts faster and gets to that point sooner.
void L2KeepSceneFront(FBScene *scene, BOOL front) {
    if (scene) objc_setAssociatedObject(scene, L2SceneFront, front ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// Hook to fix safe area scaling and orientation. We use superview's safeAreaInsets because self one tends to bug out with certain scaling, and also allows us to customize safe area while in PiP mode later on.
/// This hook applies across 18.0-27.0. 17.4+ is uncertain.
API_AVAILABLE(ios(17.0))
void hook_FBScene_performUpdateWithoutActivation(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    // We don't wanna mess up system extensions on iOS 26+
    if(LCHasRemoteSheetProviderSelector && self.ui_viewServiceComponent) {
        [self hook__performUpdateWithoutActivation:updateBlock];
        return;
    }
    
    _UISceneHostingController *controller = self.delegate;
    _UISceneHostingView *view = controller.sceneView;
    id wrappedBlock = ^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
        updateBlock(settings, context);
#if TARGET_OS_SIMULATOR
        L2TrailAdd([NSString stringWithFormat:@"TRACE asked for: front %d, reasons %lu", settings.foreground, (unsigned long)settings.deactivationReasons]);
#endif
        if (objc_getAssociatedObject(self, L2SceneBack)) settings.foreground = NO;
        else if (objc_getAssociatedObject(self, L2SceneFront)) {
            if (!settings.foreground || settings.deactivationReasons) {
#if TARGET_OS_SIMULATOR
                L2TrailAdd([NSString stringWithFormat:@"Launcher: kept it in front (%d, %lu) %@", settings.foreground, (unsigned long)settings.deactivationReasons,
                            [[NSThread.callStackSymbols subarrayWithRange:NSMakeRange(2, MIN(14, NSThread.callStackSymbols.count - 2))] componentsJoinedByString:@" / "]]);
#endif
                settings.foreground = YES;
                settings.deactivationReasons = 0;
            }
        }
        CGAffineTransform transform = view.transform;
        UIEdgeInsets orig = view.superview.safeAreaInsets;
        if(LCHasRemoteSheetProviderSelector && UIInterfaceOrientationIsLandscape(settings.interfaceOrientation)) {
            // apps with glass has an extra top safe area space, so clear it (will it cause inconsistencies?)
            orig.top = 0;
        }
        UIEdgeInsets insets = UIEdgeInsetsMake(orig.top / transform.d, orig.left / transform.a, orig.bottom / transform.d, orig.right / transform.a);
        if(@available(iOS 19.0, *)) {
            settings.safeAreaEdgeInsets = insets;
            // fix orientation
            settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(insets, settings.interfaceOrientation);
        } else {
            settings.safeAreaInsetsPortrait = insets;
        }
    };
    [self hook__performUpdateWithoutActivation:wrappedBlock];
}

#if TARGET_OS_SIMULATOR
#import <dlfcn.h>
/// For the reopening test: every call that could send a game's scene somewhere else, with where it came from.
static void L2Trace(Class type, NSString *name) {
    SEL call = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(type, call);
    if (!method) return;
    int count = method_getNumberOfArguments(method);
    char kind[8] = {0};
    method_getReturnType(method, kind, sizeof(kind));
    if (kind[0] != 'v' || count > 6) return;
    IMP before = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^(id me, void *a, void *b, void *c, void *d) {
        NSArray *stack = NSThread.callStackSymbols;
        NSMutableArray *places = [NSMutableArray array];
        for (NSUInteger i = 1; i < MIN(stack.count, 16u); i++) {
            NSArray *parts = [[stack[i] stringByReplacingOccurrencesOfString:@"0x" withString:@"\t0x"] componentsSeparatedByString:@"\t"];
            [places addObject:[parts.lastObject length] > 19 ? [parts.lastObject substringFromIndex:19] : parts.lastObject];
        }
        L2TrailAdd([NSString stringWithFormat:@"TRACE %@ %@: %@", [type description], name, [places componentsJoinedByString:@" < "]]);
        ((void (*)(id, SEL, void *, void *, void *, void *))before)(me, call, a, b, c, d);
    }));
}
#endif

void UIKitFixesInit(void) {
#if TARGET_OS_SIMULATOR
    for (NSString *type in @[@"FBScene", @"_UISceneHostingController", @"_UIScenePresenter"]) {
        Class class = NSClassFromString(type);
        unsigned count = 0;
        Method *all = class_copyMethodList(class, &count);
        NSMutableArray *names = [NSMutableArray array];
        for (unsigned i = 0; i < count; i++) {
            NSString *name = NSStringFromSelector(method_getName(all[i]));
            if ([name.lowercaseString containsString:@"activat"] || [name.lowercaseString containsString:@"updatesettings"] || [name.lowercaseString containsString:@"foreground"] || [name.lowercaseString containsString:@"performupdate"]) [names addObject:name];
        }
        free(all);
        NSLog(@"TRACE %@ has %@", type, [names componentsJoinedByString:@" "]);
        for (NSString *name in names) if (![name hasPrefix:@"is"] && ![name hasPrefix:@"_is"]) L2Trace(class, name);
    }
#endif
    if (@available(iOS 17.0, *)) {
        Class FBSceneClass = PrivClass(FBScene);
        LCHasRemoteSheetProviderSelector = [FBSceneClass instancesRespondToSelector:@selector(ui_viewServiceComponent)];
        class_addMethod(FBSceneClass, @selector(hook__performUpdateWithoutActivation:), (IMP)hook_FBScene_performUpdateWithoutActivation, "v@:@");
        swizzle(FBSceneClass, @selector(_performUpdateWithoutActivation:), @selector(hook__performUpdateWithoutActivation:));
    }
}
