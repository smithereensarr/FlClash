import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'claude_guard_config.dart';
import 'claude_guard_parser.dart';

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
    );
    state = next;
    await preferences.saveClaudeGuardConfig(next);
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true, force: true);
    return (ok: true, nodeError: null, dialerError: null);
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
