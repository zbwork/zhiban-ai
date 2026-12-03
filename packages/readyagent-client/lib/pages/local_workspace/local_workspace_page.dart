import 'package:shared_preferences/shared_preferences.dart';
import '../model_service/services/model_service_usage.dart';
import '../skills/services/skill_example_artifact.dart';
import '../chat/widgets/prompt_input/selected_skill_tag.dart';
import 'package:readyagent_client/pages/skills/widgets/skill_gallery_theme.dart';
import 'services/builtin_employee.dart';
import 'services/local_skill_draft.dart';
import 'local_task_skill_panel.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:readyagent_core/im/im_client.dart';
import '../chat/widgets/prompt_input/rich_prompt_controller.dart';
import '../chat/widgets/file_preview/attachment_preview_host.dart';
import '../chat/utils/open_chat_attachment.dart';
import 'services/local_attachment.dart';
import 'services/local_download_cards.dart';
import 'package:path_provider/path_provider.dart';
import '../chat/widgets/create_agent_dialog.dart';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:readyagent_core/chat/chat_models.dart';
import 'package:readyagent_ui/readyagent_ui.dart';

import '../../config/color_config.dart';
import '../../routes/route_paths.dart';
import '../../window/window_controller.dart';
import '../chat/widgets/chat_empty_state.dart';
import '../chat/widgets/chat_detail_header.dart';
import '../chat/widgets/chat_history_panel.dart';
import '../chat/providers/chat_providers.dart'
    show chatHistoryPanelOpenProvider;
import '../settings/settings_page.dart';
import '../task/models/task_models.dart';
import '../task/providers/task_provider.dart';
import 'services/community_runtime.dart';
import '../drive/widgets/drive_content_view.dart';
import '../contacts/contacts_panes.dart' as contacts;
import '../chat/widgets/chat_session_view.dart';
import '../chat/widgets/desktop_drop.dart';
import '../chat/widgets/sidebar/components/conversation_list_panel.dart';
import '../digital_employee/services/digital_employee_service.dart';
import '../digital_employee/widgets/digital_employee_search_field.dart';
import '../skills/widgets/skill_example_sheet.dart';
import 'services/community_skill_export.dart';
import 'services/desktop_skill_handoff.dart';
import 'package:url_launcher/url_launcher.dart';
import '../digital_employee/widgets/digital_employee_gallery.dart';
import '../skills/models/skill_models.dart';
import '../skills/widgets/skills_content.dart';
import '../skills/widgets/skills_filters_bar.dart';
import '../skills/widgets/skills_tab_switcher.dart';
import '../skills/models/skill_source.dart';
import '../skills/providers/skills_providers.dart';
import '../../widgets/page_header.dart';
import 'local_chat_model_control.dart';
import 'employee_chat_model_picker.dart';
import 'services/employee_model_catalog.dart';
import 'services/employee_cli.dart';
import 'employee_engine_select.dart';
import 'custom_employee_card.dart';
import 'local_workspace_controller.dart';
import 'services/local_model_client.dart';
import 'services/local_workspace_store.dart';

typedef LocalTaskPageBuilder = Widget Function(
  List<AgentItem> agents,
  Future<void> Function(CronRunEntry entry) openRun,
  Stream<void> changes,
);

final localAttachmentPickerProvider = Provider<Future<List<String>> Function()>(
  (ref) => () async {
    final files = await openFiles();
    return files.map((f) => f.path).toList();
  },
);

/// Local data adapter for the existing desktop presentation components.
/// The host App supplies its original MainLayout; this widget owns no navigation.
class LocalWorkspacePage extends ConsumerStatefulWidget {
  const LocalWorkspacePage({
    super.key,
    required this.section,
    this.child,
    this.localTaskBuilder,
  });
  final String section;
  final Widget? child;
  final LocalTaskPageBuilder? localTaskBuilder;
  @override
  ConsumerState<LocalWorkspacePage> createState() => _LocalWorkspacePageState();
}

class _LocalWorkspacePageState extends ConsumerState<LocalWorkspacePage> {
  String? _selected;
  SharedPreferences? _modelPreferences;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) setState(() => _modelPreferences = prefs);
    });
  }

  String _choiceKey(LocalRow employee) {
    final (id, engine) = _modelKey(employee);
    return 'community.chat.model.$id.$engine';
  }

  EmployeeModelChoice? _modelChoice(LocalRow employee) {
    final values = _modelPreferences?.getStringList(_choiceKey(employee));
    if (values == null || values.length != 3) return null;
    return (source: values[0], id: values[1], label: values[2]);
  }

  Future<void> _selectModel(LocalRow employee, EmployeeModelChoice? choice) async {
    final prefs = _modelPreferences;
    if (prefs == null) return;
    final key = _choiceKey(employee);
    final saved = choice == null ? await prefs.remove(key)
        : await prefs.setStringList(key, [choice.source, choice.id, choice.label]);
    if (mounted) setState(() {});
    if (!saved) BotToast.showText(text: '模型选择保存失败，请重试');
  }

  (String, String) _modelKey(LocalRow e) =>
      (e['id'] as String, EmployeeCli.from(_metadata(e)['local_engine']));
  LocalWorkspaceController? _controller;
  late final CommunityApproval _taskApproval = _approveTask;
  Future<bool> _approveTask(Map<String, dynamic> approval) async {
    if (!mounted) return false;
    final intent = approval['intent'] as Map;
    return await showUiConfirmDialog(
          context,
          title: '允许本机操作？',
          description:
              '工具：${intent['tool']}\n操作：${intent['operation']}\n${jsonEncode(intent['args'])}',
          confirmLabel: '允许本次',
          danger: [
            'shell',
            'delete',
            'overwrite',
          ].contains(intent['operation']),
        ) ==
        true;
  }

  final _messageLoads =
      <String, ({int revision, Future<List<LocalRow>> future})>{};
  final _downloadCards = LocalDownloadCards();
  final _messageViews = <String, List<ChatMessage>>{};
  Future<List<LocalRow>> _messages(LocalWorkspaceController c, String id) {
    final load = _messageLoads[id];
    if (load != null && load.revision == c.dataRevision) return load.future;
    final future = c.store.messages(id).then(
        (rows) => Future.wait(rows.map(_downloadCards.project)));
    _messageLoads[id] = (revision: c.dataRevision, future: future);
    return future;
  }

  final _composers = <String, RichPromptController>{};
  final _draftSkills = <String, String>{};
  final _openSkillPanels = <String>{};
  final _preparingSkills = <String, String>{};
  final _attachments = <String, LocalAttachment>{};
  final _reading = <String>{};
  RichPromptController _composer(String id) =>
      _composers.putIfAbsent(id, RichPromptController.new);

  Future<void> _pickLocalFiles(
    String id,
    ChatAttachmentPickKind kind, {
    List<String>? droppedPaths,
  }) async {
    if (_reading.contains(id)) return;
    _pruneAttachments();
    await _action(() async {
      final files =
          droppedPaths ?? await ref.read(localAttachmentPickerProvider)();
      if (!mounted || files.isEmpty || _reading.contains(id)) return;
      final composer = _composer(id);
      if (composer.attachments.length + files.length > 5) {
        throw StateError('每次最多添加 5 个附件');
      }
      setState(() => _reading.add(id));
      try {
        final parsed = <LocalAttachment>[];
        for (final file in files) {
          parsed.add(await LocalAttachmentService().read(file));
        }
        if (!mounted ||
            !identical(_composers[id], composer) ||
            !(ref
                    .read(localWorkspaceProvider)
                    .value
                    ?.employees
                    .any((e) => e['id'] == id) ??
                false)) {
          return;
        }
        final total = [
          ...parsed,
          for (final item in composer.attachments)
            if (_attachments[item.id] != null) _attachments[item.id]!,
        ].fold<int>(0, (n, f) => n + f.text.length);
        if (total > 120000) throw StateError('附件总文字超过 120,000 字符，请分次发送');
        for (final file in parsed) {
          final key = LocalWorkspaceStore.uuid.v4();
          _attachments[key] = file;
          composer.insertAttachment(
            RichPromptAttachment(
              id: key,
              fileName: file.name,
              fileType: ChatFileType.file,
              localPath: file.path,
              status: RichAttachmentStatus.ready,
              progress: 100,
              block: ImMessageBlock(
                kind: ImMessageBlockKind.file,
                url: Uri.file(file.path).toString(),
                name: file.name,
                size: file.size,
              ),
            ),
          );
        }
      } finally {
        _reading.remove(id);
        if (mounted) setState(() {});
      }
    });
  }

  void _pruneAttachments() {
    final used =
        _composers.values.expand((c) => c.attachments).map((a) => a.id).toSet();
    _attachments.removeWhere((key, _) => !used.contains(key));
  }

  bool _sendLocal(LocalWorkspaceController c, LocalRow e) {
    _pruneAttachments();
    final id = e['id'] as String;
    final composer = _composer(id);
    if (_modelPreferences == null ||
        c.busy(id) ||
        _reading.contains(id) ||
        _preparingSkills.containsKey(id)) {
      return false;
    }
    final selected = composer.attachments
        .map((a) => _attachments[a.id])
        .whereType<LocalAttachment>()
        .toList();
    final keys = composer.attachments.map((a) => a.id).toList();
    final text = composer.textWithoutAttachmentTokens;
    final sentDraft = composer.snapshotDraft();
    final selectedSkill = _draftSkills[id];
    _action(
      () => c.send(
        e,
        text,
        modelChoice: _modelChoice(e),
        selectedSkillIds: [if (selectedSkill != null) selectedSkill],
        attachments: selected,
        approve: (approval) async {
          if (!mounted || !c.busy(id)) return false;
          final intent = approval['intent'] as Map;
          return await showUiConfirmDialog(
                context,
                title: '允许本机操作？',
                description:
                    '工具：${intent['tool']}\n操作：${intent['operation']}\n${jsonEncode(intent['args'])}',
                confirmLabel: '允许本次',
                danger: [
                  'shell',
                  'delete',
                  'overwrite',
                ].contains(intent['operation']),
              ) ==
              true;
        },
        onAccepted: () {
          if (!mounted) return;
          if (composer.clearIfUnchanged(sentDraft)) {
            for (final key in keys) {
              _attachments.remove(key);
            }
          }
          if (_draftSkills[id] == selectedSkill) {
            _draftSkills.remove(id);
          }
          _openSkillPanels.remove(id);
          setState(() {});
        },
      ),
    );
    // The original composer clears only after durable local acceptance.
    return false;
  }

  final _search = TextEditingController();
  String _keyword = '';
  bool _mine = false;
  int? _skillCategory;
  SortOption _sort = SortOption.defaultSort;
  final _skillsScroll = ScrollController();
  String? _highlight;
  int _highlightToken = 0;

  @override
  void dispose() {
    if (identical(_controller?.taskApproval, _taskApproval)) {
      _controller?.taskApproval = null;
    }
    WindowController.instance.setOverlayWidth(0);
    _search.dispose();
    _skillsScroll.dispose();
    for (final composer in _composers.values) {
      composer.dispose();
    }
    super.dispose();
  }

  Future<void> _action(Future<void> Function() fn) async {
    try {
      await fn();
    } catch (e) {
      BotToast.showText(
        text: e is LocalModelException
            ? e.message
            : e is ModelServiceBusy ? e.message
            : e is StateError
                ? e.message.toString()
                : '操作失败，请检查本地存储或系统凭据库权限后重试',
      );
    }
  }

  @override
  void didUpdateWidget(covariant LocalWorkspacePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.section != widget.section) {
      WindowController.instance.setOverlayWidth(0);
      _search.clear();
      _keyword = '';
      _mine = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(chatHistoryPanelOpenProvider, (previous, next) {
      if (widget.section == RoutePaths.chat) {
        WindowController.instance.setOverlayWidth(next ? 280 : 0);
      }
    });
    final workspace = ref.watch(localWorkspaceProvider);
    final ready = workspace.value;
    if (ready != null) {
      _controller = ready;
      ready.taskApproval = _taskApproval;
    }
    if (widget.child != null) return widget.child!;
    if ([RoutePaths.drive, RoutePaths.contacts].contains(widget.section)) {
      final title = widget.section == RoutePaths.task
          ? '自动任务'
          : widget.section == RoutePaths.drive
              ? '云盘'
              : '通讯录';
      return ColoredBox(
        color: Theme.of(context).brightness == Brightness.dark
            ? Theme.of(context).colorScheme.surface
            : ColorConfig.pageBackground,
        child: Column(
          children: [
            _header(title, '$title需要登录后使用'),
            Expanded(
              child: widget.section == RoutePaths.drive
                  ? const DriveContentView(
                      showUnavailableState: true,
                      unavailableMessage: '云盘需要登录后使用',
                    )
                  : const contacts.EmptyState(text: '通讯录需要登录后使用'),
            ),
          ],
        ),
      );
    }
    if (widget.section == RoutePaths.settings) return _settings();
    return NightBackdrop(
      dayColor: ColorConfig.pageBackground,
      child: workspace.when(
        loading: () => const Center(child: CupertinoActivityIndicator()),
        error: (error, stack) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('本地工作区打开失败，请检查磁盘和应用目录权限'),
              TextButton(
                onPressed: () => ref.invalidate(localWorkspaceProvider),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
        data: (c) => ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            if (widget.section == RoutePaths.task) {
              final builder = widget.localTaskBuilder;
              if (builder == null) {
                return const Center(child: Text('当前入口未配置任务页面'));
              }
              return ProviderScope(
                overrides: [taskServiceProvider.overrideWithValue(c.tasks)],
                child: builder([for (final e in c.employees) _agent(c, e)], (
                  entry,
                ) async {
                  if (!c.employees.any(
                    (e) => e['id'] == entry.conversationUuid,
                  )) {
                    BotToast.showText(text: '数字员工已删除，执行记录仍保留');
                    return;
                  }
                  setState(() => _selected = entry.conversationUuid);
                  context.go(RoutePaths.chat);
                }, c.tasks.changes),
              );
            }
            if (widget.section == RoutePaths.digitalEmployee) {
              return _employees(c);
            }
            if (widget.section == RoutePaths.inspire) return _skills(c);
            return _chat(c);
          },
        ),
      ),
    );
  }

  Widget _header(String title, String subtitle, {Widget? trailing}) =>
      PageHeader(title: title, subtitle: subtitle, trailing: trailing);

  Widget _settings() => const SettingsPage(localWorkspace: true);

  AgentItem _agent(LocalWorkspaceController c, LocalRow e) => AgentItem(
        agentId: e['id'] as String,
        name: e['name'] as String,
        description:
            _metadata(e)['description'] as String? ?? e['prompt'] as String,
        avatarUrl: _metadata(e)['avatar_url'] as String? ?? '',
        executionLocus: 'local',
        localEngine: EmployeeCli.from(_metadata(e)['local_engine']),
        visibility: 'personal',
        modelPrimary: e['model_id'] as String,
        welcomeMsg: _metadata(e)['welcome_msg'] as String? ?? '',
        tags: (_metadata(e)['tags'] as List? ?? []).cast<String>(),
        skills: const [],
        status: 'active',
        isDefault: e['id'] == BuiltinEmployee.id,
        canManageSkills: false,
        syncStatus: 'synced',
        lastSyncedAt: null,
      );

  Widget _employees(LocalWorkspaceController c) {
    final employees = c.availableEmployees.where(
      (e) =>
          _metadata(e)['source_template_uuid'] == null &&
          [
            e['name'],
            e['prompt'],
          ].join(' ').toLowerCase().contains(_keyword.toLowerCase()),
    );
    LocalRow row(AgentItem agent) =>
        c.employees.firstWhere((e) => e['id'] == agent.agentId);
    return Column(
      children: [
        _header('数字员工', '有问题就问小知，也可以创建自己的数字员工。'),
        Expanded(
          child: SizedBox(
            width: double.infinity,
            child: OpenClawDigitalEmployeeGallery(
              desktopFilterTabs: const [
                UiSegmentedTab(value: DigitalEmployeeCatalogFilter.all, label: '全部'),
                UiSegmentedTab(value: DigitalEmployeeCatalogFilter.platform, label: '平台'),
                UiSegmentedTab(value: DigitalEmployeeCatalogFilter.personal, label: '我的'),
              ],
              showCreateCard: false,
              localPlatformCard: CustomEmployeeCard.matches(_keyword)
                  ? const CustomEmployeeCard()
                  : null,
              localCatalog: DigitalEmployeeCatalog(
                personal: [
                  for (final e in employees)
                    if (e['id'] != BuiltinEmployee.id)
                      DigitalEmployeeCatalogItem.personal(_agent(c, e)),
                ],
                enterprise: const [],
                platform: [
                  for (final e in employees)
                    if (e['id'] == BuiltinEmployee.id)
                      DigitalEmployeeCatalogItem(
                        agent: _agent(c, e),
                        source: DigitalEmployeeCatalogSource.platform,
                      ),
                ],
              ),
              requestCreateAgentDraft: (_) async => null,
              requestEditAgentDraft: (_, agent) async => null,
              showToast: (message) => BotToast.showText(text: message),
              onOpenConversation: (_, agent) async {},
              builtinEngineControl: ListenableBuilder(
                listenable: c,
                builder: (context, _) {
                  final employee = c.employees
                      .where((row) => row['id'] == BuiltinEmployee.id)
                      .firstOrNull;
                  if (employee == null) return const SizedBox.shrink();
                  final meta = _metadata(employee);
                  return EmployeeEngineSelect(
                    selectKey: const ValueKey('builtin-engine-select'),
                    value: EmployeeCli.from(meta['local_engine']),
                    enabled: !c.busy(BuiltinEmployee.id),
                    onReady: (value) {
                      if (value == EmployeeCli.from(meta['local_engine']) || c.busy(BuiltinEmployee.id)) return;
                      _action(() => c.saveEmployee({
                        ...employee,
                        'metadata': jsonEncode({...meta, 'local_engine': value}),
                      }));
                    },
                  );
                },
              ),
              onLocalCreate: () => _edit(c),
              onLocalEdit: (agent) => _edit(c, row(agent)),
              onLocalDelete: (agent) => _delete(c, row(agent)),
              onLocalOpen: (agent) async {
                try {
                  final id = agent.agentId;
                  if (!mounted) return;
                  _selected = id;
                  context.go(RoutePaths.chat);
                } catch (error) {
                  if (mounted) {
                    BotToast.showText(
                      text: error is StateError
                          ? error.message.toString()
                          : '员工准备失败，请稍后重试',
                    );
                  }
                }
              },
              filterTrailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 340,
                    child: DigitalEmployeeSearchField(
                      controller: _search,
                      onLocalChanged: (value) =>
                          setState(() => _keyword = value.trim()),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 40,
                    child: FilledButton.icon(
                      onPressed: () => _edit(c),
                      icon: const Icon(CupertinoIcons.add, size: 18),
                      label: const Text('新建数字员工'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF1D63F2),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Skill _skill(LocalRow s, Set<String> bound) => Skill(
        uuid: s['id'] as String,
        slug: s['id'] as String,
        displayName: s['name'] as String,
        description: s['description'] as String,
        source: s['source'] as String? ?? 'builtin',
        iconUrl: s['icon_url'] as String? ?? '',
        author: s['author'] as String? ?? '',
        upstreamUrl: s['upstream_url'] as String? ?? '',
        tags: (s['tags'] as List? ?? []).whereType<String>().toList(),
        scenarios: (s['scenarios'] as List? ?? []).whereType<String>().toList(),
        status: 'active',
        categoryId: (s['category_id'] as int? ?? 1) == 0
            ? null
            : s['category_id'] as int? ?? 1,
        version: s['version'] as String?,
        installStatus: bound.contains(s['id']) ? 'installed' : '',
        isInstalled: bound.contains(s['id']),
        downloadCount: s['download_count'] as int? ?? 0,
        versionCount: 1,
        usageExample: s['usage_example'] as String? ?? '将需要处理的内容粘贴到聊天中',
      );

  Widget _skills(LocalWorkspaceController c) {
    if (!c.catalogAttempted) {
      c.catalogAttempted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(c.syncSkillCatalog());
      });
    }
    final bound = {
      for (final skill in c.skills)
        if (skill['executable'] != 0) skill['id'] as String,
    };
    final skills = c.skills
        .where(
          (s) => c.marketSkillIds.contains(s['id']),
        )
        .where((s) => !_mine || s['executable'] != 0)
        .where(
          (s) =>
              _skillCategory == null ||
              (s['category_id'] ?? 1) == _skillCategory,
        )
        .where(
          (s) => "${s['id']} ${s['name']} ${s['description']} ${s['tags']} ${s['scenarios']}"
              .toLowerCase()
              .contains(_keyword.toLowerCase()),
        )
        .toList();
    skills.sort((a, b) {
      return (a['sort_order'] as int? ?? 0).compareTo(
        b['sort_order'] as int? ?? 0,
      );
    });
    final tabs = SkillsTabSwitcher(
      tab: _mine ? SkillsTab.mine : SkillsTab.market,
      compact: false,
      onChanged: (tab) => setState(() => _mine = tab == SkillsTab.mine),
    );
    final galleryTheme = skillGalleryTheme(Theme.of(context));
    return Theme(data: galleryTheme, child: NightBackdrop(dayColor: galleryTheme.colorScheme.surfaceContainerLowest, child: DefaultTextStyle.merge(style: skillGalleryTextStyle, child: Column(
      children: [
        SkillsFiltersBar(
          mobile: false,
          galleryStyle: true,
          subtitle: c.catalogError ??
              (c.catalogFromServer ? '按场景选择技能，在对话中直接使用。' : '正在获取技能目录。'),
          searchBar: UiSearchField(
            controller: _search,
            hintText: '搜索技能',
            height: 34,
            fillColor: galleryTheme.colorScheme.surface,
            onChanged: (v) => setState(() => _keyword = v.trim()),
            onClear: () => setState(() {
              _search.clear();
              _keyword = '';
            }),
          ),
          sortOptions: const [SortOption.defaultSort],
          sortLabelBuilder: (_) => '默认排序',
          source: SkillSource.all,
          sort: _sort,
          categories: c.skillCategories,
          selectedCategoryId: _skillCategory,
          tabSwitcher: tabs,
          onSourceChanged: (_) {},
          onSortChanged: (v) => setState(() => _sort = v),
          onCategoryChanged: (v) => setState(() => _skillCategory = v),
        ),
        Expanded(
          child: SkillsContent(
            addLabel: (_) => '使用',
            onSkillUseInCodex: Platform.isMacOS || Platform.isWindows
                ? (s) => _useSkillInDesktop(c.skills.firstWhere((row) => row['id'] == s.uuid))
                : null,
            onSkillUseInClaudeCode: Platform.isMacOS || Platform.isWindows
                ? (s) => _useSkillInDesktop(c.skills.firstWhere((row) => row['id'] == s.uuid), target: SkillHandoffTarget.claudeCode)
                : null,
            onSkillDownload: (s) => _downloadSkill(c.skills.firstWhere((row) => row['id'] == s.uuid)),
            onSkillSource: (s) => _openSkillSource(s),
            onSkillExample: (s) => _skillDetail(c.skills.firstWhere((row) => row['id'] == s.uuid)),
            state: SkillsListState(
              categories: c.skillCategories,
              skills: [for (final s in skills) _skill(s, bound)],
              hasReachedMax: true,
              isLoading: c.catalogRefreshing,
              isRefreshing: c.catalogRefreshing,
              error: c.catalogError,
            ),
            scrollController: _skillsScroll,
            onSkillTap: (s) =>
                _skillDetail(c.skills.firstWhere((row) => row['id'] == s.slug)),
            onSkillAdd: (s) => _installSkill(
              c,
              c.skills.firstWhere((row) => row['id'] == s.slug),
            ),
            onLoadMore: () {},
          ),
        ),
      ],
    ))));
  }

  bool _desktopHandoffBusy = false;
  Future<void> _useSkillInDesktop(LocalRow skill, {SkillHandoffTarget target = SkillHandoffTarget.codex}) async {
    if (_desktopHandoffBusy) return;
    _desktopHandoffBusy = true;
    try {
      // Match the prompt shown by the existing example preview, byte for byte.
      final artifact = await SkillExampleArtifact.load(
          (skill['code'] ?? skill['id']).toString());
      final prompt = artifact?.prompt ?? skill['usage_example'] as String? ?? '';
      await DesktopSkillHandoff(target: target).open(Map<String, dynamic>.from(skill), prompt);
      BotToast.showText(text: '已打开 ${target.label} 草稿，请在客户端中确认后发送');
    } catch (e) {
      BotToast.showText(text: e is StateError ? e.message.toString() : '准备 ${target.label} 草稿失败，请重试');
    } finally {
      _desktopHandoffBusy = false;
    }
  }

  Future<void> _downloadSkill(LocalRow skill) async {
    try {
      final code = skill['code'] as String;
      final location = await getSaveLocation(
        suggestedName: '$code.zip',
        acceptedTypeGroups: const [XTypeGroup(label: '技能 ZIP 包', extensions: ['zip'])],
      );
      if (location == null) return;
      final bytes = await exportCommunitySkill(Map<String, dynamic>.from(skill));
      await XFile.fromData(bytes, name: '$code.zip', mimeType: 'application/zip').saveTo(location.path);
      BotToast.showText(text: '技能包已保存：${location.path}');
    } catch (e) {
      BotToast.showText(text: e is StateError ? e.message.toString() : '技能下载失败，请重试');
    }
  }

  Future<void> _openSkillSource(Skill skill) async {
    try {
      final uri = Uri.tryParse(skill.upstreamUrl);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
        throw StateError('技能来源地址无效');
      }
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError('无法打开来源仓库');
      }
    } catch (e) {
      BotToast.showText(text: e is StateError ? e.message.toString() : '打开来源失败，请重试');
    }
  }

  Future<void> _skillDetail(LocalRow s) async {
    final c = ref.read(localWorkspaceProvider).value;
    if (c == null) return;
    final employee = c.availableEmployees.where((e) => e['id'] == _selected).firstOrNull ??
        c.availableEmployees.where((e) => e['id'] == BuiltinEmployee.id).firstOrNull;
    if (employee == null) return;
    final id = employee['id'] as String;
    SkillExampleArtifact? artifact;
    try {
      artifact = await SkillExampleArtifact.load((s['code'] ?? s['id']).toString());
    } catch (_) {
      BotToast.showText(text: '成品预览加载失败，可先查看提示词');
    }
    if (!mounted) return;
    final exampleSkill = artifact == null ? s : <String, dynamic>{...s, 'usage_example': artifact.prompt};
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (sheetContext) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(
          width: artifact == null ? 720 : 1240,
          height: (MediaQuery.sizeOf(sheetContext).height * .88).clamp(0.0, 900.0),
          child: SkillExampleSheet(
            skill: _skill(exampleSkill, {}),
            artifact: artifact,
            hasDraft: _composer(id).textWithoutAttachmentTokens.trim().isNotEmpty,
            onClose: () => Navigator.of(sheetContext).pop(),
            onFill: (replace) async {
              if (c.busy(id)) throw StateError('请等待当前回复结束后再填入示例');
              final filled = await _useSkill(c, id, exampleSkill, replace ? SkillExampleAction.replace : SkillExampleAction.insert);
              if (!filled) return;
              if (!mounted || !sheetContext.mounted) return;
              Navigator.of(sheetContext).pop();
              setState(() => _selected = id);
              if (widget.section != RoutePaths.chat) context.go(RoutePaths.chat);
            },
          ))),
    );
  }

  Future<void> _installSkill(LocalWorkspaceController c, LocalRow skill) async {
    final employee =
        c.availableEmployees.where((e) => e['id'] == _selected).firstOrNull ??
            c.availableEmployees
                .where((e) => e['id'] == BuiltinEmployee.id)
                .firstOrNull;
    if (employee == null) return;
    final id = employee['id'] as String;
    if (_preparingSkills.containsKey(id) || c.busy(id)) return;
    setState(() => _selected = id);
    context.go(RoutePaths.chat);
    try {
      await _useSkill(c, id, skill, SkillExampleAction.select);
    } catch (e) {
      BotToast.showText(text: e is StateError ? e.message.toString() : '准备技能失败，请重试');
    }
  }

  void _openSkills(LocalWorkspaceController c, String id, {String? example}) {
    if (example != null) {
      final skill = c.skills.where((s) => s['id'] == example).firstOrNull;
      if (skill != null) unawaited(_skillDetail(skill));
      return;
    }
    setState(() => _openSkillPanels.add(id));
    if (!c.catalogAttempted) {
      c.catalogAttempted = true;
      unawaited(c.syncSkillCatalog());
    }
  }

  Future<bool> _useSkill(
    LocalWorkspaceController c,
    String id,
    LocalRow skill,
    SkillExampleAction action,
  ) async {
    if (_preparingSkills.containsKey(id) || c.busy(id)) return false;
    final needsInstall = skill['executable'] != 1;
    setState(() => _preparingSkills[id] = skill['name'] as String);
    try {
      // Selecting a draft needs only the installed record. The runtime verifies
      // the exact bytes it will use when it creates the execution snapshot.
      if (needsInstall) await c.installSkill(skill['id'] as String);
      if (!mounted || !c.employees.any((e) => e['id'] == id)) return false;
      final composer = _composer(id);
      if (action == SkillExampleAction.replace &&
          composer.textWithoutAttachmentTokens.trim().isNotEmpty) {
        final replace = await showUiConfirmDialog(
          context,
          title: '替换当前草稿？',
          description: '将用技能示例替换已写文字，上传的附件会保留。',
          confirmLabel: '替换草稿',
        );
        if (replace != true || !mounted) return false;
      }
      if (action != SkillExampleAction.select) {
        applyLocalSkillExample(
          composer,
          skillExample(skill),
          replace: action == SkillExampleAction.replace,
        );
      }
      setState(() {
        _draftSkills[id] = skill['id'] as String;
        _openSkillPanels.remove(id);
      });
      return true;
    } finally {
      _preparingSkills.remove(id);
      if (mounted) setState(() {});
    }
  }

  Widget? _taskSkillPanel(LocalWorkspaceController c, String id) {
    if (!_openSkillPanels.contains(id)) return null;
    return LocalTaskSkillPanel(
      key: ValueKey('skill-panel-$id'),
      skills: [
        for (final s in c.skills)
          if (c.marketSkillIds.contains(s['id'])) s,
      ],
      onExample: (skill) => _skillDetail(skill),
      loading: c.catalogRefreshing,
      error: c.catalogError,
      onRetry: () => c.syncSkillCatalog(),
      onClose: () => setState(() => _openSkillPanels.remove(id)),
      onUse: (skill, action) async { await _useSkill(c, id, skill, action); },
    );
  }

  Widget? _taskSkillSelection(LocalWorkspaceController c, String id) {
    final preparing = _preparingSkills[id];
    if (preparing != null) {
      return Row(children: [
        const Icon(CupertinoIcons.hourglass, size: 14),
        const SizedBox(width: 6),
        Flexible(child: Text('正在准备 $preparing', overflow: TextOverflow.ellipsis)),
      ]);
    }
    final skill =
        c.skills.where((s) => s['id'] == _draftSkills[id]).firstOrNull;
    if (skill == null) return null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SelectedSkillTag(
            key: const ValueKey('local-task-selected-skill'),
            label: skill['name'] as String,
            iconUrl: skill['icon_url'] as String? ?? '',
            onRemove: c.busy(id)
                ? null
                : () => setState(() => _draftSkills.remove(id)),
          ),
          TextButton(
            onPressed: () => _openSkills(c, id, example: skill['id'] as String),
            child: const Text('查看示例'),
          ),
        ],
      ),
    );
  }

  Widget? _taskSuggestions(LocalWorkspaceController c, String id, bool empty) {
    if (!empty || _draftSkills.containsKey(id)) return null;
    final choices = c.skills
        .where((s) => c.marketSkillIds.contains(s['id']))
        .where(
          (s) =>
              (s['name'] as String).contains('花叔') ||
              (s['name'] as String).contains('大师'),
        )
        .toList();
    choices.sort((a, b) => ((a['name'] as String).contains('花叔') ? 0 : 1)
        .compareTo((b['name'] as String).contains('花叔') ? 0 : 1));
    if (choices.isEmpty) return null;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _composer(id),
      builder: (context, _, __) {
        if (_composer(id).hasRichContent || _composer(id).hasAttachments) {
          return const SizedBox.shrink();
        }
        final colors = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '试试这些任务',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                for (final skill in choices)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          _openSkills(c, id, example: skill['id'] as String),
                      icon: Icon(
                        CupertinoIcons.square_stack_3d_up,
                        size: 16,
                        color: colors.primary,
                      ),
                      label: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                              text: (skill['name'] as String).contains('花叔')
                                  ? '工作汇报  '
                                  : '品牌分享  ',
                              style: TextStyle(color: colors.primary)),
                          TextSpan(
                              text: (skill['name'] as String).contains('花叔')
                                  ? '把项目材料整理成进度汇报'
                                  : '做一份线下分享演示稿'),
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.onSurface,
                        side: BorderSide(
                          color: UiFieldStyle.enabledBorderColor(colors),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _chat(LocalWorkspaceController c) {
    if (!c.catalogAttempted) {
      c.catalogAttempted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(c.syncSkillCatalog());
      });
    }
    final e = c.employees.where((e) => e['id'] == _selected).firstOrNull ??
        c.employees.where((e) => e['id'] == BuiltinEmployee.id).firstOrNull ??
        c.employees.firstOrNull;
    final id = e?['id'] as String? ?? '';
    final matches = c.employees.where(
      (e) =>
          (_metadata(e)['source_template_uuid'] == null ||
              e['last_message'] != null) &&
          (e['name'] as String).contains(_keyword),
    );
    return AttachmentPreviewHost(
      sessionKey: id.isEmpty ? 'empty' : id,
      child: Builder(
        builder: (context) => Row(
          children: [
            SizedBox(
              width: 240,
              child: Column(
                children: [
                  ConversationListHeader(
                    controller: _search,
                    onCreateGroup: null,
                    onSearchChanged: (v) => setState(() => _keyword = v),
                    onClearSearch: () => setState(() {
                      _search.clear();
                      _keyword = '';
                    }),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: ConversationListPanel(
                            padding: const EdgeInsets.all(4),
                            selectedConversationId: id,
                            loadingConversations: false,
                            conversations: [
                              for (final employee in matches)
                                ConversationItem(
                                  conversationId: employee['id'] as String,
                                  title: employee['name'] as String,
                                  agentId: employee['id'] as String,
                                  agentName: employee['name'] as String,
                                  agentAvatarUrl:
                                      _metadata(employee)['avatar_url']
                                          as String?,
                                  lastMessage:
                                      employee['last_content'] as String?,
                                  isDoing: c.busy(employee['id'] as String),
                                ),
                            ],
                            onConversationSelected: (item) =>
                                setState(() => _selected = item.conversationId),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const VerticalDivider(width: 0.8),
            Expanded(
              child: e == null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: ChatEmptyState(
                        title: '从第一位数字员工开始',
                        message: '让它帮你写作、整理资料，或处理日常工作。',
                        actions: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton(
                              onPressed: () => _edit(c),
                              child: const Text('创建数字员工'),
                            ),
                            const SizedBox(height: 8),
                            TextButton(
                              onPressed: () =>
                                  context.go(RoutePaths.modelService),
                              child: const Text('模型服务设置'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        ChatDetailHeader(
                          title: e['name'] as String,
                          localAgent: _agent(c, e),
                          localExecutionOnDemand: true,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: const ValueKey(
                                  'local-chat-history-button',
                                ),
                                tooltip: '历史记录',
                                onPressed: () {
                                  final panel = ref.read(
                                    chatHistoryPanelOpenProvider.notifier,
                                  );
                                  panel.state = !panel.state;
                                },
                                icon: const Icon(
                                  Icons.history,
                                  size: 21,
                                ),
                              ),

                            ],
                          ),
                        ),
                        Expanded(
                          child: FutureBuilder<List<LocalRow>>(
                            key: ValueKey(id),
                            future: _messages(c, id),
                            builder: (context, snapshot) {
                              if (snapshot.hasError) {
                                return const Center(child: Text('消息读取失败，请重试'));
                              }
                              final rows = snapshot.data ?? [];
                              // A replacement Future retains old DB rows while the
                              // runtime may already have cleared its live overlay.
                              // Keep the complete rendered snapshot until DB catches up.
                              final messages = snapshot.connectionState !=
                                          ConnectionState.done &&
                                      _messageViews.containsKey(id)
                                  ? _messageViews[id]!
                                  : <ChatMessage>[
                                      for (final row in rows)
                                        ChatMessage(
                                          localId: row['id'] as String,
                                          messageId: row['id'] as String,
                                          role: row['role'] == 'user'
                                              ? ChatRole.question
                                              : ChatRole.answer,
                                          content: c.liveText[row['id']] ??
                                              row['content'] as String,
                                          timelineEntries: List<
                                              ChatTimelineEntry>.unmodifiable(
                                            c.timelines[row['id']] ??
                                                LocalWorkspaceController
                                                    .decodeTimeline(
                                                  row['timeline'],
                                                ),
                                          ),
                                          empBlocks: (jsonDecode(
                                            row['blocks'] as String? ?? '[]',
                                          ) as List).cast<Map<String, dynamic>>(),
                                          outputFiles: row['output_files'] as List<ChatFileItem>? ?? const [],
                                          files: LocalAttachment.decode(
                                            row['attachments'],
                                          ).map((f) => f.file).toList(),
                                          streamStartedAt: row['status'] ==
                                                  'pending'
                                              ? DateTime
                                                  .fromMillisecondsSinceEpoch(
                                                  row['created'] as int,
                                                )
                                              : null,
                                          status: row['status'] == 'pending'
                                              ? BubbleStatus.loading
                                              : row['status'] == 'complete'
                                                  ? BubbleStatus.success
                                                  : BubbleStatus.error,
                                          createdAt: DateTime
                                              .fromMillisecondsSinceEpoch(
                                            row['created'] as int,
                                          ),
                                          failureMessage: [
                                            'failed',
                                            'interrupted',
                                          ].contains(row['status'])
                                              ? row['content'] as String
                                              : null,
                                        ),
                                    ];
                              if (snapshot.connectionState ==
                                  ConnectionState.done) {
                                _messageViews[id] = messages;
                              }
                              final session = ChatSessionView(
                                showAiDisclaimer: false,
                                taskComposer: true,
                                agentSkills: [
                                  for (final skill in c.skills)
                                    AgentSkillItem(
                                      slug: skill['id'] as String,
                                      skillName: skill['name'] as String,
                                      iconUrl: skill['icon_url'] as String? ?? '',
                                      status: 'active',
                                      isInstalled: skill['executable'] != 0,
                                    ),
                                ],
                                taskSkillsPanel: _taskSkillPanel(c, id),
                                taskSkillSelection: _taskSkillSelection(c, id),
                                taskSuggestions: _taskSuggestions(
                                  c,
                                  id,
                                  messages.isEmpty,
                                ),
                                onSkillShortcut: () => _openSkills(c, id),
                                onDismissTaskSkills: () =>
                                    setState(() => _openSkillPanels.remove(id)),
                                agentAvatarUrl:
                                    _metadata(e)['avatar_url'] as String?,
                                autoScrollOnMessageUpdate: false,
                                sentTextHistory: [
                                  for (final row in rows)
                                    if (row['role'] == 'user' &&
                                        (row['content'] as String)
                                            .trim()
                                            .isNotEmpty)
                                      row['content'] as String,
                                ],
                                controller: _composer(id),
                                sendReady: _modelPreferences != null && !c.busy(id) &&
                                    !_reading.contains(id) &&
                                    !_preparingSkills.containsKey(id),
                                sendGuard: () => _sendLocal(c, e),
                                onOpenAttachment: (file) =>
                                    previewChatAttachment(
                                  context,
                                  file,
                                  ref: ref,
                                ),
                                runtimeControls: LocalChatModelControl(
                                  modelPicker: EmployeeChatModelPicker(
                                    prepareOnOpen: c.ensureTools,
                                    key: ValueKey(_modelKey(e)),
                                    engine: _modelKey(e).$2,
                                    choice: _modelChoice(e),
                                    enabled: _modelPreferences != null && !c.busy(id),
                                    onChanged: (choice) => _selectModel(e, choice),
                                  ),
                                  employee: e,
                                  onUpload: () => _pickLocalFiles(
                                    id,
                                    ChatAttachmentPickKind.files,
                                  ),
                                  onSkills: () {
                                    if (_openSkillPanels.contains(id)) {
                                      setState(() => _openSkillPanels.remove(id));
                                    } else {
                                      _openSkills(c, id);
                                    }
                                  },
                                  skillsOpen: _openSkillPanels.contains(id),
                                  busy: c.busy(id),
                                  permissionMode: c.permissionMode(e),
                                  onPermission: (mode) =>
                                      c.setPermission(e, mode),
                                  onWorkspace: (path) => c.saveEmployee({
                                    ...e,
                                    'metadata': jsonEncode({
                                      ..._metadata(e),
                                      'workspace': path,
                                    }),
                                  }),
                                ),
                                onHighlightConsumed: () {
                                  if (mounted && _highlight != null) {
                                    setState(() => _highlight = null);
                                  }
                                },
                                showServerTools: false,
                                key: ValueKey(id),
                                state: ChatWorkspaceState(
                                  activeConversationId: id,
                                  sessions: {
                                    id: ChatSessionState(
                                      conversationId: id,
                                      messages: messages,
                                      draft: ChatComposerDraft(
                                        revision: 0,
                                        composer: _composer(id).snapshotDraft(),
                                        text: _composer(
                                          id,
                                        ).textWithoutAttachmentTokens,
                                        hasContent: _composer(
                                          id,
                                        ).hasRichContent,
                                      ),
                                      highlightMessageUuid: _highlight,
                                      highlightToken: _highlightToken,
                                      isSending: c.busy(id),
                                      isLoadingMessages: !snapshot.hasData,
                                    ),
                                  },
                                ),
                                supportsSkillBindings: false,
                                onPickAttachment: (kind) =>
                                    _pickLocalFiles(id, kind),
                                onPickFromDrive: () =>
                                    BotToast.showText(text: '云盘需要登录后使用'),
                                onSend: (_, skills) {},
                                onStop: () => c.stop(id),
                                onLoadMoreHistory: () {},
                                onNotify: (text) =>
                                    BotToast.showText(text: text),
                                emptyStateMessage:
                                    '你好，今天有什么可以帮你？',
                              );
                              final historyOpen = ref.watch(
                                chatHistoryPanelOpenProvider,
                              );
                              return LayoutBuilder(
                                builder: (context, constraints) {
                                  final chat = DesktopDrop(
                                    onDropFiles: (files) => _pickLocalFiles(
                                      id,
                                      ChatAttachmentPickKind.files,
                                      droppedPaths:
                                          files.map((f) => f.path).toList(),
                                    ),
                                    child: session,
                                  );
                                  if (!historyOpen) return chat;
                                  final history = ChatHistoryPanel(
                                    width: 280,
                                    localMessages: messages,
                                    localAgentName: e['name'] as String,
                                    onLocalMessageSelected: (message) =>
                                        setState(() {
                                      _highlight = message;
                                      _highlightToken++;
                                      if (constraints.maxWidth < 700) {
                                        ref
                                            .read(chatHistoryPanelOpenProvider
                                                .notifier)
                                            .state = false;
                                      }
                                    }),
                                  );
                                  if (constraints.maxWidth >= 700) {
                                    return Row(children: [
                                      Expanded(child: chat),
                                      history
                                    ]);
                                  }
                                  return Stack(children: [
                                    Positioned.fill(child: chat),
                                    Positioned.fill(
                                        child: GestureDetector(
                                      onTap: () => ref
                                          .read(chatHistoryPanelOpenProvider
                                              .notifier)
                                          .state = false,
                                      child: ColoredBox(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .scrim
                                              .withValues(alpha: .12)),
                                    )),
                                    Positioned(
                                        top: 0,
                                        right: 0,
                                        bottom: 0,
                                        child: history),
                                  ]);
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _delete(LocalWorkspaceController c, LocalRow e) async {
    final confirmed = await showUiConfirmDialog(
      context,
      title: '删除数字员工',
      description: '将同时删除该员工保存在本机的全部聊天记录，此操作无法撤销。',
      confirmLabel: '删除',
      danger: true,
    );
    if (confirmed == true) {
      await _action(() => c.deleteEmployee(e['id'] as String));
    }
  }

  Map<String, dynamic> _metadata(LocalRow e) =>
      jsonDecode(e['metadata'] as String? ?? '{}') as Map<String, dynamic>;

  Future<void> _edit(LocalWorkspaceController c, [LocalRow? e]) async {
    await _action(() async {
      if (e?['id'] == BuiltinEmployee.id) {
        throw StateError('小知是内置员工，不能编辑');
      }
      final meta = e == null ? <String, dynamic>{} : _metadata(e);
      final draft = await showDialog<CreateAgentDraft>(
        context: context,
        builder: (_) => CreateAgentDialog(
          title: e == null ? '创建数字员工' : '编辑数字员工',
          submitLabel: e == null ? '创建数字员工' : '保存',
          agentId: e?['id'] as String?,
          initialDraft: e == null
              ? null
              : CreateAgentDraft(
                  name: e['name'] as String,
                  description:
                      meta['description'] as String? ?? e['prompt'] as String,
                  avatarUrl: meta['avatar_url'] as String? ?? '',
                  systemPrompt:
                      meta['system_prompt'] as String? ?? e['prompt'] as String,
                  internalDescription:
                      meta['internal_description'] as String? ?? '',
                  executionLocus: 'local',
                  localEngine: EmployeeCli.from(meta['local_engine']),
                ),
          localOptions: LocalAgentEditorOptions(
            skills: const [],
            saveAvatar: (path) async {
              final root = await getApplicationSupportDirectory();
              final dir = await Directory(
                '${root.path}/community_avatars',
              ).create(recursive: true);
              final ext = path.split('.').last.toLowerCase();
              if (![
                'png',
                'jpg',
                'jpeg',
                'webp',
                'gif',
                'heic',
              ].contains(ext)) {
                throw StateError('不支持的头像格式');
              }
              final target =
                  '${dir.path}/${LocalWorkspaceStore.uuid.v4()}.$ext';
              await File(path).copy(target);
              return File(target).uri.toString();
            },
          ),
        ),
      );
      if (draft == null || !mounted) return;
      final id = e?['id'] as String? ?? LocalWorkspaceStore.uuid.v4();
      await c.saveEmployee({
        'id': id,
        'name': draft.name,
        'prompt': draft.systemPrompt.isEmpty
            ? '你是数字员工 ${draft.name}。主要职责：${draft.description}'
            : draft.systemPrompt,
        'provider_id': e?['provider_id'] ?? '',
        'model_id': e?['model_id'] ?? '',
        'skills': '[]',
        'created': e?['created'] ?? DateTime.now().millisecondsSinceEpoch,
        'metadata': jsonEncode({
          ...meta,
          'description': draft.description,
          'system_prompt': draft.systemPrompt,
          'avatar_url': draft.avatarUrl,
          'internal_description': draft.internalDescription,
          'execution_locus': 'local',
          'local_engine': draft.localEngine,
        }),
      });
      _selected = id;
    });
  }
}
