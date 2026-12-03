import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/skills/services/repository_example_bundle.dart';
import 'package:readyagent_client/pages/skills/services/skill_example_artifact.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_artifact_preview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('example paths reject absolute and traversal references', () {
    for (final name in [
      '../file.pdf',
      '/file.pdf',
      'https://other/file.pdf',
      '%2e%2e.pdf'
    ]) {
      expect(
          () => RepositoryExampleBundle.resourceUrl(
              'https://example.com/skills/', name),
          throwsFormatException);
    }
  });
  testWidgets(
      'existing preview renders repository bytes and rejects corrupt refresh',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final original = (await tester.runAsync(() =>
        SkillExampleArtifact.load('baoyu-slide-deck', bundle: rootBundle)))!;
    final local = await rootBundle.load(original.pages.first.image);
    final bytes =
        local.buffer.asUint8List(local.offsetInBytes, local.lengthInBytes);
    final digest = sha256.convert(bytes).toString();
    final cache = (await tester
        .runAsync(() => Directory.systemTemp.createTemp('example-bundle-')))!;
    addTearDown(() => cache.delete(recursive: true));
    final dio = Dio();
    var requests = 0;
    var corrupt = false;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      requests++;
      handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: ResponseBody.fromBytes(corrupt ? [0, 1, 2] : bytes, 200)));
    }));
    const url = 'https://example.com/skills/examples/repository-test.webp';
    final bundle =
        RepositoryExampleBundle(dio, {url: digest}, cacheDirectory: cache);
    final artifact = SkillExampleArtifact(
        title: original.title,
        prompt: original.prompt,
        bundle: bundle,
        pages: [(image: url, thumbnail: url)],
        files: {});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SkillArtifactPreview(artifact: artifact))));
    await tester.runAsync(() async {
      await bundle.load(url);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('此页预览加载失败，请下载成品查看'), findsNothing);
    expect(tester.takeException(), isNull);
    final previous = requests;
    await tester.runAsync(() async {
      expect((await bundle.load(url)).lengthInBytes, bytes.length);
    });
    expect(requests, previous);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await File('${cache.path}/$digest').writeAsBytes([7]);
      corrupt = true;
      await expectLater(bundle.load(url), throwsA(anything));
      expect(await File('${cache.path}/$digest').readAsBytes(), [7]);
    });
  });
}
