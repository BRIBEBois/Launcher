#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#import "L2Screen.h"
NS_ASSUME_NONNULL_BEGIN

/// Films a game from the inside: the pictures it draws and the sound it makes, and nothing else on the phone. There's
/// nothing to ask iPhone for, because it's the game keeping its own output.
@interface L2Film : NSObject
@property(class, nonatomic, readonly) L2Film *shared;
@property(nonatomic, readonly) BOOL running;
/// `style` says which TV filter is on, frame by frame, so the film looks like the screen does.
/// `started` hears NO if the game draws in a way that can't be filmed.
- (void)startIn:(NSURL *)folder game:(NSString *)key title:(NSString *)title style:(L2TVStyle (^)(void))style started:(void (^)(BOOL works))started;
/// Finishes the film. `done` hears what to say about it, or nil if nothing was being filmed.
- (void)stop:(void (^)(NSString * _Nullable note))done;
@end

/// Listens for the game starting its sound. Called before the game's own code runs.
void L2FilmInit(void);
/// A sound output that was just started.
void L2FilmHear(AudioUnit unit);

NS_ASSUME_NONNULL_END
