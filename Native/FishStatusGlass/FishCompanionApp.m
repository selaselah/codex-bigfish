// Pure native macOS host for CoFish (replaces heavy Unity Player while keeping
// 100% compatibility with FishGlassStatus.bundle, Codex observer, and app identity).
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#import "FishTaskLedgerNative.m"
#import "FishPuppetStage.m"

typedef int  (*FishGlassIsReadyFn)(void);
typedef int  (*FishGlassUpdateFn)(const char *, const char *);
typedef void (*FishGlassSetVisibleFn)(int);
typedef void (*FishGlassDestroyFn)(void);
typedef void (*FishGlassUpdateTasksFn)(const char *);
typedef void (*FishGlassShowTasksFn)(void);
typedef void (*FishGlassShowTaskFn)(const char *);
typedef void (*FishGlassFinishDragFn)(void);
typedef int  (*FishGlassPollAckFn)(char *, int);
typedef int  (*FishGlassShowContextFn)(int, int, int, float, float);
typedef int  (*FishGlassContextOpenFn)(void);
typedef int  (*FishGlassPollMenuFn)(void);

typedef struct {
    void *handle;
    FishGlassIsReadyFn isReady;
    FishGlassUpdateFn update;
    FishGlassSetVisibleFn setVisible;
    FishGlassDestroyFn destroy;
    FishGlassUpdateTasksFn updateTasks;
    FishGlassShowTasksFn showTasks;
    FishGlassShowTaskFn showTask;
    FishGlassFinishDragFn finishDrag;
    FishGlassPollAckFn pollAck;
    FishGlassShowContextFn showContext;
    FishGlassContextOpenFn contextOpen;
    FishGlassPollMenuFn pollMenu;
} FishGlassBridge;

static NSString *ResolveStateDirectory(void) {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    for (NSUInteger i = 0; i + 1 < args.count; i++) {
        if ([args[i] isEqualToString:@"--cofish-state-dir"]) {
            return [args[i + 1] stringByStandardizingPath];
        }
    }
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/LocalCompanions/BigFatBlueFish"];
}

@interface FishPetWindow : NSWindow
@end
@implementation FishPetWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@class FishAppController;

@interface FishInteractivePuppetView : FishPuppetView
@property(nonatomic, weak) FishAppController *controller;
@end

@interface FishAppController : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) FishPetWindow *petWindow;
@property(nonatomic, strong) FishInteractivePuppetView *puppetView;
@property(nonatomic, strong) FishNativeTaskLedger *taskLedger;
@property(nonatomic, strong) NSTimer *frameTimer;
@property(nonatomic, copy) NSString *stateDirectory;
@property(nonatomic, copy) NSString *statePath;
@property(nonatomic) BOOL showStatus;
- (void)handleCookerOrPetClickWithCookerTaskID:(NSString *)cookerTaskID atTime:(double)now;
- (void)handleDragFinished;
- (void)handleRightClickWithViewport:(CGPoint)viewport;
- (BOOL)isContextMenuOpen;
@end

@implementation FishInteractivePuppetView {
    BOOL _mouseDownActive;
    BOOL _movedBeyondThreshold;
    NSPoint _downScreen;
    NSPoint _downWindowOrigin;
    NSString *_pressedCookerTaskID;
}

- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    if ([self hitsOpaqueElementAtPoint:local]) return self;
    return nil;
}

- (void)mouseDown:(NSEvent *)event {
    if ([self.controller isContextMenuOpen]) return;
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (![self hitsOpaqueElementAtPoint:local]) return;

    _mouseDownActive = YES;
    _movedBeyondThreshold = NO;
    _downScreen = [self.window convertPointToScreen:event.locationInWindow];
    _downWindowOrigin = self.window.frame.origin;
    _pressedCookerTaskID = [self hitCookerTaskIDAtPoint:local];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!_mouseDownActive) return;
    NSPoint curScreen = [self.window convertPointToScreen:event.locationInWindow];
    CGFloat dx = curScreen.x - _downScreen.x;
    CGFloat dy = curScreen.y - _downScreen.y;
    if (!_movedBeyondThreshold && hypot(dx, dy) > 4.0) {
        _movedBeyondThreshold = YES;
        self.isDragging = YES;
    }
    if (_movedBeyondThreshold) {
        [self.window setFrameOrigin:NSMakePoint(_downWindowOrigin.x + dx, _downWindowOrigin.y + dy)];
    }
}

- (void)mouseUp:(NSEvent *)event {
    if (!_mouseDownActive) return;
    BOOL wasMoved = _movedBeyondThreshold;
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    NSString *upCookerID = [self hitCookerTaskIDAtPoint:local];

    _mouseDownActive = NO;
    _movedBeyondThreshold = NO;
    self.isDragging = NO;

    if (wasMoved) {
        [self.controller handleDragFinished];
    } else {
        NSString *matchedCooker = (_pressedCookerTaskID.length && [upCookerID isEqualToString:_pressedCookerTaskID]) ? _pressedCookerTaskID : nil;
        [self.controller handleCookerOrPetClickWithCookerTaskID:matchedCooker atTime:CACurrentMediaTime()];
    }
    _pressedCookerTaskID = nil;
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    CGFloat vx = NSWidth(self.bounds) > 0 ? local.x / NSWidth(self.bounds) : 0.5;
    CGFloat vy = NSHeight(self.bounds) > 0 ? local.y / NSHeight(self.bounds) : 0.5;
    [self.controller handleRightClickWithViewport:CGPointMake(vx, vy)];
}

@end

@implementation FishAppController {
    FishGlassBridge _glass;
    BOOL _glassLoaded;
    BOOL _glassVisible;
    NSString *_lastLabel;
    NSString *_lastTone;
    double _lastGlassHeartbeat;
    double _lastStatePoll;
    double _lastTaskPoll;
    double _lastSimTime;

    NSString *_state;
    NSString *_previousMotionState;
    NSString *_stateContent;
    NSString *_stateSource;
    NSString *_notice;
    double _stateExpiresAt;
    double _noticeUntil;
    long long _lastCommandID;
    NSInteger _activeCount;
    NSInteger _lastRecordedCompletions;
}

+ (void)installStandardMainMenu {
    NSMenu *menubar = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"CoFish" action:nil keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"CoFish"];

    NSMenuItem *hideItem = [[NSMenuItem alloc] initWithTitle:@"隐藏 CoFish" action:@selector(hide:) keyEquivalent:@"h"];
    hideItem.target = NSApp;
    [appMenu addItem:hideItem];

    NSMenuItem *hideOthers = [[NSMenuItem alloc] initWithTitle:@"隐藏其他" action:@selector(hideOtherApplications:) keyEquivalent:@"h"];
    hideOthers.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    hideOthers.target = NSApp;
    [appMenu addItem:hideOthers];

    NSMenuItem *showAll = [[NSMenuItem alloc] initWithTitle:@"全部显示" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    showAll.target = NSApp;
    [appMenu addItem:showAll];

    [appMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"退出 CoFish" action:@selector(terminate:) keyEquivalent:@"q"];
    quitItem.target = NSApp;
    [appMenu addItem:quitItem];

    appItem.submenu = appMenu;
    [menubar addItem:appItem];
    NSApp.mainMenu = menubar;
}

- (void)loadGlassPlugin {
    NSString *pluginPath = [[NSBundle.mainBundle builtInPlugInsPath] stringByAppendingPathComponent:@"FishGlassStatus.bundle"];
    NSBundle *bundle = [NSBundle bundleWithPath:pluginPath];
    if (!bundle || ![bundle load]) {
        NSLog(@"CoFish failed to load FishGlassStatus.bundle at %@", pluginPath);
        return;
    }
    NSString *execPath = bundle.executablePath;
    void *h = dlopen(execPath.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!h) h = RTLD_DEFAULT;
    _glass.handle = h;
    _glass.isReady = (FishGlassIsReadyFn)dlsym(h, "FishGlassStatusIsReady");
    _glass.update = (FishGlassUpdateFn)dlsym(h, "FishGlassStatusUpdate");
    _glass.setVisible = (FishGlassSetVisibleFn)dlsym(h, "FishGlassStatusSetVisible");
    _glass.destroy = (FishGlassDestroyFn)dlsym(h, "FishGlassStatusDestroy");
    _glass.updateTasks = (FishGlassUpdateTasksFn)dlsym(h, "FishGlassStatusUpdateTasks");
    _glass.showTasks = (FishGlassShowTasksFn)dlsym(h, "FishGlassStatusShowTasks");
    _glass.showTask = (FishGlassShowTaskFn)dlsym(h, "FishGlassStatusShowTask");
    _glass.finishDrag = (FishGlassFinishDragFn)dlsym(h, "FishGlassStatusFinishDrag");
    _glass.pollAck = (FishGlassPollAckFn)dlsym(h, "FishGlassStatusPollCompletedAcknowledgement");
    _glass.showContext = (FishGlassShowContextFn)dlsym(h, "FishGlassStatusShowContextMenu");
    _glass.contextOpen = (FishGlassContextOpenFn)dlsym(h, "FishGlassStatusContextMenuOpen");
    _glass.pollMenu = (FishGlassPollMenuFn)dlsym(h, "FishGlassStatusPollMenuCommand");
    _glassLoaded = (_glass.update != NULL && _glass.updateTasks != NULL);
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _stateDirectory = ResolveStateDirectory();
    [NSFileManager.defaultManager createDirectoryAtPath:_stateDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    _statePath = [_stateDirectory stringByAppendingPathComponent:@"state.json"];
    _taskLedger = [[FishNativeTaskLedger alloc] initWithStoragePath:[_stateDirectory stringByAppendingPathComponent:@"codex-completed-tasks.json"]];

    _state = @"idle";
    _previousMotionState = @"idle";
    _stateContent = @"";
    _stateSource = @"";
    _notice = @"";
    _lastRecordedCompletions = -1;

    NSNumber *savedStatus = [[NSUserDefaults standardUserDefaults] objectForKey:@"showStatus"];
    _showStatus = savedStatus ? savedStatus.boolValue : YES;

    // Place 312x416 transparent pet window at bottom-right of primary screen
    CGFloat W = 312.0, H = 416.0;
    NSRect visible = NSScreen.mainScreen ? NSScreen.mainScreen.visibleFrame : NSMakeRect(0, 0, 1440, 900);
    CGFloat x = MAX(NSMinX(visible), NSMaxX(visible) - W - 40.0);
    CGFloat y = NSMinY(visible) + 60.0;

    _petWindow = [[FishPetWindow alloc] initWithContentRect:NSMakeRect(x, y, W, H)
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    _petWindow.title = @"CoFish";
    _petWindow.opaque = NO;
    _petWindow.backgroundColor = [NSColor clearColor];
    _petWindow.hasShadow = NO;
    _petWindow.level = NSFloatingWindowLevel;
    _petWindow.hidesOnDeactivate = NO;
    _petWindow.releasedWhenClosed = NO;
    _petWindow.acceptsMouseMovedEvents = YES;
    _petWindow.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                    NSWindowCollectionBehaviorFullScreenAuxiliary |
                                    NSWindowCollectionBehaviorIgnoresCycle;

    NSString *puppetRes = [[NSBundle.mainBundle resourcePath] stringByAppendingPathComponent:@"Puppet2D"];
    _puppetView = [[FishInteractivePuppetView alloc] initWithFrame:NSMakeRect(0, 0, W, H) resourceDirectory:puppetRes];
    _puppetView.controller = self;
    _petWindow.contentView = _puppetView;
    [_petWindow orderFrontRegardless];

    [self loadGlassPlugin];

    _lastSimTime = CACurrentMediaTime();
    [_puppetView stepSimulationAtTime:_lastSimTime dt:1.0 / 60.0];
    [self pollTasksForced:YES];
    [self pollStateFile];
    [self pushStatusGlassUpdate];

    __weak typeof(self) weakSelf = self;
    _frameTimer = [NSTimer timerWithTimeInterval:(1.0 / 60.0) repeats:YES block:^(NSTimer *timer) {
        [weakSelf tickFrame];
    }];
    _frameTimer.tolerance = 0.002;
    [[NSRunLoop mainRunLoop] addTimer:_frameTimer forMode:NSRunLoopCommonModes];

    NSLog(@"CoFish 2.5D native companion window started: %@ stateDir=%@", NSStringFromRect(_petWindow.frame), _stateDirectory);
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [_frameTimer invalidate];
    _frameTimer = nil;
    if (_glassLoaded && _glass.destroy) _glass.destroy();
}

#pragma mark - Pointer & Menu Callbacks

- (BOOL)isContextMenuOpen {
    return _glassLoaded && _glass.contextOpen && _glass.contextOpen() != 0;
}

- (void)handleCookerOrPetClickWithCookerTaskID:(NSString *)cookerTaskID atTime:(double)now {
    if (cookerTaskID.length > 0) {
        [self pollTasksForced:YES];
        NSString *chatID = [_taskLedger chatIDForTaskID:cookerTaskID] ?: cookerTaskID;
        if (chatID.length && _glassLoaded && _glass.showTask) {
            _showStatus = YES;
            if (_glass.updateTasks) _glass.updateTasks(_taskLedger.jsonString.UTF8String);
            _glass.showTask(chatID.UTF8String);
            [self pushStatusGlassUpdate];
            NSLog(@"Desktop Fish prop task card selected: %@", chatID);
        }
    } else {
        [_puppetView triggerClickAtTime:now];
    }
}

- (void)handleDragFinished {
    if (_glassLoaded && _glass.finishDrag) _glass.finishDrag();
    NSLog(@"Desktop Fish drag released at: %@", NSStringFromPoint(_petWindow.frame.origin));
}

- (void)handleRightClickWithViewport:(CGPoint)viewport {
    if (!_glassLoaded || !_glass.showContext) return;
    NSArray *states = @[@"idle", @"working", @"complete", @"waiting", @"error"];
    NSInteger idx = [states indexOfObject:_state];
    if (idx == NSNotFound) idx = 0;
    _glass.showContext(_showStatus ? 1 : 0, _puppetView.randomActions ? 1 : 0, (int)idx, (float)viewport.x, (float)viewport.y);
}

- (void)handleMenuCommand:(int)cmd atTime:(double)now {
    if (cmd >= 1 && cmd <= 5) {
        NSArray *states = @[@"idle", @"working", @"complete", @"waiting", @"error"];
        _state = states[cmd - 1];
        _stateExpiresAt = 0;
        if ([_state isEqualToString:@"working"] && _activeCount <= 0) _activeCount = 1;
        [self recordRuntimeStatus];
        NSLog(@"Desktop Fish native menu state: %@", _state);
    } else if (cmd >= 101 && cmd <= 105) {
        [_puppetView playGesture:(FishPuppetGesture)(cmd - 100) atTime:now];
        NSLog(@"Desktop Fish native menu gesture: %d", cmd - 100);
    } else if (cmd == 200) {
        _puppetView.randomActions = !_puppetView.randomActions;
    } else if (cmd == 201) {
        _showStatus = YES;
        [self pollTasksForced:YES];
        if (_glassLoaded && _glass.updateTasks) _glass.updateTasks(_taskLedger.jsonString.UTF8String);
        if (_glassLoaded && _glass.showTasks) _glass.showTasks();
        [self pushStatusGlassUpdate];
    } else if (cmd == 202) {
        _showStatus = !_showStatus;
        [[NSUserDefaults standardUserDefaults] setBool:_showStatus forKey:@"showStatus"];
        [self pushStatusGlassUpdate];
    } else if (cmd == 203) {
        [NSApp terminate:nil];
    }
}

#pragma mark - Main Frame Loop & State Synchronization

- (void)tickFrame {
    double now = CACurrentMediaTime();
    double dt = now - _lastSimTime;
    _lastSimTime = now;

    if (_glassLoaded && _glass.pollMenu) {
        for (int i = 0; i < 32; i++) {
            int cmd = _glass.pollMenu();
            if (cmd == 0) break;
            [self handleMenuCommand:cmd atTime:now];
        }
    }

    if (now - _lastStatePoll > 0.5) {
        _lastStatePoll = now;
        [self pollStateFile];
    }
    [self pollTasksForced:NO];

    if (![_state isEqualToString:_previousMotionState]) {
        if ([_state isEqualToString:@"complete"]) {
            BOOL codexDriven = ([_stateSource rangeOfString:@"codex" options:NSCaseInsensitiveSearch].location == 0) && _taskLedger.hasSnapshot;
            if (!codexDriven) {
                [_puppetView completeManualCookers:MAX(1, (NSInteger)_puppetView.cookerCount) atTime:now];
            }
            [_puppetView playGesture:FishPuppetGestureCheer atTime:now];
        }
        _previousMotionState = [_state copy];
    }

    // Update normalized mouse gaze vector relative to petWindow center
    NSPoint mouseScreen = [NSEvent mouseLocation];
    NSRect wf = _petWindow.frame;
    CGFloat nx = wf.size.width > 0 ? ((mouseScreen.x - NSMinX(wf)) / wf.size.width - 0.5) * 2.0 : 0.0;
    CGFloat ny = wf.size.height > 0 ? ((mouseScreen.y - NSMinY(wf)) / wf.size.height - 0.5) * 2.0 : 0.0;
    _puppetView.normalizedPointer = CGPointMake(FishClampSym(nx, 1.0), FishClampSym(ny, 1.0));

    _puppetView.stateName = _state;
    _puppetView.manualJobCount = _activeCount;
    if (_taskLedger.hasSnapshot && [_stateSource rangeOfString:@"codex" options:NSCaseInsensitiveSearch].location == 0) {
        [_puppetView syncActiveTasks:_taskLedger.activeTasks completedTasks:_taskLedger.completedTasks atTime:now];
    }
    if (_lastRecordedCompletions != (NSInteger)_taskLedger.completedTasks.count) {
        _lastRecordedCompletions = (NSInteger)_taskLedger.completedTasks.count;
        [self recordRuntimeStatus];
    }

    [_puppetView stepSimulationAtTime:now dt:dt];
    [self pushStatusGlassUpdate];
}

- (void)pollAcknowledgements {
    if (!_glassLoaded || !_glass.pollAck) return;
    char buf[128];
    for (int i = 0; i < 128; i++) {
        int len = _glass.pollAck(buf, (int)sizeof(buf) - 1);
        if (len <= 0) break;
        buf[len] = '\0';
        NSString *nid = [[NSString alloc] initWithBytes:buf length:(NSUInteger)len encoding:NSUTF8StringEncoding];
        if (nid.length) [_taskLedger acknowledgeNotificationID:nid];
    }
}

- (void)pollTasksForced:(BOOL)force {
    [self pollAcknowledgements];
    double nowMono = CACurrentMediaTime();
    if (!force && (nowMono - _lastTaskPoll) < 0.5) return;
    _lastTaskPoll = nowMono;

    NSString *tasksPath = [_stateDirectory stringByAppendingPathComponent:@"codex-tasks.json"];
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:tasksPath error:nil];
    if (attrs && [attrs fileSize] <= 256 * 1024) {
        NSString *candidate = [NSString stringWithContentsOfFile:tasksPath encoding:NSUTF8StringEncoding error:nil];
        if (candidate.length) {
            double unixNow = [[NSDate date] timeIntervalSince1970];
            if ([_taskLedger updateWithJSON:candidate now:unixNow]) {
                if (_glassLoaded && _glass.updateTasks) {
                    _glass.updateTasks(_taskLedger.jsonString.UTF8String);
                    [self pollAcknowledgements];
                }
            }
        }
    }
}

- (void)pollStateFile {
    double unixNow = [[NSDate date] timeIntervalSince1970];
    if (_stateExpiresAt > 0 && unixNow >= _stateExpiresAt) {
        _state = @"idle";
        _stateExpiresAt = 0;
        _activeCount = 0;
        [self recordRuntimeStatus];
    }
    if (![NSFileManager.defaultManager fileExistsAtPath:_statePath]) return;
    NSString *text = [NSString stringWithContentsOfFile:_statePath encoding:NSUTF8StringEncoding error:nil];
    if (!text.length || [text isEqualToString:_stateContent]) return;

    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *msg = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![msg isKindOfClass:NSDictionary.class]) return;
    NSString *st = [msg[@"state"] isKindOfClass:NSString.class] ? msg[@"state"] : @"";
    if (![@[@"idle", @"working", @"complete", @"waiting", @"error"] containsObject:st]) return;

    _stateContent = [text copy];
    _stateSource = [msg[@"source"] isKindOfClass:NSString.class] ? msg[@"source"] : @"manual";
    NSInteger prevActive = _activeCount;
    _activeCount = [msg[@"active_count"] integerValue];
    _notice = [msg[@"notice"] isKindOfClass:NSString.class] ? msg[@"notice"] : @"";
    _noticeUntil = [msg[@"notice_until"] doubleValue];
    _stateExpiresAt = [msg[@"expires_at"] doubleValue];

    if (_stateExpiresAt > 0 && unixNow >= _stateExpiresAt) {
        _state = @"idle";
        _stateExpiresAt = 0;
        _activeCount = 0;
        [self recordRuntimeStatus];
        return;
    }

    _state = st;
    NSString *actStr = [msg[@"action"] isKindOfClass:NSString.class] ? [msg[@"action"] lowercaseString] : @"";
    long long cmdID = [msg[@"command_id"] longLongValue];
    NSDictionary<NSString *, NSNumber *> *gestureMap = @{
        @"wave": @(FishPuppetGestureWave),
        @"bow": @(FishPuppetGestureBow),
        @"doze": @(FishPuppetGestureDoze),
        @"step": @(FishPuppetGestureStep),
        @"cheer": @(FishPuppetGestureCheer)
    };
    NSNumber *gVal = gestureMap[actStr];
    if (gVal && (cmdID == 0 || cmdID != _lastCommandID)) {
        _lastCommandID = cmdID;
        FishPuppetGesture g = (FishPuppetGesture)gVal.integerValue;
        BOOL codexDriven = ([_stateSource rangeOfString:@"codex" options:NSCaseInsensitiveSearch].location == 0) && _taskLedger.hasSnapshot;
        if (!codexDriven && g == FishPuppetGestureCheer && ([_state isEqualToString:@"complete"] || (_noticeUntil > unixNow && _notice.length > 0))) {
            NSInteger toComplete = ([_state isEqualToString:@"complete"] && _activeCount == 0) ? (NSInteger)_puppetView.cookerCount : MAX(1, prevActive - _activeCount);
            [_puppetView completeManualCookers:toComplete atTime:CACurrentMediaTime()];
        }
        [_puppetView playGesture:g atTime:CACurrentMediaTime()];
        _previousMotionState = [_state copy];
    }
    [self recordRuntimeStatus];
}

- (void)recordRuntimeStatus {
    double unixNow = [[NSDate date] timeIntervalSince1970];
    NSDictionary *status = @{
        @"state": _state ?: @"idle",
        @"source": _stateSource ?: @"",
        @"active_count": @(_activeCount),
        @"pending_completion_count": @(_taskLedger.completedTasks.count),
        @"command_id": @(_lastCommandID),
        @"observed_at": @(unixNow)
    };
    NSData *d = [NSJSONSerialization dataWithJSONObject:status options:0 error:nil];
    if (d) [d writeToFile:[_stateDirectory stringByAppendingPathComponent:@"runtime-status.json"] atomically:YES];
}

- (void)pushStatusGlassUpdate {
    if (!_glassLoaded) return;
    if (!_showStatus) {
        if (_glassVisible && _glass.setVisible) _glass.setVisible(0);
        _glassVisible = NO;
        _lastLabel = nil;
        return;
    }
    double unixNow = [[NSDate date] timeIntervalSince1970];
    NSString *label = [_state isEqualToString:@"working"] ? @"工作中" :
                      [_state isEqualToString:@"waiting"] ? @"等你回复" :
                      [_state isEqualToString:@"complete"] ? @"本回合结束" :
                      [_state isEqualToString:@"error"] ? @"遇到问题" : @"休息中";
    if ([_state isEqualToString:@"working"] || [_state isEqualToString:@"waiting"]) {
        if (_activeCount > 0) label = [label stringByAppendingFormat:@" · %ld 项", (long)_activeCount];
    }
    BOOL showingNotice = (_noticeUntil > unixNow && _notice.length > 0);
    if (showingNotice) label = _notice;
    NSString *tone = showingNotice ? @"complete" : _state;

    double monoNow = CACurrentMediaTime();
    if (![_lastLabel isEqualToString:label] || ![_lastTone isEqualToString:tone] || (monoNow - _lastGlassHeartbeat) > 1.0) {
        _glass.update(label.UTF8String, tone.UTF8String);
        [self pollTasksForced:NO];
        if (_glass.updateTasks) _glass.updateTasks(_taskLedger.jsonString.UTF8String);
        _lastLabel = [label copy];
        _lastTone = [tone copy];
        _lastGlassHeartbeat = monoNow;
    }
    if (_glass.isReady && _glass.isReady() > 0 && !_glassVisible) {
        if (_glass.setVisible) _glass.setVisible(1);
        _glassVisible = YES;
    }
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [FishAppController installStandardMainMenu];
        FishAppController *delegate = [FishAppController new];
        app.delegate = delegate;
        [app run];
        return 0;
    }
}
