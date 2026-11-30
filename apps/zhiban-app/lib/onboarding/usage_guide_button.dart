import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'new_user_tasks_state.dart';

class UsageGuideButton extends ConsumerWidget {
  const UsageGuideButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.only(right: 16),
    child: TextButton.icon(
      key: const ValueKey('usage-guide-button'),
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.primary,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
      onPressed: ref.watch(newUserTasksProvider).hasValue
          ? () => ref.read(usageGuideRequestsProvider.notifier).start() : null,
      icon: const Icon(CupertinoIcons.question_circle, size: 16),
      label: const Text('使用引导'),
    ),
  );
}
