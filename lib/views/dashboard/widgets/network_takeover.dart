import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_card.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_provider.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/shapes/shapes.dart';

import 'card.dart';

typedef _RowMetrics = ({
  EdgeInsets padding,
  double titleStart,
  double radius,
  double icon,
  bool subtitle,
});

const _RowMetrics _cardRowMetrics = (
  padding: EdgeInsets.fromLTRB(10, 10, 12, 10),
  titleStart: 14,
  radius: 20,
  icon: 38,
  subtitle: true,
);

_RowMetrics _tileMetricsOf(DashboardDensity density) => density.isCompact
    ? (
        padding: const EdgeInsets.fromLTRB(10, 0, 12, 0),
        titleStart: dashboardCardPadding(density).left,
        radius: dashboardCardRadius(density),
        icon: 36,
        subtitle: false,
      )
    : (
        padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
        titleStart: dashboardCardPadding(density).left,
        radius: dashboardCardRadius(density),
        icon: 40,
        subtitle: true,
      );

enum TakeoverSwitch { tun }

class _TunStatusRow extends ConsumerWidget {
  const _TunStatusRow({required this.metrics, this.color});

  final _RowMetrics metrics;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final active = ref.watch(effectiveTunEnabledProvider);
    final glyphSize = metrics.icon * 0.5;
    return DashboardBlock(
      radius: metrics.radius,
      color: color,
      padding: metrics.padding,
      semanticLabel: appLocalizations.tun,
      onTap: active
          ? null
          : () {
              unawaited(
                ref.read(setupActionProvider.notifier).retryTunAuthorization(),
              );
            },
      child: Row(
        spacing: 10,
        children: [
          ShapeBadge(
            shape: active ? MaterialShapes.cookie6Sided : MaterialShapes.circle,
            color: active ? colorScheme.primary : colorScheme.errorContainer,
            size: metrics.icon,
            child: GlyphIcon(
              AppGlyphs.vpn,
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
                  appLocalizations.tun,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashboardText.rowTitle(context),
                ),
                if (metrics.subtitle)
                  Text(
                    active
                        ? appLocalizations.customOverlayTunEnforced
                        : appLocalizations.customOverlayTunAuthorize,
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
            active ? AppGlyphs.lock : AppGlyphs.chevronForward,
            size: 16,
            color: active ? colorScheme.onSurfaceVariant : colorScheme.error,
          ),
        ],
      ),
    );
  }
}

class NetworkTakeoverCard extends StatelessWidget {
  const NetworkTakeoverCard({super.key});

  @override
  Widget build(BuildContext context) {
    const metrics = _cardRowMetrics;
    final appLocalizations = context.appLocalizations;
    return DashboardCard(
      semanticLabel: appLocalizations.networkTakeover,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DashboardCardHeader(
            glyph: AppGlyphs.vpn,
            title: appLocalizations.networkTakeover,
          ),
          const SizedBox(height: 12),
          Column(
            spacing: 8,
            children: [
              CustomOverlayDashboardRow(
                padding: metrics.padding,
                radius: metrics.radius,
                iconSize: metrics.icon,
                showSubtitle: metrics.subtitle,
              ),
              const _TunStatusRow(metrics: metrics),
            ],
          ),
        ],
      ),
    );
  }
}

class NetworkTakeoverTile extends StatelessWidget {
  const NetworkTakeoverTile(this.kind, {super.key});

  final TakeoverSwitch kind;

  @override
  Widget build(BuildContext context) {
    final metrics = _tileMetricsOf(DashboardDensityScope.of(context));
    return DashboardCard(
      padding: EdgeInsets.zero,
      child: _TunStatusRow(metrics: metrics, color: Colors.transparent),
    );
  }
}

class VpnTile extends ConsumerWidget {
  const VpnTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final metrics = _tileMetricsOf(DashboardDensityScope.of(context));
    final enabled = !ref.watch(safeModeProvider);
    final glyphSize = metrics.icon * 0.5;
    return DashboardCard(
      padding: EdgeInsets.zero,
      child: DashboardBlock(
        radius: metrics.radius,
        color: Colors.transparent,
        padding: metrics.padding,
        semanticLabel: 'VPN',
        child: Row(
          spacing: 10,
          children: [
            ShapeBadge(
              shape: enabled
                  ? MaterialShapes.cookie6Sided
                  : MaterialShapes.circle,
              color: enabled ? colorScheme.primary : colorScheme.errorContainer,
              size: metrics.icon,
              child: GlyphIcon(
                AppGlyphs.vpn,
                size: glyphSize,
                color: enabled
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
                    'VPN',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashboardText.rowTitle(context),
                  ),
                  if (metrics.subtitle)
                    Text(
                      enabled
                          ? appLocalizations.customOverlayVpnEnforced
                          : appLocalizations.disabled,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DashboardText.label(context),
                    ),
                ],
              ),
            ),
            GlyphIcon(
              AppGlyphs.lock,
              size: 16,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class VpnCard extends ConsumerWidget {
  const VpnCard({super.key});

  static const _iconSize = 48.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final colors = DashboardColors.of(context);
    final enabled = !ref.watch(safeModeProvider);
    return DashboardCard(
      semanticLabel: 'VPN',
      padding: dashboardCardPadding(
        DashboardDensityScope.of(context),
      ).copyWith(top: 16, bottom: 16),
      child: Row(
        spacing: 14,
        children: [
          ShapeBadge(
            shape: enabled
                ? MaterialShapes.cookie6Sided
                : MaterialShapes.circle,
            color: enabled ? colorScheme.primary : colors.tone,
            size: _iconSize,
            child: GlyphIcon(
              AppGlyphs.vpn,
              size: 22,
              color: enabled
                  ? colorScheme.onPrimary
                  : colorScheme.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'VPN',
                  style: AppTextStyle.callout.of(context, emphasized: true),
                ),
                Text(
                  enabled
                      ? appLocalizations.customOverlayVpnEnforced
                      : appLocalizations.disabled,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          GlyphIcon(
            AppGlyphs.lock,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}
