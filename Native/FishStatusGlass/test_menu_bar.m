// Native independent settings/connection menus; only isolated fake Codex files.
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.menu-bar"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
@interface ExistingMenuDelegate : NSObject<NSMenuDelegate>
@end
@implementation ExistingMenuDelegate
@end
static NSMenuItem *MenuAction(NSMenu *menu,SEL action) {
    for(NSMenuItem *item in menu.itemArray)if(item.action==action)return item;return nil;
}
static void RequireProxyEntry(NSMenu *menu) {
    NSMenuItem *item=MenuAction(menu,@selector(openProxy:));
    Require(item&&!item.image&&item.state==NSControlStateValueOff&&item.offStateImage,@"Proxy command uses the same native state column as Connect Codex, without an extra content-column image or checkmark");
    Require([item.title isEqualToString:@"透明代理搭档…"]&&item.offStateImage.template&&NSEqualSizes(item.offStateImage.size,NSMakeSize(16,16))&&item.offStateImage.representations.count>0,@"All three proxy entries share the renamed title and a real 16pt template symbol");
}
static BOOL MenuWait(BOOL (^condition)(void),double seconds) {
    NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:seconds];while(limit.timeIntervalSinceNow>0){if(condition())return YES;PumpFor(.02);}return condition();
}
static void RequireConnectionState(FishMenuBarController *controller,NSMenu *context,FishCodexConnectionState state) {
    [controller refreshConnectionMenus];[controller menuNeedsUpdate:context];
    Require(controller.setupController.connectionState==state,@"Connection state reflects actual runtime/source/operation/heartbeat health");
    NSArray *items=@[MenuAction(controller.statusItem.menu,@selector(openConnection:)),controller.mainConnectionItem,MenuAction(context,@selector(openConnection:))];
    for(NSMenuItem *item in items) {
        Require(item.state==(state==FishCodexConnected?NSControlStateValueOn:NSControlStateValueOff)&&!item.image,@"Only a healthy connection is checked; no extra item image duplicates the state icon");
        NSImage *displayed=item.state==NSControlStateValueOn?item.onStateImage:item.offStateImage;
        Require(displayed==ConnectionStateImage(state)&&displayed.template&&NSEqualSizes(displayed.size,NSMakeSize(16,16))&&displayed.representations.count>0,@"All three native state columns use the selected 16pt SF Symbol");
    }
}
int main(void) { @autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSUserDefaults *store=[[NSUserDefaults alloc]initWithSuiteName:NotificationPreferencesDomain];NSDictionary *before=[store persistentDomainForName:NotificationPreferencesDomain]?:@{};
    NSString *cwd=NSFileManager.defaultManager.currentDirectoryPath;
    NSBundle *resources=[NSBundle bundleWithPath:[cwd stringByAppendingPathComponent:@"Assets/DesktopFish/Plugins/macOS/FishGlassStatus.bundle"]];
    NSImage *template=MenuBarImageFromBundle(resources);
    Require(template.template&&NSEqualSizes(template.size,NSMakeSize(18,18))&&[template.representations.firstObject isKindOfClass:NSPDFImageRep.class],@"Approved18pt menu logo remains the vector system template");
    NSMenu *main=[NSMenu new],*appMenu=[NSMenu new];NSMenuItem *header=[[NSMenuItem alloc]initWithTitle:@"CoFish" action:nil keyEquivalent:@""];header.submenu=appMenu;[main addItem:header];
    NSMenuItem *existing=[[NSMenuItem alloc]initWithTitle:@"Existing command" action:nil keyEquivalent:@""];[appMenu addItem:existing];ExistingMenuDelegate *delegate=[ExistingMenuDelegate new];appMenu.delegate=delegate;NSApp.mainMenu=main;
    menuBarController=[FishMenuBarController new];FishMenuBarController *controller=menuBarController;NSStatusItem *item=controller.statusItem;NSMenu *menu=item.menu;
    Require([ApplicationVersionTitle(@{@"CFBundleShortVersionString":@"0.1.0"}) isEqualToString:@"CoFish 0.1.0"]&&[ApplicationVersionTitle(@{}) isEqualToString:@"CoFish"]&&[ApplicationVersionTitle(@{@"CFBundleShortVersionString":@1}) isEqualToString:@"CoFish"],@"Menu version comes from application metadata, with safe editor/fixture fallback");
    Require([menu.itemArray.firstObject.title isEqualToString:ApplicationVersionTitle(NSBundle.mainBundle.infoDictionary)],@"Status menu shows the actual host application's version without adding menu actions");
    Require(appMenu.numberOfItems==6&&controller.mainSettingsItem.action==@selector(openSettings:)&&[controller.mainSettingsItem.keyEquivalent isEqualToString:@","]&&controller.mainConnectionItem.action==@selector(openConnection:)&&controller.mainProxyItem.action==@selector(openProxy:),@"Standard app menu has separate Settings/Cmd+, Connect Codex and Proxy targets");
    RequireProxyEntry(menu);RequireProxyEntry(appMenu);
    NSMenuItem *managerEntry=MenuAction(menu,@selector(openTaskManager:));
    Require(managerEntry.target==controller&&managerEntry.enabled&&!managerEntry.image&&managerEntry.offStateImage&&controller.mainTaskManagerItem.action==@selector(openTaskManager:),@"Task manager command is always available and uses the native state icon column");
    [controller installMainSettings];Require(appMenu.numberOfItems==6&&appMenu.delegate==delegate,@"Owned items are idempotent without replacing Unity main menu's delegate");
    Require(item&&item.button&&item.length==NSSquareStatusItemLength&&item.button.image.template&&NSEqualSizes(item.button.image.size,NSMakeSize(18,18)),@"Single native status item and logo are retained");
    NSEvent *secondary=[NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(NSMidX(item.button.frame),NSMidY(item.button.frame)) modifierFlags:0 timestamp:0 windowNumber:item.button.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    Require([item.button menuForEvent:secondary]==menu,@"A secondary click resolves to the same native menu as the normal status-item click");
    Require(!controller.settingsWindow&&!controller.connectionWindow&&!NSApp.active,@"Menu installation alone creates neither window nor activates the app");
    NSMenuItem *settings=MenuAction(menu,@selector(openSettings:)),*connection=MenuAction(menu,@selector(openConnection:)),*quit=MenuAction(menu,@selector(terminate:));
    Require(menu.numberOfItems==8&&settings.target==controller&&connection.target==controller&&MenuAction(menu,@selector(openProxy:)).target==controller&&quit.target==NSApp&&[quit.keyEquivalent isEqualToString:@"q"]&&!MenuAction(menu,@selector(toggleDockIcon:)),@"Status menu exposes connection/proxy/settings/quit; Dock preference lives only in Settings");
    EnsureMenuBar();FishGlassStatusSetVisible(0);Require(controller.statusItem==item,@"Repeated setup and hidden pet status preserve one independent menu-bar entry");
    NSString *root=[cwd stringByAppendingPathComponent:[NSString stringWithFormat:@"work/menu-settings-fixture/%d",NSProcessInfo.processInfo.processIdentifier]],*codex=[root stringByAppendingPathComponent:@"Codex"];
    [NSFileManager.defaultManager createDirectoryAtPath:[codex stringByAppendingPathComponent:@"sessions"] withIntermediateDirectories:YES attributes:nil error:nil];
    controller.setupController=[[FishCodexSetupController alloc]initWithStateDirectory:[root stringByAppendingPathComponent:@"State"] payload:[root stringByAppendingPathComponent:@"MissingPayload"] codexHome:codex legacyHome:root];
    [controller openSettings:nil];NSWindow *settingsWindow=controller.settingsWindow;
    Require(settingsWindow.visible&&[settingsWindow.title isEqualToString:@"CoFish 设置"]&&settingsWindow.level==NSNormalWindowLevel&&!settingsWindow.parentWindow&&!controller.connectionWindow&&!controller.setupController.observer,@"Settings opens its own ordinary window without displaying or starting the connection");
    Require(controller.hideDockSwitch&&controller.hideDockSwitch.target==controller&&controller.hideDockSwitch.action==@selector(toggleDockIcon:)&&controller.hideDockSwitch.state==(DockIconHidden()?NSControlStateValueOn:NSControlStateValueOff),@"Settings owns an accessible native Dock switch reflecting the existing preference");
    [controller openConnection:nil];NSWindow *connectionWindow=controller.connectionWindow;
    Require(connectionWindow!=settingsWindow&&connectionWindow.visible&&settingsWindow.visible&&[connectionWindow.title isEqualToString:@"连接 Codex"]&&!connectionWindow.parentWindow,@"Connection is a separately titled reusable window and can coexist with Settings");
    controller.proxyController=[[FishCodexProxyController alloc]initWithDirectory:[root stringByAppendingPathComponent:@"ProxyState"]];
    [controller openProxy:nil];NSWindow *proxyWindow=controller.proxyController.window;
    BOOL noProxyLaunch=YES;for(FishCodexProxyLauncher *launcher in controller.proxyController.launchers)noProxyLaunch&=!launcher.task&&!launcher.busy;
    Require(proxyWindow.visible&&[proxyWindow.title isEqualToString:@"透明代理搭档"]&&proxyWindow!=settingsWindow&&proxyWindow!=connectionWindow&&noProxyLaunch,@"Renamed proxy menu opens a third independent window without starting or restarting Codex");
    [proxyWindow performClose:nil];[controller openProxy:nil];Require(controller.proxyController.window==proxyWindow,@"Proxy window also reuses its existing native window");[proxyWindow performClose:nil];
    Require(!controller.setupController.connectButton.enabled&&!controller.setupController.observer,@"Missing payload remains honestly diagnosed and cannot start an observer");
    NSMenu *context=[controller makeContextMenuWithStatus:YES random:NO state:1];
    RequireProxyEntry(context);
    RequireConnectionState(controller,context,FishCodexConnectionError);
    NSPoint origin=NSMakePoint(connectionWindow.frame.origin.x+20,connectionWindow.frame.origin.y+15);[connectionWindow setFrameOrigin:origin];[connectionWindow performClose:nil];
    Require(!connectionWindow.visible&&settingsWindow.visible,@"Closing Connection leaves Settings open");[controller openConnection:nil];Require(controller.connectionWindow==connectionWindow&&NSEqualPoints(connectionWindow.frame.origin,origin),@"Reopening Connection reuses its own window and position");
    controller.setupController.preferences[@"enabled"]=@YES;[controller refreshConnectionMenus];Require(connection.state==NSControlStateValueOff&&controller.mainConnectionItem.state==NSControlStateValueOff&&!connection.image&&!controller.mainConnectionItem.image,@"Saved opt-in alone never creates a connected checkmark or extra image");
    [controller.setupController dispose];
    NSString *payload=[cwd stringByAppendingPathComponent:@"Builds/RebuiltBigFish.app/Contents/Resources/CoFishCodex"];
    controller.setupController=[[FishCodexSetupController alloc]initWithStateDirectory:[root stringByAppendingPathComponent:@"LiveState"] payload:payload codexHome:codex legacyHome:root];
    controller.setupController.preferences[@"enabled"]=@YES;RequireConnectionState(controller,context,FishCodexDisconnected);
    controller.setupController.busy=YES;RequireConnectionState(controller,context,FishCodexConnecting);controller.setupController.busy=NO;
    controller.setupController.lastError=@"Isolated connection failure";RequireConnectionState(controller,context,FishCodexConnectionError);controller.setupController.lastError=nil;
    NSString *validHome=controller.setupController.codexHome;controller.setupController.codexHome=[root stringByAppendingPathComponent:@"MissingSource"];RequireConnectionState(controller,context,FishCodexConnectionError);controller.setupController.codexHome=validHome;
    [controller openConnection:nil];connectionWindow=controller.connectionWindow;[controller.setupController connect:nil];
    Require(MenuWait(^BOOL{return controller.setupController.isConnected;},8),@"Actual bundled observer becomes healthy using isolated fake data");
    [controller refreshConnectionMenus];context=[controller makeContextMenuWithStatus:YES random:NO state:1];NSMenuItem *contextConnection=MenuAction(context,@selector(openConnection:));
    RequireConnectionState(controller,context,FishCodexConnected);
    // Point only the fixture controller at a copied heartbeat so the running
    // reader cannot race these stale/foreign-data checks.
    NSString *validStateDirectory=controller.setupController.stateDirectory;
    NSData *heartbeat=[NSData dataWithContentsOfFile:[validStateDirectory stringByAppendingPathComponent:@"codex-observer.json"]];
    controller.setupController.stateDirectory=[root stringByAppendingPathComponent:@"HeartbeatChecks"];
    [NSFileManager.defaultManager createDirectoryAtPath:controller.setupController.stateDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *heartbeatPath=[controller.setupController.stateDirectory stringByAppendingPathComponent:@"codex-observer.json"];
    NSMutableDictionary *stale=[[NSJSONSerialization JSONObjectWithData:heartbeat options:0 error:nil] mutableCopy];
    stale[@"updated_at"]=@(NSDate.date.timeIntervalSince1970-20);[[NSJSONSerialization dataWithJSONObject:stale options:0 error:nil] writeToFile:heartbeatPath atomically:YES];
    NSTimeInterval started=controller.setupController.observerStartedAt;controller.setupController.observerStartedAt=NSProcessInfo.processInfo.systemUptime;
    RequireConnectionState(controller,context,FishCodexConnectionError);
    controller.setupController.observerReady=NO;RequireConnectionState(controller,context,FishCodexConnecting);
    controller.setupController.observerStartedAt=NSProcessInfo.processInfo.systemUptime-9;RequireConnectionState(controller,context,FishCodexConnectionError);
    [controller.setupController refresh];Require([controller.setupController.statusLabel.stringValue isEqualToString:@"连接异常"],@"Expired reader heartbeat is also honestly reported in the connection window");
    stale[@"updated_at"]=@(NSDate.date.timeIntervalSince1970);stale[@"run_id"]=@"wrong-isolated-owner";[[NSJSONSerialization dataWithJSONObject:stale options:0 error:nil] writeToFile:heartbeatPath atomically:YES];RequireConnectionState(controller,context,FishCodexConnectionError);
    controller.setupController.stateDirectory=validStateDirectory;controller.setupController.observerStartedAt=started;
    Require(MenuWait(^BOOL{return controller.setupController.isConnected;},8),@"Restored isolated reader recovers its current owned heartbeat");RequireConnectionState(controller,context,FishCodexConnected);
    Require(connection.state==NSControlStateValueOn&&controller.mainConnectionItem.state==NSControlStateValueOn&&contextConnection.state==NSControlStateValueOn&&!connection.image&&!controller.mainConnectionItem.image&&!contextConnection.image,@"Actual connection checks status/app/context menu entries using only the native state column");
    [connectionWindow performClose:nil];PumpFor(.1);[controller openSettings:nil];[controller refreshConnectionMenus];
    Require(controller.setupController.observer.running&&connection.state==NSControlStateValueOn&&controller.settingsWindow==settingsWindow&&settingsWindow.visible&&!connectionWindow.visible,@"Closing Connection and opening Settings keeps the reader/checkmark and never aliases the windows");
    [controller openConnection:nil];Require(controller.connectionWindow==connectionWindow,@"Connection reopen preserves the same independent window");
    [controller.setupController disconnect:nil];Require(MenuWait(^BOOL{return !controller.setupController.busy;},5),@"Disconnect completes");[controller refreshConnectionMenus];[controller menuNeedsUpdate:context];
    Require(connection.state==NSControlStateValueOff&&controller.mainConnectionItem.state==NSControlStateValueOff&&contextConnection.state==NSControlStateValueOff&&!connection.image&&!controller.mainConnectionItem.image&&!contextConnection.image,@"Actual disconnect clears all menu checkmarks without adding an image");
    RequireConnectionState(controller,context,FishCodexDisconnected);
    [settingsWindow performClose:nil];Require(!settingsWindow.visible&&connectionWindow.visible,@"Closing Settings leaves Connection open");[controller openSettings:nil];Require(controller.settingsWindow==settingsWindow,@"Settings also reuses its own window");
    NSTimer *timer=controller.connectionMenuTimer;FishGlassStatusDestroy();Require(!menuBarController&&!controller.statusItem&&!controller.settingsWindow&&!controller.connectionWindow&&!timer.valid&&!settingsWindow.visible&&!connectionWindow.visible,@"Teardown stops menu health timer and closes only both owned windows");
    Require(appMenu.numberOfItems==1&&appMenu.itemArray.firstObject==existing&&appMenu.delegate==delegate,@"Only owned app-menu items are removed; original commands/delegate remain");
    Require([[store persistentDomainForName:NotificationPreferencesDomain]?:@{} isEqualToDictionary:before],@"No real notification preferences are changed");
    NSLog(@"PASS: four SF Symbols in the native state column for status/app/context menus; actual isolated reader connect/disconnect, busy/error/missing source/payload, startup grace/stale/foreign/recovered heartbeat; no duplicate image or false opt-in check; separate windows and primary/secondary menu routes; approved menu logo/delegate/idempotency/owned timer teardown preserved");return 0;
} }
