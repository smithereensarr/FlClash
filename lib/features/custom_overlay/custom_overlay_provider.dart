import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'custom_overlay_config.dart';

class CustomOverlayNotifier extends Notifier<CustomOverlayConfig> {
  final CustomOverlayConfig _initial;

  CustomOverlayNotifier([this._initial = const CustomOverlayConfig()]);

  @override
  CustomOverlayConfig build() => _initial;

  Future<void> _persist(CustomOverlayConfig next) async {
    state = next;
    await preferences.saveCustomOverlayConfig(next);
  }

  Future<void> setStunMode(OverseasStunMode mode) async {
    if (state.stunMode == mode) {
      return;
    }
    await _persist(state.copyWith(stunMode: mode));
  }

  Future<void> addNodes(List<CustomNodeEntry> incoming) async {
    if (incoming.isEmpty) {
      return;
    }
    final nextNodes = List<CustomNodeEntry>.from(state.nodes);
    final usedNames = {for (final node in nextNodes) node.name.trim()};
    for (final entry in incoming) {
      final uniqueName = deduplicateCustomNodeName(entry.name, usedNames);
      usedNames.add(uniqueName);
      nextNodes.add(
        entry.copyWith(
          name: uniqueName,
          proxy: normalizeCustomProxy(entry.proxy, name: uniqueName),
        ),
      );
    }
    await _persist(state.copyWith(nodes: nextNodes));
  }

  Future<void> updateNode(CustomNodeEntry updated) async {
    final index = state.nodes.indexWhere((item) => item.id == updated.id);
    if (index == -1) {
      return;
    }
    final otherNames = {
      for (var i = 0; i < state.nodes.length; i++)
        if (i != index) state.nodes[i].name.trim(),
    };
    final uniqueName = deduplicateCustomNodeName(updated.name, otherNames);
    final normalized = updated.copyWith(
      name: uniqueName,
      proxy: normalizeCustomProxy(updated.proxy, name: uniqueName),
    );
    final nextNodes = List<CustomNodeEntry>.from(state.nodes);
    final oldName = nextNodes[index].name.trim();
    nextNodes[index] = normalized;
    if (oldName != uniqueName) {
      for (var i = 0; i < nextNodes.length; i++) {
        if (i != index && nextNodes[i].dialerProxy.trim() == oldName) {
          nextNodes[i] = nextNodes[i].copyWith(dialerProxy: uniqueName);
        }
      }
    }
    await _persist(state.copyWith(nodes: nextNodes));
  }

  Future<void> toggleNodeEnabled(String id, bool enabled) async {
    final index = state.nodes.indexWhere((item) => item.id == id);
    if (index == -1 || state.nodes[index].enabled == enabled) {
      return;
    }
    final nextNodes = List<CustomNodeEntry>.from(state.nodes);
    nextNodes[index] = nextNodes[index].copyWith(enabled: enabled);
    await _persist(state.copyWith(nodes: nextNodes));
  }

  Future<void> removeNode(String id) async {
    final nextNodes = [
      for (final node in state.nodes)
        if (node.id != id) node,
    ];
    if (nextNodes.length == state.nodes.length) {
      return;
    }
    await _persist(state.copyWith(nodes: nextNodes));
  }

  Future<void> reorderNodes(int oldIndex, int newIndex) async {
    if (oldIndex < 0 ||
        oldIndex >= state.nodes.length ||
        newIndex < 0 ||
        newIndex > state.nodes.length) {
      return;
    }
    var target = newIndex;
    if (oldIndex < target) {
      target -= 1;
    }
    if (oldIndex == target) {
      return;
    }
    final nextNodes = List<CustomNodeEntry>.from(state.nodes);
    final moved = nextNodes.removeAt(oldIndex);
    nextNodes.insert(target, moved);
    await _persist(state.copyWith(nodes: nextNodes));
  }

  Future<void> replaceAll(CustomOverlayConfig config) async {
    await _persist(config);
  }
}

final customOverlayProvider =
    NotifierProvider<CustomOverlayNotifier, CustomOverlayConfig>(
      CustomOverlayNotifier.new,
    );

class CustomOverlayProfileOutboundsNotifier extends Notifier<Set<String>?> {
  @override
  Set<String>? build() => null;

  void updateOutbounds(Set<String>? outbounds) {
    final next = outbounds == null ? null : Set<String>.unmodifiable(outbounds);
    if (state == null && next == null) {
      return;
    }
    if (state != null &&
        next != null &&
        state!.length == next.length &&
        state!.containsAll(next)) {
      return;
    }
    state = next;
  }
}

final customOverlayProfileOutboundsProvider =
    NotifierProvider<CustomOverlayProfileOutboundsNotifier, Set<String>?>(
      CustomOverlayProfileOutboundsNotifier.new,
    );

final customOverlayRuntimeProvider = Provider<CustomOverlayRuntime>((ref) {
  final config = ref.watch(customOverlayProvider);
  final outbounds = ref.watch(customOverlayProfileOutboundsProvider);
  return resolveCustomOverlayRuntime(config, availableOutbounds: outbounds);
});

final effectiveTunEnabledProvider = Provider<bool>((ref) {
  if (ref.watch(safeModeProvider)) {
    return false;
  }
  if (system.isAndroid) {
    return true;
  }
  return ref.watch(authorizedTunEnableProvider) ==
      TunAuthorizationState.authorized;
});
