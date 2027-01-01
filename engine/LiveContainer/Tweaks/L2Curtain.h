#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN

/// Covers the change from the launcher to a game: what's on screen fades to black, and the game comes up out of it.
/// The game's own screen is set up underneath straight away, so nothing waits for the fade.
@interface L2Curtain : UIView
+ (instancetype)over:(UIWindow *)window;
/// Shows what's underneath, once the fade to black is done.
- (void)lift;
@end

NS_ASSUME_NONNULL_END
