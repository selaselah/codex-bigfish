// Remote Viewer reply adapter. This is the versioned desktop owner/follower
// transport, NOT the public app-server API. Never spawn an executor or edit
// Codex history. Keep support fail-closed when the desktop protocol changes.
#import <sys/socket.h>
#import <sys/un.h>
#import <sys/stat.h>
#import <poll.h>
#import <unistd.h>
#import <errno.h>
#import <fcntl.h>

static NSString *CoFishSetupStateDirectory(void);
static NSString *ReplyString(id value) { return [value isKindOfClass:NSString.class]?value:@""; }
static NSDictionary *ReplyDictionary(id value) {return [value isKindOfClass:NSDictionary.class]?value:@{};}
static NSError *ReplyError(NSInteger code,NSString *message) {
    return [NSError errorWithDomain:@"CoFish.RemoteReply" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSURL *ReplyChatURL(NSString *thread,NSString *host) {
    if(![[NSUUID alloc]initWithUUIDString:thread])return nil;
    NSURLComponents *url=[NSURLComponents componentsWithString:[@"codex://threads/" stringByAppendingString:thread]];
    if(host.length&&![host isEqualToString:@"local"])url.queryItems=@[[NSURLQueryItem queryItemWithName:@"hostId" value:host]];
    return url.URL;
}
// Bind the compatibility check to the actual socket peer, not merely an app
// with the same name elsewhere on disk. Fixtures inject only this validation.
static BOOL ReplyCompatiblePeer(int fd) {
    pid_t pid=0;socklen_t size=sizeof(pid);
    if(getsockopt(fd,SOL_LOCAL,LOCAL_PEERPID,&pid,&size)||pid<=0)return NO;
    NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSBundle *bundle=app.bundleURL?[NSBundle bundleWithURL:app.bundleURL]:nil;
    return [bundle.bundleIdentifier isEqualToString:@"com.openai.codex"]&&
        [bundle.infoDictionary[@"CFBundleShortVersionString"] isEqual:@"26.1106.51428"]&&
        [bundle.infoDictionary[@"CFBundleVersion"] isEqual:@"26605"];
}
#ifndef FISH_REPLY_COMPATIBLE_PEER
#define FISH_REPLY_COMPATIBLE_PEER(fd) ReplyCompatiblePeer(fd)
#endif
static NSString *ReplySocketPath(void) {
    NSString *file=[CoFishSetupStateDirectory() stringByAppendingPathComponent:@"cofish-integration.json"];
    NSDictionary *config=ReplyDictionary([NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file]?:[NSData data] options:0 error:nil]);
    NSString *home=ReplyString(config[@"codex_home"]);
    if(!home.length)home=[NSHomeDirectory() stringByAppendingPathComponent:@".codex"];
    return [[home stringByExpandingTildeInPath]stringByAppendingPathComponent:@"ipc/ipc.sock"];
}

@interface FishReplyConnection : NSObject
@property(nonatomic) int fd;
@property(nonatomic,copy) NSString *client,*owner,*thread,*host;
@property(nonatomic,copy) NSString *phase;
@property(nonatomic) BOOL mutationWritten;
@property(nonatomic) NSTimeInterval deadline;
- (BOOL)prepare:(NSString *)path thread:(NSString *)thread host:(NSString *)host error:(NSError **)error;
- (NSDictionary *)submit:(NSString *)text messageID:(NSString *)messageID error:(NSError **)error;
@end
@implementation FishReplyConnection
- (instancetype)init {if((self=[super init])){_fd=-1;_client=@"initializing-client";}return self;}
- (void)dealloc {if(_fd>=0)close(_fd);}
- (BOOL)io:(void *)buffer length:(NSUInteger)length writing:(BOOL)writing mutation:(BOOL)mutation error:(NSError **)error {
    NSUInteger pos=0;
    while(pos<length) {
        NSTimeInterval remaining=self.deadline-NSProcessInfo.processInfo.systemUptime;
        if(remaining<=0){if(error)*error=ReplyError(2,@"连接超时。");return NO;}
        struct pollfd item={self.fd,writing?POLLOUT:POLLIN,0};
        int ready=poll(&item,1,(int)MIN(remaining*1000,45000));
        if(ready<0&&errno==EINTR)continue;
        if(ready<=0){if(error)*error=ReplyError(2,@"连接超时。");return NO;}
        ssize_t count=writing?send(self.fd,(char *)buffer+pos,length-pos,0):recv(self.fd,(char *)buffer+pos,length-pos,0);
        if(count<0&&(errno==EINTR||errno==EAGAIN))continue;
        if(count<=0){if(error)*error=ReplyError(3,@"Codex 连接已中断。");return NO;}
        if(writing&&mutation)self.mutationWritten=YES;
        pos+=(NSUInteger)count;
    }
    return YES;
}
- (BOOL)writePacket:(NSDictionary *)packet mutation:(BOOL)mutation error:(NSError **)error {
    NSData *data=[NSJSONSerialization dataWithJSONObject:packet options:0 error:error];if(!data)return NO;
    uint32_t size=CFSwapInt32HostToLittle((uint32_t)data.length);
    // The header alone can reach the router before the connection fails.
    return [self io:&size length:4 writing:YES mutation:mutation error:error]&&
        [self io:(void *)data.bytes length:data.length writing:YES mutation:mutation error:error];
}
- (NSDictionary *)request:(NSString *)method version:(NSInteger)version params:(NSDictionary *)params target:(NSString *)target mutation:(BOOL)mutation error:(NSError **)error {
    self.phase=method;
    NSString *requestID=NSUUID.UUID.UUIDString;
    NSMutableDictionary *packet=[@{@"type":@"request",@"requestId":requestID,@"sourceClientId":self.client,@"method":method,@"version":@(version),@"params":params,@"timeoutMs":@(mutation?40000:5000)}mutableCopy];
    if(target)packet[@"targetClientId"]=target;
    // Remote envelopes use the desktop's own host ID and version offset.
    if(![self.host isEqual:@"local"]&&[method hasPrefix:@"thread-follower-"])packet[@"hostId"]=self.host;
    self.deadline=NSProcessInfo.processInfo.systemUptime+(mutation?45:8);
    if(![self writePacket:packet mutation:mutation error:error])return nil;
    while(NSProcessInfo.processInfo.systemUptime<self.deadline) {
        uint32_t size=0;if(![self io:&size length:4 writing:NO mutation:NO error:error])return nil;
        NSUInteger length=CFSwapInt32LittleToHost(size);
        if(!length||length>0x10000000){if(error)*error=ReplyError(4,@"Codex 通信格式不兼容。");return nil;}
        if(length>2*1024*1024) {
            // Unrelated broadcasts may contain large task state. Discard it
            // without retaining or logging any chat contents.
            char chunk[65536];while(length){NSUInteger count=MIN(length,sizeof(chunk));if(![self io:chunk length:count writing:NO mutation:NO error:error])return nil;length-=count;}continue;
        }
        NSMutableData *data=[NSMutableData dataWithLength:length];if(![self io:data.mutableBytes length:length writing:NO mutation:NO error:error])return nil;
        id decoded=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if(![decoded isKindOfClass:NSDictionary.class]){if(error)*error=ReplyError(4,@"Codex 通信格式不兼容。");return nil;}
        NSDictionary *message=decoded;NSString *kind=ReplyString(message[@"type"]);
        if([kind isEqual:@"response"]&&[message[@"requestId"]isEqual:requestID]) {
            // Desktop error envelopes have requestId/resultType/error only:
            // method and handledByClientId are present on SUCCESS, not errors.
            // Correlate errors using this request's UUID before checking success.
            if(![message[@"resultType"]isEqual:@"success"]) {
                NSString *reason=ReplyString(message[@"error"]);
                BOOL rejected=[@[@"no-client-found",@"request-version-mismatch",@"no-handler-for-request"]containsObject:reason];
                NSString *inactive=[NSString stringWithFormat:@"Cannot steer conversation %@ because its active turn already ended",self.thread];
                BOOL ended=[method isEqual:@"thread-follower-steer-turn"]&&[reason isEqual:inactive];
                if((rejected||ended)&&mutation)self.mutationWritten=NO;
                if(error)*error=ReplyError(ended?7:rejected?5:6,ended?@"当前没有进行中的回合。":rejected?@"聊天尚未接入或协议不兼容，请在 Codex 中查看。":@"Codex 未确认接受消息，请在 Codex 中核对。");return nil;
            }
            if(![message[@"method"]isEqual:method]){if(error)*error=ReplyError(4,@"Codex 通信格式不兼容。");return nil;}
            if(target&&![message[@"handledByClientId"]isEqual:target]){if(error)*error=ReplyError(4,@"聊天执行者已变化，请在 Codex 中核对。");return nil;}
            return message;
        }
        if([kind isEqual:@"client-discovery-request"]) {
            if(![self writePacket:@{@"type":@"client-discovery-response",@"requestId":ReplyString(message[@"requestId"]),@"response":@{@"canHandle":@NO}} mutation:NO error:error])return nil;
        } else if([kind isEqual:@"request"]) {
            if(![self writePacket:@{@"type":@"response",@"requestId":ReplyString(message[@"requestId"]),@"resultType":@"error",@"error":@"cofish-no-handler"} mutation:NO error:error])return nil;
        }
    }
    if(error)*error=ReplyError(2,@"连接超时。");return nil;
}
- (BOOL)prepare:(NSString *)path thread:(NSString *)thread host:(NSString *)host error:(NSError **)error {
    if(![[NSUUID alloc]initWithUUIDString:thread]||!host.length||host.length>512){if(error)*error=ReplyError(1,@"聊天地址无效。");return NO;}
    self.thread=thread;self.host=host;
    struct stat info,parent;NSString *directory=path.stringByDeletingLastPathComponent;
    if(lstat(path.fileSystemRepresentation,&info)||!S_ISSOCK(info.st_mode)||info.st_uid!=getuid()||(info.st_mode&0777)!=0600||
        lstat(directory.fileSystemRepresentation,&parent)||!S_ISDIR(parent.st_mode)||parent.st_uid!=getuid()||(parent.st_mode&0022)) {
        if(error)*error=ReplyError(1,@"未找到安全的 Codex 桌面连接，请先启动 Codex。");return NO;
    }
    struct sockaddr_un address={0};address.sun_family=AF_UNIX;
    NSData *pathData=[path dataUsingEncoding:NSUTF8StringEncoding];
    if(pathData.length>=sizeof(address.sun_path)){if(error)*error=ReplyError(1,@"Codex 数据目录路径过长，无法连接桌面通道。");return NO;}
    memcpy(address.sun_path,pathData.bytes,pathData.length);
    self.fd=socket(AF_UNIX,SOCK_STREAM,0);if(self.fd<0){if(error)*error=ReplyError(1,@"无法创建本地连接。");return NO;}
    int yes=1;setsockopt(self.fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof(yes));
    // Local connect is bounded as well; no starting a router if absent.
    int flags=fcntl(self.fd,F_GETFL,0);fcntl(self.fd,F_SETFL,flags|O_NONBLOCK);
    int connected=connect(self.fd,(struct sockaddr *)&address,sizeof(address));
    if(connected<0&&errno==EINPROGRESS){struct pollfd item={self.fd,POLLOUT,0};int ready=poll(&item,1,3000),status=0;socklen_t count=sizeof(status);connected=ready>0&&getsockopt(self.fd,SOL_SOCKET,SO_ERROR,&status,&count)==0&&status==0?0:-1;}
    if(connected<0){if(error)*error=ReplyError(1,@"无法连接 Codex，请确认桌面应用正在运行。");return NO;}
    uid_t uid;gid_t gid;
    if(getpeereid(self.fd,&uid,&gid)||uid!=getuid()||!FISH_REPLY_COMPATIBLE_PEER(self.fd)) {
        if(error)*error=ReplyError(1,@"此 Codex 版本尚未适配快捷发送，请使用“查看”继续。");return NO;
    }
    NSDictionary *initial=[self request:@"initialize" version:0 params:@{@"clientType":@"cofish"} target:nil mutation:NO error:error];
    self.client=ReplyString(ReplyDictionary(initial[@"result"])[@"clientId"]);
    if(![[NSUUID alloc]initWithUUIDString:self.client]){if(error&&!*error)*error=ReplyError(4,@"Codex 初始化失败。");return NO;}
    NSDictionary *owner=[self request:@"thread-owner-discovery" version:1 params:@{@"hostId":host,@"conversationId":thread} target:nil mutation:NO error:error];
    self.owner=ReplyString(owner[@"handledByClientId"]);
    if(![[NSUUID alloc]initWithUUIDString:self.owner]||[self.owner isEqual:self.client]||![ReplyDictionary(owner[@"result"])[@"supportsUntrustedAppInput"]isEqual:@YES]){
        if(error&&!*error)*error=ReplyError(5,@"此聊天暂不支持快捷发送，请先在 Codex 中打开。");return NO;
    }
    NSDictionary *read=[self request:@"thread-follower-read-model-settings" version:[host isEqual:@"local"]?1:2 params:@{@"conversationId":thread} target:self.owner mutation:NO error:error];
    NSDictionary *settings=ReplyDictionary(ReplyDictionary(read[@"result"])[@"settings"]);
    // Only route ordinary, resumed user chats. The desktop owner resolves the
    // exact active turn for steering; no stale snapshot/turn-ID guesses.
    if(![settings isKindOfClass:NSDictionary.class]||![settings[@"resumeState"]isEqual:@"resumed"]||
        ![settings[@"threadSource"]isEqual:@"user"]||![settings[@"mode"]isEqual:@"default"]) {
        if(error&&!*error)*error=ReplyError(5,@"请先在 Codex 中打开此聊天，再发送消息。");return NO;
    }
    return YES;
}
- (NSDictionary *)submit:(NSString *)text messageID:(NSString *)messageID error:(NSError **)error {
    if(!self.owner.length||!text.length||[text lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>65536||![[NSUUID alloc]initWithUUIDString:messageID]){if(error)*error=ReplyError(1,@"消息为空或超过 64 KB。");return nil;}
    NSArray *input=@[@{@"type":@"text",@"text":text,@"text_elements":@[]}];
    // Match the desktop's plain-text restore shape. Empty workspaceRoots asks
    // its existing owner to use the chat's own cwd/roots/collaboration settings.
    NSDictionary *restore=@{@"id":messageID,@"text":text,@"createdAt":@(NSDate.date.timeIntervalSince1970*1000),@"context":@{@"prompt":text,@"addedFiles":@[],@"fileAttachments":@[],@"imageAttachments":@[],@"ideContext":NSNull.null,@"workspaceRoots":@[]}};
    NSDictionary *steer=@{@"conversationId":self.thread,@"input":input,@"attachments":@[],@"clientUserMessageId":messageID,@"restoreMessage":restore};
    NSError *steerError=nil;
    NSDictionary *steered=[self request:@"thread-follower-steer-turn" version:[self.host isEqual:@"local"]?1:2 params:steer target:self.owner mutation:YES error:&steerError];
    if(steered) {
        NSDictionary *result=ReplyDictionary(steered[@"result"])[@"result"];
        NSString *turnID=ReplyString(ReplyDictionary(result)[@"turnId"]);
        if(!turnID.length){if(error)*error=ReplyError(4,@"Codex 返回了未知发送结果。");return nil;}
        return @{@"turn":@{@"id":turnID},@"delivery":@"steered"};
    }
    // One narrowly-defined mode change, matching desktop coordinator behavior:
    // start ONLY after its owner explicitly says steering had no active turn.
    // A disconnect, timeout, unknown error or invalid reply never resubmits.
    if(steerError.code!=7){if(error)*error=steerError;return nil;}
    NSDictionary *request=@{@"threadId":self.thread,@"clientUserMessageId":messageID,@"input":input};
    NSDictionary *params=@{@"conversationId":self.thread,@"turnStart":@{@"request":request,@"context":@{@"inheritThreadSettings":@YES,@"useUserMessageAdmission":@NO,@"restoreMessage":restore}}};
    NSDictionary *response=[self request:@"thread-follower-start-turn" version:[self.host isEqual:@"local"]?2:3 params:params target:self.owner mutation:YES error:error];
    id result=ReplyDictionary(response[@"result"])[@"result"];
    if(![result isKindOfClass:NSDictionary.class]||!ReplyString(ReplyDictionary(result[@"turn"])[@"id"]).length){if(error&&!*error)*error=ReplyError(4,@"Codex 返回了未知发送结果。");return nil;}
    return result;
}
@end

typedef void (^FishReplyCompletion)(BOOL accepted,BOOL unknown,NSString *detail);
typedef void (^FishReplySender)(NSString *thread,NSString *host,NSString *text,NSString *messageID,FishReplyCompletion completion);
static void ReplySend(NSString *thread,NSString *host,NSString *text,NSString *messageID,FishReplyCompletion completion) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{@autoreleasepool{
        NSError *error=nil;FishReplyConnection *connection=[FishReplyConnection new];
        BOOL ready=[connection prepare:ReplySocketPath() thread:thread host:host error:&error];
        NSDictionary *result=ready?[connection submit:text messageID:messageID error:&error]:nil;
        BOOL accepted=result!=nil,unknown=!accepted&&connection.mutationWritten;
        // Diagnostics contain no message text, title, paths or chat ID.
        NSLog(@"CoFish quick reply phase=%@ accepted=%d unknown=%d errorCode=%ld",connection.phase?:@"connect",accepted,unknown,(long)error.code);
        NSString *detail=accepted?@"已发送":(unknown?@"发送结果未确认。请先在 Codex 中查看，避免重复发送。":(error.localizedDescription?:@"无法发送，草稿已保留。"));
        dispatch_async(dispatch_get_main_queue(),^{completion(accepted,unknown,detail);});
    }});
}

// The composer is a child of its directory row, not a separate window.
@interface FishReplyTextView : NSTextView
@end
@implementation FishReplyTextView
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    if(!self.string.length&&!self.hasMarkedText){
        NSPoint origin=NSMakePoint(self.textContainerInset.width+self.textContainer.lineFragmentPadding,self.textContainerInset.height);
        [@"继续跟进" drawAtPoint:origin withAttributes:@{NSFontAttributeName:self.font?:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:NSColor.secondaryLabelColor}];
    }
}
@end
@interface FishReplyInputSurface : NSView
@end
@implementation FishReplyInputSurface
- (instancetype)initWithFrame:(NSRect)frame {
    if((self=[super initWithFrame:frame])){self.wantsLayer=YES;self.layer.cornerRadius=15;self.layer.cornerCurve=kCACornerCurveContinuous;}
    return self;
}
- (BOOL)wantsUpdateLayer {return YES;}
- (void)updateLayer {[self.effectiveAppearance performAsCurrentDrawingAppearance:^{self.layer.backgroundColor=[NSColor.textBackgroundColor colorWithAlphaComponent:.65].CGColor;self.layer.borderColor=NSColor.separatorColor.CGColor;self.layer.borderWidth=.5;}];}
- (void)viewDidChangeEffectiveAppearance {[super viewDidChangeEffectiveAppearance];self.needsDisplay=YES;}
@end
@interface FishReplyView : NSView
@property(nonatomic,strong) FishReplyInputSurface *inputSurface;
@property(nonatomic,strong) NSScrollView *scroll;
@property(nonatomic,strong) NSTextView *editor;
@property(nonatomic,strong) NSTextField *statusLabel;
@property(nonatomic,copy) NSString *measuredText,*measuredMessage;
@property(nonatomic) CGFloat measuredWidth,inputHeight,statusHeight,preferredHeight,textHeight;
- (CGFloat)heightForWidth:(CGFloat)width;
@end
@implementation FishReplyView
- (instancetype)initWithFrame:(NSRect)frame {
    if((self=[super initWithFrame:frame])){self.accessibilityElement=YES;self.accessibilityRole=NSAccessibilityGroupRole;self.accessibilityLabel=@"快捷发送消息";}
    return self;
}
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit=[super hitTest:point];return hit==self?nil:hit;
}
- (CGFloat)heightForWidth:(CGFloat)width {
    NSString *text=self.editor.string?:@"",*message=self.statusLabel.hidden?@"":self.statusLabel.stringValue;
    width=MAX(1,width);
    if(self.preferredHeight&&fabs(width-self.measuredWidth)<.01&&[text isEqual:self.measuredText]&&[message isEqual:self.measuredMessage])return self.preferredHeight;
    self.measuredWidth=width;self.measuredText=text;self.measuredMessage=message;
    // Use the same native text layout as NSTextView, including its trailing
    // empty line. This measures without touching the live editor/IME/undo state.
    NSTextStorage *storage=[[NSTextStorage alloc]initWithString:text attributes:@{NSFontAttributeName:self.editor.font}];
    NSLayoutManager *layout=[NSLayoutManager new];NSTextContainer *container=[[NSTextContainer alloc]initWithContainerSize:NSMakeSize(MAX(1,width-24),CGFLOAT_MAX)];
    container.lineFragmentPadding=self.editor.textContainer.lineFragmentPadding;
    [storage addLayoutManager:layout];[layout addTextContainer:container];[layout ensureLayoutForTextContainer:container];
    CGFloat used=NSHeight([layout usedRectForTextContainer:container]);
    if(layout.extraLineFragmentTextContainer==container)used=MAX(used,NSMaxY(layout.extraLineFragmentRect));
    self.textHeight=used;
    // Empty/whitespace-only drafts are visually one line, even if a previous
    // Return left blank lines. Preserve the exact draft; do not trim user input.
    BOOL hasContent=[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length>0;
    self.inputHeight=hasContent?MIN(108,MAX(30,ceil(used)+12)):30;self.statusHeight=0;
    if(message.length){
        NSRect rect=[message boundingRectWithSize:NSMakeSize(MAX(1,width-4),CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading attributes:@{NSFontAttributeName:self.statusLabel.font}];
        self.statusHeight=ceil(NSHeight(rect))+8;
    }
    // Preferred directory geometry includes its44pt context and4pt gap;
    // the actual view below the toolbar contains only input and feedback.
    self.preferredHeight=44+self.inputHeight+self.statusHeight+4;
    return self.preferredHeight;
}
- (void)layout {
    [super layout];CGFloat w=NSWidth(self.bounds);[self heightForWidth:w];
    self.inputSurface.frame=NSMakeRect(0,self.statusHeight,w,self.inputHeight);
    self.scroll.frame=NSMakeRect(12,0,MAX(1,w-24),self.inputHeight);
    // Center the actual native line box, not a guessed fixed top inset.
    // Placeholder drawing uses the same textContainerInset as the editor.
    CGFloat padding=MAX(6,(self.inputHeight-self.textHeight)/2);
    self.editor.textContainerInset=NSMakeSize(0,padding);
    self.editor.minSize=NSMakeSize(0,self.inputHeight);self.editor.maxSize=NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX);
    [self.editor setFrameSize:NSMakeSize(NSWidth(self.scroll.contentView.bounds),MAX(self.inputHeight,ceil(self.textHeight+2*padding)))];
    self.statusLabel.frame=NSMakeRect(2,0,MAX(1,w-4),MAX(0,self.statusHeight-6));
}
@end
@interface FishReplyDraft : NSObject
@property(nonatomic,copy) NSString *text,*messageID,*detail;
@property(nonatomic,strong) NSMutableSet<NSString *> *unconfirmed;
@property(nonatomic) BOOL pending;
@end
@implementation FishReplyDraft
- (instancetype)init {if((self=[super init])){_text=@"";_messageID=NSUUID.UUID.UUIDString;_unconfirmed=[NSMutableSet new];}return self;}
@end
@interface FishReplyController : NSObject<NSTextViewDelegate>
@property(nonatomic,strong) FishReplyView *view;
@property(nonatomic,strong) NSTextView *editor;
@property(nonatomic,strong) NSTextField *statusLabel;
@property(nonatomic,strong) NSMutableDictionary<NSString *,FishReplyDraft *> *drafts;
@property(nonatomic,strong) FishReplyDraft *draft;
@property(nonatomic,copy) NSString *thread,*host,*draftKey;
@property(nonatomic,copy) FishReplySender sender;
@property(nonatomic,copy) void (^onClose)(void),(^onAccepted)(void),(^onLayoutChange)(void);
@property(nonatomic) BOOL disposed,loadingDraft,canSend;
- (BOOL)selectThread:(NSString *)thread host:(NSString *)host title:(NSString *)title;
- (BOOL)handleKeyEquivalent:(NSEvent *)event;
- (void)send:(id)sender;
- (void)dispose;
@end
@implementation FishReplyController
- (instancetype)init {
    if(!(self=[super init]))return nil;
    self.drafts=[NSMutableDictionary new];self.sender=^(NSString *thread,NSString *host,NSString *text,NSString *messageID,FishReplyCompletion done){ReplySend(thread,host,text,messageID,done);};
    self.view=[[FishReplyView alloc]initWithFrame:NSMakeRect(0,0,352,78)];
    self.view.inputSurface=[FishReplyInputSurface new];[self.view addSubview:self.view.inputSurface];
    NSScrollView *scroll=[NSScrollView new];scroll.hasVerticalScroller=YES;scroll.borderType=NSNoBorder;scroll.autohidesScrollers=YES;scroll.scrollerStyle=NSScrollerStyleOverlay;scroll.drawsBackground=NO;
    self.editor=[[FishReplyTextView alloc]initWithFrame:NSMakeRect(0,0,328,30)];self.editor.richText=NO;self.editor.allowsUndo=YES;self.editor.font=[NSFont systemFontOfSize:13];self.editor.textContainerInset=NSMakeSize(0,6);self.editor.delegate=self;self.editor.drawsBackground=NO;
    self.editor.verticallyResizable=YES;self.editor.horizontallyResizable=NO;self.editor.autoresizingMask=NSViewWidthSizable;self.editor.textContainer.widthTracksTextView=YES;
    self.editor.accessibilityLabel=@"继续跟进";self.editor.accessibilityHelp=@"⌘ Return 发送，Return 换行";scroll.documentView=self.editor;self.view.editor=self.editor;self.view.scroll=scroll;[self.view.inputSurface addSubview:scroll];
    self.statusLabel=[NSTextField wrappingLabelWithString:@""];self.statusLabel.font=[NSFont systemFontOfSize:11];self.statusLabel.textColor=NSColor.systemRedColor;self.statusLabel.hidden=YES;self.view.statusLabel=self.statusLabel;[self.view addSubview:self.statusLabel];
    return self;
}
- (BOOL)selectThread:(NSString *)thread host:(NSString *)host title:(NSString *)title {
    if(self.disposed||!ReplyChatURL(thread,host))return NO;
    host=host.length?host:@"local";
    if(self.draft.pending&&(![thread isEqual:self.thread]||![host isEqual:self.host]))return NO;
    // Heartbeats and repeated opens must not reset selection, IME or undo.
    if([thread isEqual:self.thread]&&[host isEqual:self.host])return YES;
    if(self.draft)self.draft.text=self.editor.string;
    self.thread=thread;self.host=host;self.draftKey=[NSString stringWithFormat:@"%@/%@",self.host,thread];
    self.draft=self.drafts[self.draftKey];if(!self.draft){self.draft=[FishReplyDraft new];self.drafts[self.draftKey]=self.draft;}
    self.view.accessibilityLabel=[@"发送消息：" stringByAppendingString:title.length?title:@"Codex 聊天"];
    self.editor.string=self.draft.text;[self.editor.undoManager removeAllActions];self.loadingDraft=YES;[self updateControls];self.loadingDraft=NO;return YES;
}
- (void)updateControls {
    CGFloat previousHeight=self.view.preferredHeight;
    self.editor.editable=!self.draft.pending;self.editor.needsDisplay=YES;
    BOOL unconfirmed=[self.draft.unconfirmed containsObject:self.editor.string];
    self.canSend=!self.draft.pending&&[self.editor.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length&&[self.editor.string lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=65536&&!unconfirmed;
    NSString *message=self.draft.pending?@"正在发送…":(unconfirmed?@"结果未确认，请先到 Codex 核对，避免重复发送。":(self.draft.detail?:@""));
    self.statusLabel.stringValue=message;self.statusLabel.hidden=!message.length;self.statusLabel.textColor=self.draft.pending?NSColor.secondaryLabelColor:(unconfirmed?NSColor.systemOrangeColor:NSColor.systemRedColor);
    self.statusLabel.accessibilityValue=message;self.view.needsLayout=YES;
    CGFloat height=[self.view heightForWidth:NSWidth(self.view.bounds)];
    if(!self.loadingDraft&&fabs(height-previousHeight)>.5&&self.onLayoutChange)self.onLayoutChange();
}
- (void)textDidChange:(NSNotification *)note {
    if(![self.draft.text isEqual:self.editor.string]){self.draft.messageID=NSUUID.UUID.UUIDString;self.draft.detail=nil;}
    self.draft.text=self.editor.string;[self updateControls];
}
- (BOOL)textView:(NSTextView *)view doCommandBySelector:(SEL)command {
    if(command==@selector(cancelOperation:)){[self close:nil];return YES;}return NO;
}
- (BOOL)handleKeyEquivalent:(NSEvent *)event {
    if(self.disposed||!self.view.window||self.view.window.firstResponder!=self.editor)return NO;
    NSEventModifierFlags flags=event.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagOption|NSEventModifierFlagControl);
    NSString *key=event.charactersIgnoringModifiers.lowercaseString;
    if(flags==NSEventModifierFlagCommand&&([key isEqual:@"\r"]||[key isEqual:@"\n"])){[self send:nil];return YES;}
    if(flags!=NSEventModifierFlagCommand&&flags!=(NSEventModifierFlagCommand|NSEventModifierFlagShift))return NO;
    NSTextView *editor=self.editor;
    if([key isEqual:@"c"]&&flags==NSEventModifierFlagCommand){[editor copy:nil];return YES;}
    if(editor.editable){
        if([key isEqual:@"z"]){[editor breakUndoCoalescing];if(flags&NSEventModifierFlagShift){if(editor.undoManager.canRedo)[editor.undoManager redo];}else if(editor.undoManager.canUndo)[editor.undoManager undo];return YES;}
        if(flags==NSEventModifierFlagCommand){if([key isEqual:@"a"]){[editor selectAll:nil];return YES;}if([key isEqual:@"v"]){[editor paste:nil];return YES;}if([key isEqual:@"x"]){[editor cut:nil];return YES;}}
    }
    return NO;
}
- (void)close:(id)sender {if(self.onClose)self.onClose();}
- (void)send:(id)sender {
    [self updateControls];if(self.disposed||!self.canSend)return;
    FishReplyDraft *draft=self.draft;NSString *text=self.editor.string,*messageID=draft.messageID;
    draft.text=text;draft.pending=YES;[self updateControls];
    __weak FishReplyController *weak=self;
    self.sender(self.thread,self.host,text,messageID,^(BOOL accepted,BOOL unknown,NSString *detail){
        FishReplyController *self=weak;if(!self||self.disposed)return;
        draft.pending=NO;draft.detail=accepted?nil:detail;if(unknown)[draft.unconfirmed addObject:text];
        if(accepted){draft.text=@"";draft.messageID=NSUUID.UUID.UUIDString;}
        if(self.draft==draft){if(accepted){self.editor.string=draft.text;[self.editor.undoManager removeAllActions];}[self updateControls];if(accepted&&self.onAccepted)self.onAccepted();}
    });
}
- (void)dispose {self.disposed=YES;self.editor.delegate=nil;self.onClose=nil;self.onAccepted=nil;self.onLayoutChange=nil;[self.view removeFromSuperview];self.drafts=nil;self.draft=nil;}
@end
