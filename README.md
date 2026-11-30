# 知办AI · Zhiban AI

<p>
  <img src="docs/images/community-desktop-chat.png" alt="知办AI社区版 PC 对话：经营分析师处理演示数据并生成量化简报" width="100%" align="top">
</p>

知办AI 是一款支持本地工作区和自建团队工作区的桌面应用。你可以直接和内置数字员工「小知」聊天，选用技能制作演示文稿、处理本地文件，也可以创建自己的数字员工。

[安装与启动](docs/INSTALL.md) · [本地工作区需求](docs/design/curated-community-workspace.md) · [反馈问题](https://github.com/zbwork/zhiban-ai/issues)

## 从客户端开始

1. 打开社区版桌面客户端，进入免登录的本地工作区。
2. 在「模型服务」选择服务商，填写 API Key。自定义服务商还需填写兼容的服务地址和模型名。
3. 在「对话」选择小知和模型即可聊天。要生成 PPT，可在「技能广场」选一个技能，点击「在知办中使用」，在聊天框填写主题、受众、页数和资料后发送。

本地员工默认使用 Codex App Server，也支持 DSH。模型推理连接你配置的服务商。员工、会话和任务记录保存在本机 SQLite，API Key 以明文保存在应用私有配置文件中。

## 连接自建服务器

点击桌面头像，在菜单中选择“连接服务器”，填写 Bus 根地址，检测后用服务器账号登录；头像菜单可随时“返回本地”，也提供“接入指南”。本地员工、聊天和模型密钥保留在设备上，不会自动上传。服务器模式的数字员工和技能页分别提供公共广场与当前服务器视图。

本轮已撤销额外数据库脚本及后台扩展，管理台与服务端恢复内网已有版本。原社区数据库基线存在辅助表/种子导出缺漏，完整技能装配、知识库等不能视为可用；历史联调记录不代表当前源码验收。公共技能仅浏览，当前服务器使用既有技能装配。详见[复用核对](docs/architecture/community-schema-reuse.md)和[安装指南](docs/INSTALL.md)。

## 为什么做知办AI

和 AI 聊天只是开始。团队还需要知道：谁可以使用哪个数字员工、对话与文件放在哪里，以及如何把自己的 Agent 接进来。知办AI 将这些协作要素放在一起，帮助开发者和团队搭建自己的 AI 工作空间。

- **以数字员工组织协作**：在管理台配置员工，进入客户端开始对话。
- **在自己的环境里部署**：社区服务使用自己的数据库、对象存储和模型配置。
- **从演示走向集成**：先用默认 Mock 助手跑通链路，再对接自己的模型和 Agent；Mock 不会调用真实大模型。
- **客户端与管理职责分开**：桌面面向日常使用，管理台负责租户、员工与组织管理。

## 功能一览

### Codex 与 Claude Code 一键安装

在「本地开发工具」中安装、检测和配置 Codex、Claude。点击各工具的「API 设置」，填写自己的 API 地址、模型名称和 API Key，再应用配置并检测连接。API Key 以明文保存在本机私有配置文件。Codex 需使用支持 OpenAI Responses 的服务，Claude 需使用支持 Anthropic Messages 的服务。

![社区版本地开发工具：Codex 与 Claude 的安装和检测入口](docs/images/screenshots/community-dev-tools.jpg)

### 与数字员工对话

直接提问，或随消息发送附件和技能。发送成功后，技能标签随消息保留，输入框可用于新的提问。侧栏底部的月亮或太阳按钮可以切换日间与夜间主题。

![社区版 PC 对话：经营分析师处理演示数据并生成量化简报](docs/images/community-desktop-chat.png)

### 数字员工

在「全部」中，小知排在第一张，「定制数字员工」排在第二张，自建员工从第三张起排列。可搜索、新建和编辑自己的员工；定制卡片上的「联系商务」打开官方社群二维码。

![数字员工目录中的小知、定制卡片、搜索框与新建入口](docs/design/final/02-employees.png)

### 技能广场

本地目录内置六个演示技能及示例，可从广场查看、安装并带入对话。各技能的场景与资源见[技能清单](docs/design/curated-community-workspace.md#技能广场)。

制作 PPT 时，常规风格选择、大纲和逐页提示词按推荐设置继续。默认图片版会调用生图服务生成每一页，再组装成 PPTX，需服务商支持生图。需要单独编辑标题和正文，或沿用已有模板，请在请求中写明，并按需附上模板。

![社区版技能广场：技能图标、分类、介绍与添加入口](docs/images/screenshots/community-skills.jpg)

### 自动任务

为数字员工配置任务提示、运行频率和投递会话，管理任务启停，并在需要时立即执行。下图为未保存的任务配置示例。

![社区版自动任务：任务提示与执行员工配置草稿](docs/images/screenshots/community-task-editor.jpg)

### 本地附件与交付文件

在对话中添加本地文件，让数字员工处理资料并生成交付文件。同一条回复里，相同来源的文档合并为一张下载卡片，打开最近发布的副本。图片显示缩略图，Excel 等文件可在右侧预览；本地工作区不提供云盘入口。

![社区版本地文件：分析简报与 Excel 工作表预览](docs/images/screenshots/community-local-files.jpg)

## 核心模块

| 模块 | 用途 |
|---|---|
| 桌面客户端 | 提供 macOS / Windows 桌面源码，支持免登录本地使用及登录自建服务器 |
| 对话与消息 | 会话列表、消息历史与流式回复，使用 WuKongIM 处理实时消息 |
| 数字员工 | 创建、编辑、发布和管理数字员工，按个人与组织职责开展协作 |
| 租户与组织 | 管理租户、成员和部门，通过服务端权限控制访问 |
| 文件与云盘 | 使用对象存储整理工作文件，支持基础上传、下载和目录管理 |
| 自动任务 | 创建执行计划，启停或立即运行任务，并从历史记录定位结果 |
| 技能与知识库 | 浏览技能目录与知识库列表，发现工作场景所需的资源 |
| Agent 集成 | 通过社区后端与 DSH 运行时源码扩展自己的 Agent |

## 启动可选的社区服务端

需要 Docker Compose v2、OpenSSL，以及下载公开依赖和镜像的网络。

1. 进入 `deploy/community`，将 `.env.example` 复制为 `.env`。
2. 按[安装说明](docs/INSTALL.md)为数据库、对象存储与消息回调配置不同的随机口令。
3. 执行 `./community-up.sh`，构建并启动社区服务。
4. 按安装说明通过标准输入执行 `./bootstrap.sh`，创建初始管理员。
5. 打开管理台，登录并创建租户，使用默认 Mock 助手开始验证。

| 本地入口 | 地址 |
|---|---|
| 社区管理台 | http://127.0.0.1:18082 |
| 客户端 Bus API | http://127.0.0.1:18080 |
| 管理 API | http://127.0.0.1:18081 |
| WuKong WebSocket | ws://127.0.0.1:18083 |

端口默认只绑定本机。桌面源码构建、SDK 准备、Bus 地址配置、停止服务和备份操作，请遵循完整的[安装与启动指南](docs/INSTALL.md)。账号由部署者初始化，使用账号密码登录。

## 配置模板

独立配置模板仓库：[zbwork/zhiban-ai-config](https://github.com/zbwork/zhiban-ai-config)。模板按 development / test / production 和组件分类，提供环境变量、Agent Bus YAML、客户端编译参数及运行时配置的字段参考。

快速开始使用本仓库 deploy/community 下的 .env.example 和 service.yaml 配置服务。需要单独管理多环境配置、客户端编译参数或运行时设置时，可以参考模板仓库，并在启动或构建时指定配置路径。

使用模板时：

1. 选择所需环境与组件，复制对应的 .example 文件，并去掉文件名末尾的 .example。例如 .env.example → .env、bus.yaml.example → bus.yaml。
2. 按组件要求填写自己的服务地址、口令、模型参数及证书路径。空字符串、0 和 false 都是占位，不能直接作为可运行配置。
3. 按组件启动或构建说明显式指定配置路径；不要把整套模板直接覆盖到 deploy/community，两个目录的配置格式与加载入口可能不同。
4. 真实配置只保存在本地或部署环境。模板仓库的忽略规则用于阻止本地配置入库，提交前仍需检查暂存文件，不能把真实值写回 .example。

按需选择配置模板并填写自己的参数，详细操作见[配置模板 README](https://github.com/zbwork/zhiban-ai-config#readme)。

## 项目结构

```text
apps/
  zhiban-app/          桌面客户端（Flutter）
  agent-bus-admin/     社区管理台（React / TypeScript）
  zhiban-local-bridge/ 本地桥接（Go）
packages/             客户端共享业务、UI 与契约
services/
  agent-bus/          社区 API、worker 与数据库迁移（Go）
  dsh-runtime/        Agent 运行时适配（TypeScript）
deploy/community/    Docker Compose 与初始化工具
third_party/         随源码保留的第三方组件
```

## 适合谁

- 想搭建内部 AI 协作环境、愿意自行部署和维护的团队。
- 希望对接自有 Agent、模型或业务系统的开发者。
- 希望研究桌面、管理台、服务端协作实现的开源使用者。

## 参与社区

欢迎通过 [GitHub Issues](https://github.com/zbwork/zhiban-ai/issues)反馈问题和提出建议。提交问题时请附系统版本、复现步骤和脱敏后的日志。代码及文档贡献政策见[贡献指南](CONTRIBUTING.md)。

- [支持渠道](SUPPORT.md) · [安全漏洞私密报告](SECURITY.md)
- [行为规范](CODE_OF_CONDUCT.md) · [维护流程](GOVERNANCE.md)
- [更新记录](CHANGELOG.md) · [第三方声明](THIRD_PARTY_NOTICES.md)

## 许可与商业授权

知办AI社区版采用标准 [GNU Affero General Public License 第 3 版（AGPL-3.0）](LICENSE)，允许遵守适用条款的商业使用。第三方组件保留各自许可与归属。

如需获得 AGPL 义务豁免，可另行协商商业授权，具体范围以双方协议为准。请访问[知办AI 官网](https://www.zbwork.cn/)的“联系销售”入口。

版权署名：知办团队。项目名称与标识不代表对第三方服务或衍生产品的背书。
