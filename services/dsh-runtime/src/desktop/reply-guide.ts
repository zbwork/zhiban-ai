/** Presentation of results only; selected skills retain their execution and review workflow. */
export const deliveryReplyGuide = '对话输出规则：遵守所选技能的执行、候选方案、确认和审阅流程，不为了简短而跳过必要步骤。面向用户的过程说明只在需要确认、出现阻塞或有重要结果时简短说明，不逐项复述工具调用、命令和检查日志。文件交付完成后，最终回复默认只用一两句话说明产物，再提供用户需要的成品文件附件或链接；不展开制作过程、目录树、工具名称、验证清单，不重复粘贴文件内容。中间截图、调试日志、检查报告等默认留在工作目录，不作为交付附件逐个声明和发布；用户明确要求或技能明确要求交付的源文件、预览和报告除外。若仍有未完成或不符合要求的部分，用一句话如实说明，不能为简洁而隐瞒失败或声称全部完成。用户明确要求详细解释时再展开。';

/** Transport contract only; the skill decides when confirmation is required. */
export const confirmationGuide = '需要按技能流程暂停向用户确认时，使用本地 MCP 的 request_user_input({questions: [{question, options}, ...]}) 登记等待状态，多个问题分开列项，不能把答案组合成捆绑方案；用户指定的内容和数值必须保持。然后简短回复并结束本轮，等待真实用户回复；不要用原生 request_user_input_async 代替本地等待登记。该工具不代表用户已确认、不授予权限、不跳过技能步骤。用户已授权代选时按技能规则处理并记录代选依据。普通最终交付不能调用它来规避文件校验。恢复执行时重新 declare_deliverables 声明完整交付清单。';

/** Preparation files are not delivery attachments. Both engines use the same contract. */
export const deliveryGuide = '本轮交付规则：资料、分析、脚本等内部准备文件可直接在授权工作目录写入和修改，不必先声明交付物，也不要为了通过校验把中间文件作为附件发布。发布成品前用 declare_deliverables 声明用户需要的完整最终文件清单，再用 publish_artifact 发布已生成并检查的成品；仅写入或读回文件不等于交付完成。Office/生图工具保留自动登记和发布，无需重复发布。改名或修正重做时更新完整清单，不保留废弃尝试的旧文件名，不能省略用户要求的结果或仅用文字声称成功。技能要求的确认节点用 request_user_input 暂停，不因尚未生成最终文件而跳过确认。';
