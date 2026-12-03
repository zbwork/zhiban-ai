import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../local_coding_tools/models/local_coding_models.dart';
import '../../local_coding_tools/providers/local_coding_tools_provider.dart';
import '../../local_coding_tools/services/local_coding_bridge_client.dart';
import '../../local_coding_tools/services/local_coding_tools_service.dart';
import 'local_model_client.dart';

final employeeInstallationProbeProvider =
    Provider<Future<bool> Function(LocalCodingVendor)>(
  (_) => (vendor) async {
    final session = await ProcessLocalCodingBridgeSessionFactory().open();
    try {
      for (final target in [vendor.desktopTarget, vendor.cliTarget]) {
        final tool = await session.detect(target);
        if (tool.resultUnreadable) {
          throw const LocalModelException('无法读取工具安装状态');
        }
        if (tool.installedVersion.isEmpty ||
            tool.uiState == LocalCodingToolUiState.notInstalled ||
            tool.uiState == LocalCodingToolUiState.repairable) {
          return false;
        }
      }
      return true;
    } finally {
      await session.close();
    }
  },
);

final employeeRepairLoadingProvider =
    Provider<VoidCallback Function(LocalCodingVendor)>(
  (_) => (vendor) => BotToast.showCustomLoading(
        clickClose: false,
        allowClick: false,
        toastBuilder: (_) => Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const CupertinoActivityIndicator(),
              const SizedBox(width: 12),
              Text('正在恢复 ${vendor.displayName}，完成后自动继续…'),
            ]),
          ),
        ),
      ),
);

/// Model discovery, engine selection and foreground/scheduled turns can overlap.
/// Only the first caller starts the repair and owns its progress overlay.
final ensureEmployeeToolsProvider =
    Provider<Future<void> Function(String)>((ref) {
  final pending = <LocalCodingVendor, Future<void>>{};
  Future<void> ensure(LocalCodingVendor vendor) async {
    final installationProbe = ref.read(employeeInstallationProbeProvider);
    final cliProbe = ref.read(employeeEngineProbeProvider);
    VoidCallback? close;
    try {
      final ready =
          await Future.wait([installationProbe(vendor), cliProbe(vendor)]);
      if (ready.every((v) => v)) return;
      close = ref.read(employeeRepairLoadingProvider)(vendor);
      await ref.read(localCodingToolsProvider.future);
      final installer = ref.read(localCodingToolsProvider.notifier);
      final targets = await installer.inspectInstallTargets(vendor,
          cliNeedsRepair: !ready.last);
      if (targets.isNotEmpty) {
        final initial =
            targets.length == 1 ? targets.single : vendor.desktopTarget;
        final requirements = await installer.requirements(initial);
        if (requirements == null ||
            !requirements.satisfied ||
            requirements.issues.isNotEmpty) {
          throw LocalModelException(
              '${vendor.displayName} 自动安装条件未满足，请在本地开发工具查看详情。');
        }
        final error = await installer.installTargets(targets);
        if (error != null) throw error;
      }
      final verified =
          await Future.wait([installationProbe(vendor), cliProbe(vendor)]);
      if (!verified.every((v) => v)) {
        throw LocalModelException('${vendor.displayName} 未就绪，请在本地开发工具查看安装状态。');
      }
    } on LocalCodingToolsException catch (error) {
      throw LocalModelException(error.userMessage);
    } on LocalCodingBridgeException catch (error) {
      throw LocalModelException(error.userMessage);
    } finally {
      close?.call();
    }
  }

  return (engine) {
    final vendor = LocalCodingVendor.values.byName(engine);
    return pending.putIfAbsent(
        vendor,
        () => ensure(vendor).whenComplete(() {
              pending.remove(vendor);
            }));
  };
});
