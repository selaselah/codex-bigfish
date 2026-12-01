# 透明代理搭档

CoFish 的独立透明代理宿主。宿主 App 和 Network Extension 同团队签名，CoFish 通过经过配对的本地接口控制。CoFish 不继承扩展权限。这个工程与 Unity、原有环境变量代理启动器分开。

**当前状态（2026-11-20）：开发中，尚未完成。** 开发构建 4 已在本机完成 Apple Development 签名、安装、系统授权、启停及宿主退出后的运行验证，尚未完成真实双机远程访问及稳定性验收。用户计划之后用另一台电脑一起测试；不将本地测试通过或手机使用现有 Clash 的结果记为透明代理完成。

远程连接机制、接口地址、unknown／offline 时间线、手机 P2P 观察与后续双机验收步骤统一记录在 [Codex 远程连接调查与代理联调](../../docs/remote-connections.md)。

## 当前交互（369，2026-11-23，开发构建 6）

插件、菜单入口及窗口统一名为“透明代理搭档”。窗口按 Codex、Antigravity、Claude 分成三个独立 section，每项右侧为原生 NSSwitch，下方保留应用位置选择。去掉应用下拉菜单、环境变量参数组以及启动／退出／重启应用按钮；旧启动器代码及旧偏好保留，不再用于此界面。

三个开关和一个共用代理地址都只是草稿。仅底部“应用透明代理”会请求配对、查询真实运行状态并应用：不同配置正在运行时，先停止自身代理，再配置并启动；完全相同的运行配置不停止、不打断现有连接；三个开关全关闭时，只停止自身代理，不提交空 targets。确认返回的状态、上游地址和应用路径都与请求一致后，才写 CoFish 自己的 `CodexProxy/transparent-configuration.json`。不改旧 `configuration.json`、目标 App 配置或系统代理设置。

透明代理仍需要本地 HTTP／SOCKS5 服务运行，但不需要开启代理软件的系统代理。它只转发勾选应用的新 TCP 流；原有 DNS、UDP、包外 SSH、双机验收限制不变。

“读取”菜单有两项：

- **读取系统代理**：只读取 CFNetwork 当前手动代理，优先选本地 SOCKS，再选本地 HTTP；不测试、不保存或启用系统代理。PAC 和远程代理地址不能直接转换，保留当前草稿并提示另选方式。
- **探测常见代理端口**：仅显式点击后探测。候选为系统设置中的端口加 `7897、7890、1080、10808、10809、8080、8118、6152、6153、20171、20172`，去重并限制为 16 个端口，4 个并行任务；只连接 `127.0.0.1`／`::1`。这是一组候选，不保证代理软件正在这些端口监听。

SOCKS5 通过无认证握手识别；HTTP 通过 CONNECT 到探测器自身临时回环监听端口，并验证随机 challenge 的真实隧道转发。不会访问外网目标，不因“端口开放”或普通 Web 服务返回 HTTP 200 就判为代理。单端口只保留一个优先协议／地址；多个结果必须由用户选择，选择后收起候选控件，只有一个结果才直接填草稿。上述操作均不自动启用代理。显式“测试”也只验证本地代理协议，不代表外网可达。窗口初次打开、刷新状态时不自动探测，不显示旧测试结果；关闭窗口丢弃迟到的探测结果。

隔离验证覆盖真实回环 SOCKS5、HTTP CONNECT、普通 Web／认证代理／无响应服务排除、IPv6 和输入限制，以及开关暂存、旧配置迁移、多结果选择、失败／错配置回执不保存、全关、原生撤销、浅深色布局、菜单命名与应用替换。签名开发构建 6 的帮助程序只安装，不由界面验证自动激活扩展。实际目标应用联网与原双机验收仍待用户显式开启后进行。

### Antigravity 使用资格拒绝调查（373，2026-11-23）

用户反馈的原文为 `Sorry, this account is ineligible to use antigravity`。只读检查发现，17:50 和 18:13 两次登录均已收到浏览器回调、完成授权码交换，之后日志标记 `failure_kind=ineligible`；相关调用为 `cloudcode-pa.googleapis.com`／`daily-cloudcode-pa.googleapis.com` 的 `v1internal:loadCodeAssist`。这是使用资格校验失败的证据，不能仅凭提示判定账号被封，也不能将它归类为连接超时。

同时间的本地 Clash 记录显示上述资格检查域名已命中 Google 分流规则，并选择了代理节点，未选择 DIRECT。Antigravity 的包内 `language_server` 进程也有到本地代理端口的 TCP 连接。上述信息证明这些请求已经进入代理转发路径，不能进一步声称所有 App 流量均被透明扩展接管，也不能仅凭节点的地区标签确定服务端识别的出口地区。没有改动分流、节点、应用登录状态或运行中的扩展。

[官方 FAQ](https://antigravity.google/docs/faq)列出的个人账号登录资格包括账号关联地区、年龄和账号类型；[Workspace 文档](https://antigravity.google/docs/workspace)还说明管理员关闭个人使用入口时可返回 ineligible。当前本机日志没有给出更具体的拒绝原因，不能假定改代理或重启应用就能消除拒绝。应按实际账号核对官方资格条件，必要时使用官方支持渠道；不采集或重放登录凭据来调用私有资格接口。透明代理的原双机验收继续保持未完成。

去除凭据与节点标识后的本机证据见忽略目录 `work/antigravity-eligibility-373/`，不提交原始登录、代理日志或账号数据。

## 多应用支持（368，2026-11-23，开发构建 5）

以下为上版交互记录；369已用上面的三 section／统一应用流程替换，目标匹配和签名边界继续保留。

支持 Codex、Antigravity（`com.google.antigravity`）和 Claude 桌面 App（`com.anthropic.claudefordesktop`，包含其中的 Code）。CoFish 窗口顶部选择应用，各自保留路径、代理参数、未保存草稿及环境启动记录；旧 Codex 配置原位保留。透明代理区单独勾选作用应用，一到三个应用可以共用当前显示的代理地址。默认只勾选 Codex，不因更新自动纳入其他应用；勾选范围仅在明确开启时保存，运行期间修改需先关闭代理。

Claude 桌面 Code 不采用单纯的 App 启动环境变量方案，因此此档位不显示环境启动／重启按钮；使用透明代理，无需退出 Claude。Codex、Antigravity 仍保留明确确认后的环境变量启动方式。[Claude Code 网络配置](https://code.claude.com/docs/en/network-config)说明桌面 Code 的代理变量来源限制；[Claude Desktop 网络代理](https://claude.com/docs/third-party/claude-desktop/network-proxy)区分 App 与 Code 引擎的网络路径。

宿主与扩展均重新验证选中应用的 Apple 开发者签名、Bundle ID 和实际路径。Google／Anthropic 额外校验已核对的发行团队。流匹配继续要求同 UID、有效内核 audit-token 签名、同团队和包内真实路径，不按 `node`／`claude`／`language_server` 等名称全局匹配。

Claude 的独立 Code 引擎可能位于 `~/Library/Application Support/Claude/claude-code/<version>/claude.app/Contents/MacOS/claude`。额外范围由宿主根据已验证用户的系统 home 目录推导，扩展独立推导并比较；只允许该精确目录结构、`com.anthropic.claude-code` 签名 ID、与所选 Claude 相同的签名团队。普通终端 CLI、其他 `node`、MCP 和包外 SSH 不会因此被纳入。当前本机尚未下载这一 Code 引擎，额外目录通过隔离策略测试，尚待实际 Code 会话验收。远端运行的 Code 引擎仍须使用远端自己的网络设置。

控制协议版本继续为 1，`configure` 新增 `applicationPaths`（1—3 条，不能与旧 `codexPath` 同时出现）。配置 schema 2 使用 `targets` 数组；schema 1 的旧单 Codex `target` 仍可读取。状态新增 `applicationPaths` 和 `multiple-applications` 能力。旧客户端的单路径请求仍可用，新客户端遇到旧帮助程序不能将不支持的请求误报为已开启。

开发验证包括既有 TCP 转发与配对测试、新增多应用／旧配置迁移／Claude 引擎签名和路径排除、三个原生界面和传输回归，且核对本机三个安装包的实际签名。开发构建 5 已签名，不等于真实 App 流量已验收；本次不自动启用代理、不重启目标应用，也不改变系统网络。下一次用户显式开启时，宿主才向 macOS 请求激活新版扩展。原有双机远程连接与稳定性验收仍未完成。

## 运行与关闭

- 帮助程序没有主窗口、Dock 图标或菜单栏图标。CoFish 的“透明代理搭档”负责配置、启停和状态。
- 帮助程序收到最后一条请求后，空闲 15 秒自行退出；处理首次配对或系统授权时保持运行。
- 代理扩展独立运行，不依赖宿主心跳。帮助程序退出不会停止代理；CoFish 退出也不会自动停止已启用的代理。用户通过“关闭透明代理”显式停止并禁用自身配置。
- 只有首次显式配对才显示原生确认框，首次系统扩展启用还需要 macOS 授权。普通状态查询不弹配对框。
- 启动宿主、打开 CoFish 配置窗口或刷新状态，都不会自动启用代理、测试代理端口或重启 Codex。不开机自启，不配置按需重连。

352 首版的独立管理窗口、宿主心跳和退出即停逻辑已经替换，不再作为当前行为依据。

## 转发范围

`NETransparentProxyProvider` 接管新的出站 TCP 流，上游支持本地 HTTP CONNECT 和 SOCKS5 CONNECT。端点仅接受带端口的 `127.0.0.1`、`::1`、`localhost`；后者规范化为 IPv4 回环。不支持凭据、任意远程代理、PAC 或 HTTPS 代理协议。

进程必须同时满足：开启代理的用户 UID、内核 audit token 对应的有效代码签名、所选应用的签名团队、应用包 `Contents/` 中的真实路径；Claude 独立 Code 引擎的额外范围见上节。宿主和扩展分别验证三个允许的目标应用的 Apple 开发者签名。不按 `node`、`ssh`、`codex` 等进程名称泛匹配，不推断包外进程祖先关系。

未匹配连接交回系统；已接管连接握手失败则关闭，不偷偷改为直连。回环和 TCP 53 绕过。业务流不解密 TLS、不注入证书、不记录消息内容。

支持 IPv4、IPv6 和域名目标。分片握手保留同包业务数据，单向 FIN 保留另一方向。最多 256 条并发流，握手超时 15 秒，HTTP 响应头限 16 KiB，按写完成反馈继续读，控制缓冲占用。

**UDP／QUIC、系统 DNS 和包外 `/usr/bin/ssh` 等进程尚未纳入。** 系统域名解析失败仍可能导致连接失败。验收目标是保留 Codex 主进程，重新建立远程连接；不承诺旧连接无感迁移或覆盖所有 remote 传输。

## 工程与签名

打开 `CoFishProxy.xcodeproj`，共享 Scheme 为 `CoFishProxy`：

| Target | 作用 |
| --- | --- |
| CoFishProxy | 无窗口宿主、系统扩展激活、状态、Keychain 配对、按需控制服务 |
| CoFishProxyExtension | 透明代理系统扩展和 TCP 流转发 |
| ProxyCore | 配置、握手解析、流规则、BSD 非阻塞上游 |

部署目标 macOS 13，无外部库。`AuditIdentity` 是公开 libbsm token accessor 的 C 包装，不读取 opaque audit token 的私有字段布局。`generate_project.py` 重现工程文件，不编译、签名或安装。

将 `Config/Local.example.xcconfig` 复制为忽略的 `Local.xcconfig`，设置你有权使用的团队和注册 Bundle ID。默认 `local.cofish.ProxyCompanion` 是占位值。本机配置使用 `com.chendx.CoFishProxyCompanion`；CoFish 客户端绑定 `4RLH77JF23` 团队。团队变更时需一起调整客户端，不能跳过身份验证。

1. 宿主和扩展分别注册 App ID，均启用 Network Extensions；宿主还启用 System Extension。配置 App Group 和宿主独有的 Keychain access group。
2. **Debug／Apple Development** 使用 `App-Development.entitlements` 和 `Extension-Development.entitlements`，网络值为 `app-proxy-provider`。
3. **Release／Developer ID 分发** 使用 `App.entitlements` 和 `Extension.entitlements`，网络值为 `app-proxy-provider-systemextension`；使用分别匹配两个 Target 的 Developer ID profiles，并完成公证。不要把开发 profile 与分发权限混用。
4. 扩展开启 sandbox／network client。`NEMachServiceName` 必须在共同 App Group 前缀内，本项目使用 `$(COFISH_PROXY_APP_GROUP).proxy-service`。
5. 扩展文件名为其 Bundle ID 加 `.systemextension`，嵌入宿主 `Contents/Library/SystemExtensions`。本机安装 `/Applications/CoFish Proxy.app`。
6. 不关闭 SIP、不改变 Gatekeeper 或证书验证、不执行 `systemextensionsctl developer on`。普通 ad-hoc 签名不能替代合法网络扩展授权。

Xcode 初次可能要求注册当前 Mac。353 中命令行一度报 No Accounts，通过 Xcode Signing & Capabilities 注册设备、生成两个 Mac App Development profiles 后，可用缓存资料完成开发签名。仅钥匙串存在某个证书不代表有权使用该团队；不要误选同机保存的公司团队。

开发构建（不是正式发布）：

```sh
xcodebuild -project Native/CoFishProxy/CoFishProxy.xcodeproj \
  -scheme CoFishProxy -configuration Debug \
  -derivedDataPath work/cofish-proxy-development \
  -destination 'platform=macOS,arch=arm64' build
```

## CoFish 控制协议 v1

宿主按需启动，监听当前用户的 `~/Library/Application Support/CoFishProxy/control.sock`。目录 `0700`、socket `0600`。每个连接一条 UTF-8 JSON，加换行；请求最多 8 KiB，同时最多 4 个待处理连接。帧读取、写入及授权等待都有超时。120 秒授权等待超时不代表操作已经撤销，调用方应刷新状态，不自动重发变更命令。

双方从内核验证 UID 和 audit token；宿主还检查 CoFish 的签名标识 `local.desktop.rebuiltbigfish`。首次显式 `pair` 显示确认框。批准记录包含 UID、签名标识、Team、真实路径、CDHash，保存在宿主自身 Data Protection Keychain access group，不使用可随意改写的 JSON 授权。更新／移动 CoFish 导致身份变化后重新配对。

| command | 参数 | 行为 |
| --- | --- | --- |
| pair | 无 | 确认 CoFish 的实际进程身份，已批准的相同身份不重复弹窗 |
| revoke | 无 | 撤销后续控制授权，不自动修改已经开启的代理 |
| status | 无 | 读取系统中自身代理的真实状态，不测试上游 |
| configure | proxyURL，applicationPaths；兼容旧 codexPath | 验证并保存自身配置；运行中只接受同一份配置 |
| start | 无 | 激活并启动自身扩展，等待连接状态；不退出 Codex |
| stop | 无 | 停止并禁用自身配置，不修改其他 VPN 或扩展 |

每次请求使用新的 UUID，例如：

```json
{"version":1,"id":"7b10fdf9-bfe9-4cc5-8aca-4fd169467fdc","command":"configure","proxyURL":"socks5://127.0.0.1:7897","codexPath":"/Applications/ChatGPT.app"}
```

响应有 `version`、同一 `id`、`ok`，可含 `error`／`status`。未配对返回 `pairing_required`，不泄露配置。CLI 随意连接 socket 不被当作 CoFish。

CoFish 客户端位于 `Native/FishStatusGlass/FishTransparentProxy.m`。它验证宿主安装包签名和内核 peer 的 Team／Bundle ID；优先使用 `/Applications/CoFish Proxy.app`，避免 LaunchServices 选中 DerivedData 下同标识开发产物。开启顺序 `pair → configure → start`，关闭 `pair → stop`；被动查询只发送 `status`。

配置优先使用 ALL_PROXY，否则使用 HTTP。原有环境变量启动器和未保存草稿保留；透明代理有独立状态区。不能将“代理端口可达”显示为“远程连接已修复”。

## 验证

```sh
python3 Native/CoFishProxy/verify.py --output work/proxy-companion-validation
```

此脚本只编译隔离测试、检查所有宿主／扩展源码和 plist，不生成正式发布包、不激活扩展、不改变系统网络、不重启 Codex。输出日志和 Verification.json 留在忽略的 work 目录。

脚本给独立 C fixture 做临时 ad-hoc 签名，标识设为 CoFish，用于正向核对内核 UID／路径／CDHash；不使用开发证书、不改真正 CoFish 的签名。fixture 只连接指定 `/tmp/cfproxy-*` 目录，发送前延迟 250 ms，模拟真实客户端先验证宿主签名的间隔。

19 项 Swift 测试覆盖：分片握手、IPv4／IPv6 编码、同包业务数据、HTTP／SOCKS5 各 1 MiB 二进制往返及双向 EOF、超时、拒绝响应、畸形配置、跨用户／签名／包外路径排除、协议版本、CDHash 改变后重新配对、socket 权限及旧文件保护，以及异步启动初始旧状态、快速启动、启动后断开和已停止状态。另有 `test_transparent_proxy.m` 验证客户端启停顺序、被动查询不配对和失败阻止启动；原生代理启动器回归仍使用假应用，不控制真实 Codex。

原生测试通过 `FISH_TRANSPARENT_PROXY_TESTING` 阻止启动实际帮助程序。涉及完整 CoFish 原生源码的编译需补充 `-framework Security`。

早期 Network.framework 上游的半关闭测试出现 ENETDOWN／ECANCELED；最终使用 BSD 非阻塞 socket 的 `shutdown(SHUT_WR)`，相同本地代理 fixture 通过。不据此判断系统或真实代理的故障原因。

### Darwin 接受连接的非阻塞标记

监听 socket 非阻塞，但 Darwin accept 会继承该标记。worker 若直接按阻塞方式读取，客户端验证宿主签名时会发生 EAGAIN 并提前关闭。接受连接后显式清除 O_NONBLOCK，再做有界读取。先接收最多 8 KiB 原始帧，再验证已捕获的内核身份，通过后才解析命令。不能靠移除签名验证、无限重试或增加 GUI 常驻掩盖问题。

### 真机验收

- 验证合法签名、profiles、App Group／Mach 服务和 Keychain 配对；未授权请求拒绝，已配对请求可配置、启停及查询。
- 宿主无主窗口／Dock 图标，空闲退出后代理保持工作；再次唤起可查询并显式停止。
- 保持当前 Codex 主进程和 app-server PID 不变，重连 remote，从实际代理侧核对新连接。区分 TCP、DNS、UDP 和包外 SSH。
- 检查其他用户和未匹配应用沿用原路径。代理失败时已接管流不回退直连。
- 覆盖扩展异常、睡眠唤醒、上游重启和其他 VPN／透明代理共存；重复自身配置报错，不擅自删除。

### 启动状态的异步更新（2026-11-19，开发构建 4）

`startVPNTunnel()` 返回时，`connection.status` 可能仍是上一次的 disconnected。构建 3 的轮询把这个初始快照直接判为失败，catch 随即调用 stop；系统日志显示 start 和 stop 几乎同时发生，provider 还没有机会完成启动。这不是用户没授权，也不能靠重复弹出系统认证解决。

构建 4 用 `ConnectionTransition` 区分初始旧快照和启动后的断开：初始 disconnected／invalid 继续等待，观察到连接过程后再断开才判为失败；40 秒内没有成功则超时。失败时通过公开的 `fetchLastDisconnectError` 读取系统错误。监听 socket 退出时也改为在 DispatchSource 的 cancel handler 里关闭 FD，避免 source 尚未注销就关闭被监控资源。

本机付费个人开发签名真机验证：用户已完成网络扩展授权，构建 4 安装后正常 connected；帮助程序空闲 15 秒退出，系统扩展继续运行；CoFish 刷新会重新唤起帮助程序并读到已开启；显式关闭后回到 disconnected，帮助程序再次退出。Codex 主进程和 app-server PID 均未变化，未重新构建 Unity 或正式发布版本。

此时用户重试 remote 仍失败。Codex 日志在代理开启期间多次收到远程错误通知 `Remote environment is offline`，堆栈对应 `routeIncomingMessage` 对收到的错误通知做转换；用户确认远端机器和服务都在运行。网络扩展也确实接受了已验证的 Codex TCP 流。该结果证明授权、启停和接管流程可用，并有远程应用层错误返回，**不代表远程环境初始化已通过**。需继续核对远端在线登记和远端服务日志；不能把本地服务运行等同于服务端认定在线，也不能把远程离线通知泛化成代理启动失败。

已按本轮测试约定关闭代理。扩展保留注册和授权，旧构建由系统等待重启后清除，不为此主动重启 Mac。审计与去标识错误摘要保存在 `work/proxy-companion-354/Review.json` 和 `Remote-Errors.json`。睡眠唤醒、上游重启和其他 VPN 共存仍待验收。

## 官方依据

- [Network Extension 部署要求](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment)
- [系统扩展安装、签名和授权](https://developer.apple.com/documentation/systemextensions/installing-system-extensions-and-drivers)
- [透明代理的直连回退和 DNS 边界](https://developer.apple.com/documentation/networkextension/netransparentproxyprovider)
- [NEMachServiceName 与 App Group（Apple DTS）](https://developer.apple.com/forums/thread/776759)
- [开发与 Developer ID 权限的区别（Apple DTS）](https://developer.apple.com/forums/thread/125508)
- [Data Protection Keychain](https://developer.apple.com/documentation/security/ksecusedataprotectionkeychain)
