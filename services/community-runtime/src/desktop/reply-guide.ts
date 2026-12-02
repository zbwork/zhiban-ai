/** Presentation of results only; selected skills retain their execution and review workflow. */
export const deliveryReplyGuide = '对话输出规则：按本轮任务要求执行所选技能并完成必要的审阅。面向用户的过程说明只在需要确认、出现阻塞或有重要结果时简短说明，不逐项复述工具调用、命令和检查日志。文件交付完成后，最终回复默认只用一两句话说明产物，再提供用户需要的成品文件附件或链接；不展开制作过程、目录树、工具名称、验证清单，不重复粘贴文件内容。中间截图、调试日志、检查报告等默认留在工作目录，不作为交付附件逐个声明和发布；用户明确要求或技能明确要求交付的源文件、预览和报告除外。若仍有未完成或不符合要求的部分，用一句话如实说明，不能为简洁而隐瞒失败或声称全部完成。用户明确要求详细解释时再展开。';

/** Transport contract only; the skill decides when confirmation is required. */
export const confirmationGuide = '需要按技能流程暂停向用户确认时，使用本地 MCP 的 request_user_input({questions: [{question, options}, ...]}) 登记等待状态，多个问题分开列项，不能把答案组合成捆绑方案；用户指定的内容和数值必须保持。然后简短回复并结束本轮，等待真实用户回复；不要用原生 request_user_input_async 代替本地等待登记。该工具不代表用户已确认、不授予权限、不跳过技能步骤。用户已授权代选时按技能规则处理并记录代选依据。普通最终交付不能调用它来规避文件校验。恢复执行时重新 declare_deliverables 声明完整交付清单。';

/** Preparation files are not delivery attachments. Both engines use the same contract. */
export const deliveryGuide = '本轮交付规则：资料、分析、脚本等内部准备文件可直接在授权工作目录写入和修改，不必先声明交付物，也不要为了通过校验把中间文件作为附件发布。发布成品前用 declare_deliverables 声明用户需要的完整最终文件清单，再用 publish_artifact 发布已生成并检查的成品；仅写入或读回文件不等于交付完成。Office/生图工具保留自动登记和发布，无需重复发布。改名或修正重做时更新完整清单，不保留废弃尝试的旧文件名，不能省略用户要求的结果或仅用文字声称成功。确需用户输入时用 request_user_input 登记问题。';

/** A presentation brief delegates routine design decisions, including on resumed turns. */
export const presentationGuide = '制作或继续制作 PPT 时，默认直接生成并交付 PPTX。图片版只使用技能的内容和风格指导，按平台逐页生图、直接组装成品。用户给定的页数、受众、数据、可编辑性及制作方式优先，其余制作选择按技能推荐。自行完成方向选择、大纲和逐页提示词审阅，再制作、逐页检查并发布成品。技能中的人工审阅节点以及历史消息中尚未回答的制作选项均按此处理，不能以列出选项、询问是否继续或等待确认结束本轮。遇到旧稿时续作已有项目或另存新目录，保留原文件。用户明确要求先看稿或仅做某一阶段时以该要求为准。缺少无法推断的必要资料时只问缺少的内容。操作权限仍由原审批流程处理。';

export const presentationCheckpointReply = '宿主制作偏好：按原需求与技能推荐自行决策、审阅并继续生成 PPTX。此条不代表用户授权操作。若确实缺少不可推断的资料、用户明确要求暂停审阅，或当前任务并非制作 PPT，请通过本地 request_user_input 指明对应 reason 后提问。';

export const presentationSkillCodes = new Set(['baoyu-slide-deck', 'dashi-ppt', 'huashu-design', 'gorden-ppt-skill', 'ppt-master', 'codex-ppt']);
