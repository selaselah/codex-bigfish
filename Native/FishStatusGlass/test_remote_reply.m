#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.remote-reply338"
static NSURL *replyOpened;
static BOOL OpenReplyFixture(NSURL *url){replyOpened=url;return YES;}
#define FISH_TASK_OPEN_URL(url) OpenReplyFixture(url)
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main

@interface ReplyShortcutSpy : NSTextView
@property(nonatomic,copy) NSString *called;
@end
@implementation ReplyShortcutSpy
- (void)copy:(id)sender {self.called=@"copy";}
- (void)cut:(id)sender {self.called=@"cut";}
- (void)paste:(id)sender {self.called=@"paste";}
- (void)selectAll:(id)sender {self.called=@"all";}
@end
static NSEvent *ReplyKey(NSString *key,NSEventModifierFlags flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:0];
}
static NSBitmapImageRep *ReplyToolBitmap(NSButton *button) {
    NSBitmapImageRep *rep=[button bitmapImageRepForCachingDisplayInRect:button.bounds];
    [button cacheDisplayInRect:button.bounds toBitmapImageRep:rep];return rep;
}
static NSColor *ReplyToolPixel(NSButton *button,CGFloat x,CGFloat y) {
    NSBitmapImageRep *rep=ReplyToolBitmap(button);
    return [[rep colorAtX:MIN(rep.pixelsWide-1,(NSInteger)(x*rep.pixelsWide/NSWidth(button.bounds))) y:MIN(rep.pixelsHigh-1,(NSInteger)(y*rep.pixelsHigh/NSHeight(button.bounds)))] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
}
static NSString *ReplyID(NSInteger n){return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012ld",(long)n];}
static NSMutableDictionary *ReplyTask(NSInteger n,NSString *host,NSString *project){
    return [@{@"session_id":ReplyID(n),@"source_chat_id":ReplyID(n+100),@"host_id":host,@"host_name":host,@"project_id":project,@"project_name":project,@"title":[NSString stringWithFormat:@"聊天 %ld",(long)n],@"summary":@"最新消息仍保留在原来的列表中",@"state":@"working",@"turn_id":@"one",@"expires_at":@(NSDate.date.timeIntervalSince1970+3600)}mutableCopy];
}
static void ReplyPublish(NSArray *tasks){
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"tasks":tasks,@"hosts":@[@{@"host_id":@"local",@"host_name":@"本机"},@{@"host_id":@"ssh:fixture",@"host_name":@"远程"}]} options:0 error:nil];
    FishGlassStatusUpdateTasks([[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding].UTF8String);SettleTaskAnimation();
}
int main(int argc,const char **argv){@autoreleasepool{
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
    [AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.reply-notifications338"];
    permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(620,150,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";pet.releasedWhenClosed=NO;[pet orderFront:nil];
    NSMutableArray *items=[NSMutableArray new];for(NSInteger i=1;i<=12;i++)[items addObject:ReplyTask(i,@"local",i<=2?@"项目 A":@"项目 B")];[items addObject:ReplyTask(20,@"ssh:fixture",@"远程项目")];
    ReplyPublish(items);FishGlassStatusUpdate("工作中 · 13 项","working");SelectDockPlugin(FishDockRemote);SettleTaskAnimation();
    FishTaskManagerController *manager=taskManagerController;FishManagerRow *row=manager.rows[ReplyID(1)];
    NSArray *order=[manager.sessionOrder copy];CGFloat originalHeight=manager.contentHeight;NSRect next=manager.rows[ReplyID(2)].frame;
    Require(!manager.window.canBecomeKeyWindow,@"Browsing does not take keyboard focus");
    Require(row.menu.numberOfItems==2&&row.button.menu==row.menu&&[row.menu.itemArray[0].title isEqual:@"快捷发送消息…"]&&[row.menu.itemArray[1].title isEqual:@"查看"],@"Remote context menu has exactly reply/View");
    for(NSMenuItem *item in row.menu.itemArray)Require(item.offStateImage&&!item.image&&item.target==row,@"Menu symbols occupy the native state column");
    Require([row.button.accessibilityCustomActions[0].name isEqual:@"快捷发送消息"]&&[row.button.accessibilityCustomActions[1].name isEqual:@"查看"],@"VoiceOver keeps reply/View actions");
    [row openTask:nil];Require(!completedAcknowledgements.count&&[replyOpened.absoluteString containsString:ReplyID(101)],@"View uses original chat UUID without acknowledging completion");
    NSPredicate *visibleWindow=[NSPredicate predicateWithBlock:^BOOL(NSWindow *window,NSDictionary *bindings){return window.visible;}];
    NSUInteger windows=[NSApp.windows filteredArrayUsingPredicate:visibleWindow].count;
    [row quickReply:nil];FishReplyController *controller=manager.replyController;
    PumpFor(.08);
    // An unbundled command-line fixture may not be granted foreground status.
    // Keep the responder assertion unconditional; real first-activation typing
    // is verified in the running CoFish app, not inferred from this fixture.
    Require(manager.window.canBecomeKeyWindow&&manager.window.firstResponder==manager.replyController.editor,@"Explicit edit targets the native input responder");
    if(NSApp.active)Require(manager.window.keyWindow,@"When AppKit activates the fixture its editor panel stays key");
    else NSLog(@"FOCUS ENVIRONMENT: command-line fixture remains inactive; foreground keyboard input requires actual-app verification");
    Require([NSApp.windows filteredArrayUsingPredicate:visibleWindow].count==windows&&controller.view.superview==row&&[controller.thread isEqual:ReplyID(101)]&&[controller.host isEqual:@"local"]&&manager.window.canBecomeKeyWindow&&!controller.canSend,@"Reply expands under the exact row in the existing panel, with keyboard focus and no new window");
    Require(manager.contentHeight==originalHeight+42&&NSHeight(row.frame)==86&&NSMinY(manager.rows[ReplyID(2)].frame)==NSMinY(next)+42&&NSHeight(row.superview.frame)==130,@"Empty reply is one compact30pt input; only its42pt expansion reflows following rows and the project group");
    Require(controller.statusLabel.hidden&&!controller.statusLabel.stringValue.length&&controller.view.scroll.borderType==NSNoBorder&&controller.view.inputSurface.layer.cornerRadius==15,@"Empty input has a rounded fill and no border or permanent instructions");
    [row layoutSubtreeIfNeeded];
    Require(!row.titleLabel.hidden&&!row.messageLabel.hidden&&[row.titleLabel.stringValue isEqual:@"聊天 1"]&&[row.messageLabel.stringValue isEqual:@"最新消息仍保留在原来的列表中"]&&NSMinY(row.titleLabel.frame)>=NSMaxY(row.messageLabel.frame),@"Editing retains a separate title line above the latest message, without concatenation or a dot separator");
    Require(![row.button.accessibilityValue containsString:@" · "]&&[row.button.accessibilityValue containsString:@"\n"],@"Accessible state and preview retain their own lines without a decorative separator");
    NSUInteger buttons=0;for(NSView *child in controller.view.inputSurface.subviews)if([child isKindOfClass:NSButton.class])buttons++;
    Require(buttons==0&&!row.dismissButton.hidden&&!row.hideSessionButton.hidden&&row.dismissButton.state==NSControlStateValueOn,@"Editing retains the original reply/View tools with selected reply state; no send control exists in the input");
    Require([row.dismissButton.image.TIFFRepresentation isEqual:[NSImage imageWithSystemSymbolName:@"bubble.circle.fill" accessibilityDescription:nil].TIFFRepresentation]&&CGColorGetAlpha(row.dismissButton.layer.backgroundColor)==0&&((NSButtonCell *)row.dismissButton.cell).showsStateBy==NSNoCellMask&&((NSButtonCell *)row.dismissButton.cell).highlightsBy!=NSNoCellMask,@"Expanded input uses the filled SF Symbol without a second selected bezel, retaining native press feedback");
    Require([row.dismissButton.contentTintColor isEqual:NSColor.labelColor],@"Active filled reply stays monochrome rather than adopting the accent color");
    for(FishManagerToolButton *tool in @[row.dismissButton,row.hideSessionButton]) {
        NSColor *ink=tool.contentTintColor;NSAppearance *savedAppearance=tool.appearance;
        tool.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
        NSBitmapImageRep *restInk=ReplyToolBitmap(tool);
        [tool updateTrackingAreas];[tool mouseEntered:nil];
        Require([tool.contentTintColor isEqual:ink]&&[ink isEqual:NSColor.labelColor],@"Hover adds only its gray disk, preserving the neutral glyph color");
        Require(tool.pointerInside&&!tool.highlighted&&(tool.toolTracking.options&NSTrackingActiveAlways),@"Both directory tools track inactive-window hover without simulating a press");
        NSBitmapImageRep *hoverInk=ReplyToolBitmap(tool);NSUInteger opaqueInk=0;
        for(NSInteger y=0;y<restInk.pixelsHigh;y++)for(NSInteger x=0;x<restInk.pixelsWide;x++) {
            NSColor *before=[[restInk colorAtX:x y:y]colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
            if(before.alphaComponent<.99)continue;
            NSColor *after=[[hoverInk colorAtX:x y:y]colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];opaqueInk++;
            Require(before.redComponent<.25&&fabs(before.redComponent-before.greenComponent)<.01&&fabs(before.greenComponent-before.blueComponent)<.01&&fabs(before.redComponent-after.redComponent)<.01&&fabs(before.greenComponent-after.greenComponent)<.01&&fabs(before.blueComponent-after.blueComponent)<.01,@"Actual solid glyph pixels remain black and unchanged on hover");
        }
        Require(opaqueInk>4,@"Pixel comparison covers real opaque glyph ink, not an empty transparent image");
        tool.appearance=savedAppearance;
        NSColor *hover=ReplyToolPixel(tool,10,1),*corner=ReplyToolPixel(tool,.1,.1);
        NSLog(@"TOOL HOVER PIXEL: %@ corner %@",hover,corner);
        Require(hover.alphaComponent>.1&&hover.redComponent<.8&&fabs(hover.redComponent-hover.greenComponent)<.02&&fabs(hover.greenComponent-hover.blueComponent)<.02&&corner.alphaComponent<.02,@"Actual hover backing pixels are neutral gray in a circle with transparent corners, not white");
        [tool mouseExited:nil];Require(!tool.pointerInside&&ReplyToolPixel(tool,10,1).alphaComponent<.02,@"Leaving a tool removes its hover disk without leaving a selected bezel");
        [tool mouseEntered:nil];tool.enabled=NO;Require(!tool.pointerInside&&ReplyToolPixel(tool,10,1).alphaComponent<.02,@"Disabled tool clears hover");tool.enabled=YES;
    }
    NSRect toolFrame=row.dismissButton.frame;
    Require(row.dismissButton.bezelStyle==NSBezelStyleCircular&&NSWidth(toolFrame)==NSHeight(toolFrame)&&row.dismissButton.layer.cornerRadius==NSHeight(toolFrame)/2,@"Selected reply uses circular native rollover and pressed geometry");
    [row.dismissButton highlight:YES];
    Require([row.dismissButton.contentTintColor isEqual:NSColor.labelColor],@"Mouse-down does not recolor the active glyph");
    Require(row.dismissButton.highlighted&&NSEqualRects(row.dismissButton.frame,toolFrame)&&row.dismissButton.layer.cornerRadius==NSHeight(toolFrame)/2,@"Pressing a selected tool preserves its circular outline and size");
    [row.dismissButton highlight:NO];
    NSPoint inputPoint=[controller.view.inputSurface convertPoint:NSMakePoint(25,18) toView:row.superview];
    NSView *hit=[row hitTest:inputPoint];
    Require(hit!=row.button&&(hit==controller.editor||[hit isDescendantOf:controller.view.inputSurface]),@"Header navigation never covers the compact text field");
    Require(NSWidth(controller.view.scroll.frame)==NSWidth(controller.view.inputSurface.bounds)-24&&NSMaxY(controller.view.frame)<NSMinY(row.button.frame),@"Text uses full width without the old send-button slot; header tools remain separate");
    NSPoint replyPoint=[row.dismissButton convertPoint:NSMakePoint(10,10) toView:row.superview];
    Require([row hitTest:replyPoint]==row.dismissButton,@"Selected reply tool remains directly clickable");
    [row showHover:YES];controller.editor.string=@"工具切换草稿";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    [row.dismissButton performClick:nil];
    Require(!manager.replySession&&!row.replyView&&row.dismissButton.state==NSControlStateValueOff&&[controller.draft.text isEqual:@"工具切换草稿"],@"Clicking selected reply tool collapses input, deselects the tool and preserves draft");
    Require(!row.titleLabel.hidden&&!row.messageLabel.hidden&&row.dismissButton.layer.cornerRadius==NSHeight(row.dismissButton.bounds)/2,@"Collapsing preserves the two-line header and circular tool geometry");
    Require([row.dismissButton.image.TIFFRepresentation isEqual:[NSImage imageWithSystemSymbolName:@"bubble.circle" accessibilityDescription:nil].TIFFRepresentation],@"Collapsed input restores the matching outline SF Symbol");
    Require([row.dismissButton.contentTintColor isEqual:NSColor.labelColor],@"Collapsed outline and active fill share the same monochrome ink");
    [row.dismissButton performClick:nil];
    Require([manager.replySession isEqual:row.sessionID]&&row.replyView&&row.dismissButton.state==NSControlStateValueOn&&[controller.editor.string isEqual:@"工具切换草稿"],@"Clicking reply tool again restores input, selected state and draft");
    controller.editor.string=@"短消息";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];[manager.window.contentView layoutSubtreeIfNeeded];
    [controller.editor.layoutManager ensureLayoutForTextContainer:controller.editor.textContainer];
    NSRect line=[controller.editor.layoutManager lineFragmentRectForGlyphAtIndex:0 effectiveRange:NULL];line.origin.x+=controller.editor.textContainerOrigin.x;line.origin.y+=controller.editor.textContainerOrigin.y;
    NSRect actualLine=[controller.editor convertRect:line toView:controller.view.inputSurface];
    Require(fabs(NSMidY(actualLine)-NSMidY(controller.view.inputSurface.bounds))<.75,@"Actual native single-line box is vertically centered in the input surface");
    controller.editor.string=@"";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    Require(controller.editor.textContainerInset.height>=6,@"Empty placeholder shares the measured centered line inset within the new single-line height");
    NSPoint titlePoint=[row convertPoint:NSMakePoint(40,NSHeight(row.bounds)-20) toView:row.superview];
    Require([row hitTest:titlePoint]==row.button,@"Transparent composer header does not intercept navigation outside the send icon");
    if(argc>1&&strcmp(argv[1],"--render")==0){
        NSString *mode=argc>3?[NSString stringWithUTF8String:argv[3]]:@"short";
        if([mode containsString:@"dark"])manager.window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        if([mode containsString:@"short"])controller.editor.string=@"继续优化一下这里的间距";
        if([mode containsString:@"multi"])controller.editor.string=@"第一行，保留聊天上下文。\n第二行，输入按需增高。\n第三行，周围的聊天仍可见。";
        if([mode containsString:@"narrow"]){[manager.window setContentSize:NSMakeSize(320,520)];[manager layoutContent];}
        if([mode containsString:@"error"]){controller.editor.string=@"保留这条草稿";controller.draft.detail=@"暂时无法连接，请稍后重试。";}
        if([mode containsString:@"narrow"]){items[0][@"title"]=@"整理华语女歌手历代排行并继续优化很长的聊天标题";ReplyPublish(items);}
        controller.draft.text=controller.editor.string;[controller updateControls];[manager layoutContent];[manager.window.contentView layoutSubtreeIfNeeded];PumpFor(.25);
        if([mode containsString:@"collapsed"]){[row.dismissButton performClick:nil];[row showHover:YES];[manager.window.contentView layoutSubtreeIfNeeded];}
        if([mode containsString:@"hover"])[(FishManagerToolButton *)row.dismissButton mouseEntered:nil];
        if([mode containsString:@"viewhover"]){[(FishManagerToolButton *)row.dismissButton mouseExited:nil];[(FishManagerToolButton *)row.hideSessionButton mouseEntered:nil];}
        if([mode containsString:@"pressed"])[row.dismissButton highlight:YES];
        NSView *view=manager.window.contentView;NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];[view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];[[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:[NSString stringWithUTF8String:argv[2]] atomically:YES];
        FishGlassStatusDestroy();[pet close];return 0;
    }
    controller.editor.string=@"\n\n  ";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    Require(controller.view.inputHeight==30&&NSHeight(row.frame)==86&&!controller.canSend&&[controller.editor.string isEqual:@"\n\n  "],@"Whitespace-only drafts stay one-line without being trimmed or becoming sendable");
    controller.editor.string=[@"自动换行的内容" stringByPaddingToLength:120 withString:@"自动换行的内容" startingAtIndex:0];[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    Require(controller.view.inputHeight>30,@"Typing beyond the available width grows the field without explicit newline");
    controller.editor.string=@"第一行\n第二行\n第三行";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    Require(controller.view.inputHeight>30&&controller.view.inputHeight<108&&NSHeight(row.frame)==[controller.view heightForWidth:NSWidth(controller.view.bounds)]+8,@"Native line layout grows the input and owning row together without a fixed empty editor");
    controller.editor.string=[@"很长的多行消息会在输入条里继续换行，不改变目标聊天。\n" stringByPaddingToLength:2400 withString:@"很长的多行消息会在输入条里继续换行，不改变目标聊天。\n" startingAtIndex:0];[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    Require(controller.view.inputHeight==108&&controller.view.scroll.hasVerticalScroller&&NSHeight(row.frame)==164,@"Long input stops growing at108pt and scrolls inside the field");
    controller.editor.string=@"";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    Require(NSHeight(row.frame)==86&&controller.statusLabel.hidden,@"Deleting text returns to compact height without reserving a feedback row");
    __block NSUInteger sends=0;__block FishReplyCompletion finish;__block NSString *sentID;
    controller.sender=^(NSString *t,NSString *host,NSString *text,NSString *messageID,FishReplyCompletion completion){
        Require([t isEqual:ReplyID(101)]&&[host isEqual:@"local"]&&text.length,@"Sender receives original host/thread and explicit text only");sends++;sentID=messageID;finish=completion;
    };
    controller.editor.string=@"测试草稿";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];NSString *draftID=controller.draft.messageID;controller.editor.selectedRange=NSMakeRange(2,0);
    items[0][@"summary"]=@"最新消息刷新";ReplyPublish(items);
    Require(manager.replyController==controller&&controller.view.superview==row&&[controller.editor.string isEqual:@"测试草稿"]&&controller.editor.selectedRange.location==2&&manager.window.firstResponder==controller.editor&&[manager.sessionOrder isEqual:order],@"Live updates preserve editor, caret, keyboard focus, draft and session ordering");
    [manager.window performKeyEquivalent:ReplyKey(@"\r",NSEventModifierFlagCommand)];[controller send:nil];
    Require(sends==1&&controller.draft.pending&&!controller.editor.editable&&!controller.canSend&&!controller.statusLabel.hidden&&[controller.statusLabel.stringValue isEqual:@"正在发送…"]&&[sentID isEqual:draftID],@"Cmd Return submits once; in-flight duplicate is disabled");
    [manager.rows[ReplyID(2)] quickReply:nil];Require([manager.replySession isEqual:ReplyID(1)],@"Pending send cannot change its target");
    [controller textView:controller.editor doCommandBySelector:@selector(cancelOperation:)];[manager.rows[ReplyID(2)] quickReply:nil];Require([manager.replySession isEqual:ReplyID(1)]&&controller.view.superview==row,@"Reopening another row while a hidden send is pending reveals the owning row");
    finish(NO,NO,@"未连接，草稿保留");Require([controller.editor.string isEqual:@"测试草稿"]&&controller.canSend&&[controller.draft.messageID isEqual:draftID]&&row.replyView&&!controller.statusLabel.hidden&&NSHeight(row.frame)>86,@"Known failure keeps inline input and stable retry identity");
    [controller send:nil];Require(sends==2&&[sentID isEqual:draftID],@"Explicit retry uses the same client message ID");finish(NO,YES,@"结果未确认");
    [controller send:nil];[manager closeReply];[row quickReply:nil];
    Require(sends==2&&!controller.canSend&&[controller.editor.string isEqual:@"测试草稿"]&&!controller.statusLabel.hidden,@"Unknown delivery survives collapse/reopen and blocks identical resubmission");
    controller.editor.string=@"另一条消息";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];Require(![controller.draft.messageID isEqual:draftID]&&controller.canSend,@"A deliberate new message gets a new ID");
    [controller send:nil];finish(YES,NO,@"已发送");
    Require(sends==3&&!controller.editor.string.length&&!manager.replySession&&!row.replyView&&[row.messageLabel.stringValue isEqual:@"已发送"]&&manager.presented&&manager.window.visible&&manager.contentHeight==originalHeight&&!manager.window.canBecomeKeyWindow,@"Only accepted input clears draft and collapses input, preserving the directory and showing receipt");
    [row quickReply:nil];controller.editor.string=@"保留草稿 A";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    [manager.rows[ReplyID(2)] quickReply:nil];controller.editor.string=@"保留草稿 B";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];
    [row quickReply:nil];Require([controller.editor.string isEqual:@"保留草稿 A"]&&row.replyView&&manager.rows[ReplyID(2)].replyView==nil,@"Switching rows preserves independent drafts and opens exactly one inline editor");
    [manager.headings.firstObject performClick:nil];Require(!manager.replySession&&!controller.view.superview&&row.hidden,@"Project collapse suspends its inline input");
    [manager.headings.firstObject performClick:nil];[row quickReply:nil];Require([controller.editor.string isEqual:@"保留草稿 A"],@"Project reopen retains the chat draft");
    manager.tabs.selectedSegment=1;[manager selectHost:manager.tabs];[manager.rows[ReplyID(20)] quickReply:nil];
    Require([controller.host isEqual:@"ssh:fixture"]&&[controller.thread isEqual:ReplyID(120)]&&!controller.editor.string.length,@"Remote row is routed using the exact host and original chat ID");
    controller.editor.string=@"远程草稿";[controller textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.editor]];manager.tabs.selectedSegment=0;[manager selectHost:manager.tabs];row=manager.rows[ReplyID(1)];[row quickReply:nil];Require([controller.editor.string isEqual:@"保留草稿 A"],@"Machine switching preserves isolated drafts");
    ReplyShortcutSpy *spy=[[ReplyShortcutSpy alloc]initWithFrame:NSMakeRect(0,0,100,90)];NSTextView *original=controller.editor;controller.editor=spy;controller.view.scroll.documentView=spy;[manager.window makeFirstResponder:spy];
    NSArray *keys=@[@"a",@"c",@"v",@"x"],*calls=@[@"all",@"copy",@"paste",@"cut"];
    for(NSUInteger i=0;i<keys.count;i++)Require([manager.window performKeyEquivalent:ReplyKey(keys[i],NSEventModifierFlagCommand)]&&[spy.called isEqual:calls[i]],@"Editing shortcuts route to this editor without touching the real clipboard");
    controller.editor=original;controller.view.scroll.documentView=original;[manager.window makeFirstResponder:original];controller.editor.string=@"";[controller.editor.undoManager removeAllActions];[controller.editor insertText:@"可撤销" replacementRange:NSMakeRange(NSNotFound,0)];
    [manager.window performKeyEquivalent:ReplyKey(@"z",NSEventModifierFlagCommand)];Require(!controller.editor.string.length,@"Cmd Z undo works in inline input");
    [manager.window performKeyEquivalent:ReplyKey(@"z",NSEventModifierFlagCommand|NSEventModifierFlagShift)];Require([controller.editor.string isEqual:@"可撤销"],@"Shift Cmd Z redo works");
    Require(![controller handleKeyEquivalent:ReplyKey(@"\r",0)],@"Plain Return remains a newline");
    [controller textView:original doCommandBySelector:@selector(cancelOperation:)];Require(!manager.replySession,@"Escape collapses the input without discarding draft");
    FishManagerRow *last=manager.rows[ReplyID(12)];[last quickReply:nil];
    NSRect target=[manager.document convertRect:last.bounds fromView:last];NSRect viewport=manager.scroll.contentView.bounds;
    Require(NSMinY(target)>=NSMinY(viewport)-1&&NSMaxY(target)<=NSMaxY(viewport)+1&&controller.view.superview==last,@"Explicit reply reveals the entire bottom-row input in a long directory");
    CloseTaskManager();SettleTaskAnimation();Require(!manager.window.keyWindow&&controller.draft.text!=nil,@"Closing the viewer releases focus without losing draft");OpenTaskManager(nil);SettleTaskAnimation();
    Require(!permanentlyHiddenSessions.count&&!completedAcknowledgements.count&&[manager.sessionOrder isEqual:order],@"No inline operation acknowledges, hides or reorders chats");
    FishGlassStatusDestroy();Require(controller.disposed&&!controller.view.superview,@"Teardown invalidates asynchronous callbacks and detaches input");[pet close];[AppearancePreferences()removePersistentDomainForName:FISH_APPEARANCE_PREFERENCES_DOMAIN];
    NSLog(@"PASS: single-line30pt input, reply/View header tools and selected-toggle draft preservation, no send button, shortcut submission, centered native line/placeholder, light input surface, native multiline growth/capped scrolling/contextual errors; inline placement/group height/header hit testing/AX; no new window; focus/shortcuts/undo; stable live refresh/drafts/project/host; send/mock retry/unknown lock/accepted collapse; long-list reveal; teardown; zero real messages");
}}
