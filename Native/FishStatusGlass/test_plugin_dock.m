#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.plugin-dock310"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static NSDictionary *DockTask(NSInteger n) {
    return @{@"session_id":[NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)n],@"turn_id":@"one",@"host_id":n==3?@"ssh:fixture":@"local",@"host_name":n==3?@"开发机":@"本机",@"project_id":n==3?@"remote-project":@"local-project",@"project_name":n==3?@"远程项目":@"本机项目",@"title":[NSString stringWithFormat:@"任务%ld",(long)n],@"state":n==2?@"waiting":@"working",@"summary":@"正在处理",@"expires_at":@(NSDate.date.timeIntervalSince1970+3600)};
}
static NSPoint ControlCenter(NSView *view) {return [overlay convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) fromView:view];}
int main(void) {@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.plugin-dock310.notifications"];permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(600,350,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";[pet orderFront:nil];
    NSArray *tasks=@[DockTask(1),DockTask(2),DockTask(3)];NSData *json=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding].UTF8String);FishGlassStatusUpdate("工作中 · 3 项","working");SettleTaskAnimation();
    Require(!RemoteViewerSelected()&&TaskCardsPresent()&&taskPanel.visible&&!taskManagerController,@"Default bubble app is restored; remote is a coexisting entry, no feature switch");
    for(NSView *button in @[overlay.drawerButton,overlay.taskButton,overlay.remoteButton,overlay.taskFilters.buttons[0],overlay.taskFilters.buttons[1],overlay.taskFilters.buttons[2],overlay.taskFilters.buttons[3],overlay.previousTaskPage,overlay.nextTaskPage,overlay.disclosureButton])Require([overlay hitTest:ControlCenter(button)]==button,@"Each Dock entry and tool has an independent hit target");
    Require(NSMinX(overlay.toolPill.frame)-NSMaxX(overlay.pluginGroup.frame)==8&&overlay.divider.boxType==NSBoxSeparator&&NSMidY(overlay.divider.frame)==20&&NSContainsRect(overlay.content.bounds,overlay.divider.frame),@"App and tool groups share one capsule with a native vertical divider");
    if(@available(macOS 26.0,*)) {
        for(NSView *view in @[overlay.glass]) {
            NSGlassEffectView *glass=(NSGlassEffectView *)view;Require(glass.style==NSGlassEffectViewStyleRegular&&!glass.tintColor&&NSEqualRects(glass.frame,glass.superview.bounds)&&!glass.superview.clipsToBounds,@"One native Regular glass lens covers both groups at zero inset with uncut overflow");
        }
    }
    Require(overlay.caption.superview==overlay.toolContent&&overlay.pluginGroup.frame.size.width==112&&NSContainsRect([overlay convertRect:overlay.toolPill.bounds fromView:overlay.toolPill],overlay.statusButton.frame),@"Status text and its drag/click target live only in the right tool group; left group contains just three app icons");
    FishGlassStatusUpdate("休息中","idle");
    Require(overlay.caption.hidden&&!overlay.taskFilters.hidden&&[overlay.taskFilters.counts isEqual:@[@3,@0,@2,@1]],@"Task tools retain icon tabs and live counts while the pet rests; the caption is replaced");
    FishGlassStatusUpdate("工作中 · 3 项","working");
    Require(taskStack.front.waiting&&[taskStack.items.firstObject[@"session_id"] isEqualToString:DockTask(2)[@"session_id"]],@"Default bubble app retains blue waiting-first behavior");
    NSRect dock=statusPanel.frame;[overlay.disclosureButton performClick:nil];SettleTaskAnimation();Require(!TaskCardsPresent(),@"Bubble tool shrinks the folded stack");
    [overlay.disclosureButton performClick:nil];SettleTaskAnimation();Require(TaskCardsPresent()&&!tasksExpanded,@"Bubble tool restores the folded stack");
    ToggleTasks();SettleTaskAnimation();Require(tasksExpanded,@"Existing stack can still unfold");
    [overlay.drawerButton performClick:nil];Require(pluginDrawerPanel.visible&&DockPluginEntries().count==3&&pluginDrawerButtons.count==3,@"Drawer opens a glass bubble listing every current plugin, including proxy companion");
    Require([pet.accessibilityChildren containsObject:pluginDrawerButtons.firstObject],@"Drawer plugin commands remain accessible through the passive pet window");
    Require(pluginDrawerPanel.parentWindow==pet&&pluginDrawerPanel.level==pet.level&&tasksExpanded,@"Plugin drawer remains attached below system panels and does not collapse cards");
    if(@available(macOS 26.0,*))Require([(NSGlassEffectView *)pluginDrawerGlass style]==NSGlassEffectViewStyleRegular&&[(NSGlassEffectView *)pluginDrawerGlass contentView]&&NSContainsRect(pluginDrawerPanel.contentView.bounds,pluginDrawerGlass.frame),@"Drawer uses a real native glass surface with transparent shadow padding");
    [pluginDrawerButtons[1] performClick:nil];SettleTaskAnimation();FishTaskManagerController *remote=taskManagerController;
    Require(RemoteViewerSelected()&&!pluginDrawerPanel.visible&&!taskPanel.visible&&remote.window.visible&&remote.window.level==pet.level&&remote.window.parentWindow==pet,@"Remote entry selects its anchored glass bubble; drawer closes and desktop card presenter hides");
    Require(tasksExpanded&&fabs(NSMidX(statusPanel.frame)-NSMidX(dock))<.01&&fabs(NSMinY(statusPanel.frame)-NSMinY(dock))<.01,@"Switching apps preserves bubble expansion and the dragged Dock anchor");
    Require([overlay.disclosureButton.accessibilityLabel isEqualToString:@"收起 Remote Viewer"],@"Second group switches to the Remote Viewer tool");
    [overlay.disclosureButton performClick:nil];SettleTaskAnimation();Require(!remote.window.visible,@"Remote tool collapses its own bubble");[overlay.disclosureButton performClick:nil];SettleTaskAnimation();Require(remote.window.visible&&taskManagerController==remote,@"Remote tool reopens its existing window without running bubble collapse");
    NSRect painted=PaintedStatusRect(statusPanel.frame);NSRect remoteGlass=[remote.window convertRectToScreen:remote.surface.frame];
    Require(NSMinY(remoteGlass)-NSMaxY(painted)==8&&NSContainsRect(CurrentStatusScreen().visibleFrame,remote.window.frame),@"Remote glass is anchored8pt above the status Dock and fits the screen");
    Require(overlay.caption.hidden&&overlay.statusButton.accessibilityHidden&&![pet.accessibilityChildren containsObject:overlay.statusButton],@"Remote tools never display or expose the Active Tasks caption or live work count");
    Require(remote.hostScroll.superview==overlay.toolContent&&overlay.remoteHostScroll==remote.hostScroll&&!remote.hostScroll.hidden&&![remote.hostScroll isDescendantOf:remote.body],@"The actual environment selector lives in the toolbar, outside the Remote list");
    NSPoint hostPoint=ControlCenter(remote.hostScroll);NSView *hostHit=[overlay hitTest:hostPoint];
    Require(hostHit&&hostHit!=overlay.statusButton&&(hostHit==remote.tabs||[hostHit isDescendantOf:remote.hostScroll]),@"Environment controls receive native input before the toolbar drag/collapse target");
    Require(NSContainsRect(overlay.toolContent.bounds,remote.hostScroll.frame)&&NSMaxX(remote.hostScroll.frame)<NSMinX(overlay.refreshButton.frame),@"The host viewport fits the shared toolbar without covering refresh or collapse");
    Require(NSMinY(remote.scroll.frame)==8&&NSMaxY(remote.scroll.frame)==NSHeight(remote.body.bounds)-8,@"The Remote list uses the vacated host-header space");
    Require(!overlay.refreshButton.hidden&&[overlay hitTest:ControlCenter(overlay.refreshButton)]==overlay.refreshButton,@"Remote tools include a separate refresh button");
    [overlay.refreshButton performClick:nil];Require(remote.window.visible&&taskData.count==3,@"Remote refresh redraws the current local snapshot without changing task identity");
    [overlay.taskButton sendAction:overlay.taskButton.action to:overlay.taskButton.target];SettleTaskAnimation();PumpFor(.02);Require(!RemoteViewerSelected()&&tasksExpanded&&taskPanel.visible&&!remote.window.visible,@"Bubble app returns to its saved expanded state; remote window hides without destroying its state");
    Require(remote.hostScroll.hidden&&overlay.caption.hidden&&!overlay.taskFilters.hidden&&[overlay.taskButton.accessibilityLabel isEqual:@"Active Tasks"]&&[DockPluginEntries()[0][@"title"]isEqual:@"Active Tasks"],@"Returning restores task filter/page tools and hides host tools; the app entry remains Active Tasks");
    [overlay.taskButton sendAction:overlay.taskButton.action to:overlay.taskButton.target];Require(tasksExpanded,@"Selecting the bubble app again does not execute the separate collapse tool");
    [overlay.disclosureButton performClick:nil];SettleTaskAnimation();Require(!tasksExpanded&&taskCardsShown,@"Bubble tool still folds expanded cards first");
    [overlay.remoteButton performClick:nil];Require(remote==taskManagerController&&remote.window.visible,@"Quick Remote shortcut reuses the same viewer");
    [overlay.drawerButton performClick:nil];[pluginDrawerButtons[0] performClick:nil];SettleTaskAnimation();Require(!RemoteViewerSelected()&&!tasksExpanded&&TaskCardsPresent(),@"Drawer can select the existing bubble plugin without a settings toggle");
    [overlay.drawerButton performClick:nil];ClosePluginDrawerOnOutsideClick(NSMakePoint(-10000,-10000));SettleTaskAnimation();Require(!pluginDrawerPanel.visible,@"Outside click closes the drawer");
    [overlay.drawerButton performClick:nil];PreparePetDrag();Require(!pluginDrawerPanel.visible,@"Starting a pet drag dismisses the drawer, retaining the common drag path");
    Require(taskData.count==3&&taskSnapshot.count==3&&!completedAcknowledgements.count,@"App selection never filters props or marks chats read");
    FishGlassStatusDestroy();Require(!pluginDrawerPanel&&!pluginDrawerActions&&!taskManagerController&&activeDockPlugin==FishDockCards,@"Teardown closes only owned UI and resets the default plugin");[pet orderOut:nil];
    NSLog(@"PASS: single glass capsule with divider; drawer/all plugins; independent hits/native Regular glass/zero inset; bubble three states preserved; Remote anchored glass and dynamic refresh/collapse tools; switch roundtrip/anchor/remote state; outside/drag/teardown; no source/read mutation");
}}
