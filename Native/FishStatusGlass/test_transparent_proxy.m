// A mocked transport exercises the real client sequencing without opening a
// real companion, Keychain prompt, system extension, or Codex process.
#import <Cocoa/Cocoa.h>
#import "FishTransparentProxy.m"
static void Require(BOOL value,NSString *message){if(!value){NSLog(@"FAIL: %@",message);exit(1);}}
static void Wait(FishTransparentProxyClient *client){NSDate *end=[NSDate dateWithTimeIntervalSinceNow:4];while(client.busy&&end.timeIntervalSinceNow>0)[NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];Require(!client.busy,@"Client completes on main queue");}
@interface FixtureTransparentClient : FishTransparentProxyClient
@property(nonatomic,strong) NSMutableArray *commands;
@property(nonatomic,copy) NSString *failAt;
@property(nonatomic,copy) NSArray *expectedPaths;
@property(nonatomic,copy) NSDictionary *freshStatus;
@end
@implementation FixtureTransparentClient
- (instancetype)init{if(!(self=[super init]))return nil;self.commands=[NSMutableArray new];return self;}
- (BOOL)ensureHelper:(NSError **)error{return YES;}
- (NSDictionary *)request:(NSString *)command values:(NSDictionary *)values error:(NSError **)error {
    [self.commands addObject:command];
    if([self.failAt isEqual:command])return @{@"ok":@NO,@"error":@"fixture-failure"};
    if([command isEqual:@"status"]&&self.freshStatus)return @{@"ok":@YES,@"status":self.freshStatus};
    if([command isEqual:@"configure"]) {
        Require([values[@"proxyURL"]isEqual:@"socks5://127.0.0.1:7897"],@"Only the explicit endpoint is sent");
        if(self.expectedPaths)Require([values[@"applicationPaths"]isEqual:self.expectedPaths]&&!values[@"codexPath"],@"Multiple selected apps use an unambiguous exact-path list");
        else Require([values[@"codexPath"]isEqual:@"/Fixture/Codex.app"],@"Legacy Codex callers remain compatible");
    }
    return @{@"ok":@YES,@"status":@{@"phase":[command isEqual:@"start"]?@"running":@"stopped",@"message":@"fixture"}};
}
@end
int main(void){@autoreleasepool{
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    FixtureTransparentClient *client=[FixtureTransparentClient new];
    [client enableWithProxy:@"socks5://127.0.0.1:7897" codexPath:@"/Fixture/Codex.app"];Wait(client);
    Require([client.commands isEqual:@[@"pair",@"configure",@"start"]]&&[client.status[@"phase"]isEqual:@"running"]&&!client.lastError,@"Enable pairs, configures, and starts in order without launching Codex");
    [client.commands removeAllObjects];client.expectedPaths=@[@"/Fixture/Codex.app",@"/Fixture/Antigravity.app",@"/Fixture/Claude.app"];
    [client enableWithProxy:@"socks5://127.0.0.1:7897" applicationPaths:client.expectedPaths];Wait(client);
    Require([client.commands isEqual:@[@"pair",@"configure",@"start"]],@"Multi-app enable retains the same authorization/configure/start ordering");client.expectedPaths=nil;
    [client.commands removeAllObjects];[client disable];Wait(client);
    Require([client.commands isEqual:@[@"pair",@"stop"]]&&[client.status[@"phase"]isEqual:@"stopped"],@"Stop works with an on-demand companion");
    [client.commands removeAllObjects];[client refresh];Wait(client);
    Require([client.commands isEqual:@[@"status"]],@"Passive status cannot trigger pairing or start");
    client.failAt=@"status";[client.commands removeAllObjects];[client refresh];Wait(client);
    Require([client.commands isEqual:@[@"status"]]&&client.lastError.length,@"A rejected status read reports failure instead of presenting stale status as confirmed");client.failAt=nil;
    [client.commands removeAllObjects];[client authorizeAndRefresh];Wait(client);
    Require([client.commands isEqual:@[@"pair",@"status"]]&&!client.lastError,@"Explicit read authorization pairs and reads without configure, start or stop");
    client.failAt=@"pair";[client.commands removeAllObjects];[client authorizeAndRefresh];Wait(client);
    Require([client.commands isEqual:@[@"pair"]]&&client.lastError.length,@"Denied read authorization never queries protected status or changes networking");client.failAt=nil;
    for(NSString *failure in @[@"pair",@"configure"]) {
        [client.commands removeAllObjects];client.failAt=failure;
        [client enableWithProxy:@"socks5://127.0.0.1:7897" codexPath:@"/Fixture/Codex.app"];Wait(client);
        Require(![client.commands containsObject:@"start"]&&client.lastError.length,@"Denied pairing/invalid config prevents start");
    }
    client.failAt=nil;client.expectedPaths=@[@"/Fixture/Codex.app",@"/Fixture/Antigravity.app",@"/Fixture/Claude.app"];
    client.freshStatus=@{@"phase":@"running",@"proxyURL":@"socks5://127.0.0.1:8888",@"applicationPaths":@[@"/Fixture/Codex.app"]};
    [client.commands removeAllObjects];[client applyWithProxy:@"socks5://127.0.0.1:7897" applicationPaths:client.expectedPaths];Wait(client);
    Require([client.commands isEqual:@[@"pair",@"status",@"stop",@"configure",@"start"]],@"One explicit apply safely stops an old active configuration before replacing it");
    client.freshStatus=@{@"phase":@"running",@"proxyURL":@"socks5://127.0.0.1:7897",@"applicationPaths":client.expectedPaths};
    [client.commands removeAllObjects];[client applyWithProxy:@"socks5://127.0.0.1:7897" applicationPaths:client.expectedPaths];Wait(client);
    Require([client.commands isEqual:@[@"pair",@"status"]],@"Reapplying the same active scope does not interrupt its connections");
    [client.commands removeAllObjects];[client applyWithProxy:@"" applicationPaths:@[]];Wait(client);Require([client.commands isEqual:@[@"pair",@"status",@"stop"]],@"All switches off only stops; it never sends an invalid empty configure");
    client.freshStatus=@{@"phase":@"running"};client.failAt=@"stop";[client.commands removeAllObjects];[client applyWithProxy:@"socks5://127.0.0.1:7897" applicationPaths:client.expectedPaths];Wait(client);Require(![client.commands containsObject:@"configure"]&&client.lastError.length,@"A rejected stop prevents configuration replacement");
    client.failAt=nil;[client dispose];[client.commands removeAllObjects];[client refresh];Require(!client.commands.count,@"Disposed UI cannot send new commands");
    NSLog(@"PASS: transparent proxy client sequencing and failure isolation");return 0;
}}
