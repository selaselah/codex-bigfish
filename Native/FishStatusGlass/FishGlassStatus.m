#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <stdatomic.h>
#import <objc/message.h>
#import <objc/runtime.h>

#define FISH_EXPORT __attribute__((visibility("default")))
static NSString *const FishDisplayName=@"CoFish";
#ifndef FISH_TASK_ACTION_MOUSE_LOCATION
#define FISH_TASK_ACTION_MOUSE_LOCATION() NSEvent.mouseLocation
#endif
typedef NS_ENUM(NSInteger,FishTaskMode) { FishTaskHidden, FishTaskFolded, FishTaskExpanded };
static atomic_int ready = 0;
static void ToggleTasks(void);
static void LayoutTasks(void);
static void UpdateTaskAccessibility(void);
static void EnsureTaskPanel(void);
static void LayoutStatus(void);
static void SetTasksExpanded(BOOL expanded, BOOL animated);
static void UpdateTaskRows(void);
static NSArray<NSDictionary *> *StackTaskItems(void);
static void RefreshActiveAppearance(void);
static void CancelTaskAnimation(void);
static void CycleTaskCards(void);
static void PreparePetDrag(void);
static void SetTaskMode(FishTaskMode mode, BOOL animated);
static void CancelEdgeReturn(void);
static void FinishPetDrag(void);
static NSWindow *FindPetWindow(void);
static void BeginStatusDrag(NSPoint cursor);
static void MoveStatusDrag(NSWindow *window,NSPoint desired,NSPoint cursor);
static void EndStatusDrag(BOOL moved,NSPoint cursor);
static void CancelStatusDrag(void);
static NSScreen *CurrentStatusScreen(void);
static void DismissTaskNotification(NSString *sessionID, NSString *turnID);
static void PermanentlyHideTaskNotification(NSString *sessionID);
static void ApplyVisibleTasks(BOOL refresh);
static void LayoutTaskActions(void);
static NSUserDefaults *AppearancePreferences(void);
typedef NS_ENUM(NSInteger,FishDockPlugin) { FishDockCards, FishDockRemote };
static FishDockPlugin activeDockPlugin=FishDockCards;
static BOOL dockPluginSwitching;
static BOOL RemoteViewerSelected(void);
static void SelectDockPlugin(FishDockPlugin plugin);
static void TogglePluginDrawer(void);
static void LayoutPluginDrawer(void);
static void ClosePluginDrawer(void);
static void ClosePluginDrawerOnOutsideClick(NSPoint point);
static NSRect PaintedStatusRect(NSRect canvas);
static void DisposePluginDock(void);
static void OpenDockProxy(void);
static CGFloat StatusDockWidth(CGFloat maximum);
typedef NS_ENUM(NSInteger,FishActiveTaskFilter) { FishActiveTaskAll, FishActiveTaskDone, FishActiveTaskRunning, FishActiveTaskAsking };
static NSArray<NSDictionary *> *ActiveTaskPageItems(void);
static NSUInteger ActiveTaskPageCount(void);
static void UpdateActiveTaskToolbar(void);
static void SelectActiveTaskFilter(FishActiveTaskFilter filter);
static void ChangeActiveTaskPage(NSInteger delta);
static void RevealActiveTask(NSString *sessionID);
static void OpenTaskManager(NSString *sessionID);
static void RefreshTaskManager(void);
static void CloseTaskManager(void);
static void ToggleTaskManager(void);
static void RefreshTaskManagerFromDock(void);
static void LayoutAnchoredTaskManager(void);
static void DisposeTaskManager(void);
static BOOL DockPanelsAnimating(void);
static BOOL DockPanelIsClosing(NSPanel *panel);
static void AnimateDockPanel(NSPanel *panel,BOOL show,BOOL animated);
static void SetDockPanelFrame(NSPanel *panel,NSRect frame);
static void FinishDockPanelAnimation(NSPanel *panel);
static void FinishAllDockPanelAnimations(void);
static void ReapplyDockPanelAnimations(void);
static void CancelAllDockPanelAnimations(void);
// Fixed transparent canvas room, not an inset of any glass shape. In the
// single-card canvas an action otherwise ends only1pt below the window edge.
static const CGFloat TaskActionShadowPadding=8;

@interface FishTaskButton : NSButton
@end
@implementation FishTaskButton
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
@end

// A status click still opens the task list. Crossing the same 4pt threshold as
// the pet's own drag gesture instead moves the parent, never just its accessory.
@interface FishStatusDragButton : FishTaskButton
@property(nonatomic, weak) NSWindow *dragWindow;
@property(nonatomic) NSPoint downScreen;
@property(nonatomic) NSPoint downOrigin;
@property(nonatomic) BOOL pressed;
@property(nonatomic) BOOL dragged;
@end
@implementation FishStatusDragButton
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)mouseDown:(NSEvent *)event {
    self.dragWindow = self.window.parentWindow;
    self.downScreen = [event.window convertPointToScreen:event.locationInWindow];
    BeginStatusDrag(self.downScreen);
    self.downOrigin = self.dragWindow.frame.origin;
    self.pressed = YES;
    self.dragged = NO;
    [self highlight:YES];
}
- (void)mouseDragged:(NSEvent *)event {
    if (!self.pressed) return;
    NSPoint screen = [event.window convertPointToScreen:event.locationInWindow];
    NSPoint delta = NSMakePoint(screen.x-self.downScreen.x,screen.y-self.downScreen.y);
    if (!self.dragged && hypot(delta.x,delta.y) <= 4) return;
    if (!self.dragged) { PreparePetDrag(); self.downOrigin=self.dragWindow.frame.origin; }
    self.dragged = YES;
    [self highlight:NO];
    // Absolute desktop coordinates avoid feedback as this button's own window
    // moves. Existing move observers keep the status and all task cards attached.
    MoveStatusDrag(self.dragWindow,NSMakePoint(self.downOrigin.x+delta.x,self.downOrigin.y+delta.y),screen);
}
- (void)mouseUp:(NSEvent *)event {
    if (!self.pressed) return;
    NSPoint screen = [event.window convertPointToScreen:event.locationInWindow];
    NSPoint local = [self convertPoint:[self.window convertPointFromScreen:screen] fromView:nil];
    BOOL click = !self.dragged && NSPointInRect(local,self.bounds);
    BOOL moved = self.dragged;
    self.pressed = NO;
    self.dragWindow = nil;
    [self highlight:NO];
    EndStatusDrag(moved,screen);
    if (click) [self sendAction:self.action to:self.target];
    self.dragged=NO;
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (!window) { self.pressed=NO;self.dragged=NO; self.dragWindow=nil; [self highlight:NO];CancelStatusDrag(); }
    [super viewWillMoveToWindow:window];
}
@end

// Decorative counts float over the icon, without changing its image or slot.
@interface FishTaskCountBadge : NSView
@property(nonatomic,copy) NSString *text;
@property(nonatomic,strong) NSColor *textColor;
@property(nonatomic,strong) NSColor *fillColor;
@end
@implementation FishTaskCountBadge
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *shape=[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:7 yRadius:7];
    [(self.fillColor?:[NSColor colorWithSRGBRed:.94 green:.95 blue:.97 alpha:.72])setFill];[shape fill];
    NSDictionary *attributes=@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightSemibold],NSForegroundColorAttributeName:self.textColor?:NSColor.darkGrayColor};
    NSSize size=[self.text sizeWithAttributes:attributes];
    [self.text drawAtPoint:NSMakePoint(round(NSMidX(self.bounds)-size.width/2),round(NSMidY(self.bounds)-size.height/2)) withAttributes:attributes];
}
@end

// Equal icon slots and one selected capsule share the Dock's existing glass.
// No second background encloses the Tab group.
@interface FishActiveTaskTabs : NSControl
@property(nonatomic,copy) NSArray<NSNumber *> *counts;
@property(nonatomic,copy) NSArray<NSButton *> *buttons;
@property(nonatomic,copy) NSArray<FishTaskCountBadge *> *badges;
@property(nonatomic) NSInteger selectedSegment;
@end
@implementation FishActiveTaskTabs
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (instancetype)initWithFrame:(NSRect)frame {
    if(!(self=[super initWithFrame:frame]))return nil;
    self.accessibilityRole=NSAccessibilityTabGroupRole;self.accessibilityLabel=@"任务筛选";
    NSMutableArray *buttons=[NSMutableArray new];
    for(NSInteger i=0;i<4;i++) {
        NSButton *button=[[FishStatusDragButton alloc]initWithFrame:NSZeroRect];
        button.bordered=NO;button.imagePosition=NSImageOnly;button.tag=i;
        button.target=self;button.action=@selector(selectTab:);
        [self addSubview:button];[buttons addObject:button];
    }
    self.buttons=buttons;self.accessibilityChildren=buttons;self.clipsToBounds=NO;
    NSMutableArray *badges=[NSMutableArray new];
    for(NSInteger i=1;i<4;i++) {
        FishTaskCountBadge *badge=[FishTaskCountBadge new];badge.accessibilityElement=NO;badge.accessibilityHidden=YES;
        [self addSubview:badge];[badges addObject:badge];
    }
    self.badges=badges;
    self.counts=@[@0,@0,@0,@0];return self;
}
- (NSSize)intrinsicContentSize { return NSMakeSize(160,32); }
- (void)layout {
    [super layout];
    for(NSButton *button in self.buttons) {
        button.frame=NSMakeRect(button.tag*40,0,40,self.bounds.size.height);
        if(button.tag) {
            FishTaskCountBadge *badge=self.badges[button.tag-1];
            CGFloat width=MAX(14,ceil([badge.text sizeWithAttributes:@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightSemibold]}].width)+6);
            badge.frame=NSMakeRect(NSMaxX(button.frame)-2-width,18,width,14);
        }
    }
}
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect selection=NSInsetRect(self.buttons[self.selectedSegment].frame,2,2);
    [[NSColor.labelColor colorWithAlphaComponent:.10]setFill];
    [[NSBezierPath bezierPathWithRoundedRect:selection xRadius:14 yRadius:14]fill];
}
- (void)selectTab:(NSButton *)sender {
    self.selectedSegment=sender.tag;[self sendAction:self.action to:self.target];
}
- (void)setCounts:(NSArray<NSNumber *> *)counts {
    if([_counts isEqualToArray:counts])return;_counts=[counts copy];
    [self rebuildImages];
}
- (void)setSelectedSegment:(NSInteger)segment {
    if(_selectedSegment==segment)return;_selectedSegment=segment;[self rebuildImages];
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance];[self rebuildImages]; }
- (void)rebuildImages {
    if(self.counts.count!=4)return;
    CGFloat badgeOpacity=.72;
    NSArray *names=@[@"All",@"Done",@"Running",@"Asking"];
    NSArray *symbols=@[@"square.stack",@"checkmark.circle",@"arrow.triangle.2.circlepath",@"questionmark.bubble"];
    NSArray *selectedSymbols=@[@"square.stack.fill",@"checkmark.circle.fill",@"arrow.triangle.2.circlepath.circle.fill",@"questionmark.bubble.fill"];
    for(NSInteger i=0;i<4;i++) {
        NSString *label=i==0?names[i]:[NSString stringWithFormat:@"%@，%@ 项",names[i],self.counts[i]];
        BOOL selected=self.selectedSegment==i;
        NSString *name=selected?selectedSymbols[i]:symbols[i];
        NSColor *tint=i==1?NSColor.systemGreenColor:(i==3?NSColor.systemBlueColor:NSColor.labelColor);
        // Each status keeps one color. SF Symbols supplies the outline/fill
        // silhouette and native knockout; selection never adds a second color.
        NSImageSymbolConfiguration *configuration=[NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
        if(@available(macOS 13.0,*))configuration=[configuration configurationByApplyingConfiguration:NSImageSymbolConfiguration.configurationPreferringMonochrome];
        NSImage *symbol=[[NSImage imageWithSystemSymbolName:name accessibilityDescription:label]imageWithSymbolConfiguration:configuration];
        symbol.size=NSMakeSize(16,16);symbol.template=YES;
        NSButton *button=self.buttons[i];button.image=symbol;button.imageScaling=NSImageScaleNone;button.contentTintColor=tint;
        button.state=selected?NSControlStateValueOn:NSControlStateValueOff;
        button.toolTip=label;button.accessibilityLabel=label;
        button.accessibilityValue=selected?@"已选择":@"未选择";
        if(i) {
            FishTaskCountBadge *badge=self.badges[i-1];
            badge.text=self.counts[i].unsignedIntegerValue>99?@"99+":self.counts[i].stringValue;
            // All three counts share pale translucent surfaces. Running's
            // count stays black for contrast, including in dark appearance.
            badge.textColor=i==1?[NSColor colorWithSRGBRed:.12 green:.48 blue:.25 alpha:1]:(i==3?[NSColor colorWithSRGBRed:.10 green:.38 blue:.78 alpha:1]:NSColor.blackColor);
            badge.fillColor=i==1?[NSColor colorWithSRGBRed:.80 green:.96 blue:.84 alpha:badgeOpacity]:(i==3?[NSColor colorWithSRGBRed:.78 green:.88 blue:1 alpha:badgeOpacity]:[NSColor colorWithSRGBRed:.94 green:.95 blue:.97 alpha:badgeOpacity]);
            badge.needsDisplay=YES;
        }
    }
    self.needsLayout=YES;self.needsDisplay=YES;
}
@end

@interface FishStatusOverlay : NSView
@property(nonatomic, strong) NSView *pill;
@property(nonatomic, strong) NSVisualEffectView *backdrop;
@property(nonatomic, strong) NSView *glass;
@property(nonatomic, strong) NSView *content;
@property(nonatomic, strong) NSTextField *caption;
@property(nonatomic, strong) NSButton *taskButton;
@property(nonatomic, strong) NSButton *disclosureButton;
@property(nonatomic,strong) NSButton *drawerButton,*remoteButton,*refreshButton,*statusButton;
@property(nonatomic,strong) NSImageView *bubbleIcon;
@property(nonatomic,strong) NSView *pluginGroup,*toolPill,*toolContent;
@property(nonatomic,strong) NSBox *divider;
@property(nonatomic,weak) NSScrollView *remoteHostScroll;
@property(nonatomic,strong) FishActiveTaskTabs *taskFilters;
@property(nonatomic,strong) NSButton *previousTaskPage,*nextTaskPage;
@property(nonatomic) CGFloat remoteHostWidth;
- (void)updatePluginSelection;
@property(nonatomic) BOOL liquidGlass;
- (void)updateCaption:(NSString *)caption tone:(NSString *)tone;
- (void)updateDisclosure:(BOOL)expanded shown:(BOOL)shown upward:(BOOL)upward;
@end

@implementation FishStatusOverlay
- (BOOL)isFlipped { return NO; }
- (NSView *)hitTest:(NSPoint)point {
    // The environment selector is a real toolbar control, not a drag target.
    NSScrollView *hosts=self.remoteHostScroll;
    if(hosts&&!hosts.hidden) {
        NSPoint local=[hosts.superview convertPoint:point fromView:self];
        if(NSPointInRect(local,hosts.frame))return [hosts hitTest:local];
    }
    if(!self.taskFilters.hidden&&NSPointInRect(point,[self convertRect:self.taskFilters.bounds fromView:self.taskFilters]))return [self.taskFilters hitTest:[self.taskFilters.superview convertPoint:point fromView:self]];
    for(NSButton *button in @[self.drawerButton,self.remoteButton,self.disclosureButton,self.refreshButton,self.previousTaskPage,self.nextTaskPage,self.statusButton])
        if(!button.hidden&&NSPointInRect(point,[self convertRect:button.bounds fromView:button]))return button;
    if(NSPointInRect(point,[self convertRect:self.pluginGroup.bounds fromView:self.pluginGroup]))return self.taskButton;
    return NSPointInRect(point,self.pill.frame)?self.statusButton:nil;
}
- (void)toggleTasks:(id)sender { if(RemoteViewerSelected())ToggleTaskManager();else CycleTaskCards(); }
- (void)refreshRemote:(id)sender { RefreshTaskManagerFromDock(); }
- (void)filterTasks:(FishActiveTaskTabs *)sender { SelectActiveTaskFilter(sender.selectedSegment); }
- (void)previousTasks:(id)sender { ChangeActiveTaskPage(-1); }
- (void)nextTasks:(id)sender { ChangeActiveTaskPage(1); }
- (void)openDrawer:(id)sender { TogglePluginDrawer(); }
- (void)showCards:(id)sender { SelectDockPlugin(FishDockCards); }
- (void)showRemote:(id)sender { SelectDockPlugin(FishDockRemote); }
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.wantsLayer = YES;
    self.clipsToBounds = NO;
    self.layer.backgroundColor = NSColor.clearColor.CGColor;
    self.pill = [[NSView alloc] initWithFrame:NSZeroRect];
    self.pill.wantsLayer = YES;
    self.pill.clipsToBounds = NO;
    self.pill.layer.shadowColor = NSColor.blackColor.CGColor;
    self.pill.layer.shadowOpacity = .12f;
    self.pill.layer.shadowRadius = 4;
    self.pill.layer.shadowOffset = CGSizeMake(0, -1.5);
    [self addSubview:self.pill];

    self.content = [[NSView alloc] initWithFrame:NSZeroRect];
    if (@available(macOS 26.0, *)) {
        // Use the same direct native Liquid Glass surface as task cards.
        NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:NSZeroRect];
        glass.style = NSGlassEffectViewStyleRegular;
        glass.cornerRadius = 20;
        glass.contentView = self.content;
        self.glass = glass;
        self.liquidGlass = YES;
        [self.pill addSubview:glass];
    } else {
        self.backdrop = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
        self.backdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        self.backdrop.material = NSVisualEffectMaterialHUDWindow;
        self.backdrop.state = NSVisualEffectStateActive;
        self.backdrop.wantsLayer = YES;
        self.backdrop.layer.cornerRadius = 20;
        self.backdrop.layer.masksToBounds = YES;
        [self.pill addSubview:self.backdrop];
        self.glass = self.backdrop;
        [self.backdrop addSubview:self.content];
    }
    self.caption = [NSTextField labelWithString:@""];
    self.caption.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    self.caption.textColor = NSColor.labelColor;
    self.caption.alignment = NSTextAlignmentCenter;
    self.caption.lineBreakMode = NSLineBreakByTruncatingTail;
    self.caption.maximumNumberOfLines = 1;
    self.caption.selectable = NO;
    self.caption.accessibilityLabel = @"桌宠状态";

    self.disclosureButton = [[FishStatusDragButton alloc] initWithFrame:NSZeroRect];
    self.disclosureButton.bordered = NO;
    self.disclosureButton.imagePosition = NSImageOnly;
    self.disclosureButton.contentTintColor = NSColor.labelColor;
    self.disclosureButton.target = self;
    self.disclosureButton.action = @selector(toggleTasks:);
    self.pluginGroup=[NSView new];self.pluginGroup.clipsToBounds=NO;[self.content addSubview:self.pluginGroup];
    self.toolPill=[NSView new];self.toolPill.clipsToBounds=NO;self.toolContent=[NSView new];self.toolContent.clipsToBounds=NO;
    [self.content addSubview:self.toolPill];[self.toolPill addSubview:self.toolContent];
    self.divider=[NSBox new];self.divider.boxType=NSBoxSeparator;[self.content addSubview:self.divider];
    [self.toolContent addSubview:self.caption];
    [self.toolContent addSubview:self.disclosureButton];
    self.refreshButton=[[FishStatusDragButton alloc]initWithFrame:NSZeroRect];self.refreshButton.bordered=NO;self.refreshButton.image=[NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:nil];self.refreshButton.imagePosition=NSImageOnly;self.refreshButton.target=self;self.refreshButton.action=@selector(refreshRemote:);self.refreshButton.accessibilityLabel=@"刷新 Remote Viewer";self.refreshButton.hidden=YES;[self.toolContent addSubview:self.refreshButton];
    self.taskFilters=[[FishActiveTaskTabs alloc]initWithFrame:NSZeroRect];self.taskFilters.target=self;self.taskFilters.action=@selector(filterTasks:);[self.toolContent addSubview:self.taskFilters];
    self.previousTaskPage=[self pageButton:@"chevron.left" label:@"上一页" action:@selector(previousTasks:)];
    self.nextTaskPage=[self pageButton:@"chevron.right" label:@"下一页" action:@selector(nextTasks:)];
    self.drawerButton=[self pluginButton:@"square.grid.2x2" label:@"插件抽屉" action:@selector(openDrawer:)];
    self.remoteButton=[self pluginButton:@"desktopcomputer" label:@"Remote Viewer" action:@selector(showRemote:)];
    self.bubbleIcon=[[NSImageView alloc]initWithFrame:NSZeroRect];self.bubbleIcon.image=[NSImage imageWithSystemSymbolName:@"text.bubble" accessibilityDescription:nil];[self.pluginGroup addSubview:self.bubbleIcon];
    [self updateDisclosure:NO shown:NO upward:YES];
    self.taskButton = [[FishStatusDragButton alloc] initWithFrame:NSZeroRect];
    self.taskButton.bordered = NO;
    self.taskButton.transparent = YES;
    self.taskButton.target = self;
    self.taskButton.action = @selector(showCards:);
    self.taskButton.accessibilityLabel = @"Active Tasks";
    self.taskButton.toolTip = nil;
    [self addSubview:self.taskButton];
    self.statusButton=[[FishStatusDragButton alloc]initWithFrame:NSZeroRect];self.statusButton.bordered=NO;self.statusButton.transparent=YES;self.statusButton.target=self;self.statusButton.action=@selector(toggleTasks:);[self addSubview:self.statusButton];
    [self updatePluginSelection];return self;
}
- (NSButton *)pluginButton:(NSString *)symbol label:(NSString *)label action:(SEL)action {
    NSButton *button=[[FishStatusDragButton alloc]initWithFrame:NSZeroRect];button.bordered=NO;button.imagePosition=NSImageOnly;button.image=[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];button.target=self;button.action=action;button.accessibilityLabel=label;[self.pluginGroup addSubview:button];return button;
}
- (NSButton *)pageButton:(NSString *)symbol label:(NSString *)label action:(SEL)action {
    NSButton *button=[[FishStatusDragButton alloc]initWithFrame:NSZeroRect];button.bordered=NO;button.imagePosition=NSImageOnly;
    button.image=[[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium]];
    button.target=self;button.action=action;button.accessibilityLabel=label;button.toolTip=label;[self.toolContent addSubview:button];return button;
}
- (void)updatePluginSelection {
    self.refreshButton.hidden=!RemoteViewerSelected();
    self.caption.hidden=YES;self.caption.accessibilityHidden=YES;self.remoteHostScroll.hidden=!RemoteViewerSelected();
    self.statusButton.accessibilityHidden=YES;
    self.taskFilters.hidden=self.previousTaskPage.hidden=self.nextTaskPage.hidden=RemoteViewerSelected();
    UpdateActiveTaskToolbar();
    self.taskButton.state=RemoteViewerSelected()?NSControlStateValueOff:NSControlStateValueOn;self.remoteButton.state=RemoteViewerSelected()?NSControlStateValueOn:NSControlStateValueOff;
    self.remoteButton.contentTintColor=RemoteViewerSelected()?NSColor.controlAccentColor:NSColor.secondaryLabelColor;self.bubbleIcon.contentTintColor=RemoteViewerSelected()?NSColor.secondaryLabelColor:NSColor.controlAccentColor;
    self.caption.textColor=NSColor.labelColor;
    self.taskButton.accessibilityLabel=@"Active Tasks";self.taskButton.accessibilityValue=RemoteViewerSelected()?@"未选择":@"已选择";self.remoteButton.accessibilityValue=RemoteViewerSelected()?@"已选择":@"未选择";
}
- (void)updateCaption:(NSString *)caption tone:(NSString *)tone {
    // The task presenter has a name; live work counts do not label other apps.
    self.caption.stringValue = @"Active Tasks";
    self.caption.accessibilityValue = @"Active Tasks";
    self.statusButton.accessibilityLabel=@"Active Tasks";self.statusButton.accessibilityValue=@"Active Tasks";
    self.needsLayout = YES;
    [self layoutSubtreeIfNeeded];
}
- (void)updateDisclosure:(BOOL)expanded shown:(BOOL)shown upward:(BOOL)upward {
    BOOL pointsUp = shown ? !upward : upward;
    NSImage *image = [NSImage imageWithSystemSymbolName:pointsUp ? @"chevron.up" : @"chevron.down" accessibilityDescription:nil];
    self.disclosureButton.image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold]];
    self.disclosureButton.accessibilityLabel = expanded ? @"折叠任务列表" : (shown ? @"收缩任务卡片" : @"显示任务卡片");
    self.disclosureButton.accessibilityValue = upward ? @"卡片向上展开" : @"卡片向下展开";
    self.disclosureButton.toolTip = nil;
}
- (void)layout {
    [super layout];
    CGFloat total=StatusDockWidth(self.bounds.size.width-24),width=112,tools=total-width-8;
    CGFloat x=floor((self.bounds.size.width-total)/2);
    self.pill.frame=NSMakeRect(x,5,total,40);self.pluginGroup.frame=NSMakeRect(0,0,width,40);self.toolPill.frame=NSMakeRect(width+8,0,tools,40);self.divider.frame=NSMakeRect(width+3.5,10,1,20);
    self.backdrop.frame=self.glass.frame=self.content.frame=self.pill.bounds;
    self.toolContent.frame=self.toolPill.bounds;
    self.drawerButton.frame=NSMakeRect(4,4,32,32);self.remoteButton.frame=NSMakeRect(width-36,4,32,32);
    self.bubbleIcon.frame=NSMakeRect(48,12,16,16);
    CGFloat reserved=RemoteViewerSelected()?92:60;self.caption.frame=NSMakeRect(16,11,tools-reserved,18);
    self.remoteHostScroll.frame=NSMakeRect(8,4,MAX(1,tools-84),32);
    self.refreshButton.frame=NSMakeRect(tools-68,8,24,24);self.disclosureButton.frame=NSMakeRect(tools-36,8,24,24);
    CGFloat tabsWidth=self.taskFilters.intrinsicContentSize.width,pageX=tabsWidth+16;
    self.taskFilters.frame=NSMakeRect(8,4,tabsWidth,32);
    self.previousTaskPage.frame=NSMakeRect(pageX,8,24,24);self.nextTaskPage.frame=NSMakeRect(pageX+28,8,24,24);
    self.taskButton.frame=NSMakeRect(x+40,9,32,32);
    self.statusButton.frame=NSMakeRect(x+NSMinX(self.toolPill.frame)+8,9,tools-(RemoteViewerSelected()?76:44),32);
    for(NSView *surface in @[self.pill]) {CGPathRef shadow=CGPathCreateWithRoundedRect(surface.bounds,20,20,NULL);surface.layer.shadowPath=shadow;CGPathRelease(shadow);}

}
@end


// This passive accessory never takes real keyboard focus. The two AppKit SPI
// appearance queries mirror the active-material handling found in local Codex
// mini. They affect painting only; isKeyWindow / NSApp.keyWindow stay truthful.
@interface FishPassiveStatusPanel : NSPanel
@end
@implementation FishPassiveStatusPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end
@interface FishActiveStatusPanel : FishPassiveStatusPanel
@end
@implementation FishActiveStatusPanel
- (BOOL)_hasActiveAppearance { return YES; }
- (BOOL)_hasActiveAppearanceIgnoringKeyFocus { return YES; }
@end

static FishStatusOverlay *overlay;
static NSPanel *statusPanel;
static __weak NSWindow *petWindow;
static NSMutableArray *observers;
static BOOL wantsVisible = YES;
static BOOL layingOut = NO;
static BOOL layingOutTasks = NO;
static BOOL refreshingAppearance = NO;
static NSPanel *taskPanel;
static NSScrollView *taskScroll;
static NSView *taskDocument;
static NSView *taskListSurface;
static NSMutableDictionary *taskRows;
@class FishTaskActionOverlay;
static FishTaskActionOverlay *taskActionOverlay;
static id taskActionScrollObserver;
static NSArray<NSDictionary *> *taskData;
// Full lifecycle snapshot stays intact; only card presentation is filtered.
static NSArray<NSDictionary *> *taskSnapshot;
static NSMutableArray<NSString *> *completedAcknowledgements;
static NSMutableDictionary<NSString *,NSString *> *dismissedTaskTurns;
static NSMutableSet<NSString *> *permanentlyHiddenSessions;
static NSUserDefaults *notificationPreferences;
static NSString *const HiddenSessionDefaultsKey=@"PermanentlyHiddenSessionIDs";
static NSString *const NotificationPreferencesDomain=@"local.desktop.rebuiltbigfish.tasknotifications";
static BOOL UsesIsolatedFixturePreferences(void) {
    NSArray *args=NSProcessInfo.processInfo.arguments;
    return [args containsObject:@"--cofish-integration-test-root"];
}
static NSString *selectedTaskID;
static NSArray<NSString *> *stackOrder;
static NSString *stackInsertionPending;
static FishActiveTaskFilter activeTaskFilter=FishActiveTaskAll;
static NSUInteger activeTaskPage;
static const NSUInteger ActiveTaskPageSize=5;
static BOOL tasksExpanded = NO;
static BOOL taskCardsShown = YES;
static CGFloat petTaskOffset = 0;
static BOOL applyingPetOffset = NO;
static const BOOL tasksExpandUpward = YES;
static BOOL taskRowsExpandUpward = YES;
static id outsideClickMonitor;
static id localClickMonitor;
typedef struct { float x,y,screenX,screenY; int phase; } FishAvatarPointer;
static FishAvatarPointer avatarPointerQueue[128];
static NSPoint contextPointerPoint;
static CFTimeInterval contextPointerAt=-100;
static BOOL contextPointerValid=NO;
static void CaptureContextPointer(NSEvent *event) {
    if(event.type!=NSEventTypeRightMouseDown || event.window!=petWindow)return;
    contextPointerPoint=[event.window convertPointToScreen:event.locationInWindow];contextPointerAt=CACurrentMediaTime();contextPointerValid=YES;
}
static NSUInteger avatarPointerHead,avatarPointerCount;
static void CaptureAvatarPointer(NSEvent *event) {
    if(event.window!=petWindow || !petWindow.contentView)return;
    int phase=event.type==NSEventTypeLeftMouseDown ? 1 : event.type==NSEventTypeLeftMouseDragged ? 2 : event.type==NSEventTypeLeftMouseUp ? 3 : 0;
    if(!phase)return;
    NSView *content=petWindow.contentView;NSPoint p=[content convertPoint:event.locationInWindow fromView:nil];
    NSPoint screen=[petWindow convertPointToScreen:event.locationInWindow];
    FishAvatarPointer value={(p.x-NSMinX(content.bounds))/MAX(1,NSWidth(content.bounds)),(p.y-NSMinY(content.bounds))/MAX(1,NSHeight(content.bounds)),screen.x,screen.y,phase};
    if(content.flipped)value.y=1-value.y;
    @synchronized(FishStatusOverlay.class) {
        if(avatarPointerCount==128) { avatarPointerHead=0;avatarPointerCount=1;avatarPointerQueue[0]=(FishAvatarPointer){0,0,0,0,4};return; }
        avatarPointerQueue[(avatarPointerHead+avatarPointerCount)%128]=value;avatarPointerCount++;
    }
}
static NSArray *originalAccessibilityChildren;
static BOOL taskAnimationActive = NO;
static BOOL preparingTaskAnimation = NO;
static BOOL taskAnimationNeedsRefresh = NO;
static BOOL taskAnimationUpward = YES;
static NSPoint taskAnimationAnchor;
static NSTimer *taskAnimationTimer;
static NSView *taskAnimationHost;
static NSArray *taskAnimationEntries;
static CFTimeInterval taskAnimationStart;
static NSUInteger taskAnimationGeneration;
static CGFloat taskAnimationStackFrom;
static CGFloat taskAnimationStackTo;
static CGFloat taskAnimationPetFrom;
static CGFloat taskAnimationPetTo;
static BOOL taskAnimationListTransition;

static const CGFloat TaskCardWidth = 330;
static const CGFloat TaskCardHeight = 56;
static const CGFloat TaskPanelWidth = 350;
static const CGFloat TaskRowStep = 64;
static const CGFloat TaskListMaxHeight = 332;
// The top row's actions protrude 7pt and retain an 8pt shadow. A scrollable
// document needs this space itself; the window's spare height is not enough.
static const CGFloat TaskListDocumentPadding = 16;
static const CGFloat PetEdgeMargin = 16;
static NSTimer *edgeReturnTimer;
static __weak NSWindow *edgeReturnWindow;
static NSPoint edgeReturnFrom,edgeReturnTo;
static CFTimeInterval edgeReturnStart;
static NSUInteger edgeReturnGeneration;
static BOOL applyingEdgeReturn = NO;
static BOOL applyingStatusDrag = NO,statusDragActive = NO;
static __weak NSWindow *freeFrameWindow;
static Class freeFrameOriginalClass,freeFrameClass;
static IMP freeFrameOriginalIMP;
static IMP freeFrameOriginalLevelIMP;
static NSWindowLevel freeFrameOriginalLevel;
static NSPoint statusDockOffset;
static NSScreen *statusDragScreen,*edgeReturnScreen;
#ifdef FISH_STATUS_DRAG_TESTING
static NSArray<NSScreen *> *statusDragTestScreens;
#endif
static NSArray<NSScreen *> *StatusDragScreens(void) {
#ifdef FISH_STATUS_DRAG_TESTING
    if (statusDragTestScreens) return statusDragTestScreens;
#endif
    return NSScreen.screens;
}

// Keep the Unity window's class identity intact: AppKit accessibility caches
// that identity. Guard public frame/level setters only for this instance;
// other windows in this process retain their original rules.
static NSRect StatusAnchoredFrame(id window,SEL command,NSRect proposed,NSScreen *screen) {
    if (window==freeFrameWindow) return proposed;
    return ((NSRect(*)(id,SEL,NSRect,NSScreen *))freeFrameOriginalIMP)(window,command,proposed,screen);
}
static void StatusFloatingLevel(id window,SEL command,NSWindowLevel requested) {
    // UniWinC's topmost option requests popup-menu level101. Stay above normal
    // apps at the floating level instead, leaving system panels above the pet.
    if(window==freeFrameWindow)requested=NSFloatingWindowLevel;
    ((void(*)(id,SEL,NSWindowLevel))freeFrameOriginalLevelIMP)(window,command,requested);
}
static void RestoreAvatarFrameConstraint(void) {
    if (freeFrameClass && method_getImplementation(class_getInstanceMethod(freeFrameClass,@selector(constrainFrameRect:toScreen:)))==(IMP)StatusAnchoredFrame)
        class_replaceMethod(freeFrameClass,@selector(constrainFrameRect:toScreen:),freeFrameOriginalIMP,method_getTypeEncoding(class_getInstanceMethod(freeFrameClass,@selector(constrainFrameRect:toScreen:))));
    if (freeFrameClass && method_getImplementation(class_getInstanceMethod(freeFrameClass,@selector(setLevel:)))==(IMP)StatusFloatingLevel) {
        class_replaceMethod(freeFrameClass,@selector(setLevel:),freeFrameOriginalLevelIMP,method_getTypeEncoding(class_getInstanceMethod(freeFrameClass,@selector(setLevel:))));
        if(freeFrameWindow)freeFrameWindow.level=freeFrameOriginalLevel;
    }
    freeFrameWindow=nil;freeFrameClass=Nil;freeFrameOriginalClass=Nil;
}
static void InstallAvatarFrameConstraint(NSWindow *window) {
    if (freeFrameWindow==window) return;RestoreAvatarFrameConstraint();
    Class owner=object_getClass(window);Method method=class_getInstanceMethod(owner,@selector(constrainFrameRect:toScreen:));
    freeFrameOriginalIMP=method_getImplementation(method);freeFrameWindow=window;freeFrameOriginalClass=owner;freeFrameClass=owner;
    class_replaceMethod(owner,@selector(constrainFrameRect:toScreen:),(IMP)StatusAnchoredFrame,method_getTypeEncoding(method));
    Method level=class_getInstanceMethod(owner,@selector(setLevel:));
    freeFrameOriginalLevelIMP=method_getImplementation(level);freeFrameOriginalLevel=window.level;
    class_replaceMethod(owner,@selector(setLevel:),(IMP)StatusFloatingLevel,method_getTypeEncoding(level));
    window.level=NSFloatingWindowLevel;
}
static BOOL TaskCardsPresent(void) { return !RemoteViewerSelected() && taskCardsShown && (taskData.count>0 || tasksExpanded); }
static NSDictionary *TaskWithID(NSString *sessionID) {
    for(NSDictionary *task in taskData)if([task[@"session_id"] isEqualToString:sessionID])return task;
    return nil;
}
static NSString *ChatIDForTask(NSDictionary *task) {
    return task[@"chat_id"] ?: task[@"session_id"];
}
static BOOL RetainedCompletion(NSDictionary *task) {
    return [task[@"state"] isEqualToString:@"complete"] && [task[@"retained"] boolValue];
}
static void QueueCompletedAcknowledgement(NSDictionary *task) {
    if(!RetainedCompletion(task))return;
    NSString *sid=task[@"completion_id"] ?: task[@"session_id"];
    @synchronized(FishStatusOverlay.class) {
        if(!completedAcknowledgements)completedAcknowledgements=[NSMutableArray new];
        if(![completedAcknowledgements containsObject:sid])[completedAcknowledgements addObject:sid];
    }
}
static void LoadHiddenSessions(void) {
    if(permanentlyHiddenSessions)return;
    if(!notificationPreferences)notificationPreferences=[[NSUserDefaults alloc] initWithSuiteName:UsesIsolatedFixturePreferences()?@"local.desktop.cofish.fixture.tasknotifications":NotificationPreferencesDomain];
    permanentlyHiddenSessions=[NSMutableSet new];
    id saved=[notificationPreferences objectForKey:HiddenSessionDefaultsKey];
    if([saved isKindOfClass:NSArray.class])for(id sid in saved)
        if([sid isKindOfClass:NSString.class] && [[NSUUID alloc] initWithUUIDString:sid])
            [permanentlyHiddenSessions addObject:[sid lowercaseString]];
}
static BOOL SessionPermanentlyHidden(NSString *sessionID) {
    LoadHiddenSessions();return sessionID && [permanentlyHiddenSessions containsObject:sessionID.lowercaseString];
}
#import "FishTaskGroups.m"
#import "FishActiveTasks.m"
static NSArray<NSDictionary *> *DisplayedTaskItems(void) {
    NSArray *page=ActiveTaskPageItems();if(page.count)return page;
    if(activeTaskFilter!=FishActiveTaskAll)return @[@{@"session_id":@"",@"title":@[@"",@"暂无已完成任务",@"暂无正在运行的任务",@"暂无等待回复的任务"][activeTaskFilter],@"summary":@""}];
    BOOL restorable=NO;for(NSDictionary *task in taskSnapshot)if(!SessionPermanentlyHidden(ChatIDForTask(task)))restorable=YES;
    return @[@{@"session_id":@"",@"title":!taskSnapshot.count ? @"暂无进行中的任务" : (restorable ? @"本轮通知已关闭" : @"任务通知已隐藏"),
        @"summary":restorable ? @"点击对应电饭锅可重新显示" : @"新的聊天开始后会显示在这里"}];
}
static NSArray<NSDictionary *> *StackTaskItems(void) {
    NSMutableArray *items=[NSMutableArray new];
    NSSet *page=[NSSet setWithArray:[ActiveTaskPageItems()valueForKey:@"session_id"]];
    for(NSString *sid in stackOrder) { NSDictionary *task=TaskWithID(sid);if(task&&[page containsObject:sid])[items addObject:task]; }
    return items;
}
static void PromoteStackTask(NSString *sid) {
    NSMutableArray *order=[stackOrder mutableCopy] ?: [NSMutableArray new];
    [order removeObject:sid];[order insertObject:sid atIndex:0];stackOrder=order;selectedTaskID=[sid copy];
}
static NSRect PetDockFrame(void) {
    NSRect frame=petWindow.frame;
    frame.origin.y-=petTaskOffset;
    return frame;
}
static NSScreen *PetDockScreen(void) { return CurrentStatusScreen(); }

static CGFloat DesiredPetTaskOffset(void) {
    if (!wantsVisible) return 0;
    // Keep the status dock fixed: add 8 pt without cards, and bring the avatar
    // 16 pt closer to the folded stack. Expanded retains the folded position.
    CGFloat reserve=TaskCardsPresent() ? TaskCardHeight+16+(MIN(MAX(ActiveTaskPageItems().count,1),3)-1)*6+8-16 : 8;
    return reserve;
}
static void ApplyPetTaskOffset(CGFloat offset) {
    if (!petWindow || fabs(offset-petTaskOffset)<.001) return;
    NSRect dock=PetDockFrame(),status=statusPanel.frame,cards=taskPanel.frame;
    applyingPetOffset=YES;
    [petWindow setFrameOrigin:NSMakePoint(dock.origin.x,dock.origin.y+offset)];
    // NSWindow snaps positions to screen points. Keep the actual applied offset
    // so repeated animation ticks never accumulate a virtual-anchor drift.
    petTaskOffset=petWindow.frame.origin.y-dock.origin.y;
    if (statusPanel) [statusPanel setFrame:status display:NO];
    if (taskPanel) [taskPanel setFrame:cards display:NO];
    ReapplyDockPanelAnimations();applyingPetOffset=NO;
}

// The row owns an outer glass surface, whose contentView is this native button.
// A weak link avoids button <-> glass ownership cycles. The actual button keeps
// its target/action/AX identity; its clipping cannot crop its glass ancestor.
@interface FishTaskActionButton : FishTaskButton
@property(nonatomic,weak) NSView *glass;
@property(nonatomic) BOOL pointerInside;
- (NSView *)makeSurface;
- (void)updatePointerInside:(BOOL)inside;
@end
@implementation FishTaskActionButton
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self=[super initWithFrame:frame])) return nil;
    self.title=@"";
    self.controlSize=NSControlSizeSmall;
    self.bezelStyle=NSBezelStyleCircular;
    self.showsBorderOnlyWhileMouseInside=YES;
    if (@available(macOS 26.0, *)) {
        self.bordered=YES;
        self.imagePosition=NSImageOnly;
    } else {
        self.bordered=YES;
        self.bezelStyle=NSBezelStyleCircular;
        self.imagePosition=NSImageOnly;
    }
    return self;
}
- (NSView *)makeSurface {
    if (@available(macOS 26.0, *)) {
        NSGlassEffectView *glass=[[NSGlassEffectView alloc] initWithFrame:self.frame];
        glass.style=NSGlassEffectViewStyleRegular;
        glass.cornerRadius=NSWidth(glass.bounds)/2;
        glass.contentView=self;
        glass.toolTip=self.toolTip;
        if (@available(macOS 27.0, *)) glass.effectIsInteractive=YES;
        self.glass=glass;
        return glass;
    }
    return self;
}
- (void)updatePointerInside:(BOOL)inside {
    inside=inside && self.enabled && !self.hidden && self.window!=nil;
    if(inside==self.pointerInside)return;
    self.pointerInside=inside;
    // Use AppKit's rollover bezel, not a pressed-state highlight or a painted
    // overlay. Forward transitions from our ActiveAlways tracking so the same
    // native feedback works while this passive window is inactive.
    NSEvent *event=[NSEvent enterExitEventWithType:inside ? NSEventTypeMouseEntered : NSEventTypeMouseExited
        location:[self.window convertPointFromScreen:FISH_TASK_ACTION_MOUSE_LOCATION()]
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:self.window.windowNumber context:nil eventNumber:0 trackingNumber:0 userData:NULL];
    if(inside)[self.cell mouseEntered:event];else [self.cell mouseExited:event];
    self.needsDisplay=YES;
}
- (void)setHidden:(BOOL)hidden {
    if(hidden)[self updatePointerInside:NO];
    [super setHidden:hidden];
    self.glass.hidden=hidden;
}
@end

static NSView *TaskActionSurface(NSButton *button) {
    return ((FishTaskActionButton *)button).glass ?: button;
}
static NSButton *TaskActionButton(NSView *surface) {
    if([surface isKindOfClass:NSButton.class])return (NSButton *)surface;
    if(@available(macOS 26.0,*)) {
        if([surface isKindOfClass:NSGlassEffectView.class])return (NSButton *)((NSGlassEffectView *)surface).contentView;
    }
    return nil;
}

@interface FishTaskActionOverlay : NSView
@property(nonatomic,strong) NSTrackingArea *hoverTracking;
- (void)refreshHover;
@end
@implementation FishTaskActionOverlay
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if(self.hoverTracking)[self removeTrackingArea:self.hoverTracking];
    self.hoverTracking=[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved|NSTrackingActiveAlways
        owner:self userInfo:nil];
    [self addTrackingArea:self.hoverTracking];
}
- (void)refreshHover { LayoutTaskActions();UpdateTaskAccessibility(); }
- (void)mouseEntered:(NSEvent *)event { [self refreshHover]; }
- (void)mouseExited:(NSEvent *)event { [self refreshHover]; }
- (void)mouseMoved:(NSEvent *)event { [self refreshHover]; }
- (NSView *)hitTest:(NSPoint)point {
    if(self.hidden)return nil;
    NSPoint local=[self convertPoint:point fromView:self.superview];
    for(NSView *surface in self.subviews.reverseObjectEnumerator) {
        NSButton *button=TaskActionButton(surface);
        if(!surface.hidden && !button.hidden && button.enabled && NSPointInRect(local,surface.frame))return button;
    }
    return nil;
}
@end

@interface FishTaskRow : NSView
@property(nonatomic, strong) NSVisualEffectView *backdrop;
@property(nonatomic, strong) NSView *glass;
@property(nonatomic, strong) NSView *content;
@property(nonatomic) BOOL liquidGlass;
@property(nonatomic, strong) NSTextField *titleLabel;
@property(nonatomic, strong) NSTextField *messageLabel;
@property(nonatomic, strong) NSButton *button;
@property(nonatomic, strong) NSButton *dismissButton;
@property(nonatomic, strong) NSButton *hideSessionButton;
@property(nonatomic, strong) NSView *dismissSurface;
@property(nonatomic, strong) NSView *hideSessionSurface;
@property(nonatomic, copy) NSString *sessionID;
@property(nonatomic, copy) NSString *turnID;
@property(nonatomic) BOOL completed,waiting;
@property(nonatomic, copy) NSString *chatID;
@property(nonatomic, copy) NSString *sourceChatID,*hostID;
- (BOOL)usesTaskGlass;
- (void)updateTask:(NSDictionary *)task;
@end
@implementation FishTaskRow
- (BOOL)usesTaskGlass { return YES; }
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    self.clipsToBounds = NO;
    NSView *content = [[NSView alloc] initWithFrame:self.bounds];
    self.content = content;
    if (![self usesTaskGlass]) {
        [self addSubview:content];
    } else if (@available(macOS 26.0, *)) {
        NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:self.bounds];
        glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        // Let AppKit render the complete adaptive lens and its content. A
        // separate HUD material washes out the glass instead of replacing it.
        glass.style = NSGlassEffectViewStyleRegular;
        glass.cornerRadius = TaskCardHeight/2;
        glass.contentView = content;
        self.glass = glass;
        self.liquidGlass = YES;
        [self addSubview:glass];
    } else {
        // Older systems retain vibrancy as an explicit compatibility fallback.
        NSVisualEffectView *backdrop = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
        backdrop.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        backdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        backdrop.material = NSVisualEffectMaterialHUDWindow;
        backdrop.state = NSVisualEffectStateActive;
        backdrop.wantsLayer = YES;
        backdrop.layer.cornerRadius = TaskCardHeight/2;
        backdrop.layer.masksToBounds = YES;
        self.backdrop = backdrop;
        self.glass = backdrop;
        [self addSubview:backdrop];
        [backdrop addSubview:content];
    }
    self.titleLabel = [NSTextField labelWithString:@""];
    self.titleLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    self.titleLabel.textColor = NSColor.labelColor;
    self.titleLabel.frame = NSMakeRect(16, 28, frame.size.width-32, 18);
    self.messageLabel = [NSTextField labelWithString:@""];
    self.messageLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightRegular];
    self.messageLabel.textColor = NSColor.secondaryLabelColor;
    self.messageLabel.frame = NSMakeRect(16, 10, frame.size.width-32, 17);
    for (NSTextField *label in @[self.titleLabel, self.messageLabel]) {
        label.maximumNumberOfLines = 1;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        [content addSubview:label];
    }
    self.button = [[FishTaskButton alloc] initWithFrame:self.bounds];
    self.button.bordered = NO;
    self.button.transparent = YES;
    self.button.target = self;
    self.button.action = @selector(openTask:);
    [self addSubview:self.button];
    self.accessibilityChildren=@[self.button];
    self.dismissButton=[[FishTaskActionButton alloc] initWithFrame:NSMakeRect(0,TaskCardHeight-13,20,20)];
    self.dismissButton.image=[[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:10 weight:NSFontWeightBold]];
    self.dismissButton.contentTintColor=NSColor.labelColor;
    self.dismissButton.wantsLayer=YES;
    self.dismissButton.target=self;
    self.dismissButton.action=@selector(dismissNotification:);
    self.dismissButton.accessibilityLabel=@"关闭本轮通知";
    self.dismissButton.toolTip=@"关闭本轮通知";
    self.hideSessionButton=[[FishTaskActionButton alloc] initWithFrame:NSMakeRect(28,TaskCardHeight-13,20,20)];
    self.hideSessionButton.image=[[NSImage imageWithSystemSymbolName:@"eye.slash" accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightSemibold]];
    self.hideSessionButton.contentTintColor=NSColor.labelColor;
    self.hideSessionButton.wantsLayer=YES;
    self.hideSessionButton.target=self;
    self.hideSessionButton.action=@selector(hideSession:);
    self.hideSessionButton.accessibilityLabel=@"永久隐藏此聊天的通知";
    self.hideSessionButton.toolTip=@"隐藏此聊天";
    self.dismissSurface=[self usesTaskGlass]?[(FishTaskActionButton *)self.dismissButton makeSurface]:self.dismissButton;
    self.hideSessionSurface=[self usesTaskGlass]?[(FishTaskActionButton *)self.hideSessionButton makeSurface]:self.hideSessionButton;
    self.dismissButton.hidden=YES;
    self.hideSessionButton.hidden=YES;
    // Hover affects visual controls only. VoiceOver can still invoke either
    // action on the card, without requiring a pointer or taking key focus.
    __weak FishTaskRow *weakSelf=self;
    self.button.accessibilityCustomActions=@[
        [[NSAccessibilityCustomAction alloc] initWithName:@"关闭本轮通知" handler:^BOOL {
            FishTaskRow *row=weakSelf;if(!row.button.enabled)return NO;
            [row dismissNotification:nil];return YES;
        }],
        [[NSAccessibilityCustomAction alloc] initWithName:@"永久隐藏此聊天的通知" handler:^BOOL {
            FishTaskRow *row=weakSelf;if(!row.button.enabled)return NO;
            [row hideSession:nil];return YES;
        }]];
    [self.button.cell setAccessibilityCustomActions:self.button.accessibilityCustomActions];
    return self;
}
- (void)dismissNotification:(id)sender { DismissTaskNotification(self.sessionID,self.turnID); }
- (void)hideSession:(id)sender { PermanentlyHideTaskNotification(self.sessionID); }
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    self.needsLayout = YES;
}
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsLayout = YES;
}
- (void)layout {
    [super layout];
    self.backdrop.frame = self.bounds;
    if (self.liquidGlass) self.glass.frame = self.bounds;
    self.content.frame = self.bounds;
    NSRect title = self.titleLabel.frame;
    NSRect message = self.messageLabel.frame;
    title.origin.x = message.origin.x = 16;
    title.size.width = message.size.width = self.bounds.size.width-32;
    self.titleLabel.frame = title;
    self.messageLabel.frame = message;
    self.button.frame = self.bounds;
}
- (void)updateTask:(NSDictionary *)task {
    self.sessionID = task[@"session_id"];
    self.turnID = task[@"turn_id"] ?: @"";
    self.chatID = ChatIDForTask(task);
    NSString *source=task[@"source_chat_id"];
    self.sourceChatID=[source isKindOfClass:NSString.class]&&[[NSUUID alloc]initWithUUIDString:source] ? source : self.chatID;
    self.hostID=TaskHostID(task);
    self.completed = [task[@"state"] isEqualToString:@"complete"];
    self.waiting=TaskNeedsInput(task);BOOL waiting=self.waiting;
    NSColor *stateTint=self.completed?[NSColor.systemGreenColor colorWithAlphaComponent:.28] : (waiting?[NSColor.systemBlueColor colorWithAlphaComponent:.28]:nil);
    if (@available(macOS 26.0, *)) {
        if(self.liquidGlass)((NSGlassEffectView *)self.glass).tintColor=stateTint;
    }
    if(!self.liquidGlass)self.backdrop.layer.backgroundColor=(stateTint?[stateTint colorWithAlphaComponent:.24]:NSColor.clearColor).CGColor;
    self.titleLabel.stringValue = task[@"title"] ?: @"未命名任务";
    NSString *summary=task[@"summary"] ?: @"正在思考";
    self.messageLabel.stringValue = self.completed ? [@"已完成 · " stringByAppendingString:summary] : (waiting?@"等你回复":summary);
    self.button.accessibilityLabel = self.titleLabel.stringValue;
    self.button.accessibilityValue = self.messageLabel.stringValue;
    NSString *message = [task[@"message"] length] ? task[@"message"] : self.messageLabel.stringValue;
    self.button.toolTip = nil;
    self.button.accessibilityHelp = message;
    self.button.enabled = [[NSUUID alloc] initWithUUIDString:self.sessionID] != nil;
    self.dismissButton.enabled=self.button.enabled;
    if(!self.button.enabled)self.dismissButton.hidden=YES;
    self.dismissButton.accessibilityHelp=[NSString stringWithFormat:@"关闭%@的本轮通知，不停止任务",self.titleLabel.stringValue];
    self.hideSessionButton.enabled=self.button.enabled;
    if(!self.button.enabled)self.hideSessionButton.hidden=YES;
    self.hideSessionButton.accessibilityHelp=[NSString stringWithFormat:@"永久隐藏%@的通知，不停止任务",self.titleLabel.stringValue];
}
- (void)openTask:(id)sender {
    if (![[NSUUID alloc] initWithUUIDString:self.sessionID]) return;
    NSString *sessionID=self.sessionID,*turnID=self.turnID,*chatID=self.sourceChatID,*hostID=self.hostID;
    BOOL completed=self.completed;
    if(completed)DismissTaskNotification(sessionID,turnID);
    else if(self.window==taskPanel)SetTasksExpanded(NO,YES);
    // Codex's desktop link accepts the original remote hostId. The local
    // namespaced prop/card UUID is never passed off as a real Codex thread.
    NSURLComponents *link=[NSURLComponents componentsWithString:[@"codex://threads/" stringByAppendingString:chatID]];
    if(hostID.length&&![hostID isEqualToString:@"local"])link.queryItems=@[[NSURLQueryItem queryItemWithName:@"hostId" value:hostID]];
    NSURL *url=link.URL;
#ifndef FISH_TASK_OPEN_URL
#define FISH_TASK_OPEN_URL(url) [NSWorkspace.sharedWorkspace openURL:(url)]
#endif
    FISH_TASK_OPEN_URL(url);
}
@end

#import "FishDockTransitions.m"
#import "FishRemoteMessage.m"
#import "FishTaskManager.m"
#import "FishPluginDock.m"

@interface FishTaskStack : NSView
@property(nonatomic, strong) FishTaskRow *front;
@property(nonatomic, strong) NSArray<FishTaskRow *> *backs;
@property(nonatomic, strong) NSButton *button;
@property(nonatomic) NSUInteger count;
@property(nonatomic) BOOL expandsUpward;
@property(nonatomic, strong) NSArray<NSDictionary *> *items;
@property(nonatomic, strong) FishTaskRow *incoming;
@property(nonatomic, strong) NSTimer *insertionTimer;
@property(nonatomic) BOOL insertionActive,oldFrontVisible;
@property(nonatomic) CFTimeInterval insertionStart;
@property(nonatomic) NSUInteger insertionGeneration;
@property(nonatomic, strong) NSTimer *shakeTimer;
@property(nonatomic) BOOL shakeActive,pendingShake;
@property(nonatomic) CFTimeInterval shakeStart;
@property(nonatomic) NSUInteger shakeGeneration;
@property(nonatomic) CGFloat shakeOffset;
- (void)updateTasks:(NSArray<NSDictionary *> *)tasks;
- (void)insertTasks:(NSArray<NSDictionary *> *)tasks animated:(BOOL)animated;
- (void)cancelInsertion;
- (void)advanceInsertion:(NSTimeInterval)elapsed;
- (void)shake;
- (void)cancelShake;
- (void)advanceShake:(NSTimeInterval)elapsed;
@end
@implementation FishTaskStack
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    NSMutableArray *backs = [NSMutableArray new];
    // Farthest card first: the two native-glass edges peek below the front.
    for (NSUInteger i=0; i<2; i++) {
        FishTaskRow *row = [[FishTaskRow alloc] initWithFrame:NSMakeRect(0,0,TaskCardWidth,TaskCardHeight)];
        row.button.hidden = YES;
        row.titleLabel.hidden=YES;row.messageLabel.hidden=YES;
        row.dismissButton.hidden=YES;
        row.hideSessionButton.hidden=YES;
        row.accessibilityHidden = YES;
        [self addSubview:row];
        [backs addObject:row];
    }
    self.backs = backs;
    self.front = [[FishTaskRow alloc] initWithFrame:NSMakeRect(10,8,TaskCardWidth,TaskCardHeight)];
    self.front.button.hidden = YES;
    self.front.accessibilityHidden = YES;
    [self addSubview:self.front];
    self.button = [[FishTaskButton alloc] initWithFrame:self.bounds];
    self.button.bordered = NO;
    self.button.transparent = YES;
    self.button.target = self;
    self.button.action = @selector(expandTasks:);
    [self addSubview:self.button];
    self.accessibilityChildren = @[self.button];
    return self;
}
- (void)expandTasks:(id)sender {
    if(self.count==1 || self.front.completed)[self.front openTask:sender];
    else if (!tasksExpanded) ToggleTasks();
}
- (void)updateTasks:(NSArray<NSDictionary *> *)tasks {
    if(self.insertionActive && ![self.incoming.sessionID isEqualToString:tasks.firstObject[@"session_id"]])[self cancelInsertion];
    if((self.shakeActive || self.pendingShake) && ![self.items.firstObject[@"session_id"] isEqualToString:tasks.firstObject[@"session_id"]])[self cancelShake];
    self.items=[tasks copy];
    self.count = tasks.count;
    if(self.insertionActive)[self.incoming updateTask:tasks.firstObject ?: @{}];
    else [self.front updateTask:tasks.firstObject ?: @{}];
    for(NSUInteger i=0;i<self.backs.count;i++) {
        NSUInteger depth=2-i;
        [self.backs[i] updateTask:depth<tasks.count ? tasks[depth] : @{}];
        self.backs[i].dismissButton.hidden=YES;
        self.backs[i].hideSessionButton.hidden=YES;
    }
    if(self.insertionActive || !self.front.dismissButton.enabled)self.front.dismissButton.hidden=YES;
    if(self.insertionActive || !self.front.hideSessionButton.enabled)self.front.hideSessionButton.hidden=YES;
    self.incoming.dismissButton.hidden=YES;
    self.incoming.hideSessionButton.hidden=YES;
    FishTaskRow *top=self.insertionActive ? self.incoming : self.front;
    self.button.enabled=!self.insertionActive&&top.button.enabled;
    self.button.accessibilityLabel = !top.button.enabled ? top.titleLabel.stringValue : (top.completed ? @"查看已完成任务并移除通知" : self.count==1 ? @"在 Codex 中打开任务，共 1 项" : [NSString stringWithFormat:@"展开任务列表，共 %lu 项",(unsigned long)self.count]);
    self.button.accessibilityCustomActions=(!self.insertionActive && top.button.enabled) ? top.button.accessibilityCustomActions : @[];
    self.button.accessibilityValue = [NSString stringWithFormat:@"%@，%@",top.titleLabel.stringValue,top.messageLabel.stringValue];
    self.button.toolTip = nil;
    self.button.accessibilityHelp = top.button.accessibilityHelp;
    self.needsLayout = YES;
}
- (void)cancelInsertion {
    if(!self.insertionActive && !self.insertionTimer && !self.incoming)return;
    self.insertionGeneration++;[self.insertionTimer invalidate];self.insertionTimer=nil;
    [self.incoming removeFromSuperview];self.incoming=nil;self.insertionActive=NO;
    self.front.alphaValue=1;self.front.content.alphaValue=1;self.front.hidden=NO;self.button.enabled=YES;
    [self updateTasks:self.items ?: @[]];
}
- (void)insertTasks:(NSArray<NSDictionary *> *)tasks animated:(BOOL)animated {
    [self cancelShake];
    [self cancelInsertion];
    if(!animated || !tasks.count) { [self updateTasks:tasks];return; }
    self.oldFrontVisible=self.window.visible && !self.hidden && self.count>0;
    self.incoming=[[FishTaskRow alloc] initWithFrame:self.front.frame];
    [self.incoming updateTask:tasks.firstObject];
    self.incoming.button.hidden=YES;self.incoming.accessibilityHidden=YES;
    self.incoming.dismissButton.hidden=YES;
    self.incoming.hideSessionButton.hidden=YES;
    self.insertionActive=YES;self.button.enabled=NO;
    [self addSubview:self.incoming positioned:NSWindowAbove relativeTo:self.front];
    [self updateTasks:tasks];
    self.front.alphaValue=self.oldFrontVisible ? 1 : 0;
    self.insertionStart=CACurrentMediaTime();NSUInteger generation=++self.insertionGeneration;
    __weak FishTaskStack *weakSelf=self;
    self.insertionTimer=[NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer) {
        FishTaskStack *stack=weakSelf;
        if(stack && stack.insertionGeneration==generation)[stack advanceInsertion:CACurrentMediaTime()-stack.insertionStart];
    }];self.insertionTimer.tolerance=.002;
    [NSRunLoop.mainRunLoop addTimer:self.insertionTimer forMode:NSRunLoopCommonModes];
}
- (void)advanceInsertion:(NSTimeInterval)elapsed {
    if(!self.insertionActive)return;
    CGFloat t=MIN(1,MAX(0,elapsed/.36)),ease=1-pow(1-t,3);
    NSUInteger layers=MIN(MAX(self.count,1),3);
    CGFloat y=self.expandsUpward ? 8 : 8+(layers-1)*6;
    NSRect front=NSMakeRect(10,y,TaskCardWidth,TaskCardHeight);
    CGFloat drop=MIN(34,MAX(0,NSHeight(self.bounds)-TaskActionShadowPadding-NSMaxY(front)-4));
    self.incoming.frame=NSMakeRect(10+10*(1-ease),y+drop*(1-ease),TaskCardWidth-10*(1-ease),TaskCardHeight);
    self.incoming.alphaValue=.22+.78*MIN(1,t/.55);
    self.front.frame=NSMakeRect(10+8*ease,y+(self.expandsUpward ? 6 : -6)*ease,TaskCardWidth-16*ease,TaskCardHeight);
    self.front.content.alphaValue=MAX(0,1-t/.22);
    self.incoming.needsLayout=YES;self.front.needsLayout=YES;
    [self.incoming layoutSubtreeIfNeeded];[self.front layoutSubtreeIfNeeded];
    if(t>=1 && !layingOutTasks) {
        // Keep the lens already on screen. Removing it and repainting the old
        // receded lens can expose stale native-glass clipping during resize.
        BOOL shake=self.pendingShake;self.pendingShake=NO;
        [self.front removeFromSuperview];self.front=self.incoming;self.incoming=nil;
        [self cancelInsertion];LayoutTasks();UpdateTaskAccessibility();
        if(shake)[self shake];
    }
}
- (void)cancelShake {
    self.pendingShake=NO;
    if(!self.shakeActive && !self.shakeTimer)return;
    self.shakeGeneration++;[self.shakeTimer invalidate];self.shakeTimer=nil;self.shakeActive=NO;
    self.front.frame=NSOffsetRect(self.front.frame,-self.shakeOffset,0);self.shakeOffset=0;
    self.needsLayout=YES;
}
- (void)shake {
    if(self.insertionActive || taskAnimationActive) { self.pendingShake=YES;return; }
    [self cancelShake];
    if(!self.window.visible || self.hidden || !self.count || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)return;
    self.shakeActive=YES;self.shakeStart=CACurrentMediaTime();NSUInteger generation=++self.shakeGeneration;
    __weak FishTaskStack *weakSelf=self;
    self.shakeTimer=[NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer) {
        FishTaskStack *stack=weakSelf;
        if(stack && stack.shakeGeneration==generation)[stack advanceShake:CACurrentMediaTime()-stack.shakeStart];
    }];self.shakeTimer.tolerance=.002;
    [NSRunLoop.mainRunLoop addTimer:self.shakeTimer forMode:NSRunLoopCommonModes];
}
- (void)advanceShake:(NSTimeInterval)elapsed {
    if(!self.shakeActive)return;
    CGFloat t=MIN(1,MAX(0,elapsed/.28));
    if(t>=1)[self cancelShake];
    else self.shakeOffset=4*sin(6*M_PI*t)*(1-t);
    self.needsLayout=YES;[self layoutSubtreeIfNeeded];
    LayoutTaskActions();
}
- (void)layout {
    [super layout];
    NSUInteger layers = MIN(MAX(self.count,1),3);
    CGFloat frontY = self.expandsUpward ? 8 : 8 + (layers-1)*6;
    for (NSUInteger i=0; i<self.backs.count; i++) {
        NSUInteger depth = 2-i;
        FishTaskRow *back = self.backs[i];
        back.hidden = depth >= layers || (self.insertionActive && self.oldFrontVisible && depth==1);
        back.frame = NSMakeRect(10+depth*8,frontY+(self.expandsUpward ? 1.0 : -1.0)*depth*6,TaskCardWidth-depth*16,TaskCardHeight);
    }
    if(self.insertionActive)[self advanceInsertion:CACurrentMediaTime()-self.insertionStart];
    else self.front.frame = NSMakeRect(10+self.shakeOffset,frontY,TaskCardWidth,TaskCardHeight);
    self.button.frame = NSMakeRect(0,0,NSWidth(self.bounds),TaskCardHeight+16+(layers-1)*6);
}
@end
static FishTaskStack *taskStack;

@interface FishTaskAnimationEntry : NSObject
@property(nonatomic, strong) FishTaskRow *row;
@property(nonatomic) NSRect fromFrame;
@property(nonatomic) NSRect toFrame;
@property(nonatomic) CGFloat fromAlpha;
@property(nonatomic) CGFloat toAlpha;
@property(nonatomic) NSTimeInterval delay;
@end
@implementation FishTaskAnimationEntry @end

static NSPanel *NewTaskPanel(void) {
    Class cls = FishPassiveStatusPanel.class;
    if (@available(macOS 26.0, *)) cls = FishActiveStatusPanel.class;
    NSPanel *panel = [[cls alloc] initWithContentRect:NSMakeRect(0,0,TaskPanelWidth,TaskCardHeight+28)
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.title = @"任务消息";
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = NO;
    panel.hidesOnDeactivate = NO;
    panel.allowsToolTipsWhenApplicationIsInactive = YES;
    panel.floatingPanel = YES;
    panel.releasedWhenClosed = NO;
    panel.excludedFromWindowsMenu = YES;
    return panel;
}
static void UpdateTaskRows(void) {
    UpdateActiveTaskToolbar();
    RefreshTaskManager();
    if(RemoteViewerSelected()) {
        CancelTaskAnimation();stackInsertionPending=nil;LayoutStatus();return;
    }
    if (!taskPanel) { LayoutStatus();return; }
    // A live snapshot may arrive during the 300ms transition. Apply it once the
    // current visual gesture settles instead of snapping its moving cards.
    if (taskAnimationActive) { taskAnimationNeedsRefresh=YES; return; }
    // A single task has one card, not a second expanded representation.
    if(tasksExpanded && ActiveTaskFilteredItems().count==1) { SetTaskMode(FishTaskFolded,YES);return; }
    CGFloat distanceFromAnchor = MAX(0, taskRowsExpandUpward ? NSMinY(taskScroll.contentView.bounds) : taskDocument.bounds.size.height-NSMaxY(taskScroll.contentView.bounds));
    NSArray *items = DisplayedTaskItems();
    CGFloat height = items.count * TaskRowStep + TaskListDocumentPadding;
    taskListSurface.frame = NSMakeRect(0,0,TaskPanelWidth,height);
    taskDocument.frame = taskListSurface.bounds;
    NSMutableSet *keep = [NSMutableSet new];
    CGFloat rowY=8;
    for (NSUInteger i=0; i<items.count; i++) {
        NSDictionary *item = items[i];
        NSString *key = item[@"session_id"] ?: @"";
        [keep addObject:key];
        FishTaskRow *row = taskRows[key];
        if (!row) { row = [[FishTaskRow alloc] initWithFrame:NSMakeRect(10,0,TaskCardWidth,TaskCardHeight)]; taskRows[key]=row; [taskDocument addSubview:row]; }
        row.frame = NSMakeRect(10,tasksExpandUpward ? rowY : height-rowY-TaskCardHeight,TaskCardWidth,TaskCardHeight);
        [row updateTask:item];
        rowY+=TaskRowStep;
    }
    for (NSString *key in [taskRows.allKeys copy]) if (![keep containsObject:key]) {
        [taskRows[key] removeFromSuperview]; [taskRows removeObjectForKey:key];
    }
    NSArray *stackItems=StackTaskItems();
    if(stackInsertionPending && !tasksExpanded && !preparingTaskAnimation) {
        BOOL animate=wantsVisible && petWindow.visible && statusPanel.visible && taskCardsShown && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        [taskStack insertTasks:stackItems animated:animate];stackInsertionPending=nil;
    } else [taskStack updateTasks:stackItems.count?stackItems:DisplayedTaskItems()];
    taskRowsExpandUpward = tasksExpandUpward;
    if (!layingOut) LayoutStatus();
    LayoutTasks();
    CGFloat maxOffset = MAX(0,height-taskScroll.contentView.bounds.size.height);
    CGFloat offset = MIN(distanceFromAnchor,maxOffset);
    [taskScroll.contentView scrollToPoint:NSMakePoint(0,tasksExpandUpward ? offset : maxOffset-offset)];
    [taskScroll reflectScrolledClipView:taskScroll.contentView];
    LayoutTasks();
}
static CGFloat TaskPanelHeight(BOOL expanded) {
    // Keep the native-glass window at its settled size throughout placing.
    // Changing its backing canvas by40pt and shrinking it under a live lens
    // can leave a stale compositor clip even when AppKit view bounds agree.
    // advanceInsertion uses only the normal stack's available top padding.
    CGFloat authored=expanded ? MIN(TaskListMaxHeight,MAX(TaskRowStep+12,DisplayedTaskItems().count*TaskRowStep+12)) : TaskCardHeight+16+(MIN(MAX(ActiveTaskPageItems().count,1),3)-1)*6;
    return authored+TaskActionShadowPadding;
}
static CGFloat StatusDockWidth(CGFloat maximum) {
    CGFloat desired=RemoteViewerSelected()?120+2*ceil((MAX(72,overlay.remoteHostWidth)+84)/2):2*ceil((236+overlay.taskFilters.intrinsicContentSize.width)/2);
    CGFloat minimum=RemoteViewerSelected()?256:desired;
    // A few machine tabs may exceed the avatar width. Keep their icons visible
    // without scaling the pet; only larger sets scroll inside the tool group.
    if(RemoteViewerSelected()) {
        NSScreen *screen=(statusDragActive&&statusDragScreen)?statusDragScreen:((edgeReturnWindow&&edgeReturnScreen)?edgeReturnScreen:(petWindow.screen?:NSScreen.mainScreen));
        maximum=MAX(maximum,MIN(desired,MIN(420,NSWidth(screen.visibleFrame)-32)));
    }
    return MIN(MAX(minimum,desired),MAX(minimum,2*floor(maximum/2)));
}
static NSRect NaturalStatusRect(void) {
    NSView *content=petWindow.contentView;CGFloat width=StatusDockWidth(content.bounds.size.width);
    NSRect rect=[content convertRect:NSMakeRect(floor((content.bounds.size.width-width)/2)-12,24,width+24,60) toView:nil];
    rect=[petWindow convertRectToScreen:rect];rect.origin.y-=petTaskOffset;return rect;
}
static NSRect DockedStatusRect(void) { return NSOffsetRect(NaturalStatusRect(),statusDockOffset.x,statusDockOffset.y); }
static NSRect PaintedStatusRect(NSRect canvas) { return NSMakeRect(NSMinX(canvas)+12,NSMinY(canvas)+5,NSWidth(canvas)-24,40); }
static NSRect PetEdgeBounds(NSWindow *window) {
    // The dragged control is the anchor. The wider cards are allowed to slide
    // independently inside their screen; they must not recenter this control.
    return window==petWindow && statusPanel && overlay && wantsVisible ? PaintedStatusRect(DockedStatusRect()) : window.frame;
}
static NSPoint EdgeCorrection(NSRect bounds,NSRect visible) {
    NSRect safe=NSInsetRect(visible,PetEdgeMargin,PetEdgeMargin);NSPoint delta=NSZeroPoint;
    // An unusually small desktop cannot contain an oversized group. Keep the
    // status reachable at the bottom and center horizontally, without scaling.
    if (NSWidth(bounds)>NSWidth(safe)) delta.x=NSMidX(safe)-NSMidX(bounds);
    else if (NSMinX(bounds)<NSMinX(safe)) delta.x=NSMinX(safe)-NSMinX(bounds);
    else if (NSMaxX(bounds)>NSMaxX(safe)) delta.x=NSMaxX(safe)-NSMaxX(bounds);
    if (NSHeight(bounds)>NSHeight(safe)) delta.y=NSMinY(safe)-NSMinY(bounds);
    else if (NSMinY(bounds)<NSMinY(safe)) delta.y=NSMinY(safe)-NSMinY(bounds);
    else if (NSMaxY(bounds)>NSMaxY(safe)) delta.y=NSMaxY(safe)-NSMaxY(bounds);
    return delta;
}
static NSScreen *EdgeScreen(NSWindow *window,NSRect bounds) {
    NSScreen *best=window.screen ?: NSScreen.mainScreen;CGFloat bestArea=-1,bestDistance=CGFLOAT_MAX;
    NSPoint middle=NSMakePoint(NSMidX(bounds),NSMidY(bounds));
    for (NSScreen *screen in StatusDragScreens()) {
        NSRect overlap=NSIntersectionRect(bounds,screen.frame);CGFloat area=NSWidth(overlap)*NSHeight(overlap);
        CGFloat x=MIN(MAX(middle.x,NSMinX(screen.frame)),NSMaxX(screen.frame)),y=MIN(MAX(middle.y,NSMinY(screen.frame)),NSMaxY(screen.frame));
        CGFloat distance=(middle.x-x)*(middle.x-x)+(middle.y-y)*(middle.y-y);
        if (area>bestArea || (area==bestArea && distance<bestDistance)) { best=screen;bestArea=area;bestDistance=distance; }
    }
    return best;
}
static NSScreen *ScreenAtDragPoint(NSPoint point) {
    NSScreen *best=StatusDragScreens().firstObject;CGFloat nearest=CGFLOAT_MAX;
    for (NSScreen *screen in StatusDragScreens()) {
        if (NSPointInRect(point,screen.frame)) return screen;
        CGFloat x=MIN(MAX(point.x,NSMinX(screen.frame)),NSMaxX(screen.frame)),y=MIN(MAX(point.y,NSMinY(screen.frame)),NSMaxY(screen.frame));
        CGFloat d=(point.x-x)*(point.x-x)+(point.y-y)*(point.y-y);if(d<nearest){nearest=d;best=screen;}
    }
    return best;
}
static NSScreen *CurrentStatusScreen(void) {
    if (statusDragActive && statusDragScreen) return statusDragScreen;
    if (edgeReturnWindow && edgeReturnScreen) return edgeReturnScreen;
    return EdgeScreen(petWindow,petWindow && overlay ? PaintedStatusRect(DockedStatusRect()) : PetDockFrame());
}
static void BeginStatusDrag(NSPoint cursor) {
    CancelEdgeReturn();
    if (statusPanel && petWindow) {
        NSRect natural=NaturalStatusRect();
        statusDockOffset=NSMakePoint(NSMinX(statusPanel.frame)-NSMinX(natural),NSMinY(statusPanel.frame)-NSMinY(natural));
    }
    statusDragActive=YES;statusDragScreen=ScreenAtDragPoint(cursor);
}
static void MoveStatusDrag(NSWindow *window,NSPoint desired,NSPoint cursor) {
    statusDragScreen=ScreenAtDragPoint(cursor);
    if (StatusDragScreens().count==1) {
        NSRect status=NSOffsetRect(DockedStatusRect(),desired.x-window.frame.origin.x,desired.y-window.frame.origin.y);
        NSPoint correction=EdgeCorrection(PaintedStatusRect(status),StatusDragScreens().firstObject.visibleFrame);
        desired.x+=correction.x;desired.y+=correction.y;
    }
    // Solve before moving the parent: AppKit moves its child panels as part of
    // that operation. Moving past the limit then pulling a child back jitters.
    applyingStatusDrag=YES;[window setFrameOrigin:desired];LayoutStatus();applyingStatusDrag=NO;
}
static void CancelStatusDrag(void) { statusDragActive=NO;statusDragScreen=nil; }
static void CancelEdgeReturn(void) {
    edgeReturnGeneration++;[edgeReturnTimer invalidate];edgeReturnTimer=nil;edgeReturnWindow=nil;edgeReturnScreen=nil;
}
static void AdvanceEdgeReturn(CFTimeInterval elapsed) {
    NSWindow *window=edgeReturnWindow;
    if (!window || !window.visible) { CancelEdgeReturn();return; }
    CGFloat t=MIN(1,MAX(0,elapsed/.22)),eased=1-pow(1-t,3);
    NSPoint point=NSMakePoint(edgeReturnFrom.x+(edgeReturnTo.x-edgeReturnFrom.x)*eased,edgeReturnFrom.y+(edgeReturnTo.y-edgeReturnFrom.y)*eased);
    if (window==petWindow) point.y+=petTaskOffset;
    applyingEdgeReturn=YES;[window setFrameOrigin:point];LayoutStatus();
    if (t>=1) {
        // A task count/mode or display may change during these220ms. Refit the
        // current footprint once, rather than leaving its new top outside.
        NSRect bounds=PetEdgeBounds(window);NSScreen *screen=edgeReturnScreen ?: EdgeScreen(window,bounds);
        NSPoint correction=screen ? EdgeCorrection(bounds,screen.visibleFrame) : NSZeroPoint;
        if (!NSEqualPoints(correction,NSZeroPoint)) { [window setFrameOrigin:NSMakePoint(window.frame.origin.x+correction.x,window.frame.origin.y+correction.y)];LayoutStatus(); }
    }
    applyingEdgeReturn=NO;
    if (t>=1) CancelEdgeReturn();
}
static void FinishPetDragOnScreen(NSScreen *releaseScreen) {
    PreparePetDrag();LayoutStatus();
    NSWindow *window=petWindow ?: FindPetWindow();if (!window || !window.visible || window.miniaturized) return;
    NSRect bounds=PetEdgeBounds(window);NSScreen *screen=releaseScreen ?: EdgeScreen(window,bounds);if (!screen) return;
    NSPoint delta=EdgeCorrection(bounds,screen.visibleFrame);if (NSEqualPoints(delta,NSZeroPoint)) return;
    edgeReturnWindow=window;edgeReturnScreen=screen;edgeReturnFrom=window.frame.origin;
    if (window==petWindow) edgeReturnFrom.y-=petTaskOffset;
    edgeReturnTo=NSMakePoint(edgeReturnFrom.x+delta.x,edgeReturnFrom.y+delta.y);
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) { AdvanceEdgeReturn(.22);return; }
    edgeReturnStart=CACurrentMediaTime();NSUInteger generation=edgeReturnGeneration;
    edgeReturnTimer=[NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer) {
        if (generation==edgeReturnGeneration) AdvanceEdgeReturn(CACurrentMediaTime()-edgeReturnStart);
    }];edgeReturnTimer.tolerance=.002;
    [NSRunLoop.mainRunLoop addTimer:edgeReturnTimer forMode:NSRunLoopCommonModes];
}
static void FinishPetDrag(void) { FinishPetDragOnScreen(nil); }
static void EndStatusDrag(BOOL moved,NSPoint cursor) {
    statusDragScreen=ScreenAtDragPoint(cursor);
    if (moved) FinishPetDragOnScreen(statusDragScreen);
    CancelStatusDrag();LayoutStatus();
}
static NSRect TaskPanelRect(BOOL expanded) {
    NSRect screen = CurrentStatusScreen().visibleFrame;
    CGFloat height = TaskPanelHeight(expanded);
    NSRect pill = PaintedStatusRect(statusPanel.frame);
    // Grow toward the desktop interior without moving or resizing the avatar.
    CGFloat available = tasksExpandUpward ? NSMaxY(screen)-8-NSMaxY(pill) : NSMinY(pill)-NSMinY(screen)-8;
    height = MIN(height,MAX(1,available));
    CGFloat x = MIN(MAX(NSMidX(pill)-TaskPanelWidth/2, NSMinX(screen)+8), NSMaxX(screen)-TaskPanelWidth-8);
    CGFloat y = tasksExpandUpward ? NSMaxY(pill) : NSMinY(pill)-height;
    return NSMakeRect(x,y,TaskPanelWidth,height);
}
static void LayoutTaskActions(void) {
    if(!taskActionOverlay || !taskPanel)return;
    taskActionOverlay.frame=taskPanel.contentView.bounds;
    BOOL active=wantsVisible && TaskCardsPresent() && !taskAnimationActive && !preparingTaskAnimation && !taskStack.insertionActive;
    NSArray<FishTaskRow *> *rows=tasksExpanded ? taskRows.allValues : (taskStack.front ? @[taskStack.front] : @[]);
    NSMutableSet *keep=[NSMutableSet new];
    BOOL hasEligibleCard=NO;
    NSRect viewport=tasksExpanded ? [taskActionOverlay convertRect:taskScroll.contentView.bounds fromView:taskScroll.contentView] : taskActionOverlay.bounds;
    NSPoint mouse=[taskActionOverlay convertPoint:[taskPanel convertPointFromScreen:FISH_TASK_ACTION_MOUSE_LOCATION()] fromView:nil];
    if(active)for(FishTaskRow *row in rows) {
        if(row.hidden || !row.button.enabled || !TaskWithID(row.sessionID))continue;
        NSRect close=[taskActionOverlay convertRect:NSMakeRect(0,TaskCardHeight-13,20,20) fromView:row];
        NSRect hide=NSOffsetRect(close,28,0);
        // Hide the whole group when scrolling carries an action out of view;
        // never leave a partially cut circular button at a viewport edge.
        NSRect closeEffect=NSInsetRect(close,-TaskActionShadowPadding,-TaskActionShadowPadding);
        NSRect hideEffect=NSInsetRect(hide,-TaskActionShadowPadding,-TaskActionShadowPadding);
        if(!NSContainsRect(viewport,closeEffect) || !NSContainsRect(viewport,hideEffect) ||
           !NSContainsRect(taskActionOverlay.bounds,closeEffect) || !NSContainsRect(taskActionOverlay.bounds,hideEffect))continue;
        hasEligibleCard=YES;
        // Use authored card + action bounds even when the controls are hidden.
        // The protruding circles and their gap must not become a hover dead zone.
        NSRect card=[taskActionOverlay convertRect:row.bounds fromView:row];
        NSRect hover=NSIntersectionRect(viewport,NSUnionRect(card,NSUnionRect(close,hide)));
        BOOL hovered=NSPointInRect(mouse,hover);
        NSArray *surfaces=@[row.dismissSurface,row.hideSessionSurface];
        for(NSUInteger i=0;i<surfaces.count;i++) {
            NSView *surface=surfaces[i];NSButton *control=TaskActionButton(surface);
            if(!hovered) {
                control.hidden=YES;surface.hidden=YES;[surface removeFromSuperview];continue;
            }
            if(surface.superview!=taskActionOverlay)[taskActionOverlay addSubview:surface];
            NSRect frame=i==0 ? close : hide;
            if(!NSEqualRects(surface.frame,frame))surface.frame=frame;
            if(control.hidden)control.hidden=NO;
            if(surface.hidden)surface.hidden=NO;
            [surface layoutSubtreeIfNeeded];[keep addObject:surface];
            [(FishTaskActionButton *)control updatePointerInside:NSPointInRect(mouse,frame)];
            if(@available(macOS 26.0,*)) {
                static BOOL logged=NO;
                if(!logged) {
                    NSGlassEffectView *glass=(NSGlassEffectView *)surface;
                    NSLog(@"Desktop Fish task actions: outer Regular glass contentView=NSButton %d, inset=0, lens=%@, glassClips=%d, buttonClips=%d, buttonMasks=%d",
                        glass.contentView==control,NSStringFromRect(glass.bounds),glass.clipsToBounds,control.clipsToBounds,control.layer.masksToBounds);
                    logged=YES;
                }
            }
        }
    }
    for(NSView *surface in [taskActionOverlay.subviews copy])if(![keep containsObject:surface]) {
        TaskActionButton(surface).hidden=YES;surface.hidden=YES;[surface removeFromSuperview];
    }
    // Keep tracking active while eligible cards exist, including when every
    // control is hidden. Empty overlay space continues to pass through hitTest.
    taskActionOverlay.hidden=!hasEligibleCard;
}
static void LayoutTasks(void) {
    if (!taskPanel || !petWindow || !statusPanel || layingOutTasks || preparingTaskAnimation) return;
    if ((!TaskCardsPresent() && !taskAnimationActive) || !wantsVisible || !petWindow.visible || petWindow.miniaturized) {
        CancelTaskAnimation();if(!DockPanelIsClosing(taskPanel))StopDockPanelAnimation(taskPanel,YES);UpdateTaskAccessibility();return;
    }
    NSRect frame=TaskPanelRect(tasksExpanded);
    if (taskAnimationActive) {
        NSPoint anchor=NSMakePoint(NSMinX(frame),tasksExpandUpward ? NSMinY(frame) : NSMaxY(frame));
        if (taskAnimationUpward==tasksExpandUpward && NSEqualPoints(anchor,taskAnimationAnchor)) { UpdateTaskAccessibility(); return; }
        BOOL refresh=taskAnimationNeedsRefresh;
        CancelTaskAnimation();
        if (refresh) { UpdateTaskRows(); return; }
    }
    layingOutTasks = YES;
    BOOL resized=!NSEqualSizes(taskPanel.frame.size,frame.size);
    // The placing canvas has extra transparent headroom. Never display its new
    // size while the stack/glass hierarchy still has the old canvas bounds.
    [CATransaction begin];[CATransaction setDisableActions:YES];
    SetDockPanelFrame(taskPanel,frame);
    taskScroll.hidden = !tasksExpanded;
    taskStack.hidden = tasksExpanded;
    // Keep the hidden scroll viewport intact so collapsing/live updates do not
    // discard the user's distance from the top of the expanded list.
    NSRect body=taskPanel.contentView.bounds;
    if (tasksExpanded) taskScroll.frame = body;
    else { taskStack.expandsUpward=tasksExpandUpward; taskStack.frame = body; taskStack.needsLayout=YES; [taskStack layoutSubtreeIfNeeded]; }
    [taskPanel.contentView layoutSubtreeIfNeeded];
    LayoutTaskActions();
    if(resized)taskPanel.contentView.needsDisplay=YES;
    [CATransaction commit];
    [taskPanel displayIfNeeded];
    taskPanel.level = petWindow.level;
    taskPanel.collectionBehavior = petWindow.collectionBehavior | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
    if (taskPanel.parentWindow != petWindow) [petWindow addChildWindow:taskPanel ordered:NSWindowAbove];
    if(!dockPluginSwitching)[taskPanel orderFront:nil];
    layingOutTasks = NO;
    UpdateTaskAccessibility();
}
static void UpdateTaskAccessibility(void) {
    if (!petWindow) return;
    NSMutableArray *children = [NSMutableArray arrayWithArray:originalAccessibilityChildren ?: @[]];
    // Keep passive child-window controls reachable from the pet's main window
    // for VoiceOver and accessibility clients without taking keyboard focus.
    if (statusPanel.visible) {
        [children addObjectsFromArray:@[overlay.drawerButton,overlay.taskButton,overlay.remoteButton,overlay.disclosureButton]];
        if(!RemoteViewerSelected())[children addObjectsFromArray:@[overlay.taskFilters,overlay.previousTaskPage,overlay.nextTaskPage]];
    }
    if(pluginDrawerShown)[children addObjectsFromArray:pluginDrawerButtons ?: @[]];
    if(statusPanel.visible&&RemoteViewerSelected()) {
        [children addObject:overlay.refreshButton];
        if(taskManagerController.tabs)[children addObject:taskManagerController.tabs];
    }
    if(taskManagerController.presented)[children addObject:taskManagerController.scroll];
    if (taskPanel.visible && !DockPanelIsClosing(taskPanel) && !taskAnimationActive) {
        [children addObject:tasksExpanded ? (id)taskScroll : taskStack.button];
        if(!taskActionOverlay.hidden)for(NSView *surface in taskActionOverlay.subviews) {
            NSButton *control=TaskActionButton(surface);
            if(!surface.hidden && !control.hidden && control.enabled)[children addObject:control];
        }
    }
    petWindow.accessibilityChildren = children;
    BOOL shown=TaskCardsPresent();
    overlay.taskButton.toolTip=nil;[overlay updatePluginSelection];
    [overlay updateDisclosure:tasksExpanded shown:shown upward:tasksExpandUpward];
    if(RemoteViewerSelected()) {
        overlay.disclosureButton.accessibilityLabel=taskManagerController.presented?@"收起 Remote Viewer":@"显示 Remote Viewer";overlay.disclosureButton.accessibilityValue=@"Remote Viewer 工具";
        overlay.disclosureButton.image=[NSImage imageWithSystemSymbolName:taskManagerController.presented?@"chevron.down":@"chevron.up" accessibilityDescription:nil];
    }

}
static void EnsureTaskPanel(void) {
    if (!taskPanel) {
        taskPanel = NewTaskPanel();
        taskPanel.acceptsMouseMovedEvents=YES;
        taskScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,TaskPanelWidth,TaskListMaxHeight)];
        taskScroll.drawsBackground = NO;
        taskScroll.hasVerticalScroller = YES;
        taskScroll.autohidesScrollers = YES;
        taskScroll.scrollerStyle = NSScrollerStyleOverlay;
        taskScroll.contentView.drawsBackground = NO;
        taskDocument = [[NSView alloc] initWithFrame:NSMakeRect(0,0,TaskPanelWidth,TaskRowStep+TaskListDocumentPadding)];
        if (@available(macOS 26.0, *)) {
            // Expanded cards share background sampling without merging across
            // their gaps. Keep the overlapping stack outside this container:
            // merging its silhouettes would erase the separate card edges.
            NSGlassEffectContainerView *group = [[NSGlassEffectContainerView alloc] initWithFrame:taskDocument.frame];
            group.spacing = 0;
            group.contentView = taskDocument;
            taskListSurface = group;
        } else taskListSurface = taskDocument;
        taskScroll.documentView = taskListSurface;
        [taskPanel.contentView addSubview:taskScroll];
        taskRows = [NSMutableDictionary new];
        taskStack = [[FishTaskStack alloc] initWithFrame:taskPanel.contentView.bounds];
        [taskPanel.contentView addSubview:taskStack];
        taskActionOverlay=[[FishTaskActionOverlay alloc] initWithFrame:taskPanel.contentView.bounds];
        taskActionOverlay.wantsLayer=YES;taskActionOverlay.clipsToBounds=YES;
        [taskPanel.contentView addSubview:taskActionOverlay];
        taskScroll.contentView.postsBoundsChangedNotifications=YES;
        taskActionScrollObserver=[NSNotificationCenter.defaultCenter addObserverForName:NSViewBoundsDidChangeNotification object:taskScroll.contentView queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            LayoutTaskActions();UpdateTaskAccessibility();
        }];
    }
}
static void CancelTaskAnimation(void) {
    [taskStack cancelShake];
    [taskStack cancelInsertion];
    taskAnimationGeneration++;
    [taskAnimationTimer invalidate]; taskAnimationTimer=nil;
    [taskAnimationHost removeFromSuperview]; taskAnimationHost=nil;
    taskAnimationEntries=nil;
    taskAnimationActive=NO; taskAnimationNeedsRefresh=NO;
    taskStack.alphaValue=1; taskStack.front.hidden=NO; taskStack.button.hidden=NO;
}
static void AdvanceTaskAnimation(NSTimeInterval elapsed) {
    if (!taskAnimationActive) return;
    CGFloat t=MIN(1,MAX(0,elapsed/.28));
    CGFloat ease=1-pow(1-t,3);
    ApplyPetTaskOffset(taskAnimationPetFrom+(taskAnimationPetTo-taskAnimationPetFrom)*ease);
    for (FishTaskAnimationEntry *entry in taskAnimationEntries) {
        CGFloat t=MIN(1,MAX(0,(elapsed-entry.delay)/.24));
        CGFloat ease=1-pow(1-t,3);
        NSRect a=entry.fromFrame,b=entry.toFrame;
        entry.row.frame=NSMakeRect(a.origin.x+(b.origin.x-a.origin.x)*ease,a.origin.y+(b.origin.y-a.origin.y)*ease,
            a.size.width+(b.size.width-a.size.width)*ease,a.size.height+(b.size.height-a.size.height)*ease);
        entry.row.alphaValue=entry.fromAlpha+(entry.toAlpha-entry.fromAlpha)*ease;
        entry.row.needsLayout=YES; [entry.row layoutSubtreeIfNeeded];
    }
    taskStack.alphaValue=taskAnimationStackFrom+(taskAnimationStackTo-taskAnimationStackFrom)*ease;
    if (elapsed>=.30) {
        BOOL refresh=taskAnimationNeedsRefresh;
        BOOL shake=taskStack.pendingShake;
        CancelTaskAnimation();
        if (refresh) UpdateTaskRows(); else LayoutTasks();
        if(shake && !tasksExpanded && TaskCardsPresent())[taskStack shake];
    }
}
static void SetTaskMode(FishTaskMode mode, BOOL animated) {
    if(RemoteViewerSelected()){OpenTaskManager(nil);return;}
    FinishDockPanelAnimation(taskPanel);
    if(mode==FishTaskExpanded && ActiveTaskFilteredItems().count==1)mode=FishTaskFolded;
    EnsureTaskPanel();
    BOOL expanded=mode==FishTaskExpanded,shown=mode!=FishTaskHidden;
    if (tasksExpanded==expanded && taskCardsShown==shown) return;
    BOOL wasExpanded=tasksExpanded,wasShown=TaskCardsPresent(),interrupted=taskAnimationActive,wasVisible=taskPanel.visible;
    BOOL listTransition=wasExpanded || expanded || (interrupted && taskAnimationListTransition);
    NSRect oldCanvas=taskPanel.frame;
    CGFloat oldStackAlpha=taskStack.alphaValue;
    NSMutableDictionary *previous=[NSMutableDictionary new];
    if(wasExpanded && !interrupted)for(FishTaskRow *row in taskRows.allValues)previous[row.sessionID ?: @""]=@{
        @"frame":[NSValue valueWithRect:[taskPanel.contentView convertRect:row.bounds fromView:row]],@"alpha":@1};
    for (FishTaskAnimationEntry *entry in taskAnimationEntries) previous[entry.row.sessionID ?: @""]=@{
        @"frame":[NSValue valueWithRect:entry.row.frame],@"alpha":@(entry.row.alphaValue)};
    CancelTaskAnimation();
    tasksExpanded=expanded;
    taskCardsShown=shown;
    BOOL animate=animated && wantsVisible && petWindow.visible && statusPanel.visible &&
        !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    preparingTaskAnimation=animate;
    LayoutStatus();
    if (!animate) { UpdateTaskRows(); return; }
    taskAnimationPetFrom=petTaskOffset;
    taskAnimationPetTo=DesiredPetTaskOffset();
    CGFloat distance=MAX(0,taskRowsExpandUpward ? NSMinY(taskScroll.contentView.bounds) : taskDocument.bounds.size.height-NSMaxY(taskScroll.contentView.bounds));
    preparingTaskAnimation=YES;
    UpdateTaskRows();
    NSRect canvas=TaskPanelRect(listTransition),collapsed=TaskPanelRect(NO);
    [taskPanel setFrame:canvas display:NO];
    taskScroll.frame=taskPanel.contentView.bounds;
    [taskScroll tile];
    CGFloat maxOffset=MAX(0,taskDocument.bounds.size.height-taskScroll.contentView.bounds.size.height);
    CGFloat offset=MIN(distance,maxOffset);
    [taskScroll.contentView scrollToPoint:NSMakePoint(0,tasksExpandUpward ? offset : maxOffset-offset)];
    [taskScroll reflectScrolledClipView:taskScroll.contentView];
    taskScroll.hidden=YES;
    taskStack.hidden=NO;
    taskStack.expandsUpward=tasksExpandUpward;
    taskStack.frame=NSMakeRect(0,collapsed.origin.y-canvas.origin.y,TaskPanelWidth,collapsed.size.height);
    taskStack.needsLayout=YES; [taskStack layoutSubtreeIfNeeded];
    NSRect front=[taskPanel.contentView convertRect:taskStack.front.bounds fromView:taskStack.front];
    taskStack.front.hidden=YES; taskStack.button.hidden=YES;
    taskAnimationStackFrom=interrupted ? oldStackAlpha : (wasShown && !wasExpanded && wasVisible ? 1 : 0);
    BOOL targetPresent=TaskCardsPresent();
    taskAnimationStackTo=targetPresent && !expanded ? 1 : 0;
    taskStack.alphaValue=taskAnimationStackFrom;
    taskAnimationHost=[[NSView alloc] initWithFrame:taskPanel.contentView.bounds];
    taskAnimationHost.wantsLayer=YES; taskAnimationHost.layer.masksToBounds=YES;
    taskAnimationHost.accessibilityHidden=YES;
    [taskPanel.contentView addSubview:taskAnimationHost];
    NSArray *items=expanded ? DisplayedTaskItems() : StackTaskItems();
    NSMutableArray *entries=[NSMutableArray new];
    // Farther cards are behind the front card as they leave or rejoin the stack.
    for (NSInteger i=(NSInteger)items.count-1;i>=0;i--) {
        NSDictionary *item=items[i];
        FishTaskRow *source=taskRows[item[@"session_id"] ?: @""];
        NSRect target=[taskPanel.contentView convertRect:source.bounds fromView:source];
        BOOL visible=NSIntersectsRect(target,taskAnimationHost.bounds);
        if (i!=0 && (!listTransition || !visible)) continue;
        NSUInteger stackIndex=[[StackTaskItems()valueForKey:@"session_id"] indexOfObject:item[@"session_id"]];
        if(stackIndex==NSNotFound)stackIndex=i;
        CGFloat depth=MIN(stackIndex,2);
        NSRect folded=NSMakeRect(front.origin.x+depth*8,front.origin.y+(tasksExpandUpward ? 1.0 : -1.0)*depth*6,TaskCardWidth-depth*16,TaskCardHeight);
        FishTaskAnimationEntry *entry=[FishTaskAnimationEntry new];
        entry.row=[[FishTaskRow alloc] initWithFrame:NSMakeRect(0,0,TaskCardWidth,TaskCardHeight)];
        [entry.row updateTask:item]; entry.row.button.hidden=YES; entry.row.accessibilityHidden=YES;
        entry.row.dismissButton.hidden=YES;
        entry.row.hideSessionButton.hidden=YES;
        NSDictionary *prior=previous[item[@"session_id"] ?: @""];
        entry.fromFrame=prior ? NSOffsetRect([prior[@"frame"] rectValue],oldCanvas.origin.x-canvas.origin.x,oldCanvas.origin.y-canvas.origin.y) : (wasExpanded ? target : folded);
        entry.toFrame=expanded ? target : folded;
        entry.fromAlpha=prior ? [prior[@"alpha"] doubleValue] : (wasExpanded ? visible : (stackIndex==0 && wasShown && wasVisible ? 1 : 0));
        entry.toAlpha=!targetPresent ? 0 : (expanded ? visible : (stackIndex==0 ? 1 : 0));
        entry.delay=interrupted ? 0 : MIN(i,4)*.014;
        [taskAnimationHost addSubview:entry.row]; [entries addObject:entry];
    }
    taskAnimationEntries=entries;
    taskAnimationListTransition=listTransition;
    taskAnimationUpward=tasksExpandUpward;
    taskAnimationAnchor=NSMakePoint(NSMinX(canvas),tasksExpandUpward ? NSMinY(canvas) : NSMaxY(canvas));
    preparingTaskAnimation=NO;
    taskAnimationActive=YES;
    AdvanceTaskAnimation(0);
    taskPanel.level=petWindow.level;
    taskPanel.collectionBehavior=petWindow.collectionBehavior | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
    if (taskPanel.parentWindow!=petWindow) [petWindow addChildWindow:taskPanel ordered:NSWindowAbove];
    [taskPanel orderFront:nil];
    UpdateTaskAccessibility();
    taskAnimationStart=CACurrentMediaTime();
    NSUInteger generation=taskAnimationGeneration;
    taskAnimationTimer=[NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer) {
        if (generation==taskAnimationGeneration) AdvanceTaskAnimation(CACurrentMediaTime()-taskAnimationStart);
    }];
    taskAnimationTimer.tolerance=.002;
    [NSRunLoop.mainRunLoop addTimer:taskAnimationTimer forMode:NSRunLoopCommonModes];
}
static void SetTasksExpanded(BOOL expanded, BOOL animated) { SetTaskMode(expanded ? FishTaskExpanded : FishTaskFolded,animated); }
static void CycleTaskCards(void) {
    if(RemoteViewerSelected()){OpenTaskManager(nil);return;}
    if (tasksExpanded) SetTaskMode(FishTaskFolded,YES);
    else if (TaskCardsPresent()) SetTaskMode(FishTaskHidden,YES);
    else SetTaskMode(taskData.count ? FishTaskFolded : FishTaskExpanded,YES);
}
static void PreparePetDrag(void) {
    ClosePluginDrawer();FinishAllDockPanelAnimations();CancelEdgeReturn();
    if (!taskAnimationActive) return;
    BOOL refresh=taskAnimationNeedsRefresh;
    CancelTaskAnimation();
    LayoutStatus();
    if (refresh) UpdateTaskRows();
}
static void ToggleTasks(void) {
    SetTasksExpanded(!tasksExpanded,YES);
}
static BOOL IsInsideStatus(NSPoint point) {
    if (!statusPanel.visible) return NO;
    NSRect pill = PaintedStatusRect(statusPanel.frame);
    return NSPointInRect(point,pill);
}

static NSWindow *FindPetWindow(void) {
    for (NSWindow *window in NSApp.windows) {
        if (([window.title isEqualToString:@"BigFatBlueFish"] || [window.title isEqualToString:FishDisplayName]) && window.contentView && window.visible && window != statusPanel) return window;
    }
    return nil;
}
static void OnMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}
static void RefreshActiveAppearance(void) {
    if (!statusPanel || refreshingAppearance) return;
    refreshingAppearance = YES;
    @try {
        // Same guarded native refresh used by Codex mini. Its additional glass
        // selector is optional because it belongs to that app's window subclass.
        SEL force = NSSelectorFromString(@"_setForceActiveControls:");
        SEL glass = NSSelectorFromString(@"setNativeGlassForcesActiveAppearance:");
        SEL refresh = NSSelectorFromString(@"_sendForcedWindowChangedKeyState");
        NSMutableArray *panels=[NSMutableArray arrayWithObject:statusPanel];if(taskPanel)[panels addObject:taskPanel];if(pluginDrawerPanel)[panels addObject:pluginDrawerPanel];if(taskManagerController.window)[panels addObject:taskManagerController.window];
        for (NSPanel *panel in panels) {
            if ([panel respondsToSelector:force]) ((void(*)(id,SEL,BOOL))objc_msgSend)(panel, force, YES);
            if ([panel respondsToSelector:glass]) ((void(*)(id,SEL,BOOL))objc_msgSend)(panel, glass, YES);
            if ([panel respondsToSelector:refresh]) ((void(*)(id,SEL))objc_msgSend)(panel, refresh);
        }
    } @catch (NSException *exception) {
        NSLog(@"Desktop Fish active appearance refresh failed: %@", exception.name);
    } @finally {
        refreshingAppearance = NO;
    }
}
static void LayoutStatus(void) {
    if (!statusPanel || !petWindow || layingOut || applyingPetOffset) return;
    layingOut = YES;
    NSRect screen = CurrentStatusScreen().visibleFrame;
    CGFloat offset=DesiredPetTaskOffset();
    if (!taskAnimationActive && !preparingTaskAnimation) ApplyPetTaskOffset(offset);
    NSRect rect=DockedStatusRect();CGFloat capsuleWidth=NSWidth(rect)-24;
    // Never fight a held drag or return animation with a second clamp. Keep
    // the legacy idle guard for external/window recreation placement only.
    if (!statusDragActive && !edgeReturnWindow) {
        rect.origin.x = MIN(MAX(rect.origin.x,NSMinX(screen)+8-12),NSMaxX(screen)-8-capsuleWidth-12);
        rect.origin.y = MIN(MAX(rect.origin.y,NSMinY(screen)+8-5),NSMaxY(screen)-8-45);
    }
    if (!NSEqualRects(statusPanel.frame, rect)) [statusPanel setFrame:rect display:YES];
    statusPanel.level = petWindow.level;
    overlay.frame = statusPanel.contentView.bounds;
    overlay.needsLayout = YES;
    [overlay layoutSubtreeIfNeeded];
    if (wantsVisible && petWindow.visible && !petWindow.miniaturized) {
        if (statusPanel.parentWindow != petWindow) [petWindow addChildWindow:statusPanel ordered:NSWindowAbove];
        if (!statusPanel.visible) [statusPanel orderFront:nil];
    } else {
        [statusPanel orderOut:nil];
    }
    LayoutAnchoredTaskManager();RefreshActiveAppearance();LayoutPluginDrawer();
    statusPanel.ignoresMouseEvents = NO;
    LayoutTasks();
    UpdateTaskAccessibility();
    layingOut = NO;
}
static void HandleTaskOutsideClick(NSEvent *event) {
        if (event.window==petWindow || event.window==statusPanel) CancelEdgeReturn();
        NSPoint point = event.window ? [event.window convertPointToScreen:event.locationInWindow] : NSEvent.mouseLocation;
        ClosePluginDrawerOnOutsideClick(point);
        if(taskManagerController.presented&&!IsInsideStatus(point)&&!NSPointInRect(point,taskManagerController.window.frame)&&!(pluginDrawerShown&&NSPointInRect(point,pluginDrawerPanel.frame)))CloseTaskManager();
        if (tasksExpanded && !RemoteViewerSelected() && !IsInsideStatus(point) && !NSPointInRect(point,taskPanel.frame) && !(pluginDrawerShown&&NSPointInRect(point,pluginDrawerPanel.frame))) {
            SetTasksExpanded(NO,YES);
        }
}
static void InstallObservers(void) {
    observers = [NSMutableArray new];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    void (^outsideClick)(NSEvent *) = ^(NSEvent *event) { HandleTaskOutsideClick(event); };
    outsideClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown handler:outsideClick];
    localClickMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown|NSEventMaskLeftMouseDragged|NSEventMaskLeftMouseUp|NSEventMaskRightMouseDown handler:^NSEvent *(NSEvent *event) {
        if(event.type==NSEventTypeLeftMouseDown)outsideClick(event);
        if(event.type==NSEventTypeLeftMouseDragged&&event.window==petWindow)PreparePetDrag();
        CaptureContextPointer(event);CaptureAvatarPointer(event);return event;
    }];
    for (NSNotificationName name in @[NSWindowDidMoveNotification, NSWindowDidResizeNotification,
        NSWindowDidChangeScreenNotification, NSWindowDidMiniaturizeNotification, NSWindowDidDeminiaturizeNotification]) {
        [observers addObject:[center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (note.object == petWindow && !applyingPetOffset && !applyingEdgeReturn && !applyingStatusDrag) { LayoutStatus(); }
        }]];
    }
    for (NSNotificationName name in @[NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification,
        NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification]) {
        [observers addObject:[center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (note.object != NSApp && note.object != petWindow && note.object != statusPanel) return;
            if (refreshingAppearance || layingOut) return;
            LayoutStatus();
            NSLog(@"Desktop Fish original glass focus: appActive=%d petKey=%d panelKey=%d actualPanelKey=%d activePainting=1",
                NSApp.active, petWindow.keyWindow, statusPanel.keyWindow, NSApp.keyWindow == statusPanel);
        }]];
    }
}
// App-level entry point, independent of the pet/status/card window visibility.
#ifndef FISH_APPEARANCE_PREFERENCES_DOMAIN
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.rebuiltbigfish.appearance"
#endif
static NSUserDefaults *appearancePreferences;
static atomic_bool contextMenuOpen=false;
static NSMutableArray<NSNumber *> *menuCommands;
static NSUserDefaults *AppearancePreferences(void) {
    if(!appearancePreferences)appearancePreferences=[[NSUserDefaults alloc]initWithSuiteName:UsesIsolatedFixturePreferences()?@"local.desktop.cofish.fixture.appearance":FISH_APPEARANCE_PREFERENCES_DOMAIN];
    return appearancePreferences;
}
static BOOL DockIconHidden(void) { return [AppearancePreferences() boolForKey:@"hideDockIcon"]; }
static BOOL SetDockIconHidden(BOOL hidden) {
    NSApplicationActivationPolicy policy=hidden?NSApplicationActivationPolicyAccessory:NSApplicationActivationPolicyRegular;
    if(NSApp.activationPolicy!=policy && ![NSApp setActivationPolicy:policy]) {
        NSLog(@"CoFish Dock visibility change rejected by macOS; preference unchanged");return NO;
    }
    [AppearancePreferences() setBool:hidden forKey:@"hideDockIcon"];
    RefreshActiveAppearance();
    NSLog(@"CoFish Dock icon hidden=%d activationPolicy=%ld",hidden,(long)NSApp.activationPolicy);return YES;
}
static void ApplySavedDockPreference(void) {
    // Do not change an unspecified policy in helper/editor processes. In the
    // player, reapply a selected policy after Unity finishes its startup.
    if(![AppearancePreferences() objectForKey:@"hideDockIcon"])return;
    NSApplicationActivationPolicy policy=DockIconHidden()?NSApplicationActivationPolicyAccessory:NSApplicationActivationPolicyRegular;
    if(NSApp.activationPolicy!=policy)[NSApp setActivationPolicy:policy];
}
static NSMenuItem *AppMenuItem(NSMenu *menu,NSString *title,SEL action,id target,NSInteger tag,NSString *symbol) {
    NSMenuItem *item=[[NSMenuItem alloc]initWithTitle:title action:action keyEquivalent:@""];
    item.target=target;item.tag=tag;
    if(symbol){item.image=[[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]copy];item.image.size=NSMakeSize(16,16);item.image.template=YES;}
    [menu addItem:item];return item;
}
static NSPoint ContextScreenPoint(NSWindow *window,float x,float y) {
    NSRect bounds=window.contentView.bounds;
    NSPoint local=NSMakePoint(NSMinX(bounds)+MIN(MAX(x,0),1)*NSWidth(bounds),NSMinY(bounds)+MIN(MAX(y,0),1)*NSHeight(bounds));
    return [window convertPointToScreen:[window.contentView convertPoint:local toView:nil]];
}
static NSPoint RequestedContextScreenPoint(NSWindow *window,float x,float y) {
    BOOL fresh=contextPointerValid && CACurrentMediaTime()-contextPointerAt<1;
    contextPointerValid=NO;
    return fresh?contextPointerPoint:ContextScreenPoint(window,x,y);
}
// Both menus use standard AppKit rendering, including the system glass menu
// material. Unity receives selected commands after the tracking loop closes.
#import "FishCodexSetup.m"
#import "FishTransparentProxy.m"
#import "FishCodexProxy.m"
static NSImage *ConnectionStateImage(FishCodexConnectionState state) {
    static NSArray<NSImage *> *images;static dispatch_once_t once;
    dispatch_once(&once,^{
        NSMutableArray *loaded=[NSMutableArray new];
        for(NSInteger value=FishCodexDisconnected;value<=FishCodexConnectionError;value++) {
            NSImage *image=[[NSImage imageWithSystemSymbolName:FishCodexConnectionSymbolName(value) accessibilityDescription:nil] copy];
            image.size=NSMakeSize(16,16);image.template=YES;
            [loaded addObject:image ?: [NSImage new]];
        }
        images=[loaded copy];
    });
    return images[state];
}
static void ConfigureProxyMenuItem(NSMenuItem *item) {
    static NSImage *image;static dispatch_once_t once;
    dispatch_once(&once,^{
        image=[[NSImage imageWithSystemSymbolName:@"network" accessibilityDescription:nil] copy];
        image.size=NSMakeSize(16,16);image.template=YES;
    });
    item.title=[FishProxyDisplayName stringByAppendingString:@"…"];
    // Match Connect Codex's native state column; item.image would occupy a
    // separate column closer to the title. This command is not a toggle.
    item.image=nil;item.state=NSControlStateValueOff;item.offStateImage=image;
}
static NSMenuItem *ConfigureTaskManagerMenuItem(NSMenuItem *item) {
    NSImage *image=[[NSImage imageWithSystemSymbolName:@"rectangle.stack" accessibilityDescription:nil]copy];
    image.size=NSMakeSize(16,16);image.template=YES;
    item.image=nil;item.state=NSControlStateValueOff;item.offStateImage=image;item.enabled=YES;return item;
}
@interface FishMenuBarController : NSObject<NSMenuDelegate,NSWindowDelegate>
@property(nonatomic,strong) NSStatusItem *statusItem;
@property(nonatomic,strong) NSWindow *settingsWindow;
@property(nonatomic,strong) NSSwitch *hideDockSwitch;
@property(nonatomic,strong) FishCodexSetupController *setupController;
@property(nonatomic,strong) FishCodexProxyController *proxyController;
@property(nonatomic,strong) NSMenuItem *mainSettingsItem,*mainConnectionItem,*mainProxyItem,*mainSettingsSeparator,*mainTaskManagerItem;
@property(nonatomic,strong) NSTimer *connectionMenuTimer;
@property(nonatomic,readonly) NSWindow *connectionWindow;
@property(nonatomic,strong) NSMenu *contextMenu;
@property(nonatomic) NSUInteger dockWindowGeneration;
@property(nonatomic) BOOL disposed;
- (NSMenu *)makeContextMenuWithStatus:(BOOL)status random:(BOOL)random state:(NSInteger)state;
- (void)showContextMenuWithStatus:(BOOL)status random:(BOOL)random state:(NSInteger)state point:(NSPoint)point;
- (void)performCommand:(NSMenuItem *)item;
- (void)toggleDockIcon:(id)sender;
- (void)openSettings:(id)sender;
- (void)openConnection:(id)sender;
- (void)openProxy:(id)sender;
- (void)openTaskManager:(id)sender;
- (void)refreshConnectionMenus;
- (void)installMainSettings;
- (void)dispose;
@end
static NSImage *MenuBarImageFromBundle(NSBundle *bundle) {
    NSURL *url=[bundle URLForResource:@"CoFish-Menu" withExtension:@"pdf"];
    NSImage *image=url ? [[NSImage alloc] initWithContentsOfURL:url] : nil;
    if(image) NSLog(@"CoFish menu template: %@",url.path);
    if(!image) image=[[NSImage imageWithSystemSymbolName:@"fish.fill" accessibilityDescription:FishDisplayName] copy];
    if(!image) image=[[NSImage imageNamed:NSImageNameActionTemplate] copy];
    image.size=NSMakeSize(18,18);image.template=YES;
    return image;
}
static NSString *ApplicationVersionTitle(NSDictionary *info) {
    id version=info[@"CFBundleShortVersionString"];
    return [version isKindOfClass:NSString.class]&&[version length] ? [NSString stringWithFormat:@"%@ %@",FishDisplayName,version] : FishDisplayName;
}
@implementation FishMenuBarController
- (instancetype)init {
    if(!(self=[super init]))return nil;
    self.statusItem=[NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.statusItem.autosaveName=@"RebuiltBigFish.MenuBar";
    NSImage *image=MenuBarImageFromBundle([NSBundle bundleForClass:FishMenuBarController.class]);
    self.statusItem.button.image=image;
    self.statusItem.button.imagePosition=NSImageOnly;
    self.statusItem.button.toolTip=FishDisplayName;
    self.statusItem.button.accessibilityLabel=@"CoFish 菜单";
    NSMenu *menu=[[NSMenu alloc] initWithTitle:FishDisplayName];
    NSMenuItem *title=[[NSMenuItem alloc] initWithTitle:ApplicationVersionTitle(NSBundle.mainBundle.infoDictionary) action:nil keyEquivalent:@""];
    title.enabled=NO;[menu addItem:title];[menu addItem:NSMenuItem.separatorItem];
    AppMenuItem(menu,@"连接 Codex…",@selector(openConnection:),self,0,nil);
    ConfigureProxyMenuItem(AppMenuItem(menu,FishProxyDisplayName,@selector(openProxy:),self,0,nil));
    ConfigureTaskManagerMenuItem(AppMenuItem(menu,@"任务管理…",@selector(openTaskManager:),self,0,nil));
    NSMenuItem *settings=[[NSMenuItem alloc] initWithTitle:@"设置…" action:@selector(openSettings:) keyEquivalent:@","];
    settings.target=self;settings.keyEquivalentModifierMask=NSEventModifierFlagCommand;[menu addItem:settings];
    menu.delegate=self;
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit=[[NSMenuItem alloc] initWithTitle:@"退出 CoFish" action:@selector(terminate:) keyEquivalent:@"q"];
    quit.target=NSApp;quit.keyEquivalentModifierMask=NSEventModifierFlagCommand;[menu addItem:quit];
    self.statusItem.menu=menu;
    // The status-item dropdown handles the primary click; NSView's context
    // menu handles secondary clicks. Both routes share the exact same menu.
    self.statusItem.button.menu=menu;
    [self installMainSettings];
    __weak typeof(self) weakMenuOwner=self;
    self.connectionMenuTimer=[NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer){[weakMenuOwner refreshConnectionMenus];}];
    ApplySavedDockPreference();
    if([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"local.desktop.rebuiltbigfish"]) {
        __weak typeof(self) weakSelf=self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            FishMenuBarController *owner=weakSelf;if(!owner||owner.disposed)return;
            [owner installMainSettings];[owner ensureSetup];[owner.setupController start];[owner refreshConnectionMenus];
        });
    }
    return self;
}
- (NSWindow *)connectionWindow { return self.setupController.window; }
- (void)updateConnectionItem:(NSMenuItem *)item connectionState:(FishCodexConnectionState)connectionState {
    if(item.action==@selector(openTaskManager:)){item.enabled=YES;return;}
    if(item.action!=@selector(openConnection:))return;
    NSControlStateValue state=connectionState==FishCodexConnected?NSControlStateValueOn:NSControlStateValueOff;
    if(item.state!=state)item.state=state;
    // Reuse the native state column for all four symbols, rather than adding
    // an item image alongside the system checkmark.
    item.onStateImage=ConnectionStateImage(FishCodexConnected);
    item.offStateImage=ConnectionStateImage(connectionState==FishCodexConnected?FishCodexDisconnected:connectionState);
    item.image=nil;
}
- (void)refreshConnectionMenus {
    if(self.disposed)return;
    FishCodexConnectionState state=self.setupController ? self.setupController.connectionState : FishCodexDisconnected;
    for(NSMenuItem *item in self.statusItem.menu.itemArray)[self updateConnectionItem:item connectionState:state];
    for(NSMenuItem *item in self.contextMenu.itemArray)[self updateConnectionItem:item connectionState:state];
    [self updateConnectionItem:self.mainConnectionItem connectionState:state];
    self.mainTaskManagerItem.enabled=YES;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    return YES;
}
- (void)openTaskManager:(id)sender { SelectDockPlugin(FishDockRemote); }
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [self refreshConnectionMenus];FishCodexConnectionState state=self.setupController ? self.setupController.connectionState : FishCodexDisconnected;
    for(NSMenuItem *item in menu.itemArray) {
        [self updateConnectionItem:item connectionState:state];
    }
}
- (void)toggleDockIcon:(NSSwitch *)sender {
    NSWindow *window=self.settingsWindow;
    BOOL keepOpen=window.visible&&sender.window==window;
    BOOL restoreFocus=NSApp.active;
    NSApplicationActivationPolicy oldPolicy=NSApp.activationPolicy;
    NSUInteger generation=++self.dockWindowGeneration;
    BOOL changed=SetDockIconHidden(sender.state==NSControlStateValueOn);
    self.hideDockSwitch.state=DockIconHidden()?NSControlStateValueOn:NSControlStateValueOff;
    if(!changed||oldPolicy==NSApp.activationPolicy||!keepOpen)return;
    // Changing regular/accessory policy can deactivate/order out existing
    // windows asynchronously. Restore only this explicit action's window,
    // now, after the current event, and once after WindowServer settles its
    // delayed deactivation. Never poll or keep forcing focus afterward.
    [self restoreDockSettingsWindow:window generation:generation focus:restoreFocus];
    __weak typeof(self) weakSelf=self;
    dispatch_async(dispatch_get_main_queue(),^{
        [weakSelf restoreDockSettingsWindow:window generation:generation focus:restoreFocus];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.12*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        [weakSelf restoreDockSettingsWindow:window generation:generation focus:restoreFocus];
    });
}
- (void)restoreDockSettingsWindow:(NSWindow *)window generation:(NSUInteger)generation focus:(BOOL)focus {
    if(self.disposed||generation!=self.dockWindowGeneration||window!=self.settingsWindow)return;
    if(NSApp.hidden)[NSApp unhideWithoutActivation];
    if(focus&&NSApp.activationPolicy!=NSApplicationActivationPolicyProhibited) {
        // Explicit user click: keep the focus that this settings window had,
        // even if the policy switch temporarily activated another process.
        [NSApp activateIgnoringOtherApps:YES];
        [window makeKeyAndOrderFront:nil];
    } else [window orderFront:nil];
    NSLog(@"CoFish Dock switch kept Settings open: visible=%d key=%d active=%d frame=%@",window.visible,window.keyWindow,NSApp.active,NSStringFromRect(window.frame));
}
- (void)windowWillClose:(NSNotification *)notification {
    if(notification.object==self.settingsWindow)++self.dockWindowGeneration;
}
- (void)performCommand:(NSMenuItem *)item {
    @synchronized(FishStatusOverlay.class){if(!menuCommands)menuCommands=[NSMutableArray new];if(menuCommands.count<32)[menuCommands addObject:@(item.tag)];}
}
- (NSMenu *)makeContextMenuWithStatus:(BOOL)status random:(BOOL)random state:(NSInteger)state {
    NSMenu *menu=[[NSMenu alloc]initWithTitle:FishDisplayName];menu.autoenablesItems=NO;menu.delegate=self;
    AppMenuItem(menu,ApplicationVersionTitle(NSBundle.mainBundle.infoDictionary),nil,nil,0,nil).enabled=NO;
    [menu addItem:NSMenuItem.separatorItem];
    NSArray *titles=@[@"休息一下",@"开始工作",@"完成啦",@"等你回复",@"有点难过"];
    NSArray *icons=@[@"moon.zzz",@"bolt",@"checkmark.circle",@"bubble.left",@"cloud"];
    for(NSInteger i=0;i<titles.count;i++){NSMenuItem *item=AppMenuItem(menu,titles[i],@selector(performCommand:),self,i+1,icons[i]);item.state=state==i?NSControlStateValueOn:NSControlStateValueOff;}
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *actions=AppMenuItem(menu,@"动作",nil,nil,0,@"figure.wave");actions.submenu=[[NSMenu alloc]initWithTitle:@"动作"];actions.submenu.autoenablesItems=NO;
    NSArray *gestures=@[@"挥挥手",@"女仆行礼",@"打个小盹",@"原地小碎步",@"开心跳跃"];
    for(NSInteger i=0;i<gestures.count;i++)AppMenuItem(actions.submenu,gestures[i],@selector(performCommand:),self,101+i,nil);
    [actions.submenu addItem:NSMenuItem.separatorItem];
    AppMenuItem(actions.submenu,@"随机小动作",@selector(performCommand:),self,200,nil).state=random?NSControlStateValueOn:NSControlStateValueOff;
    AppMenuItem(menu,@"查看任务消息",@selector(performCommand:),self,201,@"list.bullet.rectangle");
    AppMenuItem(menu,@"状态提示",@selector(performCommand:),self,202,@"bubble.left.and.text.bubble.right").state=status?NSControlStateValueOn:NSControlStateValueOff;
    NSMenuItem *connection=AppMenuItem(menu,@"连接 Codex…",@selector(openConnection:),self,0,nil);
    [self updateConnectionItem:connection connectionState:self.setupController ? self.setupController.connectionState : FishCodexDisconnected];
    ConfigureProxyMenuItem(AppMenuItem(menu,FishProxyDisplayName,@selector(openProxy:),self,0,nil));
    AppMenuItem(menu,@"设置…",@selector(openSettings:),self,0,@"gearshape");
    [menu addItem:NSMenuItem.separatorItem];
    AppMenuItem(menu,@"退出 CoFish",@selector(performCommand:),self,203,@"power");return menu;
}
- (void)showContextMenuWithStatus:(BOOL)status random:(BOOL)random state:(NSInteger)state point:(NSPoint)point {
    if(atomic_exchange(&contextMenuOpen,true))return;
    self.contextMenu=[self makeContextMenuWithStatus:status random:random state:state];
    NSLog(@"CoFish native context menu requested at %@",NSStringFromPoint(point));
    dispatch_async(dispatch_get_main_queue(),^{
        @try {if(!self.disposed){BOOL shown=[self.contextMenu popUpMenuPositioningItem:nil atLocation:point inView:nil];NSLog(@"CoFish native context menu tracking finished shown=%d",shown);}}
        @finally {self.contextMenu=nil;atomic_store(&contextMenuOpen,false);}
    });
}
- (void)installMainSettings {
    NSMenu *appMenu=NSApp.mainMenu.itemArray.firstObject.submenu;
    if(!appMenu||self.disposed||self.mainSettingsItem.menu==appMenu)return;
    [self.mainTaskManagerItem.menu removeItem:self.mainTaskManagerItem];
    [self.mainSettingsItem.menu removeItem:self.mainSettingsItem];[self.mainConnectionItem.menu removeItem:self.mainConnectionItem];[self.mainProxyItem.menu removeItem:self.mainProxyItem];[self.mainSettingsSeparator.menu removeItem:self.mainSettingsSeparator];
    self.mainSettingsItem=[[NSMenuItem alloc]initWithTitle:@"设置…" action:@selector(openSettings:) keyEquivalent:@","];
    self.mainSettingsItem.target=self;self.mainSettingsItem.keyEquivalentModifierMask=NSEventModifierFlagCommand;
    self.mainConnectionItem=[[NSMenuItem alloc]initWithTitle:@"连接 Codex…" action:@selector(openConnection:) keyEquivalent:@""];
    self.mainConnectionItem.target=self;
    self.mainProxyItem=[[NSMenuItem alloc]initWithTitle:FishProxyDisplayName action:@selector(openProxy:) keyEquivalent:@""];self.mainProxyItem.target=self;ConfigureProxyMenuItem(self.mainProxyItem);
    self.mainSettingsSeparator=NSMenuItem.separatorItem;
    self.mainTaskManagerItem=ConfigureTaskManagerMenuItem(AppMenuItem(appMenu,@"任务管理…",@selector(openTaskManager:),self,0,nil));
    [appMenu removeItem:self.mainTaskManagerItem];
    [appMenu insertItem:self.mainSettingsItem atIndex:0];[appMenu insertItem:self.mainConnectionItem atIndex:1];[appMenu insertItem:self.mainProxyItem atIndex:2];[appMenu insertItem:self.mainTaskManagerItem atIndex:3];[appMenu insertItem:self.mainSettingsSeparator atIndex:4];
    [self refreshConnectionMenus];
}
- (void)ensureSetup {
    if(self.setupController)return;
    NSString *testRoot=CoFishSetupArgument(@"--cofish-integration-test-root");
    NSString *home=testRoot ?: NSHomeDirectory();
    NSString *codex=testRoot ? [testRoot stringByAppendingPathComponent:@".codex"] : NSProcessInfo.processInfo.environment[@"CODEX_HOME"];
    if(!codex.length) {
        NSDictionary *agent=[NSDictionary dictionaryWithContentsOfFile:[home stringByAppendingPathComponent:@"Library/LaunchAgents/local.desktop.bigfatbluefish.codex-observer.plist"]];
        NSArray *args=agent[@"ProgramArguments"];
        if([args isKindOfClass:NSArray.class])for(NSUInteger i=0;i+1<args.count;i++)if([args[i] isEqual:@"--codex-home"]){codex=args[i+1];break;}
    }
    if(!codex.length)codex=[home stringByAppendingPathComponent:@".codex"];
    self.setupController=[[FishCodexSetupController alloc]initWithStateDirectory:CoFishSetupStateDirectory() payload:CoFishSetupPayload() codexHome:codex legacyHome:home];
}
- (void)openConnection:(id)sender {
    [self ensureSetup];[self.setupController show];[self refreshConnectionMenus];
}
- (void)openProxy:(id)sender {
    if(!self.proxyController)self.proxyController=[[FishCodexProxyController alloc]initWithDirectory:[CoFishSetupStateDirectory() stringByAppendingPathComponent:@"CodexProxy"]];
    [self.proxyController show];
}
- (void)openSettings:(id)sender {
    if(!self.settingsWindow) {
        NSWindow *window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,400,160) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        window.title=@"CoFish 设置";window.releasedWhenClosed=NO;window.level=NSNormalWindowLevel;window.titlebarAppearsTransparent=YES;
        window.delegate=self;window.hidesOnDeactivate=NO;
        window.backgroundColor=NSColor.windowBackgroundColor;window.movableByWindowBackground=YES;
        window.autorecalculatesKeyViewLoop=YES;
        NSTextField *heading=[NSTextField labelWithString:@"外观"];heading.font=[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        NSTextField *label=[NSTextField labelWithString:@"隐藏 Dock 图标"];label.font=[NSFont systemFontOfSize:13];
        NSView *spacer=[NSView new];[spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.hideDockSwitch=[NSSwitch new];self.hideDockSwitch.target=self;self.hideDockSwitch.action=@selector(toggleDockIcon:);self.hideDockSwitch.accessibilityLabel=@"隐藏 Dock 图标";
        NSStackView *row=[NSStackView stackViewWithViews:@[label,spacer,self.hideDockSwitch]];row.orientation=NSUserInterfaceLayoutOrientationHorizontal;row.alignment=NSLayoutAttributeCenterY;row.spacing=16;row.translatesAutoresizingMaskIntoConstraints=NO;
        FishSetupGroup *group=[FishSetupGroup new];[group.contentView addSubview:row];
        [NSLayoutConstraint activateConstraints:@[[row.leadingAnchor constraintEqualToAnchor:group.contentView.leadingAnchor constant:16],[row.trailingAnchor constraintEqualToAnchor:group.contentView.trailingAnchor constant:-16],[row.topAnchor constraintEqualToAnchor:group.contentView.topAnchor constant:14],[row.bottomAnchor constraintEqualToAnchor:group.contentView.bottomAnchor constant:-14]]];
        NSStackView *content=[NSStackView stackViewWithViews:@[heading,group]];content.orientation=NSUserInterfaceLayoutOrientationVertical;content.alignment=NSLayoutAttributeLeading;content.spacing=12;content.translatesAutoresizingMaskIntoConstraints=NO;
        [window.contentView addSubview:content];[NSLayoutConstraint activateConstraints:@[[content.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor constant:24],[content.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor constant:-24],[content.topAnchor constraintEqualToAnchor:window.contentView.topAnchor constant:24],[group.widthAnchor constraintEqualToAnchor:content.widthAnchor]]];
        self.settingsWindow=window;[window center];
    }
    self.hideDockSwitch.state=DockIconHidden()?NSControlStateValueOn:NSControlStateValueOff;
    if(NSApp.activationPolicy!=NSApplicationActivationPolicyProhibited)[NSApp activateIgnoringOtherApps:YES];
    [self.settingsWindow makeKeyAndOrderFront:nil];
}
- (void)dispose {
    self.disposed=YES;++self.dockWindowGeneration;[self.connectionMenuTimer invalidate];self.connectionMenuTimer=nil;[self.contextMenu cancelTracking];self.contextMenu=nil;atomic_store(&contextMenuOpen,false);
    [self.setupController dispose];self.setupController=nil;
    [self.proxyController dispose];self.proxyController=nil;
    [self.mainTaskManagerItem.menu removeItem:self.mainTaskManagerItem];self.mainTaskManagerItem=nil;
    [self.mainSettingsItem.menu removeItem:self.mainSettingsItem];[self.mainConnectionItem.menu removeItem:self.mainConnectionItem];[self.mainProxyItem.menu removeItem:self.mainProxyItem];[self.mainSettingsSeparator.menu removeItem:self.mainSettingsSeparator];self.mainSettingsItem=nil;self.mainConnectionItem=nil;self.mainProxyItem=nil;self.mainSettingsSeparator=nil;
    [self.settingsWindow close];self.settingsWindow=nil;self.hideDockSwitch=nil;
    if(self.statusItem) {
        self.statusItem.button.menu=nil;
        self.statusItem.menu=nil;
        [NSStatusBar.systemStatusBar removeStatusItem:self.statusItem];self.statusItem=nil;
    }
}
@end
static FishMenuBarController *menuBarController;
static void OpenDockProxy(void) {
    if(!menuBarController)menuBarController=[FishMenuBarController new];
    [menuBarController openProxy:nil];
}
static BOOL menuBarTerminating=NO;
static void EnsureMenuBar(void) {
    if(menuBarController){[menuBarController installMainSettings];return;}
    if(menuBarTerminating || !NSApp ||
       ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"local.desktop.rebuiltbigfish"])return;
    menuBarController=[FishMenuBarController new];
}
// Loading the plugin also happens via pointer polling when the foot status bar
// is hidden. Do not tie the menu-bar entry to that bar's Draw/visible state.
__attribute__((constructor)) static void InitializeMenuBar(void) {
    @autoreleasepool {
        if([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"local.desktop.rebuiltbigfish"])
            dispatch_async(dispatch_get_main_queue(), ^{ EnsureMenuBar(); });
    }
}
FISH_EXPORT int FishGlassStatusIsReady(void) { if(NSThread.isMainThread && menuBarController)ApplySavedDockPreference();return atomic_load(&ready); }
FISH_EXPORT int FishGlassStatusShowContextMenu(int status,int random,int state,float x,float y) {
    NSWindow *window=FindPetWindow();
    if(!NSThread.isMainThread || !window || !isfinite(x) || !isfinite(y))return 0;
    EnsureMenuBar();if(!menuBarController)return 0;
    [menuBarController showContextMenuWithStatus:status!=0 random:random!=0 state:state point:RequestedContextScreenPoint(window,x,y)];return 1;
}
FISH_EXPORT int FishGlassStatusContextMenuOpen(void) { return atomic_load(&contextMenuOpen)?1:0; }
FISH_EXPORT int FishGlassStatusPollMenuCommand(void) {
    @synchronized(FishStatusOverlay.class){if(!menuCommands.count)return 0;int command=menuCommands.firstObject.intValue;[menuCommands removeObjectAtIndex:0];return command;}
}
FISH_EXPORT int FishGlassStatusUpdate(const char *captionUTF8, const char *toneUTF8) {
    NSString *caption = captionUTF8 ? [NSString stringWithUTF8String:captionUTF8] : @"";
    NSString *tone = toneUTF8 ? [NSString stringWithUTF8String:toneUTF8] : @"idle";
    OnMain(^{
        menuBarTerminating=NO;EnsureMenuBar();
        NSWindow *window = FindPetWindow();
        if (!window) { atomic_store(&ready, 0); return; }
        if(![window.title isEqualToString:FishDisplayName])window.title=FishDisplayName;
        BOOL created = NO;
        if (!statusPanel) {
            Class panelClass = FishPassiveStatusPanel.class;
            if (@available(macOS 26.0, *)) panelClass = FishActiveStatusPanel.class;
            statusPanel = [[panelClass alloc] initWithContentRect:NSMakeRect(0, 0, window.contentView.bounds.size.width, 60)
                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
            statusPanel.title = @"桌宠状态";
            statusPanel.opaque = NO;
            statusPanel.backgroundColor = NSColor.clearColor;
            statusPanel.hasShadow = NO; // Keep the original152 layer-shadow profile.
            statusPanel.hidesOnDeactivate = NO;
            statusPanel.floatingPanel = YES;
            statusPanel.becomesKeyOnlyIfNeeded = YES;
            statusPanel.ignoresMouseEvents = NO;
            statusPanel.releasedWhenClosed = NO;
            statusPanel.excludedFromWindowsMenu = YES;
            overlay = [[FishStatusOverlay alloc] initWithFrame:statusPanel.contentView.bounds];
            statusPanel.contentView = overlay;
            InstallObservers();
            created = YES;
        }
        if (petWindow != window) {
            CancelTaskAnimation();
            ApplyPetTaskOffset(0);
            petWindow.accessibilityChildren = originalAccessibilityChildren;
            [petWindow removeChildWindow:statusPanel];
            RestoreAvatarFrameConstraint();petWindow = window;InstallAvatarFrameConstraint(window);
            petTaskOffset=0;statusDockOffset=NSZeroPoint;CancelStatusDrag();
            originalAccessibilityChildren = [window.accessibilityChildren copy];
            statusPanel.collectionBehavior = window.collectionBehavior | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
        }
        [overlay updateCaption:caption tone:tone];
        wantsVisible = YES;
        LayoutStatus();
        UpdateTaskAccessibility();
        atomic_store(&ready, overlay.liquidGlass ? 2 : 1);
        if (created) {
            NSRect capsule = [statusPanel convertRectToScreen:[overlay convertRect:overlay.pill.frame toView:nil]];
            NSLog(@"Desktop Fish status drag frame constraint: %@ ownWindowOnly=%d classUnchanged=%d",NSStringFromClass(object_getClass(window)),freeFrameWindow==window,object_getClass(window)==freeFrameOriginalClass);
            NSLog(@"Desktop Fish window ordering: floating=%ld original=%ld; avatar/status/tasks below system panels",(long)window.level,(long)freeFrameOriginalLevel);
            NSLog(@"Desktop Fish glass geometry: parent=%@ panel=%@ capsule=%@ scale=%g", NSStringFromRect(petWindow.frame), NSStringFromRect(statusPanel.frame), NSStringFromRect(capsule), statusPanel.backingScaleFactor);
            NSLog(@"Desktop Fish status material: %@; shadow=.12/4/-1.5; height=40 radius=20; activePainting=1",
                overlay.liquidGlass ? @"NSGlassEffectView.regular tint=nil; HUD=none" : @"NSVisualEffectView.HUDWindow compatibility fallback");
            NSLog(@"Desktop Fish original glass initial focus: appActive=%d petKey=%d panelKey=%d actualPanelKey=%d; forceSelector=%d refreshSelector=%d",
                NSApp.active, petWindow.keyWindow, statusPanel.keyWindow, NSApp.keyWindow == statusPanel,
                [statusPanel respondsToSelector:NSSelectorFromString(@"_setForceActiveControls:")],
                [statusPanel respondsToSelector:NSSelectorFromString(@"_sendForcedWindowChangedKeyState")]);
        }
    });
    return atomic_load(&ready);
}
FISH_EXPORT void FishGlassStatusSetVisible(int visible) {
    OnMain(^{ wantsVisible = visible != 0; if (!wantsVisible) { ClosePluginDrawer();CloseTaskManager();CancelAllDockPanelAnimations();CancelStatusDrag(); CancelEdgeReturn(); CancelTaskAnimation(); tasksExpanded=NO; stackInsertionPending=nil; } LayoutStatus(); });
}
static void ApplyVisibleTasks(BOOL refresh) {
    NSMutableArray *tasks=[NSMutableArray new];NSMutableSet *seen=[NSMutableSet new];
    for(NSDictionary *task in taskSnapshot) {
        NSString *sid=task[@"session_id"];
        if(SessionPermanentlyHidden(ChatIDForTask(task)))continue;
        if([dismissedTaskTurns[sid] isEqualToString:task[@"turn_id"] ?: @""])continue;
        [tasks addObject:task];[seen addObject:sid];
    }
    tasks=[StableAttentionTasks(tasks,taskData) mutableCopy];
    if([taskData isEqualToArray:tasks])return;
    BOOL hadSnapshot=taskData!=nil;
    NSString *previousFront=StackTaskItems().firstObject[@"session_id"];
    BOOL previousFrontWaiting=TaskNeedsInput(TaskWithID(previousFront));
    NSMutableArray *newWaiting=[NSMutableArray new];
    for(NSDictionary *task in tasks) {
        NSDictionary *previous=TaskWithID(task[@"session_id"]);
        if(TaskNeedsInput(task)&&(!TaskNeedsInput(previous)||![previous[@"turn_id"] isEqual:task[@"turn_id"]]))[newWaiting addObject:task[@"session_id"]];
    }
    NSMutableArray *order=[NSMutableArray new];
    for(NSDictionary *task in tasks)if(![stackOrder containsObject:task[@"session_id"]])[order addObject:task[@"session_id"]];
    BOOL receivedNewTask=order.count>0;
    for(NSString *sid in stackOrder)if([seen containsObject:sid])[order addObject:sid];
    NSDictionary *currentFront=nil;for(NSDictionary *task in tasks)if([task[@"session_id"] isEqualToString:previousFront])currentFront=task;
    if(newWaiting.count||receivedNewTask||(previousFrontWaiting&&!TaskNeedsInput(currentFront))) {
        NSMutableArray *priority=[newWaiting mutableCopy],*others=[NSMutableArray new];
        for(NSString *sid in order) {
            if([priority containsObject:sid])continue;
            NSDictionary *current=nil;for(NSDictionary *task in tasks)if([task[@"session_id"] isEqualToString:sid]){current=task;break;}
            [(TaskNeedsInput(current)?priority:others) addObject:sid];
        }
        [priority addObjectsFromArray:others];order=priority;
    }
    stackOrder=order;selectedTaskID=order.firstObject;
    taskData=AttentionOrderedTasks(tasks);if(taskData.count)EnsureTaskPanel();
    NSString *visibleTop=StackTaskItems().firstObject[@"session_id"];
    if(hadSnapshot && visibleTop && (receivedNewTask||newWaiting.count||previousFrontWaiting) && ![previousFront isEqualToString:visibleTop] && taskCardsShown && !tasksExpanded && !RemoteViewerSelected())stackInsertionPending=visibleTop;
    RefreshTaskManager();
    if(refresh)UpdateTaskRows();
}
static void DismissTaskNotification(NSString *sessionID,NSString *turnID) {
    NSDictionary *task=TaskWithID(sessionID);
    // A queued click on an older row must never mute the next turn.
    if(!task || ![(task[@"turn_id"] ?: @"") isEqualToString:turnID ?: @""])return;
    QueueCompletedAcknowledgement(task);
    CancelTaskAnimation();stackInsertionPending=nil;
    if(!dismissedTaskTurns)dismissedTaskTurns=[NSMutableDictionary new];
    dismissedTaskTurns[sessionID]=turnID ?: @"";
    ApplyVisibleTasks(NO);
    if(!taskData.count)tasksExpanded=NO;
    UpdateTaskRows();
}
static void PermanentlyHideTaskNotification(NSString *sessionID) {
    NSDictionary *selected=TaskWithID(sessionID);
    NSString *chatID=ChatIDForTask(selected);
    if(!selected || SessionPermanentlyHidden(chatID))return;
    NSArray *previous=[permanentlyHiddenSessions.allObjects sortedArrayUsingSelector:@selector(compare:)];
    [permanentlyHiddenSessions addObject:chatID.lowercaseString];
    [notificationPreferences setObject:[permanentlyHiddenSessions.allObjects sortedArrayUsingSelector:@selector(compare:)] forKey:HiddenSessionDefaultsKey];
    if(![notificationPreferences synchronize]) {
        [permanentlyHiddenSessions removeObject:chatID.lowercaseString];
        [notificationPreferences setObject:previous forKey:HiddenSessionDefaultsKey];
        NSLog(@"Desktop Fish permanent notification preference could not be saved");return;
    }
    CancelTaskAnimation();stackInsertionPending=nil;
    for(NSDictionary *task in taskSnapshot)if([ChatIDForTask(task) isEqualToString:chatID])QueueCompletedAcknowledgement(task);
    [dismissedTaskTurns removeObjectForKey:sessionID];
    ApplyVisibleTasks(NO);if(!taskData.count)tasksExpanded=NO;UpdateTaskRows();
}
FISH_EXPORT void FishGlassStatusUpdateTasks(const char *jsonUTF8) {
    if (!jsonUTF8 || strlen(jsonUTF8)>256*1024) return;
    NSData *bytes = [[NSString stringWithUTF8String:jsonUTF8] dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes) return;
    id payload = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
    if (![payload isKindOfClass:NSDictionary.class] || ![payload[@"tasks"] isKindOfClass:NSArray.class]) return;
    NSMutableArray *tasks = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    for (id item in payload[@"tasks"]) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *sid=item[@"session_id"];
        if (![sid isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:sid] || [seen containsObject:sid]) continue;
        NSString *state=[item[@"state"] isKindOfClass:NSString.class] ? item[@"state"] : @"";
        NSString *chat=[item[@"chat_id"] isKindOfClass:NSString.class] ? item[@"chat_id"] : sid;
        if(![[NSUUID alloc] initWithUUIDString:chat] || [seen containsObject:chat])continue;
        BOOL retained=[item[@"retained"] isKindOfClass:NSNumber.class] && [item[@"retained"] boolValue] && [state isEqualToString:@"complete"] && ![chat isEqualToString:sid];
        if (!retained && (![item[@"expires_at"] isKindOfClass:NSNumber.class] || [item[@"expires_at"] doubleValue]<=NSDate.date.timeIntervalSince1970)) continue;
        NSMutableDictionary *safe = [NSMutableDictionary new];
        safe[@"session_id"]=chat;
        safe[@"chat_id"]=chat;
        safe[@"retained"]=@(retained);
        if(retained)safe[@"completion_id"]=sid;
        NSString *turn=[item[@"turn_id"] isKindOfClass:NSString.class] ? item[@"turn_id"] : @"";
        safe[@"turn_id"]=turn.length<=256 ? turn : @"";
        safe[@"state"]=[@[@"working",@"waiting",@"complete"] containsObject:state] ? state : @"";
        for (NSString *field in @[@"title",@"summary",@"message",@"host_id",@"host_name",@"project_id",@"project_name",@"source_chat_id"]) {
            NSString *value=[item[field] isKindOfClass:NSString.class] ? item[field] : @"";
            NSUInteger limit=[field isEqualToString:@"title"] ? 160 : ([@[@"summary",@"message"] containsObject:field]?600:256);
            if (value.length>limit) value=[value substringWithRange:[value rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,limit)]];
            safe[field]=value;
        }
        [tasks addObject:safe]; [seen addObject:chat];
        if (tasks.count>=128) break; // Up to64 active chats plus64 retained notices.
    }
    OnMain(^{
      BOOL groupsChanged=UpdateTaskHosts(payload[@"hosts"],tasks);
      for(NSDictionary *task in tasks)if(SessionPermanentlyHidden(ChatIDForTask(task)))QueueCompletedAcknowledgement(task);
      if (![taskSnapshot isEqualToArray:tasks]) {
        for(NSString *sid in [dismissedTaskTurns.allKeys copy]) {
            NSDictionary *current=nil,*previous=nil;
            for(NSDictionary *task in tasks)if([task[@"session_id"] isEqualToString:sid])current=task;
            for(NSDictionary *task in taskSnapshot)if([task[@"session_id"] isEqualToString:sid])previous=task;
            BOOL legacyRestart=![current[@"turn_id"] length] && [previous[@"state"] isEqualToString:@"complete"] && [current[@"state"] isEqualToString:@"working"];
            if(!current || ![dismissedTaskTurns[sid] isEqualToString:current[@"turn_id"]] || legacyRestart)
                [dismissedTaskTurns removeObjectForKey:sid];
        }
        taskSnapshot=[tasks copy];ApplyVisibleTasks(YES);
        // Closing a notification can leave taskData empty both before and
        // after a receipt/expiry. The independent session List still needs
        // the new source state, even when the notification set is unchanged.
        RefreshTaskManager();LayoutAnchoredTaskManager();
      }
      if(groupsChanged){RefreshTaskManager();UpdateTaskRows();}
    });
}
FISH_EXPORT void FishGlassStatusFinishDrag(void) { OnMain(^{ FinishPetDrag(); }); }
FISH_EXPORT int FishGlassStatusPollCompletedAcknowledgement(char *utf8,int capacity) {
    if(!utf8 || capacity<65)return 0;
    @synchronized(FishStatusOverlay.class) {
        NSString *sid=completedAcknowledgements.firstObject;
        if(!sid)return 0;
        const char *value=sid.UTF8String;size_t size=strlen(value);
        if(size+1>(size_t)capacity)return 0;
        memcpy(utf8,value,size+1);[completedAcknowledgements removeObjectAtIndex:0];return (int)size;
    }
}
FISH_EXPORT void FishGlassStatusAcknowledgeCompletion(const char *notificationUTF8) {
    if(!notificationUTF8 || strlen(notificationUTF8)>64)return;
    NSString *sid=[NSString stringWithUTF8String:notificationUTF8];
    OnMain(^{for(NSDictionary *task in taskData)if(RetainedCompletion(task)&&[(task[@"completion_id"] ?: task[@"session_id"]) isEqualToString:sid]) {
        DismissTaskNotification(task[@"session_id"],task[@"turn_id"]);break;
    }});
}
FISH_EXPORT void FishGlassStatusShowTasks(void) {
    OnMain(^{ if(RemoteViewerSelected()){OpenTaskManager(nil);return;} stackInsertionPending=nil; UpdateTaskRows(); SetTasksExpanded(YES,YES); RefreshActiveAppearance(); });
}
FISH_EXPORT void FishGlassStatusShowTask(const char *sessionUTF8) {
    if(!sessionUTF8 || strlen(sessionUTF8)>64)return;
    NSString *sessionID=[NSString stringWithUTF8String:sessionUTF8];
    if(!sessionID || ![[NSUUID alloc] initWithUUIDString:sessionID])return;
    OnMain(^{
        NSDictionary *requested=TaskWithID(sessionID);
        if(SessionPermanentlyHidden(ChatIDForTask(requested) ?: sessionID))return;
        BOOL wasShown=TaskCardsPresent();
        BOOL wasDismissed=dismissedTaskTurns[sessionID]!=nil;
        if(wasDismissed) {
            [dismissedTaskTurns removeObjectForKey:sessionID];ApplyVisibleTasks(NO);
        }
        if(!TaskWithID(sessionID))return;
        if(RemoteViewerSelected()){OpenTaskManager(sessionID);return;}
        RevealActiveTask(sessionID);
        BOOL same=!wasDismissed && [StackTaskItems().firstObject[@"session_id"] isEqualToString:sessionID];
        PromoteStackTask(sessionID);
        if(tasksExpanded) { stackInsertionPending=nil;SetTasksExpanded(NO,YES); }
        else {
            if(!same || !taskCardsShown)stackInsertionPending=[sessionID copy];
            taskCardsShown=YES;UpdateTaskRows();
        }
        if(same && wasShown)[taskStack shake];
        RefreshActiveAppearance();
    });
}
// The Unity input backend can sample the current cursor after a queued click.
// Preserve the actual window event's position and order, including quick taps.
FISH_EXPORT int FishGlassStatusPollAvatarPointer(float *x,float *y,float *screenX,float *screenY) {
    if(!x || !y || !screenX || !screenY)return 0;
    @synchronized(FishStatusOverlay.class) {
        if(!avatarPointerCount)return 0;
        FishAvatarPointer event=avatarPointerQueue[avatarPointerHead];
        avatarPointerHead=(avatarPointerHead+1)%128;avatarPointerCount--;
        *x=event.x;*y=event.y;*screenX=event.screenX;*screenY=event.screenY;return event.phase;
    }
}
FISH_EXPORT void FishGlassStatusDestroy(void) {
    OnMain(^{
        CancelAllDockPanelAnimations();menuBarTerminating=YES;[menuBarController dispose];menuBarController=nil;
        contextPointerValid=NO;
        CancelStatusDrag();CancelEdgeReturn();
        @synchronized(FishStatusOverlay.class) { avatarPointerHead=avatarPointerCount=0;completedAcknowledgements=nil;menuCommands=nil; }
        CancelTaskAnimation();
        wantsVisible=NO;
        ApplyPetTaskOffset(0);
        if (outsideClickMonitor) [NSEvent removeMonitor:outsideClickMonitor];
        if (localClickMonitor) [NSEvent removeMonitor:localClickMonitor];
        if (taskActionScrollObserver) [NSNotificationCenter.defaultCenter removeObserver:taskActionScrollObserver];
        taskActionScrollObserver=nil;
        outsideClickMonitor=nil; localClickMonitor=nil;
        [petWindow removeChildWindow:taskPanel]; [taskPanel orderOut:nil]; [taskPanel close];
        DisposePluginDock();DisposeTaskManager();activeDockPlugin=FishDockCards;activeTaskFilter=FishActiveTaskAll;activeTaskPage=0;taskHosts=nil;taskPanel=nil; taskScroll=nil; taskDocument=nil; taskListSurface=nil; taskRows=nil;taskActionOverlay=nil; taskStack=nil; taskData=nil;taskSnapshot=nil;dismissedTaskTurns=nil;permanentlyHiddenSessions=nil;notificationPreferences=nil; selectedTaskID=nil; stackOrder=nil;stackInsertionPending=nil;tasksExpanded=NO;
        taskRowsExpandUpward=YES;
        taskCardsShown=YES; petTaskOffset=0;statusDockOffset=NSZeroPoint;
        for (id token in observers) [NSNotificationCenter.defaultCenter removeObserver:token];
        observers = nil;
        [petWindow removeChildWindow:statusPanel];
        [statusPanel orderOut:nil];
        [statusPanel close];
        petWindow.accessibilityChildren=originalAccessibilityChildren;
        RestoreAvatarFrameConstraint();originalAccessibilityChildren=nil;
        overlay = nil; statusPanel = nil; petWindow = nil;
        wantsVisible = YES;
        atomic_store(&ready, 0);
    });
}
