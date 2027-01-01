#import <QuartzCore/QuartzCore.h>
#import "L2Screen.h"

// The menu inside a game, and the old-screen styles in it. Colour and softness come from Core Animation filters on the
// game's own picture; the lines, static and curved glass are drawn in a view on top that ignores touches.

@interface CAFilter : NSObject
+ (instancetype)filterWithType:(NSString *)type;
@end

NSString *L2TVName(L2TVStyle style) {
    switch (style) {
        case L2TVArcade: return @"Arcade";
        case L2TVAnalog: return @"Analog TV";
        case L2TVTape: return @"VHS";
        case L2TVMono: return @"B&W TV";
        case L2TVGreen: return @"Green";
        case L2TVAmber: return @"Amber";
        case L2TVPocket: return @"Pocket";
        default: return @"Normal";
    }
}

L2TVLook L2TVLookFor(L2TVStyle style) {
    switch (style) {
        case L2TVArcade: return (L2TVLook){ .colour = 1.3, .strong = {1.38, 1.38, 1.42}, .lift = {-0.02, -0.02, -0.015}, .soft = 0.35, .lines = 0.62, .mask = 0.13,
            .edge = 0.62, .bend = 0.026, .band = 0.045, .glass = YES };
        case L2TVAnalog: return (L2TVLook){ .colour = 0.82, .strong = {1.2, 1.1, 0.98}, .lift = {0.03, 0.025, 0.035}, .soft = 0.9, .lines = 0.34, .mask = 0.05,
            .edge = 0.7, .bend = 0.034, .grain = 0.13, .band = 0.10, .glass = YES };
        case L2TVTape: return (L2TVLook){ .colour = 0.72, .strong = {1.08, 0.94, 1.08}, .lift = {0.055, 0.03, 0.075}, .soft = 1.1, .lines = 0.24,
            .edge = 0.3, .grain = 0.11, .tape = YES };
        case L2TVMono: return (L2TVLook){ .colour = 0, .strong = {1.22, 1.24, 1.28}, .lift = {-0.02, -0.02, -0.015}, .soft = 0.7, .lines = 0.4,
            .edge = 0.85, .bend = 0.034, .grain = 0.15, .band = 0.07, .glass = YES };
        case L2TVGreen: return (L2TVLook){ .colour = 0, .strong = {0.22, 1.35, 0.42}, .lift = {0.0, 0.035, 0.012}, .soft = 0.4, .lines = 0.55,
            .edge = 0.6, .bend = 0.022, .band = 0.05, .glass = YES };
        case L2TVAmber: return (L2TVLook){ .colour = 0, .strong = {1.5, 0.92, 0.14}, .lift = {0.04, 0.016, 0.0}, .soft = 0.4, .lines = 0.55,
            .edge = 0.6, .bend = 0.022, .band = 0.05, .glass = YES };
        case L2TVPocket: return (L2TVLook){ .colour = 0, .strong = {0.66, 0.70, 0.42}, .lift = {0.14, 0.19, 0.12}, .grid = 0.34, .edge = 0.22 };
        default: return (L2TVLook){ .colour = 1, .strong = {1, 1, 1} };
    }
}

/// Red, green and blue out of red, green and blue in: colour first, then strength, then what black turns into.
static id colourFilter(L2TVLook l) {
    typedef struct { float m[20]; } Matrix;
    static const float grey[3] = {0.2126f, 0.7152f, 0.0722f};
    Matrix matrix = {{0}};
    for (int to = 0; to < 3; to++) {
        for (int from = 0; from < 3; from++) matrix.m[to * 5 + from] = l.strong[to] * ((1 - l.colour) * grey[from] + (to == from ? l.colour : 0));
        matrix.m[to * 5 + 4] = l.lift[to];
    }
    matrix.m[19] = 1;   // solid, whatever the game left in its picture's transparency
    CAFilter *filter = [NSClassFromString(@"CAFilter") filterWithType:@"colorMatrix"];
    [filter setValue:[NSValue valueWithBytes:&matrix objCType:"{CAColorMatrix=ffffffffffffffffffff}"] forKey:@"inputColorMatrix"];
    return filter;
}

static id softFilter(float radius) {
    CAFilter *filter = [NSClassFromString(@"CAFilter") filterWithType:@"gaussianBlur"];
    [filter setValue:@(radius) forKey:@"inputRadius"];
    [filter setValue:@YES forKey:@"inputNormalizeEdges"];
    return filter;
}

#pragma mark - Small pictures that repeat

/// Draws one tile, a pixel at a time. The colours come back already multiplied by how solid they are.
static UIColor *pattern(int wide, int high, CGFloat scale, void (^pixel)(int x, int y, float *red, float *green, float *blue, float *solid)) {
    NSMutableData *data = [NSMutableData dataWithLength:wide * high * 4];
    unsigned char *bytes = data.mutableBytes;
    for (int y = 0; y < high; y++) for (int x = 0; x < wide; x++) {
        float c[4] = {0};
        pixel(x, y, &c[0], &c[1], &c[2], &c[3]);
        for (int i = 0; i < 4; i++) bytes[(y * wide + x) * 4 + i] = (unsigned char)(MIN(MAX(c[i], 0), 1) * 255);
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef source = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGImageRef image = CGImageCreate(wide, high, 8, 32, wide * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast, source, NULL, false, kCGRenderingIntentDefault);
    UIColor *made = [UIColor colorWithPatternImage:[UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp]];
    CGImageRelease(image);
    CGDataProviderRelease(source);
    CGColorSpaceRelease(space);
    return made;
}

/// Lines across every two points, with red, green and blue stripes down that shift along every other line, like the
/// slots in a tube.
static UIColor *tube(float lines, float mask, CGFloat scale) {
    static const float dark[6] = {0.0f, 0.12f, 0.5f, 1.0f, 0.5f, 0.12f};
    return pattern(6, 12, scale, ^(int x, int y, float *red, float *green, float *blue, float *solid) {
        float shade = lines * dark[y % 6];
        int stripe = ((x + (y >= 6 ? 3 : 0)) % 6) / 2;
        float light = mask * (1 - shade);
        *red = stripe == 0 ? light : 0;
        *green = stripe == 1 ? light : 0;
        *blue = stripe == 2 ? light : 0;
        *solid = shade + mask * (1 - shade);
    });
}

static UIColor *dots(float grid, CGFloat scale) {
    return pattern(6, 6, scale, ^(int x, int y, float *red, float *green, float *blue, float *solid) {
        *solid = grid * (x == 0 || y == 0 ? 1 : (x == 5 || y == 5 ? 0.35f : 0));
        *red = 0.55f * *solid;
        *green = 0.62f * *solid;
        *blue = 0.42f * *solid;
    });
}

static UIColor *noise(float grain, int wide, int high, CGFloat scale) {
    return pattern(wide, high, scale, ^(int x, int y, float *red, float *green, float *blue, float *solid) {
        float value = arc4random_uniform(1000) / 999.0f, strength = grain * (arc4random_uniform(1000) / 999.0f) * 2;
        *solid = strength;
        *red = *green = *blue = value * strength;
    });
}

#pragma mark - The glass

@implementation L2TVView {
    L2TVStyle style;
    CGSize built;
    __weak UIView *picture;
    UIView *inside;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        self.clipsToBounds = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    return self;
}

- (void)show:(L2TVStyle)wanted on:(UIView *)view {
    if (picture && picture != view) picture.layer.filters = nil;
    BOOL same = wanted == style && picture == view && (style == L2TVNormal || view.layer.filters.count);
    BOOL rebuild = wanted != style;
    style = wanted;
    picture = view;
    self.hidden = style == L2TVNormal;
    if (!same) {
        L2TVLook l = L2TVLookFor(style);
        NSMutableArray *filters = [NSMutableArray new];
        if (style != L2TVNormal) {
            id soft = l.soft > 0 ? softFilter(l.soft) : nil, colour = colourFilter(l);
            if (soft) [filters addObject:soft];
            if (colour) [filters addObject:colour];
        }
        view.layer.filters = filters.count ? filters : nil;
    }
    if (rebuild) { built = CGSizeZero; [self setNeedsLayout]; }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (CGSizeEqualToSize(built, self.bounds.size)) return;
    built = self.bounds.size;
    [inside removeFromSuperview];
    inside = nil;
    if (style == L2TVNormal || built.width < 4 || built.height < 4) return;
    inside = [[UIView alloc] initWithFrame:self.bounds];
    [self addSubview:inside];
    [self build:L2TVLookFor(style)];
}

- (UIView *)sheet:(UIColor *)colour frame:(CGRect)frame {
    UIView *view = [[UIView alloc] initWithFrame:frame];
    view.backgroundColor = colour;
    view.opaque = NO;
    [inside addSubview:view];
    return view;
}

/// Jumps from one place to the next rather than sliding, like static does.
- (void)jump:(UIView *)view key:(NSString *)key to:(NSArray *)values over:(double)seconds {
    CAKeyframeAnimation *moves = [CAKeyframeAnimation animationWithKeyPath:key];
    moves.values = values;
    moves.calculationMode = kCAAnimationDiscrete;
    moves.duration = seconds;
    moves.repeatCount = HUGE_VALF;
    moves.removedOnCompletion = NO;   // it carries on after the game was put away
    moves.preferredFrameRateRange = CAFrameRateRangeMake(8, 30, 15);
    [view.layer addAnimation:moves forKey:key];
}

- (void)slide:(UIView *)view from:(CGFloat)from to:(CGFloat)to over:(double)seconds {
    CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position.y"];
    slide.fromValue = @(from);
    slide.toValue = @(to);
    slide.duration = seconds;
    slide.repeatCount = HUGE_VALF;
    slide.removedOnCompletion = NO;
    slide.preferredFrameRateRange = CAFrameRateRangeMake(15, 60, 30);
    [view.layer addAnimation:slide forKey:@"slide"];
}

- (void)build:(L2TVLook)l {
    CGFloat w = built.width, h = built.height, scale = self.window.screen.scale ?: UIScreen.mainScreen.scale;
    CGRect all = CGRectMake(0, 0, w, h);
    BOOL moves = !self.still && !UIAccessibilityIsReduceMotionEnabled();

    if (l.grain > 0) {
        // A bigger sheet of static that jumps about, so no edge ever shows
        UIView *grain = [self sheet:noise(l.grain, 192, 192, self.still ? scale : scale / 1.5) frame:CGRectInset(all, -64, -64)];
        if (moves) {
            NSMutableArray *spots = [NSMutableArray new];
            for (int i = 0; i < 12; i++) [spots addObject:[NSValue valueWithCGPoint:CGPointMake(w / 2 + (int)arc4random_uniform(120) - 60, h / 2 + (int)arc4random_uniform(120) - 60)]];
            [self jump:grain key:@"position" to:spots over:0.8];
        }
    }
    if (l.band > 0 && moves) {
        CGFloat tall = h * 0.3;
        UIView *band = [self sheet:nil frame:CGRectMake(0, -tall, w, tall)];
        CAGradientLayer *light = [CAGradientLayer layer];
        light.frame = band.bounds;
        light.colors = @[(id)[UIColor colorWithWhite:1 alpha:0].CGColor, (id)[UIColor colorWithWhite:1 alpha:l.band].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        [band.layer addSublayer:light];
        [self slide:band from:-tall / 2 to:h + tall / 2 over:7];
    }
    if (l.tape) [self tape:moves];
    if (l.lines > 0) [self sheet:tube(l.lines, l.mask, scale) frame:all];
    if (l.grid > 0) [self sheet:dots(l.grid, scale) frame:all];
    if (l.edge > 0) {
        CAGradientLayer *edge = [CAGradientLayer layer];
        edge.type = kCAGradientLayerRadial;
        edge.frame = all;
        edge.startPoint = CGPointMake(0.5, 0.5);
        edge.endPoint = CGPointMake(1.2, 1.2);
        edge.colors = @[(id)UIColor.clearColor.CGColor, (id)[UIColor colorWithWhite:0 alpha:l.edge * 0.25].CGColor, (id)[UIColor colorWithWhite:0 alpha:l.edge].CGColor];
        edge.locations = @[@0.5, @0.78, @1];
        [inside.layer addSublayer:edge];
    }
    if (l.glass) {
        CAGradientLayer *shine = [CAGradientLayer layer];
        shine.frame = all;
        shine.startPoint = CGPointMake(0, 0);
        shine.endPoint = CGPointMake(0.55, 0.8);
        shine.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.09].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.02].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        shine.locations = @[@0, @0.45, @0.46];
        [inside.layer addSublayer:shine];
    }
    if (l.bend > 0) [inside.layer addSublayer:[self tubeEdge:l.bend * MIN(w, h)]];
}

/// The black round a curved tube: it reaches the edge in the middle of each side and curves in towards the corners.
- (CALayer *)tubeEdge:(CGFloat)in {
    CGFloat w = built.width, h = built.height;
    CGPoint corners[4] = {{in, in}, {w - in, in}, {w - in, h - in}, {in, h - in}};
    CGPoint pulls[4] = {{w / 2, -in}, {w + in, h / 2}, {w / 2, h + in}, {-in, h / 2}};
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:CGRectInset(self.bounds, -2, -2)];
    for (int side = 0; side < 4; side++) {
        CGPoint a = corners[side], c = pulls[side], b = corners[(side + 1) % 4];
        // Leaves room at both ends for the rounded corner, which is the same size on every side
        CGFloat cut = MIN(0.3, 3.2 * in / hypot(b.x - a.x, b.y - a.y)), s = cut, e = 1 - cut;
        CGPoint (^at)(CGFloat) = ^(CGFloat t) {
            CGFloat u = 1 - t;
            return CGPointMake(u * u * a.x + 2 * t * u * c.x + t * t * b.x, u * u * a.y + 2 * t * u * c.y + t * t * b.y);
        };
        CGPoint pull = CGPointMake((1 - s) * (1 - e) * a.x + (s * (1 - e) + e * (1 - s)) * c.x + s * e * b.x,
                                   (1 - s) * (1 - e) * a.y + (s * (1 - e) + e * (1 - s)) * c.y + s * e * b.y);
        if (side == 0) [path moveToPoint:at(s)];
        else [path addQuadCurveToPoint:at(s) controlPoint:a];
        [path addQuadCurveToPoint:at(e) controlPoint:pull];
        if (side == 3) {
            CGPoint first = corners[0], second = corners[1], p = pulls[0];
            CGFloat t = MIN(0.3, 3.2 * in / hypot(second.x - first.x, second.y - first.y)), u = 1 - t;
            [path addQuadCurveToPoint:CGPointMake(u * u * first.x + 2 * t * u * p.x + t * t * second.x, u * u * first.y + 2 * t * u * p.y + t * t * second.y) controlPoint:first];
        }
    }
    [path closePath];
    CAShapeLayer *edge = [CAShapeLayer layer];
    edge.path = path.CGPath;
    edge.fillRule = kCAFillRuleEvenOdd;
    edge.fillColor = UIColor.blackColor.CGColor;
    return edge;
}

/// A tape that's been played a few times: a torn strip along the bottom, another that crawls up, and PLAY in the corner.
- (void)tape:(BOOL)moves {
    CGFloat w = built.width, h = built.height, scale = self.window.screen.scale ?: UIScreen.mainScreen.scale, tall = MAX(3, h * 0.028);
    for (int i = 0; i < 2; i++) {
        if (i && !moves) break;
        UIView *strip = [self sheet:noise(i ? 0.22 : 0.42, 256, 24, scale / 3) frame:CGRectMake(-80, i ? h * 0.6 : h - tall * 1.3, w + 160, i ? tall * 0.6 : tall)];
        if (!moves) continue;
        NSMutableArray *spots = [NSMutableArray new];
        for (int n = 0; n < 9; n++) [spots addObject:@(w / 2 + (int)arc4random_uniform(150) - 75)];
        [self jump:strip key:@"position.x" to:spots over:0.6];
        if (i) [self slide:strip from:h + tall to:-tall over:11];
    }
    if (self.still) return;
    UILabel *play = [UILabel new];
    play.text = @"PLAY \u25B6\uFE0E";
    play.font = [UIFont monospacedSystemFontOfSize:22 weight:UIFontWeightBold];
    play.textColor = [UIColor colorWithWhite:1 alpha:0.92];
    play.shadowColor = [UIColor colorWithWhite:0 alpha:0.6];
    play.shadowOffset = CGSizeMake(1.5, 1.5);
    [play sizeToFit];
    UIEdgeInsets safe = self.window.safeAreaInsets;
    play.frame = CGRectOffset(play.bounds, MAX(safe.left, 24) + 4, MAX(safe.top, 20) + 4);
    [inside addSubview:play];
    [UIView animateWithDuration:0.5 delay:4 options:0 animations:^{ play.alpha = 0; } completion:^(BOOL done) { [play removeFromSuperview]; }];
}
@end

#pragma mark - The menu

/// A made-up view for the previews: a sunset over hills.
static UIImage *sample(CGSize size) {
    static UIImage *made;
    if (made && CGSizeEqualToSize(made.size, size)) return made;
    return made = [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGFloat w = size.width, h = size.height;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *sky = @[(id)[UIColor colorWithRed:0.20 green:0.30 blue:0.72 alpha:1].CGColor, (id)[UIColor colorWithRed:0.95 green:0.45 blue:0.45 alpha:1].CGColor, (id)[UIColor colorWithRed:1 green:0.80 blue:0.42 alpha:1].CGColor];
        CGGradientRef blend = CGGradientCreateWithColors(space, (__bridge CFArrayRef)sky, NULL);
        CGContextDrawLinearGradient(context.CGContext, blend, CGPointZero, CGPointMake(0, h * 0.75), kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(blend);
        CGColorSpaceRelease(space);
        [[UIColor colorWithRed:1 green:0.95 blue:0.75 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(w * 0.6, h * 0.28, h * 0.34, h * 0.34)] fill];
        [[UIColor colorWithRed:0.16 green:0.42 blue:0.34 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-w * 0.3, h * 0.6, w, h)] fill];
        [[UIColor colorWithRed:0.10 green:0.27 blue:0.27 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(w * 0.3, h * 0.7, w, h)] fill];
    }];
}

@implementation L2GameMenu {
    __weak UIView *button;
    CGSize opened;
    NSMutableArray<UIView *> *frames;   // the ring round each style
    UILabel *line;
}

static const CGFloat gap = 8, room = 12;

- (instancetype)initWithButton:(UIView *)from {
    if ((self = [super init])) button = from;
    return self;
}

- (BOOL)isOpen { return self.cover != nil; }

- (UIButton *)tile:(NSString *)symbol title:(NSString *)title tint:(UIColor *)tint act:(void (^)(void))act {
    UIButtonConfiguration *look = UIButtonConfiguration.filledButtonConfiguration;
    look.image = [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightSemibold]];
    look.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]}];
    look.imagePlacement = NSDirectionalRectEdgeTop;
    look.imagePadding = 7;
    look.contentInsets = NSDirectionalEdgeInsetsMake(8, 4, 8, 4);
    look.titleLineBreakMode = NSLineBreakByTruncatingTail;
    look.baseBackgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    look.baseForegroundColor = tint;
    look.background.cornerRadius = 16;
    look.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    UIButton *made = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction *action) { act(); }]];
    made.accessibilityLabel = title;
    return made;
}

/// Everything behind the menu closes it, so a tap meant for the menu never reaches the game.
- (UIView *)coverIn:(UIWindow *)window {
    if (self.cover.window == window) return self.cover;
    [self.cover removeFromSuperview];
    UIControl *cover = [[UIControl alloc] initWithFrame:window.bounds];
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    cover.layer.zPosition = 1001;
    cover.accessibilityViewIsModal = YES;
    [cover addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchDown];
    [window addSubview:cover];
    _cover = cover;
    opened = window.bounds.size;
    return cover;
}

- (UIView *)cardOf:(CGSize)size {
    [self.card removeFromSuperview];
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    card.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
    card.layer.cornerRadius = 24;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 0.5;
    card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor;
    _card = card;
    return card;
}

- (CGRect)area { return CGRectInset(UIEdgeInsetsInsetRect(self.cover.bounds, self.cover.window.safeAreaInsets), room, room); }

- (void)present {
    [self.cover addSubview:self.card];
    self.card.alpha = 0;
    self.card.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.card.alpha = 1;
        self.card.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)open {
    UIWindow *window = button.window;
    if (!window) return;
    [self coverIn:window];
    __weak typeof(self) weakSelf = self;
    UIColor *white = UIColor.whiteColor;
    NSArray<UIButton *> *tiles = @[
        [self tile:@"house.fill" title:@"Home" tint:white act:^{ [weakSelf close]; if (weakSelf.home) weakSelf.home(); }],
        [self tile:@"camera.filters" title:@"Filters" tint:white act:^{ [weakSelf openFilters]; }],
        [self tile:self.recording ? @"stop.circle.fill" : @"record.circle" title:self.recording ? @"Stop" : @"Record" tint:self.recording ? UIColor.systemRedColor : white
               act:^{ [weakSelf close]; if (weakSelf.record) weakSelf.record(); }],
        [self tile:@"memorychip" title:@"Memory" tint:white act:^{ [weakSelf close]; if (weakSelf.showMemory) weakSelf.showMemory(!weakSelf.memory); }],
    ];
    if (self.memory) {   // bright while it's on
        UIButtonConfiguration *look = tiles.lastObject.configuration;
        look.baseBackgroundColor = [UIColor colorWithWhite:1 alpha:0.92];
        look.baseForegroundColor = UIColor.blackColor;
        tiles.lastObject.configuration = look;
        tiles.lastObject.accessibilityTraits |= UIAccessibilityTraitSelected;
    }
    // Side by side, and narrower on a phone that's held upright
    CGSize each = CGSizeMake(MIN(92, floor(([self area].size.width - room * 2 - (tiles.count - 1) * gap) / tiles.count)), 80);
    UIView *card = [self cardOf:CGSizeMake(room * 2 + tiles.count * each.width + (tiles.count - 1) * gap, room * 2 + each.height)];
    [tiles enumerateObjectsUsingBlock:^(UIButton *tile, NSUInteger i, BOOL *stop) {
        tile.frame = CGRectMake(room + i * (each.width + gap), room, each.width, each.height);
        [card addSubview:tile];
    }];
    // Beside the small house, or above or below it where the screen is too narrow for that
    CGRect area = [self area], from = [button.superview convertRect:button.frame toView:self.cover], place = card.bounds;
    place.origin.x = CGRectGetMidX(from) < CGRectGetMidX(area) ? CGRectGetMaxX(from) + gap : CGRectGetMinX(from) - gap - place.size.width;
    place.origin.y = CGRectGetMidY(from) - place.size.height / 2;
    place.origin.x = MAX(CGRectGetMinX(area), MIN(place.origin.x, CGRectGetMaxX(area) - place.size.width));
    if (CGRectGetMinX(place) < CGRectGetMaxX(from) && CGRectGetMaxX(place) > CGRectGetMinX(from)) {
        place.origin.y = CGRectGetMaxY(from) + gap;
        if (CGRectGetMaxY(place) > CGRectGetMaxY(area)) place.origin.y = CGRectGetMinY(from) - gap - place.size.height;
    }
    place.origin.y = MAX(CGRectGetMinY(area), MIN(place.origin.y, CGRectGetMaxY(area) - place.size.height));
    card.frame = place;
    [self present];
}

/// Along the bottom, so the game shows above it and each style can be seen at its real size.
- (void)openFilters {
    UIWindow *window = button.window;
    if (!window) return;
    [self coverIn:window];
    CGRect area = [self area];
    CGSize each = CGSizeMake(78, 72), picture = CGSizeMake(78, 50);
    int columns = MIN((int)L2TVCount, (int)((area.size.width - room * 2 + gap) / (each.width + gap)));
    if (columns < L2TVCount) columns = MIN(columns, (L2TVCount + 1) / 2);   // two even rows rather than one short one
    int rows = (L2TVCount + columns - 1) / columns;
    CGFloat top = 44;
    UIView *card = [self cardOf:CGSizeMake(room * 2 + columns * each.width + (columns - 1) * gap, top + rows * each.height + (rows - 1) * gap + room)];

    __weak typeof(self) weakSelf = self;
    UIButton *back = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithHandler:^(UIAction *action) { [weakSelf open]; }]];
    [back setImage:[UIImage systemImageNamed:@"chevron.left" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    back.tintColor = UIColor.whiteColor;
    back.frame = CGRectMake(4, 0, 44, top);
    back.accessibilityLabel = @"Back";
    [card addSubview:back];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(60, 0, card.bounds.size.width - 120, top)];
    title.text = @"Filters";
    title.textAlignment = NSTextAlignmentCenter;
    title.textColor = UIColor.whiteColor;
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [card addSubview:title];
    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithHandler:^(UIAction *action) { [weakSelf close]; }]];
    [done setTitle:@"Done" forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    done.tintColor = UIColor.whiteColor;
    done.frame = CGRectMake(card.bounds.size.width - 66, 0, 60, top);
    [card addSubview:done];

    frames = [NSMutableArray new];
    for (int i = 0; i < L2TVCount; i++) {
        UIControl *tile = [[UIControl alloc] initWithFrame:CGRectMake(room + (i % columns) * (each.width + gap), top + (i / columns) * (each.height + gap), each.width, each.height)];
        UIView *frame = [[UIView alloc] initWithFrame:CGRectMake(0, 0, picture.width, picture.height)];
        frame.userInteractionEnabled = NO;
        frame.clipsToBounds = YES;
        frame.layer.cornerRadius = 11;
        frame.layer.cornerCurve = kCACornerCurveContinuous;
        UIImageView *view = [[UIImageView alloc] initWithImage:sample(picture)];
        view.frame = frame.bounds;
        [frame addSubview:view];
        L2TVView *glass = [[L2TVView alloc] initWithFrame:frame.bounds];
        glass.still = YES;
        [frame addSubview:glass];
        [glass show:i on:view];
        [tile addSubview:frame];
        [frames addObject:frame];
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(0, picture.height, each.width, each.height - picture.height)];
        name.text = L2TVName(i);
        name.textAlignment = NSTextAlignmentCenter;
        name.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        name.textColor = [UIColor colorWithWhite:1 alpha:0.9];
        name.adjustsFontSizeToFitWidth = YES;
        name.minimumScaleFactor = 0.8;
        [tile addSubview:name];
        tile.isAccessibilityElement = YES;
        tile.accessibilityLabel = L2TVName(i);
        tile.accessibilityTraits = UIAccessibilityTraitButton;
        [tile addAction:[UIAction actionWithHandler:^(UIAction *action) { weakSelf.style = i; }] forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:tile];
    }
    [self ring];
    CGRect place = card.bounds;
    place.origin = CGPointMake(CGRectGetMidX(area) - place.size.width / 2, CGRectGetMaxY(area) - place.size.height);
    card.frame = place;
    [self present];
}

- (void)ring {
    [frames enumerateObjectsUsingBlock:^(UIView *frame, NSUInteger i, BOOL *stop) {
        BOOL on = (NSInteger)i == self.style;
        frame.layer.borderWidth = on ? 3 : 0.5;
        frame.layer.borderColor = (on ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.25]).CGColor;
        UIView *tile = frame.superview;
        tile.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    }];
}

- (void)close {
    UIView *cover = self.cover;
    _cover = nil;
    _card = nil;
    frames = nil;
    cover.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.15 animations:^{ cover.alpha = 0; } completion:^(BOOL done) { [cover removeFromSuperview]; }];
}

- (void)setStyle:(L2TVStyle)style {
    _style = style;
    [self ring];
    [self keep];
}

- (void)keep {
    UIWindow *window = button.window;
    if (!window) return;
    if (self.isOpen && !CGSizeEqualToSize(window.bounds.size, opened)) [self close];   // the phone was turned
    UIView *game = window.rootViewController.view;
    if (self.style != L2TVNormal && !self.glass) _glass = [[L2TVView alloc] initWithFrame:window.bounds];
    if (self.glass && game) {
        if (self.glass.superview != window) {
            self.glass.frame = window.bounds;
            self.glass.layer.zPosition = 999;
            [window addSubview:self.glass];
        }
        // Above everything the game shows, and below the small house
        NSArray *order = window.subviews;
        if ([order indexOfObject:self.glass] + 1 != [order indexOfObject:button]) [window insertSubview:self.glass belowSubview:button];
        [self.glass show:self.style on:game];
    }
    if (self.isOpen && window.subviews.lastObject != self.cover) [window bringSubviewToFront:self.cover];
}

- (void)say:(NSString *)words {
    UIWindow *window = button.window;
    if (!window || !words.length) return;
    [line removeFromSuperview];
    UILabel *label = [UILabel new];
    label.text = words;
    label.numberOfLines = 6;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    label.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
    label.layer.cornerRadius = 18;
    label.layer.cornerCurve = kCACornerCurveContinuous;
    label.clipsToBounds = YES;
    label.layer.zPosition = 1002;
    CGRect area = CGRectInset(UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets), room, room);
    CGSize fit = [label sizeThatFits:CGSizeMake(MIN(area.size.width, 460) - 36, 200)];
    CGFloat high = self.top.window == window ? MAX(CGRectGetMinY(area), CGRectGetMaxY(self.top.frame) + gap) : CGRectGetMinY(area);
    label.frame = CGRectMake(CGRectGetMidX(area) - (fit.width + 36) / 2, high, fit.width + 36, fit.height + 22);
    [window addSubview:label];
    line = label;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, words);
    label.alpha = 0;
    [UIView animateWithDuration:0.2 animations:^{ label.alpha = 1; }];
    [UIView animateWithDuration:0.4 delay:2.2 + words.length * 0.045 options:0 animations:^{ label.alpha = 0; } completion:^(BOOL done) { [label removeFromSuperview]; }];
}
@end
