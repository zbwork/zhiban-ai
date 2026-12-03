import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show FlutterError;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'package:readyagent_client/config/client_assets.dart';
import 'package:dio/dio.dart';
import 'package:readyagent_client/config/community_resources.dart';
import 'dart:typed_data';

/// Anonymous catalog client: intentionally has no session interceptors.
class CommunitySkillCatalog {
  CommunitySkillCatalog({Dio? dio, bool? offlineFallback})
      : _embedded = false,
        _offlineFallback = offlineFallback ?? dio == null,
        _dio = dio ??
            Dio(BaseOptions(
              baseUrl: CommunityResources.skillsBaseUrl,
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 15),
              followRedirects: false,
            ));

  /// Explicit offline snapshot for first-run fallback and deterministic tests.
  CommunitySkillCatalog.bundled()
      : _embedded = true,
        _offlineFallback = false,
        _dio = Dio();
  final bool _offlineFallback;
  String get _key => 'community_skills_collection_v2.${_dio.options.baseUrl}';
  final Dio _dio;
  final bool _embedded;

  final Map<String, Map<String, dynamic>> _bundles = {};

  Uri _bundleUri(String value) {
    final uri =
        Uri.parse(CommunityResources.resolve(_dio.options.baseUrl, value));
    final base = CommunityResources.origin(_dio.options.baseUrl);
    if (uri.origin != base.origin ||
        !uri.path.startsWith('${base.path}packages/')) {
      throw const FormatException('技能包下载来源无效');
    }
    return uri;
  }

  Future<({Uint8List bytes, String sha256})> downloadBundle(String uuid) async {
    if (!_bundles.containsKey(uuid)) await fetch();
    final item = _bundles[uuid];
    if (item != null && item['bundle_asset'] != null) {
      final asset = item['bundle_asset'] as String;
      if (!RegExp(r'^assets/community_skills/[a-z0-9-]+\.zip$')
          .hasMatch(asset)) {
        throw const FormatException('内置技能路径无效');
      }
      final data = await rootBundle.load(ClientAssets.path(asset));
      return (
        bytes: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        sha256: item['bundle_sha256'] as String
      );
    }
    if (item == null ||
        item['bundle_url'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$')
            .hasMatch(item['bundle_sha256'] as String? ?? '')) {
      throw StateError('技能包未发布，请刷新技能广场后重试');
    }
    var uri = _bundleUri(item['bundle_url'] as String);
    for (var redirect = 0; redirect <= 5; redirect++) {
      final response = await _dio.get<ResponseBody>(uri.toString(),
          options: Options(
              responseType: ResponseType.stream,
              followRedirects: false,
              validateStatus: (s) => s != null && s >= 200 && s < 400,
              receiveTimeout: const Duration(minutes: 2)));
      final body = response.data!;
      if ((response.statusCode ?? 0) >= 300) {
        await body.stream.drain<void>();
        final location = response.headers.value('location');
        if (location == null) {
          throw StateError('技能包跳转地址无效');
        }
        uri = _bundleUri(uri.resolve(location).toString());
        continue;
      }
      final type = body.headers['content-type']?.first ?? '';
      if (!type.contains('zip') && !type.contains('octet-stream')) {
        await body.stream.drain<void>();
        throw StateError('技能包响应无效');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        if (bytes.length + chunk.length > 200 * 1024 * 1024) {
          throw StateError('技能包过大');
        }
        bytes.add(chunk);
      }
      return (
        bytes: bytes.takeBytes(),
        sha256: item['bundle_sha256'] as String
      );
    }
    throw StateError('技能包跳转次数过多');
  }

  Future<Map<String, dynamic>> _bundled() async {
    final data = Map<String, dynamic>.from(jsonDecode(
        await rootBundle.loadString(
            ClientAssets.path('assets/community_skills/catalog.json'))) as Map);
    _bundles.clear();
    for (final item in data['items'] as List) {
      _bundles[item['skill_uuid'] as String] =
          Map<String, dynamic>.from(item as Map);
    }
    return data;
  }

  Future<Map<String, dynamic>> fetch() async {
    if (_embedded) return _bundled();
    try {
      return await _fetchRemote();
    } catch (_) {
      if (!_offlineFallback) rethrow;
      try {
        final raw = (await SharedPreferences.getInstance()).getString(_key);
        if (raw != null) {
          final cached = await _parse(jsonDecode(raw));
          // The remote catalogue and its download links can disappear together.
          // Prefer the complete shipped release of a known skill offline; keep
          // cache-only entries and their original download metadata.
          final shipped = await CommunitySkillCatalog.bundled().fetch();
          final byId = {for (final item in shipped['items']) item['skill_uuid']: item};
          for (final item in cached['items']) {
            final local = byId[item['skill_uuid']];
            if (local == null || local['code'] != item['code']) continue;
            item.addAll(local);
            _bundles[item['skill_uuid'] as String] = Map<String, dynamic>.from(item);
          }
          return cached;
        }
      } catch (_) {}
      return _bundled();
    }
  }

  Future<Map<String, dynamic>> _fetchRemote() async {
    final response = await _dio.get(CommunityResources.resolve(
        _dio.options.baseUrl, 'catalog/v1/skills.json'));
    final envelope = response.data;
    final data = await _parse(envelope);
    try {
      await (await SharedPreferences.getInstance())
          .setString(_key, jsonEncode(envelope));
    } catch (_) {/* Cache storage failure does not discard a valid response. */}
    return data;
  }

  Future<String> _iconUrl(String icon) async {
    final base = CommunityResources.origin(_dio.options.baseUrl);
    final url = CommunityResources.resolve(_dio.options.baseUrl, icon);
    final uri = Uri.parse(url);
    final prefix = '${base.path}assets/skills/';
    if (uri.origin != base.origin || !uri.path.startsWith(prefix)) return url;
    final match = RegExp(r'^([a-f0-9]{64})/(skill-[a-z0-9-]+\.png)$')
        .firstMatch(uri.path.substring(prefix.length));
    if (match == null) return url;
    final asset = 'assets/images/${match[2]}';
    try {
      final data = await rootBundle.load(ClientAssets.path(asset));
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      if (sha256.convert(bytes).toString() == match[1]) return 'asset://$asset';
    } on FlutterError {
      // New icons may only be available from the published catalogue.
    }
    return url;
  }

  Future<Map<String, dynamic>> _parse(dynamic envelope) async {
    if (envelope is! Map ||
        envelope['format_version'] != 1 ||
        envelope['collection_version'] != 2 ||
        envelope['success'] != true ||
        envelope['data'] is! Map) {
      throw const FormatException('技能目录响应无效');
    }
    final data = Map<String, dynamic>.from(envelope['data'] as Map);
    if (data['items'] is! List ||
        data['categories'] is! List ||
        data['total'] != (data['items'] as List).length) {
      throw const FormatException('技能目录不完整');
    }
    final codes = <String>{};
    final items = <Map<String, dynamic>>[];
    for (final raw in data['items'] as List) {
      if (raw is! Map ||
          raw['code'] is! String ||
          (raw['code'] as String).isEmpty ||
          raw['skill_uuid'] is! String ||
          (raw['skill_uuid'] as String).isEmpty ||
          raw['name'] is! String ||
          !codes.add(raw['code'] as String)) {
        throw const FormatException('技能目录条目无效');
      }
      for (final field in [
        'description',
        'latest_version',
        'usage_example',
        'icon_url',
        'source'
      ]) {
        if (raw[field] != null && raw[field] is! String) {
          throw const FormatException('技能目录字段无效');
        }
      }
      // Keep the cached publication intact so future builds can resolve it again.
      final item = Map<String, dynamic>.from(raw);
      final icon = item['icon_url'] as String? ?? '';
      if (icon.isNotEmpty) item['icon_url'] = await _iconUrl(icon);
      items.add(item);
      for (final field in ['category_id', 'sort_order', 'install_count']) {
        if (raw[field] != null && raw[field] is! int) {
          throw const FormatException('技能目录数字字段无效');
        }
      }
    }
    for (final raw in data['categories'] as List) {
      if (raw is! Map ||
          raw['id'] is! int ||
          raw['code'] is! String ||
          raw['name'] is! String ||
          raw['sort_order'] is! int) {
        throw const FormatException('技能分类无效');
      }
    }
    data['items'] = items;
    _bundles.clear();
    for (final raw in data['items'] as List) {
      _bundles[raw['skill_uuid'] as String] =
          Map<String, dynamic>.from(raw as Map);
    }
    return data;
  }
}
