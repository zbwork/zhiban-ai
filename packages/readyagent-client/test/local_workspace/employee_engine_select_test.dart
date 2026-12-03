import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/local_workspace/employee_engine_select.dart';
import 'package:readyagent_client/pages/local_workspace/services/local_model_client.dart';
import 'package:readyagent_ui/widgets/ui_select.dart';

void main() {
  testWidgets('选引擎时提示登录或缺少 Key，重新检测通过才提交，忽略旧结果', (tester) async {
    const key = ValueKey('engine');
    final firstCheck = Completer<String?>();
    final ready = <String>[];
    var checks = 0;
    Future<String?> check(String engine) async {
      if (engine == 'codex') return firstCheck.future;
      checks++;
      if (checks == 1) return 'claude auth login';
      if (checks == 2) throw const LocalModelException('缺少 API Key');
      return null;
    }

    await tester.pumpWidget(ProviderScope(
      overrides: [employeeEngineCheckProvider.overrideWithValue(check)],
      child: MaterialApp(
          home: Scaffold(
              body: EmployeeEngineSelect(
        selectKey: key,
        value: 'codex',
        onReady: ready.add,
      ))),
    ));
    expect(find.text('正在检查本地引擎…'), findsOneWidget);
    tester.widget<UiSelect<String>>(find.byKey(key)).onChanged!('claude');
    await tester.pump();
    firstCheck.complete(null);
    await tester.pump();
    expect(ready, isEmpty);
    expect(find.text('claude auth login'), findsOneWidget);
    await tester.tap(find.text('重新检测'));
    await tester.pumpAndSettle();
    expect(ready, isEmpty);
    expect(find.text('缺少 API Key'), findsOneWidget);
    await tester.tap(find.text('重新检测'));
    await tester.pumpAndSettle();
    expect(ready, ['claude']);
    expect(find.text('重新检测'), findsNothing);
  });
}
