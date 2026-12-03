import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import '../../../services/local_agent_service.dart';
import '../../model_service/models/ai_endpoint_type.dart';
import '../../model_service/models/ai_provider_config.dart';
import 'local_model_client.dart';
import 'local_workspace_store.dart';
import 'local_attachment.dart';
import 'package:crypto/crypto.dart';

typedef CommunityApproval = Future<bool> Function(
    Map<String, dynamic> approval);

/// One supervised helper per in-flight turn. Credentials only cross anonymous stdin.
class CommunityRuntime {
  /// Keep legacy storage paths/history intact, but never send a non-UUID to
  /// the execution protocol. New employees always have native UUID identities.
  static String employeeIdentity(String employee) {
    final uuid = RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$');
    if (uuid.hasMatch(employee)) return employee;
    if (employee.startsWith('official-') &&
        uuid.hasMatch(employee.substring(9))) {
      return LocalWorkspaceStore.uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8',
          'readyagent-community/legacy-employee/$employee');
    }
    throw const LocalModelException('数字员工标识无效，请重新创建该员工');
  }

  static Future<({Map<String, String> models, String? defaultModel})> officialModels(String engine) async {
    final data = await _queryComponent(['--employee-models', engine],
        '无法读取引擎的模型列表，请检查本机引擎版本和登录状态');
    return (models: Map<String, String>.from(data['models'] as Map),
        defaultModel: data['defaultModel'] as String?);
  }

  static Future<bool> standaloneCliAvailable(String engine) async {
    final result = await _queryComponent(
        ['--employee-check', engine, 'managed'], '无法检测数字员工引擎');
    return switch (result['status']) {
      'ready' => result['source'] != 'desktop',
      'missing' || 'error' => false,
      _ => throw const LocalModelException('无法检测数字员工引擎'),
    };
  }

  /// Returns a terminal login command only when the native CLI reports signed out.
  static Future<String?> checkEngine(String engine, {required bool official}) async {
    final data = await _queryComponent(
        ['--employee-check', engine, official ? 'official' : 'managed'], '无法检查本地引擎，请重新检测');
    switch (data['status']) {
      case 'ready': return null;
      case 'login': return data['command'] as String;
      case 'missing': throw const LocalModelException('请到「本地开发工具」安装对应的命令行，然后重新检测。');
      default: throw const LocalModelException('命令行状态检测失败，请在「本地开发工具」检查安装后重试。');
    }
  }

  static Future<Map> _queryComponent(List<String> args, String failure) async {
    final process = await _startComponent(args);
    try {
      await process.stdin.close();
      final results = await Future.wait<Object>([
        process.stdout.transform(utf8.decoder).join(),
        process.stderr.drain<void>().then((_) => ''),
        process.exitCode,
      ]).timeout(const Duration(seconds: 22));
      if (results[2] != 0) throw LocalModelException(failure);
      return jsonDecode(results.first as String) as Map;
    } finally {
      process.kill();
    }
  }

  static Future<Process> _startComponent(List<String> arguments) async {
    final paths = LocalAgentService.instance.communityComponentPaths;
    final entry = '${paths['package']}/dist/desktop/community.js';
    if (!File(entry).existsSync() || !File(paths['node']!).existsSync()) {
      throw const LocalModelException('本地运行组件缺失，请重新构建或更新客户端');
    }
    return Process.start(paths['node']!, [entry, ...arguments],
        includeParentEnvironment: false,
        environment: {
          for (final key in [
            'HOME', 'PATH', 'APPDATA', 'CODEX_HOME', 'CLAUDE_CONFIG_DIR',
            'OPENAI_API_KEY', 'OPENAI_BASE_URL','ANTHROPIC_API_KEY','ANTHROPIC_BASE_URL',
            'ANTHROPIC_AUTH_TOKEN','CLAUDE_CODE_OAUTH_TOKEN','HTTP_PROXY','HTTPS_PROXY','NO_PROXY',

            'USERPROFILE',
            'SystemRoot',
            'WINDIR',
            'TEMP',
            'TMP',
            if (Platform.isWindows) ...[
              'ProgramW6432',
              'ProgramFiles',
              'ProgramFiles(x86)',
            ],
            'LOCALAPPDATA'
          ])
            if (Platform.environment[key] != null)
              key: Platform.environment[key]!,
          'LANG': 'en_US.UTF-8',
          if (Platform.isWindows)
            'READYAGENT_LOCAL_BRIDGE':
                '${File(Platform.resolvedExecutable).parent.path}/readyagent-local-bridge.exe',
        });
  }

  Future<Map<String, dynamic>> run({
    required AiProviderConfig? provider,
    required AiEndpointType protocol,
    required Future<String?> Function(String) readToolKey,
    required String employee,
    required String name,
    required String messageId,
    required String engine,
    String? cliModel,
    bool officialCodex = false,
    ({String baseUrl, String apiKey})? claudeRoute,
    String? workspace,
    String permissionMode = 'full',
    String? skillsDir,
    List<LocalAttachment> attachments = const [],
    required String message,
    required String persona,
    required String history,
    required CancelToken cancelToken,
    required CommunityApproval approve,
    required void Function(Map<String, dynamic>) onEvent,
  }) async {
    final executionEmployee = employeeIdentity(employee);
    final support = await getApplicationSupportDirectory();
    final documents = await getApplicationDocumentsDirectory();
    final process = await _startComponent(const []);
    final ready = Completer<void>();
    final result = Completer<Map<String, dynamic>>();
    unawaited(result.future
        .then<void>((_) {}, onError: (Object _, StackTrace __) {}));
    final runId = LocalWorkspaceStore.uuid.v4();
    final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 15)));
    var submitted = false;
    var executionAttachments = attachments;
    List<LocalAttachment> executionCopies = [];
    var closed = false;
    void write(Map<String, dynamic> input) =>
        process.stdin.writeln(jsonEncode(input));
    void fail(String message) {
      if (!ready.isCompleted) {
        ready.completeError(LocalModelException(message));
      } else if (!result.isCompleted) {
        result.completeError(LocalModelException(message));
      }
    }

    Future<void> cancel() async {
      if (closed) return;
      if (!ready.isCompleted) {
        ready.completeError(const LocalModelException('已停止生成'));
        await process.stdin.close();
        return;
      }
      if (submitted) {
        try {
          await dio
              .post<dynamic>('/app/runs/$runId/cancel', data: {'fence': 1});
        } catch (_) {}
      }
      if (!result.isCompleted) {
        result.completeError(const LocalModelException('已停止生成'));
      }
      process.stdin.close();
    }

    final subscription = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      try {
        final input = jsonDecode(line) as Map<String, dynamic>;
        switch (input['type']) {
          case 'ready':
            final uri = Uri.parse(input['url'] as String);
            if (uri.scheme != 'http' ||
                uri.host != '127.0.0.1' ||
                !uri.hasPort ||
                uri.userInfo.isNotEmpty ||
                !['', '/'].contains(uri.path)) {
              fail('本地连接组件地址无效');
              return;
            }
            dio.options.baseUrl = uri.origin;
            dio.options.headers['Authorization'] = 'Bearer ${input['key']}';
            if (!ready.isCompleted) ready.complete();
          case 'error':
            final code = input['code'];
            fail(code == 'local.employee_busy' ? '该员工正在另一个窗口执行，请等待本轮结束' : code == 'local.isolation_unavailable'
                ? '本地执行隔离组件不可用，请检查运行组件'
                : code == 'local.model_protocol_mismatch'
                    ? '当前模型协议不支持所选引擎，Codex 需要支持 Responses 的服务商'
                    : '本地执行未能启动（$code）');
          case 'event':
            onEvent(input['frame'] as Map<String, dynamic>);
          case 'toolRoute':
            if (input['id'] != runId || !submitted || provider == null ||
                protocol != AiEndpointType.openaiCompatible) return;
            unawaited(() async {
              String? key;
              try {
                if (!cancelToken.isCancelled) key = await readToolKey(provider.id);
              } catch (_) { /* The optional tool reports a missing route. */ }
              if (closed || cancelToken.isCancelled || result.isCompleted) return;
              write({
                'type': 'toolRoute', 'id': runId,
                if (key != null && key.isNotEmpty) 'route': {
                  'baseURL': provider.baseUrl, 'apiKey': key,
                  'headers': provider.customHeaders, 'protocol': 'openai-compatible',
                },
              });
            }());
          case 'approval':
            unawaited(() async {
              var allowed = false;
              try {
                allowed = !cancelToken.isCancelled && await approve(input);
              } catch (_) {}
              if (cancelToken.isCancelled || result.isCompleted) return;
              try {
                await dio.post<dynamic>(
                    '/app/runs/$runId/approvals/${input['id']}',
                    data: {
                      'revision': input['revision'],
                      'approved': allowed,
                      'scope': 'once'
                    });
              } catch (_) {}
            }());
          case 'result':
            if (!result.isCompleted) result.complete(input);
        }
      } catch (_) {
        fail('本地运行组件返回数据异常');
      }
    }, onError: (_) => fail('本地运行组件连接中断'));
    // Never forward raw helper stderr, which may include upstream response details.
    final errors = process.stderr.listen((_) {});
    unawaited(process.exitCode.then((_) => fail('本地运行组件已退出，请重试')));
    unawaited(cancelToken.whenCancel.then((_) => cancel()));
    try {
      write({
        'type': 'initialize',
        'privateRoot': '${support.path}/community-runtime/$employee',
        'documentsRoot': documents.path
      });
      await ready.future.timeout(const Duration(seconds: 45));
      if (cancelToken.isCancelled) throw const LocalModelException('已停止生成');
      if (executionEmployee != employee && attachments.isNotEmpty) {
        executionCopies = await LocalAttachmentService()
            .persist(executionEmployee, attachments);
        executionAttachments = executionCopies;
      }
      String? confirmation;
      if (permissionMode == 'full') {
        final proof = await dio.post<Map<String, dynamic>>(
            '/app/workspaces/full-confirmation',
            data: {'conversation': executionEmployee});
        confirmation = proof.data!['id'] as String;
      }
      if (cancelToken.isCancelled) throw const LocalModelException('已停止生成');
      submitted = true;
      write({
        'type': 'submit',
        'id': runId,
        'employee': executionEmployee,
        'name': name,
        'messageId': messageId,
        'engine': engine,
        'mode': permissionMode,
        if (confirmation != null) 'confirmation': confirmation,
        if (workspace != null && workspace.isNotEmpty) 'workspace': workspace,
        if (skillsDir != null) 'skillsDir': skillsDir,
        'attachments': [
          for (final file in executionAttachments)
            {
              'name': file.name,
              'path': await File(file.path).resolveSymbolicLinks(),
              'size': file.size,
              'sha256': sha256
                  .convert(await File(file.path).readAsBytes())
                  .toString(),
            }
        ],
        'model': cliModel ?? engine,
        if (officialCodex) 'officialCodex': true,
        if (cliModel != null) 'cliModel': cliModel,
        if (claudeRoute != null) 'claudeRoute': {'baseURL': claudeRoute.baseUrl, 'apiKey': claudeRoute.apiKey},
        'message': message,
        'persona': persona,
        'history': history,
        if (provider != null && protocol == AiEndpointType.openaiCompatible)
          'hasToolRoute': true,
      });
      // Allow long skill authoring and visual checks; the helper's lease is 60 minutes.
      final value = await result.future.timeout(const Duration(minutes: 61));
      if (cancelToken.isCancelled) throw const LocalModelException('已停止生成');
      return value;
    } finally {
      closed = true;
      await process.stdin.close().catchError((_) {});
      try {
        await process.exitCode.timeout(const Duration(seconds: 10));
      } catch (_) {
        process.kill();
      }
      await subscription.cancel();
      await errors.cancel();
      dio.close(force: true);
      for (final copy in executionCopies) {
        await File(copy.path).delete().catchError((_) => File(copy.path));
      }
    }
  }
}
