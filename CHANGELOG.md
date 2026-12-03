# 更新记录

版本记录仅描述实际发布的行为和制品，不将计划中的功能写作已交付。

## ReadyAgent社区版 1.0.4

- 小知支持读取 TXT、Markdown、Word、PDF、PPT 和 Excel，修复了部分中文 PDF 提取文字时返回空白，以及 Windows 工作目录命令执行和 Excel 附件读取的问题。
- 聊天消息展示本次使用的技能，同一份成品只显示一张下载卡片。数字员工列表增加「定制数字员工」入口。
- 侧栏底部支持切换日间和夜间配色，新建任务和数字员工弹框随主题切换。

Windows x64、Apple Silicon Mac 和 Intel Mac 安装包、校验文件及验证范围见[1.0.4 发布说明](https://github.com/lightarrives/ReadyAgent/releases/tag/v1.0.4)。

## v0.1.0-rc.1（未发布候选）

候选资料整理日期：2026-10-16。尚未创建公开发布或签名安装包。

- 社区独立 Bus、Admin、worker、迁移和初始化入口，以及本地 Compose 部署。
- 管理台密码登录、租户、数字员工、成员和部门管理。
- Mock 聊天、文件上传下载、WuKong agent-direct 凭证、授权、历史同步及持久化终态投递。
- 本地 macOS 开发环境已验证后端编译、定向测试与管理台构建。桌面完整交互、Windows 发布构建、真实模型和干净公开树构建仍未验收。

此记录描述候选源码进度，不代表上述未验收项可用于生产。安装步骤见 [安装文档](docs/INSTALL.md)；正式发布日期以公开 Release 为准。
