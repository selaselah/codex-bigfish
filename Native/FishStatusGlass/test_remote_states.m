#import <Cocoa/Cocoa.h>
static NSString *stateCatalogPath;
static BOOL stateReduceMotion;
#define FISH_MANAGER_REDUCE_MOTION() stateReduceMotion
#define FISH_MANAGER_CATALOG_PATH() stateCatalogPath
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.remote-states319"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static NSString *StateID(NSInteger n){return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)n];}
static void StateCatalog(NSArray *chats){NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"chats":chats} options:0 error:nil];Require([data writeToFile:stateCatalogPath atomically:YES],@"Write isolated state catalog");}
static NSMutableDictionary *StateTask(NSInteger n,NSString *state,NSString *turn){return [@{@"session_id":StateID(n),@"title":@"状态聊天",@"state":state,@"turn_id":turn,@"project_id":@"p",@"project_name":@"项目",@"summary":@"最近公开回复",@"expires_at":@(NSDate.date.timeIntervalSince1970+3600)}mutableCopy];}
static void StatePublish(NSArray *tasks){NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks} options:0 error:nil];FishGlassStatusUpdateTasks([[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();}
int main(void){@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.remote-states319.notifications"];permanentlyHiddenSessions=[NSMutableSet new];
    stateCatalogPath=[NSTemporaryDirectory()stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".json"]];
    NSMutableArray *chats=[NSMutableArray new];for(NSInteger n=1;n<=6;n++)[chats addObject:[@{@"session_id":StateID(n),@"source_chat_id":StateID(n),@"title":@"状态聊天",@"project_id":@"p",@"project_name":@"项目",@"summary":@"最近公开回复"}mutableCopy]];
    chats[1][@"display_state"]=@"complete_unread";chats[1][@"display_turn_id"]=@"one";
    chats[2][@"display_state"]=@"complete_read";chats[2][@"display_turn_id"]=@"one";
    chats[5][@"display_state"]=@"complete_read";chats[5][@"display_turn_id"]=@"old";
    StateCatalog(chats);
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(600,350,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";[pet orderFront:nil];
    NSMutableArray *tasks=[@[StateTask(1,@"working",@"one"),StateTask(2,@"complete",@"one"),StateTask(4,@"waiting",@"one"),StateTask(6,@"complete",@"new")]mutableCopy];
    StatePublish(tasks);FishGlassStatusUpdate("工作中 · 4 项","working");SelectDockPlugin(FishDockRemote);SettleTaskAnimation();FishTaskManagerController *manager=taskManagerController;
    NSArray *expected=@[@"working",@"complete_unread",@"idle",@"waiting"];
    NSMutableSet *glyphs=[NSMutableSet new],*fills=[NSMutableSet new];
    for(NSInteger n=1;n<=4;n++) {
        FishManagerRow *row=manager.rows[StateID(n)];[row updateLayer];
        Require([row.displayState isEqualToString:expected[n-1]],@"A read completion returns to idle; working, unread and question states remain distinct");
        Require(!row.glass&&!row.backdrop&&!row.liquidGlass&&((n==1||n==3)?CGColorGetAlpha(row.layer.backgroundColor)==0:CGColorGetAlpha(row.layer.backgroundColor)>0),@"Working and idle keep normal project backgrounds; unread and waiting keep their flat fills");
        NSData *glyph=row.stateImage.image.TIFFRepresentation;Require(glyph.length>0,@"Native status glyph renders");[glyphs addObject:glyph];
        [fills addObject:[NSColor colorWithCGColor:row.layer.backgroundColor]];
    }
    Require(glyphs.count==4&&fills.count==3,@"Four glyphs with shared neutral working/idle background, green unread and blue waiting");
    Require([manager.rows[StateID(3)].stateImage.image.TIFFRepresentation isEqual:manager.rows[StateID(5)].stateImage.image.TIFFRepresentation]&&!manager.rows[StateID(3)].stateColor&&[manager.rows[StateID(3)].messageLabel.stringValue isEqualToString:@"最近公开回复"]&&[manager.rows[StateID(3)].button.accessibilityValue hasPrefix:@"空闲\n"],@"Read completions use the same ordinary idle icon/background/message/accessibility status, not a checkmark");
    FishManagerRow *working=manager.rows[StateID(1)];CALayer *symbol=working.stateImage.symbolLayer;
    CABasicAnimation *rotation=(CABasicAnimation *)[symbol animationForKey:@"workingRotation"];
    Require(!working.stateColor&&[working.stateImage.contentTintColor isEqual:NSColor.secondaryLabelColor]&&rotation&&rotation.duration==1.2&&rotation.repeatCount==HUGE_VALF,@"Working uses a neutral rotating icon instead of orange tint");
    Require(CGPointEqualToPoint(symbol.anchorPoint,CGPointMake(.5,.5))&&CGPointEqualToPoint(symbol.position,CGPointMake(6,6)),@"Symbol rotates about its own center without moving the row or image view");
    CFTimeInterval start=rotation.beginTime;[manager layoutContent];
    Require(((CABasicAnimation *)[symbol animationForKey:@"workingRotation"]).beginTime==start,@"Layout/heartbeat does not restart the working animation");
    Require(symbol.presentationLayer!=nil,@"A real presentation layer is available for the visible symbol");
    CATransform3D before=symbol.presentationLayer.transform;[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.15]];CATransform3D after=symbol.presentationLayer.transform;
    Require(symbol.presentationLayer!=nil&&fabs(before.m11-after.m11)+fabs(before.m12-after.m12)>.01,@"Real presentation-layer frames advance during the rotation");
    NSButton *project=manager.headings.firstObject;[manager toggleProject:project];Require(!working.stateImage.spinning&&![symbol animationForKey:@"workingRotation"],@"Collapsed project stops its working animation");
    FishProjectSummary *summary=((FishProjectHeaderButton *)project).summary;
    Require(!summary.hidden&&[summary.counts[@"waiting"]unsignedIntegerValue]==1&&[summary.counts[@"working"]unsignedIntegerValue]==1&&[summary.counts[@"complete_unread"]unsignedIntegerValue]==2&&[summary.counts[@"idle"]unsignedIntegerValue]==2,@"Folded counts use the same four row states, including read-as-idle and stale-receipt unread");
    for(NSUInteger i=0;i<4;i++)Require(!summary.icons[i].hidden&&!summary.labels[i].hidden&&NSContainsRect(summary.bounds,summary.labels[i].frame)&&NSContainsRect(summary.bounds,summary.icons[i].frame),@"Every nonzero status has its readable icon/count inside the borderless summary");
    Require([summary.icons[1].symbolLayer animationForKey:@"workingRotation"]!=nil,@"The visible working-count icon animates after the hidden row stops");
    NSString *capture=NSProcessInfo.processInfo.environment[@"FISH_PROJECT_SUMMARY_CAPTURE_DIR"];
    if(capture.length){[project displayIfNeeded];NSBitmapImageRep *image=[project bitmapImageRepForCachingDisplayInRect:project.bounds];[project cacheDisplayInRect:project.bounds toBitmapImageRep:image];Require([[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:[capture stringByAppendingPathComponent:@"Collapsed-Four-States.png"] atomically:YES],@"Save the actual native header glyph/count layout");}
    [manager toggleProject:project];Require([symbol animationForKey:@"workingRotation"]!=nil,@"Reopening a project resumes its working icon");
    Require(summary.hidden&&![summary.icons[1].symbolLayer animationForKey:@"workingRotation"],@"Expanding hides the summary and stops its hidden work-count animation");
    CloseTaskManager();Require(!working.stateImage.spinning&&![symbol animationForKey:@"workingRotation"],@"Closing the viewer stops the animation");
    [manager showTask:nil];SettleTaskAnimation();Require([symbol animationForKey:@"workingRotation"]!=nil,@"Showing the viewer resumes working icons");
    stateReduceMotion=YES;[NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];Require(![symbol animationForKey:@"workingRotation"],@"Reduce Motion suppresses the rotation without changing status");
    stateReduceMotion=NO;[NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];Require([symbol animationForKey:@"workingRotation"]!=nil,@"A live accessibility update can resume the rotation");
    Require([manager.rows[StateID(5)].displayState isEqualToString:@"idle"]&&!manager.rows[StateID(5)].stateColor,@"Missing completion/read evidence remains neutral");
    Require([manager.rows[StateID(6)].displayState isEqualToString:@"complete_unread"],@"A read receipt for an older turn cannot mark the current completion read");
    FishManagerRow *same=manager.rows[StateID(2)];NSRect frame=same.frame;NSArray *order=[manager.sessionOrder copy];CGFloat scroll=NSMinY(manager.scroll.contentView.bounds);
    [manager toggleProject:project];
    chats[1][@"display_state"]=@"complete_read";StateCatalog(chats);[manager refresh];
    [same updateLayer];
    Require(manager.rows[StateID(2)]==same&&[same.displayState isEqualToString:@"idle"]&&!same.stateColor&&CGColorGetAlpha(same.layer.backgroundColor)==0&&[same.stateImage.image.TIFFRepresentation isEqual:manager.rows[StateID(5)].stateImage.image.TIFFRepresentation]&&[same.messageLabel.stringValue isEqualToString:@"最近公开回复"]&&[same.button.accessibilityValue hasPrefix:@"空闲\n"]&&NSEqualRects(same.frame,frame)&&[manager.sessionOrder isEqualToArray:order]&&NSMinY(manager.scroll.contentView.bounds)==scroll,@"An exact read update restores idle icon/background/latest reply in place without replacing/reordering/scrolling or retaining a completion label");
    Require(!summary.hidden&&[summary.counts[@"complete_unread"]unsignedIntegerValue]==1&&[summary.counts[@"idle"]unsignedIntegerValue]==3,@"A read receipt moves exactly one collapsed count from unread to idle");
    stateReduceMotion=YES;[NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];Require(![summary.icons[1].symbolLayer animationForKey:@"workingRotation"],@"Reduce Motion also suppresses the collapsed summary icon");
    stateReduceMotion=NO;[NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];Require([summary.icons[1].symbolLayer animationForKey:@"workingRotation"]!=nil,@"Collapsed summary motion resumes without changing counts");
    [manager toggleProject:project];
    [tasks addObject:StateTask(3,@"waiting",@"two")];StatePublish(tasks);Require([manager.rows[StateID(3)].displayState isEqualToString:@"waiting"],@"A new input request supersedes an old read completion");
    tasks[tasks.count-1][@"state"]=@"working";StatePublish(tasks);Require([manager.rows[StateID(3)].displayState isEqualToString:@"working"]&&[manager.rows[StateID(3)].stateImage.symbolLayer animationForKey:@"workingRotation"],@"Resuming work supersedes the old completed/read style and starts rotation");
    tasks[0][@"state"]=@"waiting";StatePublish(tasks);Require(![symbol animationForKey:@"workingRotation"]&&[working.displayState isEqualToString:@"waiting"],@"Waiting immediately replaces the rotating working state with its blue question icon");
    Require(!completedAcknowledgements.count&&taskData.count==5&&taskSnapshot.count==5,@"Status presentation never acknowledges rice or changes task source counts");
    FishManagerRow *retained=manager.rows[StateID(3)];FishGlassStatusDestroy();Require(!retained.stateImage.spinning&&![retained.stateImage.symbolLayer animationForKey:@"workingRotation"],@"Teardown removes animations even from retained rows");[pet orderOut:nil];[NSFileManager.defaultManager removeItemAtPath:stateCatalogPath error:nil];[AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    NSLog(@"PASS: read completion returns to ordinary idle icon/background/latest message in place; stale receipts cannot clear new unread; work/wait override read history; rotating work lifecycle and ReduceMotion preserved; same row/order/scroll; no task mutations");
}}
