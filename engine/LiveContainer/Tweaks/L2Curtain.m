#import "L2Curtain.h"

static const double Fall = 0.24, Dark = 0.1, Rise = 0.35;

@implementation L2Curtain { CFTimeInterval began; }

+ (instancetype)over:(UIWindow *)window {
    L2Curtain *curtain = [[self alloc] initWithFrame:window.bounds];
    curtain.backgroundColor = UIColor.blackColor;
    curtain.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    curtain.userInteractionEnabled = NO;
    curtain.layer.zPosition = 1000;   // over whatever is put up after it
    curtain->began = CACurrentMediaTime();
    UIView *still = [window snapshotViewAfterScreenUpdates:NO];
    if (still) {
        still.center = CGPointMake(CGRectGetMidX(curtain.bounds), CGRectGetMidY(curtain.bounds));
        still.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        [curtain addSubview:still];
        [UIView animateWithDuration:Fall delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ still.alpha = 0; } completion:^(BOOL done) { [still removeFromSuperview]; }];
    }
    [window addSubview:curtain];
    return curtain;
}

- (void)lift {
    double wait = MAX(0, Fall + Dark - (CACurrentMediaTime() - began));
    [UIView animateWithDuration:Rise delay:wait options:UIViewAnimationOptionCurveEaseOut animations:^{ self.alpha = 0; } completion:^(BOOL done) { [self removeFromSuperview]; }];
}

+ (void)closeThen:(void (^)(void))then {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self closeThen:then]; }); return; }
    BOOL covered = NO;
    for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState == UISceneActivationStateUnattached) continue;
        UIWindow *top = nil;
        for (UIWindow *window in scene.windows) if (!window.hidden && window.alpha > 0 && (!top || window.windowLevel >= top.windowLevel)) top = window;
        if (!top) continue;
        L2Curtain *curtain = [[self alloc] initWithFrame:top.bounds];   // also takes every press from here on
        curtain.backgroundColor = UIColor.blackColor;
        curtain.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        curtain.layer.zPosition = 2000;
        curtain.alpha = 0;
        [top addSubview:curtain];
        [UIView animateWithDuration:Fall delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ curtain.alpha = 1; } completion:nil];
        covered = YES;
    }
    // By the clock and not by the animation, so nothing on screen can keep it from going on
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, covered ? (int64_t)((Fall + Dark / 2) * NSEC_PER_SEC) : 0), dispatch_get_main_queue(), then);
}
@end
