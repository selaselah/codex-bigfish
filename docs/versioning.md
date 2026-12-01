# CoFish 版本与发布

默认只修改代码并做必要验证。**只有用户明确要求时，才执行正式构建、应用包更新、打包或递增版本／构建号。** 独立 fixture 的编译和验证不生成发行包，不替换正在运行的应用。

根目录 [`version.json`](../version.json) 是应用版本的唯一配置。初始基线为 **0.1.0，构建 1**，当前值用 `python3 Tools/cofish_version.py show` 查看。

- `version`：面向用户的三段版本号。修复使用 patch，新增功能使用 minor，不兼容变化使用 major。
- `build`：每次准备新的发行构建时递增的整数。同版本重新出包也递增，避免不同内容共用同一发行编号。
- `work/`、`outputs/CoFish-303/` 等开发轮次是历史验证编号，不是应用版本；监听器或第三方插件的内部版本也独立保留。

日常检查与递增，从仓库根目录执行：

```sh
python3 Tools/cofish_version.py show
python3 Tools/cofish_version.py bump patch  # 0.1.0 (1) -> 0.1.1 (2)
python3 Tools/cofish_version.py bump minor  # 新增功能，低位归零
python3 Tools/cofish_version.py bump major  # 不兼容变化，低位归零
python3 Tools/cofish_version.py bump build  # 只增加构建号
python3 Tools/cofish_version.py check
```

以上 bump 命令是互相独立的示例，不需要依次执行。命令同时更新 `version.json` 与 Unity `ProjectSettings/ProjectSettings.asset` 的应用版本和 macOS 构建号，不改变其他平台的构建号。若两处已有冲突，命令停止，先核对差异再处理。版本递增是显式操作，普通构建、启动或打开菜单不会自动增加。

所有 macOS Unity 构建都会先由 `FishAppVersion` 从配置应用版本，写入 `CFBundleShortVersionString`／`CFBundleVersion`。后续品牌打包验证这两个字段并附带 `Contents/Resources/CoFish-Version.json`，拒绝用原生刷新把旧 Unity 包改标为新版本。菜单栏和宠物右键菜单直接读取应用元数据，显示 `CoFish 0.1.0`。

当前已选的 4999 三角面模型可用保存场景进行运行时构建，避免重新生成模型：

```sh
"$UNITY_EDITOR_PATH" -batchmode -projectPath "$PWD" \
  -executeMethod DesktopFish.Editor.FishCompletionValidation.BuildApplication \
  -quit -logFile Logs/release-build.log
python3 Tools/cofish_version.py check --app Builds/RebuiltBigFish.app
python3 Tools/cofish_version.py package
```

构建前创建 `Logs`，并将 `UNITY_EDITOR_PATH` 指向 Unity 2022.3.22f1。检查完整日志中没有编译错误或异常，且有构建成功标记。**不加 `-nographics`**：本项目的无图形构建会触发 SkyManager 无法更新环境／反射探针，可能移除场景中已缓存的探针；遇到这个警告须停止发行检查并处理场景数据，不能只按成功退出码验收。版本变化后须完整构建 Unity Player。`Builds/BigFatBlueFish.app` 是保留的旧应用，不能覆盖。

打包输出示例：

```text
outputs/releases/0.1.0-build.1/
  CoFish-0.1.0-build.1-AppleSilicon.zip
  release.json
```

ZIP 内的应用名为 `CoFish.app`。打包器核对配置、Unity 设置、应用身份、版本清单和深层签名，验证 ZIP CRC 后才交付目录。`release.json` 记录版本、构建号、文件名和 SHA-256；同编号发行目录已存在时拒绝覆盖。生成文件保持在 Git 忽略目录，版本配置、流程和 [`CHANGELOG.md`](../CHANGELOG.md) 入库。

发布时更新更新记录、验证、提交，再按实际发布版本创建 `v0.1.0` 这样的 Git 标签；工具不自动提交、打标签、推送或上传 Release。当前签名仍为本地 ad-hoc，版本管理不改变现有签名／公证状态。
