// Isolated pointer/hover regression. No real tasks or preferences are changed.
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main

static void CheckShown(FishTaskRow *row,BOOL shown) {
    for(NSButton *button in @[row.dismissButton,row.hideSessionButton]) {
        NSView *surface=TaskActionSurface(button);
        Require(button.hidden==!shown && surface.hidden==!shown,@"Glyph and complete glass surface share hover visibility");
        if(surface.superview) {
            NSPoint center=NSMakePoint(NSMidX(surface.frame),NSMidY(surface.frame));
            Require(([taskActionOverlay hitTest:center]==button)==shown,@"Hidden actions have no active hit target; shown actions retain priority");
        }
    }
}
static void Capture(NSString *name) {
    const char *dir=getenv("FISH_HOVER_CAPTURE_DIR");if(!dir)return;
    NSView *view=taskPanel.contentView;NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    NSString *path=[[NSString stringWithUTF8String:dir] stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
    Require([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES],@"Save native hover fixture");
}
int main(void) { @autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSString *suite=[@"local.desktop.rebuiltbigfish.test.hover." stringByAppendingString:NSUUID.UUID.UUIDString];
    notificationPreferences=[[NSUserDefaults alloc] initWithSuiteName:suite];NSUserDefaults *store=notificationPreferences;
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(600,400,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.title=@"BigFatBlueFish";[window orderFront:nil];
    FishGlassStatusUpdate("工作中 · 3 项","working");SetTasks(3,@"悬停显示操作");SettleTaskAnimation();
    FishTaskRow *row=taskStack.front;LeaveTaskActions();CheckShown(row,NO);Capture(@"folded-away");
    Require(!taskActionOverlay.hidden && taskActionOverlay.subviews.count==0,@"Eligible cards keep tracking without attaching invisible native lenses");
    [taskActionOverlay updateTrackingAreas];NSTrackingAreaOptions options=taskActionOverlay.hoverTracking.options;
    Require((options&(NSTrackingInVisibleRect|NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved|NSTrackingActiveAlways))==(NSTrackingInVisibleRect|NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved|NSTrackingActiveAlways),@"Tracking works across subviews and inactive non-key windows");
    Require(taskPanel.acceptsMouseMovedEvents && !taskPanel.keyWindow,@"Passive panel accepts hover without becoming key");
    HoverTaskRow(row);CheckShown(row,YES);Capture(@"folded-hover");
    for(NSView *surface in @[row.dismissSurface,row.hideSessionSurface]) {
        HoverTaskPoint(NSMakePoint(NSMidX(surface.frame),NSMaxY(surface.frame)-1),taskActionOverlay);
        [taskActionOverlay mouseMoved:[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:taskPanel.windowNumber context:nil eventNumber:1 clickCount:0 pressure:0]];CheckShown(row,YES);
    }
    HoverTaskPoint(NSMakePoint(NSMaxX(row.dismissSurface.frame)+4,NSMaxY(row.dismissSurface.frame)-1),taskActionOverlay);CheckShown(row,YES);
    SetTasks(3,@"原位更新消息");SettleTaskAnimation();CheckShown(taskStack.front,YES);
    LeaveTaskActions();[taskActionOverlay mouseExited:[NSEvent enterExitEventWithType:NSEventTypeMouseExited location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:taskPanel.windowNumber context:nil eventNumber:2 trackingNumber:0 userData:NULL]];CheckShown(taskStack.front,NO);
    SetTasks(3,@"鼠标外部更新");SettleTaskAnimation();CheckShown(taskStack.front,NO);
    Require(taskStack.button.accessibilityCustomActions.count==2,@"Folded card preserves both actions for pointer-free accessibility");
    for(NSAccessibilityCustomAction *action in taskStack.button.accessibilityCustomActions)Require(action.handler!=nil,@"Accessible action retains its guarded handler");
    Require(![petWindow.accessibilityChildren containsObject:taskStack.front.dismissButton],@"Non-hover visual buttons are not exposed as visible children");
    FishGlassStatusShowTasks();SettleTaskAnimation();
    for(FishTaskRow *r in taskRows.allValues)CheckShown(r,NO);
    FishTaskRow *first=taskRows[taskData.firstObject[@"session_id"]];HoverTaskRow(first);CheckShown(first,YES);
    for(FishTaskRow *r in taskRows.allValues)if(r!=first)CheckShown(r,NO);
    Capture(@"expanded-hover-one");
    FishTaskRow *last=taskRows[taskData.lastObject[@"session_id"]];HoverTaskRow(last);CheckShown(last,YES);CheckShown(first,NO);
    Require(last.button.accessibilityCustomActions.count==2,@"Each expanded card owns both accessible actions");
    Require([last.accessibilityChildren isEqualToArray:@[last.button]],@"Expanded row exposes the action-owning button, not only its internal cell");
    Require([last.button.cell accessibilityCustomActions].count==2,@"AppKit's expanded button-cell accessibility element retains both actions");
    LeaveTaskActions();for(FishTaskRow *r in taskRows.allValues)CheckShown(r,NO);
    SetTasks(12,@"滚动列表");SettleTaskAnimation();
    CGFloat origin=MAX(0,NSHeight(taskDocument.bounds)-NSHeight(taskScroll.contentView.bounds));
    [taskScroll.contentView scrollToPoint:NSMakePoint(0,origin)];[taskScroll reflectScrolledClipView:taskScroll.contentView];LayoutTaskActions();
    FishTaskRow *topmost=nil;
    for(FishTaskRow *r in taskRows.allValues)if(!topmost || NSMaxY(r.frame)>NSMaxY(topmost.frame))topmost=r;
    HoverTaskRow(topmost);
    NSRect topLens=[taskActionOverlay convertRect:NSMakeRect(0,TaskCardHeight-13,20,20) fromView:topmost];
    NSRect topViewport=[taskActionOverlay convertRect:taskScroll.contentView.bounds fromView:taskScroll.contentView];
    NSLog(@"Top-card action footprint: viewport=%@ lens+shadow=%@",NSStringFromRect(topViewport),NSStringFromRect(NSInsetRect(topLens,-TaskActionShadowPadding,-TaskActionShadowPadding)));
    Require(!topmost.dismissButton.hidden&&!topmost.hideSessionButton.hidden,@"First visible card at the top of a long list has both hover buttons");
    Require(NSContainsRect(topViewport,NSInsetRect(topLens,-TaskActionShadowPadding,-TaskActionShadowPadding)),@"Top-card action includes its full unchanged shadow margin inside the viewport");
    CheckShown(topmost,YES);Capture(@"long-list-top-hover");
    FishTaskRow *eligible=nil;
    for(FishTaskRow *r in taskRows.allValues) {
        HoverTaskRow(r);if(!r.dismissButton.hidden){eligible=r;break;}
    }
    Require(eligible!=nil,@"Long list has an eligible full action footprint");HoverTaskRow(eligible);CheckShown(eligible,YES);
    [taskScroll.contentView scrollToPoint:NSMakePoint(0,origin>0 ? 0 : 100)];[taskScroll reflectScrolledClipView:taskScroll.contentView];
    LayoutTaskActions();CheckShown(eligible,NO);
    // A stationary pointer is re-evaluated after layout/window movement.
    SetTasksExpanded(NO,NO);SetTasks(3,@"移动窗口");SettleTaskAnimation();HoverTaskRow(taskStack.front);CheckShown(taskStack.front,YES);
    NSPoint prior=petWindow.frame.origin;[petWindow setFrameOrigin:NSMakePoint(prior.x+150,prior.y)];LayoutTasks();CheckShown(taskStack.front,NO);
    [petWindow setFrameOrigin:prior];LayoutTasks();CheckShown(taskStack.front,YES);
    FishGlassStatusShowTask([taskData.lastObject[@"session_id"] UTF8String]);
    Require(taskStack.insertionActive,@"Exercise actual placing transition");
    LayoutTaskActions();CheckShown(taskStack.front,NO);CheckShown(taskStack.incoming,NO);
    SettleTaskAnimation();LeaveTaskActions();CheckShown(taskStack.front,NO);
    for(FishTaskRow *back in taskStack.backs)CheckShown(back,NO);
    SetTasks(1,@"单任务");SettleTaskAnimation();LeaveTaskActions();CheckShown(taskStack.front,NO);HoverTaskRow(taskStack.front);CheckShown(taskStack.front,YES);
    SetTaskMode(FishTaskHidden,NO);LayoutTaskActions();CheckShown(taskStack.front,NO);Require(taskActionOverlay.hidden,@"Fully collapsed cards do not retain an action overlay");
    SetTasks(0,@"");SetTaskMode(FishTaskFolded,NO);LayoutTaskActions();
    Require(taskStack.front.dismissButton.hidden && taskStack.front.hideSessionButton.hidden,@"Empty/invalid task never shows actions");
    Require(![store objectForKey:HiddenSessionDefaultsKey],@"Hover never dismisses or permanently hides any session");
    FishGlassStatusDestroy();[window orderOut:nil];[store removePersistentDomainForName:suite];Require([store synchronize],@"Remove only isolated test preferences");
    NSLog(@"PASS: hover-only whole glass/glyph; inactive tracking; protruding circles/gap continuity; hidden hit-pass; stationary pointer/update/movement/scroll; per-row expanded controls; insertion/backs/empty/single/hidden; accessible custom actions; no preference mutations");return 0;
} }
