// Included after FishTaskRow. Remote Viewer is a glass bubble anchored above the Dock.
// The Remote Viewer and desktop bubble cards are separate Dock plugins.
static BOOL RemoteViewerSelected(void) { return activeDockPlugin==FishDockRemote; }
static NSImage *ProjectHeaderImage(BOOL collapsed,BOOL showsFolder) {
    static NSArray<NSImage *> *variants;
    static dispatch_once_t once;dispatch_once(&once,^{
        NSImage *folder=[[NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:nil]
            imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightRegular]];
        NSMutableArray *images=[NSMutableArray new];
        for(NSUInteger variant=0;variant<2;variant++) {
          BOOL folderVisible=variant==0;
          for(NSString *name in @[@"chevron.down",@"chevron.right"]) {
            NSImage *arrow=[[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]
                imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:8 weight:NSFontWeightSemibold]];
            // One template image keeps both native symbols tinted together,
            // with a fixed title inset in expanded and collapsed states.
            NSImage *image=[NSImage imageWithSize:NSMakeSize(folderVisible?28:10,14) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                NSArray *symbols=folderVisible?@[arrow,folder]:@[arrow];NSRect slots[]={NSMakeRect(0,2,8,10),NSMakeRect(12,1,14,12)};
                for(NSUInteger i=0;i<symbols.count;i++) {
                    NSImage *symbol=symbols[i];NSRect slot=slots[i];NSSize size=symbol.size;
                    CGFloat scale=MIN(NSWidth(slot)/size.width,NSHeight(slot)/size.height);
                    NSRect target=NSMakeRect(NSMidX(slot)-size.width*scale/2,NSMidY(slot)-size.height*scale/2,size.width*scale,size.height*scale);
                    [symbol drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
                }
                return YES;
            }];
            image.template=YES;[images addObject:image];
          }
        }
        variants=[images copy];
    });
    return variants[(showsFolder?0:2)+(collapsed?1:0)];
}
static NSString *ProjectCollapseKey(NSString *host,NSString *project) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:@[host,project] options:0 error:nil];
    return [[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];
}
static NSString *CoFishSetupStateDirectory(void);
#ifndef FISH_MANAGER_CATALOG_PATH
#define FISH_MANAGER_CATALOG_PATH() [CoFishSetupStateDirectory() stringByAppendingPathComponent:@"codex-chat-catalog.json"]
#endif

@interface FishManagerDocument : NSView
@end
@implementation FishManagerDocument
- (BOOL)isFlipped { return YES; }
@end

static NSString *ManagerHostTabLabel(NSString *name,CGFloat width,NSFont *font) {
    NSDictionary *attributes=@{NSFontAttributeName:font};
    if([name sizeWithAttributes:attributes].width<=width)return name;
    NSString *prefix=name;
    while(prefix.length&&[[prefix stringByAppendingString:@"…"]sizeWithAttributes:attributes].width>width)
        prefix=[prefix substringToIndex:[prefix rangeOfComposedCharacterSequenceAtIndex:prefix.length-1].location];
    return [prefix stringByAppendingString:@"…"];
}

// A translucent grouped-list tint over the existing native Regular glass.
// This mask clips only row fills, never an extra nested glass effect.
@interface FishManagerGroup : NSView
@end
@implementation FishManagerGroup
- (instancetype)initWithFrame:(NSRect)frame {
    if(!(self=[super initWithFrame:frame]))return nil;
    self.wantsLayer=YES;self.clipsToBounds=YES;self.layer.masksToBounds=YES;
    self.layer.cornerRadius=16;self.layer.cornerCurve=kCACornerCurveContinuous;
    self.accessibilityElement=YES;self.accessibilityRole=NSAccessibilityGroupRole;
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        // A light neutral backing distinguishes the rows while the native
        // glass underneath supplies live blur and background color treatment.
        self.layer.backgroundColor=[NSColor.labelColor colorWithAlphaComponent:.06].CGColor;
        self.layer.borderColor=[NSColor.labelColor colorWithAlphaComponent:.08].CGColor;
        self.layer.borderWidth=.5;
    }];
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance];self.needsDisplay=YES; }
@end

#ifndef FISH_MANAGER_REDUCE_MOTION
#define FISH_MANAGER_REDUCE_MOTION() NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion
#endif
// Rotate an independent symbol layer about its center, never the row or the
// AppKit-managed backing-layer geometry. No timer or repeated view refresh.
@interface FishManagerStateImage : NSView
@property(nonatomic,strong) NSImage *image;
@property(nonatomic,strong) NSColor *contentTintColor;
@property(nonatomic,strong) CALayer *symbolLayer;
@property(nonatomic) BOOL spinning;
- (void)refreshMotion;
@end
@implementation FishManagerStateImage
- (instancetype)initWithFrame:(NSRect)frame {
    if(!(self=[super initWithFrame:frame]))return nil;
    self.wantsLayer=YES;self.symbolLayer=[CALayer layer];
    self.symbolLayer.contentsGravity=kCAGravityResizeAspect;
    [self.layer addSublayer:self.symbolLayer];return self;
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)layout {
    [super layout];[CATransaction begin];[CATransaction setDisableActions:YES];
    self.symbolLayer.frame=self.bounds;[CATransaction commit];
}
- (void)setImage:(NSImage *)image { _image=image;self.needsDisplay=YES; }
- (void)setContentTintColor:(NSColor *)color { _contentTintColor=color;self.needsDisplay=YES; }
- (void)updateLayer {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        NSImage *tinted=[NSImage imageWithSize:NSMakeSize(12,12) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [self.image drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
            [self.contentTintColor setFill];NSRectFillUsingOperation(rect,NSCompositingOperationSourceIn);return YES;
        }];
        [CATransaction begin];[CATransaction setDisableActions:YES];
        self.symbolLayer.contentsScale=self.window.backingScaleFactor?:NSScreen.mainScreen.backingScaleFactor;
        self.symbolLayer.contents=(__bridge id)[tinted CGImageForProposedRect:NULL context:nil hints:nil];
        [CATransaction commit];
    }];
}
- (void)setSpinning:(BOOL)spinning { _spinning=spinning;[self refreshMotion]; }
- (void)refreshMotion {
    if(!self.spinning||FISH_MANAGER_REDUCE_MOTION()){[self.symbolLayer removeAnimationForKey:@"workingRotation"];return;}
    if([self.symbolLayer animationForKey:@"workingRotation"])return;
    CABasicAnimation *rotation=[CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    rotation.fromValue=@0;rotation.toValue=@(-2*M_PI);rotation.duration=1.2;rotation.repeatCount=HUGE_VALF;
    rotation.beginTime=[self.symbolLayer convertTime:CACurrentMediaTime() fromLayer:nil];
    rotation.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [self.symbolLayer addAnimation:rotation forKey:@"workingRotation"];
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance];self.needsDisplay=YES; }
@end

static NSArray<NSString *> *ProjectSummaryStates(void) {return @[@"waiting",@"working",@"complete_unread",@"idle"];}
static NSString *ProjectSummaryName(NSString *state) {
    return @{@"waiting":@"等待回复",@"working":@"工作中",@"complete_unread":@"完成未读",@"idle":@"空闲"}[state];
}

// Status counts are text and symbols on the existing glass, with no badge plate.
@interface FishProjectSummary : NSView
@property(nonatomic,copy) NSDictionary<NSString *,NSNumber *> *counts;
@property(nonatomic,strong) NSArray<FishManagerStateImage *> *icons;
@property(nonatomic,strong) NSArray<NSTextField *> *labels;
@property(nonatomic) CGFloat preferredWidth;
- (void)updateCounts:(NSDictionary<NSString *,NSNumber *> *)counts;
- (void)refreshMotion:(BOOL)presented;
@end
@implementation FishProjectSummary
- (instancetype)initWithFrame:(NSRect)frame {
    if(!(self=[super initWithFrame:frame]))return nil;
    self.accessibilityHidden=YES;
    NSMutableArray *icons=[NSMutableArray new],*labels=[NSMutableArray new];
    NSArray *symbols=@[@"questionmark.bubble.fill",@"arrow.triangle.2.circlepath",@"checkmark.circle.fill",@"zzz"];
    NSArray *colors=@[NSColor.systemBlueColor,NSColor.secondaryLabelColor,NSColor.systemGreenColor,NSColor.secondaryLabelColor];
    for(NSUInteger i=0;i<symbols.count;i++) {
        FishManagerStateImage *icon=[[FishManagerStateImage alloc]initWithFrame:NSZeroRect];
        icon.image=[[NSImage imageWithSystemSymbolName:symbols[i] accessibilityDescription:nil]imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular]];
        icon.contentTintColor=colors[i];[self addSubview:icon];[icons addObject:icon];
        NSTextField *number=[NSTextField labelWithString:@""];number.font=[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightMedium];
        number.textColor=colors[i];[self addSubview:number];[labels addObject:number];
    }
    self.icons=icons;self.labels=labels;return self;
}
- (NSView *)hitTest:(NSPoint)point {return nil;}
- (void)updateCounts:(NSDictionary<NSString *,NSNumber *> *)counts {
    self.counts=counts;CGFloat width=0;NSArray *states=ProjectSummaryStates();
    for(NSUInteger i=0;i<states.count;i++) {
        NSUInteger count=[counts[states[i]]unsignedIntegerValue];self.icons[i].hidden=self.labels[i].hidden=count==0;
        self.labels[i].stringValue=count?[NSString stringWithFormat:@"%lu",(unsigned long)count]:@"";
        if(count)width+=(width?10:0)+15+ceil(self.labels[i].cell.cellSize.width);
    }
    self.preferredWidth=width;self.needsLayout=YES;
}
- (void)layout {
    [super layout];CGFloat x=0;
    for(NSUInteger i=0;i<self.icons.count;i++)if(!self.icons[i].hidden) {
        CGFloat width=ceil(self.labels[i].cell.cellSize.width);
        self.icons[i].frame=NSMakeRect(x,1,12,12);self.labels[i].frame=NSMakeRect(x+15,0,width,14);x+=15+width+10;
    }
}
- (void)refreshMotion:(BOOL)presented {
    for(NSUInteger i=0;i<self.icons.count;i++)self.icons[i].spinning=presented&&!self.isHiddenOrHasHiddenAncestor&&!self.icons[i].hidden&&i==1;
}
@end

@interface FishProjectHeaderCell : NSButtonCell
@property(nonatomic) CGFloat trailingInset;
@end
@implementation FishProjectHeaderCell
- (NSRect)titleRectForBounds:(NSRect)bounds {
    NSRect rect=[super titleRectForBounds:bounds];rect.size.width=MAX(0,MIN(NSMaxX(rect),NSMaxX(bounds)-self.trailingInset)-NSMinX(rect));return rect;
}
- (NSRect)drawTitle:(NSAttributedString *)title withFrame:(NSRect)frame inView:(NSView *)view {
    frame.size.width=MAX(0,MIN(NSMaxX(frame),NSWidth(view.bounds)-self.trailingInset)-NSMinX(frame));
    return [super drawTitle:title withFrame:frame inView:view];
}
@end

@interface FishProjectHeaderButton : NSButton
@property(nonatomic,strong) FishProjectSummary *summary;
- (void)updateSummary:(NSDictionary<NSString *,NSNumber *> *)counts collapsed:(BOOL)collapsed;
@end
@implementation FishProjectHeaderButton
+ (Class)cellClass {return FishProjectHeaderCell.class;}
- (instancetype)initWithFrame:(NSRect)frame {
    if(!(self=[super initWithFrame:frame]))return nil;
    self.summary=[[FishProjectSummary alloc]initWithFrame:NSZeroRect];self.summary.hidden=YES;[self addSubview:self.summary];return self;
}
- (void)updateSummary:(NSDictionary<NSString *,NSNumber *> *)counts collapsed:(BOOL)collapsed {
    [self.summary updateCounts:counts];self.summary.hidden=!collapsed;
    ((FishProjectHeaderCell *)self.cell).trailingInset=collapsed?self.summary.preferredWidth+10:0;
    NSMutableArray *names=[NSMutableArray new];
    if(collapsed)for(NSString *state in ProjectSummaryStates())if([counts[state]unsignedIntegerValue])
        [names addObject:[NSString stringWithFormat:@"%@ %@",ProjectSummaryName(state),counts[state]]];
    self.accessibilityHelp=names.count?[names componentsJoinedByString:@"，"]:nil;
    self.needsLayout=YES;self.needsDisplay=YES;
}
- (void)layout {
    [super layout];self.summary.frame=NSMakeRect(MAX(0,NSWidth(self.bounds)-self.summary.preferredWidth),(NSHeight(self.bounds)-14)/2,self.summary.preferredWidth,14);
}
@end

// Remote Viewer tools sit on a flat list, not on notification-card glass.
// Keep native button interaction/AX/tooltips; draw a neutral gray rollover
// instead of the system circular bezel's white surface in this context.
static BOOL ManagerPointerInside(NSView *view) {
    NSWindow *window=view.window;
    if(!window.visible||window.ignoresMouseEvents||view.isHiddenOrHasHiddenAncestor)return NO;
    NSPoint point=[view convertPoint:[window convertPointFromScreen:FISH_TASK_ACTION_MOUSE_LOCATION()]fromView:nil];
    // Unclipped AppKit views may have a visibleRect larger than their bounds.
    return NSPointInRect(point,NSIntersectionRect(view.bounds,view.visibleRect));
}

@interface FishManagerToolButton : FishTaskActionButton
@property(nonatomic,strong) NSTrackingArea *toolTracking;
@end
@implementation FishManagerToolButton
- (instancetype)initWithFrame:(NSRect)frame {
    if(!(self=[super initWithFrame:frame]))return nil;
    self.wantsLayer=YES;return self;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if(self.toolTracking&&NSEqualRects(self.toolTracking.rect,self.bounds))return;
    if(self.toolTracking)[self removeTrackingArea:self.toolTracking];
    self.toolTracking=[[NSTrackingArea alloc]initWithRect:self.bounds options:NSTrackingMouseEnteredAndExited|NSTrackingActiveAlways owner:self userInfo:nil];
    [self addTrackingArea:self.toolTracking];
}
- (void)mouseEntered:(NSEvent *)event { [self updatePointerInside:YES]; }
- (void)mouseExited:(NSEvent *)event { [self updatePointerInside:NO]; }
- (void)setEnabled:(BOOL)enabled {
    if(!enabled)[self updatePointerInside:NO];[super setEnabled:enabled];
}
- (void)drawRect:(NSRect)dirtyRect {
    if(self.enabled&&(self.pointerInside||self.highlighted)) {
        [[NSColor colorWithWhite:.5 alpha:self.highlighted?.30:.18]setFill];
        [[NSBezierPath bezierPathWithOvalInRect:self.bounds]fill];
    }
    // NSButtonCell also changes template-image ink on rollover/inactive
    // windows. Draw the SF Symbol in fixed semantic ink so only the disk
    // changes on hover; the native button still owns input, AX and tooltips.
    NSImage *symbol=self.image;if(!symbol)return;
    NSColor *ink=self.enabled?[(self.contentTintColor?:NSColor.labelColor)colorWithAlphaComponent:1]:NSColor.disabledControlTextColor;
    NSImage *tinted=[NSImage imageWithSize:symbol.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [symbol drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        [ink setFill];NSRectFillUsingOperation(rect,NSCompositingOperationSourceIn);return YES;
    }];
    CGFloat scale=MIN(1,MIN(NSWidth(self.bounds)/symbol.size.width,NSHeight(self.bounds)/symbol.size.height));
    NSRect target=NSMakeRect(NSMidX(self.bounds)-symbol.size.width*scale/2,NSMidY(self.bounds)-symbol.size.height*scale/2,symbol.size.width*scale,symbol.size.height*scale);
    [tinted drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
@end

@interface FishManagerRow : FishTaskRow
@property(nonatomic,strong) NSTrackingArea *hoverTracking;
@property(nonatomic,strong) FishManagerStateImage *stateImage;
@property(nonatomic,strong) NSBox *separator;
@property(nonatomic,copy) NSString *displayState;
@property(nonatomic,strong) NSColor *stateColor;
@property(nonatomic) BOOL hovered;
@property(nonatomic,strong) FishReplyView *replyView;
@property(nonatomic,copy) void (^replyAction)(FishManagerRow *row);
@property(nonatomic,copy) NSString *replyReceipt;
- (void)reconcileHover;
@end
@implementation FishManagerRow
- (BOOL)usesTaskGlass { return NO; }
- (instancetype)initWithFrame:(NSRect)frame {
    if(!(self=[super initWithFrame:frame]))return nil;
    // Reuse identity and flat layout; directory actions are deliberately
    // different from notification-card close/hide/acknowledgement actions.
    self.titleLabel.font=[NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    self.messageLabel.font=[NSFont systemFontOfSize:11];
    self.dismissButton=[[FishManagerToolButton alloc]initWithFrame:self.dismissSurface.frame];
    self.hideSessionButton=[[FishManagerToolButton alloc]initWithFrame:self.hideSessionSurface.frame];
    self.dismissButton.target=self;self.hideSessionButton.target=self;
    self.dismissSurface=self.dismissButton;self.hideSessionSurface=self.hideSessionButton;
    [self addSubview:self.dismissSurface];[self addSubview:self.hideSessionSurface];
    self.stateImage=[FishManagerStateImage new];
    [self.content addSubview:self.stateImage];
    self.separator=[NSBox new];self.separator.boxType=NSBoxSeparator;
    [self.content addSubview:self.separator];self.layer.cornerRadius=0;
    self.dismissSurface.hidden=YES;self.hideSessionSurface.hidden=YES;
    [self.dismissButton setButtonType:NSButtonTypePushOnPushOff];
    // The outline/fill SF Symbol expresses selection. Keep native mouse-down
    // feedback, but avoid a second persistent bezel behind the filled icon.
    ((NSButtonCell *)self.dismissButton.cell).showsStateBy=NSNoCellMask;
    NSMenu *menu=[[NSMenu alloc]initWithTitle:@"聊天"];
    for(NSArray *entry in @[@[@"快捷发送消息…",@"bubble.circle",NSStringFromSelector(@selector(quickReply:))],@[@"查看",@"arrow.up.right",NSStringFromSelector(@selector(openTask:))]]) {
        NSMenuItem *item=[[NSMenuItem alloc]initWithTitle:entry[0] action:NSSelectorFromString(entry[2]) keyEquivalent:@""];item.target=self;
        // NSMenu's state column owns the icon; item.image would add a second column.
        item.offStateImage=[NSImage imageWithSystemSymbolName:entry[1] accessibilityDescription:nil];[menu addItem:item];
    }
    self.menu=menu;self.button.menu=menu;
    __weak FishManagerRow *weak=self;
    NSArray *actions=@[[[NSAccessibilityCustomAction alloc]initWithName:@"快捷发送消息" handler:^BOOL{[weak quickReply:nil];return weak!=nil;}],[[NSAccessibilityCustomAction alloc]initWithName:@"查看" handler:^BOOL{[weak openTask:nil];return weak!=nil;}]];
    self.button.accessibilityCustomActions=actions;self.button.cell.accessibilityCustomActions=actions;
    return self;
}
- (void)quickReply:(id)sender {if(self.replyAction)self.replyAction(self);}
- (void)openTask:(id)sender {NSURL *url=ReplyChatURL(self.sourceChatID?:self.chatID,self.hostID?:@"local");if(url)FISH_TASK_OPEN_URL(url);}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        NSColor *fill=self.stateColor?[self.stateColor colorWithAlphaComponent:.11+(self.hovered?.04:0)]:(self.hovered?[NSColor.controlAccentColor colorWithAlphaComponent:.06]:NSColor.clearColor);
        self.layer.backgroundColor=fill.CGColor;
    }];
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance];self.needsDisplay=YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    // Keep a stable area when geometry is unchanged. InVisibleRect is unsafe
    // here: an unclipped row's visibleRect can cover the entire list viewport.
    if(!self.hoverTracking||!NSEqualRects(self.hoverTracking.rect,self.bounds)) {
        if(self.hoverTracking)[self removeTrackingArea:self.hoverTracking];
        self.hoverTracking=[[NSTrackingArea alloc]initWithRect:self.bounds options:NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved|NSTrackingActiveAlways owner:self userInfo:nil];
        [self addTrackingArea:self.hoverTracking];
    }
    [self reconcileHover];
}
- (void)showHover:(BOOL)inside {
    self.hovered=inside;BOOL hidden=(!inside&&!self.replyView)||!self.button.enabled;
    self.dismissSurface.hidden=self.hideSessionSurface.hidden=hidden;
    self.dismissButton.hidden=self.hideSessionButton.hidden=hidden;
    self.needsDisplay=YES;
}
- (void)reconcileHover {
    BOOL inside=ManagerPointerInside(self);[self showHover:inside];
    for(FishTaskActionButton *tool in @[self.dismissButton,self.hideSessionButton])
        [tool updatePointerInside:inside&&ManagerPointerInside(tool)];
}
- (void)mouseEntered:(NSEvent *)event { [self reconcileHover]; }
- (void)mouseExited:(NSEvent *)event { [self reconcileHover]; }
- (void)mouseMoved:(NSEvent *)event { [self reconcileHover]; }
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow];[self reconcileHover]; }
- (void)setHidden:(BOOL)hidden { [super setHidden:hidden];[self reconcileHover]; }
- (void)layout {
    [super layout];CGFloat width=NSWidth(self.bounds),height=NSHeight(self.bounds);
    CGFloat headerY=height-44;
    self.button.frame=NSMakeRect(0,headerY,width,44);
    self.dismissSurface.frame=NSMakeRect(width-52,headerY+12,20,20);self.hideSessionSurface.frame=NSMakeRect(width-26,headerY+12,20,20);
    // Match the native circular rollover/pressed bezel in every toggle state.
    self.dismissButton.layer.cornerRadius=NSHeight(self.dismissButton.bounds)/2;
    self.titleLabel.frame=NSMakeRect(28,headerY+23,MAX(0,width-88),16);
    self.messageLabel.frame=NSMakeRect(28,headerY+7,MAX(0,width-88),15);
    self.stateImage.frame=NSMakeRect(8,headerY+25,12,12);
    self.separator.frame=NSMakeRect(28,0,MAX(0,width-44),1);
    if(self.replyView){self.replyView.frame=NSMakeRect(12,8,MAX(1,width-24),MAX(1,height-56));self.replyView.needsLayout=YES;}
    self.accessibilityChildren=self.replyView?@[self.button,self.replyView]:@[self.button];
}
- (void)updateTask:(NSDictionary *)task {
    [super updateTask:task];
    NSString *catalog=task[@"display_state"],*turn=task[@"display_turn_id"];
    BOOL receipt=[catalog isKindOfClass:NSString.class]&&[@[@"complete_read",@"complete_unread"]containsObject:catalog]&&[turn isKindOfClass:NSString.class]&&turn.length;
    if(self.waiting)self.displayState=@"waiting";
    else if([task[@"state"]isEqualToString:@"working"])self.displayState=@"working";
    else if(receipt&&(!self.completed||[turn isEqualToString:self.turnID]))self.displayState=[catalog isEqualToString:@"complete_read"]?@"idle":catalog;
    else self.displayState=self.completed?@"complete_unread":@"idle";
    NSColor *color=NSColor.secondaryLabelColor;NSString *symbol=@"zzz",*label=@"空闲";self.stateColor=nil;
    if([self.displayState isEqualToString:@"working"]){symbol=@"arrow.triangle.2.circlepath";label=@"工作中";}
    else if([self.displayState isEqualToString:@"complete_unread"]){color=NSColor.systemGreenColor;symbol=@"checkmark.circle.fill";label=@"完成未读";self.stateColor=color;}
    else if(self.waiting){color=NSColor.systemBlueColor;symbol=@"questionmark.bubble.fill";label=@"等待回复";self.stateColor=color;}
    if([self.displayState isEqualToString:@"idle"]) {
        self.messageLabel.stringValue=[task[@"summary"] length]?task[@"summary"]:([task[@"message"] length]?task[@"message"]:@"暂无消息");
        self.button.accessibilityHelp=[task[@"message"] length]?task[@"message"]:self.messageLabel.stringValue;
    }
    self.stateImage.image=[[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular]];
    self.stateImage.contentTintColor=color;
    self.messageLabel.textColor=([self.displayState isEqualToString:@"complete_unread"]||self.waiting)?color:NSColor.secondaryLabelColor;
    self.dismissButton.image=[NSImage imageWithSystemSymbolName:self.replyView?@"bubble.circle.fill":@"bubble.circle" accessibilityDescription:nil];
    self.dismissButton.action=@selector(quickReply:);self.dismissButton.accessibilityLabel=@"快捷发送消息";self.dismissButton.toolTip=@"快捷发送消息";
    self.dismissButton.accessibilityHelp=[NSString stringWithFormat:@"向%@发送消息",self.titleLabel.stringValue];
    self.dismissButton.state=self.replyView?NSControlStateValueOn:NSControlStateValueOff;
    // Selection changes outline to fill, never the glyph color.
    self.dismissButton.contentTintColor=NSColor.labelColor;
    self.dismissButton.layer.cornerRadius=NSHeight(self.dismissButton.bounds)/2;
    // The selected SF Symbol owns its fill; do not add a second painted bezel.
    self.dismissButton.layer.backgroundColor=NSColor.clearColor.CGColor;
    self.dismissButton.toolTip=self.replyView?@"收起跟进输入":@"快捷发送消息";
    self.dismissButton.accessibilityValue=self.replyView?@"输入已展开":@"输入已收起";
    self.hideSessionButton.image=[NSImage imageWithSystemSymbolName:@"arrow.up.right" accessibilityDescription:nil];
    self.hideSessionButton.contentTintColor=NSColor.labelColor;
    self.hideSessionButton.action=@selector(openTask:);self.hideSessionButton.accessibilityLabel=@"查看";self.hideSessionButton.toolTip=@"在 Codex 中查看";
    self.hideSessionButton.accessibilityHelp=[NSString stringWithFormat:@"在 Codex 中查看%@",self.titleLabel.stringValue];
    BOOL valid=ReplyChatURL(self.sourceChatID?:self.chatID,self.hostID?:@"local")!=nil;
    self.dismissButton.enabled=self.hideSessionButton.enabled=valid;
    if(self.replyReceipt.length)self.messageLabel.stringValue=self.replyReceipt;
    // Editing extends the same row; keep its title and latest message on their
    // original separate lines instead of concatenating them with punctuation.
    self.titleLabel.hidden=self.messageLabel.hidden=NO;
    self.button.accessibilityValue=[NSString stringWithFormat:@"%@\n%@",label,self.messageLabel.stringValue];
    [self showHover:self.hovered];
}
@end

// Only the inline editor may take keyboard focus; browsing remains nonactivating.
@interface FishManagerPanel : FishActiveStatusPanel
@property(nonatomic,weak) FishReplyController *replyController;
@property(nonatomic) BOOL editingReply;
@end
@implementation FishManagerPanel
- (BOOL)canBecomeKeyWindow {return self.editingReply;}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if(self.editingReply&&[self.replyController handleKeyEquivalent:event])return YES;
    return [super performKeyEquivalent:event];
}
@end

@interface FishTaskManagerController : NSObject<NSWindowDelegate>
@property(nonatomic,strong) NSPanel *window;
@property(nonatomic,strong) NSView *surface,*body;
@property(nonatomic,strong) CAShapeLayer *surfaceBoundary;
@property(nonatomic,strong) NSScrollView *hostScroll,*scroll;
@property(nonatomic,strong) NSView *hostDocument;
@property(nonatomic,strong) NSSegmentedControl *tabs;
@property(nonatomic,strong) FishManagerDocument *document;
@property(nonatomic,strong) NSMutableDictionary<NSString *,FishManagerRow *> *rows;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSNumber *> *scrollOffsets;
@property(nonatomic,strong) NSMutableArray<NSButton *> *headings;
@property(nonatomic,strong) NSMutableDictionary<NSString *,FishProjectHeaderButton *> *projectButtons;
@property(nonatomic,strong) NSMutableDictionary<NSString *,FishManagerGroup *> *projectGroups;
@property(nonatomic,strong) NSMutableSet<NSString *> *collapsedProjects;
@property(nonatomic,strong) NSTextField *emptyLabel;
@property(nonatomic,copy) NSString *selectedHost,*selectedTask;
@property(nonatomic,copy) NSArray *displayedHosts,*lastTasks;
@property(nonatomic,copy) NSArray *catalog,*catalogStamp;
@property(nonatomic,strong) NSMutableArray<NSString *> *sessionOrder;
@property(nonatomic) CGFloat contentHeight;
@property(nonatomic,strong) FishReplyController *replyController;
@property(nonatomic,copy) NSString *replySession;
- (void)openReplyForRow:(FishManagerRow *)row;
- (void)closeReply;
- (void)revealReply;

@property(nonatomic) BOOL disposed,presented;
- (void)showTask:(NSString *)sessionID;
- (void)refresh;
- (void)layoutContent;
- (void)layoutHostTools;
- (void)revealSelectedHost;
- (void)toggleProject:(NSButton *)sender;
- (void)refreshWorkingAnimations;
- (void)reconcileHover;
- (void)dispose;
@end

@implementation FishTaskManagerController
- (instancetype)init {
    if(!(self=[super init]))return nil;
    self.selectedHost=@"local";self.rows=[NSMutableDictionary new];self.scrollOffsets=[NSMutableDictionary new];self.headings=[NSMutableArray new];
    self.sessionOrder=[NSMutableArray new];
    self.projectButtons=[NSMutableDictionary new];self.projectGroups=[NSMutableDictionary new];self.collapsedProjects=[NSMutableSet new];
    id saved=[AppearancePreferences() objectForKey:@"remoteCollapsedProjects"];
    if([saved isKindOfClass:NSArray.class])for(id key in saved) {
        if(![key isKindOfClass:NSString.class]||[key length]>1024)continue;
        id pair=[NSJSONSerialization JSONObjectWithData:[key dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if([pair isKindOfClass:NSArray.class]&&[pair count]==2&&[pair[0] isKindOfClass:NSString.class]&&[pair[1] isKindOfClass:NSString.class])[self.collapsedProjects addObject:key];
    }
    self.window=[[FishManagerPanel alloc]initWithContentRect:NSMakeRect(0,0,444,520) styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    self.window.title=@"Remote Viewer";self.window.releasedWhenClosed=NO;self.window.delegate=self;
    self.window.opaque=NO;self.window.backgroundColor=NSColor.clearColor;self.window.hasShadow=NO;self.window.hidesOnDeactivate=NO;self.window.floatingPanel=YES;self.window.excludedFromWindowsMenu=YES;
    self.window.allowsToolTipsWhenApplicationIsInactive=YES;self.window.contentView.wantsLayer=YES;self.window.contentView.clipsToBounds=NO;
    self.body=[NSView new];
    if(@available(macOS 26.0,*)) {
        NSGlassEffectView *glass=[NSGlassEffectView new];glass.style=NSGlassEffectViewStyleRegular;glass.cornerRadius=24;glass.contentView=self.body;self.surface=glass;
    } else {
        NSVisualEffectView *glass=[NSVisualEffectView new];glass.material=NSVisualEffectMaterialHUDWindow;glass.blendingMode=NSVisualEffectBlendingModeBehindWindow;glass.state=NSVisualEffectStateActive;[glass addSubview:self.body];self.surface=glass;
    }
    [self.window.contentView addSubview:self.surface];
    // Glass draws an intrinsic outer halo even with NSWindow.hasShadow=NO.
    // Bound the final composite, not the glass's own backing/content layers.
    // Layout keeps one backing pixel outside the authored face for its rim.
    self.surfaceBoundary=[CAShapeLayer layer];self.surfaceBoundary.fillColor=NSColor.blackColor.CGColor;
    self.window.contentView.layer.mask=self.surfaceBoundary;
    self.hostScroll=[NSScrollView new];self.hostScroll.drawsBackground=NO;self.hostScroll.hasHorizontalScroller=YES;
    self.hostScroll.autohidesScrollers=YES;self.hostScroll.scrollerStyle=NSScrollerStyleOverlay;
    self.hostDocument=[NSView new];self.hostScroll.documentView=self.hostDocument;
    self.tabs=[NSSegmentedControl new];self.tabs.trackingMode=NSSegmentSwitchTrackingSelectOne;
    // This control switches pages, rather than executing an accent-colored action.
    if(@available(macOS 27.0,*)){self.tabs.segmentStyle=NSSegmentStyleAutomatic;self.tabs.role=NSSegmentedControlRoleTabs;}
    else self.tabs.segmentStyle=NSSegmentStyleTexturedRounded;
    self.tabs.font=[NSFont systemFontOfSize:13];
    self.tabs.target=self;self.tabs.action=@selector(selectHost:);self.tabs.accessibilityLabel=@"任务环境";
    [self.hostDocument addSubview:self.tabs];
    overlay.remoteHostScroll=self.hostScroll;[overlay.toolContent addSubview:self.hostScroll];
    self.hostScroll.hidden=!RemoteViewerSelected();
    self.scroll=[NSScrollView new];self.scroll.drawsBackground=NO;self.scroll.hasVerticalScroller=YES;
    self.scroll.autohidesScrollers=YES;self.scroll.scrollerStyle=NSScrollerStyleOverlay;
    self.document=[FishManagerDocument new];self.scroll.documentView=self.document;[self.body addSubview:self.scroll];
    self.scroll.contentView.postsBoundsChangedNotifications=YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(hoverGeometryChanged:) name:NSViewBoundsDidChangeNotification object:self.scroll.contentView];
    self.emptyLabel=[NSTextField labelWithString:@""];self.emptyLabel.textColor=NSColor.secondaryLabelColor;
    self.emptyLabel.alignment=NSTextAlignmentCenter;[self.document addSubview:self.emptyLabel];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(accessibilityOptionsChanged:) name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    [self refresh];return self;
}
- (void)setPresented:(BOOL)presented {
    _presented=presented;if(!presented){[self.window makeFirstResponder:nil];[self.window resignKeyWindow];}
    [self refreshWorkingAnimations];[self reconcileHover];
}
- (void)openReplyForRow:(FishManagerRow *)row {
    if(self.disposed||self.rows[row.sessionID]!=row||row.hidden)return;
    if([self.replySession isEqual:row.sessionID]){[self closeReply];return;}
    if(!self.replyController){
        self.replyController=[FishReplyController new];((FishManagerPanel *)self.window).replyController=self.replyController;
        __weak FishTaskManagerController *weak=self;
        self.replyController.onClose=^{[weak closeReply];};
        self.replyController.onLayoutChange=^{
            FishTaskManagerController *self=weak;if(!self||self.disposed||!self.replySession)return;
            [self layoutContent];LayoutAnchoredTaskManager();
            FishManagerRow *row=self.rows[self.replySession];if(row&&!row.hidden)
                [self.document scrollRectToVisible:NSInsetRect([self.document convertRect:row.bounds fromView:row],0,-8)];
        };
        self.replyController.onAccepted=^{
            FishTaskManagerController *self=weak;if(!self||!self.replySession)return;
            FishManagerRow *row=(self.replySession?self.rows[self.replySession]:nil);row.replyReceipt=@"已发送";[self closeReply];
            __weak FishManagerRow *receiptRow=row;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{
                FishTaskManagerController *self=weak;FishManagerRow *row=receiptRow;
                if(!self||self.disposed||![row.replyReceipt isEqual:@"已发送"])return;
                row.replyReceipt=nil;[self layoutContent];
            });
        };
    }
    if(![self.replyController selectThread:row.sourceChatID?:row.chatID host:row.hostID?:@"local" title:row.titleLabel.stringValue]){
        // A hidden in-flight draft still owns its target; reveal it instead of rerouting.
        for(NSDictionary *task in self.lastTasks)if([task[@"source_chat_id"] isEqual:self.replyController.thread]&&[TaskHostID(task) isEqual:self.replyController.host]){
            NSString *pendingSession=task[@"session_id"];[self showTask:pendingSession];self.replySession=pendingSession;[self layoutContent];LayoutAnchoredTaskManager();[self revealReply];return;
        }
        NSBeep();return;
    }
    BOOL opening=![self.replySession isEqual:row.sessionID];
    self.replySession=row.sessionID;row.replyReceipt=nil;
    [self layoutContent];LayoutAnchoredTaskManager();[self revealReply];
    // Fade only the input content after final geometry, never a clipped glass canvas.
    if(opening&&!FISH_MANAGER_REDUCE_MOTION()){
        self.replyController.view.alphaValue=0;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context){context.duration=.16;self.replyController.view.animator.alphaValue=1;} completionHandler:nil];
    }
}
- (void)revealReply {
    FishManagerRow *row=(self.replySession?self.rows[self.replySession]:nil);if(!row||row.hidden)return;
    [self.document scrollRectToVisible:NSInsetRect([self.document convertRect:row.bounds fromView:row],0,-8)];
    ((FishManagerPanel *)self.window).editingReply=YES;
    // Browsing stays nonactivating. Explicit text entry activates the app first,
    // so a later activation cannot restore Unity's main window over this editor.
    if(!NSApp.active)[NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];[self.window makeFirstResponder:self.replyController.editor];
}
- (void)closeReply {
    [self.window makeFirstResponder:nil];((FishManagerPanel *)self.window).editingReply=NO;[self.window resignKeyWindow];
    self.replySession=nil;[self.replyController.view removeFromSuperview];
    [self layoutContent];LayoutAnchoredTaskManager();
}
- (void)refreshWorkingAnimations {
    for(FishManagerRow *row in self.rows.allValues)row.stateImage.spinning=self.presented&&!row.hidden&&[row.displayState isEqualToString:@"working"];
    for(FishProjectHeaderButton *heading in self.headings)[heading.summary refreshMotion:self.presented];
}
- (void)accessibilityOptionsChanged:(NSNotification *)note { [self refreshWorkingAnimations]; }
- (void)reconcileHover {
    for(FishManagerRow *row in self.rows.allValues) {
        if(self.presented&&!self.disposed)[row reconcileHover];
        else {
            [row showHover:NO];
            [(FishTaskActionButton *)row.dismissButton updatePointerInside:NO];
            [(FishTaskActionButton *)row.hideSessionButton updatePointerInside:NO];
        }
    }
}
- (void)hoverGeometryChanged:(NSNotification *)note { [self reconcileHover]; }
- (void)refresh {
    if(self.disposed)return;
    // A heartbeat must repair a missed exit even when task data is unchanged.
    [self reconcileHover];
    NSString *path=FISH_MANAGER_CATALOG_PATH();
    NSDictionary *attributes=path?[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil]:nil;
    NSArray *stamp=attributes?@[attributes[NSFileModificationDate],attributes[NSFileSize]]:nil;
    if(stamp&&![self.catalogStamp isEqual:stamp]&&[attributes[NSFileSize] unsignedLongLongValue]<=16*1024*1024) {
        NSData *data=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
        id payload=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
        if([payload isKindOfClass:NSDictionary.class]&&[payload[@"chats"] isKindOfClass:NSArray.class]) {
            NSMutableArray *safe=[NSMutableArray new];NSMutableSet *seen=[NSMutableSet new];
            for(id entry in payload[@"chats"]) {
                if(![entry isKindOfClass:NSDictionary.class])continue;
                NSString *sid=entry[@"session_id"],*source=entry[@"source_chat_id"];
                if(![sid isKindOfClass:NSString.class]||![[NSUUID alloc]initWithUUIDString:sid]||[seen containsObject:sid])continue;
                if(![source isKindOfClass:NSString.class]||![[NSUUID alloc]initWithUUIDString:source])continue;
                NSMutableDictionary *item=[@{@"session_id":sid,@"source_chat_id":source,@"state":@"idle",@"summary":@"暂无消息"}mutableCopy];
                for(NSString *key in @[@"title",@"host_id",@"host_name",@"project_id",@"project_name",@"summary",@"message",@"message_at",@"display_state",@"display_turn_id"]) {
                    NSString *value=entry[key];NSUInteger limit=[@[@"message",@"summary"]containsObject:key]?600:256;
                    if([value isKindOfClass:NSString.class]&&value.length)item[key]=value.length>limit?[value substringWithRange:[value rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,limit)]]:value;
                }
                [safe addObject:item];[seen addObject:sid];
            }
            self.catalog=safe;self.catalogStamp=stamp;
        }
    }
    NSMutableDictionary *current=[NSMutableDictionary new];
    NSMutableSet *ordered=[NSMutableSet setWithArray:self.sessionOrder];
    for(NSDictionary *chat in self.catalog) {
        NSString *sid=chat[@"session_id"];current[sid]=[chat mutableCopy];
        if(![ordered containsObject:sid]){[self.sessionOrder addObject:sid];[ordered addObject:sid];}
    }
    // Notifications provide live state, never membership or ordering. Before
    // the first directory snapshot only, fall back to the existing source.
    for(NSDictionary *task in taskSnapshot) {
        NSString *sid=task[@"session_id"];NSMutableDictionary *item=current[sid];
        if(self.catalog&&!item)continue; // Archived/internal chats stay excluded.
        if(!item)current[sid]=item=[task mutableCopy];
        else for(NSString *key in task)if(![task[key] isKindOfClass:NSString.class]||[task[key] length])item[key]=task[key];
        if(![ordered containsObject:sid]){[self.sessionOrder addObject:sid];[ordered addObject:sid];}
    }
    NSMutableArray *items=[NSMutableArray new];
    for(NSString *sid in [self.sessionOrder copy])if(current[sid])[items addObject:current[sid]];else [self.sessionOrder removeObject:sid];
    NSArray *hosts=taskHosts ?: @[@{@"host_id":@"local",@"host_name":@"本机",@"status":@"connected"}];
    if([self.displayedHosts isEqualToArray:hosts]&&[self.lastTasks isEqualToArray:items])return;
    self.displayedHosts=hosts;self.lastTasks=items;
    BOOL found=NO;for(NSDictionary *host in hosts)if([host[@"host_id"] isEqualToString:self.selectedHost])found=YES;
    if(!found)self.selectedHost=@"local";
    self.tabs.segmentCount=hosts.count;
    for(NSUInteger i=0;i<hosts.count;i++) {
        NSString *name=hosts[i][@"host_name"],*symbol=[hosts[i][@"host_id"]isEqual:@"local"]?@"house":@"globe";
        NSImage *image=[[[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:name]
            imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium]]copy];
        image.template=YES;
        image.accessibilityDescription=name;
        [self.tabs setImage:image forSegment:i];[self.tabs setImageScaling:NSImageScaleProportionallyDown forSegment:i];
        [self.tabs setToolTip:name forSegment:i];
    }
    [self layoutContent];
    [self revealSelectedHost];
}
- (void)layoutHostTools {
    CGFloat maximum=petWindow?MAX(256,2*floor(NSWidth(petWindow.contentView.bounds)/2)):312;
    CGFloat selectedMaximum=MAX(68,MIN(156,maximum-120-84-8)),width=8;
    for(NSUInteger i=0;i<self.displayedHosts.count;i++) {
        NSDictionary *host=self.displayedHosts[i];BOOL selected=[host[@"host_id"]isEqual:self.selectedHost];
        NSString *label=selected?ManagerHostTabLabel(host[@"host_name"],MAX(16,selectedMaximum-40),self.tabs.font):@"";
        [self.tabs setLabel:label forSegment:i];
        CGFloat itemWidth=selected?MIN(selectedMaximum,MAX(68,ceil([label sizeWithAttributes:@{NSFontAttributeName:self.tabs.font}].width)+40)):32;
        [self.tabs setWidth:itemWidth forSegment:i];if(selected)self.tabs.selectedSegment=i;
        width+=itemWidth+4;
    }
    overlay.remoteHostWidth=width;
    self.hostDocument.frame=NSMakeRect(0,0,width,32);self.tabs.frame=NSMakeRect(0,2,width,28);
    self.hostScroll.hidden=!RemoteViewerSelected();
}
- (void)revealSelectedHost {
    NSInteger selected=self.tabs.selectedSegment;if(selected<0||selected>=self.tabs.segmentCount)return;
    CGFloat x=0;for(NSInteger i=0;i<selected;i++)x+=[self.tabs widthForSegment:i]+4;
    [self.hostDocument scrollRectToVisible:NSMakeRect(x,0,[self.tabs widthForSegment:selected]+8,32)];
}
- (void)layoutContent {
    if(self.disposed)return;
    self.surface.frame=NSInsetRect(self.window.contentView.bounds,12,12);self.body.frame=self.surface.bounds;
    CGFloat scale=self.window.backingScaleFactor?:1,rim=1/scale;
    CGPathRef boundary=CGPathCreateWithRoundedRect(NSInsetRect(self.surface.frame,-rim,-rim),24+rim,24+rim,NULL);
    [CATransaction begin];[CATransaction setDisableActions:YES];
    self.surfaceBoundary.frame=self.window.contentView.bounds;self.surfaceBoundary.contentsScale=scale;self.surfaceBoundary.path=boundary;
    [CATransaction commit];CGPathRelease(boundary);
    NSRect bounds=self.body.bounds;CGFloat width=NSWidth(bounds),height=NSHeight(bounds);
    [self layoutHostTools];
    self.scroll.frame=NSMakeRect(8,8,width-16,MAX(1,height-16));
    CGFloat bodyWidth=NSWidth(self.scroll.contentView.bounds),offset=NSMinY(self.scroll.contentView.bounds),y=8;
    [self.headings removeAllObjects];
    NSMutableSet *keep=[NSMutableSet new],*keepHeadings=[NSMutableSet new];NSArray *items=TasksForHost(self.lastTasks,self.selectedHost);
    for(NSArray *group in ProjectsForTasks(items)) {
        NSString *projectKey=ProjectCollapseKey(self.selectedHost,TaskProjectID(group.firstObject));
        BOOL collapsed=[self.collapsedProjects containsObject:projectKey];[keepHeadings addObject:projectKey];
        FishProjectHeaderButton *heading=self.projectButtons[projectKey];
        if(!heading) {
            heading=[[FishProjectHeaderButton alloc]initWithFrame:NSZeroRect];heading.target=self;heading.action=@selector(toggleProject:);heading.identifier=projectKey;
            heading.bordered=NO;heading.alignment=NSTextAlignmentLeft;heading.imagePosition=NSImageLeft;
            heading.font=[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];heading.contentTintColor=NSColor.secondaryLabelColor;
            heading.cell.lineBreakMode=NSLineBreakByTruncatingTail;
            self.projectButtons[projectKey]=heading;[self.document addSubview:heading];
        }
        heading.title=TaskProjectName(group.firstObject);heading.frame=NSMakeRect(12,y,MAX(1,bodyWidth-24),22);
        BOOL unassigned=[TaskProjectID(group.firstObject) isEqualToString:@"unassigned"];
        heading.image=ProjectHeaderImage(collapsed,!unassigned);
        NSString *action=unassigned?(collapsed?@"展开分组：":@"折叠分组："):(collapsed?@"展开项目：":@"折叠项目：");
        heading.accessibilityLabel=[action stringByAppendingString:heading.title];
        heading.accessibilityValue=collapsed?@"已折叠":@"已展开";
        [self.headings addObject:heading];y+=22;
        FishManagerGroup *surface=self.projectGroups[projectKey];
        if(!surface){surface=[[FishManagerGroup alloc]initWithFrame:NSZeroRect];self.projectGroups[projectKey]=surface;[self.document addSubview:surface];}
        CGFloat replyHeight=self.replySession?([self.replyController.view heightForWidth:MAX(1,bodyWidth-48)]+8):44;
        CGFloat groupHeight=0;for(NSDictionary *task in group)groupHeight+=([self.replySession isEqual:task[@"session_id"]]&&!collapsed?replyHeight:44);
        surface.frame=NSMakeRect(12,y,MAX(1,bodyWidth-24),groupHeight);
        surface.hidden=collapsed;surface.accessibilityHidden=collapsed;
        surface.accessibilityLabel=[TaskProjectName(group.firstObject) stringByAppendingString:@"的聊天"];
        CGFloat rowY=0;NSMutableDictionary *statusCounts=[NSMutableDictionary new];
        for(NSDictionary *task in group) {
            NSString *key=task[@"session_id"];[keep addObject:key];FishManagerRow *row=self.rows[key];
            if(!row){row=[[FishManagerRow alloc]initWithFrame:NSZeroRect];self.rows[key]=row;__weak FishTaskManagerController *weak=self;row.replyAction=^(FishManagerRow *target){[weak openReplyForRow:target];};}
            if(row.superview!=surface){[row showHover:NO];[surface addSubview:row];}
            row.hidden=collapsed;row.accessibilityHidden=collapsed;row.button.accessibilityHidden=collapsed;
            BOOL editing=[self.replySession isEqual:key]&&!collapsed;
            row.replyView=editing?self.replyController.view:nil;
            if(editing&&row.replyView.superview!=row)[row addSubview:row.replyView];
            CGFloat rowHeight=editing?replyHeight:44;
            row.frame=NSMakeRect(0,rowY,NSWidth(surface.bounds),rowHeight);rowY+=rowHeight;
            [row updateTask:task];statusCounts[row.displayState]=@([statusCounts[row.displayState]unsignedIntegerValue]+1);
            if(collapsed){[row showHover:NO];continue;}
            row.separator.hidden=task==group.lastObject;
            row.layer.borderWidth=[self.selectedTask isEqualToString:key]?1:0;row.layer.borderColor=NSColor.controlAccentColor.CGColor;
            row.clipsToBounds=NO;row.layer.masksToBounds=NO;
            row.needsLayout=YES;[row layoutSubtreeIfNeeded];
        }
        [heading updateSummary:statusCounts collapsed:collapsed];[heading layoutSubtreeIfNeeded];
        if(!collapsed)y+=rowY;
        y+=12;
    }
    if(self.replySession&&![keep containsObject:self.replySession]){
        self.replySession=nil;[self.window makeFirstResponder:nil];((FishManagerPanel *)self.window).editingReply=NO;[self.window resignKeyWindow];[self.replyController.view removeFromSuperview];
    }
    for(NSString *key in [self.projectButtons.allKeys copy])if(![keepHeadings containsObject:key]){[self.projectButtons[key].summary refreshMotion:NO];[self.projectButtons[key] removeFromSuperview];[self.projectButtons removeObjectForKey:key];}
    for(NSString *key in [self.rows.allKeys copy])if(![keep containsObject:key]){self.rows[key].stateImage.spinning=NO;[self.rows[key] removeFromSuperview];[self.rows removeObjectForKey:key];}
    for(NSString *key in [self.projectGroups.allKeys copy])if(![keepHeadings containsObject:key]){[self.projectGroups[key] removeFromSuperview];[self.projectGroups removeObjectForKey:key];}
    [self refreshWorkingAnimations];
    self.emptyLabel.hidden=items.count>0;
    NSString *status=@"unknown";for(NSDictionary *host in self.displayedHosts)if([host[@"host_id"] isEqualToString:self.selectedHost])status=host[@"status"];
    self.emptyLabel.stringValue=[status isEqualToString:@"unsupported"]?@"远程会话数据格式暂不兼容":([status isEqualToString:@"loaded_only"]?@"请先在 Codex 中打开远程聊天":([@[@"error",@"disconnected"] containsObject:status]?@"远程环境未连接":([status isEqualToString:@"connecting"]?@"正在连接远程环境…":@"这个环境暂无聊天")));
    self.emptyLabel.frame=NSMakeRect(24,50,MAX(1,bodyWidth-48),24);
    self.contentHeight=y;
    self.document.frame=NSMakeRect(0,0,bodyWidth,MAX(y,NSHeight(self.scroll.contentView.bounds)));
    [self.scroll.contentView scrollToPoint:NSMakePoint(0,MIN(offset,MAX(0,NSHeight(self.document.bounds)-NSHeight(self.scroll.contentView.bounds))))];
    [self.scroll reflectScrolledClipView:self.scroll.contentView];
    [self reconcileHover];
}
- (void)saveCollapsedProjects {
    if(self.collapsedProjects.count)[AppearancePreferences() setObject:[self.collapsedProjects.allObjects sortedArrayUsingSelector:@selector(compare:)] forKey:@"remoteCollapsedProjects"];
    else [AppearancePreferences() removeObjectForKey:@"remoteCollapsedProjects"];
}
- (void)toggleProject:(NSButton *)sender {
    NSString *key=sender.identifier;if(!key||self.projectButtons[key]!=sender)return;
    if([self.collapsedProjects containsObject:key])[self.collapsedProjects removeObject:key];else {
        [self.collapsedProjects addObject:key];
        FishManagerRow *row=(self.replySession?self.rows[self.replySession]:nil);
        if(row&&row.superview==self.projectGroups[key])[self closeReply];
    }
    [self saveCollapsedProjects];[self layoutContent];LayoutAnchoredTaskManager();UpdateTaskAccessibility();
}
- (void)selectHost:(NSSegmentedControl *)sender {
    NSInteger index=sender.selectedSegment;if(index<0||index>=self.displayedHosts.count)return;
    NSString *host=self.displayedHosts[index][@"host_id"];
    if([host isEqualToString:self.selectedHost]){if(!self.presented){self.presented=YES;LayoutStatus();}[self revealSelectedHost];return;}
    [self closeReply];
    self.scrollOffsets[self.selectedHost]=@(NSMinY(self.scroll.contentView.bounds));self.selectedHost=host;self.selectedTask=nil;self.presented=YES;[self layoutContent];LayoutStatus();[self revealSelectedHost];
    CGFloat maximum=MAX(0,NSHeight(self.document.bounds)-NSHeight(self.scroll.contentView.bounds));
    [self.scroll.contentView scrollToPoint:NSMakePoint(0,MIN(maximum,[self.scrollOffsets[host] doubleValue]))];[self.scroll reflectScrolledClipView:self.scroll.contentView];
}
- (void)showTask:(NSString *)sessionID {
    [self refresh];NSDictionary *task=nil;for(NSDictionary *item in self.lastTasks)if([item[@"session_id"] isEqualToString:sessionID]){task=item;break;}
    if(task) {
        // Only explicit cooker/chat navigation reveals a collapsed project.
        NSString *key=ProjectCollapseKey(TaskHostID(task),TaskProjectID(task));
        if([self.collapsedProjects containsObject:key]){[self.collapsedProjects removeObject:key];[self saveCollapsedProjects];}
        if(![self.selectedHost isEqual:TaskHostID(task)])[self closeReply];
        self.scrollOffsets[self.selectedHost]=@(NSMinY(self.scroll.contentView.bounds));self.selectedHost=TaskHostID(task);self.selectedTask=sessionID;
        self.lastTasks=nil;[self refresh];
    }
    self.presented=YES;LayoutAnchoredTaskManager();RefreshActiveAppearance();UpdateTaskAccessibility();
    if(task){FishManagerRow *row=self.rows[sessionID];[self.document scrollRectToVisible:NSInsetRect([self.document convertRect:row.bounds fromView:row],0,-12)];}
}
- (void)windowDidResize:(NSNotification *)note { [self layoutContent]; }
- (void)windowDidMove:(NSNotification *)note { [self reconcileHover]; }
- (void)windowDidResignKey:(NSNotification *)note { [self reconcileHover]; }
- (void)dispose { self.disposed=YES;self.presented=NO;[self.hostScroll removeFromSuperview];if(overlay.remoteHostScroll==self.hostScroll){overlay.remoteHostScroll=nil;overlay.remoteHostWidth=0;}[self.replyController dispose];[NSNotificationCenter.defaultCenter removeObserver:self];[NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];self.window.delegate=nil;[self.window close];self.window=nil;[self.rows removeAllObjects];[self.projectButtons removeAllObjects];[self.projectGroups removeAllObjects];[self.headings removeAllObjects]; }
@end

static FishTaskManagerController *taskManagerController;
static void RefreshTaskManager(void) { [taskManagerController refresh]; }
static void OpenTaskManager(NSString *sessionID) {
    if(!taskManagerController)taskManagerController=[FishTaskManagerController new];
    [taskManagerController showTask:sessionID];
    LayoutStatus();[taskManagerController revealSelectedHost];
}
static void CloseTaskManager(void) { taskManagerController.presented=NO;AnimateDockPanel(taskManagerController.window,NO,YES);UpdateTaskAccessibility(); }
static void ToggleTaskManager(void) { if(taskManagerController.presented)CloseTaskManager();else OpenTaskManager(nil); }
static void RefreshTaskManagerFromDock(void) { taskManagerController.lastTasks=nil;[taskManagerController refresh];LayoutStatus();[taskManagerController revealSelectedHost]; }
static void LayoutAnchoredTaskManager(void) {
    NSPanel *panel=taskManagerController.window;if(!taskManagerController.presented)return;
    [taskManagerController refresh];
    if(!RemoteViewerSelected()||!wantsVisible||!petWindow.visible||!statusPanel.visible){CloseTaskManager();return;}
    NSRect screen=CurrentStatusScreen().visibleFrame,dock=PaintedStatusRect(statusPanel.frame);
    CGFloat desiredHeight=MAX(180,MIN(520,taskManagerController.contentHeight+40));
    CGFloat width=MIN(444,NSWidth(screen)-16),height=MIN(desiredHeight,MAX(180,NSMaxY(screen)-NSMaxY(dock)-8));height=MIN(height,NSHeight(screen)-16);
    NSRect frame=NSMakeRect(NSMidX(dock)-width/2,NSMaxY(dock)-4,width,height);
    frame.origin.x=MIN(MAX(frame.origin.x,NSMinX(screen)+8),NSMaxX(screen)-8-width);
    frame.origin.y=MIN(MAX(frame.origin.y,NSMinY(screen)+8),NSMaxY(screen)-8-height);
    SetDockPanelFrame(panel,frame);[taskManagerController layoutContent];
    panel.level=petWindow.level;panel.collectionBehavior=statusPanel.collectionBehavior;
    if(!panel.visible||DockPanelIsClosing(panel))AnimateDockPanel(panel,YES,YES);
    if(panel.parentWindow!=petWindow)[petWindow addChildWindow:panel ordered:NSWindowAbove];
}
static void DisposeTaskManager(void) { StopDockPanelAnimation(taskManagerController.window,YES);[petWindow removeChildWindow:taskManagerController.window];[taskManagerController dispose];taskManagerController=nil; }
