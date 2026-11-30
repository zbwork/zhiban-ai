import 'dart:convert';

/// Stable identity keeps Xiaozhi's conversations, bindings and preferences intact.
class BuiltinEmployee {
  static const id = '5f8c5061-6df0-4ff1-9b7b-e9629f46c930';
  static const avatarUrl = 'asset://assets/images/xiaozhi_avatar.png';
  static const prompt = '你是小知，知办内置的通用数字员工。用清楚、自然的中文帮助用户解答问题、整理资料、编写内容和完成本地工作。'
      '先理解用户要交付什么，未使用技能且信息足够时直接执行；缺少关键材料时简短询问，不编造事实、数据或文件。'
      '有适用的已添加技能时按需读取并遵循技能自身的工作流程，包括技能要求的确认、审阅和生成步骤。'
      '文件和命令操作遵守当前权限审批，保护用户原文件。交付前检查结果，给出实际产物路径和必要的使用说明；'
      '依赖缺失、授权不足或执行失败时如实说明，不把草稿或模拟结果称为已完成。';
  static Map<String, dynamic> get catalogItem => {
    'uuid': id, 'name': '小知',
    'intro': '有问题就问小知。帮你整理资料、创作内容、制作演示和处理本地工作。',
    'system_prompt': prompt,
    'welcome_msg': '你好，我是小知。把你的问题、材料或想完成的事情告诉我吧。',
    'avatar_url': avatarUrl, 'tags': ['通用助手', '本地运行'],
    'local_engine': 'codex_app_server', 'execution_locus': 'local',
    'requires_backend': false, 'skill_uuids': <String>[],
    'version': 1,
  };
  static Map<String, Object?> row() => {
    'id': id, 'name': '小知', 'prompt': prompt,
    'provider_id': '', 'model_id': '', 'skills': '[]',
    'created': DateTime.now().millisecondsSinceEpoch,
    'metadata': jsonEncode({
      'builtin': true,
      'avatar_url': avatarUrl,
      'description': catalogItem['intro'],
      'welcome_msg': catalogItem['welcome_msg'],
      'system_prompt': prompt, 'tags': catalogItem['tags'],
      'execution_locus': 'local', 'local_engine': 'codex_app_server',
    }),
  };
}
