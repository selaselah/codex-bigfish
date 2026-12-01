// A staged, transparent-only form. Toggles never change networking themselves.
@interface FishCodexProxyController : NSObject<NSWindowDelegate,NSTextFieldDelegate>
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,copy) NSString *rootDirectory;
@property(nonatomic,strong) NSArray<FishCodexProxyLauncher *> *launchers;
@property(nonatomic,copy) NSArray<NSSwitch *> *applicationToggles;
@property(nonatomic,copy) NSArray<NSTextField *> *appLabels;
@property(nonatomic,copy) NSArray<NSTextField *> *appStatusLabels;
@property(nonatomic,copy) NSArray<NSImageView *> *appStatusImages;
@property(nonatomic,copy) NSArray<NSControl *> *pathControls;
@property(nonatomic,strong) FishTransparentProxyClient *transparent;
@property(nonatomic,strong) NSTextField *proxyField,*feedbackLabel,*statusLabel;
@property(nonatomic,strong) NSImageView *statusImage;
@property(nonatomic,strong) NSPopUpButton *readButton,*candidates;
@property(nonatomic,strong) NSButton *testButton,*applyButton,*refreshButton,*authorizeButton;
@property(nonatomic,strong) id appLaunchObserver,appTerminateObserver;
@property(nonatomic,copy) NSArray<NSString *> *discovered;
@property(nonatomic,copy) NSDictionary *savedConfiguration,*pendingApply;
@property(nonatomic,copy) NSString *feedback;
@property(nonatomic) BOOL probing,feedbackError,edited,loadedLive,disposed;
@property(nonatomic) NSUInteger probeGeneration;
@property(nonatomic,copy) NSDictionary *(^systemProxySettings)(void);
@property(nonatomic,copy) NSArray<NSString *> *(^discovery)(NSArray<NSNumber *> *);
@property(nonatomic,copy) BOOL (^protocolProbe)(NSURL *);
- (instancetype)initWithDirectory:(NSString *)directory;
- (void)show;
- (void)refresh;
- (void)readSystemProxy:(id)sender;
- (void)detectProxies:(id)sender;
- (void)testProxy:(id)sender;
- (void)applyProxy:(id)sender;
- (void)dispose;
@end
@implementation FishCodexProxyController
- (instancetype)initWithDirectory:(NSString *)directory {
    if(!(self=[super init]))return nil;self.rootDirectory=directory;
    NSMutableArray *launchers=[NSMutableArray new];
    for(NSInteger i=0;i<3;i++) {
        NSString *path=i?[directory stringByAppendingPathComponent:i==1?@"antigravity":@"claude-desktop"]:directory;
        [launchers addObject:[[FishCodexProxyLauncher alloc]initWithDirectory:path identifier:ProxyApplicationIDs()[i] name:ProxyApplicationNames()[i]]];
    }
    self.launchers=launchers;NSMutableDictionary *saved=[ProxyReadJSON(self.settingsPath)mutableCopy];
    if(!saved.count) {
        NSDictionary *legacy=self.launchers[0].configuration;NSString *endpoint=nil;
        for(NSString *key in @[@"all_proxy",@"http_proxy",@"https_proxy"])if((endpoint=TransparentLocalEndpoint(legacy[key]?:@"",nil).absoluteString))break;
        id scope=ProxyReadJSON([directory stringByAppendingPathComponent:@"application-scope.json"])[@"applications"];
        saved=[@{@"proxy_url":endpoint?:@"socks5://127.0.0.1:7897",@"applications":[scope isKindOfClass:NSArray.class]?scope:@[ProxyApplicationIDs()[0]]}mutableCopy];
    }
    if(![saved[@"proxy_url"]isKindOfClass:NSString.class])saved[@"proxy_url"]=@"socks5://127.0.0.1:7897";
    if(![saved[@"applications"]isKindOfClass:NSArray.class])saved[@"applications"]=@[ProxyApplicationIDs()[0]];
    NSDictionary *paths=[saved[@"application_paths"]isKindOfClass:NSDictionary.class]?saved[@"application_paths"]:@{};
    for(NSInteger i=0;i<3;i++){id path=paths[ProxyApplicationIDs()[i]];if([path isKindOfClass:NSString.class]&&[path length])self.launchers[i].configuration[@"app_path"]=path;}
    self.savedConfiguration=saved;self.transparent=[FishTransparentProxyClient new];
    self.systemProxySettings=^NSDictionary *{return CFBridgingRelease(CFNetworkCopySystemProxySettings())?:@{};};
    self.discovery=^NSArray *(NSArray *ports){return DiscoverLocalProxies(ports);};self.protocolProbe=^BOOL(NSURL *url){return ProbeLocalEndpoint(url);};
    __weak typeof(self) weakSelf=self;self.transparent.changed=^{[weakSelf refresh];};return self;
}
- (NSString *)settingsPath {return [self.rootDirectory stringByAppendingPathComponent:@"transparent-configuration.json"];}
- (NSView *)spacer {NSView *view=[NSView new];[view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];return view;}
- (NSStackView *)row:(NSArray<NSView *> *)views {NSStackView *row=[NSStackView stackViewWithViews:views];row.orientation=NSUserInterfaceLayoutOrientationHorizontal;row.alignment=NSLayoutAttributeCenterY;row.spacing=10;return row;}
- (NSButton *)button:(NSString *)title action:(SEL)action {NSButton *button=[NSButton buttonWithTitle:title target:self action:action];button.bezelStyle=NSBezelStyleRounded;return button;}
- (FishSetupGroup *)group:(NSView *)view {
    FishSetupGroup *group=[FishSetupGroup new];view.translatesAutoresizingMaskIntoConstraints=NO;[group.contentView addSubview:view];
    [NSLayoutConstraint activateConstraints:@[[view.leadingAnchor constraintEqualToAnchor:group.contentView.leadingAnchor constant:16],[view.trailingAnchor constraintEqualToAnchor:group.contentView.trailingAnchor constant:-16],[view.topAnchor constraintEqualToAnchor:group.contentView.topAnchor constant:14],[view.bottomAnchor constraintEqualToAnchor:group.contentView.bottomAnchor constant:-14]]];return group;
}
- (void)show {
    if(self.disposed)return;self.feedback=nil;
    if(!self.window) {
        self.window=[[FishProxyWindow alloc]initWithContentRect:NSMakeRect(0,0,540,500) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        self.window.title=FishProxyDisplayName;self.window.releasedWhenClosed=NO;self.window.delegate=self;self.window.hidesOnDeactivate=NO;self.window.titlebarAppearsTransparent=YES;self.window.backgroundColor=NSColor.windowBackgroundColor;
        NSMutableArray *sections=[NSMutableArray new],*toggles=[NSMutableArray new],*labels=[NSMutableArray new],*pathControls=[NSMutableArray new],*statusLabels=[NSMutableArray new],*statusImages=[NSMutableArray new];
        for(NSInteger i=0;i<3;i++) {
            NSTextField *title=[NSTextField labelWithString:ProxyApplicationNames()[i]];title.font=[NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
            NSSwitch *toggle=[NSSwitch new];toggle.tag=i;toggle.target=self;toggle.action=@selector(editScope:);toggle.accessibilityLabel=[ProxyApplicationNames()[i]stringByAppendingString:@" 透明代理"];
            toggle.state=[self.savedConfiguration[@"applications"]containsObject:ProxyApplicationIDs()[i]]?NSControlStateValueOn:NSControlStateValueOff;[toggles addObject:toggle];
            NSStackView *header=[self row:@[title,[self spacer],toggle]];
            NSTextField *label=[NSTextField labelWithString:@""];label.font=[NSFont systemFontOfSize:11];label.textColor=NSColor.secondaryLabelColor;label.lineBreakMode=NSLineBreakByTruncatingMiddle;[labels addObject:label];
            NSButton *choose=[self button:@"更改…" action:@selector(chooseApp:)],*find=[self button:@"自动查找" action:@selector(findApp:)];choose.tag=find.tag=i;[pathControls addObjectsFromArray:@[choose,find]];
            NSStackView *location=[self row:@[label,[self spacer],choose,find]];
            NSImageView *statusImage=[NSImageView new];statusImage.accessibilityElement=NO;statusImage.accessibilityHidden=YES;[statusImage.widthAnchor constraintEqualToConstant:12].active=YES;[statusImage.heightAnchor constraintEqualToConstant:12].active=YES;[statusImages addObject:statusImage];
            NSTextField *statusLabel=[NSTextField wrappingLabelWithString:@""];statusLabel.font=[NSFont systemFontOfSize:12];statusLabel.maximumNumberOfLines=3;[statusLabels addObject:statusLabel];
            NSStackView *status=[self row:@[statusImage,statusLabel]];
            NSStackView *body=[NSStackView stackViewWithViews:@[header,location,status]];body.orientation=NSUserInterfaceLayoutOrientationVertical;body.alignment=NSLayoutAttributeLeading;body.spacing=6;
            [header.widthAnchor constraintEqualToAnchor:body.widthAnchor].active=YES;[location.widthAnchor constraintEqualToAnchor:body.widthAnchor].active=YES;
            [status.widthAnchor constraintEqualToAnchor:body.widthAnchor].active=YES;[statusLabel.widthAnchor constraintEqualToAnchor:body.widthAnchor constant:-22].active=YES;
            [label.widthAnchor constraintLessThanOrEqualToConstant:270].active=YES;[label setContentCompressionResistancePriority:250 forOrientation:NSLayoutConstraintOrientationHorizontal];
            [sections addObject:[self group:body]];
        }
        self.applicationToggles=toggles;self.appLabels=labels;self.pathControls=pathControls;self.appStatusLabels=statusLabels;self.appStatusImages=statusImages;
        NSTextField *address=[NSTextField labelWithString:@"代理地址"];address.font=[NSFont systemFontOfSize:12];
        self.proxyField=[NSTextField textFieldWithString:self.savedConfiguration[@"proxy_url"]];self.proxyField.font=[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];self.proxyField.delegate=self;self.proxyField.accessibilityLabel=@"代理地址";self.proxyField.placeholderString=@"socks5://127.0.0.1:7897";[self.proxyField.widthAnchor constraintGreaterThanOrEqualToConstant:340].active=YES;
        NSStackView *addressRow=[self row:@[address,self.proxyField]];
        self.readButton=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:YES];[self.readButton addItemWithTitle:@"读取"];self.readButton.accessibilityLabel=@"读取代理地址";self.readButton.menu.autoenablesItems=NO;
        for(NSArray *option in @[@[@"读取系统代理",NSStringFromSelector(@selector(readSystemProxy:))],@[@"探测常见代理端口…",NSStringFromSelector(@selector(detectProxies:))]]) {NSMenuItem *item=[[NSMenuItem alloc]initWithTitle:option[0] action:NSSelectorFromString(option[1]) keyEquivalent:@""];item.target=self;[self.readButton.menu addItem:item];}
        self.testButton=[self button:@"测试" action:@selector(testProxy:)];NSStackView *readRow=[self row:@[self.readButton,self.testButton,[self spacer]]];
        self.candidates=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];self.candidates.target=self;self.candidates.action=@selector(selectCandidate:);self.candidates.accessibilityLabel=@"发现的本地代理";self.candidates.hidden=YES;
        self.feedbackLabel=[NSTextField wrappingLabelWithString:@""];self.feedbackLabel.font=[NSFont systemFontOfSize:12];self.feedbackLabel.maximumNumberOfLines=3;
        NSTextField *hint=[NSTextField wrappingLabelWithString:@"代理软件仍需运行，无需开启它的系统代理。"];hint.font=[NSFont systemFontOfSize:11];hint.textColor=NSColor.secondaryLabelColor;
        NSStackView *proxyBody=[NSStackView stackViewWithViews:@[addressRow,readRow,self.candidates,self.feedbackLabel,hint]];proxyBody.orientation=NSUserInterfaceLayoutOrientationVertical;proxyBody.alignment=NSLayoutAttributeLeading;proxyBody.spacing=10;
        for(NSView *view in @[addressRow,readRow,self.candidates,self.feedbackLabel,hint])[view.widthAnchor constraintEqualToAnchor:proxyBody.widthAnchor].active=YES;
        [sections addObject:[self group:proxyBody]];
        self.statusImage=[NSImageView new];[self.statusImage.widthAnchor constraintEqualToConstant:16].active=YES;[self.statusImage.heightAnchor constraintEqualToConstant:16].active=YES;
        self.statusLabel=[NSTextField wrappingLabelWithString:@""];self.statusLabel.font=[NSFont systemFontOfSize:12];self.statusLabel.maximumNumberOfLines=3;self.statusLabel.textColor=NSColor.secondaryLabelColor;
        self.refreshButton=[self button:@"" action:@selector(refreshAction:)];self.refreshButton.image=[NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"刷新状态"];self.refreshButton.accessibilityLabel=@"刷新状态";
        self.authorizeButton=[self button:@"授权并刷新" action:@selector(authorizeStatus:)];self.authorizeButton.toolTip=@"确认 CoFish 的控制授权并读取状态，不修改当前代理配置。";self.authorizeButton.hidden=YES;
        [self.statusLabel.widthAnchor constraintLessThanOrEqualToConstant:310].active=YES;
        [sections addObject:[self row:@[self.statusImage,self.statusLabel,[self spacer],self.authorizeButton,self.refreshButton]]];
        self.applyButton=[self button:@"应用透明代理" action:@selector(applyProxy:)];self.applyButton.bezelColor=NSColor.controlAccentColor;
        [sections addObject:[self row:@[[self spacer],self.applyButton]]];
        NSStackView *content=[NSStackView stackViewWithViews:sections];content.orientation=NSUserInterfaceLayoutOrientationVertical;content.alignment=NSLayoutAttributeLeading;content.spacing=12;content.translatesAutoresizingMaskIntoConstraints=NO;
        for(NSView *section in sections)[section.widthAnchor constraintEqualToAnchor:content.widthAnchor].active=YES;
        [self.window.contentView addSubview:content];[NSLayoutConstraint activateConstraints:@[[content.leadingAnchor constraintEqualToAnchor:self.window.contentView.leadingAnchor constant:24],[content.trailingAnchor constraintEqualToAnchor:self.window.contentView.trailingAnchor constant:-24],[content.topAnchor constraintEqualToAnchor:self.window.contentView.topAnchor constant:20]]];
        [self refresh];[self.window center];
    }
    [self observeApplications:YES];[self refresh];[self.transparent refresh];if(NSApp.activationPolicy!=NSApplicationActivationPolicyProhibited)[NSApp activateIgnoringOtherApps:YES];[self.window makeKeyAndOrderFront:nil];
}
- (NSDictionary *)formSnapshot {
    NSMutableArray *ids=[NSMutableArray new];NSMutableDictionary *paths=[NSMutableDictionary new];
    for(NSInteger i=0;i<3;i++){if(self.applicationToggles[i].state==NSControlStateValueOn)[ids addObject:ProxyApplicationIDs()[i]];paths[ProxyApplicationIDs()[i]]=ProxyCanonicalPath(self.launchers[i].applicationURL)?:@"";}
    NSString *url=TransparentLocalEndpoint(self.proxyField.stringValue,nil).absoluteString?:self.proxyField.stringValue;
    return @{@"proxy_url":url,@"applications":ids,@"application_paths":paths};
}
- (BOOL)running {return [@[@"running",@"starting",@"stopping"]containsObject:self.transparent.status[@"phase"]?:@""];}
- (NSDictionary *)applicationStatusAtIndex:(NSUInteger)index {
    NSString *text=nil,*symbol=@"questionmark.circle";NSColor *color=NSColor.secondaryLabelColor;
    FishCodexProxyLauncher *launcher=self.launchers[index];NSDictionary *state=self.transparent.status;NSString *phase=state[@"phase"];
    BOOL selected=self.applicationToggles[index].state==NSControlStateValueOn;
    if(![launcher executableURL:nil]) {text=@"未找到应用，请选择正确的位置。";symbol=@"exclamationmark.circle";color=NSColor.systemOrangeColor;}
    else if(self.transparent.busy) {
        text=self.pendingApply?(selected?@"正在应用代理…":@"正在更新代理配置…"):@"正在确认代理状态…";symbol=@"arrow.triangle.2.circlepath";
    } else if(self.transparent.lastError.length) {text=@"代理状态读取失败，暂不能确认是否已应用。";symbol=@"exclamationmark.circle";color=NSColor.systemOrangeColor;}
    else if([@[@"starting",@"stopping",@"activating",@"approval_required"]containsObject:phase?:@""]) {text=@"代理状态正在切换，等待确认…";symbol=@"arrow.triangle.2.circlepath";}
    else if([@[@"running",@"stopped"]containsObject:phase?:@""]) {
        id paths=state[@"applicationPaths"];if(![paths isKindOfClass:NSArray.class]&&[state[@"codexPath"]isKindOfClass:NSString.class])paths=@[state[@"codexPath"]];
        BOOL format=[paths isKindOfClass:NSArray.class]&&[paths count]>0;for(id raw in format?paths:@[])if(![raw isKindOfClass:NSString.class]||![raw length])format=NO;
        if([phase isEqual:@"running"]&&!format)text=@"当前代理配置尚未确认。";
        else {
            NSDictionary *savedPaths=[self.savedConfiguration[@"application_paths"]isKindOfClass:NSDictionary.class]?self.savedConfiguration[@"application_paths"]:@{};
            NSString *identifier=ProxyApplicationIDs()[index],*current=ProxyCanonicalPath(launcher.applicationURL),*saved=savedPaths[identifier];
            BOOL applied=NO,exactPath=NO;
            if([phase isEqual:@"running"])for(NSString *raw in paths) {
                NSString *actual=ProxyCanonicalPath([NSURL fileURLWithPath:raw]);BOOL exact=[actual isEqual:current];
                BOOL associated=[[[NSBundle bundleWithPath:raw]bundleIdentifier]isEqual:identifier]||([self.savedConfiguration[@"applications"]containsObject:identifier]&&[saved isKindOfClass:NSString.class]&&[actual isEqual:ProxyCanonicalPath([NSURL fileURLWithPath:saved])]);
                if(exact||associated){applied=YES;exactPath|=exact;}
            }
            NSString *prefix=launcher.isRunning?@"运行中，":@"未运行，";
            if(applied) {
                BOOL address=[TransparentLocalEndpoint(self.proxyField.stringValue,nil).absoluteString isEqual:state[@"proxyURL"]];
                if(!selected) {text=[prefix stringByAppendingString:@"已应用代理；关闭修改待应用。"];symbol=@"clock";color=NSColor.systemOrangeColor;}
                else if(!exactPath||!address) {text=[prefix stringByAppendingString:@"已应用代理；配置修改待应用。"];symbol=@"clock";color=NSColor.systemOrangeColor;}
                else {text=[prefix stringByAppendingString:@"已应用代理。"];symbol=@"checkmark.circle.fill";color=NSColor.systemGreenColor;}
            } else {
                text=[prefix stringByAppendingString:launcher.isRunning?@"暂未应用代理，访问可能受限。":@"暂未应用代理。"];
                if(selected)text=[text stringByAppendingString:@"开启修改待应用。"];
                symbol=selected?@"clock":@"exclamationmark.circle";color=launcher.isRunning||selected?NSColor.systemOrangeColor:NSColor.secondaryLabelColor;
            }
        }
    } else text=[(launcher.isRunning?@"运行中，":@"未运行，") stringByAppendingString:@"代理状态待确认。"];
    return @{@"text":text,@"symbol":symbol,@"color":color};
}
- (void)observeApplications:(BOOL)observe {
    NSNotificationCenter *center=NSWorkspace.sharedWorkspace.notificationCenter;
    if(!observe){if(self.appLaunchObserver)[center removeObserver:self.appLaunchObserver];if(self.appTerminateObserver)[center removeObserver:self.appTerminateObserver];self.appLaunchObserver=nil;self.appTerminateObserver=nil;return;}
    if(self.appLaunchObserver)return;__weak typeof(self) weakSelf=self;
    self.appLaunchObserver=[center addObserverForName:NSWorkspaceDidLaunchApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){[weakSelf refresh];}];
    self.appTerminateObserver=[center addObserverForName:NSWorkspaceDidTerminateApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){[weakSelf refresh];}];
}
- (void)refresh {
    if(!self.window||self.disposed)return;
    if(self.pendingApply&&!self.transparent.busy) {
        BOOL wanted=[self.pendingApply[@"applications"]count]>0;
        BOOL confirmed=!self.transparent.lastError.length&&[self.transparent.status[@"phase"]isEqual:wanted?@"running":@"stopped"];
        if(confirmed&&wanted) {
            NSMutableArray *expected=[NSMutableArray new];for(NSString *identifier in self.pendingApply[@"applications"])[expected addObject:self.pendingApply[@"application_paths"][identifier]];
            id actual=self.transparent.status[@"applicationPaths"];
            confirmed=[self.transparent.status[@"proxyURL"]isEqual:self.pendingApply[@"proxy_url"]]&&[actual isKindOfClass:NSArray.class]&&[[NSSet setWithArray:actual]isEqual:[NSSet setWithArray:expected]];
        }
        if(confirmed) {
            self.savedConfiguration=self.pendingApply;self.edited=NO;self.loadedLive=YES;self.proxyField.stringValue=self.pendingApply[@"proxy_url"];
            self.feedbackError=!ProxyWriteJSON(self.pendingApply,self.settingsPath);self.feedback=self.feedbackError?@"代理已应用，但设置未能保存。":@"已应用。";
        } else if(!self.transparent.lastError.length){self.feedbackError=YES;self.feedback=@"尚未确认配置已生效，请刷新状态后重试。";}
        self.pendingApply=nil;
    }
    if(self.running&&!self.edited&&!self.loadedLive&&[self.transparent.status[@"applicationPaths"]isKindOfClass:NSArray.class]) {
        NSMutableSet *ids=[NSMutableSet new];
        for(id raw in self.transparent.status[@"applicationPaths"])if([raw isKindOfClass:NSString.class]){NSString *identifier=[NSBundle bundleWithPath:raw].bundleIdentifier;NSUInteger index=[ProxyApplicationIDs()indexOfObject:identifier?:@""];if(index!=NSNotFound){[ids addObject:identifier];self.launchers[index].configuration[@"app_path"]=raw;}}
        for(NSInteger i=0;i<3;i++)self.applicationToggles[i].state=[ids containsObject:ProxyApplicationIDs()[i]]?NSControlStateValueOn:NSControlStateValueOff;
        if([self.transparent.status[@"proxyURL"]isKindOfClass:NSString.class])self.proxyField.stringValue=self.transparent.status[@"proxyURL"];self.loadedLive=YES;
    }
    BOOL enabled=!self.probing&&!self.transparent.busy;
    for(NSControl *control in self.applicationToggles)control.enabled=enabled;for(NSControl *control in self.pathControls)control.enabled=enabled;
    for(NSControl *control in @[self.proxyField,self.readButton,self.testButton,self.refreshButton,self.candidates])control.enabled=enabled;
    for(NSInteger i=0;i<3;i++){NSURL *url=self.launchers[i].applicationURL;self.appLabels[i].stringValue=url?url.path.stringByAbbreviatingWithTildeInPath:@"未找到应用";self.appLabels[i].toolTip=url.path;}
    for(NSUInteger i=0;i<3;i++){NSDictionary *presentation=[self applicationStatusAtIndex:i];self.appStatusLabels[i].stringValue=presentation[@"text"];self.appStatusLabels[i].textColor=presentation[@"color"];self.appStatusImages[i].image=[NSImage imageWithSystemSymbolName:presentation[@"symbol"]accessibilityDescription:nil];self.appStatusImages[i].contentTintColor=presentation[@"color"];}
    self.feedbackLabel.hidden=!self.feedback.length;self.feedbackLabel.stringValue=self.feedback?:@"";self.feedbackLabel.textColor=self.feedbackError?NSColor.systemOrangeColor:NSColor.secondaryLabelColor;
    NSString *phase=self.transparent.status[@"phase"],*message=self.transparent.lastError?:self.transparent.status[@"message"]?:@"尚未查询";
    if(self.transparent.busy)message=self.pendingApply?@"正在应用…":@"正在读取状态…";
    else if(self.running&&[self.transparent.status[@"proxyURL"]isKindOfClass:NSString.class])message=[NSString stringWithFormat:@"%@\n%@",message,self.transparent.status[@"proxyURL"]];
    BOOL confirmedRunning=[phase isEqual:@"running"]&&!self.transparent.busy&&!self.transparent.lastError.length;
    self.statusLabel.stringValue=message;self.statusImage.image=[NSImage imageWithSystemSymbolName:confirmedRunning?@"checkmark.circle.fill":@"network" accessibilityDescription:message];self.statusImage.contentTintColor=confirmedRunning?NSColor.systemGreenColor:NSColor.secondaryLabelColor;
    self.authorizeButton.hidden=![phase isEqual:@"unpaired"];self.authorizeButton.enabled=enabled;
    self.applyButton.enabled=enabled&&([self.formSnapshot[@"applications"]count]>0||self.running||self.edited);
    [self.window.contentView layoutSubtreeIfNeeded];CGFloat height=self.window.contentView.subviews.firstObject.fittingSize.height+40;
    if(height>0&&fabs(self.window.contentView.frame.size.height-height)>1)[self.window setContentSize:NSMakeSize(540,height)];
}
- (void)editScope:(id)sender {self.edited=YES;self.feedback=nil;[self refresh];}
- (void)controlTextDidBeginEditing:(NSNotification *)note {NSTextView *editor=(NSTextView *)self.proxyField.currentEditor;if([editor isKindOfClass:NSTextView.class]){editor.allowsUndo=YES;editor.automaticQuoteSubstitutionEnabled=NO;editor.automaticDashSubstitutionEnabled=NO;}}
- (void)controlTextDidChange:(NSNotification *)note {self.edited=YES;self.feedback=nil;[self refresh];}
- (void)controlTextDidEndEditing:(NSNotification *)note {[self refresh];}
- (void)readSystemProxy:(id)sender {
    if(self.probing||self.transparent.busy)return;NSError *error=nil;NSDictionary *values=ProxyConfigurationFromSystem(self.systemProxySettings?self.systemProxySettings():@{},nil,&error);NSString *url=nil;
    for(NSString *key in @[@"all_proxy",@"http_proxy",@"https_proxy"])if((url=TransparentLocalEndpoint(values[key]?:@"",nil).absoluteString))break;
    self.candidates.hidden=YES;self.feedbackError=!url.length;
    if(url.length){[self.window makeFirstResponder:nil];self.proxyField.stringValue=url;self.edited=YES;self.feedback=@"已读取，点击“应用透明代理”生效。";}
    else self.feedback=error.localizedDescription?:@"系统代理不是可用的本地固定地址，可尝试探测常见端口。";[self refresh];
}
- (void)detectProxies:(id)sender {
    if(self.probing||self.transparent.busy)return;[self.window makeFirstResponder:nil];self.probing=YES;self.feedbackError=NO;self.feedback=@"正在探测本地端口…";self.candidates.hidden=YES;
    NSUInteger generation=++self.probeGeneration;NSArray *ports=ProxyCommonPorts(self.systemProxySettings?self.systemProxySettings():@{});NSArray *(^discover)(NSArray *)=self.discovery;__weak typeof(self) weakSelf=self;[self refresh];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{NSArray *found=discover?discover(ports):@[];dispatch_async(dispatch_get_main_queue(),^{
        FishCodexProxyController *owner=weakSelf;if(!owner||owner.disposed||owner.probeGeneration!=generation)return;owner.probing=NO;owner.discovered=found;
        if(found.count==1){owner.proxyField.stringValue=found[0];owner.edited=YES;owner.feedback=@"已识别本地代理，尚未应用。";}
        else if(found.count>1){[owner.candidates removeAllItems];[owner.candidates addItemWithTitle:[NSString stringWithFormat:@"发现 %lu 个代理，请选择…",(unsigned long)found.count]];[owner.candidates addItemsWithTitles:found];owner.candidates.hidden=NO;owner.feedback=nil;}
        else {owner.feedback=@"未发现可用代理，可手动填写地址。";owner.feedbackError=YES;}[owner refresh];
    });});
}
- (void)selectCandidate:(NSPopUpButton *)sender {NSInteger index=sender.indexOfSelectedItem-1;if(index<0||index>=(NSInteger)self.discovered.count)return;self.proxyField.stringValue=self.discovered[index];self.candidates.hidden=YES;self.edited=YES;self.feedback=@"已选择，尚未应用。";self.feedbackError=NO;[self refresh];}
- (void)testProxy:(id)sender {
    if(self.probing||self.transparent.busy)return;[self.window makeFirstResponder:nil];NSError *error=nil;NSURL *url=TransparentLocalEndpoint(self.proxyField.stringValue,&error);
    if(!url){self.feedback=error.localizedDescription;self.feedbackError=YES;[self refresh];return;}
    self.probing=YES;self.feedbackError=NO;self.feedback=@"正在验证本地代理协议…";NSUInteger generation=++self.probeGeneration;BOOL(^probe)(NSURL *)=self.protocolProbe;__weak typeof(self) weakSelf=self;[self refresh];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{BOOL valid=probe&&probe(url);dispatch_async(dispatch_get_main_queue(),^{FishCodexProxyController *owner=weakSelf;if(!owner||owner.disposed||owner.probeGeneration!=generation)return;owner.probing=NO;owner.feedbackError=!valid;owner.feedback=valid?@"本地代理协议可用。":@"未能确认代理协议，请检查地址和代理软件。";[owner refresh];});});
}
- (void)applyProxy:(id)sender {
    if(self.probing||self.transparent.busy||self.disposed)return;[self.window makeFirstResponder:nil];NSMutableDictionary *snapshot=[self.formSnapshot mutableCopy];NSMutableArray *paths=[NSMutableArray new];
    for(NSInteger i=0;i<3;i++)if(self.applicationToggles[i].state==NSControlStateValueOn){NSError *error=nil;if(![self.launchers[i]executableURL:&error]){self.feedback=error.localizedDescription;self.feedbackError=YES;[self refresh];return;}[paths addObject:ProxyCanonicalPath(self.launchers[i].applicationURL)];}
    NSError *error=nil;NSURL *url=TransparentLocalEndpoint(self.proxyField.stringValue,&error);
    if(paths.count&&!url){self.feedback=error.localizedDescription;self.feedbackError=YES;[self refresh];return;}
    snapshot[@"proxy_url"]=url.absoluteString?:self.savedConfiguration[@"proxy_url"];self.pendingApply=snapshot;self.feedback=nil;
    [self.transparent applyWithProxy:snapshot[@"proxy_url"] applicationPaths:paths];[self refresh];
}
- (void)chooseApp:(NSButton *)sender {
    NSInteger index=sender.tag;NSOpenPanel *panel=NSOpenPanel.openPanel;panel.canChooseFiles=YES;panel.canChooseDirectories=NO;panel.allowsMultipleSelection=NO;panel.allowedContentTypes=@[UTTypeApplicationBundle];panel.message=[NSString stringWithFormat:@"选择 %@ 应用。",ProxyApplicationNames()[index]];
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response){if(response!=NSModalResponseOK)return;FishCodexProxyLauncher *launcher=self.launchers[index];NSString *previous=launcher.configuration[@"app_path"];launcher.configuration[@"app_path"]=panel.URL.path;NSError *error=nil;if(![launcher executableURL:&error]){launcher.configuration[@"app_path"]=previous;self.feedback=error.localizedDescription;self.feedbackError=YES;}else{self.edited=YES;self.feedback=nil;}[self refresh];}];
}
- (void)findApp:(NSButton *)sender {self.launchers[sender.tag].configuration[@"app_path"]=@"";self.edited=YES;self.feedback=nil;[self refresh];}
- (void)refreshAction:(id)sender {[self.transparent refresh];}
- (void)authorizeStatus:(id)sender {if(!self.probing&&!self.transparent.busy)[self.transparent authorizeAndRefresh];}
- (void)windowWillClose:(NSNotification *)note {++self.probeGeneration;self.probing=NO;self.feedback=nil;[self observeApplications:NO];}
- (void)dispose {self.disposed=YES;++self.probeGeneration;[self observeApplications:NO];[self.transparent dispose];for(FishCodexProxyLauncher *launcher in self.launchers)[launcher dispose];self.window.delegate=nil;[self.window close];self.window=nil;}
@end
