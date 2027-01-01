#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <os/proc.h>
#import "L2Memory.h"

NSString *const L2MemoryShown = @"Launcher2MemoryShown";

L2Memory L2MemoryNow(void) {
    L2Memory now = {0};
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) != KERN_SUCCESS) return now;
    now.used = now.most = vm.phys_footprint;
    // iPhone keeps the highest point too, so a moment between two looks isn't missed
    if (count >= TASK_VM_INFO_REV3_COUNT && vm.ledger_phys_footprint_peak > (int64_t)now.most) now.most = vm.ledger_phys_footprint_peak;
#if !TARGET_OS_SIMULATOR
    uint64_t left = os_proc_available_memory();
    if (left) now.limit = now.used + left;
#endif
    return now;
}

static NSString *gigabytes(uint64_t bytes, int digits) { return [NSString stringWithFormat:@"%.*f", digits, bytes / 1073741824.0]; }

@implementation L2MemoryView {
    UILabel *label;
    CALayer *track, *fill;
    uint64_t highest;
    BOOL leaving;
}

static const CGFloat high = 24, side = 10, bar = 46;

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.78];
        self.layer.cornerRadius = high / 2;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.14].CGColor;
        self.layer.zPosition = 999.5;   // above the TV filters, below the small house
        track = [CALayer layer];
        track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor;
        track.cornerRadius = 2.5;
        track.masksToBounds = YES;
        fill = [CALayer layer];
        [track addSublayer:fill];
        [self.layer addSublayer:track];
        label = [UILabel new];
        [self addSubview:label];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
    }
    return self;
}

- (NSString *)words { return label.text ?: @""; }

- (void)show:(L2Memory)memory {
    highest = MAX(highest, MAX(memory.most, memory.used));
    memory.most = highest;
    _memory = memory;
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    void (^add)(NSString *, UIFontWeight, CGFloat) = ^(NSString *words, UIFontWeight weight, CGFloat bright) {
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:words attributes:@{
            NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:12 weight:weight], NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:bright]}]];
    };
    add(gigabytes(memory.used, 2), UIFontWeightSemibold, 1);
    add(memory.limit ? [NSString stringWithFormat:@" of %@ GB", gigabytes(memory.limit, 1)] : @" GB", UIFontWeightMedium, 0.72);
    add([NSString stringWithFormat:@"   Peak %@", gigabytes(memory.most, 2)], UIFontWeightMedium, 0.72);
    label.attributedText = text;
    self.accessibilityLabel = [NSString stringWithFormat:@"Memory: %@", text.string];

    double share = memory.limit ? MIN(1, (double)memory.used / memory.limit) : 0;
    track.hidden = !memory.limit;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    track.frame = CGRectMake(side, (high - 5) / 2, bar, 5);
    fill.frame = CGRectMake(0, 0, MAX(3, bar * share), 5);
    // Plenty, getting full, and about to be ended by iPhone
    fill.backgroundColor = (share < 0.8 ? UIColor.whiteColor : share < 0.92 ? UIColor.systemOrangeColor : UIColor.systemRedColor).CGColor;
    [CATransaction commit];
    [self place];
}

- (void)place {
    UIView *window = self.superview;
    CGFloat start = track.hidden ? side + 2 : side + bar + 8;
    CGSize words = [label sizeThatFits:CGSizeMake(400, high)];
    label.frame = CGRectMake(start, 0, ceil(words.width), high);
    CGSize size = CGSizeMake(CGRectGetMaxX(label.frame) + side + 2, high);
    self.bounds = CGRectMake(0, 0, size.width, size.height);
    if (!window) return;
    // In the middle at the top, clear of the camera and the rounded corners
    UIEdgeInsets safe = window.safeAreaInsets;
    CGFloat top = MAX(safe.top, 0) + 6;
    self.center = CGPointMake(round(CGRectGetMidX(window.bounds)), top + high / 2);
}

- (void)keepIn:(UIWindow *)window {
    if (self.superview != window) {
        BOOL fresh = !self.superview;
        [window addSubview:self];
        if (fresh) {
            self.alpha = 0;
            [UIView animateWithDuration:0.25 animations:^{ self.alpha = 1; }];
        }
    }
    [self place];
}

- (void)leave {
    if (leaving) return;
    leaving = YES;
    [UIView animateWithDuration:0.2 animations:^{ self.alpha = 0; } completion:^(BOOL done) { [self removeFromSuperview]; }];
}
@end
