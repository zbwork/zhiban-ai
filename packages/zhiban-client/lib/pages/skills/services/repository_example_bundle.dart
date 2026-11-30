import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../../../config/client_assets.dart';
import '../../../config/community_resources.dart';

/// Same-origin, content-verified resources. Pages and downloads are fetched only
/// when requested; a large presentation never blocks opening the skill catalog.
class RepositoryExampleBundle extends CachingAssetBundle {
  RepositoryExampleBundle(this.dio, this.digests, {this.cacheDirectory});
  final Dio dio;
  final Map<String, String> digests;
  final Directory? cacheDirectory;

  static String resourceUrl(String base, String name) {
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]*$').hasMatch(name) ||
        name.contains('..')) {
      throw const FormatException('示例文件路径无效');
    }
    return CommunityResources.resolve(base, 'examples/$name');
  }

  Future<File?> _cacheFile(String digest) async {
    try {
      final dir = cacheDirectory ??
          Directory(
              '${(await getApplicationSupportDirectory()).path}/community-resources/examples');
      await dir.create(recursive: true);
      return File('${dir.path}/$digest');
    } catch (_) {
      return null;
    }
  }

  bool _matches(List<int> bytes, String digest) =>
      sha256.convert(bytes).toString() == digest;

  @override
  Future<ByteData> load(String key) async {
    final digest = digests[key];
    // AssetImage consults the application asset manifest before loading a key.
    if (digest == null) {
      if (Uri.tryParse(key)?.hasScheme ?? false) {
        throw const FormatException('未登记的示例资源');
      }
      return rootBundle.load(key);
    }
    final cache = await _cacheFile(digest);
    if (cache != null && await cache.exists()) {
      final bytes = await cache.readAsBytes();
      if (_matches(bytes, digest)) return ByteData.sublistView(bytes);
    }
    Uint8List bytes;
    try {
      final response = await dio.get<ResponseBody>(key,
          options: Options(
              responseType: ResponseType.stream,
              followRedirects: false,
              receiveTimeout: const Duration(minutes: 2)));
      final chunks = BytesBuilder(copy: false);
      await for (final chunk in response.data!.stream) {
        if (chunks.length + chunk.length > 100 * 1024 * 1024) {
          throw const FormatException('示例文件过大');
        }
        chunks.add(chunk);
      }
      bytes = chunks.takeBytes();
      if (!_matches(bytes, digest)) throw const FormatException('示例文件校验失败');
    } catch (_) {
      // Only use the bundled copy when its bytes match this exact publication.
      final local = await rootBundle.load(ClientAssets.path(
          'assets/skill_examples/${Uri.parse(key).pathSegments.last}'));
      bytes =
          local.buffer.asUint8List(local.offsetInBytes, local.lengthInBytes);
      if (!_matches(bytes, digest)) rethrow;
    }
    if (cache != null) {
      try {
        final temporary =
            File('${cache.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
        await temporary.writeAsBytes(bytes, flush: true);
        await temporary.rename(cache.path);
      } catch (_) {/* Valid bytes remain usable without a writable cache. */}
    }
    return ByteData.sublistView(bytes);
  }
}
