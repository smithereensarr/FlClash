import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/views/dashboard/widgets/card.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/shapes/shapes.dart';

import 'custom_overlay_provider.dart';
import 'custom_overlay_view.dart';

class CustomOverlayTile extends ConsumerWidget {
  const CustomOverlayTile({super.key});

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
      child: CustomOverlayDashboardRow(
        padding: padding,
        radius: radius,
        iconSize: iconSize,
        showSubtitle: !compact,
        color: Colors.transparent,
      ),
    );
  }
}

class CustomOverlayDashboardRow extends ConsumerWidget {
  const CustomOverlayDashboardRow({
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
    final config = ref.watch(customOverlayProvider);
    final runtime = ref.watch(customOverlayRuntimeProvider);
    final hasWarnings = runtime.hasWarnings;
    final glyphSize = iconSize * 0.5;
    final subtitle = customOverlaySummaryText(
      appLocalizations,
      config,
      runtime,
    );

    return DashboardBlock(
      radius: radius,
      color: color,
      padding: padding,
      semanticLabel: appLocalizations.customOverlayTitle,
      onTap: () => unawaited(openCustomOverlayView(context)),
      child: Row(
        spacing: 10,
        children: [
          ShapeBadge(
            shape: hasWarnings
                ? MaterialShapes.circle
                : MaterialShapes.cookie6Sided,
            color: hasWarnings
                ? colorScheme.errorContainer
                : colorScheme.primary,
            size: iconSize,
            child: GlyphIcon(
              hasWarnings ? AppGlyphs.warning : AppGlyphs.nodeGroup,
              size: glyphSize,
              color: hasWarnings
                  ? colorScheme.onErrorContainer
                  : colorScheme.onPrimary,
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  appLocalizations.customOverlayShortTitle,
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
                    ).copyWith(color: hasWarnings ? colorScheme.error : null),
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

class CustomOverlayMenuEntry extends ConsumerWidget {
  const CustomOverlayMenuEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final config = ref.watch(customOverlayProvider);
    final runtime = ref.watch(customOverlayRuntimeProvider);
    final hasWarnings = runtime.hasWarnings;
    final summary = customOverlaySummaryText(appLocalizations, config, runtime);
    return ListItem.open(
      leading: GlyphIcon(
        hasWarnings ? AppGlyphs.warning : AppGlyphs.nodeGroup,
        color: hasWarnings ? colorScheme.error : colorScheme.primary,
      ),
      title: Text(appLocalizations.customOverlayTitle),
      subtitle: Text(
        summary,
        style: hasWarnings
            ? AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: colorScheme.error)
            : null,
      ),
      widget: const CustomOverlayView(),
    );
  }
}
