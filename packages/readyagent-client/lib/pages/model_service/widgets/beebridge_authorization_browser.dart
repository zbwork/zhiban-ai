import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';

import '../services/beebridge_authorization.dart';

class BeeBridgeAuthorizationBrowser extends StatefulWidget {
  const BeeBridgeAuthorizationBrowser({super.key, required this.attempt});
  final BeeBridgeAuthorizationAttempt attempt;

  static bool allowsNavigation(
    Uri? target,
    BeeBridgeAuthorizationAttempt attempt, {
    bool isSubframe = false,
  }) {
    if (target == null || target.userInfo.isNotEmpty) {
      return false;
    }
    // Turnstile creates a child document inside the BeeBridge registration form.
    if (isSubframe &&
        (target == Uri.parse('about:blank') ||
            target == Uri.parse('about:srcdoc'))) {
      return true;
    }
    if (target.host.isEmpty) return false;
    if (target.scheme == 'https' &&
        (target.origin == attempt.authorizationUri.origin ||
            (isSubframe &&
                target.origin == 'https://challenges.cloudflare.com'))) {
      return true;
    }
    final callback = attempt.redirect;
    return !isSubframe &&
        target.scheme == 'http' &&
        target.authority == callback.authority &&
        target.path == callback.path &&
        !target.hasFragment;
  }

  @override
  State<BeeBridgeAuthorizationBrowser> createState() =>
      _AuthorizationBrowserState();
}

class _AuthorizationBrowserState extends State<BeeBridgeAuthorizationBrowser> {
  late Future<WebViewEnvironment?> _environment;
  static Future<WebViewEnvironment>? _windowsProfile;
  late final bool _previousLogging;
  String? _failure;

  @override
  void initState() {
    super.initState();
    // The plugin otherwise logs navigation arguments, including authorization codes.
    final logging = PlatformInAppWebViewController.debugLoggingSettings;
    _previousLogging = logging.enabled;
    logging.enabled = false;
    _environment = _prepareEnvironment()..ignore();
  }

  @override
  void dispose() {
    PlatformInAppWebViewController.debugLoggingSettings.enabled =
        _previousLogging;
    super.dispose();
  }

  static Future<WebViewEnvironment> _createWindowsProfile() async {
    final support = await getApplicationSupportDirectory();
    final profile = Directory('${support.path}/beebridge-webview2');
    await profile.create(recursive: true);
    return WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(userDataFolder: profile.path));
  }

  Future<WebViewEnvironment?> _prepareEnvironment() async {
    if (InAppWebViewPlatform.instance == null) {
      throw StateError('WebView unavailable');
    }
    if (!Platform.isWindows) return null;
    final pending = _windowsProfile ??= _createWindowsProfile();
    try {
      return await pending;
    } catch (_) {
      if (identical(_windowsProfile, pending)) _windowsProfile = null;
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<WebViewEnvironment?>(
        future: _environment,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CupertinoActivityIndicator());
          }
          final failure = snapshot.hasError
              ? (Platform.isWindows
                  ? '无法启动授权窗口，请检查 WebView2 Runtime。'
                  : '无法启动应用内授权窗口。')
              : _failure;
          if (failure != null) {
            return Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(failure),
              TextButton(
                  onPressed: () => setState(() {
                        _failure = null;
                        _environment = _prepareEnvironment()..ignore();
                      }),
                  child: const Text('重新加载授权页')),
            ]));
          }
          return InAppWebView(
            webViewEnvironment: snapshot.data,
            initialUrlRequest: URLRequest(
                url: WebUri(widget.attempt.authorizationUri.toString())),
            initialSettings: InAppWebViewSettings(
              useShouldOverrideUrlLoading: true,
              allowsLinkPreview: false,
              disableContextMenu: true,
            ),
            shouldOverrideUrlLoading: (_, action) async =>
                BeeBridgeAuthorizationBrowser.allowsNavigation(
                        action.request.url?.uriValue, widget.attempt,
                        // WebKit also reports new-window requests as non-main-frame.
                        isSubframe: !action.isForMainFrame &&
                            (!Platform.isMacOS || action.targetFrame != null))
                    ? NavigationActionPolicy.ALLOW
                    : NavigationActionPolicy.CANCEL,
            onReceivedHttpError: (_, request, response) {
              if (mounted &&
                  request.isForMainFrame == true &&
                  request.url.origin ==
                      widget.attempt.authorizationUri.origin) {
                setState(
                    () => _failure = '蜂桥授权页返回 HTTP ${response.statusCode}。');
              }
            },
            onReceivedError: (_, request, error) {
              if (mounted &&
                  request.isForMainFrame == true &&
                  error.type != WebResourceErrorType.CANCELLED) {
                setState(() => _failure = '蜂桥授权页加载失败，请检查网络连接。');
              }
            },
          );
        },
      );
}
