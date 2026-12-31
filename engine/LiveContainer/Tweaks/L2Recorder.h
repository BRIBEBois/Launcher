#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

/// Records gameplay with iPhone's own screen capture. iPhone asks first, every time. The film goes into the recordings
/// folder, with a note of which game it was, and stays on the iPhone.
@interface L2Recorder : NSObject
@property(class, nonatomic, readonly) L2Recorder *shared;
/// Starts a recording, or stops the one that's running. `tell` hears "recording" and "idle", with something to say or nil.
- (void)toggleFor:(NSString *)key title:(NSString *)title tell:(void (^)(NSString *word, NSString * _Nullable note))tell;
/// Stops and keeps the recording, if there is one, and then goes on.
- (void)stopThen:(void (^ _Nullable)(void))done;
@end

/// Where recordings are kept: <id>.mp4 with <id>.json beside it.
NSURL * _Nullable L2RecordingsFolder(void);

NS_ASSUME_NONNULL_END
