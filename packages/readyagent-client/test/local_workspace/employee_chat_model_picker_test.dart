import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/local_workspace/employee_chat_model_picker.dart';
import 'package:readyagent_client/pages/local_workspace/services/employee_model_catalog.dart';
import 'package:readyagent_client/pages/local_coding_tools/services/local_coding_model_provider.dart';
import 'package:readyagent_client/pages/local_coding_tools/models/local_coding_models.dart';
import 'package:readyagent_client/pages/model_service/models/ai_model_config.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/services/model_catalog_loader.dart';

void main() {
  testWidgets('首次展示只读取模型，打开菜单才准备引擎', (tester) async {
    final initial = Completer<EmployeeModelCatalog>();
    final prepared = <String>[];
    var reads = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: EmployeeChatModelPicker(
        engine: 'codex', choice: null, enabled: true, onChanged: (_) {},
        prepareOnOpen: (engine) async {
          prepared.add(engine);
        },
        load: (_) async {
          if (++reads == 1) return initial.future;
          return const EmployeeModelCatalog('codex:cli', {'new': '新模型'});
        },
      )),
    ));
    expect(reads, 1);
    expect(prepared, isEmpty);
    await tester.tap(find.text('正在读取模型…'));
    await tester.pumpAndSettle();
    expect(prepared, ['codex']);
    initial.complete(const EmployeeModelCatalog('codex:cli', {'old': '旧模型'}));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, '新模型'), findsOneWidget);
    expect(find.text('旧模型'), findsNothing);
  });

  test('requires the applied revision and a single matching enabled service',
      () {
    const provider = AiProviderConfig(
        id: 'a',
        name: 'A',
        enabled: true,
        baseUrl: 'https://test.invalid/api/',
        models: [
          AiModelConfig(id: '1', modelId: 'model-a', displayName: 'Model A')
        ]);
    const info = {
      'profile_version': 'rev',
      'base_url': 'https://test.invalid/api',
      'model': 'model-a'
    };
    const catalog = ModelCatalog(providers: [], modelsByProviderId: {});
    AiProviderConfig? match(String rev, List<AiProviderConfig> providers) =>
        matchLocalCodingModelProvider(
            LocalCodingVendor.codex, rev, info, catalog, providers);
    expect(match('rev', [provider])?.id, 'a');
    expect(match('older', [provider]), isNull);
    const changed = EmployeeModelCatalog('codex:cli', {'first': '第一项', 'second': '第二项'});
    expect(changed.resolve((source: 'codex:cli', id: 'removed', label: '旧模型')), 'first');
    expect(changed.resolve((source: 'codex:cli', id: 'second', label: '第二项')), 'second');
    expect(
        match('rev', [
          provider,
          AiProviderConfig.fromJson({...provider.toJson(), 'id': 'b'})
        ]),
        isNull);
    expect(match('rev', [provider.copyWith(enabled: false)]), isNull);
  });

  test('BeeBridge exposes enabled versioned Claude models and binds their service', () {
    const provider = AiProviderConfig(id: 'bee', name: 'BeeBridge', enabled: true,
      baseUrl: 'https://example.test/v1', catalogId: 'beebridge', models: [
        AiModelConfig(id: '1', modelId: 'claude-opus-5-5', displayName: 'Opus 5.5'),
        AiModelConfig(id: '2', modelId: 'gpt-other', displayName: ''),
        AiModelConfig(id: '3', modelId: 'claude-haiku-4-5-20251001', displayName: ''),
        AiModelConfig(id: '4', modelId: 'claude-old', displayName: '', enabled: false),
      ]);
    final menu = EmployeeModelCatalog.fromProvider(LocalCodingVendor.claude,
        provider, 'rev1', 'https://example.test');
    expect(menu.models.keys, ['claude-opus-5-5', 'claude-haiku-4-5-20251001']);
    expect(menu.defaultModel, 'claude-opus-5-5');
    expect(menu.claudeService, (providerId: 'bee', baseUrl: 'https://example.test'));
    expect(menu.contains((source: 'claude:cli', id: 'claude-opus-5-5', label: 'Opus')), isFalse);
    final other = EmployeeModelCatalog.fromProvider(LocalCodingVendor.claude,
        provider.copyWith(catalogId: 'custom'), 'rev2', 'https://other.test');
    expect(other.models.containsKey('gpt-other'), isTrue);
  });

  testWidgets(
      'refreshes on open, selects the wire id, and displays a refresh error',
      (tester) async {
    var calls = 0;
    EmployeeModelChoice? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (context, update) => Align(
                    alignment: Alignment.bottomRight,
                    child: EmployeeChatModelPicker(
                        engine: 'codex',
                        choice: selected,
                        enabled: true,
                        load: (_) async {
                          if (++calls > 3) throw StateError('offline');
                          return const EmployeeModelCatalog(
                              'codex:test',
                              {
                                'gateway/model': '测试模型',
                                'gateway/default': '实际默认模型'
                              });
                        },
                        onChanged: (value) =>
                            update(() => selected = value)))))));
    await tester.pumpAndSettle();
    expect(find.text('测试模型'), findsOneWidget);
    await tester.tap(find.text('测试模型'));
    await tester.pumpAndSettle();
    expect(find.text('跟随引擎默认模型'), findsNothing);
    expect(find.text('Codex'), findsNothing);
    expect(
        find.descendant(
            of: find.widgetWithText(MenuItemButton, '测试模型'),
            matching: find.byIcon(Icons.check)),
        findsOneWidget);
    await tester.tap(find.widgetWithText(MenuItemButton, '测试模型'));
    await tester.pumpAndSettle();
    expect(selected?.id, 'gateway/model');
    await tester.tap(find.text('测试模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '实际默认模型'));
    await tester.pumpAndSettle();
    expect(selected?.id, 'gateway/default');
    await tester.tap(find.text('实际默认模型'));
    await tester.pumpAndSettle();
    expect(find.text('读取模型失败，重新打开可重试'), findsOneWidget);
    expect(calls, 4);
  });
}
