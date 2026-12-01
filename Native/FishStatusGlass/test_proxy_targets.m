#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.transparent369"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main

@interface TargetScopeClient : FishTransparentProxyClient
@property(nonatomic,copy) NSArray *receivedPaths;
@property(nonatomic,copy) NSString *receivedProxy;
@property(nonatomic) NSUInteger queries,applies,authorizations;
@property(nonatomic,copy) NSDictionary *authorizedStatus;
@property(nonatomic) BOOL failApply;
@property(nonatomic) BOOL wrongStatus;
@end
@implementation TargetScopeClient
- (void)refresh {self.queries++;self.status=self.status?:@{@"phase":@"stopped",@"message":@"未开启"};if(self.changed)self.changed();}
- (void)authorizeAndRefresh {self.authorizations++;self.status=self.authorizedStatus;self.lastError=nil;if(self.changed)self.changed();}
- (void)applyWithProxy:(NSString *)proxy applicationPaths:(NSArray<NSString *> *)paths {
    self.applies++;self.receivedProxy=proxy;self.receivedPaths=paths;self.lastError=self.failApply?@"fixture rejected":nil;
    self.status=@{@"phase":self.failApply||!paths.count?@"stopped":@"running",@"message":@"fixture",@"proxyURL":self.wrongStatus?@"http://127.0.0.1:1":proxy,@"applicationPaths":paths};if(self.changed)self.changed();
}
@end
@interface StatusFixtureLauncher : FishCodexProxyLauncher
@end
@implementation StatusFixtureLauncher
- (BOOL)isRunning {return YES;}
@end
static void TargetBounds(NSView *view,NSWindow *window) {
    if(view.hiddenOrHasHiddenAncestor)return;
    if([view isKindOfClass:NSControl.class])Require(NSContainsRect(NSInsetRect(window.contentView.bounds,-.5,-.5),[view convertRect:view.bounds toView:window.contentView]),@"Transparent controls stay inside the native window");
    for(NSView *child in view.subviews)TargetBounds(child,window);
}
static void ProbeSettles(FishCodexProxyController *ui) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:3];while(ui.probing&&end.timeIntervalSinceNow>0)PumpFor(.01);Require(!ui.probing,@"Explicit discovery/probe completes");
}
int main(void) {@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSString *root=[NSTemporaryDirectory()stringByAppendingPathComponent:[@"cofish-transparent-"stringByAppendingString:NSUUID.UUID.UUIDString]];
    Require(ProxyWriteJSON(@{@"http_proxy":@"http://127.0.0.1:7897",@"all_proxy":@"socks5://127.0.0.1:7897"},[root stringByAppendingPathComponent:@"configuration.json"]),@"Set up a private old profile");
    NSData *legacy=[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"configuration.json"]];
    FishCodexProxyController *ui=[[FishCodexProxyController alloc]initWithDirectory:root];TargetScopeClient *client=[TargetScopeClient new];ui.transparent=client;
    NSMutableArray *statusLaunchers=[NSMutableArray new];for(FishCodexProxyLauncher *old in ui.launchers){StatusFixtureLauncher *launcher=[[StatusFixtureLauncher alloc]initWithDirectory:old.directory identifier:old.applicationIdentifier name:old.applicationName];launcher.configuration=old.configuration;[statusLaunchers addObject:launcher];}ui.launchers=statusLaunchers;
    __weak FishCodexProxyController *weakUI=ui;client.changed=^{[weakUI refresh];};
    __block NSUInteger discoveries=0,probes=0;ui.discovery=^NSArray *(NSArray *ports){discoveries++;return @[@"socks5://127.0.0.1:1080"];};ui.protocolProbe=^BOOL(NSURL *url){probes++;return YES;};
    NSMutableArray *paths=[NSMutableArray new];
    for(NSInteger i=0;i<3;i++) {
        NSString *app=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"App%ld.app",(long)i]],*contents=[app stringByAppendingPathComponent:@"Contents"],*mac=[contents stringByAppendingPathComponent:@"MacOS"];
        [NSFileManager.defaultManager createDirectoryAtPath:mac withIntermediateDirectories:YES attributes:nil error:nil];
        [@{@"CFBundleIdentifier":ProxyApplicationIDs()[i],@"CFBundleExecutable":@"Fixture",@"CFBundlePackageType":@"APPL"}writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES];
        NSString *executable=[mac stringByAppendingPathComponent:@"Fixture"];[@"#!/bin/sh\nexit 0\n"writeToFile:executable atomically:YES encoding:NSUTF8StringEncoding error:nil];[NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0700}ofItemAtPath:executable error:nil];
        ui.launchers[i].configuration[@"app_path"]=app;[paths addObject:app];
    }
    [ui show];Require([ui.window.title isEqual:@"透明代理搭档"]&&ui.applicationToggles.count==3,@"Three separate app sections replace the dropdown launcher");
    Require([ui.proxyField.stringValue isEqual:@"socks5://127.0.0.1:7897"]&&ui.applicationToggles[0].state==NSControlStateValueOn&&ui.applicationToggles[1].state==NSControlStateValueOff&&ui.applicationToggles[2].state==NSControlStateValueOff,@"Old upstream and explicit scope migrate without opting in new applications");
    Require(discoveries==0&&probes==0&&client.queries==1&&client.applies==0&&!ui.feedback.length,@"Opening only reads status; it never probes ports, shows stale tests or applies networking");
    Require([ui.applyButton.title isEqual:@"应用透明代理"]&&ui.readButton.numberOfItems==3,@"One bottom action and a two-option Read menu replace separate save/restart controls");
    Require(ui.appStatusLabels.count==3&&[ui.appStatusLabels[0].stringValue containsString:@"暂未应用代理，访问可能受限"]&&[ui.appStatusLabels[0].stringValue containsString:@"待应用"]&&[ui.appStatusLabels[1].stringValue containsString:@"暂未应用代理"],@"Running apps each show actual unapplied status; enabling a draft is not success");
    Require(ui.appLaunchObserver&&ui.appTerminateObserver,@"Visible status observes app launch/termination without polling or networking");
    for(NSSwitch *toggle in ui.applicationToggles){toggle.state=NSControlStateValueOn;[toggle sendAction:toggle.action to:ui];}Require(client.applies==0&&![[NSFileManager defaultManager]fileExistsAtPath:ui.settingsPath],@"Toggles only stage the scope");
    ui.systemProxySettings=^NSDictionary *{return @{@"SOCKSEnable":@1,@"SOCKSProxy":@"localhost",@"SOCKSPort":@1080};};[ui readSystemProxy:nil];
    Require([ui.proxyField.stringValue isEqual:@"socks5://127.0.0.1:1080"]&&probes==0&&client.applies==0,@"System import changes only the draft and normalizes local addresses");
    ui.systemProxySettings=^NSDictionary *{return @{@"ProxyAutoConfigEnable":@1};};[ui readSystemProxy:nil];Require(ui.feedbackError&&[ui.feedback containsString:@"PAC"]&&[ui.proxyField.stringValue hasSuffix:@":1080"],@"Unsupported PAC preserves the draft");
    [ui detectProxies:nil];ProbeSettles(ui);Require(discoveries==1&&client.applies==0&&[ui.proxyField.stringValue hasSuffix:@":1080"],@"Explicit one-result discovery fills without applying");
    ui.discovery=^NSArray *(NSArray *ports){return @[@"http://127.0.0.1:7890",@"socks5://127.0.0.1:7897"];};[ui detectProxies:nil];ProbeSettles(ui);
    Require(!ui.candidates.hidden&&ui.candidates.numberOfItems==3&&[ui.proxyField.stringValue hasSuffix:@":1080"],@"Multiple discoveries require a choice instead of silently replacing the address");
    [ui.candidates selectItemAtIndex:2];[ui.candidates sendAction:ui.candidates.action to:ui];Require([ui.proxyField.stringValue hasSuffix:@":7897"],@"Choosing a detected endpoint stages that exact address");
    [ui testProxy:nil];ProbeSettles(ui);Require(probes==1&&!ui.feedbackError&&client.applies==0,@"Protocol testing is explicit and does not enable anything");
    ui.proxyField.stringValue=@"http://example.com:8080";[ui testProxy:nil];Require(probes==1&&ui.feedbackError,@"Remote endpoints are rejected before probing");ui.proxyField.stringValue=@"socks5://127.0.0.1:7897";
    [ui.window makeFirstResponder:ui.proxyField];NSTextView *editor=(NSTextView *)ui.proxyField.currentEditor;NSString *original=editor.string;[editor insertText:@"2" replacementRange:NSMakeRange(editor.string.length,0)];[editor breakUndoCoalescing];
    NSEvent *undo=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:ui.window.windowNumber context:nil characters:@"z" charactersIgnoringModifiers:@"z" isARepeat:NO keyCode:6];Require([ui.window performKeyEquivalent:undo]&&[editor.string isEqual:original],@"The native endpoint editor retains Cmd+Z");[ui.window makeFirstResponder:nil];
    client.failApply=YES;[ui applyProxy:nil];Require(![NSFileManager.defaultManager fileExistsAtPath:ui.settingsPath],@"A rejected apply cannot persist the draft as applied");client.failApply=NO;
    client.wrongStatus=YES;[ui applyProxy:nil];Require(![NSFileManager.defaultManager fileExistsAtPath:ui.settingsPath]&&ui.feedbackError,@"A running status for the wrong configuration is not confirmation");client.wrongStatus=NO;
    [ui applyProxy:nil];Require([client.receivedPaths isEqual:paths]&&[ProxyReadJSON(ui.settingsPath)[@"applications"]count]==3,@"One confirmed apply sends all selected apps and only then persists the new transparent form");
    Require([[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"configuration.json"]]isEqual:legacy],@"The old environment proxy profile remains intact");
    for(NSTextField *label in ui.appStatusLabels)Require([label.stringValue isEqual:@"运行中，已应用代理。"],@"Confirmed exact scope marks each app applied");
    NSUInteger applies=client.applies;NSData *savedState=[NSData dataWithContentsOfFile:ui.settingsPath];
    ui.applicationToggles[0].state=NSControlStateValueOff;[ui editScope:nil];Require([ui.appStatusLabels[0].stringValue containsString:@"已应用代理；关闭修改待应用"]&&client.applies==applies,@"An off draft preserves the currently applied status until Apply");ui.applicationToggles[0].state=NSControlStateValueOn;
    ui.proxyField.stringValue=@"socks5://127.0.0.1:8888";[ui refresh];Require([ui.appStatusLabels[0].stringValue containsString:@"配置修改待应用"],@"Changing the upstream does not misreport the currently active configuration");ui.proxyField.stringValue=@"socks5://127.0.0.1:7897";
    client.status=@{@"phase":@"running",@"proxyURL":ui.proxyField.stringValue,@"applicationPaths":@[paths[0]]};[ui refresh];Require([ui.appStatusLabels[0].stringValue isEqual:@"运行中，已应用代理。"]&&[ui.appStatusLabels[1].stringValue containsString:@"暂未应用代理"],@"Actual active membership overrides staged and saved scope");
    client.status=@{@"phase":@"running",@"applicationPaths":@[@42]};[ui refresh];Require([ui.appStatusLabels[0].stringValue containsString:@"尚未确认"],@"Malformed active paths cannot mark apps applied or unapplied");
    client.status=@{@"phase":@"unpaired",@"message":@"尚未允许 CoFish 控制"};[ui refresh];Require(!ui.authorizeButton.hidden&&[ui.appStatusLabels[0].stringValue containsString:@"待确认"],@"Protected status is unknown and offers explicit authorization instead of reporting off");
    client.authorizedStatus=@{@"phase":@"running",@"proxyURL":ui.proxyField.stringValue,@"applicationPaths":paths};[ui authorizeStatus:nil];Require(client.authorizations==1&&client.applies==applies&&ui.authorizeButton.hidden&&[[NSData dataWithContentsOfFile:ui.settingsPath]isEqual:savedState],@"Authorizing status never applies or saves staged configuration");
    client.lastError=@"fixture disconnected";[ui refresh];Require([ui.appStatusLabels[0].stringValue containsString:@"暂不能确认"]&&[ui.statusImage.contentTintColor isEqual:NSColor.secondaryLabelColor],@"A failed read never leaves a green successful status");client.lastError=nil;[ui refresh];
    for(NSString *appearance in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]) {
        ui.window.appearance=[NSAppearance appearanceNamed:appearance];[ui refresh];TargetBounds(ui.window.contentView,ui.window);
        NSString *capture=NSProcessInfo.processInfo.environment[@"COFISH_PROXY_CAPTURE_DIR"];if(capture.length){NSView *view=ui.window.contentView;NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];[view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];[[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:[capture stringByAppendingPathComponent:[appearance stringByAppendingString:@".png"]] atomically:YES];}
    }
    for(NSSwitch *toggle in ui.applicationToggles)toggle.state=NSControlStateValueOff;ui.proxyField.stringValue=@"bad";[ui applyProxy:nil];Require(!client.receivedPaths.count&&[ProxyReadJSON(ui.settingsPath)[@"applications"]count]==0&&[ProxyReadJSON(ui.settingsPath)[@"proxy_url"]hasPrefix:@"socks5://"],@"Applying all switches off stops the proxy and retains the last valid address");
    dispatch_semaphore_t wait=dispatch_semaphore_create(0);ui.discovery=^NSArray *(NSArray *ports){dispatch_semaphore_wait(wait,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC));return @[@"http://127.0.0.1:1111"];};[ui detectProxies:nil];[ui.window performClose:nil];dispatch_semaphore_signal(wait);PumpFor(.1);Require(![ui.proxyField.stringValue hasSuffix:@":1111"]&&!ui.appLaunchObserver&&!ui.appTerminateObserver,@"Closing the window discards late discovery results and app observations");
    [ui dispose];[NSFileManager.defaultManager removeItemAtPath:root error:nil];
    NSLog(@"PASS: three switch sections; legacy migration; staged apply; explicit local reads/probes; multiple candidates; failures and all-off; Cmd+Z; light/dark bounds; late-result isolation; no real app or networking changes");return 0;
}}
