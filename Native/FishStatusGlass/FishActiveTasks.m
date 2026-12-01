// Presentation only. taskData is still the complete notification set; the
// lifecycle snapshot, rice acknowledgements and Remote Viewer stay untouched.
static BOOL ActiveTaskMatches(NSDictionary *task,FishActiveTaskFilter filter) {
    switch(filter) {
        case FishActiveTaskDone:return [task[@"state"]isEqualToString:@"complete"];
        case FishActiveTaskRunning:return [task[@"state"]isEqualToString:@"working"];
        case FishActiveTaskAsking:return TaskNeedsInput(task);
        default:return YES;
    }
}
static NSArray<NSDictionary *> *ActiveTaskFilteredItems(void) {
    NSMutableArray *items=[NSMutableArray new];
    for(NSDictionary *task in taskData)if(ActiveTaskMatches(task,activeTaskFilter))[items addObject:task];
    return items;
}
static NSUInteger ActiveTaskPageCount(void) {
    return MAX(1,(ActiveTaskFilteredItems().count+ActiveTaskPageSize-1)/ActiveTaskPageSize);
}
static NSArray<NSDictionary *> *ActiveTaskPageItems(void) {
    NSArray *items=ActiveTaskFilteredItems();
    NSUInteger page=MIN(activeTaskPage,MAX(1,(items.count+ActiveTaskPageSize-1)/ActiveTaskPageSize)-1);
    NSUInteger start=page*ActiveTaskPageSize;
    return [items subarrayWithRange:NSMakeRange(start,MIN(ActiveTaskPageSize,items.count-start))];
}
static void UpdateActiveTaskToolbar(void) {
    if(!overlay)return;
    NSMutableArray *counts=[NSMutableArray new];
    for(FishActiveTaskFilter filter=FishActiveTaskAll;filter<=FishActiveTaskAsking;filter++) {
        NSUInteger count=0;for(NSDictionary *task in taskData)if(ActiveTaskMatches(task,filter))count++;
        [counts addObject:@(count)];
    }
    NSUInteger pages=ActiveTaskPageCount();activeTaskPage=MIN(activeTaskPage,pages-1);
    overlay.taskFilters.counts=counts;overlay.taskFilters.selectedSegment=activeTaskFilter;
    NSString *filter=@[@"All",@"Done",@"Running",@"Asking"][activeTaskFilter];
    overlay.taskFilters.accessibilityValue=[NSString stringWithFormat:@"%@，共 %@ 项，Done %@，Running %@，Asking %@",filter,counts[0],counts[1],counts[2],counts[3]];
    NSString *page=[NSString stringWithFormat:@"第 %lu 页，共 %lu 页",(unsigned long)activeTaskPage+1,(unsigned long)pages];
    overlay.previousTaskPage.accessibilityValue=page;overlay.nextTaskPage.accessibilityValue=page;
    overlay.previousTaskPage.enabled=activeTaskPage>0;overlay.nextTaskPage.enabled=activeTaskPage+1<pages;
}
static void RefreshActiveTaskPage(void) {
    BOOL visible=taskPanel.visible&&TaskCardsPresent();
    CancelTaskAnimation();stackInsertionPending=nil;
    [taskScroll.contentView scrollToPoint:NSZeroPoint];
    EnsureTaskPanel();UpdateTaskRows();
    if(visible&&TaskCardsPresent()&&!taskAnimationActive&&!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        [taskPanel orderOut:nil];AnimateDockPanel(taskPanel,YES,YES);
    }
    UpdateTaskAccessibility();
}
static void SelectActiveTaskFilter(FishActiveTaskFilter filter) {
    if(RemoteViewerSelected() || filter<FishActiveTaskAll || filter>FishActiveTaskAsking)return;
    if(activeTaskFilter!=filter) {activeTaskFilter=filter;activeTaskPage=0;RefreshActiveTaskPage();}
    // Selecting a tab is an explicit request to see its results. In particular
    // a Done-only stack cannot use the front card to expand: that click must
    // keep its existing acknowledgement behavior. The tab is its list entry.
    SetTaskMode(ActiveTaskFilteredItems().count>1?FishTaskExpanded:(taskData.count?FishTaskFolded:FishTaskExpanded),YES);
}
static void ChangeActiveTaskPage(NSInteger delta) {
    if(RemoteViewerSelected())return;
    NSInteger page=MAX(0,MIN((NSInteger)ActiveTaskPageCount()-1,(NSInteger)activeTaskPage+delta));
    if(page==(NSInteger)activeTaskPage)return;
    activeTaskPage=(NSUInteger)page;RefreshActiveTaskPage();
}
static void RevealActiveTask(NSString *sessionID) {
    NSDictionary *task=TaskWithID(sessionID);if(!task)return;
    if(!ActiveTaskMatches(task,activeTaskFilter))activeTaskFilter=FishActiveTaskAll;
    NSUInteger index=[[ActiveTaskFilteredItems()valueForKey:@"session_id"]indexOfObject:sessionID];
    if(index!=NSNotFound)activeTaskPage=index/ActiveTaskPageSize;
    UpdateActiveTaskToolbar();
}
