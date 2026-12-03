import '../services/model_service_usage.dart';
import 'package:readyagent_ui/themes/night_style.dart';
import 'package:readyagent_client/onboarding/task_guide_target.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:readyagent_client/routes/route_paths.dart';
import 'add_provider_dialog.dart' show ProviderIcon;
import 'package:readyagent_ui/widgets/ui_dialog_shell.dart';
import 'package:readyagent_ui/widgets/ui_content_dialog.dart';
import 'package:readyagent_ui/widgets/ui_select.dart';
import 'beebridge_authorization_browser.dart';
import '../services/beebridge_oauth.dart';
import 'package:readyagent_ui/widgets/ui_field_style.dart';
import 'package:readyagent_ui/widgets/ui_sheet_header.dart';

import '../services/beebridge_authorization.dart';

enum _DialogAction { configureManually, openLocalTools }

class BeeBridgeAccountCard extends ConsumerWidget {
  const BeeBridgeAccountCard({
    super.key,
    required this.onAuthorized,
    required this.onManualConfiguration,
    this.accountName = '',
    this.configuredAccountId = '',
    this.configuredKeyId,
    this.leading,
    this.loading = false,
    this.needsReconnect = false,
  });

  final Future<void> Function(BeeBridgeAuthorizationResult) onAuthorized;
  final VoidCallback onManualConfiguration;
  final String accountName;
  final String configuredAccountId;
  final int? configuredKeyId;
  final Widget? leading;
  final bool loading;
  final bool needsReconnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final accent = Theme.of(context).primaryColor;
    final connected = configuredAccountId.isNotEmpty;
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
        label: Text(needsReconnect ? '重新连接蜂桥' : connected ? '管理蜂桥连接' : '使用蜂桥账号登录'),
        onPressed: loading ? null : () async {
          final authorization = ref.read(beeBridgeAuthorizationProvider);
          final router = GoRouter.maybeOf(context);
          final action = await showDialog<_DialogAction>(
              context: context,
              barrierDismissible: false,
              barrierColor: scheme.scrim.withValues(alpha: .28),
              builder: (_) => BeeBridgeAuthorizationDialog(
                  configuredAccountId: needsReconnect ? '' : configuredAccountId,
                  configuredKeyId: needsReconnect ? null : configuredKeyId,
                  authorization: authorization,
                  onAuthorized: onAuthorized));
          if (action == _DialogAction.openLocalTools) {
            router?.go(RoutePaths.localCodingTools);
          } else if (action == _DialogAction.configureManually &&
              context.mounted) {
            onManualConfiguration();
          }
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
                needsReconnect ? '蜂桥账号需要重新连接' : connected ? '已配置蜂桥模型' : '使用蜂桥账号连接',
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
    this.configuredAccountId = '',
    this.configuredKeyId,
    this.preview = false,
  });

  /// Local debug-only visual rehearsal; never invokes auth or persistence.
  final bool preview;
  final String configuredAccountId;
  final int? configuredKeyId;
  final BeeBridgeAuthorization authorization;
  final Future<void> Function(BeeBridgeAuthorizationResult) onAuthorized;

  @override
  State<BeeBridgeAuthorizationDialog> createState() =>
      _BeeBridgeAuthorizationDialogState();
}

enum _Stage {
  starting,
  previewConsent,
  reviewGrant,
  waiting,
  selecting,
  loading,
  saving,
  success,
  unavailable,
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
  int? get _currentKeyId => _session?.accountId == widget.configuredAccountId
      ? widget.configuredKeyId
      : null;

  ({String title, String detail})? _failure;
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
      return await attempt.result.timeout(
        const Duration(minutes: 5),
        onTimeout: () => throw const BeeBridgeAuthorizationTimedOut(),
      );
    } finally {
      attempt.cancel();
    }
  }

  Future<void> _start(
      {bool switchAccount = false, bool restoreOnly = false}) async {
    final revision = ++_revision;
    _attempt?.cancel();
    _attempt = null;
    setState(() {
      _stage = _Stage.starting;
      _failure = null;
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
      if (session == null && restoreOnly) {
        setState(() => _stage = _Stage.reviewGrant);
        return;
      }
      session ??= await _authorize(revision);
      if (!_active(revision)) return;
      _session = session;
      setState(() => _stage = _Stage.loading);
      final keys = await widget.authorization.listKeys(session);
      if (!_active(revision)) return;
      setState(() {
        _keys = keys;
        _selected =
            keys.any((key) => key.id == _currentKeyId) ? _currentKeyId : null;
        _stage = _Stage.selecting;
      });
    } on BeeBridgeAuthorizationUnavailable {
      if (_active(revision)) setState(() => _stage = _Stage.unavailable);
    } catch (e) {
      _failed(e, revision);
    }
  }

  void _cancelConsent() {
    _revision++;
    _attempt?.cancel();
    Navigator.of(context).pop();
  }

  void _failed(Object e, int revision) {
    if (!_active(revision)) return;
    if (e is BeeBridgeConsentDeclined) {
      _cancelConsent();
      return;
    }
    final (title, detail) = switch (_stage) {
      _ when e is BeeBridgeAuthorizationTimedOut => (
          '蜂桥授权已超时',
          _selected == null
              ? '未能及时确认授权结果。请先检查本机是否已保存蜂桥连接。'
              : '请返回 Key 列表，再次授权使用所选 Key。'
        ),
      _ when e is ModelServiceBusy => ('暂时无法切换模型服务', e.message),
      _Stage.saving => ('模型配置未保存', '请返回 Key 列表，再次选择要使用的模型 Key。'),
      _Stage.loading when _selected != null => (
          '未能获取可用模型',
          '请返回列表，重新选择要使用的模型 Key。'
        ),
      _Stage.loading => ('未能读取 Key 列表', '暂时无法获取蜂桥账号的模型 Key，请再试一次。'),
      _ => (
          '蜂桥授权未完成',
          _selected == null ? '请先检查本机是否有可恢复的蜂桥连接。' : '请返回 Key 列表，再次授权使用所选 Key。'
        ),
    };
    setState(() => _failure = (
          title: title,
          detail: e is BeeBridgeOAuthFailure ? e.message ?? detail : detail,
        ));
  }

  Future<void> _enableKey() async {
    final keyId = _selected;
    if (keyId == null || keyId == _currentKeyId || _stage != _Stage.selecting) {
      return;
    }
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

  String get _keySelectionHint {
    final current = _currentKeyId;
    if (current != null && !_keys.any((key) => key.id == current)) {
      return _keys.isEmpty
          ? '原 Key 已不可用。请在蜂桥创建或启用 Key 后刷新。'
          : '原 Key 已不可用，请重新选择。';
    }
    if (_keys.isEmpty) return '此账号没有可用的 Key。请在蜂桥创建或启用 Key 后刷新。';
    if (current == null) return '请选择要在 ReadyAgent 使用的 Key。';
    return current == _selected ? '当前使用的 Key' : '保存后将使用所选 Key。';
  }

  Widget _buildKeyPicker(BuildContext context, String title, String hint) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasKeys = _keys.isNotEmpty;
    return UiContentDialog(
      size: UiDialogSize.compact,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const _BeeBridgeLogo(showCheck: false),
              const SizedBox(width: 14),
              Expanded(
                  child: Column(children: [
                UiSheetHeader(title: title, onClose: _cancelConsent),
                Row(children: [
                  Icon(Icons.circle,
                      size: 9,
                      color: CupertinoColors.systemGreen.resolveFrom(context)),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Text('${_session!.name} · 已连接',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: scheme.onSurfaceVariant, fontSize: 13))),
                  TextButton(
                      onPressed: () => _start(switchAccount: true),
                      style: TextButton.styleFrom(
                          foregroundColor: theme.primaryColor),
                      child: const Text('切换账号')),
                ]),
              ])),
            ]),
            const SizedBox(height: 20),
            const Text('模型 Key', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            UiSelect<int>(
              value: _selected,
              enabled: hasKeys,
              placeholder: '请选择模型 Key',
              options: [
                for (final key in _keys)
                  UiSelectOption(
                      value: key.id,
                      label: '${key.name} (#${key.id})',
                      icon: Icons.key_outlined,
                      description: [key.group, key.quota]
                          .where((s) => s.isNotEmpty)
                          .join(' · ')),
              ],
              onChanged: (value) => setState(() => _selected = value),
            ),
            const SizedBox(height: 6),
            Text(hint,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.centerRight,
              child: hasKeys
                  ? FilledButton(
                      onPressed: _selected == null || _selected == _currentKeyId
                          ? null
                          : _enableKey,
                      style: FilledButton.styleFrom(
                          backgroundColor: theme.primaryColor,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8))),
                      child: Text(widget.configuredAccountId.isEmpty
                          ? '使用所选 Key'
                          : '保存更改'),
                    )
                  : OutlinedButton(
                      onPressed: () => _start(),
                      child: const Text('刷新 Key 列表')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final failure = _failure;
    if (failure != null) {
      final (label, retry) = _selected != null
          ? (
              '返回 Key 列表',
              () => setState(() {
                    _failure = null;
                    _stage = _Stage.selecting;
                  })
            )
          : _stage == _Stage.loading
              ? ('重新获取列表', () => _start())
              : ('检查已有连接', () => _start(restoreOnly: true));
      return UiContentDialog(
        size: UiDialogSize.compact,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              UiSheetHeader(title: failure.title, onClose: _cancelConsent),
              const SizedBox(height: 8),
              Text(failure.detail,
                  style: TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 20),
              Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(onPressed: retry, child: Text(label))),
            ],
          ),
        ),
      );
    }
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
              title: '蜂桥账号授权',
              subtitle: attempt.authorizationUri.origin,
              onClose: _cancelConsent,
            ),
            const SizedBox(height: 12),
            Expanded(
                child: BeeBridgeAuthorizationBrowser(
                    key: ObjectKey(attempt), attempt: attempt)),
          ]),
        ),
      );
    }
    final connected = _stage == _Stage.success && !_preview;
    final saving = _stage == _Stage.saving;
    final busy = _stage == _Stage.starting ||
        _stage == _Stage.waiting ||
        _stage == _Stage.loading ||
        saving;
    final (title, description) = switch (_stage) {
      _Stage.starting => ('连接蜂桥账号', '正在准备登录授权…'),
      _Stage.reviewGrant => (
          '本机没有可恢复的蜂桥连接',
          '请到蜂桥「安全与访问 → 访问令牌」核对「知办 AI」。如果已有有效授权，撤销它会断开使用该令牌的连接。确认需要重连并撤销后，再发起授权。如果没有有效授权，可以直接继续。'
        ),
      _Stage.previewConsent => (
          '蜂桥账号授权',
          '演示账号将授权 ReadyAgent 读取账号信息、获取可用模型和专用模型调用凭据。'
        ),
      _Stage.waiting => ('正在确认授权', '正在模拟接收蜂桥授权结果…'),
      _Stage.selecting => (
          widget.configuredAccountId.isEmpty ? '选择模型 Key' : '管理蜂桥连接',
          _keySelectionHint,
        ),
      _Stage.loading => ('正在读取蜂桥配置', '正在获取 Key 或可用模型…'),
      _Stage.saving => (
          '正在同步配置',
          _preview ? '正在模拟同步账号配置与可用模型…' : '正在保存账号配置与可用模型…',
        ),
      _Stage.success => _preview
          ? ('授权演示完成', '正式接通后，此处将完成账号连接与模型同步，再到本地开发工具切换模型服务。')
          : ('蜂桥账号已连接', '配置已保存，可前往本地开发工具切换模型服务。'),
      _Stage.unavailable => (
          '蜂桥登录配置不可用',
          '请检查客户端的蜂桥 OAuth 配置，或使用 API Key 配置模型服务。',
        ),
    };
    if (_stage == _Stage.selecting) {
      return _buildKeyPicker(context, title, description);
    }
    return PopScope(
      canPop: !saving,
      child: UiContentDialog(
        size: connected || _stage == _Stage.reviewGrant
            ? UiDialogSize.compact
            : UiDialogSize.standard,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (connected) ...[
                    const _BeeBridgeLogo(),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                      child: UiSheetHeader(
                    title: title,
                    subtitle: connected ? _session!.name : null,
                    closeEnabled: !saving,
                    onClose: _cancelConsent,
                  )),
                ],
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
              SizedBox(height: connected ? 18 : 24),
              if (busy) ...[
                const Center(child: CupertinoActivityIndicator()),
                const SizedBox(height: 20),
              ],
              Text(
                description,
                style: const TextStyle(fontSize: 14, height: 1.6),
              ),
              if (!busy) ...[
                const SizedBox(height: 24),
                SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment:
                          connected ? WrapAlignment.end : WrapAlignment.start,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        if (_stage == _Stage.reviewGrant)
                          FilledButton(
                              onPressed: () => _start(),
                              child: const Text('发起授权')),
                        if (_stage == _Stage.previewConsent)
                          FilledButton(
                            onPressed: _approvePreview,
                            child: const Text('模拟同意授权'),
                          ),
                        if (_stage == _Stage.unavailable)
                          FilledButton(
                            onPressed: () => Navigator.of(context)
                                .pop(_DialogAction.configureManually),
                            child: const Text('使用 API Key 配置'),
                          ),
                        if (connected)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: Theme.of(context).primaryColor,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            iconAlignment: IconAlignment.end,
                            icon: const Icon(CupertinoIcons.arrow_right,
                                size: 16),
                            label: const Text('前往本地开发工具'),
                            onPressed: () => Navigator.of(context)
                                .pop(_DialogAction.openLocalTools),
                          )
                        else if (_stage == _Stage.success)
                          OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('完成'),
                          ),
                      ],
                    )),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BeeBridgeLogo extends StatelessWidget {
  const _BeeBridgeLogo({this.showCheck = true});

  final bool showCheck;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Stack(
        alignment: Alignment.bottomRight,
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                  CupertinoColors.systemOrange
                      .resolveFrom(context)
                      .withValues(alpha: .10),
                  scheme.surface),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const ProviderIcon(
                iconAssetPath: 'assets/icons/providers/beebridge.svg',
                name: '蜂桥',
                size: 28),
          ),
          if (showCheck)
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: CupertinoColors.systemGreen.resolveFrom(context),
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 1.5),
              ),
              child: const Icon(CupertinoIcons.check_mark,
                  size: 12, color: Colors.white),
            ),
        ],
      ),
    );
  }
}
