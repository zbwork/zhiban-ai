part of 'local_coding_tools_page.dart';

const _workBuddyBrand = _ToolBrand(
  name: 'WorkBuddy',
  subtitle: '腾讯 AI 办公助手',
  appIcon: 'assets/icons/providers/workbuddy-app.png',
  markAsset: '',
  tileStart: Colors.transparent,
  tileEnd: Colors.transparent,
);

class _WorkBuddyToolRow extends ConsumerStatefulWidget {
  const _WorkBuddyToolRow({required this.status, required this.inspecting, this.sessionFactory});
  final WorkBuddyStatus? status;
  final bool inspecting;
  final LocalCodingBridgeSessionFactory? sessionFactory;

  @override
  ConsumerState<_WorkBuddyToolRow> createState() => _WorkBuddyToolRowState();
}

class _WorkBuddyToolRowState extends ConsumerState<_WorkBuddyToolRow> {
  late final _service = WorkBuddyService(
      widget.sessionFactory ?? ProcessLocalCodingBridgeSessionFactory());
  WorkBuddyStatus? _status;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _status = widget.status;
    _error = widget.status?.error;
  }

  @override
  void didUpdateWidget(_WorkBuddyToolRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_busy && widget.status != null && widget.status != oldWidget.status) {
      _status = widget.status;
      _error = widget.status?.error;
    }
  }

  Future<void> _inspect() => _run(() async {
        _status = await _service.inspect();
      }, clearOnError: true);

  Future<void> _run(Future<void> Function() action,
      {bool clearOnError = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (clearOnError) _status = null;
      _error = _userMessage(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(String? value) async {
    if (value == null || _busy) return;
    if (value == 'add') {
      await showCreateModelServiceDialog(context, ref);
      return;
    }
    await _run(() async {
      if (value == 'default') {
        if (_status?.providerId == null) return;
        _status = await _service.remove();
      } else {
        final catalog = await ref.read(modelCatalogProvider.future);
        if (!mounted) return;
        _status = await _service.apply(
            ref.read(modelServiceStoreProvider), catalog, value);
        if (mounted) BotToast.showText(text: '已添加模型，请在 WorkBuddy 对话的模型菜单中选用');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final installing = ref.watch(localCodingToolsProvider.select(
        (s) => s.value?.hasRunningBatch(LocalCodingVendor.workBuddy) ?? false));
    final checking = _busy || widget.inspecting || installing;
    final installed = status?.installed == true;
    final missing = status?.installation == 'not_installed';
    final badConfig = status?.configError == true;
    final catalog = ref.watch(modelCatalogProvider).value;
    final providers = (ref.watch(modelProvidersProvider).value ?? const [])
        .where((p) => catalog != null && workBuddyCompatible(catalog, p))
        .toList();
    final scheme = Theme.of(context).colorScheme;
    final badge = installed
        ? const _Fact('已安装', _DotColor.success)
        : missing
            ? const _Fact('未安装', _DotColor.warning)
            : checking
                ? const _Fact('检测中', _DotColor.muted)
                : const _Fact('检测异常', _DotColor.error);
    final identity = _toolIdentity(context, _workBuddyBrand, badge);
    final id = status?.providerId;
    final selector = UiSelect<String>(
      key: const ValueKey('tool-service-workbuddy'),
      height: 40,
      borderRadius: 6,
      value: badConfig || status == null
          ? null
          : id == null
              ? 'default'
              : providers.any((p) => p.id == id)
                  ? id
                  : null,
      placeholder: badConfig ? '配置不可读' : status?.name ?? '—',
      enabled: !checking && !badConfig && (installed || id != null),
      options: [
        UiSelectOption(
            value: 'default',
            label: status?.otherModels == true
                ? 'WorkBuddy 原有配置'
                : 'WorkBuddy 官方模型',
            leading: const _BrandTile(
                brand: _workBuddyBrand, size: 18, markSize: 14)),
        if (installed)
          for (final p in providers)
            UiSelectOption(
                value: p.id,
                label: p.name,
                leading: ProviderIcon(
                    name: p.name,
                    iconAssetPath: catalog?.providers
                        .where((e) => e.id == p.catalogId)
                        .firstOrNull
                        ?.iconAssetPath,
                    size: 18)),
        const UiSelectOption(
            value: 'add',
            label: '添加模型服务',
            icon: CupertinoIcons.add,
            separatorBefore: true),
      ],
      onChanged: _select,
    );
    final version = Text(
        status?.version.isNotEmpty == true ? 'v${status!.version}' : '—',
        style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant));
    final connectionFact = switch (status?.connection) {
      'ok' => const _Fact('正常', _DotColor.success),
      null => const _Fact('待检测', _DotColor.muted),
      _ => const _Fact('异常', _DotColor.error),
    };
    final connection = _ConnectionValue(
      fact: checking
          ? const _Fact('检测中', _DotColor.info)
          : missing
              ? const _Fact('未连接', _DotColor.muted)
              : !installed || badConfig
                  ? const _Fact('异常', _DotColor.error)
                  : connectionFact,
      onRecheck: checking ? null : _inspect,
      checking: checking,
    );
    final connectionIssue = switch (status?.connection) {
      'auth' => '模型服务拒绝了凭据，请检查 API Key 和账号权限。',
      'unreachable' => '无法连接模型服务，请检查网络和服务地址后重新检测。',
      'invalid_config' => 'WorkBuddy 中的模型服务地址或凭据无效，请重新选择模型服务。',
      'service_error' => '模型服务未能返回有效的模型配置，请检查服务地址或稍后重新检测。',
      _ => null,
    };
    final action = Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: _toolActionColor(scheme),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6))),
          onPressed: installing
              ? () => _showBatchDialog(context, LocalCodingVendor.workBuddy)
              : checking || (!installed && !(missing && status!.canInstall))
                  ? null
                  : installed
                      ? () => _run(_service.open)
                      : () => _installDesktopTargets(context, ref,
                          const [LocalCodingTarget.workBuddyDesktop]),
          child: Text(installing ? '查看进度' : missing ? '安装桌面端' : '打开桌面端'),
        ));
    return Padding(
        padding: const EdgeInsets.all(8),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LayoutBuilder(builder: (context, box) {
            if (box.maxWidth >= 800) {
              return ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 84),
                  child: _ToolColumns(
                      identity: identity,
                      version: version,
                      service: selector,
                      connection: connection,
                      actions: action));
            }
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  identity,
                  const SizedBox(height: 12),
                  for (final field in [
                    ('版本', version),
                    ('模型服务', selector),
                    ('服务连接', connection)
                  ])
                    _InfoRow(
                        label: field.$1,
                        wide: box.maxWidth >= 560,
                        value: field.$2,
                        actions: const []),
                  action,
                ]);
          }),
          if (missing && !status!.canInstall)
            const _NoticeStrip(text: '请更新 ReadyAgent 后安装 WorkBuddy。'),
          if (_error != null || badConfig || connectionIssue != null)
            _NoticeStrip(
                text: _error ??
                    connectionIssue ??
                    '无法读取 WorkBuddy 的模型配置，请检查 models.json 后重新检测。'),
        ]));
  }
}
