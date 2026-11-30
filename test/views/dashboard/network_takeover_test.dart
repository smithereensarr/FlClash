import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_card.dart';
import 'package:fl_clash/providers/action.dart';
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

class _RecordingSetupAction extends SetupAction {
  var retryCalls = 0;

  @override
  Future<void> retryTunAuthorization() async {
    retryCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _RecordingSetupAction setupAction;

  setUp(() {
    setupAction = _RecordingSetupAction();
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        setupActionProvider.overrideWith(() => setupAction),
      ],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(400, 800);
  });

  tearDown(() => container.dispose());

  Future<void> pumpWidget(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: HostScaffold(body: ListView(children: [child])),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('NetworkTakeoverCard shows Custom Nodes and enforced TUN only', (
    tester,
  ) async {
    await pumpWidget(tester, const NetworkTakeoverCard());
    final l = currentAppLocalizations;

    expect(find.byType(CustomOverlayDashboardRow), findsOneWidget);
    expect(find.text(l.systemProxy), findsNothing);
    expect(find.text(l.tun), findsOneWidget);
    expect(find.text(l.customOverlayTunAuthorize), findsOneWidget);

    await tester.tap(find.text(l.tun));
    await tester.pumpAndSettle();
    expect(setupAction.retryCalls, 1);

    container.read(authorizedTunEnableProvider.notifier).value =
        TunAuthorizationState.authorized;
    await tester.pumpAndSettle();
    expect(find.text(l.customOverlayTunEnforced), findsOneWidget);
  });

  testWidgets('NetworkTakeoverTile renders TUN status cleanly', (tester) async {
    await pumpWidget(
      tester,
      const SizedBox(
        width: 240,
        height: 64,
        child: DashboardDensityScope(
          density: DashboardDensity.standard,
          scale: 1,
          child: NetworkTakeoverTile(TakeoverSwitch.tun),
        ),
      ),
    );
    final l = currentAppLocalizations;
    expect(find.text(l.tun), findsOneWidget);
    expect(find.text(l.customOverlayTunAuthorize), findsOneWidget);
  });

  testWidgets('VpnCard and VpnTile show enforced VPN without toggle switch', (
    tester,
  ) async {
    await pumpWidget(
      tester,
      const Column(
        children: [
          VpnCard(),
          SizedBox(
            width: 300,
            height: 64,
            child: DashboardDensityScope(
              density: DashboardDensity.standard,
              scale: 1,
              child: VpnTile(),
            ),
          ),
        ],
      ),
    );
    final l = currentAppLocalizations;
    expect(find.text('VPN'), findsNWidgets(2));
    expect(find.text(l.customOverlayVpnEnforced), findsNWidgets(2));
  });
}
