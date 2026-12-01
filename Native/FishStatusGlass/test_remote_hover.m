// Production views with an isolated pointer and preferences; never moves the
// desktop cursor, reads live chats, or performs a real chat action.
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.remote-hover340"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
static NSString *HoverID(NSInteger i){return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)i];}
static void PublishHoverTasks(NSString *summary){NSMutableArray *tasks=[NSMutableArray new];for(NSInteger i=1;i<=14;i++)[tasks addObject:@{@"session_id":HoverID(i),@"source_chat_id":HoverID(i),@"title":@"悬停检查",@"summary":summary,@"project_id":@"hover-project",@"project_name":@"项目",@"host_id":@"local",@"state":@"working",@"turn_id":@"one",@"expires_at":@(NSDate.date.timeIntervalSince1970+3600)}];NSData*d=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks}options:0 error:nil];FishGlassStatusUpdateTasks([[NSString alloc]initWithData:d encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();}
static void PointAt(NSView *view){fixtureTaskMouse=[view.window convertPointToScreen:[view convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds))toView:nil]];}
static NSUInteger Hovered(FishTaskManagerController *m){NSUInteger count=0;for(FishManagerRow*r in m.rows.allValues)if(r.hovered)count++;return count;}
static void CheckHoverPaint(FishTaskManagerController *m,NSString *name){
 [m.window.contentView layoutSubtreeIfNeeded];[m.window.contentView displayIfNeeded];PumpFor(.02);
 NSView*root=m.window.contentView;NSBitmapImageRep*rep=[root bitmapImageRepForCachingDisplayInRect:root.bounds];[root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
 for(FishManagerRow*r in m.rows.allValues)if(!r.hovered)Require(!r.layer.backgroundColor||CGColorGetAlpha(r.layer.backgroundColor)==0,@"Non-hover working rows have no stale painted hover fill after display");
 const char*dir=getenv("FISH_REMOTE_HOVER_CAPTURE_DIR");if(dir){NSString*file=[[NSString stringWithUTF8String:dir]stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];Require([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:file atomically:YES],@"Save native hover appearance");}
}
int main(){@autoreleasepool{
 [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];[AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
 notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.remote-hover340.notifications"];permanentlyHiddenSessions=[NSMutableSet new];
 NSWindow*pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(650,180,312,416)styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";pet.releasedWhenClosed=NO;[pet orderFront:nil];
 PublishHoverTasks(@"相同快照");FishGlassStatusUpdate("工作中","working");SelectDockPlugin(FishDockRemote);SettleTaskAnimation();FishTaskManagerController*m=taskManagerController;FishManagerRow*first=m.rows[HoverID(1)];NSArray*order=[m.sessionOrder copy];
 PointAt(first);[first mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:m.window.windowNumber context:nil eventNumber:0 trackingNumber:0 userData:NULL]];Require(first.hovered,@"Native enter highlights the row under the fixture pointer");CheckHoverPaint(m,@"Hover-01-enter");
 // Deliberately omit mouseExited: a replaced tracking area or a moving clip
 // view can lose that event. An unchanged data heartbeat must reconcile it.
 fixtureTaskMouse=NSMakePoint(-100000,-100000);[m refresh];Require(!first.hovered&&Hovered(m)==0,@"Leaving without an exit event cannot retain a row highlight after unchanged refresh");CheckHoverPaint(m,@"Hover-02-leave");
 PointAt(first);[m refresh];NSLog(@"POINTER DIAGNOSTIC hovered=%lu bounds=%@ visible=%@",(unsigned long)Hovered(m),NSStringFromRect(first.bounds),NSStringFromRect(first.visibleRect));Require(first.hovered&&Hovered(m)==1,@"A stationary pointer is restored to exactly its current row");
 [first updateTrackingAreas];NSTrackingArea*tracking=first.hoverTracking;for(NSUInteger i=0;i<5;i++)[first updateTrackingAreas];Require(first.hoverTracking==tracking&&first.hovered,@"Layout reuses tracking identity instead of losing the matching exit state");
 [m.scroll.contentView scrollToPoint:NSMakePoint(0,88)];[m.scroll reflectScrolledClipView:m.scroll.contentView];PumpFor(.02);
 FishManagerRow*third=m.rows[HoverID(3)];Require(!first.hovered&&third.hovered&&Hovered(m)==1,@"Scrolling beneath a stationary pointer transfers hover to the newly visible row without a mouse move");CheckHoverPaint(m,@"Hover-03-scroll");
 PublishHoverTasks(@"原地消息更新");Require(third.hovered&&Hovered(m)==1&&[m.sessionOrder isEqual:order],@"Live updates keep only the current hover and preserve list ordering");
 NSPoint origin=m.window.frame.origin;[m.window setFrameOrigin:NSMakePoint(origin.x+600,origin.y)];PumpFor(.02);Require(Hovered(m)==0,@"Moving the popup away clears highlights without a mouse exit callback");
 [m.window setFrameOrigin:origin];PumpFor(.02);Require(third.hovered&&Hovered(m)==1,@"Moving the popup back resolves the stationary pointer again");
 PointAt(third.dismissButton);[(FishTaskActionButton*)third.dismissButton updatePointerInside:YES];Require(((FishTaskActionButton*)third.dismissButton).pointerInside,@"Exercise an active tool hover too");
 fixtureTaskMouse=NSMakePoint(-100000,-100000);[m refresh];Require(!third.hovered&&!((FishTaskActionButton*)third.dismissButton).pointerInside&&!((FishTaskActionButton*)third.hideSessionButton).pointerInside,@"Row reconciliation also clears stale tool disks");
 PointAt(third);[m refresh];[m.headings.firstObject performClick:nil];Require(Hovered(m)==0&&third.hidden,@"Collapsing a project clears its hidden rows");[m.headings.firstObject performClick:nil];
 PointAt(m.rows[HoverID(3)]);[m refresh];CloseTaskManager();Require(Hovered(m)==0,@"Closing clears hover immediately, before the close animation finishes");SettleTaskAnimation();
 fixtureTaskMouse=NSMakePoint(-100000,-100000);OpenTaskManager(nil);SettleTaskAnimation();Require(Hovered(m)==0,@"Reopening outside the pointer never revives stale hover");
 FishManagerRow*retained=m.rows[HoverID(3)];NSClipView*clip=m.scroll.contentView;FishGlassStatusDestroy();[NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification object:clip];Require(!retained.hovered&&!completedAcknowledgements.count&&!permanentlyHiddenSessions.count,@"Teardown clears hover and removes bounds observation without read/hide mutations");
 [pet close];[AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];NSLog(@"PASS: missed-exit unchanged heartbeat recovery, stable tracking identity, stationary scrolling/window movement, live data and ordering, tool cleanup, project hide, close/reopen/teardown; no actual cursor or chat mutations");
}}
