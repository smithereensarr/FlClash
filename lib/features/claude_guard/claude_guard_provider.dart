import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'claude_guard_config.dart';
import 'claude_guard_parser.dart';
import 'claude_macos_guard.dart';

typedef ClaudeGuardSaveOutcome = ({
  bool ok,
  String? nodeError,
  String? dialerError,
});

class ClaudeGuardNotifier extends Notifier<ClaudeGuardConfig> {
  final ClaudeGuardConfig? _initial;

  ClaudeGuardNotifier([this._initial]);

  @override
  ClaudeGuardConfig build() => _initial ?? const ClaudeGuardConfig();

  void load(ClaudeGuardConfig config) {
    state = config;
  }

  Future<ClaudeGuardSaveOutcome> save({
    required String nodeLink,
    required String dialerProxy,
  }) async {
    final core = ref.read(coreHandlerProvider);
    final invalidMessage = currentAppLocalizations.claudeGuardLinkInvalid;
    final trimmedNode = nodeLink.trim();
    final trimmedDialer = dialerProxy.trim();

    Map<String, dynamic>? parsedNode;
    String? nodeError;
    if (trimmedNode.isNotEmpty) {
      final result = await parseAndValidateGuardLink(
        link: trimmedNode,
        core: core,
        proxyName: claudeGuardNodeName,
        invalidMessage: invalidMessage,
      );
      parsedNode = result.proxy;
      nodeError = result.error;
    }

    Map<String, dynamic>? parsedDialer;
    String? dialerError;
    if (trimmedDialer.isNotEmpty && isGuardShareLink(trimmedDialer)) {
      final result = await parseAndValidateGuardLink(
        link: trimmedDialer,
        core: core,
        proxyName: claudeGuardRelayName,
        invalidMessage: invalidMessage,
      );
      parsedDialer = result.proxy;
      dialerError = result.error;
    }

    if (nodeError != null || dialerError != null) {
      return (ok: false, nodeError: nodeError, dialerError: dialerError);
    }

    final next = ClaudeGuardConfig(
      nodeLink: trimmedNode,
      parsedProxy: parsedNode,
      dialerProxy: trimmedDialer,
      parsedDialerProxy: parsedDialer,
      launchLockEnabled: state.launchLockEnabled,
    );
    state = next;
    await preferences.saveClaudeGuardConfig(next);
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true, force: true);
    return (ok: true, nodeError: null, dialerError: null);
  }

  Future<void> setLaunchLockEnabled(bool enabled) async {
    if (state.launchLockEnabled == enabled) {
      return;
    }
    final next = state.copyWith(launchLockEnabled: enabled);
    state = next;
    await preferences.saveClaudeGuardConfig(next);
    await ref.read(claudeDesktopGuardProvider.notifier).syncLockState();
  }

  Future<void> clearNode() async {
    final next = state.copyWith(
      nodeLink: '',
      clearParsedProxy: true,
      clearParseError: true,
    );
    state = next;
    await preferences.saveClaudeGuardConfig(next);
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true, force: true);
  }

  Future<void> clearDialer() async {
    final next = state.copyWith(
      dialerProxy: '',
      clearParsedDialerProxy: true,
      clearDialerError: true,
    );
    state = next;
    await preferences.saveClaudeGuardConfig(next);
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true, force: true);
  }
}

final claudeGuardProvider =
    NotifierProvider<ClaudeGuardNotifier, ClaudeGuardConfig>(
      ClaudeGuardNotifier.new,
    );

class ClaudeGuardOutboundsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void updateOutbounds(Set<String> names) {
    if (names.length == state.length && names.containsAll(state)) {
      return;
    }
    state = Set<String>.unmodifiable(names);
  }
}

final claudeGuardProfileOutboundsProvider =
    NotifierProvider<ClaudeGuardOutboundsNotifier, Set<String>>(
      ClaudeGuardOutboundsNotifier.new,
    );

final claudeGuardEffectiveTunProvider = Provider<bool>((ref) {
  if (ref.watch(safeModeProvider)) {
    return false;
  }
  if (system.isAndroid) {
    return true;
  }
  return ref.watch(authorizedTunEnableProvider) ==
      TunAuthorizationState.authorized;
});

final claudeGuardAvailableOutboundsProvider = Provider<Set<String>>((ref) {
  final fromProfile = ref.watch(claudeGuardProfileOutboundsProvider);
  final groups = ref.watch(groupsProvider);
  if (groups.isEmpty) {
    return fromProfile;
  }
  final combined = <String>{...fromProfile};
  for (final group in groups) {
    combined.add(group.name);
    for (final proxy in group.all) {
      if (proxy.name != claudeGuardNodeName &&
          proxy.name != claudeGuardRelayName) {
        combined.add(proxy.name);
      }
    }
  }
  combined
    ..remove(claudeGuardNodeName)
    ..remove(claudeGuardRelayName);
  return combined;
});

final claudeGuardRuntimeProvider = Provider<ClaudeGuardRuntime>((ref) {
  final config = ref.watch(claudeGuardProvider);
  final effectiveTun = ref.watch(claudeGuardEffectiveTunProvider);
  final availableOutbounds = ref.watch(claudeGuardAvailableOutboundsProvider);
  return resolveClaudeGuardRuntime(
    config,
    effectiveTunEnabled: effectiveTun,
    availableOutbounds: availableOutbounds,
  );
});

final claudeMacOSHostProvider = Provider<ClaudeMacOSHost>((ref) {
  if (!Platform.isMacOS || Platform.environment.containsKey('FLUTTER_TEST')) {
    return const NoopClaudeMacOSHost();
  }
  return RealClaudeMacOSHost();
});

final claudeGuardTunProtectedProvider = Provider<bool>((ref) {
  if (ref.watch(safeModeProvider)) {
    return false;
  }
  final coreConnected = ref.watch(coreStatusProvider) == CoreStatus.connected;
  final isRunning = ref.watch(isStartProvider);
  final suspended = ref.watch(suspendProvider);
  final effectiveTun = ref.watch(claudeGuardEffectiveTunProvider);
  return coreConnected && isRunning && !suspended && effectiveTun;
});

final claudeGuardCanLaunchProvider = Provider<bool>((ref) {
  final tunProtected = ref.watch(claudeGuardTunProtectedProvider);
  final runtime = ref.watch(claudeGuardRuntimeProvider);
  return tunProtected && runtime.isActive;
});

String? claudeGuardLaunchBlockerLabel(
  AppLocalizations l, {
  required CoreStatus coreStatus,
  required bool isRunning,
  required bool suspended,
  required ClaudeGuardRuntime runtime,
}) {
  if (coreStatus != CoreStatus.connected) {
    return l.claudeGuardLaunchDisabledCore;
  }
  if (!isRunning || suspended) {
    return l.claudeGuardLaunchDisabledStopped;
  }
  return switch (runtime.status) {
    ClaudeGuardStatus.active => null,
    ClaudeGuardStatus.blockedNoNode => l.claudeGuardReasonNoNode,
    ClaudeGuardStatus.blockedInvalidNode => l.claudeGuardReasonInvalidNode,
    ClaudeGuardStatus.blockedDialerInvalid => l.claudeGuardReasonDialerInvalid,
    ClaudeGuardStatus.blockedDialerMissing => l.claudeGuardReasonDialerMissing,
    ClaudeGuardStatus.blockedTunInactive => l.claudeGuardReasonTunInactive,
  };
}

String? claudeGuardLaunchFailureMessage(
  AppLocalizations l,
  ClaudeLaunchOutcome outcome, {
  String? blockerLabel,
}) {
  return switch (outcome.status) {
    ClaudeLaunchStatus.launched || ClaudeLaunchStatus.unsupported => null,
    ClaudeLaunchStatus.notProtected => blockerLabel ?? l.claudeGuardBlocked,
    ClaudeLaunchStatus.appNotFound => l.claudeGuardLaunchAppNotFound,
    ClaudeLaunchStatus.unlockFailed => l.claudeGuardLaunchUnlockFailed,
    ClaudeLaunchStatus.launchFailed =>
      outcome.detail?.isNotEmpty == true
          ? '${l.claudeGuardLaunchFailed} (${outcome.detail})'
          : l.claudeGuardLaunchFailed,
  };
}

class ClaudeDesktopGuardState {
  final bool launching;
  final bool desktopRunning;
  final bool desktopInstalled;
  final bool desktopLocked;

  const ClaudeDesktopGuardState({
    this.launching = false,
    this.desktopRunning = false,
    this.desktopInstalled = false,
    this.desktopLocked = false,
  });

  ClaudeDesktopGuardState copyWith({
    bool? launching,
    bool? desktopRunning,
    bool? desktopInstalled,
    bool? desktopLocked,
  }) {
    return ClaudeDesktopGuardState(
      launching: launching ?? this.launching,
      desktopRunning: desktopRunning ?? this.desktopRunning,
      desktopInstalled: desktopInstalled ?? this.desktopInstalled,
      desktopLocked: desktopLocked ?? this.desktopLocked,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClaudeDesktopGuardState &&
            other.launching == launching &&
            other.desktopRunning == desktopRunning &&
            other.desktopInstalled == desktopInstalled &&
            other.desktopLocked == desktopLocked;
  }

  @override
  int get hashCode =>
      Object.hash(launching, desktopRunning, desktopInstalled, desktopLocked);
}

class ClaudeDesktopGuardNotifier extends Notifier<ClaudeDesktopGuardState> {
  final Duration monitorInterval;
  final Duration launchGraceDuration;
  final DateTime Function() _now;

  final _scheduler = SerialTaskScheduler();
  Timer? _monitorTimer;
  DateTime? _launchGraceUntil;
  bool _observedDesktopAfterLaunch = false;
  bool _monitorPollInFlight = false;
  bool _protectionDropHandled = false;
  bool _exiting = false;

  ClaudeDesktopGuardNotifier({
    this.monitorInterval = const Duration(seconds: 3),
    this.launchGraceDuration = const Duration(seconds: 6),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  ClaudeMacOSHost get _host => ref.read(claudeMacOSHostProvider);

  bool get _enabledHost => _host.isSupported && !ref.read(safeModeProvider);

  bool get _lockEnabled => ref.read(
    claudeGuardProvider.select((config) => config.launchLockEnabled),
  );

  bool get _inLaunchGrace {
    final until = _launchGraceUntil;
    return until != null && _now().isBefore(until);
  }

  @override
  ClaudeDesktopGuardState build() {
    ref.onDispose(_stopMonitor);
    return const ClaudeDesktopGuardState();
  }

  void _startMonitor() {
    if (_monitorTimer != null || !ref.mounted) {
      return;
    }
    _monitorTimer = Timer.periodic(monitorInterval, (_) {
      unawaited(_pollDesktopRunning());
    });
  }

  void _stopMonitor() {
    _monitorTimer?.cancel();
    _monitorTimer = null;
  }

  Future<void> _lockAll(List<String> paths) async {
    for (final path in paths) {
      await _host.lockExecutable(path);
    }
  }

  Future<void> _unlockAll(List<String> paths) async {
    for (final path in paths) {
      await _host.unlockExecutable(path);
    }
  }

  Future<void> initializeOnStart() {
    return _scheduler.run(() async {
      if (!ref.mounted || _exiting || !_enabledHost) {
        return;
      }
      await _syncLocksInternal();
    });
  }

  Future<void> syncLockState() {
    return _scheduler.run(() async {
      if (!ref.mounted || _exiting || !_enabledHost) {
        return;
      }
      await _syncLocksInternal();
    });
  }

  Future<void> _syncLocksInternal() async {
    if (ref.read(claudeGuardTunProtectedProvider)) {
      _protectionDropHandled = false;
    }
    final desktopPaths = await _host.findDesktopExecutablePaths();
    final cliPaths = await _host.findCliExecutablePaths();
    if (!ref.mounted) {
      return;
    }
    final installed = desktopPaths.isNotEmpty;
    if (!_lockEnabled) {
      _stopMonitor();
      _launchGraceUntil = null;
      _observedDesktopAfterLaunch = false;
      await _unlockAll([...desktopPaths, ...cliPaths]);
      if (!ref.mounted) {
        return;
      }
      final snapshot = await _host.listClaudeProcesses();
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        desktopInstalled: installed,
        desktopRunning: snapshot.hasDesktop,
        desktopLocked: false,
      );
      return;
    }

    final canLaunch = ref.read(claudeGuardCanLaunchProvider);
    if (canLaunch) {
      await _unlockAll(cliPaths);
    } else {
      await _lockAll(cliPaths);
    }
    if (!ref.mounted) {
      return;
    }

    final snapshot = await _host.listClaudeProcesses();
    if (!ref.mounted) {
      return;
    }
    if (snapshot.hasDesktop) {
      _observedDesktopAfterLaunch = true;
      _startMonitor();
      state = state.copyWith(
        desktopInstalled: installed,
        desktopRunning: true,
        desktopLocked: false,
      );
      return;
    }
    if (_inLaunchGrace) {
      _startMonitor();
      state = state.copyWith(
        desktopInstalled: installed,
        desktopRunning: true,
        desktopLocked: false,
      );
      return;
    }

    _stopMonitor();
    _launchGraceUntil = null;
    _observedDesktopAfterLaunch = false;
    await _lockAll(desktopPaths);
    if (!ref.mounted) {
      return;
    }
    final locked =
        installed && await _host.isExecutableLocked(desktopPaths.first);
    if (!ref.mounted) {
      return;
    }
    state = state.copyWith(
      desktopInstalled: installed,
      desktopRunning: false,
      desktopLocked: locked,
    );
  }

  Future<void> _pollDesktopRunning() async {
    if (_monitorPollInFlight || !ref.mounted) {
      return;
    }
    _monitorPollInFlight = true;
    try {
      await _scheduler.run(() async {
        if (!ref.mounted || _exiting || !_enabledHost || !_lockEnabled) {
          _stopMonitor();
          return;
        }
        final snapshot = await _host.listClaudeProcesses();
        if (!ref.mounted) {
          return;
        }
        if (snapshot.hasDesktop) {
          _observedDesktopAfterLaunch = true;
          return;
        }
        if (!_observedDesktopAfterLaunch && _inLaunchGrace) {
          return;
        }
        _stopMonitor();
        _launchGraceUntil = null;
        _observedDesktopAfterLaunch = false;
        final desktopPaths = await _host.findDesktopExecutablePaths();
        await _lockAll(desktopPaths);
        if (!ref.mounted) {
          return;
        }
        final locked =
            desktopPaths.isNotEmpty &&
            await _host.isExecutableLocked(desktopPaths.first);
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          desktopInstalled: desktopPaths.isNotEmpty,
          desktopRunning: false,
          desktopLocked: locked,
        );
      });
    } finally {
      _monitorPollInFlight = false;
    }
  }

  Future<void> handleProtectionLost({bool notify = true, String? reason}) {
    return _scheduler.run(() async {
      if (!ref.mounted || _exiting || !_enabledHost || _protectionDropHandled) {
        return;
      }
      _protectionDropHandled = true;
      _stopMonitor();
      _launchGraceUntil = null;
      _observedDesktopAfterLaunch = false;
      final l = currentAppLocalizations;
      if (_lockEnabled) {
        final killed = await _host.forceKillAllClaude();
        final desktopPaths = await _host.findDesktopExecutablePaths();
        final cliPaths = await _host.findCliExecutablePaths();
        await _lockAll([...desktopPaths, ...cliPaths]);
        if (ref.mounted) {
          final locked =
              desktopPaths.isNotEmpty &&
              await _host.isExecutableLocked(desktopPaths.first);
          if (ref.mounted) {
            state = state.copyWith(
              desktopInstalled: desktopPaths.isNotEmpty,
              desktopRunning: false,
              desktopLocked: locked,
            );
          }
        }
        if (notify) {
          final base = killed > 0
              ? l.claudeGuardNotifyKilledAndLocked
              : l.claudeGuardNotifyLocked;
          final body = reason?.trim().isNotEmpty == true
              ? '$base ($reason)'
              : base;
          await _host.sendSystemNotification(
            title: l.claudeGuardNotifyTitle,
            body: body,
          );
        }
        return;
      }
      if (notify) {
        final body = reason?.trim().isNotEmpty == true
            ? '${l.claudeGuardNotifyProtectionLost} ($reason)'
            : l.claudeGuardNotifyProtectionLost;
        await _host.sendSystemNotification(
          title: l.claudeGuardNotifyTitle,
          body: body,
        );
      }
    });
  }

  Future<void> prepareForAppExit() {
    _exiting = true;
    return _scheduler.run(() async {
      _stopMonitor();
      _launchGraceUntil = null;
      _observedDesktopAfterLaunch = false;
      if (!ref.mounted || !_enabledHost || !_lockEnabled) {
        return;
      }
      await _host.forceKillAllClaude();
      final desktopPaths = await _host.findDesktopExecutablePaths();
      final cliPaths = await _host.findCliExecutablePaths();
      await _lockAll([...desktopPaths, ...cliPaths]);
    });
  }

  Future<void> notifySystemAlert({
    required String title,
    required String body,
  }) async {
    if (!ref.mounted || _exiting || !_enabledHost || body.trim().isEmpty) {
      return;
    }
    await _host.sendSystemNotification(title: title, body: body);
  }

  Future<ClaudeLaunchOutcome> launchClaudeDesktop() {
    return _scheduler.run(() async {
      if (!ref.mounted || !_enabledHost) {
        return const ClaudeLaunchOutcome(ClaudeLaunchStatus.unsupported);
      }
      if (!ref.read(claudeGuardCanLaunchProvider)) {
        return const ClaudeLaunchOutcome(ClaudeLaunchStatus.notProtected);
      }
      _protectionDropHandled = false;
      state = state.copyWith(launching: true);
      try {
        final appPath = await _host.findDesktopAppPath();
        if (!ref.mounted) {
          return const ClaudeLaunchOutcome(ClaudeLaunchStatus.unsupported);
        }
        if (appPath == null) {
          state = state.copyWith(desktopInstalled: false);
          return const ClaudeLaunchOutcome(ClaudeLaunchStatus.appNotFound);
        }
        final execPath = claudeDesktopExecutablePath(appPath);
        final unlocked = await _host.unlockExecutable(execPath);
        if (!ref.mounted) {
          return const ClaudeLaunchOutcome(ClaudeLaunchStatus.unsupported);
        }
        if (!unlocked) {
          return const ClaudeLaunchOutcome(ClaudeLaunchStatus.unlockFailed);
        }
        final opened = await _host.openDesktopApp(appPath);
        if (!ref.mounted) {
          return const ClaudeLaunchOutcome(ClaudeLaunchStatus.unsupported);
        }
        if (!opened.ok) {
          if (_lockEnabled) {
            final snapshot = await _host.listClaudeProcesses();
            if (!snapshot.hasDesktop) {
              await _host.lockExecutable(execPath);
            }
          }
          return ClaudeLaunchOutcome(
            ClaudeLaunchStatus.launchFailed,
            detail: opened.error,
          );
        }
        _observedDesktopAfterLaunch = false;
        _launchGraceUntil = _now().add(launchGraceDuration);
        if (_lockEnabled) {
          _startMonitor();
        }
        state = state.copyWith(
          desktopInstalled: true,
          desktopRunning: true,
          desktopLocked: false,
        );
        return const ClaudeLaunchOutcome(ClaudeLaunchStatus.launched);
      } finally {
        if (ref.mounted) {
          state = state.copyWith(launching: false);
        }
      }
    });
  }
}

final claudeDesktopGuardProvider =
    NotifierProvider<ClaudeDesktopGuardNotifier, ClaudeDesktopGuardState>(
      ClaudeDesktopGuardNotifier.new,
    );
