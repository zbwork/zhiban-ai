# Windows 本地执行组件

社区版支持 Windows 10/11 x64，终端用户无需另装 Node、Python、Rust 或 Go。完整构建与验收记录见[社区版 Windows 1.0.0](../../../../docs/releases/community-windows-1.0.0.md)。

## 构建

构建机需要 Flutter 3.35.6、VS C++/Windows SDK、Python 3.12+、[uv](https://docs.astral.sh/uv/)、Go 1.26.1+、Rust 1.99.1 和 Inno Setup 6。安装器另需 WinSparkle SDK 与签名有效的 Microsoft WebView2 离线安装器，配置见客户端 `windows/packaging` 和 `scripts/prepare_webview2_windows.ps1`。

`flutter build windows --release` 自动编译 AppContainer/Job broker 和路径 addon，装配固定 Node 24.19.0、DSH、Codex 0.172.0 兼容构建、技能 Python 和技能浏览器。Codex 源码、补丁、工具链、二进制摘要校验全部保留；`ZHIBAN_CODEX_BUILD_CACHE` 可指向构建机已有的短路径缓存。组件自检不过、缺技能 Python 或浏览器都不能生成运行包。

## Windows 构建与验收步骤

以下命令在 Windows 10/11 x64 构建机的 PowerShell 中执行，以普通交互用户登录，起点为仓库根目录。

### 1. 检查构建工具

```powershell
flutter --version
python --version
uv --version
go version
rustc --version
```

Python 需 3.12 及以上；`uv` 只用于准备随包 Python，终端用户不需要。Inno Setup 6 用于第 6 步，确认 `iscc` 在 PATH 中或使用其完整路径。

### 2. 准备技能 Python

```powershell
cd services/dsh-runtime
python scripts/prepare-skill-python.py
```

产物在 `services/dsh-runtime/native/python-win32-x64`，包含 Python 3.12.12 与 `scripts/skill-python-requirements.txt` 中的固定依赖（python-pptx、PyMuPDF、Pillow、Python playwright 1.63.0 等）。脚本结束时会输出 `skill-runtime-ok`。

该目录已存在时脚本拒绝覆盖。依赖清单有变化（例如旧目录没有 playwright）时，先删除整个目录再执行：

```powershell
Remove-Item -Recurse -Force native/python-win32-x64
python scripts/prepare-skill-python.py
```

### 3. 准备技能浏览器

```powershell
python scripts/prepare-skill-browser.py
```

下载 Playwright 的 Chromium headless shell 153.0.8010.12（r1243，`win64` 包），按脚本内固定 SHA-256 校验后解压到 `native/ms-playwright-win32-x64/chromium_headless_shell-1243`，结束时输出 `skill-browser-ok`。Node 与 Python 的 Playwright 共用这一目录，运行时不联网下载、不借用系统 Chrome/Edge。校验值不符会直接失败，不要跳过校验。

确认两个准备产物都在：

```powershell
Test-Path native/python-win32-x64/python.exe
Test-Path native/ms-playwright-win32-x64/chromium_headless_shell-1243/chrome-headless-shell-win64/chrome-headless-shell.exe
native/python-win32-x64/python.exe -c "import pptx, fitz, playwright.sync_api; print('ok')"
cd ../..
```

### 4. 打包脚本单元测试

```powershell
cd apps/zhiban-app/scripts
python -m unittest test_windows_bundle test_windows_cmake
cd ../../..
```

### 5. 构建客户端

```powershell
cd apps/zhiban-app
flutter build windows --release
cd ../..
```

构建过程中由 `bundle_local_agent_windows.py` 装配 `build/windows/x64/runner/Release/local-agent`。缺少第 2、3 步产物时报 `error ZB1002: Missing Windows skill Python…` 或 `Missing Windows skill browser…`，按提示补齐后重新构建。

### 6. 运行包验收

构建后运行组件测试（仓库根目录，交互用户会话）：

```powershell
$bundle = (Resolve-Path 'apps/zhiban-app/build/windows/x64/runner/Release/local-agent').Path
$env:COMMUNITY_RUNTIME_TEST_ROOT = Join-Path $bundle 'dsh-runtime'
& "$bundle/node/node.exe" --test --test-concurrency=1 services/dsh-runtime/test/community-runtime.test.mjs services/dsh-runtime/test/community-attachments.test.mjs services/dsh-runtime/test/codex-transport.test.mjs services/dsh-runtime/test/community-windows.test.mjs
```

技能渲染与交付相关测试（全部使用本机夹具，不需要模型账号或调用费用）：

```powershell
& "$bundle/node/node.exe" --test --test-concurrency=1 services/dsh-runtime/test/skill-browser.test.mjs services/dsh-runtime/test/esm-module-root.test.mjs services/dsh-runtime/test/deck-quality.test.mjs services/dsh-runtime/test/deliverable-paths.test.mjs services/dsh-runtime/test/community-artifacts.test.mjs services/dsh-runtime/test/codex-tool-guide.test.mjs
```

`skill-browser.test.mjs` 在真实 AppContainer 受控 shell 中验证：Node 以 ESM 方式导入随包 pptxgenjs、pdf-lib、playwright；随包 headless shell 截图并导出 PDF；随包 Python playwright 启动浏览器。它显示 skipped 说明运行包里没有浏览器目录，需回到第 3 步。

### 7. 打安装包与安装后验收

```powershell
cd apps/zhiban-app/windows/packaging
iscc /DMyAppVersion=<版本号> installer.iss
cd ../../../..
```

安装后以非提升权限执行，并在该权限下运行工具/续答测试；安装检查与构建检查分别记录：

```powershell
powershell -ExecutionPolicy Bypass -File apps/zhiban-app/scripts/verify_windows_install.ps1 -InstallDir <安装目录>
```

### 8. 真实技能端到端（可选，需要模型账号）

在已安装客户端中打开数字员工「小知」，选择 BeeBridge / gpt-6-astra 和 huashu-design 技能，发送《PPT Skill适用场景与提示词手册》第 3 条原文；技能要求选方向或确认时只回复「按你的建议来，确认，继续」。检查是否先出三方向初稿并停下等待、最终 PPTX 发布时返回的 `quality_issues` 是否被修正，以及最终文件能否打开。

### 常见问题

- `skill-browser.test.mjs` 报浏览器启动失败（崩溃、`Target page, context or browser has been closed`）：AppContainer 中 Chromium 所需的权限与 macOS 不同，保留完整测试输出反馈，不要关闭隔离或改用系统 Chrome 规避。
- 受控 shell 的默认资源上限是整棵进程树 CPU 60 秒、内存 1 GB、32 个进程；多页 deck 渲染若报 cpu/rss 上限，记录页数与耗时后再评估是否调整，不要直接放开。
- `prepare-skill-browser.py` 使用系统自带 `curl.exe`；公司代理导致下载失败时先在构建机配置代理，再重新执行，校验值不变。

## 隔离边界

- 每个子进程使用新的 AppContainer/SID 和 kill-on-close Job。目录只增加该临时 SID 的权限，退出撤销同一 SID，不恢复整份旧 ACL。
- 默认无网络 capability；只把固定 broker 端口转换为受控 named pipe。经用户确认的 full 命令才获得网络和主目录授权。
- full 的持久化保护目录若不存在，必须位于已授权可写根下；先创建目录并固定不可替换的句柄，再施加唯一 SID 的拒绝 ACL。退出后仅尝试清理本次创建且仍为空的目录；不丢弃保护规则。
- Program Files 等只读安装树使用安装器授予的 AppContainer RX。普通客户端不请求权限提升，不改防火墙或 loopback exemption。
- 进程挂入 Job 后才恢复执行；父进程死亡或 broker 被结束，整棵受管进程树随 Job 结束。
- Codex 为固定版本原生程序，经专用 TCP listener 和 named pipe 访问 broker；不借助全局 Codex 或 Node preload 伪造原生网络限制。

Windows 11 x64 构建机的结果记录在发布文档中；Windows 10、Windows ARM64 原生包、真实模型与 GUI 各页面验收须分别报告，不能用组件测试代替。
