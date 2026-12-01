# 知办AI

![小知根据线下沙龙的听众、时长和版式要求，交付《每周留半天，不开会》15 页演示文稿](docs/images/screenshots/day/chat-delivery.png)

知办AI 是一款桌面 AI 工作区。你可以和内置数字员工「小知」聊天，把本地资料交给它整理，也可以选用演示技能制作 PPT，在对话里下载成品。个人使用可以直接进入本地工作区；团队可以部署社区服务端，管理成员和数字员工。

[下载最新版本](https://github.com/zbwork/zhiban-ai/releases/latest) · [安装与源码构建](docs/INSTALL.md) · [反馈问题](https://github.com/zbwork/zhiban-ai/issues)

## 从这里开始

本次发布编号为 1.0.3，提供的 Windows 和 macOS 安装包版本均为 `1.0.4+10402`。

| 你的设备 | 安装包 |
| --- | --- |
| Apple Silicon Mac（M 系列） | [下载 DMG](https://github.com/zbwork/zhiban-ai/releases/download/1.0.3/ZhiBanAI_Community_1.0.4_macos_arm64.dmg) |
| Intel Mac | [下载 DMG](https://github.com/zbwork/zhiban-ai/releases/download/1.0.3/ZhiBanAI_Community_1.0.4_macos_x64.dmg) |
| Windows x64 | [下载 EXE](https://github.com/zbwork/zhiban-ai/releases/download/1.0.3/ZhiBanAI_Community_1.0.4_windows_x64.exe) |

1. **连接模型。** 打开客户端，直接进入本地工作区。在「模型服务」选择服务商，填写 API 密钥，检测连接，获取或添加要用的模型。
2. **和小知对话。** 在「对话」里选模型，直接提问。处理本地资料时，可以添加附件，或在输入框下方选择工作目录和访问权限。
3. **制作第一份 PPT。** 进入「技能广场」，点击卡片上的「查看示例」翻阅成品和提示词。打开「使用」菜单，选择「在知办中使用」，在聊天框写下自己的主题、听众、页数和资料，然后发送。

本文截图均使用 macOS 客户端的日间主题。点击侧栏底部的月亮按钮，可从浅底蓝色切换到深底青蓝色的夜间主题。点击太阳按钮即可切回。新建任务和数字员工弹框也会跟随当前主题。

## 对话与文件交付

可以在聊天框附上 TXT、Markdown、Word、PDF、PPT 或 Excel，让小知提取要点、对比多份资料，或把数据汇总为新的 Excel。扫描版 PDF 和图片式 PPT 需要使用支持看图的模型识别页面。

带技能的消息发送成功后，技能名称会显示在对应消息上，输入框随即清空本次选择。小知生成文件后，可直接点击回复里的下载卡片；同一份成品重复发布时只显示一张卡片。

## 技能广场

客户端内置六个演示技能及配套示例。选技能时，先看你打算怎样使用成品。

| 想做什么 | 可以从哪个技能开始 |
| --- | --- |
| 给投资人或客户做路演，用整页图片讲清一个观点 | **baoyu-slide-deck** |
| 在线下沙龙或品牌分享会上播放 HTML 演示 | **dashi-ppt** |
| 把工作汇报做成有明确视觉风格的 HTML 演示 | **huashu-design** |
| 沿用公司的 PPTX 模板，替换培训或例会内容 | **gorden-ppt-skill** |
| 做一份还要继续修改标题和正文的 PPTX | **ppt-master** |
| 制作适合发布会、大屏播放的图片式 PPTX | **codex-ppt** |

图片式 PPTX 每页是一张图，需要可用的生图服务。需要逐段编辑文字时，可选择可编辑 PPTX 技能，并在消息里写明要求。有现成模板时，可随消息附上模板文件。广场的「使用」菜单还提供 Codex 和 Claude Code 入口。[官方技能仓库](https://github.com/zbwork/skills)

![技能广场以两行卡片展示六个演示技能，每张卡片列出适用场景、查看示例和使用入口](docs/images/screenshots/day/skill-gallery.png)

![白天主题下查看 baoyu-slide-deck 的内置示例：左侧是《晚安面包》12 页融资路演的成品预览，右侧是对应提示词](docs/images/screenshots/day/ppt-example.png)

## 数字员工

「全部」列表的第一张卡片是小知，第二张是「定制数字员工」，可以点击「联系商务」了解团队定制。点击右上角「新建数字员工」可设置名称、职责、人设和欢迎语。自建员工从第三张卡片开始排列，也可以按名称搜索。[官方员工仓库](https://github.com/zbwork/agents)

![数字员工页：小知和定制数字员工并排显示，右上角有搜索框和新建入口](docs/images/screenshots/day/employees.png)

## 自动任务

在「自动任务」中新建任务，写下执行内容、选择数字员工，再设置运行时间。以整理周报为例，可以让小知按项目汇总进展、待解决问题和下周计划，并注明来源文件。保存后可暂停、立即执行或查看历史。客户端关闭期间任务暂停，重新打开后会对错过的到期任务补执行一次。

![新建任务的未保存示例：任务名为周报资料整理，执行员工为小知，下方是调度设置](docs/images/screenshots/day/task-editor.png)

## 模型服务与本地开发工具

「模型服务」集中管理服务商、API 地址、密钥和模型列表。员工、会话和任务记录保存在本机 SQLite；API 密钥以明文保存在应用私有配置目录。发送消息时，所用内容会提交给选定的模型服务。[数据位置与备份](docs/INSTALL.md#桌面本地使用默认入口)

![模型服务中的 Anthropic 配置页，展示空白密钥输入框、检测按钮、API 地址和获取模型列表入口](docs/images/screenshots/day/model-services.png)

使用 Codex 或 Claude Code 时，可以在「本地开发工具」查看安装状态和版本、选择模型服务、检查连接，并打开对应桌面端。

![本地开发工具页，展示 Codex 和 Claude 的版本、模型服务、连接状态与桌面端入口](docs/images/screenshots/day/developer-tools.png)

## 团队自建与开发

团队可使用 Docker Compose 部署社区服务端和管理台。部署者初始化管理员，在管理台创建租户，用默认 Mock 助手验证消息链路，再接入自己的模型或 Agent。连接自建服务时使用服务器账号，本地员工、会话和模型密钥保留在设备上。

| 需要做什么 | 文档或入口 |
| --- | --- |
| 部署服务端、初始化账号、启动或备份服务 | [安装与启动指南](docs/INSTALL.md#可选服务端开发环境) |
| 了解服务端工作区及数据库基线的能力范围 | [工作区连接说明](docs/requirements/server-workspace.md) · [数据库复用核对](docs/architecture/community-schema-reuse.md) |
| 管理开发、测试和生产环境的配置 | [独立配置模板仓库](https://github.com/zbwork/zhiban-ai-config) |
| 查看本地工作区、技能和自动任务的设计 | [本地工作区需求](docs/design/curated-community-workspace.md) · [自动任务需求](docs/requirements/local-scheduled-tasks.md) |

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

## 参与社区

欢迎通过 [GitHub Issues](https://github.com/zbwork/zhiban-ai/issues)反馈问题和提出建议。提交问题时请附系统版本、复现步骤和脱敏后的日志。代码及文档贡献政策见[贡献指南](CONTRIBUTING.md)。

- [支持渠道](SUPPORT.md) · [安全漏洞私密报告](SECURITY.md)
- [行为规范](CODE_OF_CONDUCT.md) · [维护流程](GOVERNANCE.md)
- [更新记录](CHANGELOG.md) · [第三方声明](THIRD_PARTY_NOTICES.md)

## 许可与商业授权

知办AI社区版采用标准 [GNU Affero General Public License 第 3 版（AGPL-3.0）](LICENSE)，允许遵守适用条款的商业使用。第三方组件保留各自许可与归属。

如需获得 AGPL 义务豁免，可另行协商商业授权，具体范围以双方协议为准。请访问[知办AI 官网](https://www.zbwork.cn/)的“联系销售”入口。

版权署名：知办团队。项目名称与标识不代表对第三方服务或衍生产品的背书。
