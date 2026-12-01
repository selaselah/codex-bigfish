#import <Cocoa/Cocoa.h>
static NSURL *completionOpenedURL;
static BOOL CompletionFixtureOpen(NSURL *url){completionOpenedURL=url;return YES;}
#define FISH_TASK_OPEN_URL(url) CompletionFixtureOpen(url)
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main

static NSString *CompletionID(NSInteger n){return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)n];}
static NSDictionary *CompletionItem(NSInteger n,NSInteger chat,NSString *turn,BOOL complete){
    return @{@"session_id":CompletionID(n),@"chat_id":CompletionID(chat),@"turn_id":turn,@"retained":@(complete),
        @"state":complete?@"complete":@"working",@"expires_at":complete?@0:@(NSDate.date.timeIntervalSince1970+3600),
        @"title":complete?@"完成了的示例任务":@"正在进行的示例任务",@"summary":complete?@"结果已经准备好了":@"正在思考"};
}
static void PublishCompletions(NSArray *items){
    NSData *json=[NSJSONSerialization dataWithJSONObject:@{@"tasks":items} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
}
static void CaptureCompletion(NSString *name){
    const char *dir=getenv("FISH_COMPLETION_CAPTURE_DIR");if(!dir)return;
    NSView *view=taskPanel.contentView;NSBitmapImageRep *image=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
    NSString *path=[[NSString stringWithUTF8String:dir] stringByAppendingPathComponent:name];
    Require([[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES],@"Capture completion UI");
}
int main(void){@autoreleasepool{
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSString *suite=[NSString stringWithFormat:@"local.desktop.cofish.completion-fixture.%d",NSProcessInfo.processInfo.processIdentifier];
    notificationPreferences=[[NSUserDefaults alloc] initWithSuiteName:suite];permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(500,400,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;window.title=@"BigFatBlueFish";[window orderFront:nil];FishGlassStatusUpdate("工作中 · 1 项","working");
    NSDictionary *active=CompletionItem(1,1,@"new-turn",NO),*other=CompletionItem(2,2,@"other",NO),*done=CompletionItem(101,1,@"old-turn",YES);
    PublishCompletions(@[done,other]);FishGlassStatusShowTask(CompletionID(1).UTF8String);SettleTaskAnimation();
    Require(taskData.count==2&&TaskWithID(CompletionID(1))&&!TaskWithID(CompletionID(101)),@"Completion keeps original chat as card identity and a separate exact-turn acknowledgement token");
    char selectionAck[65];
    FishGlassStatusShowTask(CompletionID(2).UTF8String);SettleTaskAnimation();
    FishGlassStatusShowTask(CompletionID(1).UTF8String);SettleTaskAnimation();
    Require(!tasksExpanded&&taskCardsShown&&[taskStack.front.sessionID isEqualToString:CompletionID(1)]&&taskData.count==2,@"Selecting the rice prop promotes its matching green card and retains the rear stack");
    Require(!completionOpenedURL&&FishGlassStatusPollCompletedAcknowledgement(selectionAck,sizeof selectionAck)==0,@"Mixed prop selection neither opens a chat nor acknowledges its rice");
    FishGlassStatusShowTasks();SettleTaskAnimation();FishGlassStatusShowTask(CompletionID(1).UTF8String);SettleTaskAnimation();
    Require(!tasksExpanded&&taskData.count==2&&taskStack.front.completed,@"Prop selection from an expanded list restores the matching folded front card");
    FishTaskRow *front=taskStack.front;HoverTaskRow(front);
    Require(front.completed&&!front.dismissButton.hidden&&!front.hideSessionButton.hidden,@"Green folded card retains hover actions");CheckRowEdges(front);
    if(@available(macOS 26.0,*))Require(((NSGlassEffectView *)front.glass).tintColor!=nil,@"Completed card is green native Regular glass");
    CaptureCompletion(@"green-folded.png");FishGlassStatusShowTasks();SettleTaskAnimation();
    FishTaskRow *row=taskRows[CompletionID(1)];HoverTaskRow(row);
    Require(!row.dismissButton.hidden&&!row.hideSessionButton.hidden,@"Green expanded card retains hover actions");
    PublishCompletions(@[active,other]);
    Require(taskRows[CompletionID(1)]==row&&!row.completed&&taskData.count==2,@"Continuing a chat updates the exact same expanded card from completed to working");
    if(@available(macOS 26.0,*))Require(!((NSGlassEffectView *)row.glass).tintColor,@"The existing green glass returns to untinted white Regular");
    SetTasksExpanded(NO,NO);PublishCompletions(@[done,other]);PublishCompletions(@[active,other]);
    Require(taskStack.front==front&&!front.completed&&!taskStack.insertionActive,@"Same folded card and lens return to working without inserting a duplicate");
    PublishCompletions(@[active,done,other]);Require(taskData.count==2&&!taskStack.front.completed,@"Defensive input filtering allows only one card per original chat");
    FishGlassStatusAcknowledgeCompletion(CompletionID(101).UTF8String);
    Require(taskData.count==2&&FishGlassStatusPollCompletedAcknowledgement(NULL,0)==0,@"Old bowl token cannot dismiss a resumed working card");
    NSDictionary *finished=CompletionItem(102,1,@"new-turn",YES);PublishCompletions(@[finished,other]);FishGlassStatusShowTasks();SettleTaskAnimation();
    row=taskRows[CompletionID(1)];[row openTask:nil];SettleTaskAnimation();
    Require(taskData.count==1&&TaskWithID(CompletionID(2)),@"Completed-card click removes only this chat's result");
    Require([completionOpenedURL.absoluteString isEqualToString:[@"codex://threads/" stringByAppendingString:CompletionID(1)]],@"Completion opens the original chat");
    char ack[65];Require(FishGlassStatusPollCompletedAcknowledgement(ack,sizeof ack)==36&&strcmp(ack,CompletionID(102).UTF8String)==0,@"Acknowledgement carries the exact completion token, not stable chat ID");
    Require(FishGlassStatusPollCompletedAcknowledgement(ack,sizeof ack)==0,@"Acknowledgement consumed once");
    PublishCompletions(@[finished,other]);Require(taskData.count==1,@"Repeated completed snapshot stays dismissed");PublishCompletions(@[other]);
    NSDictionary *third=CompletionItem(3,3,@"third-working",NO),*expandedDone=CompletionItem(109,5,@"expanded-result",YES);
    PublishCompletions(@[other,third,expandedDone]);FishGlassStatusShowTasks();SettleTaskAnimation();
    FishTaskRow *survivor=taskRows[CompletionID(2)];NSRect dock=statusPanel.frame;
    [taskRows[CompletionID(5)] openTask:nil];SettleTaskAnimation();
    Require(taskData.count==2&&tasksExpanded&&!taskScroll.hidden&&taskStack.hidden,@"Clicking a completed card keeps the remaining multi-task list expanded");
    Require(taskRows[CompletionID(2)]==survivor&&NSEqualRects(dock,statusPanel.frame),@"Remaining card views and status dock are preserved");
    Require(FishGlassStatusPollCompletedAcknowledgement(ack,sizeof ack)==36&&strcmp(ack,CompletionID(109).UTF8String)==0,@"Expanded click still acknowledges the exact matching bowl");
    NSDictionary *folded=CompletionItem(104,4,@"finished-folded",YES);PublishCompletions(@[other,folded]);FishGlassStatusShowTask(CompletionID(4).UTF8String);SettleTaskAnimation();
    Require(!tasksExpanded&&taskStack.front.completed,@"Completed card can be front of a folded stack");[taskStack.button performClick:nil];SettleTaskAnimation();
    Require(taskData.count==1&&[completionOpenedURL.absoluteString hasSuffix:CompletionID(4)],@"Folded green card acknowledges and opens its chat directly");
    Require(FishGlassStatusPollCompletedAcknowledgement(ack,sizeof ack)==36&&strcmp(ack,CompletionID(104).UTF8String)==0,@"Folded click acknowledges matching bowl");
    NSDictionary *second=CompletionItem(106,1,@"finished-second",YES);PublishCompletions(@[other,second]);
    FishGlassStatusAcknowledgeCompletion(CompletionID(101).UTF8String);Require(taskData.count==2,@"Stale earlier-turn bowl token cannot remove a later result");
    FishGlassStatusAcknowledgeCompletion(CompletionID(106).UTF8String);SettleTaskAnimation();Require(taskData.count==1,@"Bowl acknowledgement removes matching stable chat card");
    Require(FishGlassStatusPollCompletedAcknowledgement(ack,4)==0,@"Small buffer preserves event");Require(FishGlassStatusPollCompletedAcknowledgement(ack,sizeof ack)==36&&strcmp(ack,CompletionID(106).UTF8String)==0,@"Full buffer gets completion token");
    NSDictionary *hidden=CompletionItem(107,4,@"finished-hidden",YES);PublishCompletions(@[other,hidden]);PermanentlyHideTaskNotification(CompletionID(4));SettleTaskAnimation();
    Require([permanentlyHiddenSessions containsObject:CompletionID(4)],@"Permanent hide uses stable chat ID");
    Require(FishGlassStatusPollCompletedAcknowledgement(ack,sizeof ack)==36&&strcmp(ack,CompletionID(107).UTF8String)==0,@"Hide clears matching bowl token");
    NSDictionary *later=CompletionItem(108,4,@"later-hidden",YES);PublishCompletions(@[later,other]);
    Require(taskData.count==1&&FishGlassStatusPollCompletedAcknowledgement(ack,sizeof ack)==36,@"Hidden chat cannot add another visible completion");
    NSDictionary *singleDone=CompletionItem(201,8,@"single-result",YES);PublishCompletions(@[singleDone]);completionOpenedURL=nil;
    FishGlassStatusShowTask(CompletionID(8).UTF8String);SettleTaskAnimation();FishGlassStatusShowTask(CompletionID(8).UTF8String);SettleTaskAnimation();
    Require(taskData.count==1&&taskStack.front.completed&&!tasksExpanded&&[taskStack.front.sessionID isEqualToString:CompletionID(8)],@"Single-rice prop selection only reveals/promotes its one green card");
    Require(!completionOpenedURL&&FishGlassStatusPollCompletedAcknowledgement(selectionAck,sizeof selectionAck)==0,@"Repeated single-rice prop selections do not navigate or acknowledge");
    [taskStack.front dismissNotification:nil];SettleTaskAnimation();
    Require(taskData.count==0&&FishGlassStatusPollCompletedAcknowledgement(selectionAck,sizeof selectionAck)==36&&strcmp(selectionAck,CompletionID(201).UTF8String)==0,@"The card close action still acknowledges exactly its own result");
    PublishCompletions(@[CompletionItem(9,9,@"single-working",NO)]);completionOpenedURL=nil;
    FishGlassStatusShowTask(CompletionID(9).UTF8String);SettleTaskAnimation();FishGlassStatusShowTask(CompletionID(9).UTF8String);SettleTaskAnimation();
    Require(taskData.count==1&&!taskStack.front.completed&&!tasksExpanded&&!completionOpenedURL&&FishGlassStatusPollCompletedAcknowledgement(selectionAck,sizeof selectionAck)==0,@"Single working prop selection also only reveals its card without navigation");
    [notificationPreferences removePersistentDomainForName:suite];FishGlassStatusDestroy();[window orderOut:nil];[window close];
    NSLog(@"PASS: one stable card per chat/green-to-white same-view reuse/untinted resumed glass/no insertion duplicate/turn-specific acknowledgement/stale-token safety/hover/full original-chat navigation/hide filtering; prop-only selection retains mixed/single green and working cards without acknowledgement/navigation; card close remains exact; real chats/preferences untouched");return 0;
}}
