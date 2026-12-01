// Explicit, bounded loopback discovery. Never contact an external destination.
#import <arpa/inet.h>
#import <netinet/in.h>

static NSURL *TransparentLocalEndpoint(NSString *text,NSError **error) {
    NSURL *url=ProxyEndpoint(text,YES,error);if(!url)return nil;
    NSURLComponents *parts=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSString *host=[parts.host stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"[]"]].lowercaseString;
    if([parts.scheme isEqual:@"socks5h"])parts.scheme=@"socks5";
    if(![@[@"http",@"socks5"]containsObject:parts.scheme]||!parts.port||![@[@"127.0.0.1",@"::1",@"localhost"]containsObject:host]) {
        if(error)*error=ProxyError(9,@"请输入带端口的本地 HTTP 或 SOCKS5 地址，例如 socks5://127.0.0.1:7897。");return nil;
    }
    // NSURLComponents retains brackets in its IPv6 host representation.
    // Preserve that representation rather than assigning an unbracketed host.
    if([host isEqual:@"localhost"])parts.host=@"127.0.0.1";return parts.URL;
}
static BOOL ProbeWait(int fd,short events,NSTimeInterval deadline) {
    while(NSProcessInfo.processInfo.systemUptime<deadline) {
        struct pollfd value={.fd=fd,.events=events};int ms=(int)MAX(1,ceil((deadline-NSProcessInfo.processInfo.systemUptime)*1000));
        int ready=poll(&value,1,ms);if(ready<0&&errno==EINTR)continue;return ready>0&&(value.revents&events);
    }return NO;
}
static void ProbeSocketFlags(int fd) {
    fcntl(fd,F_SETFL,fcntl(fd,F_GETFL,0)|O_NONBLOCK);fcntl(fd,F_SETFD,FD_CLOEXEC);
    int flag=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&flag,sizeof(flag));
}
static int ProbeConnect(NSString *host,uint16_t port,NSTimeInterval deadline) {
    BOOL v6=[host containsString:@":"];int fd=socket(v6?AF_INET6:AF_INET,SOCK_STREAM,0);if(fd<0)return -1;ProbeSocketFlags(fd);
    int result;
    if(v6) {struct sockaddr_in6 address={.sin6_len=sizeof(address),.sin6_family=AF_INET6,.sin6_port=htons(port)};inet_pton(AF_INET6,host.UTF8String,&address.sin6_addr);result=connect(fd,(struct sockaddr *)&address,sizeof(address));}
    else {struct sockaddr_in address={.sin_len=sizeof(address),.sin_family=AF_INET,.sin_port=htons(port)};inet_pton(AF_INET,host.UTF8String,&address.sin_addr);result=connect(fd,(struct sockaddr *)&address,sizeof(address));}
    if(result==0)return fd;
    if(errno==EINPROGRESS&&ProbeWait(fd,POLLOUT,deadline)) {int failure=0;socklen_t length=sizeof(failure);if(getsockopt(fd,SOL_SOCKET,SO_ERROR,&failure,&length)==0&&!failure)return fd;}
    close(fd);return -1;
}
static BOOL ProbeWrite(int fd,NSData *data,NSTimeInterval deadline) {
    NSUInteger offset=0;
    while(offset<data.length&&ProbeWait(fd,POLLOUT,deadline)) {
        ssize_t n=send(fd,(const char *)data.bytes+offset,data.length-offset,0);
        if(n<0&&(errno==EINTR||errno==EAGAIN))continue;if(n<=0)return NO;offset+=(NSUInteger)n;
    }return offset==data.length;
}
static NSData *ProbeRead(int fd,NSUInteger length,NSTimeInterval deadline) {
    NSMutableData *data=[NSMutableData dataWithLength:length];NSUInteger offset=0;
    while(offset<length&&ProbeWait(fd,POLLIN,deadline)) {
        ssize_t n=recv(fd,(char *)data.mutableBytes+offset,length-offset,0);
        if(n<0&&(errno==EINTR||errno==EAGAIN))continue;if(n<=0)return nil;offset+=(NSUInteger)n;
    }return offset==length?data:nil;
}
static BOOL ProbeSOCKS(NSString *host,uint16_t port) {
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+.35;int fd=ProbeConnect(host,port,deadline);if(fd<0)return NO;
    uint8_t greeting[]={5,1,0};BOOL sent=ProbeWrite(fd,[NSData dataWithBytes:greeting length:3],deadline);
    NSData *reply=sent?ProbeRead(fd,2,deadline):nil;close(fd);
    uint8_t accepted[]={5,0};return [reply isEqual:[NSData dataWithBytes:accepted length:2]];
}
static BOOL ProbeHTTP(NSString *host,uint16_t port) {
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+.7;
    int fd=ProbeConnect(host,port,deadline);if(fd<0)return NO;
    int listener=socket(AF_INET,SOCK_STREAM,0),peer=-1;BOOL valid=NO;
    if(listener>=0) {
        ProbeSocketFlags(listener);
        struct sockaddr_in target={.sin_len=sizeof(target),.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
        socklen_t length=sizeof(target);
        if(bind(listener,(struct sockaddr *)&target,sizeof(target))==0&&listen(listener,1)==0&&getsockname(listener,(struct sockaddr *)&target,&length)==0) {
            NSString *request=[NSString stringWithFormat:@"CONNECT 127.0.0.1:%u HTTP/1.1\r\nHost: 127.0.0.1:%u\r\n\r\n",ntohs(target.sin_port),ntohs(target.sin_port)];
            if(ProbeWrite(fd,[request dataUsingEncoding:NSASCIIStringEncoding],deadline)) {
                NSMutableData *header=[NSMutableData new];NSData *ending=[@"\r\n\r\n"dataUsingEncoding:NSASCIIStringEncoding];
                while(header.length<4096&&ProbeWait(fd,POLLIN,deadline)) {
                    char bytes[256];ssize_t n=recv(fd,bytes,MIN(sizeof(bytes),4096-header.length),0);
                    if(n<0&&(errno==EINTR||errno==EAGAIN))continue;if(n<=0)break;[header appendBytes:bytes length:(NSUInteger)n];
                    if([header rangeOfData:ending options:0 range:NSMakeRange(0,header.length)].location!=NSNotFound)break;
                }
                NSString *response=[[NSString alloc]initWithData:header encoding:NSASCIIStringEncoding];
                BOOL complete=[header rangeOfData:ending options:0 range:NSMakeRange(0,header.length)].location!=NSNotFound;
                if(complete&&([response hasPrefix:@"HTTP/1.1 200 "]||[response hasPrefix:@"HTTP/1.0 200 "])&&ProbeWait(listener,POLLIN,deadline)) {
                    peer=accept(listener,NULL,NULL);
                    if(peer>=0) {
                        ProbeSocketFlags(peer);NSData *nonce=[NSUUID.UUID.UUIDString dataUsingEncoding:NSASCIIStringEncoding];
                        // A web server returning 200 is not enough: verify a
                        // real CONNECT tunnel to our own ephemeral listener.
                        valid=ProbeWrite(peer,nonce,deadline)&&[ProbeRead(fd,nonce.length,deadline)isEqual:nonce];
                    }
                }
            }
        }
    }
    if(peer>=0)close(peer);if(listener>=0)close(listener);close(fd);return valid;
}
static BOOL ProbeLocalEndpoint(NSURL *url) {
    NSString *host=[url.host stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"[]"]];
    // This function is also independently bounded to literal loopback inputs.
    if(![@[@"127.0.0.1",@"::1"]containsObject:host]||!url.port)return NO;
    return [url.scheme isEqual:@"socks5"]?ProbeSOCKS(host,url.port.unsignedShortValue):[url.scheme isEqual:@"http"]&&ProbeHTTP(host,url.port.unsignedShortValue);
}
static NSArray<NSNumber *> *ProxyCommonPorts(NSDictionary *settings) {
    NSMutableOrderedSet *ports=[NSMutableOrderedSet new];
    for(NSString *key in @[@"SOCKSPort",@"HTTPPort",@"HTTPSPort"]){id value=settings[key];if([value isKindOfClass:NSNumber.class]&&[value integerValue]>0&&[value integerValue]<=65535&&[value doubleValue]==[value integerValue])[ports addObject:value];}
    [ports addObjectsFromArray:@[@7897,@7890,@1080,@10808,@10809,@8080,@8118,@6152,@6153,@20171,@20172]];return ports.array;
}
static NSArray<NSString *> *DiscoverLocalProxies(NSArray<NSNumber *> *rawPorts) {
    NSMutableOrderedSet *ports=[NSMutableOrderedSet new];
    for(id port in rawPorts)if([port isKindOfClass:NSNumber.class]&&[port doubleValue]==[port integerValue]&&[port integerValue]>0&&[port integerValue]<=65535&&ports.count<16)[ports addObject:port];
    NSOperationQueue *queue=[NSOperationQueue new];queue.maxConcurrentOperationCount=4;
    NSMutableDictionary *found=[NSMutableDictionary new];
    for(NSNumber *port in ports) [queue addOperationWithBlock:^{@autoreleasepool {
        for(NSString *host in @[@"127.0.0.1",@"::1"]) {
            NSString *scheme=ProbeSOCKS(host,port.unsignedShortValue)?@"socks5":ProbeHTTP(host,port.unsignedShortValue)?@"http":nil;
            if(scheme){NSString *url=[NSString stringWithFormat:@"%@://%@:%@",scheme,[host containsString:@":"]?[@"["stringByAppendingFormat:@"%@]",host]:host,port];@synchronized(found){found[port]=url;}break;}
        }
    }}];
    [queue waitUntilAllOperationsAreFinished];NSMutableArray *results=[NSMutableArray new];
    for(NSNumber *port in ports)if(found[port])[results addObject:found[port]];return results;
}
