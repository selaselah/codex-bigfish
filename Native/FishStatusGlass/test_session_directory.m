#import <Cocoa/Cocoa.h>
static NSString *fixtureCatalogPath;
#define FISH_MANAGER_CATALOG_PATH() fixtureCatalogPath
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.session-directory315"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static NSString *ChatID(NSInteger n){return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)n];}
static void DirectoryPublish(NSArray *tasks) {
    NSData *json=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
}
int main(void){@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.session-directory315.notifications"];permanentlyHiddenSessions=[NSMutableSet new];
    fixtureCatalogPath=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".json"]];
    NSMutableArray *chats=[NSMutableArray new];
    for(NSInteger n=0;n<300;n++)[chats addObject:@{@"session_id":ChatID(n),@"source_chat_id":ChatID(n),@"title":[NSString stringWithFormat:@"聊天%ld",(long)n],@"project_id":n<150?@"p1":@"p2",@"project_name":n<150?@"项目A":@"项目B"}];
    NSMutableDictionary *preview=[chats[180]mutableCopy];preview[@"summary"]=@"最近的公开回复";preview[@"message"]=@"最近的公开回复";chats[180]=preview;
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"chats":chats} options:0 error:nil];Require([data writeToFile:fixtureCatalogPath atomically:YES],@"Write isolated metadata-only directory");
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(600,350,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";[pet orderFront:nil];
    DirectoryPublish(@[]);FishGlassStatusUpdate("休息中","idle");SelectDockPlugin(FishDockRemote);SettleTaskAnimation();
    FishTaskManagerController *manager=taskManagerController;
    Require(manager.rows.count==300&&taskData.count==0&&taskSnapshot.count==0&&!completedAcknowledgements.count,@"All300 idle/read chats appear independently of notifications or cooker counts");
    Require([manager.rows[ChatID(0)].messageLabel.stringValue isEqualToString:@"暂无消息"]&&manager.rows[ChatID(0)].dismissButton.enabled,@"A chat without a public reply has an honest empty preview and still allows quick reply");
    FishManagerRow *row=manager.rows[ChatID(180)];NSRect frame=row.frame;
    [manager.scroll.contentView scrollToPoint:NSMakePoint(0,400)];CGFloat offset=NSMinY(manager.scroll.contentView.bounds);
    NSDictionary *working=@{@"session_id":ChatID(180),@"title":@"聊天180",@"state":@"working",@"turn_id":@"one",@"project_id":@"p2",@"project_name":@"项目B",@"expires_at":@(NSDate.date.timeIntervalSince1970+3600)};
    NSMutableDictionary *waiting=[working mutableCopy];waiting[@"state"]=@"waiting";
    DirectoryPublish(@[waiting]);
    Require(manager.rows[ChatID(180)]==row&&NSEqualRects(row.frame,frame)&&NSMinY(manager.scroll.contentView.bounds)==offset&&[manager.headings.firstObject.title isEqualToString:@"项目A"],@"Waiting updates only state; row/project order, view identity and scroll stay fixed");
    Require([row.messageLabel.stringValue isEqualToString:@"等你回复"]&&taskData.count==1,@"Blue waiting status still updates, and only one cooker is active");
    DismissTaskNotification(ChatID(180),@"one");Require(manager.rows.count==300&&manager.rows[ChatID(180)]==row&&taskData.count==0,@"Closing a notification leaves its session in the directory");
    DirectoryPublish(@[]);Require(manager.rows[ChatID(180)]==row&&!row.waiting&&[row.messageLabel.stringValue isEqualToString:@"最近的公开回复"]&&NSMinY(manager.scroll.contentView.bounds)==offset,@"Expiry/read completion restores the latest public message in place without removing or scrolling the session");
    preview[@"summary"]=@"更新后的最近回复";preview[@"message"]=@"更新后的最近回复";
    NSArray *order=[manager.sessionOrder copy];
    data=[NSJSONSerialization dataWithJSONObject:@{@"chats":[chats.reverseObjectEnumerator allObjects]} options:0 error:nil];[data writeToFile:fixtureCatalogPath atomically:YES];[manager refresh];
    Require([manager.sessionOrder isEqualToArray:order]&&NSEqualRects(row.frame,frame)&&NSMinY(manager.scroll.contentView.bounds)==offset,@"Metadata source reordering cannot reshuffle existing sessions");
    Require([row.messageLabel.stringValue isEqualToString:@"更新后的最近回复"],@"An idle message refresh updates the existing row in place");
    NSMutableDictionary *unknown=[working mutableCopy];unknown[@"session_id"]=ChatID(999);
    DirectoryPublish(@[unknown]);Require(manager.rows.count==300&&!manager.rows[ChatID(999)]&&taskData.count==1,@"Notifications cannot add archived/internal chats absent from the authoritative directory");
    [manager showTask:ChatID(180)];
    NSRect target=[manager.document convertRect:row.bounds fromView:row];
    Require(NSContainsRect(manager.scroll.contentView.documentVisibleRect,target),@"Explicit chat navigation converts nested project coordinates before scrolling to the second project");
    FishGlassStatusDestroy();[pet orderOut:nil];[NSFileManager.defaultManager removeItemAtPath:fixtureCatalogPath error:nil];
    NSLog(@"PASS: all300 sessions independent of notifications; idle/read/closed persistence; stable project/row order and scroll on waiting/progress/expiry/source reorder; exact active counts and no read acknowledgements");
}}
