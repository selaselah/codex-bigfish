// Real native settings + bundled-runtime lifecycle, with fake Codex/state only.
#import <Cocoa/Cocoa.h>
#import "FishCodexSetup.m"
#include <signal.h>
static void Require(BOOL value,NSString *message){if(!value){NSLog(@"FAIL: %@",message);exit(1);}}
static void PumpFor(double seconds){NSDate *end=[NSDate dateWithTimeIntervalSinceNow:seconds];while(end.timeIntervalSinceNow>0)[NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:MIN(.02,end.timeIntervalSinceNow)]];}
static BOOL WaitFor(BOOL (^test)(void),double timeout){NSDate *end=[NSDate dateWithTimeIntervalSinceNow:timeout];while(end.timeIntervalSinceNow>0){if(test())return YES;PumpFor(.05);}return test();}
static NSDictionary *Read(NSString *path){NSData *data=[NSData dataWithContentsOfFile:path];return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;}
static void CheckVisibleLayout(NSView *view,NSWindow *window) {
    if(view.hiddenOrHasHiddenAncestor)return;
    if([view isKindOfClass:NSButton.class]||[view isKindOfClass:NSTextField.class]) {
        NSRect rect=[view convertRect:view.bounds toView:window.contentView];
        Require(NSContainsRect(window.contentView.bounds,rect),@"Every visible control and message stays inside the compact window");
        Require(NSContainsRect(view.visibleRect,view.bounds),@"No ancestor clips the visible control bounds; unclipped AppKit visibleRect may extend beyond its own bounds");
    }
    for(NSView *child in view.subviews)CheckVisibleLayout(child,window);
}
static void CheckActions(FishCodexSetupController *controller,BOOL connected) {
    Require(controller.connectButton.hidden==connected&&controller.disconnectButton.hidden!=connected,@"Only the appropriate Connect or Disconnect action is visible");
    Require(!controller.refreshButton.hidden&&controller.refreshButton.image&&controller.refreshButton.title.length==0&&[controller.refreshButton.accessibilityLabel isEqualToString:@"刷新状态"],@"Refresh is icon-only with an accessible label");
    [controller.window.contentView layoutSubtreeIfNeeded];CheckVisibleLayout(controller.window.contentView,controller.window);
}
int main(int argc,const char **argv){@autoreleasepool{
    Require(argc==3,@"Pass an isolated fixture directory and assembled payload");
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSString *root=[[NSString stringWithUTF8String:argv[1]] stringByAppendingPathComponent:@(NSProcessInfo.processInfo.processIdentifier).stringValue];
    NSString *payload=[NSString stringWithUTF8String:argv[2]],*home=[root stringByAppendingPathComponent:@"Codex data"],*state=[root stringByAppendingPathComponent:@"State data"];
    [NSFileManager.defaultManager createDirectoryAtPath:[home stringByAppendingPathComponent:@"sessions"] withIntermediateDirectories:YES attributes:nil error:nil];
    FishCodexSetupController *controller=[[FishCodexSetupController alloc]initWithStateDirectory:state payload:payload codexHome:home legacyHome:root];
    [controller start];NSWindow *window=controller.window;
    Require(window.visible&&[window.title isEqualToString:@"连接 Codex"]&&window.level==NSNormalWindowLevel&&!window.parentWindow,@"First launch shows a normal independent onboarding window");
    Require(!controller.observer&&![controller.preferences[@"enabled"] boolValue],@"First launch does not read chats or enable observation before Connect");
    Require(controller.connectButton.enabled&&!controller.connectButton.hidden&&controller.disconnectButton.hidden&&controller.runtimeAvailable,@"Offline runtime/source checks expose a real connection action");
    [window.contentView layoutSubtreeIfNeeded];NSStackView *content=window.contentView.subviews.firstObject;
    Require(content.arrangedSubviews.count==4,@"Compact settings has purpose header, two local-only/lifetime assurances, editable path and connection group");
    for(NSView *view in content.arrangedSubviews){NSRect rect=[view convertRect:view.bounds toView:window.contentView];Require(NSContainsRect(window.contentView.bounds,rect),@"Every setup control fits inside the native window without clipping");}
    Require(window.contentView.frame.size.width==500&&window.contentView.frame.size.height==320,@"Compact window replaces oversized diagnostic layout");
    Require(controller.detailLabel.hidden,@"Normal disconnected state has no diagnostic paragraph");CheckActions(controller,NO);
    NSString *oldPath=controller.codexHome;controller.codexHome=[home stringByAppendingPathComponent:@"A deliberately long custom source directory that requires middle truncation without hiding Change"];[controller refresh];CheckActions(controller,NO);Require(controller.detailLabel.stringValue.length>0&&!controller.pathButton.hidden,@"Invalid long path keeps correction action and useful inline explanation");controller.codexHome=oldPath;[controller refresh];
    if(@available(macOS 27.0,*)){Require(controller.pathGroup.cornerConfiguration&&controller.connectionGroup.cornerConfiguration,@"Grouped surfaces adopt native concentric corner configuration");}
    [controller connect:nil];[controller connect:nil];
    Require(WaitFor(^BOOL{[controller refresh];return [controller.statusLabel.stringValue isEqualToString:@"已连接"];},8),@"Explicit connect starts exactly one bundled offline observer and waits for its matching fresh heartbeat");
    pid_t first=controller.observer.processIdentifier;
    NSDictionary *heartbeat=Read([state stringByAppendingPathComponent:@"codex-observer.json"]);
    Require([heartbeat[@"pid"] intValue]==first&&[heartbeat[@"run_id"] isEqualToString:controller.runID],@"Ready status uses own PID/run ID, not stale data from another observer");
    Require([Read([state stringByAppendingPathComponent:@"cofish-integration.json"])[@"enabled"] boolValue],@"Connection opt-in persists privately");
    CheckActions(controller,YES);Require(controller.detailLabel.hidden,@"Connected state shows status without a redundant runtime/count paragraph");
    for(NSString *name in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]){window.appearance=[NSAppearance appearanceNamed:name];[controller refresh];CheckActions(controller,YES);}window.appearance=nil;
    [controller.refreshButton performClick:nil];Require(controller.observer.processIdentifier==first,@"Refresh checks status without restarting or duplicating the reader");
    [window performClose:nil];PumpFor(.2);Require(controller.observer.running,@"Closing settings does not stop the app-owned connection");
    [controller show];Require(controller.window==window&&controller.observer.processIdentifier==first,@"Reopen reuses window and observer without duplicate readers");
    [controller disconnect:nil];Require([controller.statusLabel.stringValue isEqualToString:@"正在断开…"],@"Disconnect progress is distinct from connection progress");Require(WaitFor(^BOOL{return !controller.busy;},5),@"Disconnect completes without blocking native UI");
    Require(!controller.observer&&![controller.preferences[@"enabled"] boolValue],@"Disconnect stops the owned child and disables auto-connect");CheckActions(controller,NO);
    Require(![NSFileManager.defaultManager fileExistsAtPath:[root stringByAppendingPathComponent:@"Library/LaunchAgents/local.desktop.bigfatbluefish.codex-observer.plist"]],@"Fresh app connection installs no background LaunchAgent");
    [controller connect:nil];Require(WaitFor(^BOOL{[controller refresh];return [controller.statusLabel.stringValue isEqualToString:@"已连接"];},8),@"Reconnect repairs the connection");
    NSTask *owned=controller.observer;[controller dispose];Require(WaitFor(^BOOL{return !owned.running;},5),@"App teardown stops only its own observer");
    FishCodexSetupController *restored=[[FishCodexSetupController alloc]initWithStateDirectory:state payload:payload codexHome:home legacyHome:root];[restored start];
    Require(!restored.window,@"Already-seen first-run guide does not reopen on app restart");
    Require(WaitFor(^BOOL{return restored.observer.running&&[Read([state stringByAppendingPathComponent:@"codex-observer.json"])[@"run_id"] isEqualToString:restored.runID];},8),@"Authorized connection restores on app restart from bundled paths");
    [restored show];
    NSData *broken=[NSJSONSerialization dataWithJSONObject:@{@"run_id":NSNull.null,@"pid":NSNull.null,@"updated_at":NSNull.null} options:0 error:nil];
    [broken writeToFile:[state stringByAppendingPathComponent:@"codex-observer.json"] atomically:YES];[restored refresh];
    Require(![restored.statusLabel.stringValue isEqualToString:@"已连接"],@"Malformed heartbeat cannot claim a healthy connection or crash settings");
    [restored disconnect:nil];Require(WaitFor(^BOOL{return !restored.busy;},5),@"Restored connection disconnects cleanly");[restored dispose];
    FishCodexSetupController *missing=[[FishCodexSetupController alloc]initWithStateDirectory:[root stringByAppendingPathComponent:@"missing-state"] payload:payload codexHome:[root stringByAppendingPathComponent:@"not-installed"] legacyHome:root];[missing start];
    Require(!missing.connectButton.enabled&&!missing.observer,@"Missing Codex path is diagnosed before any listener starts");[missing dispose];
    FishCodexSetupController *bundleMissing=[[FishCodexSetupController alloc]initWithStateDirectory:[root stringByAppendingPathComponent:@"missing-bundle-state"] payload:[root stringByAppendingPathComponent:@"missing-payload"] codexHome:home legacyHome:root];[bundleMissing start];
    Require(!bundleMissing.connectButton.enabled&&[bundleMissing.statusLabel.stringValue containsString:@"组件"],@"Incomplete application reports bundled-component failure honestly");[bundleMissing dispose];
    NSLog(@"PASS: compact native purpose/privacy/path/state groups; macOS27 concentric corners/light-dark bounds; exclusive Connect-Disconnect/icon-only Refresh; first-run opt-in/offline runtime check/explicit connect/current PID heartbeat/repeat guard/close-reopen/disconnect/no LaunchAgent/reconnect/app teardown/restart auto-connect/malformed heartbeat/missing source and payload; isolated fake files only");return 0;
}}
