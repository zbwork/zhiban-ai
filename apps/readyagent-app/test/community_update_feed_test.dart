import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/services/app_update_service.dart';

const releases = 'https://github.com/lightarrives/ReadyAgent/releases';
const version = '1.0.7';
final signature = base64Encode(List.filled(64, 42));

Future<AppUpdateInfo?> check(String target,
    {int status = 200,
    String installed = '10601',
    String? artifactOverride,
    String? signed}) {
  final parts = target.split('-');
  final extension = parts.first == 'windows' ? 'exe' : 'dmg';
  final artifact = artifactOverride ??
      '$releases/download/v$version/ReadyAgent_${version}_${parts.first}_${parts.last}.$extension';
  final dio = Dio()
    ..interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      expect(request.uri.toString(),
          '$releases/latest/download/appcast-$target.xml');
      expect(request.headers.containsKey('Authorization'), isFalse);
      handler.resolve(Response<String>(
          requestOptions: request, statusCode: status, data: '''
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
<sparkle:shortVersionString>$version</sparkle:shortVersionString><sparkle:version>10702</sparkle:version>
<enclosure url="$artifact" length="512" sparkle:edSignature="${signed ?? signature}" />
</item></channel></rss>'''));
    }));
  return AppUpdateService(dio: dio).fetchCommunityUpdate(
      platform: parts.first,
      arch: parts.last,
      currentVersion: '1.0.6',
      currentBuild: installed);
}

void main() {
  for (final target in ['macos-arm64', 'macos-x64', 'windows-x64']) {
    test('$target discovers newer signed installer and pins release', () async {
      final info = (await check(target))!;
      expect(info.isUpdateAvailable, isTrue);
      expect(info.latestBuildNumber, '10702');
      expect(
          info.appcastUrl, '$releases/download/v$version/appcast-$target.xml');
    });
  }
  test('unpublished platform, same build, and older build offer no update',
      () async {
    expect(
        (await check('windows-x64', status: 404))!.isUpdateAvailable, isFalse);
    for (final build in ['10702', '11000']) {
      expect((await check('macos-arm64', installed: build))!.isUpdateAvailable,
          isFalse);
    }
    expect(await check('windows-arm64'), isNull);
  });
  test('rejects mismatched asset and missing Ed25519 signature', () async {
    await expectLater(
        check('macos-arm64',
            artifactOverride:
                '$releases/download/v$version/ReadyAgent_${version}_macos_x64.dmg'),
        throwsFormatException);
    await expectLater(check('macos-arm64', signed: ''), throwsFormatException);
  });
}
