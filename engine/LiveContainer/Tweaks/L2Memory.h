#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN

/// The setting that shows it, for every game: switched in a game's menu, or in the launcher under Games stored inside.
extern NSString *const L2MemoryShown;

/// In bytes, counted the way iPhone does when it decides to end a game.
typedef struct {
    uint64_t used, most;   // now, and the most since the game started
    uint64_t limit;        // 0 when iPhone doesn't say, as on a test iPhone
} L2Memory;
L2Memory L2MemoryNow(void);

/// How much memory the game uses, on a small bar at the top of its screen. The game draws it itself, so it's the same beside
/// the launcher and with the whole app. Touches go straight through it, and it isn't in recordings.
@interface L2MemoryView : UIView
@property(nonatomic, readonly) L2Memory memory;
@property(nonatomic, readonly) NSString *words;
- (void)show:(L2Memory)memory;
/// Puts it in place on the game's screen, whichever way the phone is held.
- (void)keepIn:(UIWindow *)window;
/// Fades out and goes.
- (void)leave;
@end

NS_ASSUME_NONNULL_END
