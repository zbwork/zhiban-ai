# ReadyAgent · Windows 自动更新发布流程（WinSparkle）

完整设计见 `docs/features/F18-client-desktop-shell.md` §6。本目录是发布侧产物。

## 一次性准备

### 1. WinSparkle SDK（编译时）

下载 WinSparkle release（https://github.com/vslavik/winsparkle/releases），解压后任选一种方式让 CMake 找到：

- 解压到 `apps/readyagent-app/windows/runner/third_party/WinSparkle/`（免配置，已被 .gitignore 排除），或
- 设环境变量 / CMake cache：`WINSPARKLE_DIR=<解压目录>`

目录需包含 `include/winsparkle.h` 与 `x64/WinSparkle.lib` + `x64/WinSparkle.dll`。
未配置时 Windows 不编入更新 bridge，`com.lightarrives.readyagent/update` 运行期为 MissingPlugin（不影响其余功能）。

### 2. EdDSA 签名密钥

Windows 使用独立的 Ed25519 密钥。公钥位于本目录的 `ed25519-public-key.txt`，构建时编入客户端。发布机保管对应的 PEM 私钥。

### 3. Inno Setup

安装 Inno Setup 6 和简体中文语言包，构建 Release 后用本目录的 `installer.iss` 生成 EXE，例如 `iscc /DMyAppVersion=1.0.6 installer.iss`。安装器会检查产物中是否包含 WinSparkle.dll。

## 发布更新

使用最终 EXE 生成签名清单，并将两者上传到同一版本的 GitHub Release。命令和命名规则见[社区版发布流程](../../README.md#社区版-github-release-自动更新)。
