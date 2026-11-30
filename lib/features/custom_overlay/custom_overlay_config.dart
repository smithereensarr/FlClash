import 'package:collection/collection.dart';
import 'package:fl_clash/common/constant.dart';

const customOverlayPrefsKey = 'custom_overlay_config';
const overlayGoogleGroupName = '🌐 谷歌服务';
const overlayAppleGroupName = '🍎 苹果服务';
const overlayFallbackGroupName = '🐟 兜底分流';

const overlayProxiesKey = 'x-custom-overlay-proxies';
const overlayInjectedMembersKey = 'x-custom-overlay-injected-members';
const overlayAllCustomNamesKey = 'x-custom-overlay-all-custom-names';
const overlayServiceGroupsKey = 'x-custom-overlay-service-groups';
const overlayCnRulesKey = 'x-custom-overlay-cn-rules';
const overlayFallbackRulesKey = 'x-custom-overlay-fallback-rules';

const overlayServiceGroupNames = <String>{
  overlayGoogleGroupName,
  overlayAppleGroupName,
  overlayFallbackGroupName,
};

const customNodeShareLinkSchemes = <String>{
  ...shareLinkSchemes,
  'http',
  'https',
};

const _deepEquality = DeepCollectionEquality();
const _maxDialerChainDepth = 16;

bool isCustomNodeShareLink(String input) {
  final trimmed = input.trim();
  final idx = trimmed.indexOf('://');
  if (idx <= 0) {
    return false;
  }
  final scheme = trimmed.substring(0, idx).toLowerCase();
  return customNodeShareLinkSchemes.contains(scheme);
}

Map<String, dynamic> deepCopyProxyMap(Map<dynamic, dynamic> source) {
  return {
    for (final entry in source.entries)
      entry.key.toString(): _deepCopyValue(entry.value),
  };
}

dynamic _deepCopyValue(dynamic value) {
  if (value is Map) {
    return deepCopyProxyMap(value);
  }
  if (value is List) {
    return [for (final item in value) _deepCopyValue(item)];
  }
  return value;
}

String? formatCustomProxySummary(Map<String, dynamic>? proxy) {
  if (proxy == null) {
    return null;
  }
  final type = (proxy['type'] ?? '').toString().toUpperCase();
  final server = (proxy['server'] ?? '').toString();
  final port = proxy['port']?.toString() ?? '';
  if (server.isEmpty) {
    return type.isEmpty ? null : type;
  }
  final hostPort = port.isEmpty ? server : '$server:$port';
  return type.isEmpty ? hostPort : '$type · $hostPort';
}

enum OverseasStunMode {
  proxy('proxy'),
  block('block');

  final String wireValue;

  const OverseasStunMode(this.wireValue);

  static OverseasStunMode fromWire(Object? raw) {
    return raw == block.wireValue ? block : proxy;
  }
}

enum CustomNodeSourceType {
  shareLink('share_link'),
  yaml('yaml');

  final String wireValue;

  const CustomNodeSourceType(this.wireValue);

  static CustomNodeSourceType fromWire(Object? raw) {
    return raw == yaml.wireValue ? yaml : shareLink;
  }
}

enum CustomNodeSkipReason { missingDialer, dialerCycle }

typedef CustomNodeSkip = ({CustomNodeSkipReason reason, String target});

class CustomNodeEntry {
  final String id;
  final String name;
  final CustomNodeSourceType sourceType;
  final String source;
  final Map<String, dynamic> proxy;
  final String dialerProxy;
  final bool enabled;
  final bool injectIntoGroups;

  const CustomNodeEntry({
    required this.id,
    required this.name,
    required this.sourceType,
    required this.source,
    required this.proxy,
    this.dialerProxy = '',
    this.enabled = true,
    this.injectIntoGroups = true,
  });

  bool get hasDialerProxy => dialerProxy.trim().isNotEmpty;

  String? get displaySummary => formatCustomProxySummary(proxy);

  CustomNodeEntry copyWith({
    String? id,
    String? name,
    CustomNodeSourceType? sourceType,
    String? source,
    Map<String, dynamic>? proxy,
    String? dialerProxy,
    bool? enabled,
    bool? injectIntoGroups,
  }) {
    return CustomNodeEntry(
      id: id ?? this.id,
      name: name ?? this.name,
      sourceType: sourceType ?? this.sourceType,
      source: source ?? this.source,
      proxy: proxy ?? this.proxy,
      dialerProxy: dialerProxy ?? this.dialerProxy,
      enabled: enabled ?? this.enabled,
      injectIntoGroups: injectIntoGroups ?? this.injectIntoGroups,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'sourceType': sourceType.wireValue,
    'source': source,
    'proxy': deepCopyProxyMap(proxy),
    'dialerProxy': dialerProxy,
    'enabled': enabled,
    'injectIntoGroups': injectIntoGroups,
  };

  static CustomNodeEntry? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final rawProxy = raw['proxy'];
    if (rawProxy is! Map) {
      return null;
    }
    final name = (raw['name'] ?? '').toString().trim();
    if (name.isEmpty) {
      return null;
    }
    final id = (raw['id'] ?? '').toString().trim();
    return CustomNodeEntry(
      id: id.isEmpty ? name : id,
      name: name,
      sourceType: CustomNodeSourceType.fromWire(raw['sourceType']),
      source: raw['source'] is String ? raw['source']! as String : '',
      proxy: deepCopyProxyMap(rawProxy),
      dialerProxy: raw['dialerProxy'] is String
          ? raw['dialerProxy']! as String
          : '',
      enabled: raw['enabled'] is bool ? raw['enabled']! as bool : true,
      injectIntoGroups: raw['injectIntoGroups'] is bool
          ? raw['injectIntoGroups']! as bool
          : true,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CustomNodeEntry &&
            other.id == id &&
            other.name == name &&
            other.sourceType == sourceType &&
            other.source == source &&
            other.dialerProxy == dialerProxy &&
            other.enabled == enabled &&
            other.injectIntoGroups == injectIntoGroups &&
            _deepEquality.equals(other.proxy, proxy);
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    sourceType,
    source,
    dialerProxy,
    enabled,
    injectIntoGroups,
    _deepEquality.hash(proxy),
  );
}

class CustomOverlayConfig {
  final OverseasStunMode stunMode;
  final List<CustomNodeEntry> nodes;

  const CustomOverlayConfig({
    this.stunMode = OverseasStunMode.proxy,
    this.nodes = const <CustomNodeEntry>[],
  });

  int get enabledCount => nodes.where((node) => node.enabled).length;

  CustomOverlayConfig copyWith({
    OverseasStunMode? stunMode,
    List<CustomNodeEntry>? nodes,
  }) {
    return CustomOverlayConfig(
      stunMode: stunMode ?? this.stunMode,
      nodes: nodes ?? this.nodes,
    );
  }

  Map<String, Object?> toJson() => {
    'stunMode': stunMode.wireValue,
    'nodes': [for (final node in nodes) node.toJson()],
  };

  factory CustomOverlayConfig.fromJson(Map<String, Object?>? json) {
    if (json == null) {
      return const CustomOverlayConfig();
    }
    final rawNodes = json['nodes'];
    final nodes = <CustomNodeEntry>[
      if (rawNodes is List)
        for (final item in rawNodes) ?CustomNodeEntry.fromJson(item),
    ];
    return CustomOverlayConfig(
      stunMode: OverseasStunMode.fromWire(json['stunMode']),
      nodes: nodes,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CustomOverlayConfig &&
            other.stunMode == stunMode &&
            const ListEquality<CustomNodeEntry>().equals(other.nodes, nodes);
  }

  @override
  int get hashCode =>
      Object.hash(stunMode, const ListEquality<CustomNodeEntry>().hash(nodes));
}

class CustomOverlayRuntime {
  final OverseasStunMode stunMode;
  final List<Map<String, dynamic>> injectedProxies;
  final List<String> groupMemberNames;
  final List<String> allInjectedNames;
  final Map<String, CustomNodeSkip> skippedNodes;

  const CustomOverlayRuntime({
    this.stunMode = OverseasStunMode.proxy,
    this.injectedProxies = const <Map<String, dynamic>>[],
    this.groupMemberNames = const <String>[],
    this.allInjectedNames = const <String>[],
    this.skippedNodes = const <String, CustomNodeSkip>{},
  });

  bool get hasWarnings => skippedNodes.isNotEmpty;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CustomOverlayRuntime &&
            other.stunMode == stunMode &&
            _deepEquality.equals(other.injectedProxies, injectedProxies) &&
            const ListEquality<String>().equals(
              other.groupMemberNames,
              groupMemberNames,
            ) &&
            const ListEquality<String>().equals(
              other.allInjectedNames,
              allInjectedNames,
            ) &&
            const MapEquality<String, CustomNodeSkip>().equals(
              other.skippedNodes,
              skippedNodes,
            );
  }

  @override
  int get hashCode => Object.hash(
    stunMode,
    _deepEquality.hash(injectedProxies),
    const ListEquality<String>().hash(groupMemberNames),
    const ListEquality<String>().hash(allInjectedNames),
    const MapEquality<String, CustomNodeSkip>().hash(skippedNodes),
  );
}

Map<String, dynamic> normalizeCustomProxy(
  Map<String, dynamic> raw, {
  required String name,
  String? dialerProxy,
}) {
  final normalized = deepCopyProxyMap(raw);
  normalized['name'] = name.trim();
  final type = (normalized['type'] ?? '').toString().toLowerCase();
  if (type != 'http' && !normalized.containsKey('udp')) {
    normalized['udp'] = true;
  }
  final trimmedDialer = dialerProxy?.trim() ?? '';
  if (trimmedDialer.isNotEmpty) {
    normalized['dialer-proxy'] = trimmedDialer;
  } else {
    normalized.remove('dialer-proxy');
  }
  return normalized;
}

String deduplicateCustomNodeName(
  String preferred,
  Iterable<String> existingNames,
) {
  final used = {for (final item in existingNames) item.trim()};
  final base = preferred.trim().isEmpty ? 'Custom Node' : preferred.trim();
  if (!used.contains(base)) {
    return base;
  }
  var index = 2;
  while (used.contains('$base ($index)')) {
    index++;
  }
  return '$base ($index)';
}

CustomOverlayRuntime resolveCustomOverlayRuntime(
  CustomOverlayConfig config, {
  Set<String>? availableOutbounds,
}) {
  final candidates = <CustomNodeEntry>[];
  final candidatesByName = <String, CustomNodeEntry>{};
  for (final node in config.nodes) {
    final trimmedName = node.name.trim();
    if (!node.enabled || trimmedName.isEmpty || node.proxy.isEmpty) {
      continue;
    }
    if (candidatesByName.containsKey(trimmedName)) {
      continue;
    }
    candidates.add(node);
    candidatesByName[trimmedName] = node;
  }

  final externalOutbounds = availableOutbounds == null
      ? null
      : <String>{...availableOutbounds, ...overlayServiceGroupNames};
  final injectedProxies = <Map<String, dynamic>>[];
  final groupMemberNames = <String>[];
  final allInjectedNames = <String>[];
  final skippedNodes = <String, CustomNodeSkip>{};

  CustomNodeSkip? validateDialerChain(CustomNodeEntry start) {
    final startDialer = start.dialerProxy.trim();
    if (startDialer.isEmpty) {
      return null;
    }
    final visited = <String>{start.name.trim()};
    var currentTarget = startDialer;
    var depth = 0;
    while (depth < _maxDialerChainDepth) {
      if (visited.contains(currentTarget)) {
        return (reason: CustomNodeSkipReason.dialerCycle, target: startDialer);
      }
      final nextNode = candidatesByName[currentTarget];
      if (nextNode == null) {
        if (externalOutbounds != null &&
            !externalOutbounds.contains(currentTarget)) {
          return (
            reason: CustomNodeSkipReason.missingDialer,
            target: currentTarget,
          );
        }
        return null;
      }
      visited.add(currentTarget);
      final nextDialer = nextNode.dialerProxy.trim();
      if (nextDialer.isEmpty) {
        return null;
      }
      currentTarget = nextDialer;
      depth++;
    }
    return (reason: CustomNodeSkipReason.dialerCycle, target: startDialer);
  }

  for (final node in candidates) {
    final skip = validateDialerChain(node);
    if (skip != null) {
      skippedNodes[node.id] = skip;
      continue;
    }
    final name = node.name.trim();
    injectedProxies.add(
      normalizeCustomProxy(
        node.proxy,
        name: name,
        dialerProxy: node.dialerProxy,
      ),
    );
    allInjectedNames.add(name);
    if (node.injectIntoGroups) {
      groupMemberNames.add(name);
    }
  }

  return CustomOverlayRuntime(
    stunMode: config.stunMode,
    injectedProxies: injectedProxies,
    groupMemberNames: groupMemberNames,
    allInjectedNames: allInjectedNames,
    skippedNodes: skippedNodes,
  );
}
