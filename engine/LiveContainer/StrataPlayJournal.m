#import "StrataPlayJournal.h"

static const double StrataPlayBeat = 10;

@implementation StrataPlayJournal {
    NSURL *_folder;
    NSString *_key, *_name, *_stretch;
    double _start;
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
}

- (instancetype)initWithFolder:(NSURL *)folder key:(NSString *)key name:(NSString *)name {
    if (!folder || !key.length || !(self = [super init])) return nil;
    _folder = folder;
    _key = [key copy];
    _name = [(name.length ? name : key) copy];
    _queue = dispatch_queue_create("strata.play", DISPATCH_QUEUE_SERIAL);
    return self;
}

- (void)write:(BOOL)done {
    NSDictionary *record = @{@"v":@1, @"id":_stretch, @"key":_key, @"name":_name, @"start":@(_start),
                             @"end":@(NSDate.date.timeIntervalSince1970), @"done":@(done)};
    NSData *data = [NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
    [data writeToURL:[_folder URLByAppendingPathComponent:[_stretch stringByAppendingString:@".json"]]
             options:NSDataWritingAtomic error:nil];
}

- (void)resume {
    dispatch_sync(_queue, ^{
        if (self->_stretch) return;
        self->_stretch = NSUUID.UUID.UUIDString;
        self->_start = NSDate.date.timeIntervalSince1970;
        [self write:NO];
        self->_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->_queue);
        dispatch_source_set_timer(self->_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(StrataPlayBeat * NSEC_PER_SEC)),
                                  (uint64_t)(StrataPlayBeat * NSEC_PER_SEC), NSEC_PER_SEC);
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(self->_timer, ^{
            typeof(self) me = weakSelf;
            if (me && me->_stretch) [me write:NO];
        });
        dispatch_resume(self->_timer);
    });
}

- (void)pause {
    dispatch_sync(_queue, ^{
        if (!self->_stretch) return;
        dispatch_source_cancel(self->_timer);
        self->_timer = nil;
        [self write:YES];
        self->_stretch = nil;
    });
}
@end

NSURL *StrataPlayFolder(void) {
    // Launcher 2's own folder. LC_HOME_PATH still says where that is once a game runs in this process.
    const char *home = getenv("LC_HOME_PATH");
    NSURL *folder = [NSURL fileURLWithPath:[(home ? @(home) : NSHomeDirectory()) stringByAppendingPathComponent:@"Library/Application Support/Launcher2/hosted"] isDirectory:YES];
    return [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil] ? folder : nil;
}

void StrataPlayTrackInProcess(NSString *key, NSString *name) {
    static StrataPlayJournal *journal;   // kept for as long as the game runs
    // The folder is worked out now, before the game's own file and bundle hooks go in.
    journal = [[StrataPlayJournal alloc] initWithFolder:StrataPlayFolder() key:key name:name];
    if (!journal) return;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:@"UIApplicationDidBecomeActiveNotification" object:nil queue:nil usingBlock:^(NSNotification *note) { [journal resume]; }];
    [center addObserverForName:@"UIApplicationDidEnterBackgroundNotification" object:nil queue:nil usingBlock:^(NSNotification *note) { [journal pause]; }];
    [center addObserverForName:@"UIApplicationWillTerminateNotification" object:nil queue:nil usingBlock:^(NSNotification *note) { [journal pause]; }];
}
