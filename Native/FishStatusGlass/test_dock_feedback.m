// Regression for313: only the upper interfaces animate, not toolbar controls.
#import <Cocoa/Cocoa.h>
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.dock-feedback313"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
@interface DockFeedbackTarget : NSObject
@property(nonatomic) NSUInteger clicks;
- (void)clicked:(id)sender;
@end
@implementation DockFeedbackTarget
- (void)clicked:(id)sender { self.clicks++; }
@end
int main(void) {@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    notificationPreferences=[[NSUserDefaults alloc]initWithSuiteName:@"local.desktop.cofish.fixture.dock-feedback313.notifications"];permanentlyHiddenSessions=[NSMutableSet new];
    NSWindow *pet=[[NSWindow alloc]initWithContentRect:NSMakeRect(600,400,312,416) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];pet.title=@"CoFish";[pet orderFront:nil];FishGlassStatusUpdate("休息中","idle");
    FishStatusDragButton *button=(FishStatusDragButton *)overlay.drawerButton;DockFeedbackTarget *target=[DockFeedbackTarget new];button.target=target;button.action=@selector(clicked:);
    NSRect frame=button.frame,lens=overlay.glass.frame;NSPoint point=[statusPanel convertPointToScreen:[button convertPoint:NSMakePoint(NSMidX(button.bounds),NSMidY(button.bounds)) toView:nil]];
    [button mouseDown:StatusMouse(NSEventTypeLeftMouseDown,point)];
    Require(button.pressed&&target.clicks==0&&(!button.layer||CATransform3DIsIdentity(button.layer.transform)),@"Press keeps the default button treatment without custom displacement");
    [button mouseUp:StatusMouse(NSEventTypeLeftMouseUp,point)];
    Require(target.clicks==1&&NSEqualRects(button.frame,frame)&&NSEqualRects(overlay.glass.frame,lens),@"Release dispatches once while toolbar/lens geometry stays fixed");
    Require(![button.layer animationForKey:@"CoFishDockClickMotion"]&&![overlay.caption.layer animationForKey:@"CoFishDockClickMotion"],@"No custom button or text bounce remains");
    [button performClick:nil];Require(target.clicks==2,@"Accessibility activation still dispatches normally");
    [button mouseDown:StatusMouse(NSEventTypeLeftMouseDown,point)];NSPoint drag=NSMakePoint(point.x+30,point.y+12);[button mouseDragged:StatusMouse(NSEventTypeLeftMouseDragged,drag)];[button mouseUp:StatusMouse(NSEventTypeLeftMouseUp,drag)];Require(target.clicks==2,@"Dragging the Dock never triggers a click");
    FishGlassStatusDestroy();[pet orderOut:nil];NSLog(@"PASS: toolbar uses default highlight/no bounce; single click and accessibility actions; drag/no-click; fixed glass and hit geometry");
}}
