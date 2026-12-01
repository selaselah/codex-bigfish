// Control the independently signed companion, never inherit its privileges.
#import <Security/Security.h>
#import <sys/un.h>
#import <sys/stat.h>
#import <sys/socket.h>
#import <fcntl.h>
#import <poll.h>
#import <unistd.h>
#ifndef FISH_TRANSPARENT_PROXY_TESTING
#define FISH_TRANSPARENT_PROXY_TESTING 0
#endif

static NSError *TransparentError(NSString *message) { return [NSError errorWithDomain:@"CoFish.TransparentProxy" code:1 userInfo:@{NSLocalizedDescriptionKey:message?:@"透明代理操作失败。"}]; }
static NSString *const TransparentHelperID=@"com.chendx.CoFishProxyCompanion";
static NSString *const TransparentHelperTeam=@"4RLH77JF23";

static SecRequirementRef TransparentRequirement(NSString *identifier,NSString *team) {
    if(!identifier.length||!team.length)return NULL;
    NSString *text=[NSString stringWithFormat:@"anchor apple generic and identifier \"%@\" and certificate leaf[subject.OU] = \"%@\"",identifier,team];
    SecRequirementRef requirement=NULL;return SecRequirementCreateWithString((__bridge CFStringRef)text,kSecCSDefaultFlags,&requirement)==errSecSuccess?requirement:NULL;
}
static BOOL TransparentPeerAllowed(int fd,NSString *identifier,NSString *team) {
    uid_t uid;gid_t gid;if(getpeereid(fd,&uid,&gid)!=0||uid!=getuid())return NO;
    audit_token_t token={0};socklen_t length=sizeof(token);
    if(getsockopt(fd,SOL_LOCAL,LOCAL_PEERTOKEN,&token,&length)!=0||length!=sizeof(token))return NO;
    NSData *data=[NSData dataWithBytes:&token length:sizeof(token)];SecCodeRef code=NULL;
    NSDictionary *attributes=@{(__bridge NSString *)kSecGuestAttributeAudit:data};
    SecRequirementRef requirement=TransparentRequirement(identifier,team);
    BOOL ok=requirement&&SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)attributes,kSecCSDefaultFlags,&code)==errSecSuccess&&SecCodeCheckValidity(code,kSecCSStrictValidate,requirement)==errSecSuccess;
    if(code)CFRelease(code);if(requirement)CFRelease(requirement);return ok;
}
static BOOL TransparentApplicationAllowed(NSURL *url) {
    if(![[NSBundle bundleWithURL:url].bundleIdentifier isEqual:TransparentHelperID])return NO;
    SecStaticCodeRef code=NULL;SecRequirementRef requirement=TransparentRequirement(TransparentHelperID,TransparentHelperTeam);
    BOOL ok=requirement&&SecStaticCodeCreateWithPath((__bridge CFURLRef)url,kSecCSDefaultFlags,&code)==errSecSuccess&&SecStaticCodeCheckValidity(code,kSecCSStrictValidate|kSecCSCheckNestedCode,requirement)==errSecSuccess;
    if(code)CFRelease(code);if(requirement)CFRelease(requirement);return ok;
}

@interface FishTransparentProxyClient : NSObject
@property(nonatomic) BOOL busy,disposed;
@property(nonatomic,copy) NSDictionary *status;
@property(nonatomic,copy) NSString *lastError;
@property(nonatomic,copy) void (^changed)(void);
@property(nonatomic,strong) dispatch_queue_t queue;
- (void)refresh;
- (void)enableWithProxy:(NSString *)proxy applicationPaths:(NSArray<NSString *> *)paths;
- (void)applyWithProxy:(NSString *)proxy applicationPaths:(NSArray<NSString *> *)paths;
- (void)authorizeAndRefresh;
- (void)enableWithProxy:(NSString *)proxy codexPath:(NSString *)path;
- (void)disable;
- (void)dispose;
@end
@implementation FishTransparentProxyClient
- (instancetype)init {if(!(self=[super init]))return nil;self.queue=dispatch_queue_create("CoFish.transparent-client",DISPATCH_QUEUE_SERIAL);return self;}
- (BOOL)ensureHelper:(NSError **)error {
    NSURL *installed=[NSURL fileURLWithPath:@"/Applications/CoFish Proxy.app" isDirectory:YES];
    NSURL *url=[NSFileManager.defaultManager fileExistsAtPath:installed.path]?installed:[NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:TransparentHelperID];
    if(!url||![NSFileManager.defaultManager fileExistsAtPath:url.path]){if(error)*error=TransparentError(@"尚未安装系统代理帮助程序。");return NO;}
    if(!TransparentApplicationAllowed(url)){if(error)*error=TransparentError(@"帮助程序的开发者签名不匹配，请重新安装正确版本。");return NO;}
    dispatch_semaphore_t done=dispatch_semaphore_create(0);__block NSError *failure=nil;
    dispatch_async(dispatch_get_main_queue(),^{
        NSWorkspaceOpenConfiguration *configuration=NSWorkspaceOpenConfiguration.configuration;configuration.activates=NO;configuration.addsToRecentItems=NO;configuration.hides=YES;
        [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:configuration completionHandler:^(NSRunningApplication *application,NSError *issue){failure=issue;dispatch_semaphore_signal(done);}];
    });
    if(dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC))!=0){if(error)*error=TransparentError(@"帮助程序启动超时。");return NO;}
    if(failure){if(error)*error=failure;return NO;}return YES;
}
- (int)connect:(NSError **)error {
    NSString *directory=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/CoFishProxy"],*path=[directory stringByAppendingPathComponent:@"control.sock"];
    struct sockaddr_un address={0};address.sun_family=AF_UNIX;address.sun_len=sizeof(address);
    if(strlcpy(address.sun_path,path.fileSystemRepresentation,sizeof(address.sun_path))>=sizeof(address.sun_path)){if(error)*error=TransparentError(@"本地控制路径过长。");return -1;}
    NSTimeInterval end=NSProcessInfo.processInfo.systemUptime+6;
    while(NSProcessInfo.processInfo.systemUptime<end) {
        struct stat owner={0},socketInfo={0};
        BOOL secure=lstat(directory.fileSystemRepresentation,&owner)==0&&S_ISDIR(owner.st_mode)&&owner.st_uid==getuid()&&(owner.st_mode&0777)==0700&&lstat(path.fileSystemRepresentation,&socketInfo)==0&&S_ISSOCK(socketInfo.st_mode)&&socketInfo.st_uid==getuid()&&(socketInfo.st_mode&0777)==0600;
        if(secure) {
            int fd=socket(AF_UNIX,SOCK_STREAM,0);if(fd<0)break;
            int flag=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&flag,sizeof(flag));fcntl(fd,F_SETFD,FD_CLOEXEC);
            struct timeval timeout={.tv_sec=2};setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
            if(connect(fd,(struct sockaddr *)&address,sizeof(address))==0) {
                if(TransparentPeerAllowed(fd,TransparentHelperID,TransparentHelperTeam))return fd;
                close(fd);if(error)*error=TransparentError(@"本地控制服务身份验证失败。");return -1;
            }
            close(fd);
        }
        [NSThread sleepForTimeInterval:.1];
    }
    if(error)*error=TransparentError(@"未能连接帮助程序，请检查安装和签名授权。");return -1;
}
- (NSDictionary *)request:(NSString *)command values:(NSDictionary *)values error:(NSError **)error {
    int fd=[self connect:error];if(fd<0)return nil;
    NSString *requestID=NSUUID.UUID.UUIDString;
    NSMutableDictionary *request=[@{@"version":@1,@"id":requestID,@"command":command}mutableCopy];if(values)[request addEntriesFromDictionary:values];
    NSMutableData *data=[[NSJSONSerialization dataWithJSONObject:request options:0 error:error]mutableCopy];[data appendBytes:"\n" length:1];
    if(!data||data.length>8193){close(fd);if(error)*error=TransparentError(@"控制请求无效。");return nil;}
    size_t offset=0;while(offset<data.length){ssize_t n=send(fd,(const char *)data.bytes+offset,data.length-offset,0);if(n<0&&errno==EINTR)continue;if(n<=0){close(fd);if(error)*error=TransparentError(@"发送代理命令失败，请刷新状态确认。");return nil;}offset+=n;}
    NSMutableData *reply=[NSMutableData new];NSTimeInterval end=NSProcessInfo.processInfo.systemUptime+125;BOOL complete=NO;
    while(reply.length<32768&&NSProcessInfo.processInfo.systemUptime<end) {
        struct pollfd poller={.fd=fd,.events=POLLIN};int ms=(int)MIN(1000,MAX(1,(end-NSProcessInfo.processInfo.systemUptime)*1000));int ready=poll(&poller,1,ms);
        if(ready<0&&errno==EINTR)continue;if(ready<0)break;if(!ready)continue;
        char buffer[2048];ssize_t count=recv(fd,buffer,sizeof(buffer),0);if(count<=0)break;[reply appendBytes:buffer length:(NSUInteger)count];
        if(memchr(reply.bytes,'\n',reply.length)){complete=YES;break;}
    }
    close(fd);
    NSDictionary *result=complete?[NSJSONSerialization JSONObjectWithData:reply options:0 error:nil]:nil;
    if(![result isKindOfClass:NSDictionary.class]||![result[@"version"]isEqual:@1]||![result[@"id"]isEqual:requestID]||![result[@"ok"]isKindOfClass:NSNumber.class]){if(error)*error=TransparentError(@"帮助程序尚未返回有效结果，请刷新状态确认，避免重复提交。");return nil;}
    return result;
}
- (NSDictionary *)checked:(NSString *)command values:(NSDictionary *)values error:(NSError **)error {
    NSDictionary *reply=[self request:command values:values error:error];
    if(reply&&![reply[@"ok"]boolValue]){if(error)*error=TransparentError([reply[@"error"]isKindOfClass:NSString.class]?reply[@"error"]:@"代理操作失败。");return nil;}return reply;
}
- (void)run:(NSString *)command proxy:(NSString *)proxy path:(NSString *)path paths:(NSArray<NSString *> *)paths {
    if(FISH_TRANSPARENT_PROXY_TESTING){self.status=@{@"phase":@"stopped",@"message":@"测试环境"};return;}
    if(self.busy||self.disposed)return;self.busy=YES;self.lastError=nil;if(self.changed)self.changed();
    dispatch_async(self.queue,^{
        NSError *error=nil;NSDictionary *reply=nil;
        if([self ensureHelper:&error]) {
            if([command isEqual:@"status"])reply=[self request:command values:nil error:&error];
            else if([self checked:@"pair" values:nil error:&error]) {
                NSDictionary *configuration=paths?@{@"proxyURL":proxy?:@"",@"applicationPaths":paths}:@{@"proxyURL":proxy?:@"",@"codexPath":path?:@""};
                if([command isEqual:@"authorize"])reply=[self checked:@"status" values:nil error:&error];
                else if([command isEqual:@"apply"]) {
                    NSDictionary *current=[self checked:@"status" values:nil error:&error];NSDictionary *state=[current[@"status"]isKindOfClass:NSDictionary.class]?current[@"status"]:@{};
                    if(current&&![state[@"phase"]isKindOfClass:NSString.class]){error=TransparentError(@"无法确定当前代理状态，请刷新后重试。");current=nil;}
                    BOOL active=[@[@"running",@"starting",@"stopping"]containsObject:state[@"phase"]?:@""];
                    BOOL same=[state[@"phase"]isEqual:@"running"]&&[state[@"proxyURL"]isEqual:proxy]&&[state[@"applicationPaths"]isKindOfClass:NSArray.class]&&[[NSSet setWithArray:state[@"applicationPaths"]]isEqual:[NSSet setWithArray:paths]];
                    if(current) {
                        if(!paths.count)reply=[self checked:@"stop" values:nil error:&error];
                        else if(same)reply=current;
                        else if((!active||[self checked:@"stop" values:nil error:&error])&&[self checked:@"configure" values:configuration error:&error])reply=[self checked:@"start" values:nil error:&error];
                    }
                } else if(![command isEqual:@"start"]||[self checked:@"configure" values:configuration error:&error])reply=[self checked:command values:nil error:&error];
            }
        }
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.disposed)return;self.busy=NO;
            NSString *failure=error.localizedDescription;
            if(reply&&![reply[@"ok"]boolValue])failure=[reply[@"error"]isKindOfClass:NSString.class]?reply[@"error"]:@"代理状态读取失败。";
            if([reply[@"status"]isKindOfClass:NSDictionary.class])self.status=reply[@"status"];
            if([reply[@"error"]isEqual:@"pairing_required"]) {self.status=@{@"phase":@"unpaired",@"message":@"尚未允许 CoFish 控制"};failure=nil;}
            self.lastError=failure;if(self.changed)self.changed();
        });
    });
}
- (void)refresh {[self run:@"status" proxy:nil path:nil paths:nil];}
- (void)authorizeAndRefresh {[self run:@"authorize" proxy:nil path:nil paths:nil];}
- (void)enableWithProxy:(NSString *)proxy codexPath:(NSString *)path {[self run:@"start" proxy:proxy path:path paths:nil];}
- (void)enableWithProxy:(NSString *)proxy applicationPaths:(NSArray<NSString *> *)paths {[self run:@"start" proxy:proxy path:nil paths:paths];}
- (void)applyWithProxy:(NSString *)proxy applicationPaths:(NSArray<NSString *> *)paths {[self run:@"apply" proxy:proxy path:nil paths:[paths copy]?:@[]];}
- (void)disable {[self run:@"stop" proxy:nil path:nil paths:nil];}
- (void)dispose {self.disposed=YES;self.changed=nil;}
@end
