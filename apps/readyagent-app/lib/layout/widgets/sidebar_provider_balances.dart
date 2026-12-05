import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:readyagent_client/pages/model_service/models/ai_provider_config.dart';
import 'package:readyagent_client/pages/model_service/providers/model_service_providers.dart';
import 'package:readyagent_client/pages/model_service/providers/provider_balance_provider.dart';
import 'package:readyagent_client/pages/model_service/widgets/add_provider_dialog.dart'
    show ProviderIcon;
import 'package:readyagent_ui/widgets/ui_sheet_header.dart';
import 'package:url_launcher/url_launcher.dart';

final _visibleBalances = Provider.autoDispose<List<AiProviderConfig>>((ref) {
  final configs =
      ref.watch(modelProvidersProvider).value ?? const <AiProviderConfig>[];
  return configs.where((p) {
    if (!p.enabled || p.catalogId != 'beebridge') return p.enabled;
    final status = ref.watch(providerBalanceProvider(p)).value;
    return status?.label == '' && status?.reading?.kind == '账户余额';
  }).toList();
});

class SidebarProviderBalances extends ConsumerWidget {
  const SidebarProviderBalances({super.key, required this.collapsed});
  final bool collapsed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providers = ref.watch(_visibleBalances);
    if (providers.isEmpty) return const SizedBox.shrink();
    void showAll() {
      final container = ProviderScope.containerOf(context);
      showDialog<void>(
          context: context,
          builder: (_) => UncontrolledProviderScope(
              container: container, child: const _AllBalances()));
    }

    final scheme = Theme.of(context).colorScheme;
    final light = scheme.brightness == Brightness.light;
    final ink = light ? const Color(0xFF556D85) : scheme.onSurfaceVariant;
    final wallet = _balanceIcon(_walletOutline, ink, 21);
    if (collapsed) {
      return IconButton(tooltip: '剩余额度', icon: wallet, onPressed: showAll);
    }
    final stroke =
        light ? Color.lerp(scheme.surface, ink, 0.49)! : scheme.outlineVariant;
    return Container(
      margin: const EdgeInsets.fromLTRB(6.5, 8, 6.5, 0),
      padding: const EdgeInsets.symmetric(horizontal: 6.5),
      decoration: BoxDecoration(
        color: light
            ? Color.lerp(scheme.surface, scheme.primary, 0.035)
            : scheme.surface.withValues(alpha: 0.7),
        border: Border.all(color: stroke, width: light ? 0.65 : 1),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(left: 3),
          child: Row(children: [
            wallet,
            const SizedBox(width: 5),
            Expanded(
                child: Text('剩余额度',
                    style: TextStyle(
                        color: ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0,
                        height: 1.25))),
            IconButton(
              tooltip: '刷新额度',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 36),
              onPressed: () {
                for (final p in ref.read(modelProvidersProvider).value ??
                    const <AiProviderConfig>[]) {
                  if (p.enabled) ref.invalidate(providerBalanceProvider(p));
                }
              },
              icon: _balanceIcon(_refreshOutline, ink, 18),
            ),
          ]),
        ),
        for (final p in providers.take(3)) ...[
          Divider(
              height: 1,
              thickness: light ? 0.6 : 1,
              color: light ? Color.lerp(scheme.surface, ink, 0.29) : stroke),
          _BalanceRow(provider: p, compact: true),
        ],
        if (providers.length > 3)
          TextButton(
              onPressed: showAll, child: Text('查看全部（${providers.length}）')),
      ]),
    );
  }
}

// Small line icons with matching rounded strokes at native sidebar size.
const _walletOutline =
    '<path d="M3 8V6.7c0-1 .7-1.9 1.7-2.2l13-3.1c1-.2 1.8.4 1.8 1.4V7"/>'
    '<rect x="2.5" y="7" width="19" height="14" rx="2.8"/>'
    '<circle cx="17.5" cy="14" r="1.7" fill="currentColor" stroke="none"/>';
const _refreshOutline =
    '<path d="M20 9a8.2 8.2 0 1 0 .2 5.8M20.3 3.8v5.5h-5.5"/>';

Widget _balanceIcon(String shape, Color color, double size) => SvgPicture.string(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">$shape</svg>',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    excludeFromSemantics: true);

class _AllBalances extends ConsumerWidget {
  const _AllBalances();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(_visibleBalances);
    return Dialog(
        child: SizedBox(
            width: 360,
            child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  UiSheetHeader(
                      title: '剩余额度', onClose: () => Navigator.pop(context)),
                  const SizedBox(height: 10),
                  Flexible(
                      child: ListView(shrinkWrap: true, children: [
                    if (enabled.isEmpty) const Text('暂无可展示的额度'),
                    for (final p in enabled) _BalanceRow(provider: p),
                  ])),
                ]))));
  }
}

class _BalanceRow extends ConsumerWidget {
  const _BalanceRow({required this.provider, this.compact = false});
  final bool compact;
  final AiProviderConfig provider;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final entry = ref
        .watch(modelCatalogProvider)
        .value
        ?.providers
        .where((e) => e.id == provider.catalogId)
        .firstOrNull;
    final async = ref.watch(providerBalanceProvider(provider));
    final status = async.value;
    final reading = status?.reading;
    final name =
        provider.catalogId == 'beebridge' && provider.name == '蜂桥 BeeBridge'
            ? '蜂桥'
            : provider.name;
    final characters = name.characters;
    final displayName =
        compact && characters.length > 4 ? '${characters.take(4)}…' : name;
    final site = Uri.tryParse(provider.website.isNotEmpty
        ? provider.website
        : (entry?.websiteUrl ?? entry?.docsUrl ?? ''));
    final canOpen = site != null &&
        ['https', 'http'].contains(site.scheme) &&
        site.host.isNotEmpty;
    final fallback = status?.label == '官网查看';
    final amount = reading?.amount ??
        (fallback && !canOpen
            ? '暂不支持'
            : status?.label ?? (async.hasError ? '暂未更新' : '查询中…'));
    final displayAmount = reading != null && amount.startsWith('-')
        ? '−${amount.substring(1)}'
        : amount;
    final updated = status?.updated;
    final time =
        updated == null ? '' : TimeOfDay.fromDateTime(updated).format(context);
    final subtitle = reading == null || reading.kind == '账户余额'
        ? ''
        : status?.label == '暂未更新'
            ? '上次 $time'
            : reading.kind;
    final link = fallback && canOpen;
    final content = Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 2,
            overflowSpacing: 2,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: ColoredBox(
                    color: scheme.surface,
                    child: Transform.scale(
                      // Compensate for whitespace inside the original SVGs.
                      // Wide wordmarks that already fill the tile stay at 1×.
                      scale: switch (entry?.id) {
                        'beebridge' => 0.83,
                        'deepseek' ||
                        'ovms' ||
                        'fireworks' ||
                        'silicon' ||
                        'modelscope' =>
                          1.25,
                        'xirang' || 'qiniu' || 'nvidia' || 'aionly' => 1.15,
                        _ => 1.0,
                      },
                      child: ProviderIcon(
                          iconAssetPath: entry?.iconAssetPath,
                          name: name,
                          size: 24),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Flexible(
                    child: Text(displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14,
                            letterSpacing: 0,
                            fontWeight: FontWeight.w400))),
              ]),
              Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(displayAmount,
                        maxLines: 2,
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14,
                            letterSpacing: 0,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            fontWeight: FontWeight.w400,
                            height: 1.15,
                            color: link ? scheme.primary : scheme.onSurface)),
                    if (subtitle.isNotEmpty)
                      Text(subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12, color: scheme.onSurfaceVariant)),
                  ]),
            ]));
    return Tooltip(
        message: [
          provider.name,
          if (reading != null) reading.kind,
          if (status?.label == '暂未更新') '暂未更新',
          amount,
          if (time.isNotEmpty) '更新于 $time'
        ].join(' · '),
        child: link
            ? InkWell(
                onTap: () =>
                    launchUrl(site, mode: LaunchMode.externalApplication),
                child: content)
            : content);
  }
}
