#import <Foundation/Foundation.h>

/// Times one game while it's in front. Each stretch in front is one small JSON file in the shared app group
/// (Library/StrataPlay), rewritten every ten seconds, so a crash or a kill loses ten seconds at most.
/// The launcher reads the finished files, adds them to its own log and deletes them.
@interface StrataPlayJournal : NSObject
/// key is Strata's own app key, "local:com.example.game.app" or "shared:com.example.game.app".
- (instancetype)initWithFolder:(NSURL *)folder key:(NSString *)key name:(NSString *)name;
- (void)resume;   // the game came to the front; does nothing when it's already there
- (void)pause;    // it left the front, or closed; does nothing when it's already away
@end

/// The folder in the shared app group, or nil when there is none.
NSURL *StrataPlayFolder(NSURL *appGroup);
/// For a game that runs inside Strata's own process, where nothing else is left to watch it.
void StrataPlayTrackInProcess(NSURL *appGroup, NSString *key, NSString *name);
