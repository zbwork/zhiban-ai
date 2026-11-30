import 'package:zhiban_ui/themes/night_style.dart';
import 'package:zhiban_client/onboarding/task_guide_target.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:zhiban_ui/widgets/ui_content_dialog.dart';
import 'package:zhiban_ui/widgets/ui_dialog.dart';
import 'package:zhiban_ui/widgets/ui_field_style.dart';
import 'package:zhiban_ui/widgets/ui_sheet_header.dart';

import '../services/beebridge_authorization.dart';

final beeBridgeBrowserLauncherProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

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
        icon: const Icon(CupertinoIcons.arrow_up_right_square, size: 16),
        label: Text(connected ? '更换蜂桥账号' : '使用蜂桥账号登录'),
        onPressed: () => showUiNoticeDialog(context, title: '暂未开放'),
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
                connected ? '已连接蜂桥账号' : '使用蜂桥账号连接',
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
      decoration: NightStyle.glass(scheme, BoxDecoration(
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
    required this.openBrowser,
    required this.onAuthorized,
    this.preview = false,
  });

  /// Local debug-only visual rehearsal; never invokes auth or persistence.
  final bool preview;
  final BeeBridgeAuthorization authorization;
  final Future<bool> Function(Uri) openBrowser;
  final Future<void> Function(BeeBridgeAuthorizationResult) onAuthorized;

  @override
  State<BeeBridgeAuthorizationDialog> createState() =>
      _BeeBridgeAuthorizationDialogState();
}

enum _Stage {
  starting,
  previewConsent,
  waiting,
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
  String? _browserError;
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

  Future<void> _start() async {
    final revision = ++_revision;
    _attempt?.cancel();
    _attempt = null;
    setState(() {
      _stage = _Stage.starting;
      _browserError = null;
    });
    if (_preview) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (mounted && revision == _revision) {
        setState(() => _stage = _Stage.previewConsent);
      }
      return;
    }
    try {
      final attempt = await widget.authorization.begin();
      if (!mounted || revision != _revision) {
        attempt.cancel();
        return;
      }
      _attempt = attempt;
      final uri = attempt.authorizationUri;
      if (uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw const FormatException('Invalid authorization URL');
      }
      setState(() => _stage = _Stage.waiting);
      // Attach the result handler before opening the browser; a callback can
      // arrive immediately, even while launchUrl is still pending.
      unawaited(_openBrowser(revision));
      final result = await attempt.result.timeout(const Duration(minutes: 5));
      if (!mounted || revision != _revision) return;
      if (result.apiKey.trim().isEmpty || result.accountId.trim().isEmpty) {
        throw const FormatException('Incomplete authorization result');
      }
      setState(() => _stage = _Stage.saving);
      await widget.onAuthorized(result);
      if (mounted && revision == _revision) {
        setState(() => _stage = _Stage.success);
      }
    } on BeeBridgeAuthorizationUnavailable {
      if (mounted && revision == _revision) {
        setState(() => _stage = _Stage.unavailable);
      }
    } catch (_) {
      // Never display raw exceptions: they may contain a code or credential.
      if (mounted && revision == _revision) {
        setState(() => _stage = _Stage.failed);
      }
    } finally {
      if (revision == _revision) _attempt?.cancel();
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

  Future<void> _openBrowser(int revision) async {
    try {
      final opened = await widget.openBrowser(_attempt!.authorizationUri);
      if (!opened) throw StateError('Browser launch failed');
      if (mounted && revision == _revision) {
        setState(() => _browserError = null);
      }
    } catch (_) {
      if (mounted && revision == _revision) {
        setState(() => _browserError = '浏览器未能打开，请点击下方按钮重试');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final saving = _stage == _Stage.saving;
    final busy =
        _stage == _Stage.starting || _stage == _Stage.waiting || saving;
    final (title, description) = switch (_stage) {
      _Stage.starting => ('连接蜂桥账号', '正在准备登录授权…'),
      _Stage.previewConsent => ('蜂桥账号授权', '演示账号将授权知办读取账号信息、获取可用模型和专用模型调用凭据。'),
      _Stage.waiting =>
        _preview
            ? ('正在确认授权', '正在模拟接收蜂桥授权结果…')
            : ('等待蜂桥授权', '请在浏览器中完成登录并同意授权，完成后将自动同步配置。'),
      _Stage.saving => (
        '正在同步配置',
        _preview ? '正在模拟同步账号配置与可用模型…' : '正在保存账号配置与可用模型…',
      ),
      _Stage.success =>
        _preview
            ? ('授权演示完成', '正式接通后，此处将完成账号连接与模型同步，再到本地开发工具切换模型服务。')
            : ('蜂桥账号已连接', '配置已保存。请到本地开发工具，将模型服务切换为蜂桥。'),
      _Stage.unavailable => (
        '蜂桥账号登录暂未开放',
        '蜂桥账号授权服务尚未接通。你可以先使用 API Key 配置模型服务。',
      ),
      _Stage.failed => ('连接未完成', '授权可能已取消或超时，或配置保存失败。请重试；原有配置会保留。'),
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
              if (_stage == _Stage.waiting && _browserError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _browserError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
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
                  if (_stage == _Stage.waiting && !_preview)
                    FilledButton(
                      onPressed: () => _openBrowser(_revision),
                      child: const Text('重新打开浏览器'),
                    ),
                  if (_stage == _Stage.failed)
                    FilledButton(onPressed: _start, child: const Text('重新授权')),
                  if (_stage == _Stage.unavailable)
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('使用 API Key 配置'),
                    ),
                  OutlinedButton(
                    onPressed: saving
                        ? null
                        : () => Navigator.of(context).pop(),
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
