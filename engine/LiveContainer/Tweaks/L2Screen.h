#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN

/// How the picture looks. Every game starts with its own picture, and a style is only ever put on by hand.
typedef NS_ENUM(NSInteger, L2TVStyle) {
    L2TVNormal, L2TVArcade, L2TVAnalog, L2TVTape, L2TVMono, L2TVGreen, L2TVAmber, L2TVPocket, L2TVCount
};
NSString *L2TVName(L2TVStyle style);

/// What makes up a style. The film of a game draws the same things (L2Film.m).
typedef struct {
    float colour;                   // 0 is grey, 1 is as it was, more is richer
    float strong[3], lift[3];       // red, green, blue: how strong, and what black turns into
    float soft;                     // blur, in points
    float lines, mask;              // dark lines across, coloured stripes down
    float grid;                     // the gaps between the dots of a small screen
    float edge, bend;               // dark edges, and how far the corners curve in
    float grain, band;              // static, and the bright bar that rolls down
    BOOL tape, glass;
} L2TVLook;
L2TVLook L2TVLookFor(L2TVStyle style);

/// The glass over a picture: lines, static, dark edges. Touches go straight through it.
@interface L2TVView : UIView
@property(nonatomic) BOOL still;   // nothing moves, as in the small previews
- (void)show:(L2TVStyle)style on:(UIView *)picture;
@end

/// The menu that opens from the small house over a game.
@interface L2GameMenu : NSObject
@property(nonatomic, copy, nullable) void (^home)(void);
@property(nonatomic, copy, nullable) void (^record)(void);
@property(nonatomic) BOOL recording;
@property(nonatomic) BOOL memory;                                     // whether the memory bar is showing
@property(nonatomic, copy, nullable) void (^showMemory)(BOOL show);
@property(nonatomic, weak, nullable) UIView *top;                     // what's at the top of the screen already, so a line goes below it
@property(nonatomic, readonly) BOOL isOpen;
@property(nonatomic) L2TVStyle style;
@property(nonatomic, readonly, nullable) UIView *cover, *card;
@property(nonatomic, readonly, nullable) L2TVView *glass;
- (instancetype)initWithButton:(UIView *)button;
- (void)open;
- (void)openFilters;
- (void)close;
/// Games build their screens at their own pace, so the glass and the menu are put back in their places now and then.
- (void)keep;
/// A line at the top of the screen that goes away by itself.
- (void)say:(NSString *)words;
@end

NS_ASSUME_NONNULL_END
