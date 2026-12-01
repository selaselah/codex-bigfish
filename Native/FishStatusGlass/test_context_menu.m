// Own-process native menu/command bridge/Dock policy regression. No live chats.
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.context-menu"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static NSMenuItem *FindItem(NSMenu *menu,NSString *title) {
    for(NSMenuItem *item in menu.itemArray)if([item.title isEqualToString:title])return item;
    return nil;
}
int main(void) { @autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSUserDefaults *prefs=AppearancePreferences();NSDictionary *before=[prefs persistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    [prefs removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    NSWindow *window=[[NSWindow alloc]initWithContentRect:NSMakeRect(600,480,180,160) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.title=@"CoFish context fixture";[window orderFront:nil];NSRect frame=window.frame;
    Require(NSEqualPoints(ContextScreenPoint(window,.25f,.75f),NSMakePoint(NSMinX(frame)+45,NSMinY(frame)+120)),@"Popup uses queued viewport coordinates in the actual native window, not the later global cursor");
    petWindow=window;
    NSEvent *secondary=[NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(30,40) modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    CaptureContextPointer(secondary);
    Require(NSEqualPoints(RequestedContextScreenPoint(window,0,0),NSMakePoint(NSMinX(frame)+30,NSMinY(frame)+40)),@"Actual queued native secondary-click position overrides Unity's later/stale cursor-derived coordinates");
    Require(NSEqualPoints(RequestedContextScreenPoint(window,.25f,.75f),ContextScreenPoint(window,.25f,.75f)),@"Each captured secondary event is consumed once");
    CaptureContextPointer(secondary);contextPointerAt-=2;
    Require(NSEqualPoints(RequestedContextScreenPoint(window,.25f,.75f),ContextScreenPoint(window,.25f,.75f)),@"Stale captured events cannot anchor a later menu");
    petWindow=nil;
    menuBarController=[FishMenuBarController new];FishMenuBarController *controller=menuBarController;NSStatusItem *entry=controller.statusItem;
    Require(NSApp.activationPolicy==NSApplicationActivationPolicyProhibited,@"An unspecified preference does not change the helper's activation policy");
    NSMenu *menu=[controller makeContextMenuWithStatus:YES random:NO state:1];
    Require([menu isKindOfClass:NSMenu.class]&&menu.delegate==controller&&!menu.autoenablesItems,@"Native system menu owns rendering, selection and tracking");
    Require(FindItem(menu,@"开始工作").state==NSControlStateValueOn&&FindItem(menu,@"休息一下").state==NSControlStateValueOff,@"State checkmarks reflect Unity's current snapshot");
    Require(FindItem(menu,@"状态提示").state==NSControlStateValueOn&&!FindItem(menu,@"隐藏 Dock 图标")&&FindItem(menu,@"设置…").action==@selector(openSettings:),@"Context menu retains status toggle and opens Settings instead of duplicating the Dock option");
    NSMenu *actions=FindItem(menu,@"动作").submenu;Require(actions.numberOfItems==7&&FindItem(actions,@"随机小动作").state==NSControlStateValueOff,@"All five gestures plus a separate checked random toggle use a real submenu");
    for(int i=1;i<=5;i++){NSMenuItem *item=[menu itemWithTag:i];Require(item.target==controller&&item.action==@selector(performCommand:),@"State action is wired to native command queue");[controller performCommand:item];}
    for(int i=101;i<=105;i++)[controller performCommand:[actions itemWithTag:i]];
    for(int i=1;i<=5;i++)Require(FishGlassStatusPollMenuCommand()==i,@"State selection crosses the bridge exactly once/in order");
    for(int i=101;i<=105;i++)Require(FishGlassStatusPollMenuCommand()==i,@"Gesture selection keeps original enum mapping");
    for(NSString *title in @[@"随机小动作",@"查看任务消息",@"状态提示",@"退出 CoFish"]){NSMenuItem *item=FindItem(menu,title)?:FindItem(actions,title);[controller performCommand:item];}
    for(int i=200;i<=203;i++)Require(FishGlassStatusPollMenuCommand()==i,@"Random/tasks/status/quit commands are queued, not executed inside AppKit tracking");
    Require(FishGlassStatusPollMenuCommand()==0&&!FishGlassStatusContextMenuOpen(),@"Empty command queue/menu starts closed");
    [controller openSettings:nil];NSSwitch *dock=controller.hideDockSwitch;
    NSWindow *settingsWindow=controller.settingsWindow;NSRect settingsFrame=settingsWindow.frame;
    Require(dock&&dock.target==controller&&dock.action==@selector(toggleDockIcon:)&&dock.state==NSControlStateValueOff,@"Native Settings switch starts from the existing visible-Dock preference");
    dock.state=NSControlStateValueOn;Require([NSApp sendAction:dock.action to:dock.target from:dock],@"Settings switch dispatches its real target/action");
    Require(DockIconHidden()&&NSApp.activationPolicy==NSApplicationActivationPolicyAccessory,@"Settings switch hides Dock with the existing accessory policy and persists the choice");
    // Simulate the WindowServer ordering change after an activation-policy
    // transition. The former test immediately called openSettings, masking it.
    [settingsWindow orderOut:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.04*NSEC_PER_SEC)),dispatch_get_main_queue(),^{[settingsWindow orderOut:nil];});PumpFor(.22);
    Require(settingsWindow.visible&&NSEqualRects(settingsWindow.frame,settingsFrame)&&controller.hideDockSwitch==dock&&dock.state==NSControlStateValueOn,@"Settings remains open at its original position after the policy transition settles, without reopening it manually");
    Require(window.visible&&NSEqualRects(frame,window.frame)&&controller.statusItem==entry,@"Hiding Dock leaves own visible window/position and menu-bar recovery entry intact");
    appearancePreferences=nil;[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];ApplySavedDockPreference();
    Require(DockIconHidden()&&NSApp.activationPolicy==NSApplicationActivationPolicyAccessory,@"Reloaded saved preference survives a regular-policy startup");
    dock.state=NSControlStateValueOff;Require([NSApp sendAction:dock.action to:dock.target from:dock],@"Settings switch dispatches restoration");
    Require(!DockIconHidden()&&NSApp.activationPolicy==NSApplicationActivationPolicyRegular,@"Same Settings option restores the normal Dock policy");
    [settingsWindow performClose:nil];PumpFor(.22);
    Require(!settingsWindow.visible,@"An explicit close cancels queued window restoration and never reopens Settings");
    [controller openSettings:nil];Require(controller.settingsWindow==settingsWindow&&dock.state==NSControlStateValueOff,@"Explicit reopening still reuses the same window and saved state");
    dock.state=NSControlStateValueOn;[NSApp sendAction:dock.action to:dock.target from:dock];dock.state=NSControlStateValueOff;[NSApp sendAction:dock.action to:dock.target from:dock];[settingsWindow orderOut:nil];PumpFor(.22);
    Require(settingsWindow.visible&&!DockIconHidden()&&dock.state==NSControlStateValueOff&&NSEqualRects(settingsWindow.frame,settingsFrame),@"Rapid opposite toggles settle on the newest state with one unchanged Settings window");
    Require(window.visible&&NSEqualRects(frame,window.frame)&&controller.statusItem==entry,@"Restoring Dock does not move or close the pet/menu-bar entry");
    FishGlassStatusDestroy();Require(!menuBarController&&!controller.statusItem&&FishGlassStatusPollMenuCommand()==0,@"Dispose only own menu and command queue");
    [window orderOut:nil];
    if(before)[prefs setPersistentDomain:before forName:FISH_APPEARANCE_PREFERENCES_DOMAIN];else[prefs removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSLog(@"PASS: native context menu/state and gesture bridge/submenu/toggles; actual accessory-Regular Dock policy; persisted preference and unchanged window/menu-bar recovery; isolated cleanup");return 0;
} }
