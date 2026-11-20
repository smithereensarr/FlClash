import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/views/dashboard/widgets/card.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/shapes/shapes.dart';

import 'claude_guard_provider.dart';
import 'claude_guard_view.dart';

class ClaudeGuardTile extends ConsumerWidget {
  const ClaudeGuardTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = DashboardDensityScope.of(context);
    final compact = density.isCompact;
    final padding = compact
        ? const EdgeInsets.fromLTRB(10, 0, 12, 0)
        : const EdgeInsets.fromLTRB(12, 0, 16, 0);
    final radius = dashboardCardRadius(density);
    final iconSize = compact ? 36.0 : 40.0;
    return DashboardCard(
      padding: EdgeInsets.zero,
      child: ClaudeGuardDashboardRow(
        padding: padding,
        radius: radius,
        iconSize: iconSize,
        showSubtitle: !compact,
        color: Colors.transparent,
      ),
    );
  }
}

class ClaudeGuardDashboardRow extends ConsumerWidget {
  const ClaudeGuardDashboardRow({
    super.key,
    required this.padding,
    required this.radius,
    required this.iconSize,
    this.showSubtitle = true,
    this.color,
  });

  final EdgeInsets padding;
  final double radius;
  final double iconSize;
  final bool showSubtitle;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final runtime = ref.watch(claudeGuardRuntimeProvider);
    final active = runtime.isActive;
    final glyphSize = iconSize * 0.5;
    final subtitle = active
        ? appLocalizations.claudeGuardActive
        : claudeGuardReasonLabel(appLocalizations, runtime);

    return DashboardBlock(
      radius: radius,
      color: color,
      padding: padding,
      semanticLabel: appLocalizations.claudeGuard,
      onTap: () => openClaudeGuardView(context),
      child: Row(
        spacing: 10,
        children: [
          ShapeBadge(
            shape: active ? MaterialShapes.cookie6Sided : MaterialShapes.circle,
            color: active ? colorScheme.primary : colorScheme.errorContainer,
            size: iconSize,
            child: GlyphIcon(
              active ? AppGlyphs.verified : AppGlyphs.block,
              size: glyphSize,
              color: active
                  ? colorScheme.onPrimary
                  : colorScheme.onErrorContainer,
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  appLocalizations.claudeGuard,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashboardText.rowTitle(context),
                ),
                if (showSubtitle)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashboardText.label(
                      context,
                    ).copyWith(color: active ? null : colorScheme.error),
                  ),
              ],
            ),
          ),
          GlyphIcon(
            AppGlyphs.chevronForward,
            size: 16,
            color: colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class ClaudeGuardMenuEntry extends ConsumerWidget {
  const ClaudeGuardMenuEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final runtime = ref.watch(claudeGuardRuntimeProvider);
    final active = runtime.isActive;
    return ListItem.open(
      leading: GlyphIcon(
        active ? AppGlyphs.verified : AppGlyphs.block,
        color: active ? colorScheme.primary : colorScheme.error,
      ),
      title: Text(appLocalizations.claudeGuard),
      subtitle: Text(
        active
            ? appLocalizations.claudeGuardActive
            : claudeGuardReasonLabel(appLocalizations, runtime),
        style: active
            ? null
            : AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: colorScheme.error),
      ),
      widget: const ClaudeGuardView(),
    );
  }
}
