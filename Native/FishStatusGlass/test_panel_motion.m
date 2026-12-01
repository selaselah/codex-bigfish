#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.panel-motion313"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static void StepPanel(NSPanel *panel,NSTimeInterval elapsed) {
    dockPanelTransitions[DockPanelKey(panel)].start=CACurrentMediaTime()-elapsed;
    AdvanceDockPanelTransition(panel,elapsed);
}
int main(void) {@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.panel-motion313.notifications"];permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(600,350,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";[pet orderFront:nil];
    FishGlassStatusUpdate("工作中 · 3 项","working");SetTasks(3,@"界面过渡验证");SettleTaskAnimation();
    NSRect dock=statusPanel.frame;BOOL reduce=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    TogglePluginDrawer();NSRect canvas=pluginDrawerPanel.frame,lens=pluginDrawerGlass.frame;
    if(!reduce) {
        Require(DockPanelsAnimating()&&pluginDrawerShown&&pluginDrawerPanel.visible&&pluginDrawerPanel.alphaValue==0,@"Opening animates the actual upper interface from transparent, not the button");
        StepPanel(pluginDrawerPanel,.07);CGFloat alpha=pluginDrawerPanel.alphaValue;NSRect middle=pluginDrawerPanel.frame;
        Require(alpha>0&&alpha<1&&NSEqualSizes(canvas.size,middle.size)&&NSEqualRects(lens,pluginDrawerGlass.frame),@"Intermediate frame fades/slides the whole popup while glass canvas and shape remain complete");
        ClosePluginDrawer();Require(DockPanelIsClosing(pluginDrawerPanel)&&!pluginDrawerShown&&pluginDrawerPanel.visible&&pluginDrawerPanel.ignoresMouseEvents&&fabs(pluginDrawerPanel.alphaValue-alpha)<.001,@"Close reverses from the visible interface without a jump or ghost click target");
        TogglePluginDrawer();Require(pluginDrawerShown&&!DockPanelIsClosing(pluginDrawerPanel)&&pluginDrawerPanel.alphaValue>0&&pluginDrawerPanel.alphaValue<1,@"A rapid reopen reverses the closing interface rather than restarting from zero");
    } else Require(!DockPanelsAnimating()&&pluginDrawerPanel.alphaValue==1,@"Reduce Motion presents immediately");
    SettleTaskAnimation();Require(pluginDrawerPanel.visible&&pluginDrawerPanel.alphaValue==1&&!DockPanelsAnimating(),@"Open settles at a fully opaque original-size popup");
    SetTasks(2,@"后台任务数量更新");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidMoveNotification object:pet];PumpFor(.01);
    Require(pluginDrawerShown&&pluginDrawerPanel.visible,@"Deferred programmatic pet movement after a task update must not be mistaken for dragging and close the open interface");
    SetTasks(3,@"界面过渡验证");
    [pluginDrawerButtons[1] performClick:nil];
    if(!reduce)Require(DockPanelIsClosing(pluginDrawerPanel)&&DockPanelIsClosing(taskPanel)&&taskManagerController.window.visible,@"Plugin switch animates drawer/old cards out and Remote Viewer in");
    SettleTaskAnimation();Require(RemoteViewerSelected()&&taskManagerController.window.visible&&!taskPanel.visible&&!pluginDrawerPanel.visible,@"Switch ends with only the chosen upper interface and keeps the source snapshot");
    Require(fabs(NSMidX(statusPanel.frame)-NSMidX(dock))<.01&&fabs(NSMinY(statusPanel.frame)-NSMinY(dock))<.01,@"Upper-interface transitions never move the Dock anchor");
    NSPanel *remote=taskManagerController.window;NSRect remoteSize=remote.frame;
    CloseTaskManager();
    if(!reduce) {
        StepPanel(remote,.06);CGFloat alpha=remote.alphaValue;Require(alpha>0&&alpha<1&&NSEqualSizes(remoteSize.size,remote.frame.size),@"Remote Viewer closes with the same fade/slide and no resizing");
        OpenTaskManager(nil);Require(taskManagerController.presented&&remote.alphaValue>0&&remote.alphaValue<1,@"Remote can reverse a partially closed transition");
    } else OpenTaskManager(nil);
    SettleTaskAnimation();SelectDockPlugin(FishDockCards);SettleTaskAnimation();Require(TaskCardsPresent()&&taskPanel.visible&&!remote.visible&&taskData.count==3&&taskSnapshot.count==3&&!completedAcknowledgements.count,@"Returning restores original cards without changing tasks/read acknowledgements");
    TogglePluginDrawer();PreparePetDrag();Require(!DockPanelsAnimating()&&!pluginDrawerPanel.visible,@"Beginning a drag finishes or closes popup transitions without a late movement");
    TogglePluginDrawer();FishGlassStatusSetVisible(0);Require(!DockPanelsAnimating()&&!dockPanelTimer&&!pluginDrawerPanel.visible&&!remote.visible&&!taskPanel.visible,@"Hiding the pet cancels transitions immediately and leaves no floating interface");
    FishGlassStatusSetVisible(1);TogglePluginDrawer();FishGlassStatusDestroy();PumpFor(.25);Require(!DockPanelsAnimating()&&!dockPanelTimer&&!pluginDrawerPanel&&!taskManagerController,@"Destroy releases every animation driver and upper interface without delayed callbacks");[pet orderOut:nil];
    NSLog(@"PASS: actual popup intermediate fade/slide; fixed glass canvas; open/close reversal; plugin-switch transitions; Remote and cards; Dock anchor; Reduce Motion; no ghost input; hide/destroy cleanup and unchanged read identities");
}}
