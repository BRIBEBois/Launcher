#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

/// A short record of how the last game started beside the launcher. A game that only shows black can't say what's wrong
/// itself, so this keeps how far it got. It stays on the iPhone.

/// The launcher starts a new record just before the game's process.
void L2TrailBegin(NSString *game);
/// The game's process joins it: crashes, memory, and what the game prints in its first minutes.
void L2TrailJoin(NSString * _Nullable group);
/// One line, from either side.
void L2TrailAdd(NSString *step);
/// The steps so far, the oldest first.
NSString *L2TrailSteps(void);
/// The steps, then the end of what the game printed.
NSString *L2TrailText(void);

/// The step that means there's something to see.
extern NSString *const L2TrailWindow;

/// What the launcher calls out to one game's process: "away", "back", "wake" or "hush" (Tweaks/L2Rest.m),
/// and "recording", "idle" or "note" for its menu (StrataGuestControls.m).
static inline NSString *L2RestName(int pid, NSString *word) { return [NSString stringWithFormat:@"io.github.bribebois.launcher2.game.%d.%@", pid, word]; }

NS_ASSUME_NONNULL_END
