// Covers intermediate ancestor clipping, not just containment in the window.
// Example tasks remain in this process and no real preferences are written.
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main

static void Capture(NSString *name) {
    const char *dir=getenv("FISH_ACTION_CAPTURE_DIR");if(!dir)return;
    NSView *view=taskPanel.contentView;NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];[view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    NSString *path=[[NSString stringWithUTF8String:dir] stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
    Require([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES],@"Save actual ancestor-clipping review frame");
}
static void CheckControls(FishTaskRow *row) {
    HoverTaskRow(row);
    for(NSButton *button in @[row.dismissButton,row.hideSessionButton]) {
        NSView *surface=TaskActionSurface(button);
        Require(button.superview && !button.hidden && button.enabled,@"Visible row actions remain attached and actionable");
        NSRect frame=[taskPanel.contentView convertRect:surface.bounds fromView:surface];
        Require(NSContainsRect(taskPanel.contentView.bounds,frame),@"Complete action remains in the existing window");
        Require(NSContainsRect(taskPanel.contentView.bounds,NSInsetRect(frame,-8,-8)),@"Existing transparent window reserves8pt around the full native lens for shadow");
        Require(NSContainsRect(surface.visibleRect,surface.bounds),@"The complete circle survives card-ancestor clipping");
        Require([taskPanel.contentView hitTest:NSMakePoint(NSMidX(frame),NSMidY(frame))]==button,@"Overlay action retains hit priority");
        for(NSValue *corner in @[[NSValue valueWithPoint:NSMakePoint(NSMinX(frame)+.01,NSMinY(frame)+.01)],
                                 [NSValue valueWithPoint:NSMakePoint(NSMaxX(frame)-.01,NSMaxY(frame)-.01)]])
            Require([taskPanel.contentView hitTest:corner.pointValue]==button,@"Full authored20pt click square survives native button alignment");
        if (@available(macOS 26.0, *)) {
            FishTaskActionButton *action=(FishTaskActionButton *)button;
            NSGlassEffectView *glass=(NSGlassEffectView *)action.glass;
            Require([glass isKindOfClass:NSGlassEffectView.class] && glass==surface && glass.superview==taskActionOverlay,@"The independent overlay directly owns each outer glass lens");
            Require(glass.style==NSGlassEffectViewStyleRegular && !glass.tintColor && glass.alphaValue==1,@"Action lens uses Regular with no painted fill, tint or reduced opacity");
            Require(button.bordered && button.showsBorderOnlyWhileMouseInside && button.bezelStyle==NSBezelStyleCircular && !button.transparent && button.imagePosition==NSImageOnly && button.image,@"Native circular rollover bezel appears only over its single glyph inside the outer glass");
            Require(glass.contentView==button && [button isDescendantOf:glass] && ![glass isDescendantOf:button],@"The actual button is glass content, never an ancestor clip of glass");
            Require(NSWidth(glass.frame)==NSHeight(glass.frame) && glass.cornerRadius==NSWidth(glass.bounds)/2,@"The glass lens itself is circular");
            Require(NSEqualSizes(glass.bounds.size,NSMakeSize(20,20)) && glass.cornerRadius==10,@"Zero-inset native lens and authored click square are both exactly20pt");
            // Simulate the old-linked Unity process's default, which differs
            // from this newly linked standalone fixture. Do not rely on NO.
            button.clipsToBounds=YES;
            Require(button.clipsToBounds && (!button.layer || button.layer.masksToBounds),@"Internal button clipping remains enabled, including its backing layer when present");
            Require(NSContainsRect(glass.visibleRect,glass.bounds),@"Complete native glass surface survives ancestor clipping");
            NSRect original=glass.frame;
            button.clipsToBounds=NO;
            Require(NSEqualRects(original,glass.frame) && NSContainsRect(glass.visibleRect,glass.bounds),@"Internal clipping toggle cannot resize or clip its glass ancestor");
            button.clipsToBounds=YES;
        } else {
            Require(button.bordered && button.bezelStyle==NSBezelStyleCircular,@"Older systems use the native circular button fallback");
        }
    }
    Require(NSMinX(row.hideSessionSurface.frame)-NSMaxX(row.dismissSurface.frame)==8,@"Separate hide action keeps8pt spacing");
}
int main(void) { @autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(600,400,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];window.title=@"BigFatBlueFish";[window orderFront:nil];
    FishGlassStatusUpdate("工作中 · 3 项","working");SetTasks(3,@"圆形按钮保持完整");
    Require(!taskPanel.opaque && taskPanel.backgroundColor.alphaComponent==0,@"Exercise the actual transparent task-panel configuration");
    taskStack.front.clipsToBounds=YES;taskStack.front.layer.masksToBounds=YES;
    Capture(@"folded-card-clips");CheckControls(taskStack.front);
    taskPanel.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [taskPanel.contentView displayIfNeeded];CheckControls(taskStack.front);Capture(@"folded-dark");
    taskPanel.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
    [taskPanel.contentView displayIfNeeded];CheckControls(taskStack.front);Capture(@"folded-light");
    for(NSButton *button in @[taskStack.front.dismissButton,taskStack.front.hideSessionButton]) [button highlight:YES];
    Capture(@"folded-pressed");
    for(NSButton *button in @[taskStack.front.dismissButton,taskStack.front.hideSessionButton]) [button highlight:NO];
    taskPanel.appearance=nil;
    FishGlassStatusShowTasks();SettleTaskAnimation();
    for(FishTaskRow *row in taskRows.allValues) { row.clipsToBounds=YES;row.layer.masksToBounds=YES;CheckControls(row); }
    Capture(@"expanded-card-clips");
    SetTasksExpanded(NO,NO);SetTasks(1,@"单卡的完整圆形按钮");SettleTaskAnimation();
    taskStack.front.clipsToBounds=YES;taskStack.front.layer.masksToBounds=YES;CheckControls(taskStack.front);Capture(@"single-card-clips");
    SetTasks(12,@"滚动时不留半截按钮");SettleTaskAnimation();FishGlassStatusShowTasks();SettleTaskAnimation();
    for(NSNumber *offset in @[@0,@19,@80,@123]) {
        [taskScroll.contentView scrollToPoint:NSMakePoint(0,offset.doubleValue)];[taskScroll reflectScrolledClipView:taskScroll.contentView];
        for(NSView *surface in taskActionOverlay.subviews) {
            Require(TaskActionButton(surface) && NSContainsRect(taskPanel.contentView.bounds,surface.frame),@"Scroll overlay retains only complete action frames");
            if(!surface.hidden)Require(NSContainsRect(surface.visibleRect,surface.bounds),@"Scroll overlay never displays a partly clipped circle");
        }
        NSPoint gap=NSMakePoint(200,20);
        Require([taskActionOverlay hitTest:gap]==nil,@"Empty overlay regions pass mouse events through to the card/list");
    }
    Capture(@"scrolled-actions");SetTasksExpanded(NO,NO);SettleTaskAnimation();
    FishGlassStatusShowTask([stackOrder.firstObject UTF8String]);
    if(taskStack.shakeActive) {
        [taskStack advanceShake:.025];
        Require(NSMinX(taskStack.front.dismissSurface.frame)==NSMinX(taskStack.front.frame),@"The action group follows front-card shake instead of staying behind");
    }
    SettleTaskAnimation();SetTasks(2,@"移除旧行时清理浮层");SettleTaskAnimation();
    HoverTaskRow(taskStack.front);
    Require(taskActionOverlay.subviews.count==2,@"Retired rows do not leave stale action controls in the overlay");
    __weak NSView *releasedSurface;__weak NSButton *releasedButton;
    @autoreleasepool {
        FishTaskRow *temporary=[[FishTaskRow alloc] initWithFrame:NSMakeRect(0,0,330,56)];
        releasedSurface=temporary.dismissSurface;releasedButton=temporary.dismissButton;
    }
    Require(!releasedSurface && !releasedButton,@"Glass content ownership and weak button-to-glass link do not retain retired rows");
    FishGlassStatusDestroy();Require(!taskActionOverlay && !taskActionScrollObserver,@"Destroy releases action overlay and scroll observation");[window orderOut:nil];
    NSLog(@"PASS: outer Regular glass contentView buttons in transparent task panel/light-dark/pressed appearance; zero-inset20pt circles/full click square/8pt spacing; internal button clipping enabled or disabled cannot crop glass; folded/expanded/single/scrolling/hit priority/pass-through/shake; retired-row/weak ownership/observer cleanup; fixed8pt transparent shadow margin/no animation canvas enlargement");return 0;
} }
