// Animate owned popup windows, never resize a native-glass canvas mid-motion.
@interface FishDockPanelTransition : NSObject
@property(nonatomic,strong) NSPanel *panel;
@property(nonatomic) NSRect target;
@property(nonatomic) CGFloat fromY,toY,fromAlpha,toAlpha;
@property(nonatomic) CFTimeInterval start;
@property(nonatomic) BOOL showing;
@end
@implementation FishDockPanelTransition @end
static NSMutableDictionary<NSValue *,FishDockPanelTransition *> *dockPanelTransitions;
static NSTimer *dockPanelTimer;
static NSValue *DockPanelKey(NSPanel *panel) {return [NSValue valueWithNonretainedObject:panel];}
static BOOL DockPanelsAnimating(void) {return dockPanelTransitions.count>0;}
static BOOL DockPanelIsClosing(NSPanel *panel) {FishDockPanelTransition *t=panel?dockPanelTransitions[DockPanelKey(panel)]:nil;return t&&!t.showing;}
static void StopDockPanelAnimation(NSPanel *panel,BOOL hide) {
    if(!panel)return;[dockPanelTransitions removeObjectForKey:DockPanelKey(panel)];
    if(hide)[panel orderOut:nil];panel.alphaValue=1;panel.ignoresMouseEvents=NO;
    if(!dockPanelTransitions.count){[dockPanelTimer invalidate];dockPanelTimer=nil;}
}
static void FinishDockPanelAnimation(NSPanel *panel) {
    FishDockPanelTransition *t=panel?dockPanelTransitions[DockPanelKey(panel)]:nil;if(!t)return;
    [panel setFrame:t.target display:NO];StopDockPanelAnimation(panel,!t.showing);
}
static void ApplyDockPanelTransition(FishDockPanelTransition *t,NSTimeInterval elapsed) {
    CGFloat p=MIN(1,MAX(0,elapsed/.20)),ease=1-pow(1-p,3);
    [t.panel setFrameOrigin:NSMakePoint(NSMinX(t.target),NSMinY(t.target)+t.fromY+(t.toY-t.fromY)*ease)];
    t.panel.alphaValue=t.fromAlpha+(t.toAlpha-t.fromAlpha)*ease;
}
static void AdvanceDockPanelTransition(NSPanel *panel,NSTimeInterval elapsed) {
    FishDockPanelTransition *t=panel?dockPanelTransitions[DockPanelKey(panel)]:nil;if(!t)return;
    ApplyDockPanelTransition(t,elapsed);
    if(elapsed>=.20){FinishDockPanelAnimation(panel);UpdateTaskAccessibility();}
}
static void ReapplyDockPanelAnimations(void) {
    for(FishDockPanelTransition *t in dockPanelTransitions.allValues)ApplyDockPanelTransition(t,CACurrentMediaTime()-t.start);
}
static void SetDockPanelFrame(NSPanel *panel,NSRect frame) {
    FishDockPanelTransition *t=panel?dockPanelTransitions[DockPanelKey(panel)]:nil;
    if(t&&!NSEqualSizes(t.target.size,frame.size)){FinishDockPanelAnimation(panel);t=nil;}
    if(t){t.target=frame;ApplyDockPanelTransition(t,CACurrentMediaTime()-t.start);}
    else if(!NSEqualRects(panel.frame,frame))[panel setFrame:frame display:NO];
}
static void AnimateDockPanel(NSPanel *panel,BOOL show,BOOL animated) {
    if(!panel)return;
    FishDockPanelTransition *previous=dockPanelTransitions[DockPanelKey(panel)];
    NSRect target=previous?previous.target:panel.frame;
    if(!show&&!panel.visible){StopDockPanelAnimation(panel,YES);return;}
    if(show&&panel.visible&&!previous&&panel.alphaValue==1)return;
    BOOL animate=animated&&wantsVisible&&statusPanel.visible&&!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if(!animate){StopDockPanelAnimation(panel,!show);[panel setFrame:target display:NO];if(show)[panel orderFront:nil];UpdateTaskAccessibility();return;}
    if(!dockPanelTransitions)dockPanelTransitions=[NSMutableDictionary new];
    FishDockPanelTransition *t=[FishDockPanelTransition new];t.panel=panel;t.target=target;t.showing=show;
    CGFloat slide=MIN(8,MAX(0,NSMinY(target)-NSMinY(CurrentStatusScreen().visibleFrame)-8));
    t.fromY=panel.visible?NSMinY(panel.frame)-NSMinY(target):-slide;t.toY=show?0:-slide;
    t.fromAlpha=panel.visible?panel.alphaValue:0;t.toAlpha=show?1:0;t.start=CACurrentMediaTime();
    dockPanelTransitions[DockPanelKey(panel)]=t;panel.ignoresMouseEvents=!show;
    ApplyDockPanelTransition(t,0);if(show)[panel orderFront:nil];
    if(!dockPanelTimer) {
        dockPanelTimer=[NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer) {
            for(FishDockPanelTransition *item in [dockPanelTransitions.allValues copy])AdvanceDockPanelTransition(item.panel,CACurrentMediaTime()-item.start);
        }];dockPanelTimer.tolerance=.002;[NSRunLoop.mainRunLoop addTimer:dockPanelTimer forMode:NSRunLoopCommonModes];
    }
    UpdateTaskAccessibility();
}
static void FinishAllDockPanelAnimations(void) {
    for(FishDockPanelTransition *t in [dockPanelTransitions.allValues copy])FinishDockPanelAnimation(t.panel);
}
static void CancelAllDockPanelAnimations(void) {
    for(FishDockPanelTransition *t in [dockPanelTransitions.allValues copy])StopDockPanelAnimation(t.panel,YES);
    [dockPanelTimer invalidate];dockPanelTimer=nil;dockPanelTransitions=nil;
}
