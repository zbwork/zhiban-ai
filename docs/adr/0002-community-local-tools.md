# ADR 0002：免登录本地开发工具与数字员工执行

凭据决策：模型与Bridge BYOK使用应用私有明文文件，重启保留；目录0700/文件0600（macOS/Linux）。不读取旧钥匙串，旧Key需重新填写。用户明确接受明文风险，详见本地工作区需求“本地明文凭据”。

## 决策与边界

社区版复用既有本地开发工具页面、Bridge BYOK 设置及备份/恢复机制，开放头像菜单入口。检测、安装、API 设置、启动不依赖产品登录，不注册设备、不拉取产品目录。原商业路径保持不变。

数字员工使用独立 community desktop helper 入口，复用 DesktopEngine、CodexDesktopEngine、DesktopBroker、LocalSupervisor、LocalPolicy 和原文件/命令/Office 工具，不复用 DesktopChannel。无 JWT、远程设备注册或 Bus 租约。本地 scope 明确为 community/device-local；session 是 helper 生命周期随机 ID，不冒充服务器账户。每轮任务限时 60 分钟（2026-11-29 长文档实测后调整；客户端等待 61 分钟），父进程管道关闭或停止撤销执行能力。

真实模型 Key 仅从应用私有凭据文件读取，经父子进程 stdin 进入宿主内存；工作进程仅取得随机、按任务隔离的回环访问能力。Key 仅持久化于专用凭据文件，不进入 argv、环境、普通配置文件、SQLite 或错误日志。模型代理固定到用户配置的 HTTPS 服务商（本机允许 HTTP），禁止重定向；不接受模型或工具指定上游地址。Codex 使用 Responses 协议，服务商必须兼容；不静默替换模型或引擎。DeepSeek Harness 支持 OpenAI compatible / Anthropic messages，其他协议继续保留原文本请求。

默认工作目录在用户文档目录的知办AI/community/device-local 下，每员工独立。只读与新增文件沿用 assist；覆盖、删除、shell 等沿用原审批策略，由原确认弹框展示真实操作后处理。拒绝、超时、停止均不得继续执行。文件访问及命令进程保留系统隔离，不能为免登录绕过 sandbox。生成文件留本地，不上传云盘。

每轮独立 helper，员工运行数据放在应用支持目录 community-runtime/<员工 UUID>，可并行隔离，结束关闭 helper。原输入区 AgentControlButton 选择模型/工作目录；目录通过系统选择器授权，创建/编辑保留该员工目录。未选择则使用独立默认目录。完整访问模式本轮不开放，默认 assist 不提升为 full。输出从已验证 ArtifactStore 复制到私有 outputs/<run> 快照，原消息附件组件打开；重写工作文件不破坏历史快照。SQLite v6 增加 timeline，重启仍保留工具调用状态。

未适配 Harness 的 Google 原生协议继续文本分析，不显示执行成功或自动切换服务商；Codex 明确要求 OpenAI compatible / Responses，发送前拒绝不兼容协议。

## 行业最佳实践与 EasyO 适配性

来源：[Agent Skills](https://agentskills.io/specification)、[Codex app server](https://developers.openai.com/codex/app-server/)、[Claude Code third-party integrations](https://docs.anthropic.com/en/docs/claude-code/third-party-integrations)、[OWASP Secrets Management](https://cheatsheetseries.owasp.org/cheatsheets/Secrets_Management_Cheat_Sheet.html)。

行业做法：本机工具与模型认证分离、按任务最小授权、写文件/命令需要明确权限、凭据独立安全存储。当前上下文：仓库已有安全 broker/执行器和 Bridge BYOK，但社区聊天未接入。采用 adapt：增加独立启动适配器，保留执行器和审批；adopt 原 Bridge BYOK/备份恢复。不采用伪造登录、复制新的 agent loop、在普通配置中复制 Key或把技能简介当可执行包。官方文档地址在开发网络返回不可用内容，具体协议以已锁定 SDK 和已有集成测试为准，不据此声称新版本兼容。

## 验收

### 社区版生图接入（2026-11-29）

社区入口注册复用的 `image_generate` 工具，使用当前任务已配置的 OpenAI compatible 模型服务调用 `images/generations`。推理模型与图片模型分离：对话模型不切换，图片工具默认 `gpt-image-2`；增加 `1536x864` 供 16:9 演示页使用。Anthropic 原生协议目前返回生图不可用，不猜测其他服务地址。

凭据仅来自父进程选择的 route。禁止重定向；返回的图片 URL 通过已有公共地址校验下载器读取，不携带模型凭据。响应体有大小限制，支持 base64 PNG 和 URL 返回，图片沿用工作区写入、ArtifactStore 和原附件交付组件。前端样式不变。

每次生成有任务范围内的 operation ID。提交前写入私有标记，成功结果保存在私有缓存；同一操作重复调用复用缓存或进行中的请求。若已提交但结果未知，拒绝自动再次付费提交，要求核对结果。生成请求跟随任务取消，并有 6 分钟超时。不因接入生图而修改员工提示词或技能确认、审阅规则。

- 无 token 可从头像打开原本地开发工具页，检测无产品网络请求，API 设置/恢复沿用 Bridge。
- 员工创建/编辑选择本地引擎并回显；模型仍只在对话中选择。
- 模型通过本地 broker 调用真实文件读写与 shell；危险操作先审批；拒绝和停止阻止后续执行。
- 聊天和结果本地持久化，失败不伪报成功，工具缺失或协议不兼容给出明确提示。
- 现有员工、消息、技能及商业模式行为保留；自动任务按本地定时任务需求使用本机调度，不要求登录。


## Codex 桌面技能环境对齐（2026-11-29）

- 保留 Codex App Server。社区版补齐 `view_local_image` 和完整技能脚本路径，Python 3.12 及 PPTX/SVG/PDF 依赖随运行时打包；`python3` 不再落到依赖开发工具的系统占位程序。macOS 构建前执行 `python3 services/community-runtime/scripts/prepare-skill-python.py`。
- 经客户端校验的技能快照按内容哈希物化到不含凭据的目录，允许受限脚本读取完整相对依赖，不开放 ledger、凭据或运行配置目录。
- 对话历史兼容社区版 JSON 数组与原有 JSONL。隔离 Codex 状态按账号、设备、会话、工作目录、模型、提示词和技能版本保留；helper 凭据轮换不新建对话，后续 turn 经 `thread/resume` 继续并覆盖当前 broker 地址。
- 消息选用的技能走 Codex 原生技能通道：桥接以本轮技能快照目录调用 `skills/extraRoots/set`，经 `skills/list` 发现快照内技能后，在 `turn/start` 以 `{type:"skill",name,path}` 选中，与桌面客户端点选技能一致；同一线程只注入一次，确认轮沿用线程历史。选用技能时，开发者指令声明技能工作流程（候选、确认、等待用户选择）优先于通用 Office 建议，平台工具只提供能力。会话键版本升到 3。
- Codex 引擎的员工指令不再附带完整工具 JSON 目录（该文字备份为 DSH/DeepSeek 占位工具名问题而加，Codex 经 MCP 已收到真实 schema），改为工具名加一句说明的索引；DSH 仍保留完整备份。平台生图 image_generate 作为"环境自带生图工具"告知技能：图片写入工作目录再引用，PPT 中只作局部配图，文字与数据保持可编辑，除非用户明确要求整页图片；不提供技能 gen_image.py/API key 路径。交付声明可用工作目录内相对路径，同名文件在不同子目录时按发布路径匹配；生图对嵌套路径按相对路径自动声明。
- PPTX 交付质检（`deck-quality.ts`）：`publish_artifact` 与 `office_create` 发布 PPTX 后返回 `quality_issues`：显式文字颜色与其下方最近已知填充或页面背景的对比度（≥18pt 低于 2:1、其余低于 3:1）、小于 14pt 的文字、用户原话中找不到的数字（20 以内整数忽略）。只作反馈，不把发布判为失败，也不进入终态校验：同参数重试三次失败会触发重复失败中止，且主题色、渐变、图片上的文字无法可靠判断。
- 技能运行时覆盖 macOS arm64/x64 与 Windows x64：`prepare-skill-browser.py` 按平台下载固定 SHA-256 的 headless shell（mac-arm64、mac-x64、win64），两个打包脚本缺随包 Python 或浏览器即失败（Windows 此前未打包技能 Python，一并补上）。Windows 技能 shell 的 NODE_OPTIONS 同 confineWindows 加 `--preserve-symlinks`，避免在 AppContainer 内 lstat 不可读的卷根。AppContainer 不需要 macOS 那组 mach/IOKit 授权；Windows 原生验收由 `test/skill-browser.test.mjs` 在 Windows 构建机执行。
- Codex 模型请求重试与桌面端一致：`request_max_retries=4`、`stream_max_retries=5`（Codex 默认值）。原为 0，实测 BeeBridge 偶发断流与 502 会让整轮失败；重试只重发同一模型请求，不重放工具调用，失败时多耗 token。
- PPTX 交付质检另含每页字数（从用户原话"每页…不超过 N 字"读取上限，不计重复页眉页脚与页码）与短文本折行（≤14 字的标签或数值按字号估算宽度，超出文本框可用宽度即报，显式换行不算）。
- 社区版没有公开搜索后端，web_search 仅商业版注册，社区不声称可联网核实。用户文件写入仍只经 local MCP，未放开 Codex 原生写工作目录。
- 技能 shell 环境：Node ESM 不读 NODE_PATH，`--import` 预加载 `assets/bridge/esm-module-root.mjs`，仅在裸包名解析失败时回退随包 node_modules；随包 pdf-lib、Python playwright 1.63.0 及与 Node playwright 同版本的 Chromium headless shell（r1243，`PLAYWRIGHT_BROWSERS_PATH` 指向随包目录，禁止下载浏览器）。macOS 沙箱为该浏览器单独开放 `org.chromium.*` 的 mach 注册/查找及 IOSurface/AGX/RootDomain 用户客户端，不开放其他 mach 服务、不关闭沙箱、不借用系统 Chrome。
- 员工人设和本地规则改经 app-server `developerInstructions` 传入，不再用 `baseInstructions` 替换 Codex 自带基础提示词，与桌面客户端保持同一基础提示。会话键版本升到 2，旧线程不续用。`personality` 在 Codex 0.172 已废弃，不设置。
- GPT-6 模型此次配置 `high` reasoning effort；这不意味着与桌面客户端的全部隐藏配置一致。视觉和可编辑性须通过真实任务验证。
- 不修改技能自身确认、审阅和生成规则。样式变更仅收紧技能卡片描述区预留高度及整体高度，保留字号。
- 固定 `office_render_pdf` 工具在 macOS 调用已安装 LibreOffice。输入须为工作区 PPTX，受隔离子进程复制；Office 仅读取临时副本、字体和自身程序，使用一次性配置、禁用宏，不接收任意命令，不向外网连接。输出验证 PDF 签名并通过现有工作区写入层新增，不覆盖已有文件。
- Office 专用 AppKit/字体 IPC 授权不授予普通 shell。短临时目录及 `OSL_SOCKET_PATH` 解决 LibreOffice Unix socket 路径问题。取消、超时及资源限制保留。
- 渲染器不是 PowerPoint：实际发现原生文本自适应在 LibreOffice 与 PowerPoint 之间有差异。结构检查、LibreOffice 渲染和 PowerPoint 视觉复核应分别记录，不将 PDF 转换成功当作视觉通过。
- 本机微软雅黑链接到已有 PowerPoint 字体资源，未将微软字体复制进发行包。固定 Office 渲染仅验证 macOS arm64；没有 LibreOffice 的机器返回明确不可用错误。
- 文件发布即时反馈交付清单的缺失文字及大小问题，保留已生成快照供修正；最终交付校验仍严格执行。文件已生成不等同于完整交付成功。
