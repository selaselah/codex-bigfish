# CoFish

![CoFish：陪你把任务，一锅锅完成](docs/images/cofish-cover.png)

基于 Unity 的 macOS 3D 桌面伴侣，适配大肥鱼角色的二头身比例、圆润手形与程序动作。

支持透明置顶窗口、拖动、中文右键菜单、表情切换、鼠标跟随，以及挥手、行礼、小憩、小碎步和欢呼。默认窗口为 240×320 原生点，30 FPS。

macOS 右键菜单采用原生玻璃样式；“设置… → 外观”提供“隐藏 Dock 图标”开关，选择会在重启后保留。

菜单中的“透明代理搭档…”提供系统代理读取、HTTP／HTTPS／ALL_PROXY 配置和端口测试，点击“应用配置并重启 Codex”后确认重启；Codex 未运行时则应用并启动。自动识别 Codex.app 或新版 ChatGPT.app，只给新启动的 Codex 设置代理环境，不修改系统代理；读取配置只填入表单。关闭 CoFish 不会退出由它启动的 Codex。实现与验证范围见[原生组件说明](Native/FishStatusGlass/README.md)。

另有无需重启 Codex 的独立透明代理正在开发，**尚未完成双机端到端验收**。远程连接流程、接口地址、手机实测及后续测试安排见[远程连接调查与代理联调](docs/remote-connections.md)。

## 首次使用

当前构建面向 **Apple Silicon、macOS 12 及以上**；系统原生 Liquid Glass 需要 macOS 26。打开完整的 `CoFish.app`（本仓库构建路径仍为 `Builds/RebuiltBigFish.app`），首次会显示接入引导。已在本机使用 Codex 时，点击“连接”即可；自定义数据目录可通过“选择位置…”指定。

应用已内置离线监听组件和 Python 运行时，用户无需安装 Python、Homebrew、Xcode、运行终端命令或配置 hooks/API Key。首次连接前不读取聊天；连接后仅在本机提取任务状态、标题及最近公开助手消息，不上传数据。监听随 CoFish 启动，断开或退出时停止。以后可从顶部菜单栏或应用菜单的“连接 Codex…”管理连接，已连接时该项显示勾选图标；“设置…”保留独立窗口与 ⌘, 快捷键。已有旧版后台监听器时，点击“连接”，应用会备份并停用旧服务，避免重复监听。

这是功能接入方面的开箱使用流程；当前本地包仍使用 **ad-hoc 签名，未做 Developer ID 签名或 Apple 公证**，从网络下载后的 Gatekeeper 首次运行流程尚未完成发行验证。Codex 本地日志格式也不是稳定公开 API，客户端升级后需要验证兼容性。

## 重建模型

桌宠默认使用[三渲二角色](Assets/DesktopFish/Cel5K/CoFish.prefab)。它沿用[原版 5K 角色](Assets/DesktopFish/Rebuilt5K/BigFish.prefab)的 4,999 个三角面、58 根骨骼和 6 个表情通道，两个版本可分别在 Unity 中打开。原版的 Blender 和 GLB 建模文件位于 [Modeling/RebuiltBigFish](Modeling/RebuiltBigFish/)。

三渲二版的[发丝原画](Modeling/Cel5K/HairSilk.jpg)与[虹膜、发箍、衣领、脸颊和裙摆的矢量稿](Modeling/Cel5K/CharacterArt.svg)共用一张 1024 像素图集。刘海按每束自己的根部和梢部定位，后发采用连续环绕的画面。[角色着色器](Assets/DesktopFish/Cel5K/CelInk.shader)把这些图案与分层明暗画到随骨骼运动的表面。修改原画或 SVG 后，在仓库根目录运行 `python3 Modeling/Cel5K/render_art.py` 重新导出图集。修改网格的贴图坐标时，选择 **Desktop Fish → Cel Illustration → Rebuild character assets**。

## 构建

当前应用版本为 **0.1.0**。版本与构建号统一由 [`version.json`](version.json) 管理，菜单会显示应用版本；递增版本、校验与生成发行包见[版本管理流程](docs/versioning.md)，用户可见变化记录在[更新记录](CHANGELOG.md)。

1. 安装 Unity **2022.3.22f1 Apple Silicon** 和 Xcode 27（原生设置模块使用 macOS 27 SDK；运行时保留 macOS 12 兼容分支）。
2. 在 Unity 中打开[桌宠场景](Assets/DesktopFish/Cel5K/DesktopFish.unity)。选择 **Desktop Fish → Cel Illustration → Compare with original** 可在同一机位预览两个版本的待机、摇柄和欢呼动作。
3. 执行 `./Build.command`，或选择 **Desktop Fish → Rebuilt Model → Build macOS App**。应用位于 `Builds/RebuiltBigFish.app`。
4. 修改原版几何模型后，按照 [Blender/GLB 建模流程](Modeling/RebuiltBigFish/README.md)同步生成交换文件。

应用显示名称为 **CoFish**，采用用户修订的[分层头像图标](Design/CoFish/Icon-v6/README.md)与[单色菜单栏图标](Design/CoFish/MenuIcon-v7/README.md)；菜单栏分别提供“连接 Codex…”和“设置…”入口，图标左键、右键都打开同一份菜单。构建文件仍保留为 `Builds/RebuiltBigFish.app`。完整重建会自动编译并应用已选图标。

重建版使用独立的 macOS 应用标识 `local.desktop.rebuiltbigfish`，可与旧版同时运行；原有公司名、产品名和状态文件路径保留，现有状态联动接口继续共用。

命令行可通过 `UNITY_EDITOR_PATH` 环境变量或本机 `.unity-editor-path` 文件指定 Unity 可执行文件。重建模型的构建不需要导入额外角色包。

## 本地状态接口

```sh
python3 set-state.py working
python3 set-state.py complete
python3 set-state.py idle --action wave
```

状态包括 `idle`、`working`、`complete`、`waiting`、`error`；动作包括 `wave`、`bow`、`doze`、`step`、`cheer`。

桌面 Codex 自动状态联动：优先使用上述应用内接入；旧的手动监听器及 CLI hooks 仅保留为开发用途，不与内置接入同时运行。官方 Mini 继续负责聊天，Unity 作为独立 3D 窗口响应状态。详见 [接入说明](Integrations/codex/README.md)。

macOS 26 及以上的状态条与任务卡片统一采用系统原生 Regular Liquid Glass。窗口显示优先级（普通浮动层3、原UniWinC置顶101及控制中心遮挡）、左右缺像素的半像素对齐过程，以及卡片半截裁剪／入栈窗口伸缩处理，统一记录在 [原生玻璃与窗口开发文档](Native/FishStatusGlass/README.md)。

每个聊天最多一张卡片、一个锅或米饭碗。任务完成后，锅盖弹起、米饭碗出现，卡片变绿；点击锅或米饭只把对应卡片置顶，只有一个任务时也不直接打开聊天或确认完成。点击绿色卡片或其关闭按钮，卡片与米饭一起消失；点击绿色卡片还会打开原聊天。继续这个聊天时视为已读，原卡片原位变回白色，更新为新一轮任务，米饭碗换回工作锅；不会为每个turn累积卡片。没有继续对话或确认的最新完成结果会跨重启保留，已完成项不计入工作数量。

宠物下方状态栏作为插件 Dock，使用一个原生玻璃胶囊，以竖向 divider 分成两组：左组依次是 **插件抽屉、气泡卡片、Remote Viewer** 三个图标，右组显示“休息中／工作中·N项”等状态文字及当前插件的工具。点击后，上方界面以淡入上浮、淡出下沉和插件切换过渡响应；按钮保持系统默认反馈。抽屉在状态栏上方以原生玻璃气泡列出插件；默认气泡卡片保留收缩／堆叠／展开及原有动画，右侧工具负责展开／折叠。Remote Viewer 作为独立入口，在状态栏上方的玻璃气泡内按 **本机／remote Tab → 项目 → 任务** 组织，提供刷新和收起／显示工具。切换插件保留各自状态，不需要设置开关。点击锅碗仍定位当前任务界面的对应任务；工作数量和锅碗始终保留所有环境。接入方式见 [任务管理与 remote 分组](Integrations/codex/REMOTE.md)。

电饭锅和米饭碗保持原尺寸，共用固定摆放位置，完成后米饭落回原锅的位置。每堆从下往上按 **3、3、2、1** 摆放，每堆最多9个；更多任务在前方另起一堆。锅变米饭时其他锅碗不换位；通过卡片确认完成、米饭消失后，只由同堆最近的上层锅碗逐层落下补位，带加速下落与轻微回弹。上方没有可补的锅碗时保留空位，同层其他位置不动；允许相互遮挡，不缩小人物或拉远相机。被遮住的任务仍可从任务卡片访问。插线板按需升级，本次运行中不降级；重启后按任务数重新决定。

## 实现与验证

重建模型的顶点、拓扑、骨骼、纹理和表情由工程生成。当前 Unity macOS 构建通过；本轮后发拓扑调整后检查了 8 个头部跟随、摆动和工作状态样本，覆盖无效顶点与画面边界。此前做过 150 个动作姿势检查，本轮未重复全套。GLB 已检查纹理、UV、顶点颜色、骨骼和初始表情权重。尚未专项测量 CPU/GPU 帧耗时，动作检查不等于视觉效果达到参考水平。

正面、35 度和侧面预览由 `FishRebuiltModel.RenderAngles` 生成。设计与旧版验证记录见 `README.txt` 和 `STYLE_REVIEW.txt`；本地视觉对照工具需要另外准备参考文件。

视觉与动作参考：[PC2005-cloud/dsh-pet](https://github.com/PC2005-cloud/dsh-pet)。运行时使用自身的 3D 网格与程序动作。

开源依赖包括 MToon（UniVRM 0.128.1）、UniWindowController 0.9.8、离线 meshoptimizer，以及打包的 CPython 运行时；各自许可随源码／应用保留，运行时来源与许可见 [RuntimeNotices](Integrations/codex/RuntimeNotices/README.txt)。这些依赖许可不代表角色或美术素材已获得分发授权。
