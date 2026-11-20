import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/claude_guard/claude_guard.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/host_scaffold.dart';
import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandler extends Mock implements CoreHandlerInterface {}

class _RecordingSetupAction extends SetupAction {
  int applyDebounceCalls = 0;
  int retryTunAuthCalls = 0;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applyDebounceCalls++;
  }

  @override
  Future<void> retryTunAuthorization() async {
    retryTunAuthCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _MockCoreHandler fakeCore;
  late _RecordingSetupAction setupAction;

  setUp(() async {
    await mockPreferences();
    fakeCore = _MockCoreHandler();
    setupAction = _RecordingSetupAction();
    when(() => fakeCore.validateProxies(any())).thenAnswer((_) async => {});
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(fakeCore)),
        setupActionProvider.overrideWith(() => setupAction),
      ],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1200, 1000);
  });

  tearDown(() => container.dispose());

  Future<void> pumpView(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1200, 1000);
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

  testWidgets(
    'ClaudeGuardView shows blocked status until node and TUN are ready',
    (tester) async {
      container.read(authorizedTunEnableProvider.notifier).value =
          TunAuthorizationState.authorized;
      await pumpView(tester, const ClaudeGuardView());
      final l = currentAppLocalizations;

      expect(find.textContaining(l.claudeGuardBlocked), findsOneWidget);
      expect(find.text(l.claudeGuardBlockedNoNode), findsOneWidget);
      expect(find.text(l.claudeGuardNodeNotSet), findsOneWidget);
    },
  );

  testWidgets('ClaudeGuardView saves a socks5 node and switches to protected', (
    tester,
  ) async {
    container.read(authorizedTunEnableProvider.notifier).value =
        TunAuthorizationState.authorized;
    await pumpView(tester, const ClaudeGuardView());
    final l = currentAppLocalizations;

    await tester.tap(find.text(l.claudeGuardNodeLink));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'socks5://user:pass@1.2.3.4:1080#US',
    );
    await tester.tap(find.text(l.save));
    await tester.pumpAndSettle();

    expect(container.read(claudeGuardRuntimeProvider).isActive, isTrue);
    expect(setupAction.applyDebounceCalls, 1);
    expect(find.textContaining(l.claudeGuardActive), findsOneWidget);
    expect(find.text('SOCKS5 · 1.2.3.4:1080'), findsOneWidget);

    await tester.tap(find.text(l.claudeGuardPinnedRules));
    await tester.pumpAndSettle();
    expect(find.text(l.claudeGuardRulesSectionClaude), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text(l.claudeGuardRulesSectionAntiLeak),
      300,
    );
    expect(find.text(l.claudeGuardRulesSectionAntiLeak), findsOneWidget);
  });

  testWidgets(
    'ClaudeGuardView authorizes TUN via retryTunAuthorization when blocked',
    (tester) async {
      container.read(authorizedTunEnableProvider.notifier).value =
          TunAuthorizationState.unauthorized;
      await pumpView(tester, const ClaudeGuardView());
      final l = currentAppLocalizations;

      await tester.tap(find.text(l.claudeGuardTunAuthorize));
      await tester.pumpAndSettle();

      expect(setupAction.retryTunAuthCalls, 1);
    },
  );

  testWidgets('ClaudeGuardTile reflects live active and blocked status', (
    tester,
  ) async {
    await pumpView(
      tester,
      const HostScaffold(
        body: SizedBox(
          width: 240,
          height: 64,
          child: DashboardDensityScope(
            density: DashboardDensity.standard,
            scale: 1,
            child: ClaudeGuardTile(),
          ),
        ),
      ),
    );
    final l = currentAppLocalizations;

    expect(find.text(l.claudeGuard), findsOneWidget);
    expect(find.text(l.claudeGuardReasonTunInactive), findsOneWidget);

    container.read(authorizedTunEnableProvider.notifier).value =
        TunAuthorizationState.authorized;
    container
        .read(claudeGuardProvider.notifier)
        .load(
          const ClaudeGuardConfig(
            nodeLink: 'socks5://1.2.3.4:1080',
            parsedProxy: {
              'name': claudeGuardNodeName,
              'type': 'socks5',
              'server': '1.2.3.4',
              'port': 1080,
            },
          ),
        );
    await tester.pumpAndSettle();

    expect(find.text(l.claudeGuardActive), findsOneWidget);
  });

  testWidgets(
    'ClaudeGuardView macOS controls launch Claude and toggle launch lock',
    (tester) async {
      final host = _ViewTestMacOSHost();
      container.dispose();
      container = ProviderContainer(
        overrides: [
          safeModeProvider.overrideWithValue(false),
          claudeMacOSHostProvider.overrideWithValue(host),
          profilesProvider.overrideWith(TestProfiles.new),
          coreHandlerProvider.overrideWithValue(
            CoreController.scoped(fakeCore),
          ),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );
      globalState.container = container;
      container.read(viewSizeProvider.notifier).value = const Size(1200, 1000);

      await pumpView(tester, const ClaudeGuardView(showMacOSControls: true));
      final l = currentAppLocalizations;

      expect(find.text(l.claudeGuardLaunchClaude), findsOneWidget);
      expect(find.text(l.claudeGuardLaunchLock), findsOneWidget);
      expect(find.text(l.claudeGuardLaunchDisabledCore), findsOneWidget);

      await tester.tap(find.text(l.claudeGuardLaunchClaude));
      await tester.pumpAndSettle();
      expect(host.launchedApps, isEmpty);

      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      container.read(runTimeProvider.notifier).value = 1000;
      container.read(authorizedTunEnableProvider.notifier).value =
          TunAuthorizationState.authorized;
      container
          .read(claudeGuardProvider.notifier)
          .load(
            const ClaudeGuardConfig(
              nodeLink: 'socks5://1.2.3.4:1080',
              parsedProxy: {
                'name': claudeGuardNodeName,
                'type': 'socks5',
                'server': '1.2.3.4',
                'port': 1080,
              },
            ),
          );
      await tester.pumpAndSettle();

      expect(find.text(l.claudeGuardLaunchHintReady), findsOneWidget);
      await tester.tap(find.text(l.claudeGuardLaunchClaude));
      await tester.pumpAndSettle();
      expect(host.launchedApps, ['/Applications/Claude.app']);

      await tester.tap(find.text(l.claudeGuardLaunchLock));
      await tester.pumpAndSettle();
      expect(container.read(claudeGuardProvider).launchLockEnabled, isFalse);
      expect(
        host.unlockedPaths,
        contains('/Applications/Claude.app/Contents/MacOS/Claude'),
      );
    },
  );
}

class _ViewTestMacOSHost extends NoopClaudeMacOSHost {
  final List<String> launchedApps = <String>[];
  final List<String> unlockedPaths = <String>[];

  @override
  bool get isSupported => true;

  @override
  Future<String?> findDesktopAppPath() async => '/Applications/Claude.app';

  @override
  Future<List<String>> findDesktopExecutablePaths() async => const [
    '/Applications/Claude.app/Contents/MacOS/Claude',
  ];

  @override
  Future<bool> unlockExecutable(String path) async {
    unlockedPaths.add(path);
    return true;
  }

  @override
  Future<({bool ok, String? error})> openDesktopApp(String appPath) async {
    launchedApps.add(appPath);
    return (ok: true, error: null);
  }
}
