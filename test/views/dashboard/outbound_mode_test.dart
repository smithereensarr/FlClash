import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/widgets/outbound_mode.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/glyph_finders.dart';
import '../../helpers/host_scaffold.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    double width = 360,
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: HostScaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: MediaQuery.withClampedTextScaling(
                  minScaleFactor: textScale,
                  maxScaleFactor: textScale,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('outbound mode card locks to rule mode and hides global/direct', (
    tester,
  ) async {
    await pump(tester, const OutboundModeCard());
    final l = currentAppLocalizations;

    expect(find.byGlyph(AppGlyphs.rules), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.lock), findsOneWidget);
    expect(find.textContaining(Mode.rule.label), findsOneWidget);
    expect(find.textContaining(l.claudeGuardModeLocked), findsOneWidget);
    expect(find.text(Mode.global.label), findsNothing);
    expect(find.text(Mode.direct.label), findsNothing);
  });

  testWidgets('outbound mode bar stays locked to rule mode on desktop', (
    tester,
  ) async {
    await pump(
      tester,
      const DashboardDensityScope(
        density: DashboardDensity.standard,
        scale: 1,
        child: SizedBox(height: 64, child: OutboundModeBar()),
      ),
      width: 600,
    );

    expect(find.text(Mode.rule.label), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.lock), findsOneWidget);
    expect(find.text(Mode.global.label), findsNothing);
    expect(find.text(Mode.direct.label), findsNothing);
    expect(container.read(patchClashConfigProvider).mode, Mode.rule);
  });

  testWidgets('large text on a narrow phone still fits', (tester) async {
    await pump(tester, const OutboundModeCard(), width: 300, textScale: 1.4);

    expect(tester.takeException(), isNull);
  });
}
