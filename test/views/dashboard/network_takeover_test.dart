import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/widgets/network_takeover.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/host_scaffold.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(400, 800);
  });

  tearDown(() => container.dispose());

  Future<void> pumpCard(WidgetTester tester, Widget card) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: HostScaffold(body: ListView(children: [card])),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'network takeover card shows Claude Guard and TUN without system proxy',
    (tester) async {
      await pumpCard(tester, const NetworkTakeoverCard());
      final l = currentAppLocalizations;

      expect(find.text(l.claudeGuard), findsOneWidget);
      expect(find.text(l.tun), findsOneWidget);
      expect(find.text(l.systemProxy), findsNothing);
      expect(find.text(l.claudeGuardTunAuthorize), findsOneWidget);
    },
  );

  testWidgets('TUN status reflects authorized state', (tester) async {
    container.read(authorizedTunEnableProvider.notifier).value =
        TunAuthorizationState.authorized;
    await pumpCard(tester, const NetworkTakeoverCard());
    final l = currentAppLocalizations;

    expect(find.text(l.claudeGuardTunEnforced), findsOneWidget);
  });

  testWidgets('TUN tile and VPN card render cleanly without toggles', (
    tester,
  ) async {
    await pumpCard(
      tester,
      const Column(
        children: [
          SizedBox(
            height: 64,
            child: DashboardDensityScope(
              density: DashboardDensity.standard,
              scale: 1,
              child: NetworkTakeoverTile(TakeoverSwitch.tun),
            ),
          ),
          SizedBox(height: 12),
          VpnCard(),
        ],
      ),
    );
    final l = currentAppLocalizations;

    expect(find.text(l.tun), findsOneWidget);
    expect(find.text('VPN'), findsOneWidget);
    expect(find.text(l.claudeGuardTunEnforced), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
