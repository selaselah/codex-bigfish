// Native rollover/tooltip regression with isolated tasks and preferences only.
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static void Capture(NSString *name) {
    const char *dir=getenv("FISH_FEEDBACK_CAPTURE_DIR");if(!dir)return;
    NSView *view=taskPanel.contentView;NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];[view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    NSString *path=[[NSString stringWithUTF8String:dir] stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
    Require([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES],@"Save native feedback appearance");
}
static BOOL Inside(NSButton *button) {return ((FishTaskActionButton *)button).pointerInside;}
static void HoverButton(NSButton *button) {
    NSView *surface=TaskActionSurface(button);HoverTaskPoint(NSMakePoint(NSMidX(surface.frame),NSMidY(surface.frame)),taskActionOverlay);
}
int main(void) { @autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSString *suite=[@"local.desktop.rebuiltbigfish.test.feedback." stringByAppendingString:NSUUID.UUID.UUIDString];notificationPreferences=[[NSUserDefaults alloc] initWithSuiteName:suite];NSUserDefaults *store=notificationPreferences;
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(600,400,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];window.title=@"BigFatBlueFish";[window orderFront:nil];
    FishGlassStatusUpdate("工作中 · 3 项","working");SetTasks(3,@"原生悬停提示");SettleTaskAnimation();
    Require(taskPanel.allowsToolTipsWhenApplicationIsInactive,@"The passive task window opts in to system tooltips while the app is inactive");
    FishTaskRow *row=taskStack.front;HoverTaskRow(row);Capture(@"card-hover");
    for(NSButton *button in @[row.dismissButton,row.hideSessionButton]) {
        Require(!Inside(button) && !button.highlighted,@"Card hover reveals buttons without hovering or pressing either one");
        Require(button.bordered && button.bezelStyle==NSBezelStyleCircular && button.showsBorderOnlyWhileMouseInside,@"AppKit circular rollover draws only while mouse is inside");
        Require(button.toolTip.length>0 && [TaskActionSurface(button).toolTip isEqualToString:button.toolTip],@"Complete lens and button share the native delayed tooltip");
    }
    NSView *close=row.dismissSurface;NSRect closeFrame=close.frame;
    HoverButton(row.dismissButton);Require(Inside(row.dismissButton) && !Inside(row.hideSessionButton) && !row.dismissButton.highlighted,@"Close receives native rollover independently of pressed state");Capture(@"close-hover");
    SetTasks(3,@"同一位置继续更新");SettleTaskAnimation();
    Require(taskStack.front==row && row.dismissSurface==close && close.superview==taskActionOverlay && NSEqualRects(close.frame,closeFrame) && Inside(row.dismissButton),@"Live message updates keep the same tooltip/rollover surface attached and unchanged");
    HoverButton(row.hideSessionButton);Require(!Inside(row.dismissButton) && Inside(row.hideSessionButton),@"Switching circles clears the first native rollover");Capture(@"hide-hover");
    HoverTaskRow(row);Require(!Inside(row.dismissButton) && !Inside(row.hideSessionButton) && !row.dismissButton.hidden,@"Returning to card clears individual rollover and keeps both controls visible");Capture(@"back-to-card");
    HoverButton(row.dismissButton);LeaveTaskActions();
    Require(!Inside(row.dismissButton) && !Inside(row.hideSessionButton) && !close.superview,@"Leaving removes both lenses and clears stale rollover");Capture(@"away");
    FishGlassStatusShowTasks();SettleTaskAnimation();
    FishTaskRow *first=taskRows[taskData.firstObject[@"session_id"]];FishTaskRow *last=taskRows[taskData.lastObject[@"session_id"]];
    HoverTaskRow(first);HoverButton(first.dismissButton);Require(Inside(first.dismissButton),@"Expanded card has its own rollover");
    HoverTaskRow(last);HoverButton(last.hideSessionButton);Require(!Inside(first.dismissButton) && Inside(last.hideSessionButton),@"Moving to another row clears the old row's feedback");
    SetTasksExpanded(NO,NO);SetTasks(1,@"单任务提示");SettleTaskAnimation();HoverTaskRow(taskStack.front);HoverButton(taskStack.front.hideSessionButton);
    Require(Inside(taskStack.front.hideSessionButton) && !taskPanel.keyWindow,@"Single-card hover works in the inactive passive panel");
    SetTaskMode(FishTaskHidden,NO);LayoutTaskActions();Require(!Inside(taskStack.front.hideSessionButton),@"Collapse clears hovered feedback");
    Require(![store objectForKey:HiddenSessionDefaultsKey] && taskSnapshot.count==1,@"Rollover/tooltip never dismisses or hides a real or example task");
    FishGlassStatusDestroy();[window orderOut:nil];[store removePersistentDomainForName:suite];Require([store synchronize],@"Clean only the unique fixture preference domain");
    NSLog(@"PASS: native circular rollover separate from press; independent close/hide feedback; full-lens system tooltip; stable surface on live updates; clear on circle/row/away/collapse; inactive/single/expanded; no actions or preference mutations");return 0;
} }
