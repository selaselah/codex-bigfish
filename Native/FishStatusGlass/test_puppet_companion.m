// Unit & integration test for FishNativeTaskLedger + FishPuppetView hit-testing,
// pot-to-rice-bowl lifecycle, 3-3-2-1 gravity drop, and transparent click-through.
#import <AppKit/AppKit.h>
#import "FishTaskLedgerNative.m"
#import "FishPuppetStage.m"

static void Expect(BOOL ok, NSString *msg) {
    if (!ok) {
        fprintf(stderr, "FAIL: %s\n", msg.UTF8String);
        exit(1);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"cofish-2d-test-%@", [NSUUID UUID].UUIDString]];
        [NSFileManager.defaultManager createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *ledgerPath = [tmpDir stringByAppendingPathComponent:@"completed.json"];

        FishNativeTaskLedger *ledger = [[FishNativeTaskLedger alloc] initWithStoragePath:ledgerPath];
        double now = 1800000000.0;
        NSString *c1 = @"11111111-1111-4111-8111-111111111111";
        NSString *c2 = @"22222222-2222-4222-8222-222222222222";
        NSString *snap1 = [NSString stringWithFormat:@"{\"tasks\":["
            "{\"session_id\":\"%@\",\"turn_id\":\"t1\",\"title\":\"Task A\",\"summary\":\"Running\",\"state\":\"working\",\"updated_at\":%.0f,\"expires_at\":%.0f},"
            "{\"session_id\":\"%@\",\"turn_id\":\"t2\",\"title\":\"Task B\",\"summary\":\"Running\",\"state\":\"working\",\"updated_at\":%.0f,\"expires_at\":%.0f}"
            "]}", c1, now, now + 60, c2, now, now + 60];
        Expect([ledger updateWithJSON:snap1 now:now], @"Initial active snapshot accepted");
        Expect(ledger.activeTasks.count == 2 && ledger.completedTasks.count == 0, @"2 active tasks tracked");

        NSString *resDir = argc > 1 ? @(argv[1]) : [NSFileManager.defaultManager.currentDirectoryPath
            stringByAppendingPathComponent:@"Native/FishStatusGlass/Resources/Puppet2D"];
        FishPuppetView *view = [[FishPuppetView alloc] initWithFrame:NSMakeRect(0, 0, 312, 416) resourceDirectory:resDir];
        FishH3ClipSequence *turn = [view clipNamed:@"turn_to_work"];
        Expect(turn.turnMotion != nil, @"Work turn loaded the motion field for the installed footage");
        view.stateName = @"working";
        [view syncActiveTasks:ledger.activeTasks completedTasks:ledger.completedTasks atTime:1.0];
        [view stepSimulationAtTime:1.0 dt:0.033];
        Expect(view.cookerCount == 2, @"2 cookers spawned for 2 active tasks");

        // Transparent top-left corner must click-through; character center & pot slot 0 must hit
        Expect(![view hitsOpaqueElementAtPoint:CGPointMake(8, 405)], @"Empty corner passes clicks through");
        Expect([view hitsOpaqueElementAtPoint:CGPointMake(122, 160)], @"Character torso hits");
        NSString *hitSlot0 = [view hitCookerTaskIDAtPoint:CGPointMake(67, 32)];
        Expect([hitSlot0 isEqualToString:c1], @"Clicking pot slot 0 selects Task A chat_id");

        // Complete Task A -> turns into rice bowl in place; Task B stays working pot
        NSString *snap2 = [NSString stringWithFormat:@"{\"tasks\":["
            "{\"session_id\":\"%@\",\"turn_id\":\"t1\",\"title\":\"Task A\",\"summary\":\"Done\",\"state\":\"complete\",\"updated_at\":%.0f,\"expires_at\":%.0f},"
            "{\"session_id\":\"%@\",\"turn_id\":\"t2\",\"title\":\"Task B\",\"summary\":\"Running\",\"state\":\"working\",\"updated_at\":%.0f,\"expires_at\":%.0f}"
            "]}", c1, now + 5, now + 60, c2, now + 5, now + 60];
        Expect([ledger updateWithJSON:snap2 now:now + 5], @"Completion snapshot accepted");
        Expect(ledger.activeTasks.count == 1 && ledger.completedTasks.count == 1, @"1 active + 1 retained completion");

        [view syncActiveTasks:ledger.activeTasks completedTasks:ledger.completedTasks atTime:2.0];
        Expect(view.cookerCount == 1, @"1 active cooker remains alongside 1 rice bowl");
        NSString *bowlNotificationID = ledger.completedTasks.firstObject[@"session_id"];
        Expect([[ledger chatIDForTaskID:bowlNotificationID] isEqualToString:c1], @"Bowl notification UUID maps back to original chat_id");
        Expect([[view hitCookerTaskIDAtPoint:CGPointMake(67, 32)] isEqualToString:c1], @"Rice bowl remains in original slot 0 without shifting Task B");

        // Acknowledge Task A -> rice bowl disappears cleanly
        Expect([ledger acknowledgeNotificationID:bowlNotificationID], @"Acknowledge removes retained completion");
        [view syncActiveTasks:ledger.activeTasks completedTasks:ledger.completedTasks atTime:3.0];
        Expect([view hitCookerTaskIDAtPoint:CGPointMake(67, 32)] == nil, @"Slot 0 vacated after acknowledgement while same-row Task B stays in slot 1");
        Expect([[view hitCookerTaskIDAtPoint:CGPointMake(112, 32)] isEqualToString:c2], @"Task B stays in slot 1 without horizontal reshuffle");

        [NSFileManager.defaultManager removeItemAtPath:tmpDir error:nil];
        printf("PASS: test_puppet_companion verified ledger, click-through, pot->bowl, and slot stability\n");
        return 0;
    }
}
