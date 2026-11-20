import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'claude_guard_config.dart';
import 'claude_guard_provider.dart';
import 'claude_guard_rules.dart';

String claudeGuardStatusLabel(AppLocalizations l, ClaudeGuardRuntime runtime) =>
    runtime.isActive ? l.claudeGuardActive : l.claudeGuardBlocked;

String claudeGuardReasonLabel(
  AppLocalizations l,
  ClaudeGuardRuntime runtime,
) => switch (runtime.status) {
  ClaudeGuardStatus.active => l.claudeGuardActive,
  ClaudeGuardStatus.blockedNoNode => l.claudeGuardReasonNoNode,
  ClaudeGuardStatus.blockedInvalidNode => l.claudeGuardReasonInvalidNode,
  ClaudeGuardStatus.blockedDialerInvalid => l.claudeGuardReasonDialerInvalid,
  ClaudeGuardStatus.blockedDialerMissing => l.claudeGuardReasonDialerMissing,
  ClaudeGuardStatus.blockedTunInactive => l.claudeGuardReasonTunInactive,
};

String claudeGuardStatusDescription(
  AppLocalizations l,
  ClaudeGuardRuntime runtime,
) => switch (runtime.status) {
  ClaudeGuardStatus.active => l.claudeGuardActiveDesc,
  ClaudeGuardStatus.blockedNoNode => l.claudeGuardBlockedNoNode,
  ClaudeGuardStatus.blockedInvalidNode => l.claudeGuardBlockedInvalidNode,
  ClaudeGuardStatus.blockedDialerInvalid => l.claudeGuardBlockedDialerInvalid,
  ClaudeGuardStatus.blockedDialerMissing => l.claudeGuardBlockedDialerMissing(
    runtime.missingDialerName ?? '',
  ),
  ClaudeGuardStatus.blockedTunInactive => l.claudeGuardBlockedTunInactive,
};

String claudeGuardDialerSubtitle(AppLocalizations l, ClaudeGuardConfig config) {
  if (!config.hasDialerProxy) {
    return l.claudeGuardDialerDirect;
  }
  if (config.isDialerShareLink) {
    final summary = config.dialerDisplaySummary ?? config.dialerProxy.trim();
    return l.claudeGuardDialerLinkSummary(summary);
  }
  return l.claudeGuardDialerOutboundSummary(config.dialerProxy.trim());
}

Future<void> openClaudeGuardView(BuildContext context) async {
  await showNestedExtend<void>(
    context,
    props: const ExtendProps(forceFull: true),
    builder: (_) => const ClaudeGuardView(),
  );
}

class ClaudeGuardView extends ConsumerWidget {
  const ClaudeGuardView({super.key, this.showMacOSControls});

  final bool? showMacOSControls;

  Future<void> _openEditor(
    BuildContext context, {
    bool focusDialer = false,
  }) async {
    final saved = await showFormSheet<bool>(
      context: context,
      builder: (_) => _ClaudeGuardNodeForm(focusDialer: focusDialer),
    );
    if (saved == true && context.mounted) {
      dialogs.showBanner(
        context.appLocalizations.claudeGuardSaveAndApply,
        level: BannerLevel.success,
      );
    }
  }

  Future<void> _handleLaunchClaude(
    BuildContext context,
    WidgetRef ref, {
    String? blockerLabel,
  }) async {
    final outcome = await ref
        .read(claudeDesktopGuardProvider.notifier)
        .launchClaudeDesktop();
    if (!context.mounted) {
      return;
    }
    final message = claudeGuardLaunchFailureMessage(
      context.appLocalizations,
      outcome,
      blockerLabel: blockerLabel,
    );
    if (message != null) {
      dialogs.showBanner(message, level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final config = ref.watch(claudeGuardProvider);
    final runtime = ref.watch(claudeGuardRuntimeProvider);
    final safeMode = ref.watch(safeModeProvider);
    final macOSControls = showMacOSControls ?? (system.isMacOS && !safeMode);
    final canLaunch = macOSControls && ref.watch(claudeGuardCanLaunchProvider);
    final desktopState = macOSControls
        ? ref.watch(claudeDesktopGuardProvider)
        : const ClaudeDesktopGuardState();
    final launchBlocker = !macOSControls || canLaunch
        ? null
        : claudeGuardLaunchBlockerLabel(
            appLocalizations,
            coreStatus: ref.watch(coreStatusProvider),
            isRunning: ref.watch(isStartProvider),
            suspended: ref.watch(suspendProvider),
            runtime: runtime,
          );
    final pinnedCount = claudeGuardPinnedRules(runtime).length;
    final nodeSubtitle =
        config.nodeDisplaySummary ??
        (config.hasNodeLink
            ? config.nodeLink.trim()
            : appLocalizations.claudeGuardNodeNotSet);
    final nodeInvalid = !config.hasNodeLink || config.parsedProxy == null;
    final dialerInvalid =
        runtime.status == ClaudeGuardStatus.blockedDialerInvalid ||
        runtime.status == ClaudeGuardStatus.blockedDialerMissing;

    return BaseScaffold(
      title: appLocalizations.claudeGuard,
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        children: [
          _ClaudeGuardStatusBanner(
            runtime: runtime,
            showLaunchButton: macOSControls,
            canLaunch: canLaunch,
            launching: desktopState.launching,
            onLaunchClaude: macOSControls
                ? () => _handleLaunchClaude(
                    context,
                    ref,
                    blockerLabel: launchBlocker,
                  )
                : null,
            onAuthorizeTun:
                system.isDesktop &&
                    runtime.status == ClaudeGuardStatus.blockedTunInactive
                ? () {
                    unawaited(
                      ref
                          .read(setupActionProvider.notifier)
                          .retryTunAuthorization(),
                    );
                  }
                : null,
          ),
          if (macOSControls)
            generateSection(
              title: appLocalizations.claudeGuardLaunchSection,
              footer: canLaunch
                  ? appLocalizations.claudeGuardLaunchHintReady
                  : launchBlocker,
              items: [
                ConfigToggleItem(
                  leading: GlyphIcon(
                    config.launchLockEnabled
                        ? AppGlyphs.lock
                        : AppGlyphs.lockOpen,
                  ),
                  selector: claudeGuardProvider.select(
                    (state) => state.launchLockEnabled,
                  ),
                  title: (l) => l.claudeGuardLaunchLock,
                  subtitle: (l) => l.claudeGuardLaunchLockDesc,
                  onChanged: (ref, value) {
                    unawaited(
                      ref
                          .read(claudeGuardProvider.notifier)
                          .setLaunchLockEnabled(value),
                    );
                  },
                ),
              ],
            ),
          generateSection(
            title: appLocalizations.claudeGuardNode,
            footer: appLocalizations.claudeGuardNodeHint,
            items: [
              ListItem(
                leading: const GlyphIcon(AppGlyphs.link),
                title: Text(appLocalizations.claudeGuardNodeLink),
                subtitle: Text(
                  nodeSubtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: nodeInvalid
                      ? AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: colorScheme.error)
                      : null,
                ),
                trailing: const GlyphIcon(AppGlyphs.chevronForward),
                onTap: () => _openEditor(context),
              ),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.proxies),
                title: Text(appLocalizations.claudeGuardDialerProxy),
                subtitle: Text(
                  claudeGuardDialerSubtitle(appLocalizations, config),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: dialerInvalid
                      ? AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: colorScheme.error)
                      : null,
                ),
                trailing: const GlyphIcon(AppGlyphs.chevronForward),
                onTap: () => _openEditor(context, focusDialer: true),
              ),
            ],
          ),
          generateSection(
            title: appLocalizations.claudeGuardProtectionSummary,
            footer:
                '${appLocalizations.claudeGuardTunEnforced} · '
                '${appLocalizations.claudeGuardModeLocked}',
            items: [
              ListItem.open(
                leading: const GlyphIcon(AppGlyphs.rules),
                title: Text(appLocalizations.claudeGuardPinnedRules),
                subtitle: Text(
                  appLocalizations.claudeGuardPinnedRulesCount(pinnedCount),
                ),
                widget: const _ClaudeGuardRulesView(),
              ),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.dns),
                title: Text(appLocalizations.claudeGuardDnsPolicy),
                subtitle: Text(appLocalizations.claudeGuardDnsPolicyDesc),
              ),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.lock),
                title: Text(appLocalizations.claudeGuardWebRtcPolicy),
                subtitle: Text(appLocalizations.claudeGuardWebRtcPolicyDesc),
              ),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.target),
                title: Text(appLocalizations.claudeGuardFallbackPolicy),
                subtitle: Text(appLocalizations.claudeGuardFallbackPolicyDesc),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ClaudeGuardStatusBanner extends StatelessWidget {
  const _ClaudeGuardStatusBanner({
    required this.runtime,
    this.showLaunchButton = false,
    this.canLaunch = false,
    this.launching = false,
    this.onLaunchClaude,
    this.onAuthorizeTun,
  });

  final ClaudeGuardRuntime runtime;
  final bool showLaunchButton;
  final bool canLaunch;
  final bool launching;
  final VoidCallback? onLaunchClaude;
  final VoidCallback? onAuthorizeTun;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final active = runtime.isActive;
    final accent = active ? colorScheme.primary : colorScheme.error;
    final fill = active
        ? context.raisedSurfaceLevel.colorOf(colorScheme)
        : colorScheme.errorContainer;
    final titleColor = active
        ? colorScheme.onSurface
        : colorScheme.onErrorContainer;
    final bodyColor = active
        ? colorScheme.onSurfaceVariant
        : colorScheme.onErrorContainer;
    final hasActions = showLaunchButton || onAuthorizeTun != null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: ShapeDecoration(color: fill, shape: AppShape.xl),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: GlyphIcon(
              active ? AppGlyphs.verified : AppGlyphs.block,
              color: accent,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  '${appLocalizations.claudeGuard} · '
                  '${claudeGuardStatusLabel(appLocalizations, runtime)}',
                  style: AppTextStyle.headline
                      .of(context)
                      .copyWith(color: titleColor),
                ),
                Text(
                  claudeGuardStatusDescription(appLocalizations, runtime),
                  style: AppTextStyle.subheadline
                      .of(context)
                      .copyWith(color: bodyColor),
                ),
                if (hasActions)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (onAuthorizeTun case final onAuthorize?)
                          FilledButton(
                            onPressed: onAuthorize,
                            child: Text(
                              appLocalizations.claudeGuardTunAuthorize,
                            ),
                          ),
                        if (showLaunchButton)
                          FilledButton.icon(
                            onPressed: canLaunch && !launching
                                ? onLaunchClaude
                                : null,
                            icon: const GlyphIcon(
                              AppGlyphs.openExternal,
                              size: 16,
                              fill: 1,
                            ),
                            label: Text(
                              launching
                                  ? appLocalizations.claudeGuardLaunchingClaude
                                  : appLocalizations.claudeGuardLaunchClaude,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ClaudeGuardNodeForm extends ConsumerStatefulWidget {
  const _ClaudeGuardNodeForm({this.focusDialer = false});

  final bool focusDialer;

  @override
  ConsumerState<_ClaudeGuardNodeForm> createState() =>
      _ClaudeGuardNodeFormState();
}

class _ClaudeGuardNodeFormState extends ConsumerState<_ClaudeGuardNodeForm> {
  late final TextEditingController _nodeController;
  late final TextEditingController _dialerController;
  final _nodeFocus = FocusNode();
  final _dialerFocus = FocusNode();
  bool _saving = false;
  String? _error;
  bool _nodeInvalid = false;
  bool _dialerInvalid = false;

  @override
  void initState() {
    super.initState();
    final config = ref.read(claudeGuardProvider);
    _nodeController = TextEditingController(text: config.nodeLink);
    _dialerController = TextEditingController(text: config.dialerProxy);
  }

  @override
  void dispose() {
    _nodeController.dispose();
    _dialerController.dispose();
    _nodeFocus.dispose();
    _dialerFocus.dispose();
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
      _nodeInvalid = false;
      _dialerInvalid = false;
    });
  }

  Future<void> _handleSave() async {
    if (_saving) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _nodeInvalid = false;
      _dialerInvalid = false;
    });
    final outcome = await ref
        .read(claudeGuardProvider.notifier)
        .save(
          nodeLink: _nodeController.text,
          dialerProxy: _dialerController.text,
        );
    if (!mounted) {
      return;
    }
    if (!outcome.ok) {
      setState(() {
        _saving = false;
        _nodeInvalid = outcome.nodeError != null;
        _dialerInvalid = outcome.dialerError != null;
        _error = outcome.nodeError ?? outcome.dialerError;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final outbounds = ref.watch(claudeGuardAvailableOutboundsProvider).toList()
      ..sort();
    return FormPage(
      title: appLocalizations.claudeGuardNode,
      saving: _saving,
      error: _error,
      onSave: _handleSave,
      children: [
        generateSection(
          title: appLocalizations.claudeGuardNodeLink,
          footer: appLocalizations.claudeGuardNodeHint,
          items: [
            DecorationListItem(
              invalid: _nodeInvalid,
              contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              title: TextField(
                controller: _nodeController,
                focusNode: _nodeFocus,
                autofocus: !widget.focusDialer,
                autocorrect: false,
                minLines: 2,
                maxLines: null,
                decoration: InputDecoration.collapsed(
                  hintText: appLocalizations.claudeGuardNodeHint,
                ),
                onChanged: (_) {
                  if (_nodeInvalid || _error != null) {
                    setState(() {
                      _nodeInvalid = false;
                      _error = null;
                    });
                  }
                },
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: appLocalizations.paste,
                    onPressed: () => _pasteInto(_nodeController),
                    icon: const GlyphIcon(AppGlyphs.paste, size: 20),
                  ),
                  if (_nodeController.text.isNotEmpty)
                    IconButton(
                      tooltip: appLocalizations.claudeGuardClear,
                      onPressed: () {
                        setState(() {
                          _nodeController.clear();
                          _nodeInvalid = false;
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
          title: appLocalizations.claudeGuardDialerProxy,
          footer: appLocalizations.claudeGuardDialerHint,
          items: [
            DecorationListItem(
              invalid: _dialerInvalid,
              contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              title: TextField(
                controller: _dialerController,
                focusNode: _dialerFocus,
                autofocus: widget.focusDialer,
                autocorrect: false,
                minLines: 1,
                maxLines: null,
                decoration: InputDecoration.collapsed(
                  hintText: appLocalizations.claudeGuardDialerDirect,
                ),
                onChanged: (_) {
                  if (_dialerInvalid || _error != null) {
                    setState(() {
                      _dialerInvalid = false;
                      _error = null;
                    });
                  }
                },
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: appLocalizations.paste,
                    onPressed: () => _pasteInto(_dialerController),
                    icon: const GlyphIcon(AppGlyphs.paste, size: 20),
                  ),
                  if (_dialerController.text.isNotEmpty)
                    IconButton(
                      tooltip: appLocalizations.claudeGuardClear,
                      onPressed: () {
                        setState(() {
                          _dialerController.clear();
                          _dialerInvalid = false;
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
        if (outbounds.isNotEmpty)
          generateSection(
            title: appLocalizations.claudeGuardDialerPickerTitle,
            items: [
              for (final name in outbounds)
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
                  onTap: () {
                    setState(() {
                      _dialerController.text = name;
                      _dialerInvalid = false;
                      _error = null;
                    });
                  },
                ),
            ],
          ),
      ],
    );
  }
}

class _ClaudeGuardRulesView extends ConsumerWidget {
  const _ClaudeGuardRulesView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final runtime = ref.watch(claudeGuardRuntimeProvider);
    final claudeRules = claudeGuardClaudeRoutingRules(runtime);
    final antiLeakRules = claudeGuardQuicAndWebRtcRules(runtime);
    final fallbackRules = [
      ...claudeGuardCnDirectRules,
      ...claudeGuardFallbackRules(runtime),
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

    return BaseScaffold(
      title: appLocalizations.claudeGuardPinnedRules,
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        children: [
          generateSection(
            title: appLocalizations.claudeGuardRulesSectionClaude,
            items: [for (final rule in claudeRules) buildRuleRow(rule)],
          ),
          generateSection(
            title: appLocalizations.claudeGuardRulesSectionAntiLeak,
            items: [for (final rule in antiLeakRules) buildRuleRow(rule)],
          ),
          generateSection(
            title: appLocalizations.claudeGuardRulesSectionServices,
            items: [
              for (final rule in claudeGuardServiceGroupRules)
                buildRuleRow(rule),
            ],
          ),
          generateSection(
            title: appLocalizations.claudeGuardRulesSectionFallback,
            items: [for (final rule in fallbackRules) buildRuleRow(rule)],
          ),
        ],
      ),
    );
  }
}
