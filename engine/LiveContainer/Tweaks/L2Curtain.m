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
@end
