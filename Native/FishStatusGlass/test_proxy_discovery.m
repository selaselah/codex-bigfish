#import <Cocoa/Cocoa.h>
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
int main(int argc,const char **argv) {@autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    if(argc<3)return 2;NSString *mode=@(argv[1]);id result=nil;
    if([mode isEqual:@"discover"]) {NSMutableArray *ports=[NSMutableArray new];for(int i=2;i<argc;i++)[ports addObject:@(atof(argv[i]))];result=DiscoverLocalProxies(ports);}
    else {NSURL *url=TransparentLocalEndpoint(@(argv[2]),nil);result=[mode isEqual:@"probe"]?@(url&&ProbeLocalEndpoint(url)):(id)(url.absoluteString?:NSNull.null);}
    NSData *data=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingFragmentsAllowed error:nil];fwrite(data.bytes,1,data.length,stdout);fputc('\n',stdout);return 0;
}}
