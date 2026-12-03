import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_ui/themes/app_theme.dart';
import 'package:readyagent_ui/themes/night_style.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
}

void main() {
  test('night materials keep text readable across every gradient stop', () {
    final scheme = AppTheme.dark().colorScheme;
    for (final selected in [false, true]) {
      for (final color in NightStyle.panel(scheme, selected: selected).colors) {
        expect(contrast(scheme.onSurface, color), greaterThan(7));
        expect(contrast(scheme.onSurfaceVariant, color), greaterThan(4.5));
      }
    }
    for (final color in NightStyle.actionGradient.colors) {
      expect(contrast(Colors.white, color), greaterThanOrEqualTo(4.5));
    }
    const original = BoxDecoration(color: Colors.white);
    expect(
        identical(
            NightStyle.glass(AppTheme.light().colorScheme, original), original),
        isTrue);
    expect(AppTheme.light().filledButtonTheme.style!.backgroundBuilder, isNull);
  });

  testWidgets(
      'night backdrop preserves layout, taps and draft; disabled button stays disabled',
      (tester) async {
    final controller = TextEditingController(text: '保留草稿');
    addTearDown(controller.dispose);
    var taps = 0;
    Widget page(ThemeData theme) => MaterialApp(
        theme: theme,
        home: Scaffold(
          body: NightBackdrop(
              dayColor: Colors.white,
              child: Column(children: [
                TextField(controller: controller),
                FilledButton(
                    key: const Key('send'),
                    onPressed: () => taps++,
                    child: const Text('发送')),
                const FilledButton(onPressed: null, child: Text('不可用')),
              ])),
        ));
    await tester.pumpWidget(page(AppTheme.light()));
    final fieldRect = tester.getRect(find.byType(TextField));
    final buttonRect = tester.getRect(find.byKey(const Key('send')));
    await tester.pumpWidget(page(AppTheme.dark()));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(TextField)), fieldRect);
    expect(tester.getRect(find.byKey(const Key('send'))), buttonRect);
    await tester.tap(find.text('发送'));
    await tester.tap(find.text('不可用'));
    expect(taps, 1);
    expect(controller.text, '保留草稿');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
