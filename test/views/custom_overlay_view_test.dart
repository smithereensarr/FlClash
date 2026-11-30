import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_card.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_config.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_provider.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_view.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/host_scaffold.dart';
import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandler extends Mock implements CoreHandlerInterface {}

const _sampleProxy = <String, dynamic>{
  'name': 'US Home',
  'type': 'socks5',
  'server': '198.51.100.10',
  'port': 1080,
  'udp': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockCoreHandler handler;
  late ProviderContainer container;

  setUp(() async {
    await mockPreferences();
    handler = _MockCoreHandler();
    when(() => handler.validateProxies(any())).thenAnswer((_) async => {});
    when(() => handler.decodeShareLinks(any())).thenAnswer(
      (_) async => [
        [_sampleProxy],
      ],
    );
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(handler)),
      ],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1000, 900);
  });

  tearDown(() => container.dispose());

  Future<void> pumpWidget(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(child: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('adds, toggles, edits, switches STUN mode, and views rules', (
    tester,
  ) async {
    await pumpWidget(tester, const CustomOverlayView());
    final l = currentAppLocalizations;

    expect(find.text(l.customOverlayEmptyNodes), findsOneWidget);

    await tester.tap(find.byTooltip(l.customOverlayAddNode));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(
      fields.at(0),
      'socks5://user:pass@198.51.100.10:1080#US%20Home',
    );
    await tester.enterText(fields.at(1), 'US Home');
    await tester.tap(find.widgetWithText(TextButton, l.save));
    await tester.pumpAndSettle();

    expect(container.read(customOverlayProvider).nodes, hasLength(1));
    expect(find.text('US Home'), findsOneWidget);
    expect(find.text('SOCKS5 · 198.51.100.10:1080'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(container.read(customOverlayProvider).nodes.single.enabled, isFalse);

    await tester.tap(find.text(l.customOverlayStunModeTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.customOverlayStunModeBlock).last);
    await tester.pumpAndSettle();
    expect(
      container.read(customOverlayProvider).stunMode,
      OverseasStunMode.block,
    );

    await tester.tap(find.text(l.customOverlayViewRules));
    await tester.pumpAndSettle();
    expect(find.text('DST-PORT,853,REJECT-DROP'), findsOneWidget);
    await tester.tap(find.byTooltip(l.copy));
    await tester.pumpAndSettle();
    await tester.tap(find.byGlyph(AppGlyphs.arrowBack));
    await tester.pumpAndSettle();

    await tester.tap(find.text('US Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l.delete));
    await tester.pumpAndSettle();

    expect(container.read(customOverlayProvider).nodes, isEmpty);
  });

  testWidgets(
    'CustomOverlayTile and CustomOverlayMenuEntry reflect active and warning states',
    (tester) async {
      await container.read(customOverlayProvider.notifier).addNodes([
        const CustomNodeEntry(
          id: 'n1',
          name: 'Landing',
          sourceType: CustomNodeSourceType.shareLink,
          source: 'socks5://198.51.100.10:1080#Landing',
          proxy: _sampleProxy,
          dialerProxy: 'MissingRelay',
        ),
      ]);
      container
          .read(customOverlayProfileOutboundsProvider.notifier)
          .updateOutbounds(const {'Proxy'});

      await pumpWidget(
        tester,
        const HostScaffold(
          body: Column(
            children: [
              SizedBox(
                width: 240,
                height: 64,
                child: DashboardDensityScope(
                  density: DashboardDensity.standard,
                  scale: 1,
                  child: CustomOverlayTile(),
                ),
              ),
              CustomOverlayMenuEntry(),
            ],
          ),
        ),
      );
      final l = currentAppLocalizations;

      expect(find.text(l.customOverlayShortTitle), findsOneWidget);
      expect(find.text(l.customOverlayTitle), findsOneWidget);
      expect(find.text(l.customOverlayWarningSummary(1)), findsNWidgets(2));
    },
  );
}
