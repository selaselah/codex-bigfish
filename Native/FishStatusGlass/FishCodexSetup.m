// Native first-run/settings UI. Only the explicit Connect action enables reads.
static NSString *CoFishSetupArgument(NSString *key) {
    NSArray *args=NSProcessInfo.processInfo.arguments;
    for(NSUInteger i=0;i+1<args.count;i++)if([args[i] isEqualToString:key])return args[i+1];
    return nil;
}
static NSString *CoFishSetupStateDirectory(void) {
    return CoFishSetupArgument(@"--cofish-state-dir") ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/LocalCompanions/BigFatBlueFish"];
}
static NSString *CoFishSetupPayload(void) {
    return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"CoFishCodex"];
}
typedef NS_ENUM(NSInteger,FishCodexConnectionState) {
    FishCodexDisconnected,
    FishCodexConnecting,
    FishCodexConnected,
    FishCodexConnectionError
};
static NSString *FishCodexConnectionSymbolName(FishCodexConnectionState state) {
    switch(state) {
        case FishCodexConnected:return @"checkmark.circle";
        case FishCodexConnecting:return @"arrow.triangle.2.circlepath.circle";
        case FishCodexConnectionError:return @"exclamationmark.circle";
        default:return @"minus.circle";
    }
}

// Grouped settings surfaces use system colors and macOS27 corner concentricity.
// Interactive controls remain standard AppKit buttons, including keyboard focus.
@interface FishSetupGroup : NSBox
@end
@implementation FishSetupGroup
- (instancetype)initWithFrame:(NSRect)frame {
    if(!(self=[super initWithFrame:frame]))return nil;
    self.boxType=NSBoxCustom;self.borderWidth=0;self.titlePosition=NSNoTitle;
    self.cornerRadius=16;self.fillColor=NSColor.controlBackgroundColor;self.contentViewMargins=NSZeroSize;
    return self;
}
- (NSViewCornerConfiguration *)cornerConfiguration API_AVAILABLE(macos(27.0)) {
    return [NSViewCornerConfiguration configurationWithUniformRadius:[NSViewCornerRadius containerConcentricRadiusWithMinimum:16]];
}
- (void)viewDidChangeEffectiveCornerRadii API_AVAILABLE(macos(27.0)) {
    [super viewDidChangeEffectiveCornerRadii];
    self.cornerRadius=MAX(16,self.effectiveCornerRadii.topLeft);
}
@end

@interface FishCodexSetupController : NSObject<NSWindowDelegate>
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,copy) NSString *stateDirectory,*payload,*codexHome,*legacyHome,*lastError,*runID,*busyTitle;
@property(nonatomic,strong) NSMutableDictionary *preferences;
@property(nonatomic,strong) NSTextField *statusLabel,*detailLabel,*pathLabel;
@property(nonatomic,strong) NSImageView *statusImage;
@property(nonatomic,strong) NSStackView *contentStack,*controlActions;
@property(nonatomic,strong) FishSetupGroup *pathGroup,*connectionGroup;
@property(nonatomic,strong) NSButton *connectButton,*disconnectButton,*refreshButton,*pathButton;
@property(nonatomic,strong) NSTask *observer;
@property(nonatomic,strong) NSFileHandle *logHandle;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic) BOOL started,busy,disposed,observerReady;
@property(nonatomic) NSTimeInterval observerStartedAt;
- (instancetype)initWithStateDirectory:(NSString *)state payload:(NSString *)payload codexHome:(NSString *)home legacyHome:(NSString *)legacyHome;
- (void)start;
- (void)show;
- (void)refresh;
- (BOOL)isConnected;
- (FishCodexConnectionState)connectionState;
- (void)connect:(id)sender;
- (void)disconnect:(id)sender;
- (void)dispose;
@end

@implementation FishCodexSetupController
- (instancetype)initWithStateDirectory:(NSString *)state payload:(NSString *)payload codexHome:(NSString *)home legacyHome:(NSString *)legacyHome {
    if(!(self=[super init]))return nil;
    self.stateDirectory=state;self.payload=payload;self.legacyHome=legacyHome;
    NSData *data=[NSData dataWithContentsOfFile:[state stringByAppendingPathComponent:@"cofish-integration.json"]];
    id saved=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    self.preferences=[saved isKindOfClass:NSDictionary.class] ? [saved mutableCopy] : [NSMutableDictionary new];
    self.codexHome=[self.preferences[@"codex_home"] isKindOfClass:NSString.class] ? self.preferences[@"codex_home"] : home;
    return self;
}
- (NSString *)legacyPath { return [self.legacyHome stringByAppendingPathComponent:@"Library/LaunchAgents/local.desktop.bigfatbluefish.codex-observer.plist"]; }
- (BOOL)legacyInstalled { return [NSFileManager.defaultManager fileExistsAtPath:self.legacyPath]; }
- (BOOL)runtimeAvailable {
    return [NSFileManager.defaultManager isExecutableFileAtPath:[self.payload stringByAppendingPathComponent:@"python/bin/python3"]] &&
        [NSFileManager.defaultManager fileExistsAtPath:[self.payload stringByAppendingPathComponent:@"service.py"]];
}
- (BOOL)sourceAvailable {
    BOOL directory=NO;
    return [NSFileManager.defaultManager fileExistsAtPath:self.codexHome isDirectory:&directory] && directory &&
        [NSFileManager.defaultManager isReadableFileAtPath:self.codexHome];
}
- (void)save {
    [NSFileManager.defaultManager createDirectoryAtPath:self.stateDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    self.preferences[@"codex_home"]=self.codexHome ?: @"";
    NSData *data=[NSJSONSerialization dataWithJSONObject:self.preferences options:0 error:nil];
    NSString *path=[self.stateDirectory stringByAppendingPathComponent:@"cofish-integration.json"];
    if(![data writeToFile:path options:NSDataWritingAtomic error:nil])self.lastError=@"无法保存接入设置，请检查本机目录权限。";
    [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:path error:nil];
}
- (void)start {
    if(self.started||self.disposed)return;self.started=YES;
    if([self.preferences[@"enabled"] isEqual:@YES])[self connect:nil];
    if(![self.preferences[@"onboarding_seen"] isEqual:@YES])[self show];
}
- (NSTextField *)label:(NSString *)text size:(CGFloat)size {
    NSTextField *label=[NSTextField wrappingLabelWithString:text];label.font=[NSFont systemFontOfSize:size];label.selectable=YES;return label;
}
- (NSImageView *)symbol:(NSString *)name size:(CGFloat)size {
    NSImageView *view=[NSImageView new];
    view.image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    view.symbolConfiguration=[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightRegular];
    view.contentTintColor=NSColor.secondaryLabelColor;view.translatesAutoresizingMaskIntoConstraints=NO;
    [NSLayoutConstraint activateConstraints:@[[view.widthAnchor constraintEqualToConstant:size+4],[view.heightAnchor constraintEqualToConstant:size+4]]];return view;
}
- (FishSetupGroup *)group:(NSView *)content inset:(CGFloat)inset {
    FishSetupGroup *group=[FishSetupGroup new];content.translatesAutoresizingMaskIntoConstraints=NO;
    [group.contentView addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:group.contentView.leadingAnchor constant:inset],
        [content.trailingAnchor constraintEqualToAnchor:group.contentView.trailingAnchor constant:-inset],
        [content.topAnchor constraintEqualToAnchor:group.contentView.topAnchor constant:inset],
        [content.bottomAnchor constraintEqualToAnchor:group.contentView.bottomAnchor constant:-inset]]];return group;
}
- (NSStackView *)assurance:(NSString *)text symbol:(NSString *)name {
    NSTextField *label=[self label:text size:11];label.textColor=NSColor.secondaryLabelColor;
    NSStackView *row=[NSStackView stackViewWithViews:@[[self symbol:name size:13],label]];
    row.orientation=NSUserInterfaceLayoutOrientationHorizontal;row.alignment=NSLayoutAttributeCenterY;row.spacing=9;return row;
}
- (void)show {
    if(self.disposed)return;
    if(!self.window) {
        NSWindow *window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,500,320) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        window.title=@"连接 Codex";window.releasedWhenClosed=NO;window.level=NSNormalWindowLevel;window.delegate=self;
        window.titlebarAppearsTransparent=YES;window.toolbarStyle=NSWindowToolbarStyleUnified;
        window.backgroundColor=NSColor.windowBackgroundColor;window.movableByWindowBackground=YES;window.autorecalculatesKeyViewLoop=YES;
        NSImageView *icon=[NSImageView new];icon.image=NSApp.applicationIconImage ?: [NSImage imageWithSystemSymbolName:@"link" accessibilityDescription:nil];icon.imageScaling=NSImageScaleProportionallyUpOrDown;icon.translatesAutoresizingMaskIntoConstraints=NO;
        [NSLayoutConstraint activateConstraints:@[[icon.widthAnchor constraintEqualToConstant:52],[icon.heightAnchor constraintEqualToConstant:52]]];
        NSTextField *title=[self label:@"连接 Codex" size:22];title.font=[NSFont systemFontOfSize:22 weight:NSFontWeightSemibold];
        NSTextField *intro=[self label:@"读取 Codex 状态，联动任务与已读通知。" size:12];intro.textColor=NSColor.secondaryLabelColor;
        NSStackView *heading=[NSStackView stackViewWithViews:@[title,intro]];heading.orientation=NSUserInterfaceLayoutOrientationVertical;heading.alignment=NSLayoutAttributeLeading;heading.spacing=5;
        NSStackView *header=[NSStackView stackViewWithViews:@[icon,heading]];header.orientation=NSUserInterfaceLayoutOrientationHorizontal;header.alignment=NSLayoutAttributeCenterY;header.spacing=16;

        NSTextField *pathTitle=[self label:@"Codex 数据位置" size:11];pathTitle.textColor=NSColor.secondaryLabelColor;
        self.pathLabel=[NSTextField labelWithString:@""];self.pathLabel.font=[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];self.pathLabel.lineBreakMode=NSLineBreakByTruncatingMiddle;self.pathLabel.selectable=YES;
        self.pathButton=[NSButton buttonWithTitle:@"更改…" target:self action:@selector(choosePath:)];self.pathButton.bezelStyle=NSBezelStylePush;self.pathButton.accessibilityLabel=@"更改 Codex 数据位置";
        [self.pathLabel setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];[self.pathLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];[self.pathButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSStackView *path=[NSStackView stackViewWithViews:@[[self symbol:@"folder" size:15],self.pathLabel,self.pathButton]];path.orientation=NSUserInterfaceLayoutOrientationHorizontal;path.distribution=NSStackViewDistributionFill;path.alignment=NSLayoutAttributeCenterY;path.spacing=10;
        NSStackView *pathContent=[NSStackView stackViewWithViews:@[pathTitle,path]];pathContent.orientation=NSUserInterfaceLayoutOrientationVertical;pathContent.alignment=NSLayoutAttributeLeading;pathContent.spacing=7;
        [path.widthAnchor constraintEqualToAnchor:pathContent.widthAnchor].active=YES;
        self.pathGroup=[self group:pathContent inset:16];

        self.statusLabel=[NSTextField labelWithString:@"未连接"];self.statusLabel.font=[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        self.statusImage=[self symbol:@"circle.dotted" size:15];
        self.connectButton=[NSButton buttonWithTitle:@"连接" target:self action:@selector(connect:)];self.connectButton.bezelStyle=NSBezelStylePush;
        self.disconnectButton=[NSButton buttonWithTitle:@"断开" target:self action:@selector(disconnect:)];self.disconnectButton.bezelStyle=NSBezelStylePush;
        self.refreshButton=[NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"刷新状态"] target:self action:@selector(refreshAction:)];self.refreshButton.title=@"";self.refreshButton.bezelStyle=NSBezelStyleCircular;self.refreshButton.imagePosition=NSImageOnly;self.refreshButton.toolTip=@"刷新状态";self.refreshButton.accessibilityLabel=@"刷新状态";
        self.controlActions=[NSStackView stackViewWithViews:@[self.connectButton,self.disconnectButton,self.refreshButton]];self.controlActions.orientation=NSUserInterfaceLayoutOrientationHorizontal;self.controlActions.alignment=NSLayoutAttributeCenterY;self.controlActions.spacing=10;
        NSView *spacer=[NSView new];[spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        NSStackView *control=[NSStackView stackViewWithViews:@[self.statusImage,self.statusLabel,spacer,self.controlActions]];control.orientation=NSUserInterfaceLayoutOrientationHorizontal;control.alignment=NSLayoutAttributeCenterY;control.spacing=9;
        [self.statusLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self.connectButton.widthAnchor constraintGreaterThanOrEqualToConstant:64].active=YES;[self.disconnectButton.widthAnchor constraintGreaterThanOrEqualToConstant:64].active=YES;
        self.detailLabel=[self label:@"" size:11];self.detailLabel.textColor=NSColor.secondaryLabelColor;
        NSStackView *connection=[NSStackView stackViewWithViews:@[control,self.detailLabel]];connection.orientation=NSUserInterfaceLayoutOrientationVertical;connection.alignment=NSLayoutAttributeLeading;connection.spacing=10;
        [control.widthAnchor constraintEqualToAnchor:connection.widthAnchor].active=YES;[self.detailLabel.widthAnchor constraintEqualToAnchor:connection.widthAnchor].active=YES;
        self.connectionGroup=[self group:connection inset:16];

        NSStackView *assurances=[NSStackView stackViewWithViews:@[
            [self assurance:@"读取内容仅在本机处理，不上传。" symbol:@"lock.shield"],
            [self assurance:@"退出 CoFish 即断开，停止后台资源占用。" symbol:@"power"]]];
        assurances.orientation=NSUserInterfaceLayoutOrientationVertical;assurances.alignment=NSLayoutAttributeLeading;assurances.spacing=9;
        NSStackView *content=[NSStackView stackViewWithViews:@[header,assurances,self.pathGroup,self.connectionGroup]];
        content.orientation=NSUserInterfaceLayoutOrientationVertical;content.alignment=NSLayoutAttributeLeading;content.spacing=20;content.translatesAutoresizingMaskIntoConstraints=NO;[content setCustomSpacing:12 afterView:header];[content setCustomSpacing:12 afterView:self.pathGroup];
        [window.contentView addSubview:content];[NSLayoutConstraint activateConstraints:@[
            [content.leadingAnchor constraintEqualToAnchor:window.contentView.leadingAnchor constant:24],
            [content.trailingAnchor constraintEqualToAnchor:window.contentView.trailingAnchor constant:-24],
            [content.topAnchor constraintEqualToAnchor:window.contentView.topAnchor constant:20],
            [content.bottomAnchor constraintLessThanOrEqualToAnchor:window.contentView.bottomAnchor constant:-20],
            [self.pathGroup.widthAnchor constraintEqualToAnchor:content.widthAnchor],
            [self.connectionGroup.widthAnchor constraintEqualToAnchor:content.widthAnchor]]];
        self.contentStack=content;self.window=window;[window center];
    }
    self.preferences[@"onboarding_seen"]=@YES;[self save];[self refresh];
    [self.timer invalidate];__weak typeof(self) weakSelf=self;
    self.timer=[NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer){[weakSelf refresh];}];
    if(NSApp.activationPolicy!=NSApplicationActivationPolicyProhibited)[NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];
}
- (void)refreshAction:(id)sender { [self refresh]; }
- (BOOL)isConnected {
    if(self.disposed||self.busy||self.lastError.length||!self.observer.running)return NO;
    NSData *data=[NSData dataWithContentsOfFile:[self.stateDirectory stringByAppendingPathComponent:@"codex-observer.json"]];
    NSDictionary *heartbeat=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSTimeInterval age=[heartbeat isKindOfClass:NSDictionary.class]&&[heartbeat[@"updated_at"] isKindOfClass:NSNumber.class] ? NSDate.date.timeIntervalSince1970-[heartbeat[@"updated_at"] doubleValue] : -1;
    return [heartbeat isKindOfClass:NSDictionary.class]&&[heartbeat[@"status"] isEqual:@"running"]&&[heartbeat[@"run_id"] isKindOfClass:NSString.class]&&[heartbeat[@"pid"] isKindOfClass:NSNumber.class]&&[heartbeat[@"run_id"] isEqualToString:self.runID]&&[heartbeat[@"pid"] intValue]==self.observer.processIdentifier&&age>=0&&age<8;
}
- (FishCodexConnectionState)connectionState {
    if(self.disposed)return FishCodexDisconnected;
    if(self.busy)return FishCodexConnecting;
    if(self.lastError.length||!self.runtimeAvailable||!self.sourceAvailable)return FishCodexConnectionError;
    if(!self.observer.running)return FishCodexDisconnected;
    if(self.isConnected){self.observerReady=YES;return FishCodexConnected;}
    // A newly launched reader needs time to write its matching heartbeat.
    // After that grace period, stale/missing/wrong-owner data is an error.
    NSTimeInterval age=NSProcessInfo.processInfo.systemUptime-self.observerStartedAt;
    return !self.observerReady&&self.observerStartedAt>0&&age>=0&&age<8 ? FishCodexConnecting : FishCodexConnectionError;
}
- (void)refresh {
    if(!self.window)return;
    BOOL runtime=self.runtimeAvailable,source=self.sourceAvailable,legacy=self.legacyInstalled,running=self.observer.running;
    self.pathLabel.stringValue=[self.codexHome stringByAbbreviatingWithTildeInPath] ?: @"";
    self.pathLabel.accessibilityValue=self.codexHome;self.pathLabel.toolTip=self.codexHome;
    NSString *title=@"未连接",*detail=@"";BOOL healthy=NO;
    if(self.busy)title=self.busyTitle ?: @"正在处理…";
    else if(self.lastError.length){title=@"连接异常";detail=self.lastError;}
    else if(!runtime){title=@"组件缺失";detail=@"请重新获取完整 CoFish 应用。";}
    else if(running) {
        healthy=self.connectionState==FishCodexConnected;
        title=healthy ? @"已连接" : @"正在连接…";
        if(!healthy&&self.connectionState==FishCodexConnectionError) {
            title=@"连接异常";detail=source ? @"监听器状态未及时更新，请断开后重新连接。" : @"Codex 数据位置不可用，请检查目录后重新连接。";
        }
    } else if(!source){title=@"路径不可用";detail=@"请更改 Codex 数据位置，或先启动 Codex。";}
    else if(legacy){title=@"待迁移";detail=@"连接时将自动切换到内置接入。";}
    self.statusLabel.stringValue=title;self.detailLabel.stringValue=detail;self.detailLabel.hidden=!detail.length;
    // Reserve extra height only while an actionable inline explanation is shown.
    CGFloat height=detail.length ? 350:320;
    if(self.window.contentView.frame.size.height!=height)[self.window setContentSize:NSMakeSize(500,height)];
    self.statusImage.image=[NSImage imageWithSystemSymbolName:healthy ? @"checkmark.circle.fill" : detail.length ? @"exclamationmark.circle" : @"circle.dotted" accessibilityDescription:nil];
    self.statusImage.contentTintColor=healthy ? NSColor.systemGreenColor : detail.length ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
    // Exactly one connection action: healthy/starting owned reader -> Disconnect.
    BOOL disconnect=running;
    // A legacy service is migrated via Connect, so its old process is not orphaned.
    if(legacy&&!running)disconnect=NO;
    self.connectButton.hidden=disconnect;self.disconnectButton.hidden=!disconnect;
    self.connectButton.keyEquivalent=disconnect ? @"" : @"\r";
    self.connectButton.enabled=!self.busy&&runtime&&source;self.disconnectButton.enabled=!self.busy;
    self.pathButton.enabled=!self.busy;self.refreshButton.enabled=!self.busy;
}
- (NSTask *)pythonTask:(NSArray<NSString *> *)arguments {
    NSTask *task=[NSTask new];task.executableURL=[NSURL fileURLWithPath:[self.payload stringByAppendingPathComponent:@"python/bin/python3"]];
    task.arguments=[@[@"-I",@"-B",[self.payload stringByAppendingPathComponent:@"service.py"]] arrayByAddingObjectsFromArray:arguments];
    task.currentDirectoryURL=[NSURL fileURLWithPath:self.payload];
    NSMutableDictionary *environment=[NSProcessInfo.processInfo.environment mutableCopy];environment[@"PATH"]=@"/usr/bin:/bin";[environment removeObjectForKey:@"PYTHONHOME"];[environment removeObjectForKey:@"PYTHONPATH"];task.environment=environment;
    return task;
}
- (void)stopObserver:(void (^)(BOOL))completion {
    NSTask *task=self.observer;
    if(!task.running){self.observer=nil;[self.logHandle closeFile];self.logHandle=nil;if(completion)completion(YES);return;}
    task.terminationHandler=nil;[task terminate];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        for(int i=0;i<60&&task.running;i++)[NSThread sleepForTimeInterval:.05];
        BOOL stopped=!task.running;
        dispatch_async(dispatch_get_main_queue(),^{
            if(stopped&&self.observer==task){self.observer=nil;[self.logHandle closeFile];self.logHandle=nil;}
            if(completion)completion(stopped);
        });
    });
}
- (void)retireLegacy:(void (^)(BOOL))completion {
    if(!self.legacyInstalled){completion(YES);return;}
    NSTask *task=[self pythonTask:@[@"migrate",@"--state-dir",self.stateDirectory,@"--home",self.legacyHome]];
    NSPipe *output=[NSPipe pipe];task.standardOutput=output;task.standardError=output;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        NSError *error=nil;BOOL launched=[task launchAndReturnError:&error];if(launched)[task waitUntilExit];
        NSData *data=[output.fileHandleForReading readDataToEndOfFile];
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.disposed)return;
            BOOL success=launched&&task.terminationStatus==0;
            if(!success)self.lastError=@"旧接入未能安全迁移，配置已保留。请检查日志后重试。";
            if(data.length)NSLog(@"CoFish observer migration: %@",[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]);
            completion(success);
        });
    });
}
- (void)launchObserver {
    if(self.disposed)return;
    [NSFileManager.defaultManager createDirectoryAtPath:self.stateDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path=[self.stateDirectory stringByAppendingPathComponent:@"cofish-observer.log"];
    if(![NSFileManager.defaultManager fileExistsAtPath:path])[NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:@{NSFilePosixPermissions:@0600}];
    self.logHandle=[NSFileHandle fileHandleForWritingAtPath:path];[self.logHandle seekToEndOfFile];
    self.runID=NSUUID.UUID.UUIDString;
    NSTask *task=[self pythonTask:@[@"run",@"--state-dir",self.stateDirectory,@"--codex-home",self.codexHome,@"--run-id",self.runID,@"--parent-pid",@(NSProcessInfo.processInfo.processIdentifier).stringValue]];
    task.standardOutput=self.logHandle;task.standardError=self.logHandle;
    __weak typeof(self) weakSelf=self;
    task.terminationHandler=^(NSTask *ended){dispatch_async(dispatch_get_main_queue(),^{
        FishCodexSetupController *owner=weakSelf;if(!owner||owner.disposed||owner.observer!=ended)return;
        owner.observer=nil;[owner.logHandle closeFile];owner.logHandle=nil;owner.lastError=@"监听器已停止。请检查目录权限，或点“连接 Codex”重试；诊断记录在本机 cofish-observer.log。";[owner refresh];
    });};
    NSError *error=nil;BOOL launched=[task launchAndReturnError:&error];self.busy=NO;
    if(launched){self.observer=task;self.observerStartedAt=NSProcessInfo.processInfo.systemUptime;self.observerReady=NO;self.preferences[@"enabled"]=@YES;[self save];}
    else self.lastError=@"内置监听器无法启动。请重新获取完整应用，或检查应用和本机目录权限。";
    [self refresh];
}
- (void)connect:(id)sender {
    if(self.busy||self.disposed)return;
    if(!self.runtimeAvailable||!self.sourceAvailable){self.lastError=@"请先检查内置组件和 Codex 目录。";[self refresh];return;}
    self.busyTitle=@"正在连接…";self.busy=YES;self.lastError=nil;[self refresh];
    [self stopObserver:^(BOOL stopped){
        if(self.disposed)return;
        if(!stopped){self.busy=NO;self.lastError=@"旧监听器尚未停止，请稍后重试。";[self refresh];return;}
        [self retireLegacy:^(BOOL retired){if(retired)[self launchObserver];else{self.busy=NO;[self refresh];}}];
    }];
}
- (void)disconnect:(id)sender {
    if(self.busy||self.disposed)return;self.busyTitle=@"正在断开…";self.busy=YES;[self refresh];
    [self stopObserver:^(BOOL stopped){
        if(self.disposed)return;
        [self retireLegacy:^(BOOL retired){self.busy=NO;
            if(stopped&&retired){self.preferences[@"enabled"]=@NO;self.lastError=nil;[self save];}
            else self.lastError=@"接入尚未完全停止，请重试。";
            [self refresh];
        }];
    }];
}
- (void)choosePath:(id)sender {
    NSOpenPanel *panel=[NSOpenPanel openPanel];panel.canChooseFiles=NO;panel.canChooseDirectories=YES;panel.allowsMultipleSelection=NO;panel.canCreateDirectories=NO;panel.showsHiddenFiles=YES;panel.message=@"选择 Codex 的本机数据目录（通常是 ~/.codex）。";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response){
        if(response!=NSModalResponseOK)return;
        [self stopObserver:^(BOOL stopped){if(!stopped)return;self.codexHome=panel.URL.path;self.preferences[@"enabled"]=@NO;self.lastError=nil;[self save];[self refresh];}];
    }];
}
- (void)windowWillClose:(NSNotification *)notification { [self.timer invalidate];self.timer=nil; }
- (void)dispose {
    self.disposed=YES;[self.timer invalidate];self.timer=nil;
    self.observer.terminationHandler=nil;if(self.observer.running)[self.observer terminate];self.observer=nil;
    self.window.delegate=nil;[self.window close];self.window=nil;[self.logHandle closeFile];self.logHandle=nil;
}
@end
