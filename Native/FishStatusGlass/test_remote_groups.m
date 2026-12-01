#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.task-manager"
static NSURL *groupsOpenedURL;
static BOOL GroupsOpenURL(NSURL *url){groupsOpenedURL=url;return YES;}
#define FISH_TASK_OPEN_URL(url) GroupsOpenURL(url)
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main

static NSString *GroupID(NSInteger value) {return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)value];}
static NSDictionary *GroupTask(NSInteger n,NSString *host,NSString *project,NSString *name) {
    return @{@"session_id":GroupID(n),@"chat_id":GroupID(n),@"source_chat_id":[host isEqualToString:@"local"]?GroupID(n):GroupID(1),@"host_id":host,@"host_name":[host isEqualToString:@"local"]?@"本机":@"开发机 A",
        @"project_id":project,@"project_name":name,@"turn_id":@"turn1",@"state":@"working",@"title":[NSString stringWithFormat:@"分组任务 %ld",(long)n],@"summary":@"正在处理",
        @"expires_at":@(NSDate.date.timeIntervalSince1970+3600)};
}
static void PublishGroups(NSArray *tasks) {
    NSArray *hosts=@[@{@"host_id":@"local",@"host_name":@"本机",@"status":@"connected"},@{@"host_id":@"ssh:alpha",@"host_name":@"开发机 A",@"status":@"connected"},@{@"host_id":@"ssh:beta",@"host_name":@"构建机 B",@"status":@"disconnected"}];
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks,@"hosts":hosts} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
}
static void CheckRemoteBoundary(FishTaskManagerController *manager) {
    NSView *root=manager.window.contentView;CAShapeLayer *mask=manager.surfaceBoundary;NSRect face=manager.surface.frame;
    Require(!manager.window.hasShadow&&root.layer.mask==mask&&mask.path&&NSEqualRects(mask.frame,root.bounds),@"The Remote composite has a current boundary while native window shadow remains disabled");
    Require(manager.surface.superview==root&&!manager.surface.clipsToBounds&&!manager.surface.layer.masksToBounds&&NSEqualRects(face,NSInsetRect(root.bounds,12,12)),@"Keep the original glass face/frame and uncut native backing; only bound the final outer halo");
    CGFloat pixel=1/(manager.window.backingScaleFactor?:1);
    NSPoint sides[]={NSMakePoint(NSMinX(face),NSMidY(face)),NSMakePoint(NSMaxX(face),NSMidY(face)),NSMakePoint(NSMidX(face),NSMinY(face)),NSMakePoint(NSMidX(face),NSMaxY(face))};
    NSPoint outside[]={NSMakePoint(NSMinX(face)-4*pixel,NSMidY(face)),NSMakePoint(NSMaxX(face)+4*pixel,NSMidY(face)),NSMakePoint(NSMidX(face),NSMinY(face)-4*pixel),NSMakePoint(NSMidX(face),NSMaxY(face)+4*pixel)};
    for(NSUInteger i=0;i<4;i++)Require(CGPathContainsPoint(mask.path,NULL,sides[i],NO)&&!CGPathContainsPoint(mask.path,NULL,outside[i],NO),@"All four authored glass edges survive while the outward halo is excluded");
    CGPoint centers[]={CGPointMake(NSMaxX(face)-24,NSMaxY(face)-24),CGPointMake(NSMinX(face)+24,NSMaxY(face)-24),CGPointMake(NSMinX(face)+24,NSMinY(face)+24),CGPointMake(NSMaxX(face)-24,NSMinY(face)+24)};
    for(NSUInteger q=0;q<4;q++)for(NSUInteger j=0;j<=8;j++){CGFloat angle=(q+j/8.0)*M_PI_2;CGPoint edge=CGPointMake(centers[q].x+24*cos(angle),centers[q].y+24*sin(angle));Require(CGPathContainsPoint(mask.path,NULL,edge,NO),@"The complete authored round rim lies inside the boundary, with no inward shrink");}
    Require(!mask.shouldRasterize&&!mask.animationKeys.count,@"No stale rasterized glass or implicit boundary animation is introduced");
}
static void CheckHostTabLabels(FishTaskManagerController *manager) {
    NSUInteger named=0;
    for(NSUInteger i=0;i<manager.displayedHosts.count;i++) {
        NSDictionary *host=manager.displayedHosts[i];BOOL selected=[host[@"host_id"]isEqual:manager.selectedHost];
        NSString *name=host[@"host_name"],*label=[manager.tabs labelForSegment:i];
        Require([manager.tabs imageForSegment:i]&&[[manager.tabs imageForSegment:i].accessibilityDescription isEqual:name]&&[[manager.tabs toolTipForSegment:i]isEqual:name],@"Every environment has its own symbol plus its full name for accessibility and tooltip");
        Require(selected?label.length>0:label.length==0,@"Only the selected environment shows text; other tabs keep their icons");
        if(label.length)named++;
        Require(selected?[manager.tabs widthForSegment:i]<=156:[manager.tabs widthForSegment:i]==32,@"Icon tabs stay compact and the selected label has a bounded width");
    }
    Require(named==1,@"Host changes never leave labels on two selected-looking tabs");
}
int main(int argc,const char **argv) {@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:argc>1?NSApplicationActivationPolicyAccessory:NSApplicationActivationPolicyProhibited];
    if(argc>1)[NSApp finishLaunching];
    [AppearancePreferences() removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    Require(!RemoteViewerSelected(),@"Bubble cards are the default Dock app");
    [AppearancePreferences() setBool:NO forKey:@"taskManagerEnabled"]; // Retired saved preference must not opt users out.
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.remote-groups"];
    permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *window=[[NSWindow alloc]initWithContentRect:NSMakeRect(920,500,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];window.title=@"CoFish";[window orderFront:nil];
    NSMutableArray *tasks=[@[
        GroupTask(1,@"local",@"p1",@"CoFish"),GroupTask(2,@"local",@"p2",@"Other project"),GroupTask(3,@"local",@"p1",@"CoFish"),
        GroupTask(11,@"ssh:alpha",@"p1",@"CoFish"),GroupTask(12,@"ssh:alpha",@"p2",@"Remote project")]mutableCopy];
    PublishGroups(tasks);FishGlassStatusUpdate("工作中 · 5 项","working");
    if(argc>1&&strcmp(argv[1],"--preview")==0) {
        FishMenuBarController *previewSettings=[FishMenuBarController new];[previewSettings openSettings:nil];
        NSLog(@"PREVIEW: fresh isolated Settings and task manager, no preceding disposed windows");
        [[NSRunLoop currentRunLoop]runUntilDate:[NSDate dateWithTimeIntervalSinceNow:180]];
        [previewSettings dispose];FishGlassStatusDestroy();
        [AppearancePreferences() removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];return 0;
    }
    Require(!RemoteViewerSelected()&&!taskManagerController&&TaskCardsPresent()&&taskPanel.visible,@"Default bubbles remain available with no feature preference or automatic viewer window");
    Require(taskData.count==5&&taskSnapshot.count==5,@"All environments remain in the task/prop snapshot");
    NSRect dock=statusPanel.frame;NSString *snapshot=[taskSnapshot description];
    [overlay.remoteButton performClick:nil];SettleTaskAnimation();
    FishTaskManagerController *manager=taskManagerController;NSWindow *managerWindow=manager.window;
    Require(RemoteViewerSelected()&&managerWindow.visible&&managerWindow.parentWindow==window&&managerWindow.level==window.level&&managerWindow!=taskPanel&&[managerWindow isKindOfClass:NSPanel.class],@"Remote Viewer is a passive glass bubble above the Dock, attached at the pet floating level");
    Require(!taskPanel.visible&&!TaskCardsPresent()&&!tasksExpanded&&!taskAnimationActive&&fabs(NSMidX(dock)-NSMidX(statusPanel.frame))<.01&&fabs(NSMinY(dock)-NSMinY(statusPanel.frame))<.01,@"Direct replacement suppresses desktop cards and keeps the draggable status Dock anchored");
    Require(taskData.count==5&&taskSnapshot.count==5&&[snapshot isEqualToString:taskSnapshot.description]&&!completedAcknowledgements.count,@"Opening changes presentation only, never the full snapshot/read state");
    Require(manager.tabs.segmentCount==3&&manager.rows.count==3&&manager.headings.count==2,@"Independent window shows local/remote Tabs and local project groups");
    Require(manager.hostScroll.superview==overlay.toolContent&&[window.accessibilityChildren containsObject:manager.tabs]&&![manager.hostScroll isDescendantOf:manager.body],@"Local/remote tabs are accessible toolbar tools rather than a duplicate header inside the list");
    Require(NSWidth(manager.hostScroll.contentView.bounds)>=NSWidth(manager.hostDocument.bounds)-1,@"A small set of machine tabs fits the toolbar rather than hiding the remote icons beyond the avatar width");
    if(@available(macOS 27.0,*))Require(manager.tabs.role==NSSegmentedControlRoleTabs&&manager.tabs.segmentStyle==NSSegmentStyleAutomatic,@"Environment selection uses the native page-tab role, not separated action-button styling");
    else Require(manager.tabs.segmentStyle==NSSegmentStyleTexturedRounded,@"Older macOS retains a single grouped page selector instead of separated action buttons");
    CheckHostTabLabels(manager);
    CheckRemoteBoundary(manager);
    Require(NSHeight(manager.window.frame)<520&&NSHeight(manager.window.frame)>=180,@"A short List fits its content instead of retaining the tall bubble-card canvas");
    [managerWindow setContentSize:NSMakeSize(420,300)];[manager layoutContent];CheckRemoteBoundary(manager);
    for(FishManagerRow *row in manager.rows.allValues) {
        Require([row.superview isKindOfClass:FishManagerGroup.class]&&NSContainsRect(row.superview.bounds,row.frame)&&NSContainsRect(manager.document.bounds,[manager.document convertRect:row.bounds fromView:row])&&NSHeight(row.frame)==44&&!row.glass&&!row.backdrop&&!row.liquidGlass,@"Minimum-size window keeps compact, flat List rows inside their project group and document without per-task glass");
        Require(NSMaxX(row.titleLabel.frame)<NSMinX(row.dismissSurface.frame)&&NSContainsRect(row.bounds,row.hideSessionSurface.frame)&&NSContainsRect(row.bounds,row.titleLabel.frame)&&NSContainsRect(row.bounds,row.messageLabel.frame),@"Narrow List rows keep both text lines and hover actions readable without overlap");
        Require(row.dismissSurface==row.dismissButton&&row.hideSessionSurface==row.hideSessionButton,@"List actions use inline native controls, without nested glass lenses");
    }
    FishManagerRow *first=manager.rows[GroupID(1)],*second=manager.rows[GroupID(3)];
    Require(first.superview==second.superview&&first.superview!=manager.rows[GroupID(2)].superview&&manager.projectGroups.count==2,@"Each project owns one shared rounded surface");
    Require(first.superview.layer.cornerRadius==16&&first.superview.layer.masksToBounds&&first.layer.cornerRadius==0&&second.layer.cornerRadius==0,@"Only the outer project group rounds and clips its flat rows");
    FishManagerGroup *tintedGroup=(FishManagerGroup *)first.superview;[tintedGroup updateLayer];
    Require(CGColorGetAlpha(tintedGroup.layer.backgroundColor)>0&&CGColorGetAlpha(tintedGroup.layer.backgroundColor)<.2&&tintedGroup.layer.borderWidth<=.5,@"The shared project backing has a light translucent tint and fine rim, with no opaque plate covering the glass");
    if(@available(macOS 26.0,*))Require([manager.surface isKindOfClass:NSGlassEffectView.class]&&((NSGlassEffectView *)manager.surface).style==NSGlassEffectViewStyleRegular&&((NSGlassEffectView *)manager.surface).contentView==manager.body,@"All translucent rows still sit inside the live native Regular glass content hierarchy");
    Require(fabs(NSMinY(second.frame)-NSMaxY(first.frame))<.01&&!first.separator.hidden&&second.separator.hidden&&NSMinX(first.separator.frame)==28&&NSWidth(first.bounds)-NSMaxX(first.separator.frame)==16,@"Same-project rows are contiguous with an inset internal divider, not spaced pills");
    Require(NSHeight(manager.rows[GroupID(2)].superview.bounds)==44&&manager.rows[GroupID(2)].separator.hidden,@"A one-session project uses the same rounded group without a trailing separator");
    [managerWindow setContentSize:NSMakeSize(620,520)];[manager layoutContent];CheckRemoteBoundary(manager);
    Require([overlay.disclosureButton.accessibilityLabel isEqualToString:@"收起 Remote Viewer"]&&[overlay.disclosureButton.accessibilityValue isEqualToString:@"Remote Viewer 工具"],@"Status action identifies the new app instead of fold/unfold");
    manager.tabs.selectedSegment=1;[manager selectHost:manager.tabs];
    Require([manager.selectedHost isEqualToString:@"ssh:alpha"]&&manager.rows.count==2&&manager.headings.count==2,@"Remote tab filters only its anchored bubble and separates project groups");
    Require(NSWidth(manager.hostScroll.contentView.bounds)>=NSWidth(manager.hostDocument.bounds)-1,@"Selecting a remote label keeps the local and other remote icons in reach");
    CheckHostTabLabels(manager);
    NSString *longName=@"研发🧑🏽‍💻远程构建机器 Alpha 长名称";
    NSMutableArray *renamedHosts=[manager.displayedHosts mutableCopy];NSMutableDictionary *renamed=[renamedHosts[1]mutableCopy];renamed[@"host_name"]=longName;renamedHosts[1]=renamed;
    NSData *renamedPayload=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks,@"hosts":renamedHosts} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:renamedPayload encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
    CheckHostTabLabels(manager);NSString *shortName=[manager.tabs labelForSegment:1];
    Require([shortName hasSuffix:@"…"]&&[[manager.tabs toolTipForSegment:1]isEqual:longName]&&[manager.selectedHost isEqual:@"ssh:alpha"],@"A long selected host name truncates visually while its full name and identity survive refresh");
    NSString *prefix=[shortName substringToIndex:shortName.length-1];
    Require([longName hasPrefix:prefix]&&[longName rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,prefix.length)].length==prefix.length,@"Truncation never splits an emoji or another composed character");
    Require([shortName sizeWithAttributes:@{NSFontAttributeName:manager.tabs.font}].width+40<=[manager.tabs widthForSegment:1]+.01,@"The selected icon and truncated label have reserved space rather than clipping under the tools");
    PublishGroups(tasks);CheckHostTabLabels(manager);
    Require(NSIntersectsRect(manager.hostScroll.contentView.bounds,NSMakeRect([manager.tabs widthForSegment:0]+4,0,[manager.tabs widthForSegment:1],32)),@"Selected remote remains reachable in the horizontally constrained toolbar");
    FishManagerRow *remoteRow=manager.rows[GroupID(11)];
    [remoteRow showHover:YES];Require(!remoteRow.dismissSurface.hidden&&!remoteRow.hideSessionSurface.hidden&&[remoteRow.dismissButton.accessibilityLabel isEqual:@"快捷发送消息"]&&[remoteRow.hideSessionButton.accessibilityLabel isEqual:@"查看"],@"Directory hover exposes reply/View rather than notification close/hide");
    [remoteRow showHover:NO];Require(remoteRow.dismissSurface.hidden&&remoteRow.hideSessionSurface.hidden,@"Row controls hide on mouse exit");
    [tasks addObject:GroupTask(4,@"local",@"p1",@"CoFish")];PublishGroups(tasks);
    Require([manager.selectedHost isEqualToString:@"ssh:alpha"]&&manager.rows.count==2&&taskData.count==6,@"New work on another host never steals selected environment or drops props");
    NSMutableArray *many=[tasks mutableCopy];for(NSInteger i=30;i<50;i++)[many addObject:GroupTask(i,@"local",@"p1",@"CoFish")];PublishGroups(many);
    manager.tabs.selectedSegment=0;[manager selectHost:manager.tabs];[manager.scroll.contentView scrollToPoint:NSMakePoint(0,200)];
    CheckHostTabLabels(manager);
    manager.tabs.selectedSegment=1;[manager selectHost:manager.tabs];manager.tabs.selectedSegment=0;[manager selectHost:manager.tabs];
    Require(fabs(NSMinY(manager.scroll.contentView.bounds)-200)<.01,@"Long project lists retain their own scroll offset when switching environments");
    PublishGroups(tasks);
    manager.tabs.selectedSegment=2;[manager selectHost:manager.tabs];
    Require(manager.rows.count==0&&!manager.emptyLabel.hidden&&[manager.emptyLabel.stringValue isEqualToString:@"远程环境未连接"],@"Offline environment has an honest, noninteractive empty state");
    NSMutableArray *controlHosts=[manager.displayedHosts mutableCopy];[controlHosts addObject:@{@"host_id":@"remote-control:env_fixture",@"host_name":@"远程测试机",@"status":@"unsupported"}];
    NSData *controlPayload=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks,@"hosts":controlHosts} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:controlPayload encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
    Require(manager.tabs.segmentCount==4,@"A saved Remote Control host is a real tab even without active tasks or chats");
    manager.tabs.selectedSegment=3;[manager selectHost:manager.tabs];CheckHostTabLabels(manager);
    Require([manager.selectedHost isEqual:@"remote-control:env_fixture"]&&manager.rows.count==0&&[manager.emptyLabel.stringValue isEqual:@"远程会话数据格式暂不兼容"]&&taskSnapshot.count==6,@"Incompatible data is explicit without blaming the app build or faking an empty directory");
    controlHosts[3]=@{@"host_id":@"remote-control:env_fixture",@"host_name":@"远程测试机",@"status":@"loaded_only"};
    controlPayload=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks,@"hosts":controlHosts} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:controlPayload encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
    Require([manager.emptyLabel.stringValue isEqual:@"请先在 Codex 中打开远程聊天"],@"A read-only loaded-chat stream never claims to enumerate all stored remote history");
    PublishGroups(tasks);
    CloseTaskManager();SettleTaskAnimation();Require(!managerWindow.visible&&RemoteViewerSelected()&&!taskPanel.visible,@"Closing the app window does not disable it or revive default cards");
    Require(!manager.hostScroll.hidden&&[window.accessibilityChildren containsObject:manager.tabs],@"Environment switching stays available while the Remote list is collapsed");
    manager.tabs.selectedSegment=0;[manager.tabs sendAction:manager.tabs.action to:manager.tabs.target];SettleTaskAnimation();
    Require(managerWindow.visible&&[manager.selectedHost isEqual:@"local"]&&manager.rows.count==4&&!taskPanel.visible,@"A native toolbar segment action switches host and reopens only the Remote list");
    CloseTaskManager();SettleTaskAnimation();
    [overlay.disclosureButton performClick:nil];Require(managerWindow.visible&&taskManagerController==manager&&!taskPanel.visible,@"Dock reopens the same anchored bubble without the legacy fold cycle");
    FishGlassStatusShowTask(GroupID(11).UTF8String);
    CheckHostTabLabels(manager);
    Require([manager.selectedHost isEqualToString:@"ssh:alpha"]&&[manager.selectedTask isEqualToString:GroupID(11)]&&manager.rows[GroupID(11)].layer.borderWidth>0,@"Cooker selection opens the app and reveals the right environment/task");
    Require(!completedAcknowledgements.count&&!groupsOpenedURL&&taskData.count==6,@"Selecting a cooker never navigates Codex or acknowledges a task");
    [manager.rows[GroupID(11)] openTask:nil];
    NSURLComponents *opened=[NSURLComponents componentsWithURL:groupsOpenedURL resolvingAgainstBaseURL:NO];
    Require([opened.path isEqualToString:[@"/" stringByAppendingString:GroupID(1)]]&&[opened.queryItems.firstObject.value isEqualToString:@"ssh:alpha"]&&managerWindow.visible,@"Working task navigation retains raw UUID/hostId without collapsing or closing the app");
    NSMutableDictionary *done=[tasks.lastObject mutableCopy];done[@"state"]=@"complete";done[@"retained"]=@YES;done[@"session_id"]=GroupID(104);tasks[tasks.count-1]=done;PublishGroups(tasks);
    FishGlassStatusShowTask(GroupID(4).UTF8String);FishManagerRow *completedRow=manager.rows[GroupID(4)];Require(completedRow.completed,@"Manager shows retained completion as green");
    [completedRow openTask:nil];Require(!completedAcknowledgements.count&&managerWindow.visible&&!taskPanel.visible,@"Directory View never dismisses the completion bowl/card or closes the viewer");
    Require(fabs(NSMidX(dock)-NSMidX(statusPanel.frame))<.01&&fabs(NSMinY(dock)-NSMinY(statusPanel.frame))<.01&&taskSnapshot.count==6,@"Task management preserves Dock position and the full source snapshot");
    CloseTaskManager();
    FishMenuBarController *settings=[FishMenuBarController new];[settings openSettings:nil];
    Require(settings.hideDockSwitch&&settings.settingsWindow.contentView.bounds.size.height==160,@"Settings returns to the compact appearance-only window with the Dock preference");
    Require(![settings respondsToSelector:NSSelectorFromString(@"toggleTaskManager:")]&&!class_getProperty(FishMenuBarController.class,"taskManagerSwitch"),@"No feature switch or toggle action remains in Settings");
    [settings openTaskManager:nil];
    Require(taskManagerController==manager&&managerWindow.visible&&settings.settingsWindow.visible&&!taskPanel.visible,@"Menu opens the default manager and leaves Settings intact");
    Require([AppearancePreferences() objectForKey:@"taskManagerEnabled"]&&![AppearancePreferences() boolForKey:@"taskManagerEnabled"],@"Retired saved preference is ignored without rewriting user preferences");
    [settings dispose];
    FishGlassStatusDestroy();Require(!taskManagerController&&!taskPanel&&!taskHosts,@"Teardown closes only owned manager and desktop views");[window orderOut:nil];
    [AppearancePreferences() removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    NSLog(@"PASS: Remote Viewer Dock app, bubbles retained, retired preference ignored, no settings switch, Dock entry/drag anchoring, host/project grouping, offline state, sticky selection, cooker routing, View without acknowledgement, close/reopen, all-host snapshots and no legacy card revival");
}}
