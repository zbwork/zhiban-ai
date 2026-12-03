import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const taskEvidenceIds = [
  'install.codex',
  'install.claude',
  'service.bee',
  'apply.codex',
  'apply.claude',
  'open.codex',
  'open.claude'
];
const newUserTasksStorageKey = 'community.new-user-tasks.v1';

class NewUserTasksState {
  const NewUserTasksState(
      {this.evidence = const {},
      this.collapsed = false,
      this.dismissed = false});
  final Map<String, bool> evidence;
  final bool collapsed;
  final bool dismissed;
  bool get installed =>
      evidence['install.codex'] == true && evidence['install.claude'] == true;
  bool get connected => evidence['service.bee'] == true;
  bool get applied =>
      connected &&
      installed &&
      (evidence['apply.codex'] == true || evidence['apply.claude'] == true);
  bool get opened => applied && ['codex', 'claude'].any((vendor) =>
      evidence['apply.$vendor'] == true && evidence['open.$vendor'] == true);
  List<bool> get steps => [installed, connected, applied, opened];
  int get completed => steps.where((v) => v).length;
  int get nextStep => steps.indexWhere((v) => !v);
  NewUserTasksState copyWith(
          {Map<String, bool>? evidence, bool? collapsed, bool? dismissed}) =>
      NewUserTasksState(
          evidence: evidence ?? this.evidence,
          collapsed: collapsed ?? this.collapsed,
          dismissed: dismissed ?? this.dismissed);
}

final newUserTasksProvider =
    AsyncNotifierProvider<NewUserTasksNotifier, NewUserTasksState>(
        NewUserTasksNotifier.new);

class NewUserTasksNotifier extends AsyncNotifier<NewUserTasksState> {
  Future<void> _writes = Future.value();
  @override
  Future<NewUserTasksState> build() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(newUserTasksStorageKey) ?? [];
    final progress = NewUserTasksState(
        evidence: {
          for (final id in taskEvidenceIds)
            if (!id.startsWith('install.') || saved.contains(id))
              id: saved.contains(id),
        },
        collapsed: saved.contains('collapsed'),
        dismissed: saved.contains('dismissed'));
    // Existing three-step users retain their progress and get the final launch step.
    return progress.copyWith(dismissed: progress.dismissed && progress.opened);
  }

  Future<void> record(String id, bool complete) async {
    if (!taskEvidenceIds.contains(id)) return;
    if (state.value == null) await future;
    if (!ref.mounted) return;
    final current = state.value!;
    if (current.dismissed || current.evidence[id] == complete) {
      return;
    }
    if (id.startsWith('open.') && complete &&
        (!current.applied || current.evidence['apply.${id.split('.').last}'] != true)) {
      return;
    }
    await _save(current.copyWith(evidence: {
      ...current.evidence, id: complete,
      if (id.startsWith('apply.') && !complete) 'open.${id.split('.').last}': false,
    }));
  }

  Future<void> collapse(bool value) async {
    final current = state.value;
    if (current != null) await _save(current.copyWith(collapsed: value));
  }

  Future<void> dismiss() async {
    final current = state.value;
    if (current?.completed == 4) {
      await _save(current!.copyWith(dismissed: true));
    }
  }

  Future<void> _save(NewUserTasksState next) async {
    state = AsyncData(next);
    // Serialize writes so rapid install/auth updates cannot restore older counts.
    _writes = _writes.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final ok = await prefs.setStringList(newUserTasksStorageKey, [
        for (final entry in next.evidence.entries)
          if (entry.value) entry.key,
        if (next.collapsed) 'collapsed',
        if (next.dismissed) 'dismissed',
      ]);
      if (!ok) throw StateError('Task progress was not saved');
      persistenceFailed = false;
    }).catchError((Object _) {
      // Leave current-session evidence usable; do not block business actions.
      if (ref.mounted) {
        persistenceFailed = true;
        state = AsyncData(state.value!.copyWith());
      }
    });
    await _writes;
  }

  bool persistenceFailed = false;
}

/// A replay request is transient and never resets task evidence or configuration.
final usageGuideRequestsProvider = NotifierProvider<UsageGuideRequests, int>(UsageGuideRequests.new);
class UsageGuideRequests extends Notifier<int> {
  @override
  int build() => 0;
  void start() => state++;
}
