#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.project-collapse317"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static NSString *ProjectID(NSInteger n){return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)n];}
static NSMutableDictionary *ProjectTask(NSInteger n,NSString *host,NSString *project){
    return [@{@"session_id":ProjectID(n),@"source_chat_id":ProjectID(n),@"host_id":host,@"host_name":host,
        @"project_id":project,@"project_name":project,@"title":[NSString stringWithFormat:@"聊天%ld",(long)n],@"summary":@"公开进度",@"state":@"working",@"turn_id":@"one",@"expires_at":@(NSDate.date.timeIntervalSince1970+3600)}mutableCopy];
}
static void ProjectPublish(NSArray *tasks){
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks,@"hosts":@[@{@"host_id":@"local",@"host_name":@"本机"},@{@"host_id":@"ssh:fixture",@"host_name":@"远程"}]} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
}
int main(void){@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.project-collapse317.notifications"];permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(600,350,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";[pet orderFront:nil];
    NSArray *items=@[ProjectTask(1,@"local",@"项目A"),ProjectTask(2,@"local",@"项目B"),ProjectTask(3,@"local",@"项目A"),ProjectTask(11,@"ssh:fixture",@"项目A")];
    ProjectPublish(items);FishGlassStatusUpdate("工作中 · 4 项","working");SelectDockPlugin(FishDockRemote);SettleTaskAnimation();
    FishTaskManagerController *manager=taskManagerController;NSButton *header=manager.headings.firstObject;
    FishProjectSummary *summary=((FishProjectHeaderButton *)header).summary;
    FishManagerRow *first=manager.rows[ProjectID(1)],*third=manager.rows[ProjectID(3)];CGFloat expanded=manager.contentHeight;
    NSArray *order=[manager.sessionOrder copy];NSString *snapshot=taskSnapshot.description;
    Require([header.title isEqualToString:@"项目A"]&&[header.accessibilityValue isEqual:@"已展开"],@"Each project exposes a native header button and expanded state");
    Require(summary.hidden,@"Expanded projects do not repeat their row statuses in a header badge");
    [header performClick:nil];
    Require(first.hidden&&third.hidden&&!manager.rows[ProjectID(2)].hidden&&first.button.accessibilityHidden&&manager.rows.count==3&&manager.contentHeight==expanded-88,@"Collapse hides only the project's two rows and their accessibility targets, retaining the row objects");
    Require([manager.headings.firstObject.accessibilityValue isEqual:@"已折叠"]&&manager.headings.firstObject==header&&manager.emptyLabel.hidden&&manager.presented&&manager.window.visible,@"Collapsed header remains available with a clear reopen action while the viewer stays presented");
    Require(!summary.hidden&&[summary.counts[@"working"]unsignedIntegerValue]==2&&[summary.labels[1].stringValue isEqual:@"2"]&&!summary.icons[1].hidden&&summary.icons[0].hidden&&summary.icons[2].hidden&&summary.icons[3].hidden,@"A collapsed project shows only its nonzero status as symbol plus session count");
    Require(NSContainsRect(header.bounds,summary.frame)&&NSMaxX(summary.frame)==NSWidth(header.bounds)&&NSMaxX([header.cell titleRectForBounds:header.bounds])<=NSMinX(summary.frame)-10,@"Right-aligned counts reserve title space instead of covering the project name");
    NSPoint countPoint=[header.superview convertPoint:NSMakePoint(NSMidX(summary.bounds),NSMidY(summary.bounds)) fromView:summary];
    Require([header hitTest:countPoint]==header&&summary.layer.borderWidth==0&&(!summary.layer.backgroundColor||CGColorGetAlpha(summary.layer.backgroundColor)==0),@"Borderless counts have no background plate and remain part of the project toggle hit target");
    Require([header.accessibilityHelp isEqual:@"工作中 2"],@"The collapsed header describes its counts accessibly without another action");
    items[0][@"state"]=@"waiting";items[0][@"summary"]=@"新的公开消息";ProjectPublish(items);
    Require(first.hidden&&first.waiting&&manager.headings.firstObject==header&&[manager.sessionOrder isEqualToArray:order],@"Waiting/message refresh updates hidden rows without unfolding, reordering or replacing a pressed header");
    Require([summary.counts[@"waiting"]unsignedIntegerValue]==1&&[summary.counts[@"working"]unsignedIntegerValue]==1&&!summary.icons[0].hidden&&!summary.icons[1].hidden&&[header.accessibilityHelp containsString:@"等待回复 1"],@"Counts follow live state changes while the project remains folded");
    manager.tabs.selectedSegment=1;[manager selectHost:manager.tabs];
    Require(!manager.rows[ProjectID(11)].hidden,@"The same project ID on a different machine has independent collapse state");
    [manager.headings.firstObject performClick:nil];Require(manager.rows[ProjectID(11)].hidden,@"Remote project collapses independently");
    Require([((FishProjectHeaderButton *)manager.headings.firstObject).summary.counts[@"working"]unsignedIntegerValue]==1,@"A remote project summary excludes identically named local sessions");
    manager.tabs.selectedSegment=0;[manager selectHost:manager.tabs];Require(manager.rows[ProjectID(1)].hidden,@"Switching machines restores the local collapsed project");
    CloseTaskManager();SettleTaskAnimation();OpenTaskManager(nil);SettleTaskAnimation();Require(manager.rows[ProjectID(1)].hidden,@"Closing/reopening the viewer preserves collapsed projects");
    DisposeTaskManager();OpenTaskManager(nil);SettleTaskAnimation();manager=taskManagerController;
    Require(manager.rows[ProjectID(1)].hidden&&manager.collapsedProjects.count==2,@"Recreated viewer loads saved host/project collapse preferences");
    FishGlassStatusShowTask(ProjectID(11).UTF8String);SettleTaskAnimation();
    Require([manager.selectedHost isEqualToString:@"ssh:fixture"]&&!manager.rows[ProjectID(11)].hidden&&manager.collapsedProjects.count==1,@"An explicit cooker selection expands only its target project and reveals its chat");
    manager.tabs.selectedSegment=0;[manager selectHost:manager.tabs];Require(manager.rows[ProjectID(1)].hidden,@"Explicit reveal leaves other projects collapsed");
    [manager.headings.firstObject performClick:nil];Require(!manager.rows[ProjectID(1)].hidden&&![AppearancePreferences()objectForKey:@"remoteCollapsedProjects"],@"Expanding the last collapsed project removes only the empty collapse preference");
    Require(taskData.count==4&&taskSnapshot.count==4&&!completedAcknowledgements.count&&snapshot.length>0,@"Project controls never change notification counts or acknowledge a conversation");
    FishGlassStatusDestroy();[pet orderOut:nil];[AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    NSLog(@"PASS: project collapse/reopen; hidden row/AX targets; stable header and session identity; message/wait persistence; host scoping; close/recreate preference; explicit cooker reveal; unchanged tasks/read state");
}}
