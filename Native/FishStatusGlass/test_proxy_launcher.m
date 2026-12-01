// All process control targets a freshly compiled local fixture, never Codex.
#define FISH_PROXY_APP_IDENTIFIER @"local.desktop.cofish.fixture.proxy-app"
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.proxy-ui"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
#import <netinet/in.h>
static BOOL ProxyWait(BOOL (^condition)(void),double seconds) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:seconds];while(end.timeIntervalSinceNow>0){if(condition())return YES;PumpFor(.02);}return condition();
}
static NSDictionary *ProxyObserved(NSString *root,pid_t pid) {return ProxyReadJSON([root stringByAppendingPathComponent:[NSString stringWithFormat:@"observed-%d.json",pid]]);}
static void ProxyCheckSystemSettings(void) {
    NSString *note=nil;NSError *error=nil;
    NSDictionary *manual=@{@"HTTPEnable":@1,@"HTTPProxy":@"127.0.0.1",@"HTTPPort":@7890,@"HTTPSEnable":@1,@"HTTPSProxy":@"localhost",@"HTTPSPort":@7891,@"SOCKSEnable":@1,@"SOCKSProxy":@"::1",@"SOCKSPort":@7892,@"ExceptionsList":@[@"example.test",@"*.local",@"169.254/16",@"<local>"],@"ExcludeSimpleHostnames":@1};
    NSDictionary *values=ProxyConfigurationFromSystem(manual,&note,&error);
    Require(!error&&[values[@"http_proxy"] isEqual:@"http://127.0.0.1:7890"]&&[values[@"https_proxy"] isEqual:@"http://localhost:7891"]&&[values[@"all_proxy"] isEqual:@"socks5://[::1]:7892"]&&[values[@"no_proxy"] isEqual:@"localhost,127.0.0.1,::1,example.test"]&&[note containsString:@"绕过规则"],@"System import preserves distinct HTTP/HTTPS and IPv6 SOCKS endpoints, localhost bypass and reports nonportable exception patterns");
    values=ProxyConfigurationFromSystem(@{@"SOCKSEnable":@1,@"SOCKSProxy":@"127.0.0.1",@"SOCKSPort":@1080},nil,&error);
    Require(values&&![values[@"http_proxy"] length]&&![values[@"https_proxy"] length]&&[values[@"all_proxy"] isEqual:@"socks5://127.0.0.1:1080"],@"SOCKS-only system settings leave unrelated protocol fields empty");
    for(NSDictionary *unsupported in @[@{},@{@"ProxyAutoConfigEnable":@1},@{@"ProxyAutoDiscoveryEnable":@1},@{@"HTTPEnable":@1,@"HTTPProxy":@"127.0.0.1",@"HTTPPort":@0},@{@"HTTPEnable":@1,@"HTTPProxy":@"127.0.0.1",@"HTTPPort":@65536},@{@"HTTPEnable":@1,@"HTTPProxy":@"host/attack",@"HTTPPort":@7890}]) {
        error=nil;Require(!ProxyConfigurationFromSystem(unsupported,nil,&error)&&error,@"PAC/WPAD, disabled settings and malformed endpoints are rejected without guessing an address");
    }
}
int main(int argc,const char **argv) { @autoreleasepool {
    Require(argc==3,@"Pass absolute fixture root and fixture app path");[NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSString *root=[NSString stringWithUTF8String:argv[1]],*app=[NSString stringWithUTF8String:argv[2]],*state=[root stringByAppendingPathComponent:@"State"];
    Require([root isAbsolutePath]&&[app hasPrefix:root],@"Fixture paths are absolute and remain in their test root");
    ProxyCheckSystemSettings();
    NSString *legacy=[root stringByAppendingPathComponent:@"LegacyState"];Require(ProxyWriteJSON(@{@"http_proxy":@"http://127.0.0.1:7890",@"all_proxy":@"socks5://127.0.0.1:7890"},[legacy stringByAppendingPathComponent:@"configuration.json"]),@"Create an isolated old profile without an HTTPS field");
    FishCodexProxyLauncher *migration=[[FishCodexProxyLauncher alloc]initWithDirectory:legacy];Require([migration.configuration[@"https_proxy"]isEqual:migration.configuration[@"http_proxy"]],@"An old shared HTTP(S) profile retains its former HTTPS value");migration.configuration[@"https_proxy"]=@"";Require([migration saveConfiguration:nil],@"Save an explicitly empty HTTPS field");[migration dispose];migration=[[FishCodexProxyLauncher alloc]initWithDirectory:legacy];Require([migration.configuration[@"https_proxy"]isEqual:@""],@"Reload never replaces an explicitly cleared HTTPS field with the HTTP address");[migration dispose];
    NSDictionary *parent=NSProcessInfo.processInfo.environment;
    int listener=socket(AF_INET,SOCK_STREAM,0);Require(listener>=0,@"Create isolated loopback port");struct sockaddr_in address={0};address.sin_family=AF_INET;address.sin_addr.s_addr=htonl(INADDR_LOOPBACK);address.sin_port=0;
    Require(bind(listener,(struct sockaddr *)&address,sizeof(address))==0&&listen(listener,32)==0,@"Listen on an OS-assigned local port");socklen_t length=sizeof(address);getsockname(listener,(struct sockaddr *)&address,&length);int port=ntohs(address.sin_port);
    FishCodexProxyLauncher *launcher=[[FishCodexProxyLauncher alloc]initWithDirectory:state];launcher.configuration[@"app_path"]=app;
    launcher.configuration[@"http_proxy"]=[NSString stringWithFormat:@"http://127.0.0.1:%d",port];launcher.configuration[@"https_proxy"]=launcher.configuration[@"http_proxy"];launcher.configuration[@"all_proxy"]=[NSString stringWithFormat:@"socks5://127.0.0.1:%d",port];launcher.configuration[@"no_proxy"]=@"example.test, localhost";
    NSError *error=nil;NSDictionary *expected=[launcher proxyEnvironment:&error];
    Require(expected.count==8&&!error&&[expected[@"HTTP_PROXY"]isEqual:expected[@"https_proxy"]]&&[expected[@"ALL_PROXY"] isEqual:expected[@"all_proxy"]]&&[expected[@"NO_PROXY"] isEqual:@"localhost,127.0.0.1,::1,example.test"],@"Eight process-scoped variables include lowercase variants and mandatory IPv4/IPv6 localhost bypass");
    Require([launcher executableURL:&error]&&[launcher saveConfiguration:&error],@"Resolve CFBundleExecutable and save private local proxy configuration");
    NSDictionary *normal=[launcher.configuration copy];launcher.configuration[@"http_proxy"]=@"";launcher.configuration[@"https_proxy"]=@"";
    NSDictionary *socksOnly=[launcher proxyEnvironment:&error];Require([socksOnly[@"HTTP_PROXY"] isEqual:@""]&&[socksOnly[@"HTTPS_PROXY"] isEqual:@""]&&[socksOnly[@"ALL_PROXY"] length],@"Explicit empty HTTP/HTTPS values clear inherited proxies while preserving SOCKS fallback");
    launcher.configuration[@"all_proxy"]=@"";error=nil;Require(![launcher proxyEnvironment:&error]&&error,@"A wholly empty proxy cannot be applied");launcher.configuration=[normal mutableCopy];error=nil;
    NSDictionary *permissions=[NSFileManager.defaultManager attributesOfItemAtPath:[state stringByAppendingPathComponent:@"configuration.json"] error:nil];Require([permissions[NSFilePosixPermissions]unsignedIntValue]==0600,@"Saved configuration is owner-only");
    NSString *validHTTP=launcher.configuration[@"http_proxy"];
    for(NSString *invalid in @[@"127.0.0.1:7890",@"http://127.0.0.1:0",@"http://127.0.0.1:65536",@"http://user:secret@127.0.0.1:7890",@"http://127.0.0.1:7890/api",@"http://127.0.0.1:7890?x=y",@"http://127.0.0.1:7890\nInjected=x"]) {
        launcher.configuration[@"http_proxy"]=invalid;error=nil;Require(![launcher proxyEnvironment:&error]&&error,@"Malformed URLs, credentials, paths and injected newlines are rejected before launch");
    }
    NSData *beforePortTest=[NSData dataWithContentsOfFile:[state stringByAppendingPathComponent:@"configuration.json"]];
    launcher.configuration[@"http_proxy"]=[NSString stringWithFormat:@"http://localhost:%d",port];
    __block BOOL done=NO,ok=NO;[launcher test:^(BOOL success){ok=success;done=YES;}];Require(ProxyWait(^BOOL{return done;},10)&&ok&&!launcher.isRunning,@"Explicit test checks only loopback TCP reachability and does not launch an app");
    Require([[NSData dataWithContentsOfFile:[state stringByAppendingPathComponent:@"configuration.json"]]isEqual:beforePortTest],@"A successful test of a changed unsaved address cannot overwrite the saved profile");launcher.configuration[@"http_proxy"]=validHTTP;
    done=NO;[launcher startAllowingRestart:NO completion:^(BOOL success){ok=success;done=YES;}];Require(ProxyWait(^BOOL{return done;},12)&&ok&&launcher.isManaged&&launcher.matchesCurrentConfiguration,@"Start launches only the selected fixture with a verifiable PID/executable/birth identity");
    pid_t first=[launcher.activeRecord[@"pid"]intValue];
    Require(ProxyWait(^BOOL{return ProxyObserved(root,first).count==8;},5)&&[ProxyObserved(root,first)isEqual:expected],@"The actual child application receives exactly the selected proxy environment");
    for(NSString *key in expected)Require([ProxyString(NSProcessInfo.processInfo.environment[key],@"<unset>")isEqual:ProxyString(parent[key],@"<unset>")],@"No parent-process proxy variables are changed");
    NSDictionary *identity=ProxyProcessIdentity(first);done=NO;[launcher startAllowingRestart:NO completion:^(BOOL success){ok=success;done=YES;}];Require(done&&!ok&&ProxyIdentityMatches(identity),@"An existing instance cannot be silently restarted without explicit permission");
    launcher.configuration[@"https_proxy"]=[NSString stringWithFormat:@"http://localhost:%d",port];expected=[launcher proxyEnvironment:nil];normal=[launcher.configuration copy];
    Require(![expected[@"HTTP_PROXY"]isEqual:expected[@"HTTPS_PROXY"]],@"The next actual fixture launch uses distinct HTTP and HTTPS addresses");
    done=NO;[launcher startAllowingRestart:YES completion:^(BOOL success){ok=success;done=YES;}];Require(ProxyWait(^BOOL{return done;},15)&&ok&&launcher.isManaged&&[launcher.activeRecord[@"pid"]intValue]!=first&&!ProxyIdentityMatches(identity),@"Explicit restart waits for the old identified process to exit before launching the replacement");
    pid_t second=[launcher.activeRecord[@"pid"]intValue];Require(ProxyWait(^BOOL{return ProxyObserved(root,second).count==8;},5)&&[ProxyObserved(root,second)isEqual:expected],@"The restarted fixture receives the same complete environment");
    NSDictionary *secondIdentity=ProxyProcessIdentity(second);close(listener);done=NO;
    [launcher startAllowingRestart:YES completion:^(BOOL success){ok=success;done=YES;}];Require(ProxyWait(^BOOL{return done;},10)&&!ok&&ProxyIdentityMatches(secondIdentity),@"An unreachable proxy is rejected before quitting an existing application");
    NSMutableDictionary *wrong=[launcher.activeRecord mutableCopy];wrong[@"start_usec"]=@([wrong[@"start_usec"]longLongValue]+1);Require(!ProxyIdentityMatches(wrong),@"A stale/reused PID record cannot establish process ownership");
    [launcher dispose];Require(ProxyIdentityMatches(secondIdentity),@"Disposing CoFish's launcher controller does not terminate launched Codex");
    FishCodexProxyLauncher *restored=[[FishCodexProxyLauncher alloc]initWithDirectory:state];Require(restored.isManaged&&restored.matchesCurrentConfiguration,@"A new launcher verifies the persisted process by executable and birth time");
    done=NO;[restored stop:^(BOOL success){ok=success;done=YES;}];Require(ProxyWait(^BOOL{return done;},12)&&ok&&!ProxyIdentityMatches(secondIdentity),@"Explicit stop terminates only the current verified fixture");[restored dispose];
    NSLog(@"PASS: process-only proxy environment and actual child receipt; safe app resolution/configuration/loopback bypass; private persistence; URL validation; TCP test; explicit restart; dead proxy preserves existing process; PID birth identity; controller disposal preserves child; restore/stop; no real Codex or system proxy changes");return 0;
} }
