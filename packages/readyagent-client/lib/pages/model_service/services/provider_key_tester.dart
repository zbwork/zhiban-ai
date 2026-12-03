import 'package:dio/dio.dart';

import '../models/ai_endpoint_type.dart';
import 'model_modality_classifier.dart';

class ProviderKeyTestResult {
  const ProviderKeyTestResult.ok(this.message, {this.firstTextModel})
      : ok = true;
  const ProviderKeyTestResult.fail(this.message)
      : firstTextModel = null,
        ok = false;

  final String? firstTextModel;
  final bool ok;
  final String message;
}

/// 用 API Key 直连服务商探测一次连通性/密钥有效性。
///
/// 只是"能不能连上、Key 对不对"的轻量探测，不代表完整可用（比如某些自定义
/// 协议没有稳定可探测的端点）。**故意不用 [Request.instance.dio]**——那个单例
/// 挂了发给 agent-bus 平台自己的 Authorization 拦截器，直接拿去打第三方厂商
/// 会把平台会话 token 泄漏出去；这里用一个干净、无拦截器的临时 Dio 实例。
class ProviderKeyTester {
  const ProviderKeyTester();

  Future<ProviderKeyTestResult> test({
    required AiEndpointType endpointType,
    required String baseUrl,
    required String apiKey,
    Map<String, String> customHeaders = const {},
  }) async {
    final trimmedBase = baseUrl.trim();
    final trimmedKey = apiKey.trim();
    if (trimmedBase.isEmpty) {
      return const ProviderKeyTestResult.fail('请先填写 API 地址');
    }
    final uri = Uri.tryParse(trimmedBase);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return const ProviderKeyTestResult.fail('请填写有效的 API 地址');
    }
    if (trimmedKey.isEmpty) {
      return const ProviderKeyTestResult.fail('请先填写 API 密钥');
    }

    switch (endpointType) {
      case AiEndpointType.openaiCompatible:
        final root = _stripSlash(trimmedBase);
        final apiBase = uri.path.isEmpty || uri.path == '/' ? '$root/v1' : root;
        return _get(
          url: '$apiBase/models',
          headers: {...customHeaders, 'Authorization': 'Bearer $trimmedKey'},
        );
      case AiEndpointType.anthropicMessages:
        final base = _stripSlash(trimmedBase);
        final url = base.endsWith('/v1') ? '$base/models' : '$base/v1/models';
        return _get(
          url: url,
          headers: {
            ...customHeaders,
            'x-api-key': trimmedKey,
            'anthropic-version': '2023-06-01',
          },
        );
      case AiEndpointType.googleGenerativeAi:
        final base = _stripSlash(trimmedBase);
        final url =
            base.endsWith('/v1beta') ? '$base/models' : '$base/v1beta/models';
        return _get(
          url: url,
          headers: customHeaders,
          queryParameters: {'key': trimmedKey},
        );
      case AiEndpointType.custom:
        return const ProviderKeyTestResult.fail('自定义协议暂不支持自动检测，请手动确认密钥可用');
    }
  }

  Future<ProviderKeyTestResult> _get({
    required String url,
    Map<String, String>? headers,
    Map<String, String>? queryParameters,
  }) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
        validateStatus: (status) => true,
      ),
    );
    try {
      final response = await dio.get<dynamic>(
        url,
        queryParameters: queryParameters,
        options: Options(headers: headers, followRedirects: false),
      );
      final status = response.statusCode ?? 0;
      if (status >= 200 && status < 300) {
        final data = response.data;
        if (data is! Map ||
            (data['data'] is! List && data['models'] is! List)) {
          return const ProviderKeyTestResult.fail('服务地址未返回有效的模型列表');
        }
        final rows = data['data'] is List ? data['data'] : data['models'];
        final ids = (rows as List)
            .whereType<Map>()
            .map((m) => m['id'] ?? m['name'])
            .whereType<String>()
            .map((id) => id.replaceFirst(RegExp(r'^models/'), ''));
        return ProviderKeyTestResult.ok(
          '检测成功，密钥可用',
          firstTextModel: ids
              .where(
                (id) =>
                    id.isNotEmpty && classifyModelId(id) == ModelModality.text,
              )
              .firstOrNull,
        );
      }
      if (status == 401 || status == 403) {
        return ProviderKeyTestResult.fail('密钥无效或未授权（HTTP $status）');
      }
      return ProviderKeyTestResult.fail('请求失败（HTTP $status）');
    } on DioException catch (error) {
      return ProviderKeyTestResult.fail(
        '网络请求失败，请检查模型地址、密钥和网络（${error.type.name}）',
      );
    } finally {
      dio.close();
    }
  }

  String _stripSlash(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;
}
