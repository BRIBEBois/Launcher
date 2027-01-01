#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN

/// Covers the change from the launcher to a game: what's on screen fades to black, and the game comes up out of it.
/// The game's own screen is set up underneath straight away, so nothing waits for the fade.
@interface L2Curtain : UIView
+ (instancetype)over:(UIWindow *)window;
/// Shows what's underneath, once the fade to black is done.
- (void)lift;
/// Fades everything on screen to black before the app starts itself again as a game, or as the launcher, and then goes on.
/// It always goes on, also with nothing on screen to cover.
+ (void)closeThen:(void (^)(void))then NS_SWIFT_NAME(close(then:));
@end

NS_ASSUME_NONNULL_END
