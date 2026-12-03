import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:readyagent_core/chat/chat_models.dart';
import 'package:readyagent_client/pages/local_workspace/local_chat_models.dart';
import 'package:readyagent_client/pages/local_workspace/local_workspace_controller.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_workspace_store.dart';
import 'package:readyagent_client/pages/model_service/models/ai_model_config.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/providers/model_service_providers.dart';

class _Providers extends ModelProvidersNotifier {
  @override
  Future<List<AiProviderConfig>> build() async => [];
  void replace(List<AiProviderConfig> providers) =>
      state = AsyncData(providers);
}

AiModelConfig model(String id, {bool enabled = true}) =>
    AiModelConfig(id: id, modelId: id, displayName: id, enabled: enabled);
LlmModelOption option(String provider, String id) => LlmModelOption(
    id: '$provider:$id', label: id, modelId: id, providerId: provider);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('default candidates follow picker order and react to configuration',
      () async {
    final container = ProviderContainer(overrides: [
      modelProvidersProvider.overrideWith(_Providers.new),
    ]);
    addTearDown(container.dispose);
    expect(await container.read(localChatModelsProvider.future), isEmpty);
    (container.read(modelProvidersProvider.notifier) as _Providers).replace([
      AiProviderConfig(
          id: 'off',
          name: 'Disabled',
          enabled: false,
          models: [model('a-model')]),
      AiProviderConfig(
          id: 'other',
          name: 'Other',
          enabled: true,
          models: [model('other-model')]),
      AiProviderConfig(id: 'bee', name: 'BeeBridge', enabled: true, models: [
        model('z-model'),
        model('a-model'),
        model('dall-e-3'),
        model('disabled-model', enabled: false),
      ]),
    ]);
    final options = await container.read(localChatModelsProvider.future);
    expect(
        options.map((m) => m.modelId), ['a-model', 'z-model', 'other-model']);
    expect(options.first.providerId, 'bee');
    (container.read(modelProvidersProvider.notifier) as _Providers).replace([]);
    expect(await container.read(localChatModelsProvider.future), isEmpty);
  });
  test('defaults persist, preserve manual choices, and apply to new employees',
      () async {
    final store = await LocalWorkspaceStore.open(
        factory: databaseFactoryFfi, path: inMemoryDatabasePath, skills: []);
    addTearDown(store.db.close);
    await store.ensureBuiltinEmployee();
    final controller = LocalWorkspaceController(store);
    addTearDown(controller.dispose);
    await controller.refresh();
    final initial = controller.employees.single;
    expect(initial['model_id'], '');
    await controller
        .setDefaultChatModel(option('first-service', 'first-model'));
    var row = (await store.employees()).single;
    expect(row['provider_id'], 'first-service');
    expect(row['model_id'], 'first-model');
    await controller
        .saveEmployee({...row, 'provider_id': 'manual', 'model_id': 'chosen'});
    await controller.setDefaultChatModel(option('new-service', 'new-model'));
    row = (await store.employees()).single;
    expect(row['provider_id'], 'manual');
    expect(row['model_id'], 'chosen');
    await controller.saveEmployee({...initial, 'id': 'custom', 'name': '自建员工'});
    final custom =
        (await store.employees()).firstWhere((r) => r['id'] == 'custom');
    expect(custom['provider_id'], 'new-service');
    expect(custom['model_id'], 'new-model');
    final restarted = LocalWorkspaceController(store);
    addTearDown(restarted.dispose);
    await restarted.refresh();
    expect(
        restarted.employees.firstWhere((r) => r['id'] == row['id'])['model_id'],
        'chosen');
    expect(await store.fillMissingEmployeeModels('late', 'late'), 0);
    await controller.setDefaultChatModel(null);
    await controller.saveEmployee({...initial, 'id': 'empty', 'name': '无配置'});
    expect(
        controller.employees.firstWhere((r) => r['id'] == 'empty')['model_id'],
        '');
  });
}
