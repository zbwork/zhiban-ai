import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:xml/xml.dart';

import 'package:readyagent_client/config/app_config.dart';
import 'package:readyagent_client/network/api_utils.dart';
import 'package:readyagent_client/network/network.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.currentBuildNumber,
    required this.latestVersion,
    required this.latestBuildNumber,
    required this.isUpdateAvailable,
    this.title = '',
    this.releaseNotes = '',
    this.downloadUrl = '',
    this.appcastUrl = '',
    this.appcastXml,
    this.isForced = false,
  });

  final String currentVersion;
  final String currentBuildNumber;
  final String latestVersion;
  final String latestBuildNumber;
  final bool isUpdateAvailable;
  final String title;
  final String releaseNotes;
  final String downloadUrl;
  final String appcastUrl;
  final String? appcastXml;
  final bool isForced;
}

class AppUpdateService {
  AppUpdateService({Dio? dio})
    : _dio = dio ?? (AppConfig.communityEdition ? _publicClient : request);

  // Release assets are public. Never send workspace credentials to GitHub.
  static final _publicClient = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );
  static const _releases =
      'https://github.com/lightarrives/ReadyAgent/releases';

  final Dio _dio;

  static String appcastUrl() {
    final platform = _currentPlatform();
    if (AppConfig.communityEdition) {
      return '$_releases/latest/download/appcast-$platform-${_currentArch()}.xml';
    }
    return '${AppConfig.apiUrl()}/app/appcast?platform=$platform&channel=stable';
  }

  Future<AppUpdateInfo?> fetchUpdateInfo() async {
    if (AppConfig.communityEdition &&
        !(Platform.isMacOS || Platform.isWindows)) {
      return null;
    }
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (AppConfig.communityEdition) {
        return await fetchCommunityUpdate(
          platform: _currentPlatform(),
          arch: _currentArch(),
          currentVersion: packageInfo.version,
          currentBuild: packageInfo.buildNumber,
        );
      }
      final response = await _dio.get<dynamic>(
        '/app/update-info',
        queryParameters: <String, dynamic>{
          'platform': _currentPlatform(),
          'arch': _currentArch(),
          'channel': 'stable',
          'current_version': packageInfo.version,
          'current_build': packageInfo.buildNumber,
        },
        options: Options(extra: const {'silent': true}),
      );

      return parseUpdateInfoPayload(
        responseAsMap(response),
        currentVersion: packageInfo.version,
        currentBuildNumber: packageInfo.buildNumber,
      );
    } catch (_) {
      return null;
    }
  }

  Future<AppUpdateInfo?> fetchCommunityUpdate({
    required String platform,
    required String arch,
    required String currentVersion,
    required String currentBuild,
  }) async {
    if (!const {
      'macos-arm64',
      'macos-x64',
      'windows-x64',
    }.contains('$platform-$arch')) {
      return null;
    }
    final filename = 'appcast-$platform-$arch.xml';
    final response = await _dio.get<String>(
      '$_releases/latest/download/$filename',
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (status) => status == 200 || status == 404,
      ),
    );
    // Each platform publishes independently. Older releases have no feed.
    if (response.statusCode == 404) {
      return AppUpdateInfo(
        currentVersion: currentVersion,
        currentBuildNumber: currentBuild,
        latestVersion: '',
        latestBuildNumber: '',
        isUpdateAvailable: false,
      );
    }
    const sparkle = 'http://www.andymatuschak.org/xml-namespaces/sparkle';
    final item = XmlDocument.parse(
      response.data ?? '',
    ).rootElement.getElement('channel')?.findElements('item').single;
    final version =
        item
            ?.getElement('shortVersionString', namespace: sparkle)
            ?.innerText
            .trim() ??
        '';
    final build =
        item?.getElement('version', namespace: sparkle)?.innerText.trim() ?? '';
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
        !RegExp(r'^[1-9]\d*$').hasMatch(build)) {
      throw const FormatException('更新清单版本无效');
    }
    final release = '$_releases/download/v$version';
    final extension = platform == 'windows' ? 'exe' : 'dmg';
    final artifact =
        '$release/ReadyAgent_${version}_${platform}_$arch.$extension';
    final enclosure = item?.getElement('enclosure');
    if (enclosure?.getAttribute('url') != artifact ||
        (int.tryParse(enclosure?.getAttribute('length') ?? '') ?? 0) <= 0 ||
        base64Decode(
              enclosure?.getAttribute('edSignature', namespace: sparkle) ?? '',
            ).length !=
            64) {
      throw const FormatException('更新清单与当前平台的安装包不匹配');
    }
    return AppUpdateInfo(
      currentVersion: currentVersion,
      currentBuildNumber: currentBuild,
      latestVersion: version,
      latestBuildNumber: build,
      isUpdateAvailable: BigInt.parse(build) > BigInt.parse(currentBuild),
      downloadUrl: artifact,
      appcastUrl: '$release/$filename',
      appcastXml: response.data,
    );
  }
}

AppUpdateInfo parseUpdateInfoPayload(
  Map<String, dynamic> data, {
  required String currentVersion,
  required String currentBuildNumber,
}) {
  final latestRaw = data['latest'];
  final latest = latestRaw is Map
      ? latestRaw.cast<String, dynamic>()
      : const <String, dynamic>{};
  final updateAvailable = data['update_available'] == true && latest.isNotEmpty;

  return AppUpdateInfo(
    currentVersion: (data['current_version'] ?? currentVersion).toString(),
    currentBuildNumber: (data['current_build_number'] ?? currentBuildNumber)
        .toString(),
    latestVersion: (latest['version'] ?? '').toString(),
    latestBuildNumber: (latest['build_number'] ?? '').toString(),
    isUpdateAvailable: updateAvailable,
    title: (latest['title'] ?? '').toString(),
    releaseNotes: (latest['release_notes'] ?? '').toString(),
    downloadUrl: (latest['download_url'] ?? '').toString(),
    appcastUrl: (latest['appcast_url'] ?? '').toString(),
    isForced: latest['is_forced'] == true,
  );
}

String _currentPlatform() {
  if (Platform.isMacOS) return 'macos';
  if (Platform.isWindows) return 'windows';
  if (Platform.isIOS) return 'ios';
  if (Platform.isAndroid) return 'android';
  return 'macos';
}

String _currentArch() {
  final value = Abi.current().toString().toLowerCase();
  if (value.contains('arm64')) return 'arm64';
  if (value.contains('x64') || value.contains('x86_64')) return 'x64';
  return 'universal';
}
