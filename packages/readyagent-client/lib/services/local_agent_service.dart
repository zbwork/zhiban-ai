import 'package:readyagent_client/pages/chat/widgets/file_preview/attachment_preview_loader.dart';
import 'package:readyagent_client/pages/chat/widgets/file_preview/attachment_preview_target.dart';
import 'local_runtime_api.dart';
import 'local_workspace_error.dart';
import 'dart:async';
import 'package:readyagent_client/services/conversation_models.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ffi' show Abi;
import 'dart:typed_data';
import 'package:readyagent_client/pages/chat/widgets/file_preview/local_artifact_source.dart';

import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:readyagent_client/config/app_config.dart';
import 'package:readyagent_client/pages/drive/services/drive_bytes_upload.dart';

/// Owns the local helper. Credentials travel through its parent pipe, never argv,
/// model prompts, workspace files or the app's HTTP logger.
class LocalAgentService extends ChangeNotifier {
  LocalAgentService._();
  static final instance = LocalAgentService._();
  final _resultsSaved = StreamController<String>.broadcast();
  Stream<String> get resultsSaved => _resultsSaved.stream;
  static const _nodeOverride = String.fromEnvironment('LOCAL_AGENT_NODE');
  static const _packageOverride = String.fromEnvironment('LOCAL_AGENT_PACKAGE');

  /// Auto-recovery gave up; only an explicit user action retries from here.
  bool needsManualReconnect = false;

  /// 5s→300s backoff. The helper reconnects its own channel; this only covers a dead helper process.
  static Duration supervisionBackoff(int attempt) =>
      Duration(seconds: attempt <= 0 ? 5 : (5 << (attempt - 1)).clamp(5, 300));

  /// After this many failed restarts we stop and tell the user, rather than respawning forever.
  static const supervisionAttemptLimit = 6;
  Dio? _ipc;
  String? _scope;
  String? _storageScope;
  final Map<String, String> _contexts = {};
  int _generation = 0;
  int get lifecycleGeneration => _generation;
  final Set<CancelToken> _uploads = {};
  String deviceId = '';
  Map<String, String> availableEngines = const {};
  bool supportsEngine(String engine) => availableEngines.containsKey(engine);
  String status = 'offline';
  String errorMessage = '';
  final Map<String, Map<String, dynamic>> approvals = {};
  final Map<String, String> activeRuns = {};
  bool get online => status == 'online' && _ipc != null;
  bool get supported => false;

  static Map<String, dynamic>? identity(String token) {
    try {
      final claims = (jsonDecode(utf8.decode(
                  base64Url.decode(base64Url.normalize(token.split('.')[1]))))
              as Map)
          .cast<String, dynamic>();
      final scope = '${claims['act_scope'] ?? ''}';
      final tenantId = claims['act_tid'];
      final tenant = scope == 'tenant' && tenantId is int && tenantId > 0
          ? 'id:$tenantId'
          : scope.startsWith('tenant:') && scope.length > 7
              ? scope.substring(7)
              : '';
      if (tenant.isEmpty || claims['sub'] == null || claims['sid'] == null) {
        return null;
      }
      return {
        'account': claims['sub'],
        'tenant': tenant,
        'loginSession': claims['sid']
      };
    } catch (_) {
      return null;
    }
  }

  String _identityKey(Map<String, dynamic> value) =>
      '${value['tenant']}:${value['account']}:${value['loginSession']}';

  Future<void> beforeIdentityChange(String? nextToken) async {
    ConversationModels.instance.clear();
    final next = nextToken == null ? null : identity(nextToken);
    if (next == null || _scope != _identityKey(next)) {
      await stop();
      _scope = null;
    }
  }

  Future<void> ensureReady() => Future.error(StateError('团队任务执行已下线'));

  Map<String, String> get communityComponentPaths {
    final executableDir = File(Platform.resolvedExecutable).parent;
    final bundleRoot = Platform.isMacOS
        ? '${executableDir.parent.path}/Resources/local-agent'
        : '${executableDir.path}/local-agent';
    final architecture = Abi.current() == Abi.macosArm64 ? 'arm64' : 'x64';
    // v2 Mac bundles keep native Node/npm dependencies separate for each ABI.
    // The legacy flat layout remains readable during development/upgrade.
    final bundle =
        Platform.isMacOS && Directory('$bundleRoot/$architecture').existsSync()
            ? '$bundleRoot/$architecture'
            : bundleRoot;
    return {
      'package': !kReleaseMode && _packageOverride.isNotEmpty
          ? _packageOverride
          : '$bundle/community-runtime',
      'node': !kReleaseMode && _nodeOverride.isNotEmpty
          ? _nodeOverride
          : '$bundle/node/${Platform.isWindows ? 'node.exe' : 'bin/node'}',
    };
  }

  Future<Map<String, bool>> checkComponents() async => const {};

  Future<Map<String, dynamic>> control(
      String path, Map<String, dynamic> body) async {
    if (!online || _ipc == null) throw StateError('这台电脑的运行组件未连接');
    final response = await _ipc!.post<dynamic>(path, data: body);
    return (response.data as Map).cast<String, dynamic>();
  }

  Future<String?> saveArtifact(LocalArtifactSource source,
      {String name = '本地产物'}) async {
    final target = await getSaveLocation(suggestedName: name);
    if (target == null) return null;
    final loader = AttachmentPreviewLoader();
    try {
      final bytes = await loader.read(
          AttachmentPreviewTarget(url: source.url, name: name), 'file',
          maxBytes: 128 * 1024 * 1024);
      await XFile.fromData(bytes, name: name).saveTo(target.path);
    } finally {
      loader.dispose();
    }
    return target.path;
  }

  Future<void> uploadArtifact(LocalArtifactSource source,
      {required String name,
      required String mime,
      required int generation,
      required CancelToken cancel}) async {
    void check() {
      if (generation != _generation || !online || cancel.isCancelled) {
        throw StateError('登录或文件已变化，请重新确认上传');
      }
    }

    check();
    _uploads.add(cancel);
    Dio? api;
    Dio? storage;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString(AppConfig.storageTokenKey) ?? '';
      check();
      final who = identity(token);
      if (who == null || _identityKey(who) != _scope) {
        throw StateError('登录已变化，请重新确认上传');
      }
      // No global interceptor can replace this upload's account or environment.
      api = Dio(BaseOptions(
          baseUrl: AppConfig.apiUrl(),
          headers: {'Authorization': 'Bearer $token', 'X-API-Version': '2.0'},
          followRedirects: false,
          connectTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(minutes: 3),
          receiveTimeout: const Duration(minutes: 3)));
      storage = Dio(BaseOptions(
          followRedirects: false,
          connectTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(minutes: 3),
          receiveTimeout: const Duration(minutes: 3)));
      final bytes = await readArtifact(source, 128 * 1024 * 1024, cancel);
      check();
      await DriveBytesUpload(api: api, storage: storage).toPersonal(
          bytes: bytes,
          name: name,
          mime: mime.isEmpty ? 'application/octet-stream' : mime,
          cancel: cancel);
      check();
    } finally {
      _uploads.remove(cancel);
      api?.close(force: true);
      storage?.close(force: true);
    }
  }

  Future<void> openDirectory(String path) async {
    if (!await Directory(path).exists()) throw StateError('目录不存在');
    final result = await Process.run(
        Platform.isMacOS ? '/usr/bin/open' : 'explorer.exe', [path]);
    if (result.exitCode != 0) throw StateError('无法打开目录');
  }

  Future<void> revealArtifact(LocalArtifactSource source) async {
    await ensureReady();
    final original =
        await control('/app/artifacts/original', source.toRequest());
    final path = original['path'] as String;
    final result = await Process.run(
        Platform.isMacOS ? '/usr/bin/open' : 'explorer.exe',
        Platform.isMacOS ? ['-R', path] : ['/select,', path]);
    if (result.exitCode != 0) throw StateError('原文件不可用，请另存后查看');
  }

  Future<Uint8List> readArtifact(
      LocalArtifactSource source, int limit, CancelToken cancel) async {
    await ensureReady();
    if (cancel.isCancelled || _ipc == null) throw StateError('预览已取消');
    final response = await _ipc!.post<ResponseBody>('/app/artifacts/read',
        data: source.toRequest(),
        cancelToken: cancel,
        options: Options(responseType: ResponseType.stream));
    final body = response.data!;
    final length = int.tryParse(body.headers['content-length']?.first ?? '');
    if (length != null && length > limit) {
      await body.stream.listen((_) {}).cancel();
      throw StateError('文件超过预览大小限制，请另存后打开');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in body.stream) {
      if (cancel.isCancelled || bytes.length + part.length > limit) {
        throw StateError('预览已取消或文件超过大小限制');
      }
      bytes.add(part);
    }
    final result = bytes.takeBytes();
    verifyArtifactHash(result, source.sha256);
    return result;
  }

  Future<String> contextId(String conversation) async {
    final prefs = await SharedPreferences.getInstance();
    final who = identity(prefs.getString(AppConfig.storageTokenKey) ?? '');
    if (who == null) throw StateError('请重新登录');
    _storageScope = '${AppConfig.apiUrl()}:${who['tenant']}:${who['account']}';
    final key = 'local_context:$_storageScope:$conversation';
    final remote = await LocalRuntimeApi().conversation(conversation);
    final canonical = '${remote['context_id'] ?? ''}';
    if (RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(canonical)) {
      _contexts[key] = canonical;
      await prefs.setString(key, canonical);
      return canonical;
    }
    final cached = _contexts[key];
    if (cached != null) return cached;
    final old = prefs.getString(key);
    if (old != null) return _contexts.putIfAbsent(key, () => old);
    final value = _contexts.putIfAbsent(key, () => const Uuid().v4());
    await prefs.setString(key, value);
    return value;
  }

  Future<Map<String, dynamic>> workspace(
      String employee, String conversation, String name) async {
    await ensureReady();
    final generation = _generation;
    String context;
    try {
      context = await contextId(conversation);
    } catch (error) {
      throw LocalWorkspaceError.from(error);
    }
    if (_generation != generation) throw StateError('本机运行登录已变化');
    try {
      return await control('/app/workspaces/default',
          {'employee': employee, 'conversation': context, 'name': name});
    } catch (error) {
      throw LocalWorkspaceError.from(error, contextId: context);
    }
  }

  Future<String> modelForConversation(String conversation) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('local_model:$_storageScope:$conversation') ?? '';
  }

  Future<void> setModel(String conversation, String model) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('local_model:$_storageScope:$conversation', model);
    notifyListeners();
  }

  Future<void> adoptConversation(String previous, String next) async {
    if (previous == next) return;
    final prefs = await SharedPreferences.getInstance();
    final context = await contextId(previous);
    final key = 'local_context:$_storageScope:$next';
    _contexts[key] = context;
    await prefs.setString(key, context);
    await setModel(next, await modelForConversation(previous));
  }

  Future<void> answerApproval(Map<String, dynamic> approval, bool approved,
      {String scope = 'once'}) async {
    await control('/app/runs/${approval['run']}/approvals/${approval['id']}', {
      'revision': approval['revision'],
      'approved': approved,
      'scope': scope
    });
    approvals.remove('${approval['id']}');
    notifyListeners();
  }

  Future<void> stop() async {
    ++_generation;
    for (final upload in _uploads) {
      upload.cancel('本机运行已停止');
    }
    _ipc?.close(force: true);
    _ipc = null;
    status = 'offline';
    deviceId = '';
    availableEngines = const {};
    approvals.clear();
    activeRuns.clear();
    notifyListeners();
  }
}
