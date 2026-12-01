# Codex 远程连接调查与代理联调

更新于 **2026-11-20**。本次本机 Codex／ChatGPT 版本为 **26.1111.71704（29030）**。

**CoFish 透明代理功能仍在开发，尚未完成双机端到端验收。** 用户计划之后用另一台电脑一起测试。本次完成的是连接机制调查、开发签名与启停验证，以及手机连接本机的观察；不能据此标记“远程连接问题已修复”或“代理功能已完成”。

工程、签名与本地控制协议见 [系统代理搭档](../Native/CoFishProxy/README.md)，Remote Viewer 数据接入见 [Remote 与项目分组](../Integrations/codex/REMOTE.md)。

## 已确认的连接结构

本次调查的机器连接类型是 **Remote Control**。它与用户配置的 SSH 连接是不同路径，不能把这次结果直接套到 SSH、Codex Cloud 或其他网络功能上。

```mermaid
flowchart LR
    A["控制端 Codex／手机"] <-->|"加密 WebSocket"| R["OpenAI Remote Control 中继"]
    R <-->|"被控端主动建立的加密 WebSocket"| H["被控端 Codex app-server"]
```

当前桌面实现将远程聊天请求、操作及状态事件持续封装到 WebSocket 中，没有在认证后切换 P2P 的步骤。一次物理 WebSocket 可以复用多个远端逻辑流：

| 字段 | 作用 |
| --- | --- |
| `client_id` | 已授权的控制端身份 |
| `env_id` | 要访问的远端环境 |
| `stream_id` | 本次 app-server 逻辑连接；初始化时生成 |
| `seq_id` | 流内序号，用于确认、重放及缺口检查 |
| `message` | JSON-RPC 请求、响应或通知 |

控制端发送 `client_message`，通过共享 WebSocket 的 `send` 写入；接收到 `server_message` 后按环境和流分发。先完成传输及设备验证，再发送 `initialize`，远端初始化成功后才进入 app-server 的 `connected` 状态。WebSocket 已连上与远端逻辑流可用是两项不同判断。

这里描述的是远程控制消息。远端执行工具时访问网站、模型服务、代码托管等，会另行建立网络连接，不应把那些访问都算作这条中继流量。

## 接口与地址

以下是本机安装版本的代码路径，并由连接日志中的认证事件、目标 origin／path 交叉核对。域名为本次使用的 `chatgpt.com`；路径属于内部版本化实现，不作为 CoFish 可长期依赖的公开 API。

| 阶段 | 方法与地址 | 作用与证据范围 |
| --- | --- | --- |
| 读取已授权机器 | `GET https://chatgpt.com/backend-api/codex/remote/control/clients/<client_id>/environments?limit=100` | 代码中的机器目录读取路径，按 cursor 分页，含环境名、online、last_seen_at 等信息 |
| 刷新授权开始 | `POST https://chatgpt.com/backend-api/codex/remote/control/client/refresh/start` | 已有授权时获取设备签名挑战；本次日志有请求和响应事件 |
| 刷新授权完成 | `POST https://chatgpt.com/backend-api/codex/remote/control/client/refresh/finish` | 提交设备证明，获取短期连接凭证；日志记录了此目标路径和成功响应 |
| 控制端持续连接 | `wss://chatgpt.com/backend-api/codex/remote/control/client` | WebSocket 连接及再次设备签名验证，随后传输 app-server 逻辑流；目标路径由本机日志确认 |
| 被控端持续连接 | `wss://chatgpt.com/backend-api/wham/remote/control/server` | 官方 app-server 实现中的生产基址示例；尚未取得另一台被控电脑的实际日志来核对其版本及最终地址 |

首次授权另有 `/client/enroll/start` 和 `/client/enroll/finish`。本轮连接已有授权，观察到的是 refresh 流程，不能将 enroll 写成每次连接都发生的请求。

官方被控端实现还定义了 `/backend-api/wham/remote/control/server/enroll`、`/server/refresh` 等注册／凭证刷新路径。远端机器开机、进程运行、向中继登记在线、逻辑流可用，需要分别确认。

控制端以环境 ID 定位机器，本次本机侧观察到的是中继域名；没有据此取得远端公网 IP。不要把 `chatgpt.com` 的解析 IP 当作远端电脑地址，也不要把采样中的某个 CDN IP 固定写入代理配置。

## 2026-11-20：本机访问另一台电脑

下面均为北京时间（UTC+8），来自本机桌面日志中同一次连接及随后的重试。

| 时间 | 事件 | 含义 |
| --- | --- | --- |
| 11:25:30–11:25:31 | refresh 请求、设备签名、refresh 完成 | 本机认证接口可以访问，已有授权可刷新 |
| 11:25:32.315 | WebSocket 设备签名完成，传输连接就绪 | 本机至中继的 WebSocket 已建立 |
| 11:25:33.680 | initialize 完成，耗时 1365 ms | 本次远端初始化成功 |
| 11:25:34.199 | `initialized=true`，进入 `connected` | 并非一直无法连接；曾有可用远端逻辑连接 |
| 11:26:44.053 | `remote control app-server stream became unknown`，代码 `4000` | 客户端关闭对应逻辑流 |
| 11:26:48.034 | 重试 initialize 收到 `Remote environment is offline` | 中继路径有应用层错误返回，远端初始化未通过 |

当前桌面代码的 `handlePong` 在收到 `status: "unknown"` 时调用 `closeForStreamReconnect`，在逻辑流对象里产生 `4000`。因此，这里的 `4000` 不能直接解释为抓到了底层服务器发出的 WebSocket Close 帧，或认定 TCP／TLS 已断开。

这些记录至少说明：在对应时间段，本机能够访问认证接口、建立中继连接并收到应用层消息；远端初始化也曾成功。它们不能证明此后网络一直稳定，也不足以区分远端至中继掉线、远端 app-server 状态丢失或中继状态异常。用户确认另一台电脑及其服务在运行；后续仍需取得远端同一时间的日志。

## 2026-11-20：手机访问这台 Mac

用户确认手机已连接本机并做了聊天操作。约 **11:42–11:43** 读取了 Codex 相关进程的 TCP／UDP socket 快照，并按进程 socket 的源端口，与本机现有 Clash 的只读 `/connections` API 关联。

| 观察项 | 结果 |
| --- | --- |
| 关联到代理目标的应用连接 | 13 条，均为 TCP |
| 应用 socket 的直接目标 | 本机现有代理 `127.0.0.1:7897` |
| 代理记录的目标域名与端口 | `chatgpt.com`、`ws.chatgpt.com`、`chat.openai.com`、`codex-cloud-environments.chatgpt.com`、`ab.chatgpt.com`，均为 443 |
| 应用 socket 中的 UDP | 0 条 |
| 应用 socket 中的非回环直连 | 0 条 |
| CoFish 透明代理 | 沿用此前关闭状态，本轮没有开启 |

本轮没有观察到 P2P，连接元数据与已核对的持续 WebSocket 中继实现相符。但这些 13 条连接包含 Codex 的其他网络用途，不能把每一条都认定为手机远程控制；同样不能仅凭“没有 UDP”排除所有可能的 P2P。

这是一次 socket／代理元数据采样，没有抓取或解密 TLS，没有手机侧抓包，也没有覆盖短暂历史连接、视频或语音功能。因此，结论限定为**本轮手机聊天操作未发现 P2P，现有实现及采样支持中继路径**。

**手机测试使用的是已有 Clash 代理，不是 CoFish 透明代理，不能作为后者的端到端验收。** 本轮只读检查未修改代理设置、重启 Codex 或改变用户的远程配置。

## CoFish 透明代理的未完成状态

截至此次记录，帮助程序为 **0.1.0 开发构建 4**，不是正式发行版本。

| 项目 | 状态 |
| --- | --- |
| Apple Development 签名、macOS 网络扩展授权 | 已在当前 Mac 验证 |
| CoFish 与帮助程序配对、开启／关闭、状态查询 | 已在当前 Mac 验证 |
| 帮助程序空闲退出，扩展继续运行，再唤起后查询／停止 | 已验证 |
| 初始旧 disconnected 状态导致启动立即被取消 | 已修复，新增回归；共 19 项 Swift 测试通过 |
| 扩展接收已验证的 Codex 新 TCP 流 | 已观察到 |
| 不重启 Codex 的真实双机远程访问、稳定运行及代理效果对照 | **未完成** |
| 远端 unknown／offline 的根因 | **未确认，需要两端关联日志** |
| 睡眠唤醒、上游重启、与其他 VPN／代理共存 | 未完成验收 |
| UDP／QUIC、系统 DNS、Codex 包外 SSH 等进程 | 当前实现范围之外 |
| Developer ID 分发签名、公证及另一台 Mac 的安装体验 | 未完成；不等同于本机开发签名 |

透明代理只接管符合 UID、代码签名及 Codex 包路径规则的**新** TCP 连接，回环连接绕过，不迁移旧连接。如果 Codex 已通过 HTTP／SOCKS 或其他代理连接到 `127.0.0.1`，测试必须区分原有路径与 CoFish 的接管效果。`connected`、端口可达、代理 API 中出现流量，都不能单独证明 CoFish 已修复远程访问。

本次记录不触发新构建、安装、启用代理或发布。后续是否构建仍遵循用户约定：用户明确提出后再做正式构建。

## 下一轮双机联调

将当前 Mac 记作 A，用户准备的另一台电脑记作 B。开始时记录两台的系统与 Codex 版本、时区、网络、现有代理方式、所选环境及服务状态；确认比较的是同一对机器。不要把“手机可连 A”和“A 无法连 B”当作同一条链路的两个对照。

| 场景 | 基线 | CoFish 开启后的对照 | 验收重点 |
| --- | --- | --- | --- |
| A 控制 B | CoFish 关闭时的认证、WebSocket、initialize 结果 | 仅在 A 开启透明代理，保持 Codex 进程，建立新远端逻辑连接 | 明确一条新 TCP 流经 CoFish 接管和上游转发，远端初始化及操作成功 |
| B 控制 A | A 被控服务及 B 端连接的正常基线 | 在 A 开启后复测 | A 的被控端至中继连接可继续运行，无非目标流量被误接管 |
| 手机控制 A | 已有成功场景 | 作为 A 开启后的补充回归 | 聊天和操作保持正常；不能替代双机对照 |

建议按以下顺序执行；只在准备好的设备和明确的测试范围内启停代理：

1. 两端同时记录测试时间与进程标识，先完成 CoFish 关闭时的基线。B 若已经在基线返回 offline，先关联 B 至中继的注册／刷新／WebSocket 日志，不把这个样本直接判为本机代理失败。
2. 在 A 显式开启 CoFish 透明代理，不重启 Codex；从界面重连以产生新连接。按发起进程、扩展接管记录和上游代理元数据关联同一条流，排除旧连接、回环绕过及原有 Clash 路径的混淆。若现有计数不足，应先补充只含连接元数据和字节数的诊断，再给出效果结论。
3. 核对认证、物理 WebSocket、设备验证、远端 initialize 和聊天操作各阶段结果。覆盖读取／切换聊天、发送跟进、接收结果和保持连接；稳定性测试持续数分钟，包含多轮心跳，并记录实际时长。
4. 对齐 A／B 的日志时间及对应环境／流，定位 `unknown` 或 `offline` 首先出现在哪一侧。保留完整错误类型，区分 DNS、TCP、TLS、HTTP、WebSocket、设备验证、逻辑流及远端进程状态。
5. 复核帮助程序退出后的持续转发、重新打开 CoFish 后的真实状态查询和显式停止；停止后确认自身配置禁用、原有系统代理不变、其他应用及既有 Codex 进程不受影响。
6. 再补做上游重启、睡眠唤醒及其他代理共存测试。另一台设备上的帮助程序安装／系统授权与正式分发流程单列验收，不能沿用当前 Mac 的成功结果。

只有补齐双机实测和剩余验收，才能更新功能完成状态；成功连接一次不等于稳定性或分发验收完成。

## 证据与资料留存

本机诊断产物留在忽略的 `work/`，不将原始日志、提取的第三方代码、运行包或凭据提交到 Git。本文件保留可独立阅读的结论、地址、限制和后续流程，不依赖这些本机文件才能理解。

| 本机目录 | 内容 |
| --- | --- |
| `work/proxy-companion-354/` | 开发构建 4、签名／测试、扩展启停和远程错误摘要 |
| `work/remote-connection-355/Timeline.json` | 已去除账户及凭据信息的连接时间线，保留原日志行号 |
| `work/phone-connection-356/Connections.json` | 按应用源端口关联的代理连接元数据 |
| `work/phone-connection-356/App-Sockets.txt` | 应用 socket 快照 |
| `work/phone-connection-356/Review.json` | 手机实测结论及采样限制 |

2026-11-20 调查日志位于本机 `~/Library/Logs/com.openai.codex/2026/11/20/`；上述时间线对应当次主进程日志的 12551–12677 行。日志可能轮转，复测时应重新定位，不固定旧文件名或 PID。跨设备分享时仅提取所需时间段及元数据，删除访问令牌、设备证明、账户标识和消息正文。

官方资料（实现可能随版本变化，被控端实际行为仍以对应版本和日志为准）：

- [远程连接产品说明](https://learn.chatgpt.com/docs/remote-connections)
- [官方被控端 WebSocket 实现](https://github.com/openai/codex/blob/main/codex-rs/app-server-transport/src/transport/remote_control/websocket.rs)
- [中继目标地址与消息协议](https://github.com/openai/codex/blob/main/codex-rs/app-server-transport/src/transport/remote_control/protocol.rs)
- [被控端注册与刷新](https://github.com/openai/codex/blob/main/codex-rs/app-server-transport/src/transport/remote_control/server_api.rs)
- [Mihomo 只读连接查询 API](https://wiki.metacubex.one/api/)
