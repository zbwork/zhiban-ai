import 'package:zhiban_ui/themes/night_style.dart';
import 'package:zhiban_client/onboarding/task_guide_target.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zhiban_ui/widgets/ui_dialog_shell.dart';
import 'package:zhiban_ui/widgets/ui_content_dialog.dart';
import 'package:zhiban_ui/widgets/ui_select.dart';
import 'beebridge_authorization_browser.dart';
import '../services/beebridge_oauth.dart';
import 'package:zhiban_ui/widgets/ui_field_style.dart';
import 'package:zhiban_ui/widgets/ui_sheet_header.dart';

import '../services/beebridge_authorization.dart';

class BeeBridgeAccountCard extends ConsumerWidget {
  const BeeBridgeAccountCard({
    super.key,
    required this.onAuthorized,
    required this.onManualConfiguration,
    this.accountName = '',
    this.connected = false,
    this.leading,
  });

  final Future<void> Function(BeeBridgeAuthorizationResult) onAuthorized;
  final VoidCallback onManualConfiguration;
  final String accountName;
  final bool connected;
  final Widget? leading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final accent = Theme.of(context).primaryColor;
    final loginButton = TaskGuideTarget(
      id: 'bee.login',
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
        icon: const Icon(CupertinoIcons.person_crop_circle, size: 16),
        label: Text(connected ? '管理蜂桥连接' : '使用蜂桥账号登录'),
        onPressed: () async {
          final authorization = ref.read(beeBridgeAuthorizationProvider);
          final manual = await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (_) => BeeBridgeAuthorizationDialog(
                  authorization: authorization, onAuthorized: onAuthorized));
          if (context.mounted && manual == true) onManualConfiguration();
        },
      ),
    );
    final identity = Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 12)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                connected ? '已配置蜂桥模型' : '使用蜂桥账号连接',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                connected ? accountName : '授权后同步可用模型，无需手动复制密钥',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: NightStyle.glass(
          scheme,
          BoxDecoration(
            border: Border.all(color: UiFieldStyle.enabledBorderColor(scheme)),
            borderRadius: BorderRadius.circular(12),
            color: scheme.surface,
          )),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 480) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    identity,
                    const SizedBox(height: 12),
                    Align(alignment: Alignment.centerRight, child: loginButton),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: identity),
                  const SizedBox(width: 16),
                  loginButton,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// The adapter owns protocol validation. This widget owns cancellation and
/// never applies credentials after the dialog has been dismissed.
class BeeBridgeAuthorizationDialog extends StatefulWidget {
  const BeeBridgeAuthorizationDialog({
    super.key,
    required this.authorization,
    required this.onAuthorized,
    this.preview = false,
  });

  /// Local debug-only visual rehearsal; never invokes auth or persistence.
  final bool preview;
  final BeeBridgeAuthorization authorization;
  final Future<void> Function(BeeBridgeAuthorizationResult) onAuthorized;

  @override
  State<BeeBridgeAuthorizationDialog> createState() =>
      _BeeBridgeAuthorizationDialogState();
}

enum _Stage {
  starting,
  previewConsent,
  waiting,
  selecting,
  loading,
  saving,
  success,
  unavailable,
  failed,
}

class _BeeBridgeAuthorizationDialogState
    extends State<BeeBridgeAuthorizationDialog> {
  _Stage _stage = _Stage.starting;
  BeeBridgeAuthorizationAttempt? _attempt;
  int _revision = 0;
  bool get _preview => kDebugMode && widget.preview;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _revision++;
    _attempt?.cancel();
    super.dispose();
  }

  BeeBridgeSession? _session;
  List<BeeBridgeKey> _keys = [];
  int? _selected;
  String? _failure;
  bool _active(int revision) =>
      mounted &&
      revision == _revision &&
      ModalRoute.of(context)?.isActive == true;

  Future<BeeBridgeSession> _authorize(int revision,
      {BeeBridgeSession? upgrade}) async {
    final attempt = await widget.authorization.begin(upgrade: upgrade);
    if (!_active(revision)) {
      attempt.cancel();
      throw const BeeBridgeOAuthFailure();
    }
    _attempt = attempt;
    final uri = attempt.authorizationUri;
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      attempt.cancel();
      throw const BeeBridgeOAuthFailure();
    }
    setState(() {
      _stage = _Stage.waiting;
    });
    try {
      return await attempt.result.timeout(const Duration(minutes: 5));
    } finally {
      attempt.cancel();
    }
  }

  Future<void> _start({bool switchAccount = false}) async {
    final revision = ++_revision;
    _attempt?.cancel();
    _attempt = null;
    setState(() {
      _stage = _Stage.starting;
      _selected = null;
    });
    if (_preview) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (_active(revision)) setState(() => _stage = _Stage.previewConsent);
      return;
    }
    try {
      var session = switchAccount ? null : await widget.authorization.restore();
      if (!_active(revision)) return;
      session ??= await _authorize(revision);
      if (!_active(revision)) return;
      _session = session;
      setState(() => _stage = _Stage.loading);
      final keys = await widget.authorization.listKeys(session);
      if (!_active(revision)) return;
      setState(() {
        _keys = keys;
        _stage = _Stage.selecting;
      });
    } on BeeBridgeAuthorizationUnavailable {
      if (_active(revision)) setState(() => _stage = _Stage.unavailable);
    } catch (e) {
      _failed(e, revision);
    }
  }

  void _failed(Object e, int revision) {
    if (!_active(revision)) return;
    setState(() {
      _failure = e is BeeBridgeOAuthFailure ? e.message : null;
      _stage = _Stage.failed;
    });
  }

  Future<void> _enableKey() async {
    final keyId = _selected;
    if (keyId == null || _stage != _Stage.selecting) return;
    final revision = ++_revision;
    setState(() => _stage = _Stage.loading);
    try {
      var session = _session!;
      if (!session.scopes.contains('api_key:reveal')) {
        session = await _authorize(revision, upgrade: session);
        if (!_active(revision)) return;
        _session = session;
      }
      setState(() => _stage = _Stage.loading);
      final result = await widget.authorization.configure(session, keyId);
      if (!_active(revision)) return;
      setState(() => _stage = _Stage.saving);
      await widget.onAuthorized(result);
      if (_active(revision)) setState(() => _stage = _Stage.success);
    } catch (e) {
      _failed(e, revision);
    }
  }

  Future<void> _approvePreview() async {
    final revision = ++_revision;
    setState(() => _stage = _Stage.waiting);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted || revision != _revision) return;
    setState(() => _stage = _Stage.saving);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted || revision != _revision) return;
    // Visual state only: no authorization result, model data or keys are created.
    setState(() => _stage = _Stage.success);
  }

  @override
  Widget build(BuildContext context) {
    final attempt = _attempt;
    if (_stage == _Stage.waiting && !_preview && attempt != null) {
      return UiContentDialog(
        size: UiDialogSize.wide,
        maxHeight: 780,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            UiSheetHeader(
                title: '蜂桥账号授权', onClose: () => Navigator.of(context).pop()),
            Text(attempt.authorizationUri.origin,
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            Expanded(
                child: BeeBridgeAuthorizationBrowser(
                    key: ObjectKey(attempt), attempt: attempt)),
            Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消授权'))),
          ]),
        ),
      );
    }
    final saving = _stage == _Stage.saving;
    final busy = _stage == _Stage.starting ||
        _stage == _Stage.waiting ||
        _stage == _Stage.loading ||
        saving;
    final (title, description) = switch (_stage) {
      _Stage.starting => ('连接蜂桥账号', '正在准备登录授权…'),
      _Stage.previewConsent => (
          '蜂桥账号授权',
          '演示账号将授权 ReadyAgent 读取账号信息、获取可用模型和专用模型调用凭据。'
        ),
      _Stage.waiting => ('正在确认授权', '正在模拟接收蜂桥授权结果…'),
      _Stage.selecting => (
          '选择模型 Key',
          '${_session!.name} 已连接。${_keys.isEmpty ? '此账号没有可用的 Key。可以在蜂桥创建或启用 Key 后刷新。' : '请选择要在 ReadyAgent 使用的 Key。'}'
        ),
      _Stage.loading => ('正在读取蜂桥配置', '正在获取 Key 或可用模型…'),
      _Stage.saving => (
          '正在同步配置',
          _preview ? '正在模拟同步账号配置与可用模型…' : '正在保存账号配置与可用模型…',
        ),
      _Stage.success => _preview
          ? ('授权演示完成', '正式接通后，此处将完成账号连接与模型同步，再到本地开发工具切换模型服务。')
          : ('蜂桥账号已连接', '配置已保存。请到本地开发工具，将模型服务切换为蜂桥。'),
      _Stage.unavailable => (
          '蜂桥登录配置不可用',
          '请检查客户端的蜂桥 OAuth 配置，或使用 API Key 配置模型服务。',
        ),
      _Stage.failed => (
          '连接未完成',
          _failure ?? '请检查网络后重试。如果已在浏览器同意授权，可到蜂桥「安全与访问」核对 ReadyAgent 令牌。'
        ),
    };
    return PopScope(
      canPop: !saving,
      child: UiContentDialog(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              UiSheetHeader(
                title: title,
                closeEnabled: !saving,
                onClose: () => Navigator.of(context).pop(),
              ),
              if (_preview) ...[
                const SizedBox(height: 12),
                Text(
                  '交互演示 · 未连接真实账号，不修改现有配置',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              if (_stage == _Stage.success) ...[
                Center(
                  child: Icon(
                    CupertinoIcons.checkmark_circle_fill,
                    size: 40,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 20),
              ],
              if (busy) ...[
                const Center(child: CupertinoActivityIndicator()),
                const SizedBox(height: 20),
              ],
              Text(
                description,
                style: const TextStyle(fontSize: 14, height: 1.6),
              ),
              if (_stage == _Stage.selecting && _keys.isNotEmpty) ...[
                const SizedBox(height: 12),
                UiSelect<int>(
                    value: _selected,
                    placeholder: '请选择模型 Key',
                    options: [
                      for (final key in _keys)
                        UiSelectOption(
                            value: key.id,
                            label: '${key.name} (#${key.id})',
                            description: [key.group, key.quota]
                                .where((s) => s.isNotEmpty)
                                .join(' · '))
                    ],
                    onChanged: (value) => setState(() => _selected = value)),
              ],
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (_stage == _Stage.previewConsent)
                    FilledButton(
                      onPressed: _approvePreview,
                      child: const Text('模拟同意授权'),
                    ),
                  if (_stage == _Stage.selecting && _keys.isNotEmpty)
                    FilledButton(
                        onPressed: _selected == null ? null : _enableKey,
                        child: const Text('使用所选 Key')),
                  if (_stage == _Stage.failed ||
                      _stage == _Stage.selecting && _keys.isEmpty)
                    FilledButton(
                        onPressed: () => _start(),
                        child:
                            Text(_stage == _Stage.failed ? '重试' : '刷新 Key 列表')),
                  if (_stage == _Stage.selecting || _stage == _Stage.failed)
                    TextButton(
                        onPressed: () => _start(switchAccount: true),
                        child: const Text('重新登录蜂桥')),
                  if (_stage == _Stage.unavailable)
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('使用 API Key 配置'),
                    ),
                  OutlinedButton(
                    onPressed:
                        saving ? null : () => Navigator.of(context).pop(),
                    child: Text(
                      busy || _stage == _Stage.previewConsent
                          ? '取消授权'
                          : _stage == _Stage.success
                              ? '完成'
                              : '关闭',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
