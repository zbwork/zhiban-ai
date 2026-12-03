# Windows 本地执行组件

社区版支持 Windows 10/11 x64，终端用户无需另装 Node、Python、Rust 或 Go。完整构建与验收记录见[社区版 Windows 1.0.0](https://github.com/lightarrives/ReadyAgent/blob/94cbbfc42b03ba8e7b3f74a2945d0950187e7f97/docs/releases/community-windows-1.0.0.md)。

## 构建

构建机需要 Flutter 3.35.6、VS C++/Windows SDK、Python 3.12+、Go 1.26.1+ 和 Inno Setup 6。安装器另需 WinSparkle SDK 与签名有效的 Microsoft WebView2 离线安装器，配置见客户端 `windows/packaging` 和 `scripts/prepare_webview2_windows.ps1`。

`flutter build windows --release` 自动编译 AppContainer/Job broker 和路径 addon，装配固定 Node 24.19.0 与工具宿主。数字员工使用本机安装的 Codex CLI 或 Claude Code CLI。高级技能首次使用时下载所需组件。

## Windows 构建与验收步骤

以下命令在 Windows 10/11 x64 构建机的 PowerShell 中执行，以普通交互用户登录，起点为仓库根目录。

### 1. 检查构建工具

```powershell
flutter --version
python --version
go version
```

### 2. 打包脚本单元测试

```powershell
cd apps/readyagent-app/scripts
python -m unittest test_windows_bundle test_windows_cmake
cd ../../..
```

### 3. 构建客户端

```powershell
cd apps/readyagent-app
flutter build windows --release
cd ../..
```

构建过程中由 `bundle_local_agent_windows.py` 装配 `build/windows/x64/runner/Release/local-agent`。

### 4. 运行包验收

在普通用户的 PowerShell 中检查安装目录里的工具宿主、Office 和隔离能力。

```powershell
./apps/readyagent-app/scripts/verify_windows_install.ps1 -InstallDir 'apps/readyagent-app/build/windows/x64/runner/Release'
```

### 5. 打安装包与安装后验收

```powershell
cd apps/readyagent-app/windows/packaging
iscc /DMyAppVersion=<版本号> installer.iss
cd ../../../..
```

安装后以非提升权限执行，并在该权限下运行工具/续答测试；安装检查与构建检查分别记录：

```powershell
powershell -ExecutionPolicy Bypass -File apps/readyagent-app/scripts/verify_windows_install.ps1 -InstallDir <安装目录>
```

### 6. 真实技能端到端（可选，需要模型账号）

在已安装客户端中打开数字员工「小知」，选择 BeeBridge / gpt-6-astra 和 huashu-design 技能，发送《PPT Skill适用场景与提示词手册》第 3 条原文；技能要求选方向或确认时只回复「按你的建议来，确认，继续」。检查是否先出三方向初稿并停下等待、最终 PPTX 发布时返回的 `quality_issues` 是否被修正，以及最终文件能否打开。

### 常见问题

- `skill-browser.test.mjs` 报浏览器启动失败（崩溃、`Target page, context or browser has been closed`）：AppContainer 中 Chromium 所需的权限与 macOS 不同，保留完整测试输出反馈，不要关闭隔离或改用系统 Chrome 规避。
- 受控 shell 的默认资源上限是整棵进程树 CPU 60 秒、内存 1 GB、32 个进程；多页 deck 渲染若报 cpu/rss 上限，记录页数与耗时后再评估是否调整，不要直接放开。

## 隔离边界

- 每个子进程使用新的 AppContainer/SID 和 kill-on-close Job。目录只增加该临时 SID 的权限，退出撤销同一 SID，不恢复整份旧 ACL。
- 默认无网络 capability；只把固定 broker 端口转换为受控 named pipe。经用户确认的 full 命令才获得网络和主目录授权。
- full 的持久化保护目录若不存在，必须位于已授权可写根下；先创建目录并固定不可替换的句柄，再施加唯一 SID 的拒绝 ACL。退出后仅尝试清理本次创建且仍为空的目录；不丢弃保护规则。
- Program Files 等只读安装树使用安装器授予的 AppContainer RX。普通客户端不请求权限提升，不改防火墙或 loopback exemption。
- 进程挂入 Job 后才恢复执行；父进程死亡或 broker 被结束，整棵受管进程树随 Job 结束。

Windows 11 x64 构建机的结果记录在发布文档中；Windows 10、Windows ARM64 原生包、真实模型与 GUI 各页面验收须分别报告，不能用组件测试代替。
