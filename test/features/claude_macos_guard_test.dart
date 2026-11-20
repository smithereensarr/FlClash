import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/claude_guard/claude_guard.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/preferences.dart';

class _FakeMacOSHost implements ClaudeMacOSHost {
  @override
  bool isSupported = true;

  String? desktopAppPath = '/Applications/Claude.app';
  final Set<String> cliPaths = <String>{
    '/Users/tester/.local/share/claude/versions/2.1.50',
  };
  final Set<String> lockedPaths = <String>{};
  bool desktopRunning = false;
  bool cliRunning = false;
  bool unlockShouldFail = false;
  ({bool ok, String? error}) openResult = (ok: true, error: null);
  bool openStartsDesktop = true;

  int killCalls = 0;
  int killedTotal = 0;
  final List<String> launchedApps = <String>[];
  final List<({String title, String body})> notifications = [];
  final List<String> ops = <String>[];

  String? get desktopExecPath => desktopAppPath == null
      ? null
      : claudeDesktopExecutablePath(desktopAppPath!);

  @override
  Future<String?> findDesktopAppPath() async => desktopAppPath;

  @override
  Future<List<String>> findDesktopExecutablePaths() async => [?desktopExecPath];

  @override
  Future<List<String>> findCliExecutablePaths() async =>
      cliPaths.toList()..sort();

  @override
  Future<ClaudeProcessSnapshot> listClaudeProcesses() async {
    return ClaudeProcessSnapshot(
      desktopPids: desktopRunning ? const [2001, 2002] : const [],
      cliPids: cliRunning ? const [3001] : const [],
    );
  }

  @override
  Future<bool> isExecutableLocked(String path) async =>
      lockedPaths.contains(path);

  @override
  Future<bool> lockExecutable(String path) async {
    ops.add('lock:$path');
    lockedPaths.add(path);
    return true;
  }

  @override
  Future<bool> unlockExecutable(String path) async {
    ops.add('unlock:$path');
    if (unlockShouldFail) {
      return false;
    }
    lockedPaths.remove(path);
    return true;
  }

  @override
  Future<int> forceKillAllClaude({
    Duration pollInterval = const Duration(milliseconds: 100),
    int maxVerifyRounds = 5,
  }) async {
    killCalls++;
    ops.add('kill');
    var count = 0;
    if (desktopRunning) {
      count += 2;
      desktopRunning = false;
    }
    if (cliRunning) {
      count += 1;
      cliRunning = false;
    }
    killedTotal += count;
    return count;
  }

  @override
  Future<({bool ok, String? error})> openDesktopApp(String appPath) async {
    ops.add('open:$appPath');
    launchedApps.add(appPath);
    if (openResult.ok && openStartsDesktop) {
      desktopRunning = true;
    }
    return openResult;
  }

  @override
  Future<void> sendSystemNotification({
    required String title,
    required String body,
  }) async {
    ops.add('notify:$title');
    notifications.add((title: title, body: body));
  }
}

const _activeGuardConfig = ClaudeGuardConfig(
  nodeLink: 'socks5://1.2.3.4:1080',
  parsedProxy: {
    'name': claudeGuardNodeName,
    'type': 'socks5',
    'server': '1.2.3.4',
    'port': 1080,
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    loadAppLocalizations(const Locale('en'));
  });

  group('macOS ps parsing and Claude process matching', () {
    test('matches Claude Desktop, Helpers, native CLI and node CLI only', () {
      const commOutput = '''
    1 /sbin/launchd
  100 /Applications/FlClash.app/Contents/MacOS/FlClash
  201 /Applications/Claude.app/Contents/MacOS/Claude
  202 /Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)
  203 /Users/demo/Applications/Claude.app/Contents/MacOS/Claude
  301 /opt/homebrew/bin/claude
  302 /Users/demo/.local/share/claude/versions/2.1.50
  303 /opt/homebrew/Caskroom/claude-code/2.1.50/claude
  304 /opt/homebrew/bin/node
  401 /usr/bin/vim
  402 /Applications/Cursor.app/Contents/MacOS/Cursor
  403 /bin/zsh
  404 /opt/homebrew/bin/node
''';
      const argsOutput = '''
    1 /sbin/launchd
  100 /Applications/FlClash.app/Contents/MacOS/FlClash
  201 /Applications/Claude.app/Contents/MacOS/Claude
  202 /Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer) --type=renderer
  203 /Users/demo/Applications/Claude.app/Contents/MacOS/Claude
  301 claude --resume
  302 /Users/demo/.local/share/claude/versions/2.1.50
  303 /opt/homebrew/Caskroom/claude-code/2.1.50/claude
  304 /opt/homebrew/bin/node /opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js
  401 vim lib/features/claude_guard/claude_guard_rules.dart
  402 /Applications/Cursor.app/Contents/MacOS/Cursor /repo/claude_guard.dart
  403 /bin/zsh -c echo claude
  404 /opt/homebrew/bin/node /Users/demo/project/claude-helper.js
''';

      final entries = parseMacOsPsTable(commOutput, argsOutput);
      final snapshot = matchClaudeProcesses(entries, currentPid: 100);

      expect(snapshot.desktopPids, [201, 202, 203]);
      expect(snapshot.cliPids, [301, 302, 303, 304]);
    });

    test('never matches current process or PID 1', () {
      const entries = [
        ClaudeProcessEntry(pid: 1, comm: '/opt/homebrew/bin/claude', args: ''),
        ClaudeProcessEntry(
          pid: 999,
          comm: '/Applications/Claude.app/Contents/MacOS/Claude',
          args: '',
        ),
      ];
      final snapshot = matchClaudeProcesses(entries, currentPid: 999);
      expect(snapshot.hasAny, isFalse);
    });

    test(
      'isSafeClaudeCliTargetPath rejects system binaries and non-claude',
      () {
        expect(
          isSafeClaudeCliTargetPath(
            '/Users/demo/.local/share/claude/versions/2',
          ),
          isTrue,
        );
        expect(isSafeClaudeCliTargetPath('/opt/homebrew/bin/claude'), isTrue);
        expect(
          isSafeClaudeCliTargetPath(
            '/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js',
          ),
          isTrue,
        );
        expect(isSafeClaudeCliTargetPath('/usr/bin/claude'), isFalse);
        expect(isSafeClaudeCliTargetPath('/bin/sh'), isFalse);
        expect(isSafeClaudeCliTargetPath('/opt/homebrew/bin/node'), isFalse);
        expect(isSafeClaudeCliTargetPath('claude'), isFalse);
      },
    );
  });

  group('RealClaudeMacOSHost', () {
    test('discovers apps and CLI binaries, locks/unlocks, kills and notifies', () async {
      final commands = <(String, List<String>)>[];
      final killedPids = <int>[];
      var psScanCount = 0;
      var currentTime = DateTime(2026, 11, 20, 12, 0, 0);
      final fileModes = <String, int>{
        '/Applications/Claude.app/Contents/MacOS/Claude': 0x81ed, // 0755
        '/Users/demo/.local/share/claude/versions/2.1.50': 0x8180, // 0600
      };
      final existingFiles = <String>{
        '/Applications/Claude.app/Contents/MacOS/Claude',
        '/Users/demo/.local/bin/claude',
        '/Users/demo/.local/share/claude/versions/2.1.50',
        '/Users/demo/.nvm/versions/node/v24/bin/claude',
        '/Users/demo/.nvm/versions/node/v24/lib/node_modules/@anthropic-ai/claude-code/cli.js',
      };
      final symlinks = <String, String>{
        '/Users/demo/.local/bin/claude':
            '/Users/demo/.local/share/claude/versions/2.1.50',
        '/Users/demo/.nvm/versions/node/v24/bin/claude':
            '/Users/demo/.nvm/versions/node/v24/lib/node_modules/@anthropic-ai/claude-code/cli.js',
      };

      final host = RealClaudeMacOSHost(
        environment: const {'HOME': '/Users/demo', 'PATH': '/usr/bin:/bin'},
        currentPid: 100,
        now: () => currentTime,
        fileExists: (path) async => existingFiles.contains(path),
        resolveLink: (path) async => symlinks[path] ?? path,
        readFileMode: (path) async => fileModes[path],
        listSubdirs: (dir) async => dir == '/Users/demo/.nvm/versions/node'
            ? ['/Users/demo/.nvm/versions/node/v24']
            : const [],
        killPid: (pid, signal) {
          expect(signal, ProcessSignal.sigkill);
          killedPids.add(pid);
          return true;
        },
        runProcess: (executable, arguments) async {
          commands.add((executable, arguments));
          if (executable == '/bin/ps') {
            final isArgs = arguments.last.contains('args');
            if (!isArgs) {
              psScanCount++;
            }
            if (psScanCount <= 1) {
              return ProcessResult(
                0,
                0,
                isArgs
                    ? '201 /Applications/Claude.app/Contents/MacOS/Claude\n301 claude\n'
                    : '201 /Applications/Claude.app/Contents/MacOS/Claude\n301 /opt/homebrew/bin/claude\n',
                '',
              );
            }
            return ProcessResult(0, 0, '', '');
          }
          if (executable == '/bin/chmod') {
            final modeArg = arguments[0];
            final target = arguments[1];
            final mode = fileModes[target] ?? 0x81a4;
            if (modeArg == 'a-x') {
              fileModes[target] = mode & ~0x49;
            } else if (modeArg == 'a+x') {
              fileModes[target] = mode | 0x49;
            } else if (modeArg == 'u+x') {
              fileModes[target] = mode | 0x40;
            }
          }
          return ProcessResult(0, 0, '', '');
        },
      );

      expect(await host.findDesktopAppPath(), '/Applications/Claude.app');
      expect(await host.findDesktopExecutablePaths(), [
        '/Applications/Claude.app/Contents/MacOS/Claude',
      ]);
      expect(
        await host.findCliExecutablePaths(),
        containsAll([
          '/Users/demo/.local/share/claude/versions/2.1.50',
          '/Users/demo/.nvm/versions/node/v24/lib/node_modules/@anthropic-ai/claude-code/cli.js',
        ]),
      );

      const desktopBin = '/Applications/Claude.app/Contents/MacOS/Claude';
      expect(await host.isExecutableLocked(desktopBin), isFalse);
      expect(await host.lockExecutable(desktopBin), isTrue);
      expect(await host.isExecutableLocked(desktopBin), isTrue);
      expect(await host.unlockExecutable(desktopBin), isTrue);
      expect(await host.isExecutableLocked(desktopBin), isFalse);
      expect(
        commands.any(
          (call) =>
              call.$1 == '/bin/chmod' &&
              call.$2[0] == 'a+x' &&
              call.$2[1] == desktopBin,
        ),
        isTrue,
      );

      const privateCli = '/Users/demo/.local/share/claude/versions/2.1.50';
      expect(await host.unlockExecutable(privateCli), isTrue);
      expect(
        commands.any(
          (call) =>
              call.$1 == '/bin/chmod' &&
              call.$2[0] == 'u+x' &&
              call.$2[1] == privateCli,
        ),
        isTrue,
      );

      final killed = await host.forceKillAllClaude(
        pollInterval: Duration.zero,
        maxVerifyRounds: 2,
      );
      expect(killed, 2);
      expect(killedPids, [201, 301]);

      final openRes = await host.openDesktopApp('/Applications/Claude.app');
      expect(openRes.ok, isTrue);

      await host.sendSystemNotification(title: 'T', body: 'B');
      await host.sendSystemNotification(title: 'T', body: 'B');
      final firstNotifyCalls = commands
          .where((call) => call.$1 == '/usr/bin/osascript')
          .length;
      expect(firstNotifyCalls, 1, reason: 'deduplicated within 5s window');

      currentTime = currentTime.add(const Duration(seconds: 6));
      await host.sendSystemNotification(title: 'T', body: 'B');
      final secondNotifyCalls = commands
          .where((call) => call.$1 == '/usr/bin/osascript')
          .length;
      expect(secondNotifyCalls, 2);
    });
  });

  group('ClaudeDesktopGuardNotifier', () {
    late _FakeMacOSHost host;
    late DateTime clock;
    late ProviderContainer container;

    ProviderContainer makeContainer({
      ClaudeGuardConfig config = _activeGuardConfig,
      bool safeMode = false,
      Duration monitorInterval = const Duration(milliseconds: 20),
      Duration launchGrace = const Duration(seconds: 6),
    }) {
      return ProviderContainer(
        overrides: [
          safeModeProvider.overrideWithValue(safeMode),
          claudeMacOSHostProvider.overrideWithValue(host),
          claudeGuardProvider.overrideWith(() => ClaudeGuardNotifier(config)),
          claudeDesktopGuardProvider.overrideWith(
            () => ClaudeDesktopGuardNotifier(
              monitorInterval: monitorInterval,
              launchGraceDuration: launchGrace,
              now: () => clock,
            ),
          ),
        ],
      );
    }

    void setProtected(ProviderContainer c, {required bool protected}) {
      c.read(coreStatusProvider.notifier).value = protected
          ? CoreStatus.connected
          : CoreStatus.disconnected;
      c.read(runTimeProvider.notifier).value = protected ? 1000 : null;
      c.read(authorizedTunEnableProvider.notifier).value = protected
          ? TunAuthorizationState.authorized
          : TunAuthorizationState.unauthorized;
    }

    setUp(() async {
      await mockPreferences();
      host = _FakeMacOSHost();
      clock = DateTime(2026, 11, 20, 12, 0, 0);
      container = makeContainer();
    });

    tearDown(() => container.dispose());

    test(
      'locks desktop and CLI when starting unprotected, unlocks CLI once ready',
      () async {
        final controller = container.read(claudeDesktopGuardProvider.notifier);
        await controller.initializeOnStart();

        expect(host.lockedPaths, contains(host.desktopExecPath));
        expect(host.lockedPaths, containsAll(host.cliPaths));

        setProtected(container, protected: true);
        await controller.syncLockState();

        expect(host.lockedPaths, contains(host.desktopExecPath));
        expect(host.lockedPaths, isNot(contains(host.cliPaths.first)));
      },
    );

    test(
      'launchClaudeDesktop blocks when unprotected and launches when ready',
      () async {
        final controller = container.read(claudeDesktopGuardProvider.notifier);

        final blocked = await controller.launchClaudeDesktop();
        expect(blocked.status, ClaudeLaunchStatus.notProtected);
        expect(host.launchedApps, isEmpty);

        setProtected(container, protected: true);
        await controller.initializeOnStart();
        expect(host.lockedPaths, contains(host.desktopExecPath));

        final launched = await controller.launchClaudeDesktop();
        expect(launched.ok, isTrue);
        expect(host.launchedApps, ['/Applications/Claude.app']);
        expect(host.lockedPaths, isNot(contains(host.desktopExecPath)));
        expect(
          container.read(claudeDesktopGuardProvider).desktopRunning,
          isTrue,
        );

        // Once the user quits Claude Desktop, the monitor re-locks the binary.
        host.desktopRunning = false;
        clock = clock.add(const Duration(seconds: 10));
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(host.lockedPaths, contains(host.desktopExecPath));
        expect(
          container.read(claudeDesktopGuardProvider).desktopRunning,
          isFalse,
        );
        expect(
          container.read(claudeDesktopGuardProvider).desktopLocked,
          isTrue,
        );
      },
    );

    test('re-locks desktop binary if open fails', () async {
      setProtected(container, protected: true);
      host.openResult = (ok: false, error: 'open failed');
      final controller = container.read(claudeDesktopGuardProvider.notifier);

      final outcome = await controller.launchClaudeDesktop();
      expect(outcome.status, ClaudeLaunchStatus.launchFailed);
      expect(outcome.detail, 'open failed');
      expect(host.lockedPaths, contains(host.desktopExecPath));
    });

    test(
      'config-only fail-closed locks CLI without killing running Claude',
      () async {
        setProtected(container, protected: true);
        host.desktopRunning = true;
        host.cliRunning = true;
        final controller = container.read(claudeDesktopGuardProvider.notifier);
        await controller.syncLockState();

        // Clear dedicated node while TUN stays active (fail-closed in Core).
        container
            .read(claudeGuardProvider.notifier)
            .load(const ClaudeGuardConfig(launchLockEnabled: true));
        expect(container.read(claudeGuardTunProtectedProvider), isTrue);
        expect(container.read(claudeGuardCanLaunchProvider), isFalse);

        await controller.syncLockState();

        expect(host.killCalls, 0);
        expect(host.desktopRunning, isTrue);
        expect(host.cliRunning, isTrue);
        expect(host.lockedPaths, containsAll(host.cliPaths));
      },
    );

    test(
      'handleProtectionLost force-kills, locks both and notifies once',
      () async {
        setProtected(container, protected: true);
        host.desktopRunning = true;
        host.cliRunning = true;
        final controller = container.read(claudeDesktopGuardProvider.notifier);

        await controller.handleProtectionLost();
        await controller.handleProtectionLost();

        expect(host.killCalls, 1);
        expect(host.killedTotal, 3);
        expect(host.desktopRunning, isFalse);
        expect(host.cliRunning, isFalse);
        expect(host.lockedPaths, contains(host.desktopExecPath));
        expect(host.lockedPaths, containsAll(host.cliPaths));
        expect(host.notifications, hasLength(1));
        expect(
          host.notifications.single.body,
          contains(currentAppLocalizations.claudeGuardNotifyKilledAndLocked),
        );
      },
    );

    test(
      'prepareForAppExit force-kills, locks and suppresses crash alerts',
      () async {
        setProtected(container, protected: true);
        host.desktopRunning = true;
        host.cliRunning = true;
        final controller = container.read(claudeDesktopGuardProvider.notifier);

        await controller.prepareForAppExit();
        await controller.handleProtectionLost();
        await controller.notifySystemAlert(title: 'T', body: 'B');

        expect(host.killCalls, 1);
        expect(host.lockedPaths, contains(host.desktopExecPath));
        expect(host.lockedPaths, containsAll(host.cliPaths));
        expect(host.notifications, isEmpty);
      },
    );

    test(
      'disabling launchLockEnabled restores all executable permissions',
      () async {
        final controller = container.read(claudeDesktopGuardProvider.notifier);
        await controller.initializeOnStart();
        expect(host.lockedPaths, isNotEmpty);

        await container
            .read(claudeGuardProvider.notifier)
            .setLaunchLockEnabled(false);

        expect(container.read(claudeGuardProvider).launchLockEnabled, isFalse);
        expect(host.lockedPaths, isEmpty);
      },
    );

    test('safe mode performs no host lock, kill or notification', () async {
      container.dispose();
      container = makeContainer(safeMode: true);
      host.desktopRunning = true;
      final controller = container.read(claudeDesktopGuardProvider.notifier);

      await controller.initializeOnStart();
      await controller.handleProtectionLost();
      await controller.prepareForAppExit();
      final outcome = await controller.launchClaudeDesktop();

      expect(outcome.status, ClaudeLaunchStatus.unsupported);
      expect(host.ops, isEmpty);
    });

    test(
      'ClaudeGuardConfig persists launchLockEnabled and routing equality',
      () {
        final parsedDefault = ClaudeGuardConfig.fromJson(const {});
        expect(parsedDefault.launchLockEnabled, isTrue);

        final disabled = _activeGuardConfig.copyWith(launchLockEnabled: false);
        expect(disabled.hasSameRoutingConfig(_activeGuardConfig), isTrue);
        expect(disabled == _activeGuardConfig, isFalse);

        final roundTripped = ClaudeGuardConfig.fromJson(disabled.toJson());
        expect(roundTripped.launchLockEnabled, isFalse);
        expect(roundTripped, disabled);
      },
    );
  });
}
