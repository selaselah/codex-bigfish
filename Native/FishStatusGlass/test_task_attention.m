#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.attention307"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static NSString *AttentionID(NSInteger n) {return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)n];}
static NSMutableDictionary *AttentionTask(NSInteger n,NSString *state,NSString *project) {
    return [@{@"session_id":AttentionID(n),@"chat_id":AttentionID(n),@"source_chat_id":AttentionID(n),@"host_id":@"local",@"host_name":@"本机",@"project_id":project,@"project_name":project,
        @"turn_id":@"one",@"state":state,@"title":[NSString stringWithFormat:@"任务%ld",(long)n],@"summary":@"正在使用工具",@"message":@"公开消息",@"expires_at":@(NSDate.date.timeIntervalSince1970+3600)} mutableCopy];
}
static void AttentionPublish(NSArray *tasks) {
    NSDictionary *snapshot=@{@"tasks":tasks,@"hosts":@[@{@"host_id":@"local",@"host_name":@"本机",@"status":@"connected"}]};
    NSData *json=[NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
}
static void AttentionTint(FishTaskRow *row,NSColor *color) {
    if([row isKindOfClass:FishManagerRow.class]) {
        FishManagerRow *item=(FishManagerRow *)row;
        NSColor *icon=color?:NSColor.secondaryLabelColor;
        Require(!row.glass&&!row.backdrop&&!row.liquidGlass&&[item.stateImage.contentTintColor isEqual:icon]&&[row.messageLabel.textColor isEqual:color?:NSColor.secondaryLabelColor],@"Compact List keeps neutral working and colored input/completion icons without a glass card");
        return;
    }
    if(@available(macOS 26.0,*)) {
        NSGlassEffectView *glass=(NSGlassEffectView *)row.glass;
        Require(color?[glass.tintColor isEqual:[color colorWithAlphaComponent:.28]]:!glass.tintColor,@"Waiting blue / completion green / working clear uses only the existing Regular glass tint");
        Require(NSEqualRects(glass.frame,row.bounds)&&glass.style==NSGlassEffectViewStyleRegular,@"State tint preserves full zero-inset native lens");
    }
}
static void AttentionCapture(NSString *name,NSView *view) {
    NSString *dir=NSProcessInfo.processInfo.environment[@"COFISH_ATTENTION_CAPTURE_DIR"];if(!dir)return;
    [view layoutSubtreeIfNeeded];NSBitmapImageRep *bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];[view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    Require([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]] atomically:YES],@"Capture isolated state appearance");
}
int main(int argc,const char **argv) {@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:argc>1?NSApplicationActivationPolicyAccessory:NSApplicationActivationPolicyProhibited];
    if(argc>1)[NSApp finishLaunching];
    [AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.attention307.notifications"];permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(700,400,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";[pet orderFront:nil];
    NSMutableArray *items=[@[AttentionTask(1,@"working",@"项目A"),AttentionTask(2,@"working",@"项目B"),AttentionTask(3,@"working",@"项目C")]mutableCopy];
    AttentionPublish(items);FishGlassStatusUpdate("工作中 · 3 项","working");SettleTaskAnimation();
    SelectDockPlugin(FishDockRemote);FishTaskManagerController *manager=taskManagerController;
    Require([taskData.firstObject[@"session_id"]isEqualToString:AttentionID(1)],@"Initial work order");
    items[2][@"state"]=@"waiting";AttentionPublish(items);
    if(argc>1&&strcmp(argv[1],"--preview")==0) {
        NSLog(@"Preview compact List status=%@ active=%d key=%d appearance=%@",taskManagerController.rows[AttentionID(3)].messageLabel.stringValue,NSApp.active,taskManagerController.window.keyWindow,taskManagerController.window.effectiveAppearance.name);
        NSTimer *end=[NSTimer scheduledTimerWithTimeInterval:180 repeats:NO block:^(NSTimer *timer){
            [NSApp stop:nil];[NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
        }];
        [NSApp run];[end invalidate];
        FishGlassStatusDestroy();[AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];return 0;
    }
    Require([taskData.firstObject[@"session_id"]isEqualToString:AttentionID(3)]&&[manager.headings.firstObject.title isEqualToString:@"项目A"],@"Blocked notifications lead bubble order, while the session directory keeps project order");
    AttentionTint(manager.rows[AttentionID(3)],NSColor.systemBlueColor);Require([manager.rows[AttentionID(3)].messageLabel.stringValue isEqualToString:@"等你回复"],@"A stale tool summary cannot mask the wait label");
    FishTaskRow *sameRow=manager.rows[AttentionID(3)];items[2][@"message"]=@"后台进度更新";AttentionPublish(items);
    Require(manager.rows[AttentionID(3)]==sameRow&&!taskAnimationActive&&!stackInsertionPending,@"Unchanged pending input reuses its row without desktop placing animations");
    [items addObject:AttentionTask(4,@"working",@"项目A")];AttentionPublish(items);
    Require([taskData.firstObject[@"session_id"]isEqualToString:AttentionID(3)],@"New ordinary work cannot push a waiting task behind it");
    FishGlassStatusShowTask(AttentionID(2).UTF8String);items[2][@"message"]=@"继续独立工作";AttentionPublish(items);
    Require([manager.selectedTask isEqualToString:AttentionID(2)],@"Explicit cooker selection survives an unchanged pending request");
    items[0][@"state"]=@"waiting";AttentionPublish(items);Require([taskData.firstObject[@"session_id"]isEqualToString:AttentionID(1)],@"A newly waiting task leads older waiting tasks");
    items[0][@"state"]=@"working";AttentionPublish(items);Require([taskData.firstObject[@"session_id"]isEqualToString:AttentionID(3)],@"Answering the leading request exposes another task still waiting");
    items[2][@"state"]=@"working";AttentionPublish(items);AttentionTint(manager.rows[AttentionID(3)],nil);
    items[0][@"state"]=@"complete";AttentionPublish(items);AttentionTint(manager.rows[AttentionID(1)],NSColor.systemGreenColor);
    DismissTaskNotification(AttentionID(2),@"one");items[1][@"state"]=@"waiting";AttentionPublish(items);
    Require(!TaskWithID(AttentionID(2))&&manager.rows[AttentionID(2)],@"Dismissed notification stays closed while its session remains in the directory");
    items[1][@"turn_id"]=@"two";AttentionPublish(items);Require([taskData.firstObject[@"session_id"]isEqualToString:AttentionID(2)],@"A new turn restores its own waiting notification normally");
    Require([manager.headings.firstObject.title isEqualToString:@"项目A"],@"Session directory never promotes the waiting task's project");AttentionTint(manager.rows[AttentionID(2)],NSColor.systemBlueColor);
    items[2][@"state"]=@"waiting";AttentionPublish(items);
    Require([manager.headings.firstObject.title isEqualToString:@"项目A"]&&NSMinY(manager.scroll.contentView.bounds)==0,@"New wait changes status without moving its project or scrolling the directory");
    items[1][@"message"]=@"旧等待任务的后台消息";AttentionPublish(items);
    Require([manager.headings.firstObject.title isEqualToString:@"项目A"],@"Heartbeat recency cannot reorder projects");AttentionCapture(@"waiting-manager",manager.window.contentView);
    items[2][@"state"]=@"working";items[1][@"state"]=@"working";AttentionPublish(items);AttentionTint(manager.rows[AttentionID(3)],nil);AttentionTint(manager.rows[AttentionID(2)],nil);
    Require(!completedAcknowledgements.count&&taskSnapshot.count==4&&taskData.count==4,@"Attention changes never acknowledge rice, mutate the full source or duplicate tasks");
    CloseTaskManager();items[2][@"state"]=@"waiting";AttentionPublish(items);
    Require(!manager.window.visible&&!taskPanel.visible&&!TaskCardsPresent(),@"New input does not reopen the window or revive desktop cards after close");
    FishGlassStatusDestroy();[pet orderOut:nil];[AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    NSLog(@"PASS: default manager wait promoted/blue; stable heartbeat and explicit cooker selection; new work below wait; multiple waits/answer clear; green completion preserved; dismissed turn stays closed/new turn revives; manager project priority and scroll; all task/read identities preserved");
}}
