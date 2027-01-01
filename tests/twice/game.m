// Stands in for a game in a process of its own: it starts, and stays until it's ended.
@import Foundation;
@interface Game : NSObject <NSExtensionRequestHandling>
@end
@implementation Game
- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context {
    static NSMutableArray *kept;
    if (!kept) kept = [NSMutableArray array];
    [kept addObject:context];
}
@end
