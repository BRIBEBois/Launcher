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
- (void)hook_updateSettings:(void (^)(UIMutableApplicationSceneSettings *settings))updateBlock;
- (void)hook__performUpdateWithoutActivation:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
@end

static const void *L2SceneBack = &L2SceneBack, *L2SceneFront = &L2SceneFront, *L2SceneSize = &L2SceneSize;
void L2KeepSceneBack(FBScene *scene, BOOL back) {
    objc_setAssociatedObject(scene, L2SceneBack, back ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// A game's view leaves the launcher's window for a moment on its way to the full screen, and UIKit sends the game to the
// background while it's in between (_UISceneHostingActivationStateHostComponent). A game that's just starting can be holding
// files open then, and iOS ends a process that does so in the background without a word. Played again, a game starts faster,
// so that moment comes while it's still loading.
void L2KeepSceneFront(FBScene *scene, BOOL front) {
    if (scene) objc_setAssociatedObject(scene, L2SceneFront, front ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// While a game's view is on its way, it can be in no window for a moment, and then the size worked out for the game's screen
// comes to nothing. A game that starts just then asks Metal for a picture of 0 by 0, which ends it on the spot. So a game
// that fills the screen is never told of a screen without a size.
void L2KeepSceneSize(FBScene *scene, CGSize upright) {
    if (scene) objc_setAssociatedObject(scene, L2SceneSize, [NSValue valueWithCGSize:upright], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void keepSize(FBScene *scene, UIMutableApplicationSceneSettings *settings) {
    NSValue *upright = objc_getAssociatedObject(scene, L2SceneSize);
    if (!upright || ![settings respondsToSelector:@selector(setFrame:)] || (settings.frame.size.width >= 1 && settings.frame.size.height >= 1)) return;
    CGRect now = [(UIApplicationSceneSettings *)scene.settings frame];
    if (now.size.width < 1 || now.size.height < 1) now = (CGRect){CGPointZero, upright.CGSizeValue};
    settings.frame = now;
    L2TrailAdd([NSString stringWithFormat:@"Launcher: kept its screen at %.0f by %.0f", now.size.width, now.size.height]);
}

static void stayInFront(FBScene *scene, UIMutableApplicationSceneSettings *settings) {
    if (!objc_getAssociatedObject(scene, L2SceneFront) || objc_getAssociatedObject(scene, L2SceneBack)) return;
    if (![settings respondsToSelector:@selector(setForeground:)] || settings.foreground) return;
    settings.foreground = YES;
    L2TrailAdd(@"Launcher: kept it in front");
}

static void hook_FBScene_updateSettings(FBScene *self, SEL _cmd, void (^update)(UIMutableApplicationSceneSettings *)) {
    if ((!objc_getAssociatedObject(self, L2SceneFront) && !objc_getAssociatedObject(self, L2SceneSize)) || ![(id)update isKindOfClass:NSClassFromString(@"NSBlock")]) {
        [self hook_updateSettings:update];
        return;
    }
    [self hook_updateSettings:^(UIMutableApplicationSceneSettings *settings) {
        update(settings);
        stayInFront(self, settings);
        keepSize(self, settings);
    }];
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
        if (objc_getAssociatedObject(self, L2SceneBack)) settings.foreground = NO;
        stayInFront(self, settings);
        keepSize(self, settings);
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

void UIKitFixesInit(void) {
    if (@available(iOS 17.0, *)) {
        Class FBSceneClass = PrivClass(FBScene);
        LCHasRemoteSheetProviderSelector = [FBSceneClass instancesRespondToSelector:@selector(ui_viewServiceComponent)];
        class_addMethod(FBSceneClass, @selector(hook__performUpdateWithoutActivation:), (IMP)hook_FBScene_performUpdateWithoutActivation, "v@:@");
        swizzle(FBSceneClass, @selector(_performUpdateWithoutActivation:), @selector(hook__performUpdateWithoutActivation:));
        SEL update = NSSelectorFromString(@"updateSettings:");
        if ([FBSceneClass instancesRespondToSelector:update]) {
            class_addMethod(FBSceneClass, @selector(hook_updateSettings:), (IMP)hook_FBScene_updateSettings, "v@:@?");
            swizzle(FBSceneClass, update, @selector(hook_updateSettings:));
        }
    }
}
