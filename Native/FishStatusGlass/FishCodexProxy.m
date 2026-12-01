// Native adaptation of MrWynn/codex-proxy-launcher (MIT).
// Reference revision and license: Resources/CodexProxyLauncher-MIT.txt.
// Proxy variables belong only to the launched application, never to CoFish,
// launchd, shell profiles, or the user's global network configuration.
#import <libproc.h>
#import <netdb.h>
#import <poll.h>
#import <fcntl.h>
#import <signal.h>
#import <sys/socket.h>
#import <unistd.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CFNetwork/CFNetwork.h>
#ifndef FISH_PROXY_APP_IDENTIFIER
#define FISH_PROXY_APP_IDENTIFIER @"com.openai.codex"
#endif
static NSString *const FishProxyDisplayName=@"透明代理搭档";
static NSArray<NSString *> *ProxyApplicationNames(void) { return @[@"Codex",@"Antigravity",@"Claude"]; }
static NSArray<NSString *> *ProxyApplicationIDs(void) { return @[FISH_PROXY_APP_IDENTIFIER,@"com.google.antigravity",@"com.anthropic.claudefordesktop"]; }
static NSString *ProxyApplicationText(NSString *name,NSString *text) { return [text stringByReplacingOccurrencesOfString:@"Codex" withString:name]; }


static NSError *ProxyError(NSInteger code,NSString *message) {
    return [NSError errorWithDomain:@"CoFish.CodexProxy" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSString *ProxyString(id value,NSString *fallback) { return [value isKindOfClass:NSString.class]?value:fallback; }
static NSString *ProxyCanonicalPath(NSURL *url) { return url.URLByResolvingSymlinksInPath.URLByStandardizingPath.path; }
static NSDictionary *ProxyProcessIdentity(pid_t pid) {
    struct proc_bsdinfo info={0};char path[PROC_PIDPATHINFO_MAXSIZE]={0};
    if(pid<=0||proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,sizeof(info))!=sizeof(info)||proc_pidpath(pid,path,sizeof(path))<=0)return nil;
    return @{@"pid":@(pid),@"start_sec":@(info.pbi_start_tvsec),@"start_usec":@(info.pbi_start_tvusec),@"executable":ProxyCanonicalPath([NSURL fileURLWithPath:@(path)])};
}
static BOOL ProxyIdentityMatches(NSDictionary *record) {
    if(![record isKindOfClass:NSDictionary.class]||![record[@"pid"] isKindOfClass:NSNumber.class])return NO;
    NSDictionary *actual=ProxyProcessIdentity([record[@"pid"] intValue]);if(!actual)return NO;
    for(NSString *key in @[@"pid",@"start_sec",@"start_usec",@"executable"])if(![record[key] isEqual:actual[key]])return NO;
    return YES;
}
static BOOL ProxyWriteJSON(NSDictionary *value,NSString *path) {
    NSString *directory=path.stringByDeletingLastPathComponent;
    if(![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil])return NO;
    NSData *data=[NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingPrettyPrinted error:nil];
    if(![data writeToFile:path options:NSDataWritingAtomic error:nil])return NO;
    return [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:path error:nil];
}
static NSDictionary *ProxyReadJSON(NSString *path) {
    NSData *data=[NSData dataWithContentsOfFile:path];id value=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
    return [value isKindOfClass:NSDictionary.class]?value:@{};
}
static NSURL *ProxyEndpoint(NSString *text,BOOL all,NSError **error) {
    NSString *value=[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSURLComponents *parts=[NSURLComponents componentsWithString:value];
    NSArray *schemes=all?@[@"http",@"https",@"socks5",@"socks5h"]:@[@"http",@"https"];
    BOOL bad=!parts||![schemes containsObject:parts.scheme.lowercaseString]||!parts.host.length||parts.user.length||parts.password.length||parts.query.length||parts.fragment.length||([parts.path length]&&![parts.path isEqual:@"/"])||[value rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound;
    NSInteger port=parts.port?parts.port.integerValue:([parts.scheme.lowercaseString isEqual:@"https"]?443:80);
    if(bad||port<1||port>65535||([parts.scheme.lowercaseString hasPrefix:@"socks"]&&!parts.port)) {
        if(error)*error=ProxyError(1,all?@"请输入有效的 ALL_PROXY 地址，例如 socks5://127.0.0.1:7890；不支持带账号密码或路径的地址。":@"请输入有效的 HTTP 代理地址，例如 http://127.0.0.1:7890；不支持带账号密码或路径的地址。");return nil;
    }
    parts.scheme=parts.scheme.lowercaseString;parts.path=@"";return parts.URL;
}
// Read only the active manual system settings. A PAC/WPAD policy cannot be
// represented by one fixed process proxy, so never guess a fallback endpoint.
static NSDictionary *ProxyConfigurationFromSystem(NSDictionary *settings,NSString **note,NSError **error) {
    if([settings[(__bridge NSString *)kCFNetworkProxiesProxyAutoConfigEnable] boolValue]||[settings[(__bridge NSString *)kCFNetworkProxiesProxyAutoDiscoveryEnable] boolValue]) {
        if(error)*error=ProxyError(7,@"系统正在使用自动代理（PAC），无法转换成固定地址。请填写代理软件的本地 HTTP 或 SOCKS 端口。");return nil;
    }
    NSMutableDictionary *result=[@{@"http_proxy":@"",@"https_proxy":@"",@"all_proxy":@""} mutableCopy];
    NSArray *entries=@[@[@"http_proxy",(__bridge NSString *)kCFNetworkProxiesHTTPEnable,(__bridge NSString *)kCFNetworkProxiesHTTPProxy,(__bridge NSString *)kCFNetworkProxiesHTTPPort,@"http"],@[@"https_proxy",(__bridge NSString *)kCFNetworkProxiesHTTPSEnable,(__bridge NSString *)kCFNetworkProxiesHTTPSProxy,(__bridge NSString *)kCFNetworkProxiesHTTPSPort,@"http"],@[@"all_proxy",(__bridge NSString *)kCFNetworkProxiesSOCKSEnable,(__bridge NSString *)kCFNetworkProxiesSOCKSProxy,(__bridge NSString *)kCFNetworkProxiesSOCKSPort,@"socks5"]];
    for(NSArray *entry in entries)if([settings[entry[1]] boolValue]) {
        NSString *host=ProxyString(settings[entry[2]],@"");id port=settings[entry[3]];
        if(![port isKindOfClass:NSNumber.class]||[port doubleValue]!=[port integerValue]||[port integerValue]<1||[port integerValue]>65535||!host.length||[host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/@?# \t\r\n"]].location!=NSNotFound) {
            if(error)*error=ProxyError(7,@"系统代理地址或端口无效，当前输入未改动。");return nil;
        }
        if([host containsString:@":"]&&![host hasPrefix:@"["])host=[NSString stringWithFormat:@"[%@]",host];
        NSURL *url=ProxyEndpoint([NSString stringWithFormat:@"%@://%@:%@",entry[4],host,port],[entry[0] isEqual:@"all_proxy"],error);if(!url)return nil;result[entry[0]]=url.absoluteString;
    }
    if(![result[@"http_proxy"] length]&&![result[@"https_proxy"] length]&&![result[@"all_proxy"] length]) {if(error)*error=ProxyError(7,@"没有检测到已启用的系统 HTTP、HTTPS 或 SOCKS 代理。请先在代理软件中开启系统代理，或手动填写地址。");return nil;}
    NSMutableOrderedSet *bypass=[NSMutableOrderedSet orderedSetWithArray:@[@"localhost",@"127.0.0.1",@"::1"]];BOOL approximate=[settings[(__bridge NSString *)kCFNetworkProxiesExcludeSimpleHostnames] boolValue];
    id exceptions=settings[(__bridge NSString *)kCFNetworkProxiesExceptionsList];
    if([exceptions isKindOfClass:NSArray.class])for(id raw in exceptions) {
        NSString *host=ProxyString(raw,@"");
        // NO_PROXY implementations differ. Preserve literal hosts/addresses
        // only; do not silently translate system wildcard or short CIDR rules.
        if(!host.length||[host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"*?/,<> \t\r\n"]].location!=NSNotFound){approximate=YES;continue;}
        [bypass addObject:host];
    }
    result[@"no_proxy"]=[bypass.array componentsJoinedByString:@","];
    if(note)*note=approximate?@"已填入系统代理，尚未应用。部分系统绕过规则无法直接转换，请核对“绕过代理”。":@"已填入系统代理，尚未保存。";
    return result;
}
static BOOL ProxyPortReachable(NSURL *url) {
    NSString *host=url.host;if([host hasPrefix:@"["]&&[host hasSuffix:@"]"])host=[host substringWithRange:NSMakeRange(1,host.length-2)];
    NSString *port=(url.port?:@([url.scheme isEqual:@"https"]?443:80)).stringValue;
    struct addrinfo hints={0},*addresses=NULL;hints.ai_socktype=SOCK_STREAM;hints.ai_family=AF_UNSPEC;
    if(getaddrinfo(host.UTF8String,port.UTF8String,&hints,&addresses)!=0)return NO;
    BOOL result=NO;int attempts=0;
    for(struct addrinfo *address=addresses;address&&attempts++<4;address=address->ai_next) {
        int socketFD=socket(address->ai_family,address->ai_socktype,address->ai_protocol);if(socketFD<0)continue;
        int flags=fcntl(socketFD,F_GETFL,0);fcntl(socketFD,F_SETFL,flags|O_NONBLOCK);
        if(connect(socketFD,address->ai_addr,address->ai_addrlen)==0)result=YES;
        else if(errno==EINPROGRESS) {
            struct pollfd descriptor={.fd=socketFD,.events=POLLOUT};
            if(poll(&descriptor,1,1500)>0){int failure=0;socklen_t length=sizeof(failure);result=getsockopt(socketFD,SOL_SOCKET,SO_ERROR,&failure,&length)==0&&failure==0;}
        }
        close(socketFD);if(result)break;
    }
    freeaddrinfo(addresses);return result;
}

@interface FishCodexProxyLauncher : NSObject
@property(nonatomic,copy) NSString *directory,*lastError,*phase,*applicationIdentifier,*applicationName;
@property(nonatomic,strong) NSMutableDictionary *configuration;
@property(nonatomic,strong) NSDictionary *activeRecord;
@property(nonatomic,strong) NSTask *task;
@property(nonatomic,copy) void (^changed)(void);
@property(nonatomic) BOOL busy,disposed;
@property(nonatomic) NSUInteger generation;
- (instancetype)initWithDirectory:(NSString *)directory;
- (instancetype)initWithDirectory:(NSString *)directory identifier:(NSString *)identifier name:(NSString *)name;
- (NSURL *)applicationURL;
- (NSURL *)executableURL:(NSError **)error;
- (NSDictionary *)proxyEnvironment:(NSError **)error;
- (BOOL)saveConfiguration:(NSError **)error;
- (NSArray<NSRunningApplication *> *)runningApplications;
- (BOOL)isRunning;
- (BOOL)isManaged;
- (BOOL)matchesCurrentConfiguration;
- (void)test:(void (^)(BOOL))completion;
- (void)startAllowingRestart:(BOOL)restart completion:(void (^)(BOOL))completion;
- (void)stop:(void (^)(BOOL))completion;
- (void)dispose;
- (NSString *)logPath;
@end
@implementation FishCodexProxyLauncher
- (instancetype)initWithDirectory:(NSString *)directory {
    return [self initWithDirectory:directory identifier:FISH_PROXY_APP_IDENTIFIER name:@"Codex"];
}
- (instancetype)initWithDirectory:(NSString *)directory identifier:(NSString *)identifier name:(NSString *)name {
    if(!(self=[super init]))return nil;self.directory=directory;self.applicationIdentifier=identifier;self.applicationName=name;
    NSDictionary *saved=ProxyReadJSON([directory stringByAppendingPathComponent:@"configuration.json"]),*environment=[identifier isEqual:FISH_PROXY_APP_IDENTIFIER]?NSProcessInfo.processInfo.environment:@{};
    self.configuration=[@{@"app_path":ProxyString(saved[@"app_path"],ProxyString(environment[@"CODEX_APP"],@"")),@"http_proxy":ProxyString(saved[@"http_proxy"],ProxyString(environment[@"CODEX_HTTP_PROXY"],@"http://127.0.0.1:7890")),@"all_proxy":ProxyString(saved[@"all_proxy"],ProxyString(environment[@"CODEX_ALL_PROXY"],@"socks5://127.0.0.1:7890")),@"no_proxy":ProxyString(saved[@"no_proxy"],ProxyString(environment[@"CODEX_NO_PROXY"],@"localhost,127.0.0.1,::1"))} mutableCopy];
    // Old profiles shared one HTTP(S) field. Preserve that behavior until an
    // explicit new HTTPS value is saved, including an intentionally empty one.
    self.configuration[@"https_proxy"]=ProxyString(saved[@"https_proxy"],self.configuration[@"http_proxy"]);
    self.activeRecord=ProxyReadJSON([directory stringByAppendingPathComponent:@"process.json"]);return self;
}
- (NSURL *)applicationURL {
    NSString *path=ProxyString(self.configuration[@"app_path"],@"");
    if(path.length)return [NSURL fileURLWithPath:path.stringByExpandingTildeInPath isDirectory:YES];
    NSURL *found=[NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:self.applicationIdentifier];
    if(found)return found;
    for(NSString *candidate in @[@"/Applications/Codex.app",@"/Applications/ChatGPT.app",@"/Applications/Antigravity.app",@"/Applications/Claude.app"])if([[[NSBundle bundleWithPath:candidate] bundleIdentifier] isEqual:self.applicationIdentifier])return [NSURL fileURLWithPath:candidate isDirectory:YES];
    return nil;
}
- (NSURL *)executableURL:(NSError **)error {
    NSURL *app=self.applicationURL;NSBundle *bundle=app?[NSBundle bundleWithURL:app]:nil;
    NSString *name=[bundle objectForInfoDictionaryKey:@"CFBundleExecutable"];
    if(!bundle||![bundle.bundleIdentifier isEqual:self.applicationIdentifier]||![name isKindOfClass:NSString.class]||!name.length||![name.lastPathComponent isEqual:name]||[name isEqual:@"."]||[name isEqual:@".."]) {
        if(error)*error=ProxyError(2,[NSString stringWithFormat:@"未找到 %@ 应用。%@",self.applicationName,[self.applicationIdentifier isEqual:FISH_PROXY_APP_IDENTIFIER]?@"请选择正确的 Codex 应用；新版可能名为 ChatGPT.app。":@"请选择对应的完整应用。"]);return nil;
    }
    NSURL *executable=[app URLByAppendingPathComponent:[@"Contents/MacOS" stringByAppendingPathComponent:name]];
    if(![NSFileManager.defaultManager isExecutableFileAtPath:executable.path]){if(error)*error=ProxyError(2,ProxyApplicationText(self.applicationName,@"Codex 启动文件不可用，请重新选择完整的应用。"));return nil;}
    return executable;
}
- (NSDictionary *)proxyEnvironment:(NSError **)error {
    NSMutableDictionary *urls=[NSMutableDictionary new];
    for(NSString *key in @[@"http_proxy",@"https_proxy",@"all_proxy"]) {
        NSString *text=[ProxyString(self.configuration[key],@"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if(text.length){NSURL *url=ProxyEndpoint(text,[key isEqual:@"all_proxy"],error);if(!url)return nil;urls[key]=url.absoluteString;}
    }
    if(!urls.count){if(error)*error=ProxyError(1,ProxyApplicationText(self.applicationName,@"请至少填写一个 HTTP、HTTPS 或 SOCKS 代理地址。"));return nil;}
    NSMutableOrderedSet *bypass=[NSMutableOrderedSet orderedSetWithArray:@[@"localhost",@"127.0.0.1",@"::1"]];
    for(NSString *part in [ProxyString(self.configuration[@"no_proxy"],@"") componentsSeparatedByString:@","]) {
        NSString *value=[part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if([value rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound){if(error)*error=ProxyError(1,ProxyApplicationText(self.applicationName,@"绕过代理的地址请用英文逗号分隔，不要包含换行或空格。"));return nil;}
        if(value.length)[bypass addObject:value];
    }
    NSString *noProxy=[bypass.array componentsJoinedByString:@","];
    return @{@"HTTP_PROXY":urls[@"http_proxy"]?:@"",@"HTTPS_PROXY":urls[@"https_proxy"]?:@"",@"ALL_PROXY":urls[@"all_proxy"]?:@"",@"http_proxy":urls[@"http_proxy"]?:@"",@"https_proxy":urls[@"https_proxy"]?:@"",@"all_proxy":urls[@"all_proxy"]?:@"",@"NO_PROXY":noProxy,@"no_proxy":noProxy};
}
- (BOOL)saveConfiguration:(NSError **)error {
    NSDictionary *environment=[self proxyEnvironment:error];if(!environment)return NO;
    self.configuration[@"http_proxy"]=environment[@"HTTP_PROXY"];self.configuration[@"https_proxy"]=environment[@"HTTPS_PROXY"];self.configuration[@"all_proxy"]=environment[@"ALL_PROXY"];self.configuration[@"no_proxy"]=environment[@"NO_PROXY"];
    if(!ProxyWriteJSON(self.configuration,[self.directory stringByAppendingPathComponent:@"configuration.json"])) {if(error)*error=ProxyError(3,ProxyApplicationText(self.applicationName,@"无法保存代理配置，请检查本机目录权限。"));return NO;}return YES;
}
- (NSArray<NSRunningApplication *> *)runningApplications {
    NSURL *executable=[self executableURL:nil];if(!executable)return @[];
    NSString *path=ProxyCanonicalPath(executable);NSMutableArray *found=[NSMutableArray new];
    for(NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:self.applicationIdentifier])if(!app.terminated&&[ProxyCanonicalPath(app.executableURL) isEqual:path])[found addObject:app];
    return found;
}
- (BOOL)isManaged {return ProxyIdentityMatches(self.activeRecord)&&[self.activeRecord[@"executable"] isEqual:ProxyCanonicalPath([self executableURL:nil])];}
- (BOOL)isRunning {return self.runningApplications.count||self.isManaged;}
- (BOOL)matchesCurrentConfiguration {return self.isManaged&&[self.activeRecord[@"proxy_environment"] isEqual:[self proxyEnvironment:nil]];}
- (NSString *)logPath {return [self.directory stringByAppendingPathComponent:@"launcher.log"];}
- (void)log:(NSString *)text {
    [NSFileManager.defaultManager createDirectoryAtPath:self.directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil];
    if(![NSFileManager.defaultManager fileExistsAtPath:self.logPath])[NSFileManager.defaultManager createFileAtPath:self.logPath contents:nil attributes:@{NSFilePosixPermissions:@0600}];
    NSFileHandle *file=[NSFileHandle fileHandleForWritingAtPath:self.logPath];[file seekToEndOfFile];[file writeData:[[NSString stringWithFormat:@"%@ %@\n",NSDate.date,text] dataUsingEncoding:NSUTF8StringEncoding]];[file closeFile];
}
- (void)notify {if(self.changed)self.changed();}
- (void)finish:(NSError *)error completion:(void (^)(BOOL))completion {
    self.busy=NO;self.phase=nil;self.lastError=error.localizedDescription;
    if(error)[self log:[@"Error: " stringByAppendingString:error.localizedDescription]];
    [self notify];if(completion)completion(!error);
}
- (void)probeEnvironment:(NSDictionary *)environment completion:(void (^)(NSError *))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        NSError *error=nil;NSMutableSet *checked=[NSMutableSet new];
        for(NSString *key in @[@"HTTP_PROXY",@"HTTPS_PROXY",@"ALL_PROXY"]) {
            if(![environment[key] length])continue;
            NSURL *url=[NSURL URLWithString:environment[key]];NSString *endpoint=[NSString stringWithFormat:@"%@:%@",url.host,url.port?:@([url.scheme isEqual:@"https"]?443:80)];
            if([checked containsObject:endpoint])continue;[checked addObject:endpoint];
            if(!ProxyPortReachable(url)){error=ProxyError(4,[NSString stringWithFormat:@"无法连接代理 %@。请先启动代理软件并核对端口。",endpoint]);break;}
        }
        dispatch_async(dispatch_get_main_queue(),^{completion(error);});
    });
}
- (void)test:(void (^)(BOOL))completion {
    if(self.busy||self.disposed)return;NSError *error=nil;
    NSDictionary *environment=[self proxyEnvironment:&error];if(!environment){[self finish:error completion:completion];return;}
    self.busy=YES;self.phase=@"正在检查代理端口…";self.lastError=nil;NSUInteger generation=++self.generation;[self notify];
    [self probeEnvironment:environment completion:^(NSError *failure){if(self.disposed||generation!=self.generation)return;[self log:failure?@"Port check failed":@"Proxy TCP ports reachable (not a network-routing verification)"];[self finish:failure completion:completion];}];
}
- (void)waitForExitOf:(NSArray<NSDictionary *> *)identities until:(NSTimeInterval)deadline completion:(void (^)(BOOL))completion {
    if(self.disposed)return;
    BOOL previousAlive=NO;for(NSDictionary *identity in identities)if(ProxyIdentityMatches(identity)){previousAlive=YES;break;}
    if(!previousAlive&&!self.isRunning){completion(YES);return;}
    if(NSProcessInfo.processInfo.systemUptime>=deadline){completion(NO);return;}
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.1*NSEC_PER_SEC)),dispatch_get_main_queue(),^{[self waitForExitOf:identities until:deadline completion:completion];});
}
- (void)requestQuit:(void (^)(BOOL))completion {
    NSArray *apps=self.runningApplications;NSMutableArray *identities=[NSMutableArray new];
    for(NSRunningApplication *app in apps){NSDictionary *identity=ProxyProcessIdentity(app.processIdentifier);if(identity)[identities addObject:identity];if(![app terminate]){completion(NO);return;}}
    // A process started by this launcher can still be registering with AppKit.
    // A PID record alone is insufficient: executable and birth time must match.
    if(apps.count==0&&self.isManaged){[identities addObject:self.activeRecord];kill([self.activeRecord[@"pid"] intValue],SIGTERM);}
    [self waitForExitOf:identities until:NSProcessInfo.processInfo.systemUptime+8 completion:completion];
}
- (void)launchExecutable:(NSURL *)executable environment:(NSDictionary *)environment completion:(void (^)(BOOL))completion {
    if(self.disposed)return;
    if(self.isRunning){[self finish:ProxyError(5,ProxyApplicationText(self.applicationName,@"Codex 仍在运行，请手动退出后再启动；没有强制结束任何进程。")) completion:completion];return;}
    self.phase=ProxyApplicationText(self.applicationName,@"正在通过代理启动 Codex…");[self notify];
    NSString *path=[self.directory stringByAppendingPathComponent:[self.applicationIdentifier isEqual:FISH_PROXY_APP_IDENTIFIER]?@"codex-process.log":@"application-process.log"];
    if(![NSFileManager.defaultManager fileExistsAtPath:path])[NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:@{NSFilePosixPermissions:@0600}];
    NSFileHandle *log=[NSFileHandle fileHandleForWritingAtPath:path];if(!log){[self finish:ProxyError(3,ProxyApplicationText(self.applicationName,@"无法创建本机启动日志。")) completion:completion];return;}[log seekToEndOfFile];
    NSTask *task=[NSTask new];task.executableURL=executable;task.currentDirectoryURL=self.applicationURL.URLByDeletingLastPathComponent;
    NSMutableDictionary *child=[NSProcessInfo.processInfo.environment mutableCopy];[child addEntriesFromDictionary:environment];task.environment=child;
    task.standardInput=NSFileHandle.fileHandleWithNullDevice;task.standardOutput=log;task.standardError=log;
    __weak typeof(self) weakSelf=self;task.terminationHandler=^(NSTask *ended){dispatch_async(dispatch_get_main_queue(),^{FishCodexProxyLauncher *owner=weakSelf;if(!owner||owner.disposed||owner.task!=ended)return;[owner log:[NSString stringWithFormat:@"%@ process exited: %d",owner.applicationName,ended.terminationStatus]];[owner notify];});};
    NSError *error=nil;BOOL launched=[task launchAndReturnError:&error];[log closeFile];
    if(!launched){[self finish:ProxyError(6,ProxyApplicationText(self.applicationName,@"Codex 启动失败，请检查应用权限并查看本机日志。")) completion:completion];return;}
    self.task=task;NSDictionary *identity=ProxyProcessIdentity(task.processIdentifier);
    if(!identity){[self finish:ProxyError(6,ProxyApplicationText(self.applicationName,@"已发出启动请求，但无法核实进程身份，请查看日志。")) completion:completion];return;}
    NSMutableDictionary *record=[identity mutableCopy];record[@"proxy_environment"]=environment;self.activeRecord=record;
    if(!ProxyWriteJSON(record,[self.directory stringByAppendingPathComponent:@"process.json"])) { [self finish:ProxyError(3,ProxyApplicationText(self.applicationName,@"Codex 已启动，但启动记录未能保存。")) completion:completion];return; }
    [self log:[NSString stringWithFormat:@"Launched %@ PID %d with process-only proxy environment",self.applicationName,task.processIdentifier]];
    NSUInteger generation=self.generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.8*NSEC_PER_SEC)),dispatch_get_main_queue(),^{if(self.disposed||generation!=self.generation)return;[self finish:self.isManaged?nil:ProxyError(6,ProxyApplicationText(self.applicationName,@"Codex 启动后已退出，请查看启动日志。")) completion:completion];});
}
- (void)startAllowingRestart:(BOOL)restart completion:(void (^)(BOOL))completion {
    if(self.busy||self.disposed)return;
    if([self.applicationIdentifier isEqual:@"com.anthropic.claudefordesktop"]){[self finish:ProxyError(8,@"Claude 桌面 Code 请使用透明代理，无需重启应用。") completion:completion];return;}
    NSError *error=nil;NSURL *executable=[self executableURL:&error];
    if(!executable||![self saveConfiguration:&error]){[self finish:error completion:completion];return;}
    if(self.isRunning&&!restart){[self finish:ProxyError(409,ProxyApplicationText(self.applicationName,@"Codex 已在运行，需要确认重启才能应用代理。")) completion:completion];return;}
    self.busy=YES;self.lastError=nil;self.phase=@"正在检查代理端口…";NSUInteger generation=++self.generation;[self notify];NSDictionary *environment=[self proxyEnvironment:nil];
    [self probeEnvironment:environment completion:^(NSError *failure){
        if(self.disposed||generation!=self.generation)return;
        if(failure){[self finish:failure completion:completion];return;}
        if(!self.isRunning){[self launchExecutable:executable environment:environment completion:completion];return;}
        if(!restart){[self finish:ProxyError(409,ProxyApplicationText(self.applicationName,@"Codex 已在运行，需要确认重启才能应用代理。")) completion:completion];return;}
        self.phase=ProxyApplicationText(self.applicationName,@"正在退出原有 Codex…");[self notify];[self requestQuit:^(BOOL stopped){if(self.disposed||generation!=self.generation)return;if(stopped)[self launchExecutable:executable environment:environment completion:completion];else[self finish:ProxyError(5,ProxyApplicationText(self.applicationName,@"Codex 尚未退出，请手动退出后再启动；没有强制结束进程。")) completion:completion];}];
    }];
}
- (void)stop:(void (^)(BOOL))completion {
    if(self.busy||self.disposed)return;self.busy=YES;self.lastError=nil;self.phase=ProxyApplicationText(self.applicationName,@"正在退出 Codex…");++self.generation;[self notify];
    [self requestQuit:^(BOOL stopped){if(self.disposed)return;[self log:stopped?@"Codex quit completed":@"Codex quit was declined or timed out"];[self finish:stopped?nil:ProxyError(5,ProxyApplicationText(self.applicationName,@"Codex 尚未退出，请手动处理正在进行的操作。")) completion:completion];}];
}
- (void)dispose {self.disposed=YES;++self.generation;self.changed=nil;self.task.terminationHandler=nil;self.task=nil;/* Launched Codex keeps running when CoFish exits. */}
@end

// Unity's application menu has no standard Edit commands. Route these keys
// only inside this window's native field editor, leaving the pet untouched.
@interface FishProxyWindow : NSWindow
@end
@implementation FishProxyWindow
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSEventModifierFlags flags=event.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagOption|NSEventModifierFlagControl);
    if((flags==NSEventModifierFlagCommand||flags==(NSEventModifierFlagCommand|NSEventModifierFlagShift))&&[self.firstResponder isKindOfClass:NSTextView.class]) {
        NSTextView *editor=(NSTextView *)self.firstResponder;
        if(editor.isFieldEditor&&editor.editable) {
            NSString *key=event.charactersIgnoringModifiers.lowercaseString;
            if([key isEqual:@"z"]){[editor breakUndoCoalescing];if(flags&NSEventModifierFlagShift){if(editor.undoManager.canRedo)[editor.undoManager redo];}else if(editor.undoManager.canUndo)[editor.undoManager undo];return YES;}
            if(flags==NSEventModifierFlagCommand) {
                if([key isEqual:@"a"]){[editor selectAll:nil];return YES;}
                if([key isEqual:@"c"]){[editor copy:nil];return YES;}
                if([key isEqual:@"v"]){[editor paste:nil];return YES;}
                if([key isEqual:@"x"]){[editor cut:nil];return YES;}
            }
        }
    }
    return [super performKeyEquivalent:event];
}
@end

#import "FishProxyDiscovery.m"
#import "FishTransparentProxyWindow.m"
