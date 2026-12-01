// Environment/project metadata belongs to the independent opt-in task manager.
static NSArray<NSDictionary *> *taskHosts;
static BOOL TaskNeedsInput(NSDictionary *task) { return [task[@"state"] isEqualToString:@"waiting"]; }
static NSArray<NSDictionary *> *AttentionOrderedTasks(NSArray<NSDictionary *> *items) {
    NSMutableArray *waiting=[NSMutableArray new],*other=[NSMutableArray new];
    for(NSDictionary *task in items)[(TaskNeedsInput(task)?waiting:other) addObject:task];
    [waiting addObjectsFromArray:other];return waiting;
}
static NSArray<NSDictionary *> *StableAttentionTasks(NSArray<NSDictionary *> *items,NSArray<NSDictionary *> *previous) {
    NSMutableDictionary *old=[NSMutableDictionary new],*current=[NSMutableDictionary new];
    for(NSDictionary *task in previous)old[task[@"session_id"]]=task;
    for(NSDictionary *task in items)current[task[@"session_id"]]=task;
    NSMutableArray *priority=[NSMutableArray new],*other=[NSMutableArray new];NSMutableSet *seen=[NSMutableSet new];
    // A newly blocked task leads; unchanged waiting tasks keep their position
    // even while their source continues emitting token/tool heartbeats.
    for(NSDictionary *task in items)if(TaskNeedsInput(task)) {
        NSDictionary *prior=old[task[@"session_id"]];
        if(!TaskNeedsInput(prior)||![prior[@"turn_id"] isEqual:task[@"turn_id"]]) {
            [priority addObject:task];[seen addObject:task[@"session_id"]];
        }
    }
    for(NSDictionary *task in previous) {
        NSDictionary *now=current[task[@"session_id"]];
        if(TaskNeedsInput(now)&&![seen containsObject:now[@"session_id"]]){[priority addObject:now];[seen addObject:now[@"session_id"]];}
    }
    for(NSDictionary *task in items)if(!TaskNeedsInput(task))[other addObject:task];
    [priority addObjectsFromArray:other];return priority;
}
static NSString *TaskHostID(NSDictionary *task) {
    NSString *value=task[@"host_id"];
    return [value isKindOfClass:NSString.class]&&value.length ? value : @"local";
}
static NSString *TaskProjectID(NSDictionary *task) {
    NSString *value=task[@"project_id"];
    return [value isKindOfClass:NSString.class]&&value.length ? value : @"unassigned";
}
static NSString *TaskProjectName(NSDictionary *task) {
    if([TaskProjectID(task) isEqualToString:@"unassigned"])return @"Others";
    NSString *value=task[@"project_name"];
    return [value isKindOfClass:NSString.class]&&value.length ? value : @"未分组项目";
}
static NSArray<NSDictionary *> *TasksForHost(NSArray<NSDictionary *> *source,NSString *host) {
    NSMutableArray *items=[NSMutableArray new];
    for(NSDictionary *task in source)if([TaskHostID(task) isEqualToString:host])[items addObject:task];
    return items;
}
static NSArray<NSArray<NSDictionary *> *> *ProjectsForTasks(NSArray<NSDictionary *> *items) {
    NSMutableDictionary<NSString *,NSMutableArray *> *groups=[NSMutableDictionary new];
    NSMutableArray<NSString *> *order=[NSMutableArray new];
    // The directory has a stable order independent of notification priority.
    for(NSDictionary *task in items) {
        NSString *key=TaskProjectID(task);
        if(!groups[key]) {groups[key]=[NSMutableArray new];[order addObject:key];}
        [groups[key] addObject:task];
    }
    NSMutableArray *result=[NSMutableArray new];
    for(NSString *key in order)if(![key isEqualToString:@"unassigned"])[result addObject:groups[key]];
    if(groups[@"unassigned"])[result addObject:groups[@"unassigned"]];
    return result;
}
static BOOL UpdateTaskHosts(id input,NSArray<NSDictionary *> *items) {
    NSArray *before=taskHosts;
    NSMutableArray *hosts=[NSMutableArray arrayWithObject:@{@"host_id":@"local",@"host_name":@"本机",@"status":@"connected"}];
    NSMutableSet *seen=[NSMutableSet setWithObject:@"local"];
    for(id entry in [input isKindOfClass:NSArray.class] ? input : @[]) {
        if(![entry isKindOfClass:NSDictionary.class])continue;
        NSString *identifier=entry[@"host_id"],*name=entry[@"host_name"],*status=entry[@"status"];
        if(![identifier isKindOfClass:NSString.class]||!identifier.length||identifier.length>128||[seen containsObject:identifier])continue;
        [hosts addObject:@{@"host_id":identifier,@"host_name":[name isKindOfClass:NSString.class]&&name.length ? [name substringToIndex:MIN(name.length,80)] : @"远程环境",
            @"status":[status isKindOfClass:NSString.class] ? [status substringToIndex:MIN(status.length,32)] : @"unknown"}];
        [seen addObject:identifier];if(hosts.count>=16)break;
    }
    // A retained completion keeps its environment selectable after disconnect.
    for(NSDictionary *task in items)if(![seen containsObject:TaskHostID(task)]&&hosts.count<160) {
        NSString *name=task[@"host_name"];
        [hosts addObject:@{@"host_id":TaskHostID(task),@"host_name":name.length ? name : @"远程环境",@"status":@"disconnected"}];[seen addObject:TaskHostID(task)];
    }
    taskHosts=[hosts copy];
    return ![before isEqualToArray:taskHosts];
}

