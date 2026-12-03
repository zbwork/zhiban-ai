import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:readyagent_client/pages/chat/widgets/prompt_input/prompt_input.dart';

void main() {
  testWidgets(
      'skill panel preserves internal taps and dismisses outside without stealing focus',
      (tester) async {
    final controller = TextEditingController(text: '保留草稿');
    final focus = FocusNode(), otherFocus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    addTearDown(otherFocus.dispose);
    var open = false, outsideClicks = 0;
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
            home: Scaffold(
      body: StatefulBuilder(
          builder: (context, setState) => Column(children: [
                TextField(
                    key: const ValueKey('outside-input'),
                    focusNode: otherFocus),
                TextButton(
                    onPressed: () => outsideClicks++,
                    child: const Text('外部按钮')),
                const Spacer(),
                PromptInput(
                  controller: controller,
                  focusNode: focus,
                  onPickAttachment: (_) {},
                  onPickFromDrive: () {},
                  onSend: (_) {},
                  onStop: () {},
                  isSending: false,
                  taskComposer: true,
                  taskSkillsPanel: open
                      ? Column(children: [
                          const TextField(key: ValueKey('skill-search')),
                          TextButton(
                              onPressed: () => setState(() => open = false),
                              child: const Text('选择技能')),
                        ])
                      : null,
                  onDismissTaskSkills: () => setState(() => open = false),
                  runtimeControls: TextButton(
                      onPressed: () => setState(() => open = !open),
                      child: const Text('技能')),
                ),
              ])),
    ))));
    final panel = find.byKey(const ValueKey('local-task-skill-popover'));
    Future<void> toggle() async {
      await tester.tap(find.text('技能'));
      await tester.pumpAndSettle();
    }

    await toggle();
    expect(panel, findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('skill-search')), 'ppt');
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    final editor = find
        .descendant(
            of: find.byType(PromptInput), matching: find.byType(TextField))
        .first;
    await tester.tap(editor);
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    await toggle();
    expect(panel, findsNothing);
    await toggle();
    await tester.tap(find.byKey(const ValueKey('outside-input')));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(otherFocus.hasFocus, isTrue);
    expect(controller.text, '保留草稿');
    await toggle();
    await tester.tap(find.text('外部按钮'));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(outsideClicks, 1);
    await toggle();
    await tester.tap(find.text('选择技能'));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(focus.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });
}
