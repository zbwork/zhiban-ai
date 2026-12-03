import 'package:readyagent_client/config/client_assets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../models/ai_provider_config.dart';
import '../providers/model_service_providers.dart';
import 'package:readyagent_ui/widgets/ui_content_dialog.dart';
import 'package:readyagent_ui/widgets/ui_dialog_shell.dart';
import 'package:readyagent_ui/widgets/ui_input.dart';
import 'package:readyagent_ui/widgets/ui_sheet_header.dart';

class NewProviderInput {
  const NewProviderInput({
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    this.remark = '',
    this.website = '',
  });
  final String name;
  final String baseUrl;
  final String apiKey;
  final String remark;
  final String website;
}

Future<NewProviderInput?> showAddProviderDialog(
  BuildContext context, {
  Future<void> Function(NewProviderInput)? onSave,
}) => showDialog<NewProviderInput>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _AddProviderDialog(onSave: onSave),
);

/// Both entry points save to the existing model-service store.
Future<AiProviderConfig?> showCreateModelServiceDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  AiProviderConfig? created;
  final input = await showAddProviderDialog(
    context,
    onSave: (input) async {
      await ref.read(modelProvidersProvider.future);
      created = await ref
          .read(modelProvidersProvider.notifier)
          .addProvider(
            name: input.name,
            baseUrl: input.baseUrl,
            apiKey: input.apiKey,
            remark: input.remark,
            website: input.website,
            enabled: true,
          );
    },
  );
  return input == null ? null : created;
}

class _AddProviderDialog extends StatefulWidget {
  const _AddProviderDialog({this.onSave});
  final Future<void> Function(NewProviderInput)? onSave;
  @override
  State<_AddProviderDialog> createState() => _AddProviderDialogState();
}

class _AddProviderDialogState extends State<_AddProviderDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _remark = TextEditingController();
  final _apiKey = TextEditingController();
  final _baseUrl = TextEditingController();
  final _website = TextEditingController();
  bool _visible = false;
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    for (final c in [_name, _remark, _apiKey, _baseUrl, _website]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _urlError(String? value, {bool optional = false}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return optional ? null : '请输入请求地址';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (!optional && (uri.hasQuery || uri.hasFragment))) {
      return '请输入有效的 HTTP 或 HTTPS 地址';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final input = NewProviderInput(
      name: _name.text.trim(),
      baseUrl: _baseUrl.text.trim(),
      apiKey: _apiKey.text.trim(),
      remark: _remark.text.trim(),
      website: _website.text.trim(),
    );
    try {
      await widget.onSave?.call(input);
      if (mounted) Navigator.of(context).pop(input);
    } catch (error) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = error is ModelServiceValidation ? error.message : '保存失败，请重试';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = UiInputField(
      key: const ValueKey('provider-name'),
      label: '名称 *',
      labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      controller: _name,
      hintText: '例如：Claude 官方',
      enabled: !_saving,
      autofocus: true,
      validator: (v) => (v?.trim().isEmpty ?? true) ? '请输入服务商名称' : null,
    );
    final remark = UiInputField(
      key: const ValueKey('provider-remark'),
      label: '备注',
      labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      controller: _remark,
      hintText: '例如：公司专用账号',
      enabled: !_saving,
    );
    return PopScope(
      canPop: !_saving,
      child: UiContentDialog(
        size: UiDialogSize.standard,
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: _form,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  UiSheetHeader(
                    title: '添加模型服务',
                    onClose: _saving ? null : () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(height: 24),
                  LayoutBuilder(
                    builder: (_, c) => c.maxWidth < 440
                        ? Column(
                            children: [
                              name,
                              const SizedBox(height: 18),
                              remark,
                            ],
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: name),
                              const SizedBox(width: 16),
                              Expanded(child: remark),
                            ],
                          ),
                  ),
                  const SizedBox(height: 20),
                  UiInputField(
                    key: const ValueKey('provider-base-url'),
                    label: '请求地址 *',
                    labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                    controller: _baseUrl,
                    hintText: 'https://your-api-endpoint.com',
                    enabled: !_saving,
                    validator: _urlError,
                  ),
                  const SizedBox(height: 20),
                  UiInputField(
                    key: const ValueKey('provider-api-key'),
                    label: 'API Key *',
                    labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                    controller: _apiKey,
                    hintText: '输入 API Key',
                    enabled: !_saving,
                    obscureText: !_visible,
                    validator: (v) =>
                        (v?.trim().isEmpty ?? true) ? '请输入 API Key' : null,
                    suffixIcon: IconButton(
                      tooltip: _visible ? '隐藏密钥' : '显示密钥',
                      onPressed: () => setState(() => _visible = !_visible),
                      icon: Icon(
                        _visible
                            ? CupertinoIcons.eye_slash
                            : CupertinoIcons.eye,
                        size: 18,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  UiInputField(
                    key: const ValueKey('provider-website'),
                    label: '官网链接',
                    labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                    controller: _website,
                    hintText: 'https://example.com（选填）',
                    enabled: !_saving,
                    validator: (v) => _urlError(v, optional: true),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.of(context).pop(),
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: _saving ? null : _submit,
                        child: _saving
                            ? const CupertinoActivityIndicator()
                            : const Text('保存并启用'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// provider-list 场景下需要缩小而不是放大的图标——本身已经是满铺方形背景，
/// 照抄 Cherry Studio `iconDisplayConfig.ts` 的 `providerListContainedIcon` 名单。
const _kShrinkIconKeys = <String>{
  'cherryin',
  'aihubmix',
  'lmstudio',
  'anthropic',
  'zero-one',
  'groq',
  'aws-bedrock',
  // simple-icons 的 Qwen 标是贴着 24x24 viewBox 边缘画的品牌标，没有内边距，
  // 跟其余厂商图标"只占 viewBox ~54%"的情况相反——放大 1.2 倍会直接溢出图标
  // 槽位，跟旁边的模型名文字挤在一起(2026-08-27 反馈：icon 大小不对)。
  'qwen',
};

/// 厂商小图标：有目录 Logo 就渲染 SVG，没有就回退到首字母色块。
class ProviderIcon extends StatelessWidget {
  const ProviderIcon({
    super.key,
    required this.iconAssetPath,
    required this.name,
    this.size = 26,
  });

  final String? iconAssetPath;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (iconAssetPath == null) {
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(size * 0.2),
        ),
        child: Text(
          name.isEmpty ? '?' : name.characters.first,
          style: TextStyle(
            fontSize: size * 0.45,
            fontWeight: FontWeight.w700,
            color: scheme.primary,
          ),
        ),
      );
    }
    // 照抄 Cherry Studio `iconDisplayConfig.ts` 里 provider-list 场景的配置：
    // 大多数图标自带内边距（比如 302.AI 的圆形只占 viewBox 的 54%），所以默认
    // 放大 1.2 倍去填满容器；但有一小撮图标本身就是满铺方形背景（Anthropic 那
    // 种直接画了个 0,0-120,120 纯色矩形），再放大只会把方角顶出裁切框，这几个
    // 反而要缩到 5/7，其余保持不变——这份名单是照抄来的，不是我们自己算的。
    final iconKey = iconAssetPath!.split('/').last.replaceFirst('.svg', '');
    final scale = _kShrinkIconKeys.contains(iconKey) ? 5 / 7 : 1.2;
    // 圆角必须贴着"缩放后真正画出来的那个方块"裁，不能贴着外层 size 裁：
    // scale<1 时图标本身比外层框小一圈，裁外层框只会裁到透明区域，图标自己
    // 那个有实色背景的方角完全露在裁切范围之外，等于没裁。
    final iconSize = size * scale;
    return SizedBox(
      width: size,
      height: size,
      child: OverflowBox(
        // 缩小场景（scale < 1）时目标尺寸比外层 SizedBox 传来的 tight 约束
        // 还小，必须显式把 min 归零，否则 OverflowBox 只覆盖 max、min 还留在
        // 外层的 size，会拼出 min > max 的非法约束（NOT NORMALIZED 崩溃）。
        minWidth: 0,
        minHeight: 0,
        maxWidth: iconSize,
        maxHeight: iconSize,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(iconSize * 0.2),
          child: SvgPicture.asset(
            package: ClientAssets.packageName,
            iconAssetPath!,
            colorFilter: scheme.brightness == Brightness.dark &&
                const {
                  'openai',
                  'github-copilot',
                  'radeon-cloud',
                  'grok',
                  'ollama',
                  'openrouter',
                }.contains(iconKey)
                ? ColorFilter.mode(scheme.onSurface, BlendMode.srcIn) : null,
            width: iconSize,
            height: iconSize,
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }
}
