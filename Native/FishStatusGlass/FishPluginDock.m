// Included after the task manager. The Dock selects apps; tools belong to the
// selected app. No preference switch enables/disables either task presenter.
static NSPanel *pluginDrawerPanel;
static BOOL pluginDrawerShown;
static NSView *pluginDrawerGlass;
static NSArray<NSButton *> *pluginDrawerButtons;

static NSArray<NSDictionary *> *DockPluginEntries(void) {
    return @[@{@"id":@"cards",@"title":@"Active Tasks",@"symbol":@"text.bubble"},
             @{@"id":@"remote",@"title":@"Remote Viewer",@"symbol":@"desktopcomputer"},
             @{@"id":@"proxy",@"title":@"透明代理搭档",@"symbol":@"network"}];
}

@interface FishPluginDrawerActions : NSObject
- (void)openPlugin:(NSButton *)sender;
@end
@implementation FishPluginDrawerActions
- (void)openPlugin:(NSButton *)sender {
    NSString *identifier=DockPluginEntries()[sender.tag][@"id"];
    ClosePluginDrawer();
    if([identifier isEqualToString:@"proxy"])OpenDockProxy();
    else SelectDockPlugin([identifier isEqualToString:@"remote"]?FishDockRemote:FishDockCards);
}
@end
static FishPluginDrawerActions *pluginDrawerActions;

static void ClosePluginDrawer(void) {
    pluginDrawerShown=NO;AnimateDockPanel(pluginDrawerPanel,NO,YES);overlay.drawerButton.state=NSControlStateValueOff;
    overlay.drawerButton.accessibilityValue=@"已关闭";UpdateTaskAccessibility();
}
static void ClosePluginDrawerOnOutsideClick(NSPoint point) {
    if(!pluginDrawerShown)return;
    NSRect trigger=[statusPanel convertRectToScreen:[overlay convertRect:overlay.drawerButton.bounds fromView:overlay.drawerButton]];
    if(!NSPointInRect(point,trigger)&&!NSPointInRect(point,pluginDrawerPanel.frame))ClosePluginDrawer();
}
static void SelectDockPlugin(FishDockPlugin plugin) {
    ClosePluginDrawer();BOOL changed=activeDockPlugin!=plugin;
    if(changed) {
        CancelTaskAnimation();stackInsertionPending=nil;dockPluginSwitching=YES;
        if(activeDockPlugin==FishDockCards)AnimateDockPanel(taskPanel,NO,YES);else CloseTaskManager();
        activeDockPlugin=plugin;UpdateTaskRows();LayoutStatus();dockPluginSwitching=NO;
    }
    if(plugin==FishDockRemote)OpenTaskManager(nil);
    else if(!taskCardsShown)SetTaskMode(taskData.count?FishTaskFolded:FishTaskExpanded,YES);
    else if(changed&&TaskCardsPresent())AnimateDockPanel(taskPanel,YES,YES);
    UpdateTaskAccessibility();
}
static void LayoutPluginDrawer(void) {
    if(!pluginDrawerShown)return;
    if(!wantsVisible||!statusPanel.visible){ClosePluginDrawer();return;}
    NSRect dock=PaintedStatusRect(statusPanel.frame),screen=CurrentStatusScreen().visibleFrame;
    NSRect frame=NSMakeRect(0,0,284,226);
    frame.origin=NSMakePoint(NSMinX(dock)-12,NSMaxY(dock)+4);
    frame.origin.x=MIN(MAX(frame.origin.x,NSMinX(screen)+8),NSMaxX(screen)-8-NSWidth(frame));
    frame.origin.y=MIN(MAX(frame.origin.y,NSMinY(screen)+8),NSMaxY(screen)-8-NSHeight(frame));
    SetDockPanelFrame(pluginDrawerPanel,frame);
    pluginDrawerPanel.level=petWindow.level;pluginDrawerPanel.collectionBehavior=statusPanel.collectionBehavior;
    if(!pluginDrawerPanel.visible||DockPanelIsClosing(pluginDrawerPanel))AnimateDockPanel(pluginDrawerPanel,YES,YES);
    if(pluginDrawerPanel.parentWindow!=petWindow)[petWindow addChildWindow:pluginDrawerPanel ordered:NSWindowAbove];
}
static void TogglePluginDrawer(void) {
    if(pluginDrawerShown){ClosePluginDrawer();return;}
    if(!pluginDrawerPanel) {
        Class panelClass=FishPassiveStatusPanel.class;if(@available(macOS 26.0,*))panelClass=FishActiveStatusPanel.class;
        pluginDrawerPanel=[[panelClass alloc]initWithContentRect:NSMakeRect(0,0,284,226) styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        pluginDrawerPanel.title=@"插件抽屉";pluginDrawerPanel.opaque=NO;pluginDrawerPanel.backgroundColor=NSColor.clearColor;
        pluginDrawerPanel.hasShadow=NO;pluginDrawerPanel.hidesOnDeactivate=NO;pluginDrawerPanel.releasedWhenClosed=NO;pluginDrawerPanel.excludedFromWindowsMenu=YES;pluginDrawerPanel.floatingPanel=YES;
        NSView *canvas=pluginDrawerPanel.contentView;canvas.wantsLayer=YES;canvas.clipsToBounds=NO;
        NSView *content=[NSView new];
        if(@available(macOS 26.0,*)) {
            NSGlassEffectView *glass=[[NSGlassEffectView alloc]initWithFrame:NSMakeRect(12,12,260,202)];glass.style=NSGlassEffectViewStyleRegular;glass.cornerRadius=24;glass.contentView=content;pluginDrawerGlass=glass;
        } else {
            NSVisualEffectView *glass=[[NSVisualEffectView alloc]initWithFrame:NSMakeRect(12,12,260,202)];glass.material=NSVisualEffectMaterialHUDWindow;glass.blendingMode=NSVisualEffectBlendingModeBehindWindow;glass.state=NSVisualEffectStateActive;[glass addSubview:content];pluginDrawerGlass=glass;
        }
        [canvas addSubview:pluginDrawerGlass];content.frame=pluginDrawerGlass.bounds;
        NSTextField *title=[NSTextField labelWithString:@"插件"];title.font=[NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];title.textColor=NSColor.secondaryLabelColor;title.frame=NSMakeRect(20,170,220,18);[content addSubview:title];
        pluginDrawerActions=[FishPluginDrawerActions new];NSMutableArray *buttons=[NSMutableArray new];
        [DockPluginEntries() enumerateObjectsUsingBlock:^(NSDictionary *entry,NSUInteger i,BOOL *stop) {
            NSButton *button=[[FishTaskButton alloc]initWithFrame:NSMakeRect(12,118-i*48,236,42)];button.title=entry[@"title"];button.font=[NSFont systemFontOfSize:14];button.alignment=NSTextAlignmentLeft;
            button.image=[NSImage imageWithSystemSymbolName:entry[@"symbol"] accessibilityDescription:nil];button.imagePosition=NSImageLeft;button.bezelStyle=NSBezelStyleRecessed;button.bordered=YES;
            button.tag=i;button.target=pluginDrawerActions;button.action=@selector(openPlugin:);button.accessibilityLabel=entry[@"title"];[content addSubview:button];[buttons addObject:button];
        }];pluginDrawerButtons=buttons;
    }
    pluginDrawerButtons[0].state=RemoteViewerSelected()?NSControlStateValueOff:NSControlStateValueOn;
    pluginDrawerButtons[1].state=RemoteViewerSelected()?NSControlStateValueOn:NSControlStateValueOff;
    overlay.drawerButton.state=NSControlStateValueOn;overlay.drawerButton.accessibilityValue=@"已展开";
    pluginDrawerShown=YES;LayoutPluginDrawer();RefreshActiveAppearance();UpdateTaskAccessibility();
}
static void DisposePluginDock(void) {
    pluginDrawerShown=NO;StopDockPanelAnimation(pluginDrawerPanel,YES);[petWindow removeChildWindow:pluginDrawerPanel];[pluginDrawerPanel close];
    pluginDrawerPanel=nil;pluginDrawerGlass=nil;pluginDrawerButtons=nil;pluginDrawerActions=nil;
}
