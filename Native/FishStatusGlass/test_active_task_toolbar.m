#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.active-toolbar358"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main

static NSString *ToolbarID(NSInteger n) {return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)n];}
static NSMutableDictionary *ToolbarTask(NSInteger n,NSString *state) {
    return [@{@"session_id":ToolbarID(n),@"turn_id":@"one",@"state":state,@"title":[NSString stringWithFormat:@"任务 %ld",(long)n],@"summary":@"公开进度消息",@"expires_at":@(NSDate.date.timeIntervalSince1970+3600)}mutableCopy];
}
static void ToolbarPublish(NSArray *items) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"tasks":items} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
}
static void ToolbarSelect(FishActiveTaskFilter filter) {
    [overlay.taskFilters.buttons[filter] performClick:nil];SettleTaskAnimation();
    Require(overlay.taskFilters.selectedSegment==filter&&overlay.taskFilters.buttons[filter].state==NSControlStateValueOn,@"Each flat tab selects its active filled icon even without new counts");
}
static void ToolbarCapture(NSString *name) {
    NSString *directory=NSProcessInfo.processInfo.environment[@"COFISH_TOOLBAR_CAPTURE_DIR"];if(!directory)return;
    [overlay layoutSubtreeIfNeeded];NSBitmapImageRep *bitmap=[overlay bitmapImageRepForCachingDisplayInRect:overlay.bounds];[overlay cacheDisplayInRect:overlay.bounds toBitmapImageRep:bitmap];
    Require([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:[directory stringByAppendingPathComponent:name] atomically:YES],@"Capture actual native toolbar");
}
static void ToolbarCheckBadges(void) {
    FishActiveTaskTabs *tabs=overlay.taskFilters;
    NSArray *original=tabs.counts;NSSize slot=tabs.buttons[0].frame.size;
    for(NSArray *counts in @[@[@0,@0,@0,@0],@[@1000,@1,@12,@999]]) {
        tabs.counts=counts;[tabs layoutSubtreeIfNeeded];
        for(NSButton *button in tabs.buttons) {
            Require(NSEqualSizes(button.frame.size,slot)&&NSEqualSizes(button.image.size,NSMakeSize(16,16)),@"Badges never change the equal icon slots or the glyph image size");
            NSRect icon=[button.cell imageRectForBounds:button.bounds];
            Require(fabs(NSMidX(icon)-NSMidX(button.bounds))<.5,@"Each glyph stays centered in its slot regardless of its count");
            if(!button.tag)continue;
            FishTaskCountBadge *badge=tabs.badges[button.tag-1];
            NSPoint iconCenter=[tabs convertPoint:NSMakePoint(NSMidX(icon),NSMidY(icon)) fromView:button];
            Require(NSMidX(badge.frame)>iconCenter.x&&NSMidY(badge.frame)>iconCenter.y&&NSContainsRect(button.frame,badge.frame),@"The count overlays the icon's upper right and fits even with 99+");
            NSPoint center=[overlay convertPoint:NSMakePoint(NSMidX(badge.bounds),NSMidY(badge.bounds)) fromView:badge];
            Require([overlay hitTest:center]==button&&!badge.accessibilityElement,@"Decorative badges preserve the parent Tab hit target and do not create duplicate accessibility controls");
        }
    }
    Require([tabs.badges[2].text isEqual:@"99+"],@"Large counts remain bounded without widening any Tab");
    tabs.counts=original;[tabs layoutSubtreeIfNeeded];
}
int main(int argc,const char **argv) {@autoreleasepool {
    BOOL preview=[NSBundle.mainBundle.infoDictionary[@"CoFishToolbarPreview"]boolValue]||(argc>1&&strcmp(argv[1],"--preview")==0);
    [NSApplication.sharedApplication setActivationPolicy:preview?NSApplicationActivationPolicyAccessory:NSApplicationActivationPolicyProhibited];
    if(preview)[NSApp finishLaunching];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.active-toolbar358.notifications"];
    [notificationPreferences removePersistentDomainForName:@"local.desktop.cofish.fixture.active-toolbar358.notifications"];
    permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(600,350,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";[pet orderFront:nil];
    NSMutableArray *items=[NSMutableArray new];for(NSInteger i=1;i<=17;i++)[items addObject:ToolbarTask(i,i<=6?@"complete":(i<=12?@"working":@"waiting"))];
    ToolbarPublish(items);FishGlassStatusUpdate("工作中 · 11 项","working");SettleTaskAnimation();
    NSArray *snapshot=[taskSnapshot copy];NSRect dock=PaintedStatusRect(statusPanel.frame);NSSize petSize=pet.frame.size;
    Require(overlay.caption.hidden&&!overlay.taskFilters.hidden&&overlay.taskFilters.buttons.count==4&&![overlay.taskFilters isKindOfClass:NSSegmentedControl.class],@"Native icon tabs replace the old caption");
    Require([overlay.taskFilters.counts isEqual:@[@17,@6,@6,@5]]&&activeTaskFilter==FishActiveTaskAll,@"Three badges count all available notifications, independent of pagination");
    Require([overlay.taskFilters.accessibilityChildren isEqual:overlay.taskFilters.buttons],@"The flat Tab group exposes all four selectable buttons to accessibility clients");
    ToolbarCheckBadges();
    Require(ActiveTaskPageItems().count==5&&taskRows.count==5&&ActiveTaskPageCount()==4&&activeTaskPage==0&&!overlay.previousTaskPage.enabled&&overlay.nextTaskPage.enabled,@"All is bounded to five cards with four real pages");
    NSArray *controls=[overlay.taskFilters.buttons arrayByAddingObjectsFromArray:@[overlay.previousTaskPage,overlay.nextTaskPage,overlay.disclosureButton]];
    for(NSView *control in controls) {
        NSPoint center=[overlay convertPoint:NSMakePoint(NSMidX(control.bounds),NSMidY(control.bounds)) fromView:control];
        Require([overlay hitTest:center]==control&&NSContainsRect(overlay.toolContent.bounds,[overlay.toolContent convertRect:control.bounds fromView:control]),@"Every toolbar control has an independent, contained native hit region");
        Require([pet.accessibilityChildren containsObject:control]||[overlay.taskFilters.buttons containsObject:control],@"Passive-window accessibility exposes every toolbar control");
    }
    Require(NSMaxX(overlay.taskFilters.frame)<NSMinX(overlay.previousTaskPage.frame)&&NSMaxX(overlay.nextTaskPage.frame)<NSMinX(overlay.disclosureButton.frame),@"Tabs, paging and disclosure remain separate with breathing room");
    Require(NSMinX(overlay.nextTaskPage.frame)-NSMaxX(overlay.previousTaskPage.frame)==4,@"Paging has only adjacent arrows with no page number gap");
    Require([[overlay.toolContent.subviews filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSView *view,NSDictionary *bindings){return [view isKindOfClass:NSTextField.class]&&!view.hidden;}]]count]==0,@"Toolbar has no visible page label or old caption");
    ToolbarCapture(@"all.png");
    if(preview) {
        NSTimer *end=[NSTimer scheduledTimerWithTimeInterval:120 repeats:NO block:^(NSTimer *timer){[NSApp stop:nil];[NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];}];
        [NSApp run];[end invalidate];FishGlassStatusDestroy();[pet orderOut:nil];return 0;
    }
    ToolbarSelect(FishActiveTaskDone);
    Require(tasksExpanded&&ActiveTaskFilteredItems().count==6&&ActiveTaskPageItems().count==5&&ActiveTaskPageCount()==2&&activeTaskPage==0,@"Done opens its results and restarts from page one; completed front-card clicks remain acknowledgements");
    for(FishTaskRow *row in taskRows.allValues)Require(row.completed,@"Every displayed Done row retains its green completion state");
    SetTasksExpanded(YES,NO);[overlay.nextTaskPage performClick:nil];SettleTaskAnimation();
    Require(tasksExpanded&&taskRows.count==1&&activeTaskPage==1&&!overlay.nextTaskPage.enabled&&overlay.previousTaskPage.enabled,@"A one-card final page does not collapse a multi-task expanded filter");
    NSString *last=ActiveTaskPageItems().firstObject[@"session_id"];
    DismissTaskNotification(last,@"one");SettleTaskAnimation();
    Require(tasksExpanded&&activeTaskPage==0&&taskRows.count==5&&ActiveTaskPageCount()==1,@"Removing the final page clamps to the preceding page without folding other cards");
    Require([overlay.taskFilters.counts isEqual:@[@16,@5,@6,@5]]&&taskSnapshot.count==17,@"Dismissal updates only notification counts, not lifecycle data");
    ToolbarSelect(FishActiveTaskRunning);[overlay.nextTaskPage performClick:nil];SettleTaskAnimation();
    Require(activeTaskPage==1&&ActiveTaskPageItems().count==1,@"Running has an independent filtered second page");
    items[12][@"state"]=@"working";ToolbarPublish(items);
    Require(activeTaskFilter==FishActiveTaskRunning&&activeTaskPage==1&&ActiveTaskPageItems().count==2&&[overlay.taskFilters.counts isEqual:@[@16,@5,@7,@4]],@"Live state changes update badges and page membership while retaining the current filter and page");
    ToolbarSelect(FishActiveTaskDone);NSString *workingID=ToolbarID(12);
    FishGlassStatusShowTask(workingID.UTF8String);SettleTaskAnimation();
    Require(activeTaskFilter==FishActiveTaskAll&&[taskStack.front.sessionID isEqual:workingID]&&[ActiveTaskPageItems()valueForKey:@"session_id"]&&[[ActiveTaskPageItems()valueForKey:@"session_id"]containsObject:workingID],@"A cooker outside the selected filter reveals its original card on the correct page");
    for(NSMutableDictionary *item in items)if([item[@"state"]isEqual:@"waiting"])item[@"state"]=@"working";
    ToolbarPublish(items);ToolbarSelect(FishActiveTaskAsking);
    Require(ActiveTaskFilteredItems().count==0&&ActiveTaskPageCount()==1&&!overlay.previousTaskPage.enabled&&!overlay.nextTaskPage.enabled,@"An empty status tab cannot page or underflow");
    Require([taskStack.front.titleLabel.stringValue isEqual:@"暂无等待回复的任务"]&&!taskStack.button.enabled,@"The empty filter is explicit and cannot open or dismiss a chat");
    Require(!completedAcknowledgements.count&&taskData.count==16&&taskSnapshot.count==snapshot.count,@"Filtering and paging do not acknowledge rice or delete source tasks");
    ToolbarSelect(FishActiveTaskRunning);[overlay.nextTaskPage performClick:nil];SettleTaskAnimation();
    FishActiveTaskFilter filter=activeTaskFilter;NSUInteger page=activeTaskPage;
    SelectDockPlugin(FishDockRemote);SettleTaskAnimation();
    Require(overlay.taskFilters.hidden&&overlay.previousTaskPage.hidden&&overlay.nextTaskPage.hidden&&!overlay.refreshButton.hidden,@"Remote Viewer retains its own host and refresh tools");
    SelectDockPlugin(FishDockCards);SettleTaskAnimation();
    Require(activeTaskFilter==filter&&activeTaskPage==page&&!overlay.taskFilters.hidden,@"Returning from Remote Viewer preserves the task filter and page");
    Require(NSEqualSizes(pet.frame.size,petSize)&&fabs(NSMidX(PaintedStatusRect(statusPanel.frame))-NSMidX(dock))<.01,@"Toolbar changes never scale the pet or drift the Dock anchor");
    ToolbarCapture(@"running.png");
    FishGlassStatusDestroy();Require(activeTaskFilter==FishActiveTaskAll&&activeTaskPage==0,@"Teardown resets presentation selection");[pet orderOut:nil];
    [notificationPreferences removePersistentDomainForName:@"local.desktop.cofish.fixture.active-toolbar358.notifications"];
    NSLog(@"PASS: native status tabs and counts; five-card pages; empty/last-page bounds; completion dismissal; live transitions; cooker reveal; Remote roundtrip; hit testing/AX/anchor; no source/read/prop mutation");return 0;
}}
