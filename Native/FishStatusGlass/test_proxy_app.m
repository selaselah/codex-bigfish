// Harmless native application used only by the isolated proxy-launcher tests.
#import <Cocoa/Cocoa.h>
#import <signal.h>
#import <unistd.h>
int main(void) { @autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSMutableDictionary *observed=[NSMutableDictionary new];
    for(NSString *key in @[@"HTTP_PROXY",@"HTTPS_PROXY",@"ALL_PROXY",@"http_proxy",@"https_proxy",@"all_proxy",@"NO_PROXY",@"no_proxy"])observed[key]=NSProcessInfo.processInfo.environment[key]?:@"<unset>";
    NSString *root=NSBundle.mainBundle.bundlePath.stringByDeletingLastPathComponent;
    NSString *path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"observed-%d.json",getpid()]];
    [[NSJSONSerialization dataWithJSONObject:observed options:0 error:nil] writeToFile:path atomically:YES];
    pid_t owner=getppid();
    [NSTimer scheduledTimerWithTimeInterval:.5 repeats:YES block:^(NSTimer *timer){if(kill(owner,0)!=0)_exit(0);}];
    [NSApp run];return 0;
} }
