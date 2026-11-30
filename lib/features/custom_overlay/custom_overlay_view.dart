import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'custom_overlay_config.dart';
import 'custom_overlay_parser.dart';
import 'custom_overlay_provider.dart';
import 'custom_overlay_rules.dart';

String customOverlaySummaryText(
  AppLocalizations l,
  CustomOverlayConfig config,
  CustomOverlayRuntime runtime,
) {
  if (runtime.hasWarnings) {
    return l.customOverlayWarningSummary(runtime.skippedNodes.length);
  }
  final enabled = config.enabledCount;
  if (enabled == 0) {
    return l.customOverlayNoNodesSummary;
  }
  return l.customOverlayActiveSummary(enabled);
}

String customOverlayStunModeLabel(AppLocalizations l, OverseasStunMode mode) =>
    switch (mode) {
      OverseasStunMode.proxy => l.customOverlayStunModeProxy,
      OverseasStunMode.block => l.customOverlayStunModeBlock,
    };

String _skipReasonText(AppLocalizations l, CustomNodeSkip skip) =>
    switch (skip.reason) {
      CustomNodeSkipReason.missingDialer => l.customOverlayMissingDialer(
        skip.target,
      ),
      CustomNodeSkipReason.dialerCycle => l.customOverlayDialerCycle(
        skip.target,
      ),
    };

Future<void> openCustomOverlayView(BuildContext context) async {
  await showNestedExtend<void>(
    context,
    props: const ExtendProps(forceFull: true),
    builder: (_) => const CustomOverlayView(),
  );
}

class CustomOverlayView extends ConsumerWidget {
  const CustomOverlayView({super.key});

  Future<void> _openAddForm(BuildContext context) async {
    final addedCount = await showFormSheet<int>(
      context: context,
      builder: (_) => const _CustomNodeForm(),
    );
    if (addedCount != null && addedCount > 0 && context.mounted) {
      dialogs.showBanner(
        context.appLocalizations.customOverlayNodesSaved(addedCount),
        level: BannerLevel.success,
      );
    }
  }

  Future<void> _openEditForm(
    BuildContext context,
    CustomNodeEntry entry,
  ) async {
    final result = await showFormSheet<_EditOutcome>(
      context: context,
      builder: (_) => _CustomNodeForm(existing: entry),
    );
    if (!context.mounted || result == null) {
      return;
    }
    switch (result) {
      case _EditOutcome.updated:
        dialogs.showBanner(
          context.appLocalizations.customOverlayNodeUpdated,
          level: BannerLevel.success,
        );
      case _EditOutcome.deleted:
        dialogs.showBanner(
          context.appLocalizations.customOverlayNodeDeleted,
          level: BannerLevel.info,
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final config = ref.watch(customOverlayProvider);
    final runtime = ref.watch(customOverlayRuntimeProvider);
    final pinnedCount = overlayPinnedRules(config.stunMode).length;

    return Scaffold(
      title: appLocalizations.customOverlayTitle,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.add,
          tooltip: appLocalizations.customOverlayAddNode,
          onPressed: () => unawaited(_openAddForm(context)),
        ),
      ],
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        children: [
          generateSection(
            title: appLocalizations.customOverlayNodesSection,
            footer: appLocalizations.customOverlayNodesFooter,
            items: [
              if (config.nodes.isEmpty)
                ListItem(
                  leading: GlyphIcon(
                    AppGlyphs.addCircle,
                    color: colorScheme.primary,
                  ),
                  title: Text(appLocalizations.customOverlayAddNode),
                  subtitle: Text(appLocalizations.customOverlayEmptyNodes),
                  onTap: () => unawaited(_openAddForm(context)),
                )
              else ...[
                for (final node in config.nodes)
                  _CustomNodeRow(
                    node: node,
                    skip: runtime.skippedNodes[node.id],
                    onTap: () => unawaited(_openEditForm(context, node)),
                    onToggle: (enabled) => unawaited(
                      ref
                          .read(customOverlayProvider.notifier)
                          .toggleNodeEnabled(node.id, enabled),
                    ),
                  ),
                ListItem(
                  leading: GlyphIcon(AppGlyphs.add, color: colorScheme.primary),
                  title: Text(appLocalizations.customOverlayAddNode),
                  onTap: () => unawaited(_openAddForm(context)),
                ),
              ],
            ],
          ),
          generateSection(
            title: appLocalizations.customOverlayAntiLeakSection,
            footer: appLocalizations.customOverlayAntiLeakFooter,
            last: true,
            items: [
              ListItem<OverseasStunMode>.options(
                leading: const GlyphIcon(AppGlyphs.vpn),
                title: Text(appLocalizations.customOverlayStunModeTitle),
                options: OverseasStunMode.values,
                value: config.stunMode,
                textBuilder: (mode) =>
                    customOverlayStunModeLabel(appLocalizations, mode),
                onChanged: (mode) {
                  unawaited(
                    ref.read(customOverlayProvider.notifier).setStunMode(mode),
                  );
                },
              ),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.dns),
                title: Text(appLocalizations.customOverlayDnsHardening),
                subtitle: Text(appLocalizations.customOverlayDnsHardeningDesc),
              ),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.nodeGroup),
                title: Text(appLocalizations.customOverlayBuiltInGroups),
                subtitle: Text(appLocalizations.customOverlayBuiltInGroupsDesc),
              ),
              ListItem.open(
                leading: const GlyphIcon(AppGlyphs.rules),
                title: Text(appLocalizations.customOverlayViewRules),
                subtitle: Text(
                  appLocalizations.customOverlayViewRulesSummary(pinnedCount),
                ),
                widget: const _OverlayRulesView(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CustomNodeRow extends StatelessWidget {
  const _CustomNodeRow({
    required this.node,
    required this.skip,
    required this.onTap,
    required this.onToggle,
  });

  final CustomNodeEntry node;
  final CustomNodeSkip? skip;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final details = <String>[
      ?node.displaySummary,
      if (node.hasDialerProxy)
        appLocalizations.customOverlayDialerVia(node.dialerProxy.trim()),
      if (!node.injectIntoGroups) appLocalizations.customOverlayInjectGroupsOff,
    ];
    final warningText = skip == null
        ? null
        : _skipReasonText(appLocalizations, skip!);

    return ListItem(
      leading: GlyphIcon(
        warningText != null ? AppGlyphs.warning : AppGlyphs.proxies,
        color: warningText != null
            ? colorScheme.error
            : node.enabled
            ? colorScheme.primary
            : colorScheme.onSurfaceVariant,
      ),
      title: Text(node.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (details.isNotEmpty)
            Text(
              details.join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          if (warningText != null)
            Text(
              warningText,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: colorScheme.error),
            ),
        ],
      ),
      trailing: Switch(value: node.enabled, onChanged: onToggle),
      onTap: onTap,
    );
  }
}

enum _EditOutcome { updated, deleted }

class _CustomNodeForm extends ConsumerStatefulWidget {
  const _CustomNodeForm({this.existing});

  final CustomNodeEntry? existing;

  @override
  ConsumerState<_CustomNodeForm> createState() => _CustomNodeFormState();
}

class _CustomNodeFormState extends ConsumerState<_CustomNodeForm> {
  late final TextEditingController _sourceController;
  late final TextEditingController _nameController;
  late final TextEditingController _dialerController;
  late bool _injectIntoGroups;
  var _saving = false;
  var _sourceInvalid = false;
  String? _error;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _sourceController = TextEditingController(text: existing?.source ?? '');
    _nameController = TextEditingController(text: existing?.name ?? '');
    _dialerController = TextEditingController(
      text: existing?.dialerProxy ?? '',
    );
    _injectIntoGroups = existing?.injectIntoGroups ?? true;
  }

  @override
  void dispose() {
    _sourceController.dispose();
    _nameController.dispose();
    _dialerController.dispose();
    super.dispose();
  }

  Future<void> _pasteInto(TextEditingController controller) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (!mounted || text == null || text.isEmpty) {
      return;
    }
    setState(() {
      controller.text = text;
      _error = null;
      _sourceInvalid = false;
    });
  }

  Future<void> _handleDelete() async {
    final existing = widget.existing;
    if (existing == null || _saving) {
      return;
    }
    await ref.read(customOverlayProvider.notifier).removeNode(existing.id);
    if (mounted) {
      Navigator.of(context).pop(_EditOutcome.deleted);
    }
  }

  Future<void> _handleMove(int delta) async {
    final existing = widget.existing;
    if (existing == null || _saving) {
      return;
    }
    final nodes = ref.read(customOverlayProvider).nodes;
    final currentIndex = nodes.indexWhere((node) => node.id == existing.id);
    if (currentIndex == -1) {
      return;
    }
    final targetIndex = delta > 0 ? currentIndex + 2 : currentIndex - 1;
    if (targetIndex < 0 || targetIndex > nodes.length) {
      return;
    }
    await ref
        .read(customOverlayProvider.notifier)
        .reorderNodes(currentIndex, targetIndex);
  }

  Future<void> _handleSave() async {
    if (_saving) {
      return;
    }
    final appLocalizations = context.appLocalizations;
    final source = _sourceController.text.trim();
    if (source.isEmpty) {
      setState(() {
        _sourceInvalid = true;
        _error = appLocalizations.customOverlayInvalidSource;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _sourceInvalid = false;
    });
    try {
      final dialerInput = _dialerController.text.trim();
      final result = await parseAndValidateCustomNodes(
        input: source,
        core: ref.read(coreHandlerProvider),
        invalidMessage: appLocalizations.customOverlayInvalidSource,
        preferredName: _nameController.text.trim(),
        overrideDialerProxy: _isEditing || dialerInput.isNotEmpty
            ? dialerInput
            : null,
      );
      if (!mounted) {
        return;
      }
      if (result.proxies.isEmpty) {
        setState(() {
          _sourceInvalid = true;
          _error = result.errors.isNotEmpty
              ? result.errors.first
              : appLocalizations.customOverlayInvalidSource;
        });
        return;
      }
      final notifier = ref.read(customOverlayProvider.notifier);
      final existing = widget.existing;
      if (existing != null) {
        final parsed = result.proxies.first;
        await notifier.updateNode(
          existing.copyWith(
            name: parsed.name,
            sourceType: parsed.sourceType,
            source: parsed.source,
            proxy: parsed.proxy,
            dialerProxy: parsed.dialerProxy,
            injectIntoGroups: _injectIntoGroups,
          ),
        );
        if (mounted) {
          Navigator.of(context).pop(_EditOutcome.updated);
        }
        return;
      }
      final entries = [
        for (final parsed in result.proxies)
          CustomNodeEntry(
            id: 'node_${snowflake.id}',
            name: parsed.name,
            sourceType: parsed.sourceType,
            source: parsed.source,
            proxy: parsed.proxy,
            dialerProxy: parsed.dialerProxy,
            injectIntoGroups: _injectIntoGroups,
          ),
      ];
      await notifier.addNodes(entries);
      if (mounted) {
        Navigator.of(context).pop(entries.length);
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  List<String> _dialerSuggestions(
    CustomOverlayConfig config,
    Set<String>? profileOutbounds,
    List<Group> activeGroups,
  ) {
    final selfName = widget.existing?.name.trim();
    final suggestions = <String>[];
    final seen = <String>{};
    void addName(String name) {
      final trimmed = name.trim();
      if (trimmed.isEmpty ||
          trimmed == selfName ||
          overlayServiceGroupNames.contains(trimmed) ||
          !seen.add(trimmed)) {
        return;
      }
      suggestions.add(trimmed);
    }

    for (final node in config.nodes) {
      if (node.enabled && node.id != widget.existing?.id) {
        addName(node.name);
      }
    }
    for (final group in activeGroups) {
      addName(group.name);
    }
    if (profileOutbounds != null) {
      final sorted = profileOutbounds.toList()..sort();
      for (final name in sorted) {
        addName(name);
      }
    }
    return suggestions;
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final config = ref.watch(customOverlayProvider);
    final profileOutbounds = ref.watch(customOverlayProfileOutboundsProvider);
    final activeGroups = ref.watch(groupsProvider);
    final suggestions = _dialerSuggestions(
      config,
      profileOutbounds,
      activeGroups,
    );
    final existingIndex = widget.existing == null
        ? -1
        : config.nodes.indexWhere((node) => node.id == widget.existing!.id);

    return FormPage(
      title: _isEditing
          ? appLocalizations.customOverlayEditNode
          : appLocalizations.customOverlayAddNode,
      error: _error,
      saving: _saving,
      actions: [
        if (_isEditing)
          IconButtonData(
            glyph: AppGlyphs.delete,
            tooltip: appLocalizations.delete,
            onPressed: _saving ? null : () => unawaited(_handleDelete()),
          ),
      ],
      onSave: () => unawaited(_handleSave()),
      children: [
        generateSection(
          title: appLocalizations.customOverlaySourceLabel,
          footer: appLocalizations.customOverlaySourceHint,
          items: [
            DecorationListItem(
              invalid: _sourceInvalid,
              contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              title: TextField(
                controller: _sourceController,
                autocorrect: false,
                minLines: 2,
                maxLines: null,
                decoration: InputDecoration.collapsed(
                  hintText: appLocalizations.customOverlaySourceHint,
                ),
                onChanged: (_) {
                  if (_sourceInvalid || _error != null) {
                    setState(() {
                      _sourceInvalid = false;
                      _error = null;
                    });
                  }
                },
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: appLocalizations.customOverlayPasteClipboard,
                    onPressed: () => unawaited(_pasteInto(_sourceController)),
                    icon: const GlyphIcon(AppGlyphs.paste, size: 20),
                  ),
                  if (_sourceController.text.isNotEmpty)
                    IconButton(
                      tooltip: appLocalizations.remove,
                      onPressed: () {
                        setState(() {
                          _sourceController.clear();
                          _sourceInvalid = false;
                          _error = null;
                        });
                      },
                      icon: const GlyphIcon(AppGlyphs.close, size: 20),
                    ),
                ],
              ),
            ),
          ],
        ),
        generateSection(
          title: appLocalizations.customOverlayNameLabel,
          footer: appLocalizations.customOverlayNameHint,
          items: [
            DecorationListItem(
              contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              title: TextField(
                controller: _nameController,
                autocorrect: false,
                maxLines: 1,
                decoration: InputDecoration.collapsed(
                  hintText: appLocalizations.customOverlayNameHint,
                ),
              ),
              trailing: _nameController.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: appLocalizations.remove,
                      onPressed: () => setState(_nameController.clear),
                      icon: const GlyphIcon(AppGlyphs.close, size: 20),
                    ),
            ),
          ],
        ),
        generateSection(
          title: appLocalizations.customOverlayDialerLabel,
          footer: appLocalizations.customOverlayDialerHint,
          items: [
            DecorationListItem(
              contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              title: TextField(
                controller: _dialerController,
                autocorrect: false,
                maxLines: 1,
                decoration: InputDecoration.collapsed(
                  hintText: appLocalizations.customOverlayDialerDirect,
                ),
                onChanged: (_) => setState(() {}),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: appLocalizations.customOverlayPasteClipboard,
                    onPressed: () => unawaited(_pasteInto(_dialerController)),
                    icon: const GlyphIcon(AppGlyphs.paste, size: 20),
                  ),
                  if (_dialerController.text.isNotEmpty)
                    IconButton(
                      tooltip: appLocalizations.remove,
                      onPressed: () => setState(_dialerController.clear),
                      icon: const GlyphIcon(AppGlyphs.close, size: 20),
                    ),
                ],
              ),
            ),
            ListItem(
              title: Text(appLocalizations.customOverlayInjectGroups),
              trailing: Switch(
                value: _injectIntoGroups,
                onChanged: (value) => setState(() => _injectIntoGroups = value),
              ),
              onTap: () =>
                  setState(() => _injectIntoGroups = !_injectIntoGroups),
            ),
          ],
        ),
        if (_isEditing && config.nodes.length > 1 && existingIndex >= 0)
          generateSection(
            items: [
              if (existingIndex > 0)
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.arrowUp),
                  title: Text(appLocalizations.customOverlayMoveUp),
                  onTap: () => unawaited(_handleMove(-1)),
                ),
              if (existingIndex < config.nodes.length - 1)
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.arrowDown),
                  title: Text(appLocalizations.customOverlayMoveDown),
                  onTap: () => unawaited(_handleMove(1)),
                ),
            ],
          ),
        if (suggestions.isNotEmpty)
          generateSection(
            title: appLocalizations.customOverlayDialerPick,
            last: true,
            items: [
              for (final name in suggestions.take(20))
                ListItem(
                  title: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: _dialerController.text.trim() == name
                      ? GlyphIcon(
                          AppGlyphs.check,
                          color: context.colorScheme.primary,
                        )
                      : null,
                  onTap: () => setState(() => _dialerController.text = name),
                ),
            ],
          ),
      ],
    );
  }
}

class _OverlayRulesView extends ConsumerWidget {
  const _OverlayRulesView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final stunMode = ref.watch(
      customOverlayProvider.select((state) => state.stunMode),
    );
    final antiLeakRules = overlayAntiLeakRules(stunMode);
    final fallbackRules = [...overlayCnDirectRules, ...overlayFallbackRules()];
    final allRules = [
      ...antiLeakRules,
      ...overlayServiceGroupRules,
      ...fallbackRules,
    ];
    final monoStyle = AppTextStyle.footnote
        .of(context)
        .copyWith(fontFamily: FontFamily.jetBrainsMono.value);

    Widget buildRuleRow(String rule) {
      return ListItem(
        title: Text(rule, style: monoStyle),
        minVerticalPadding: 10,
      );
    }

    return Scaffold(
      title: appLocalizations.customOverlayViewRules,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.copy,
          tooltip: appLocalizations.copy,
          onPressed: () {
            unawaited(
              Clipboard.setData(ClipboardData(text: allRules.join('\n'))),
            );
            dialogs.showBanner(
              appLocalizations.customOverlayRulesCopied,
              level: BannerLevel.success,
            );
          },
        ),
      ],
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        children: [
          generateSection(
            title: appLocalizations.customOverlayAntiLeakSection,
            items: [for (final rule in antiLeakRules) buildRuleRow(rule)],
          ),
          generateSection(
            title: appLocalizations.customOverlayBuiltInGroups,
            items: [
              for (final rule in overlayServiceGroupRules) buildRuleRow(rule),
              for (final rule in fallbackRules) buildRuleRow(rule),
            ],
            last: true,
          ),
        ],
      ),
    );
  }
}
