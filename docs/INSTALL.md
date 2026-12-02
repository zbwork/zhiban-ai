# 社区版启动说明

## 桌面本地使用（默认入口）

客户端默认免登录启动，不需要启动 Docker Compose 或填写 Bus 地址。进入「模型服务」选择服务商并保存自己的 API Key，再与内置小知或自建数字员工聊天；服务商顺序保持现有配置。内置模型地址与文本模型沿用目录，必要时可手动修改。

员工、聊天记录和已安装技能信息保存在应用支持目录下的 `community_workspace_v1.db`，不会按旧服务端缓存的 30 天规则清理。备份时先退出客户端，再复制该文件。API Key 以明文独立保存在应用支持目录的 community-credentials 中（模型为 .key 文件，工具为 tools/*.json），不包含在 SQLite 备份里。macOS/Linux 目录 0700、文件 0600；当前用户权限的程序及备份可读取。更新前保存在钥匙串的 Key 不自动迁移，需重新填写一次。会话内容是本地明文，发送时将交给你选定的模型服务商。

自动任务免登录在本机运行，支持新建、编辑、暂停、删除、立即执行及本地历史。客户端关闭期间不执行，重开后到期任务合并补执行一次；沿用员工模型、目录与工具审批。详见[本地定时任务](requirements/local-scheduled-tasks.md)。

本地技能广场提供六个随客户端分发的 PPT 技能、资源和示例。进入「技能广场」打开「使用」菜单，选择「在 ReadyAgent 中使用」并发送本轮资料。技能包安装时校验内容，安装阶段不会执行包内脚本。打包的技能可以离线安装；调用在线文本与生图模型需要对应服务。技能资源请连同应用支持目录中的 `community-skills` 一起备份。[本地工作区需求与技能清单](design/curated-community-workspace.md)

上传附件的原文件会复制到授权工作目录中的独立 attachments-* 子目录，供本地工具处理；源文件保留。删除员工会清理聊天、上传附件和员工私有运行数据；用户工作目录（包括导入副本、已生成文件）和其他员工的数据保留。单次消息含附件文字最多 150000 字符，历史只向模型发送最近的有界内容，数据库记录不裁剪。

## macOS 源码构建前置

桌面端直接启动本地工作区。

macOS 和 Windows 均使用 `services/community-runtime/package-lock.json` 打包本地工具宿主和技能依赖。桌面员工调用用户本机安装的 Codex CLI 或 Claude Code CLI。

先在仓库根执行 `cd apps/zhiban-local-bridge && go mod vendor`，按 go.mod/go.sum 准备桥接依赖，再返回仓库根。macOS 与 Windows 的桌面打包都使用 vendor；macOS 打包阶段刻意关闭网络且使用隔离模块缓存，因此单独执行 go build 成功不能代替此准备步骤。vendor 由构建者生成，已加入 Git 忽略规则，不提交到源码仓库。macOS 工程中的 CocoaPods 资源复制构建步骤需要保留并提交；它引用 pod install 生成的资源清单，不包含本机绝对路径。

桌面使用 Flutter、Xcode、CocoaPods 与原生 DingRTC SDK。DingRTC 二进制不随源码分发；进入 `apps/zhiban-app` 后先执行 `flutter pub get`，再执行 `./scripts/install_dingrtc_macos_sdk.sh`，脚本从阿里云官方地址下载 3.9.0 SDK 并执行 pod install，最后执行 `flutter build macos --debug` （无需 Bus 地址参数）。SDK 使用受阿里云原授权约束。跳过安装步骤会在 DingRtcBridge.swift 报找不到 DingRTC 模块。详细 SDK 说明位于 `apps/zhiban-app/macos/Frameworks/DingRTC/README.md`。

### 准备 macOS 双架构技能运行环境

在仓库根目录分别执行以下命令。Apple Silicon 构建机交叉打 Intel 包时需要 Rosetta 2，以运行 Intel 版解释器和成品自检。

```sh
for arch in arm64 x64; do
  python3 services/community-runtime/scripts/prepare-skill-python.py --arch "$arch"
  python3 services/community-runtime/scripts/prepare-skill-browser.py --platform darwin --arch "$arch"
done
```

两个 DMG 分别使用 Xcode 的 `ARCHS=arm64` 和 `ARCHS=x86_64` 归档、签名和公证。Intel 版使用 PyMuPDF 1.28.2 提供 PDF 读写和渲染，未包含 PyMuPDF 2.2 的机器学习版面分析模块。图片式 PPTX 的生成、保存和重新打开均使用同一套流程。

## 平台发布验收清单

发布桌面安装包前请核对以下项目。

1. 支持的操作系统、架构及工具链版本。
2. 对应发布版本的下载或源码获取方式、校验方式和签名状态。
3. 配置样例位置、每个必填字段的用途与获取方式；仅使用部署者自己的配置。
4. 经过验证的一键启动、初始化、首次登录和示例对话步骤。
5. 桌面客户端构建/运行与连接本地服务的步骤。
6. 可选能力启用方式、缺失时行为、健康检查与常见问题。
7. 停止、升级、备份及回退步骤，说明哪些操作保留或删除数据。

不要使用未经过验证的临时命令或真实商业参数填充本页。问题反馈见[支持渠道](../SUPPORT.md)。


## 本地开发工具

打开桌面端即可使用，无需登录。点击左下角头像 → **本地开发工具**。Codex 和 Claude 分别提供 **API 设置**：

1. 先在「模型服务」配置并启用服务商、模型和自己的 API Key。Codex 要求 OpenAI Responses，Claude 要求 Anthropic Messages。
2. 在本地开发工具的「API 设置」中从原模型选择器选择配置并保存。地址、模型与 Key 自动取自模型服务，不提供手动填写；缺少配置时点击「管理模型服务」。
3. 按卡片提示安装工具、应用配置并检测连接。原有工具配置会沿用备份与恢复流程。

支持 HTTPS 地址；本机模型服务可使用 loopback HTTP 地址。社区版不访问系统钥匙串或 DPAPI，配置以明文保存。macOS/Linux 限制文件仅当前用户读写，Windows ACL 尚未验证。退出 ReadyAgent 登录不会清除你的个人 Key。

本地数字员工使用已在这台电脑上安装并登录的 Codex CLI 或 Claude Code CLI。创建或编辑员工时选择本地引擎，内置助手小知可在员工详情中设置引擎。具体模型由所选 CLI 的配置和会话决定。工作目录在对话中选择。手动对话和自动任务共用这位员工的会话。

运行数据、工具时间线和生成文件快照保存在应用支持目录 community-runtime 与 SQLite 中；输出也留在所选工作目录，不上传云盘。备份完整历史时同时保存 community_attachments、community_avatars、community-runtime 和 SQLite；Key 位于独立 community-credentials 目录，不在聊天数据库中。
