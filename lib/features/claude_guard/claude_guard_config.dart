import 'package:collection/collection.dart';
import 'package:fl_clash/common/constant.dart';

const claudeGuardPrefsKey = 'claude_guard_config';
const claudeGuardNodeName = 'Claude Guard';
const claudeGuardRelayName = 'Claude Guard Relay';
const claudeGuardGoogleGroupName = '🌐 谷歌服务';
const claudeGuardAppleGroupName = '🍎 苹果服务';
const claudeGuardFallbackGroupName = '🐟 兜底分流';
const claudeGuardOverlayProxiesKey = 'x-claude-guard-proxies';
const claudeGuardOverlayGroupMemberKey = 'x-claude-guard-group-member';
const claudeGuardOverlayServiceGroupsKey = 'x-claude-guard-service-groups';
const claudeGuardOverlayCnRulesKey = 'x-claude-guard-cn-rules';
const claudeGuardOverlayFallbackRulesKey = 'x-claude-guard-fallback-rules';

const guardShareLinkSchemes = <String>{...shareLinkSchemes, 'http', 'https'};

const _deepEquality = DeepCollectionEquality();

bool isGuardShareLink(String input) {
  final trimmed = input.trim();
  final idx = trimmed.indexOf('://');
  if (idx <= 0) {
    return false;
  }
  final scheme = trimmed.substring(0, idx).toLowerCase();
  return guardShareLinkSchemes.contains(scheme);
}

Map<String, dynamic>? _cloneProxyMap(Object? raw) {
  if (raw is! Map) {
    return null;
  }
  return _deepCopyMap(raw);
}

Map<String, dynamic> _deepCopyMap(Map<dynamic, dynamic> source) {
  return {
    for (final entry in source.entries)
      entry.key.toString(): _deepCopyValue(entry.value),
  };
}

dynamic _deepCopyValue(dynamic value) {
  if (value is Map) {
    return _deepCopyMap(value);
  }
  if (value is List) {
    return [for (final item in value) _deepCopyValue(item)];
  }
  return value;
}

String? _formatProxySummary(Map<String, dynamic>? proxy) {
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

enum ClaudeGuardStatus {
  active,
  blockedNoNode,
  blockedInvalidNode,
  blockedDialerInvalid,
  blockedDialerMissing,
  blockedTunInactive;

  bool get isActive => this == ClaudeGuardStatus.active;
}

class ClaudeGuardConfig {
  final String nodeLink;
  final Map<String, dynamic>? parsedProxy;
  final String dialerProxy;
  final Map<String, dynamic>? parsedDialerProxy;
  final String? parseError;
  final String? dialerError;
  final bool launchLockEnabled;

  const ClaudeGuardConfig({
    this.nodeLink = '',
    this.parsedProxy,
    this.dialerProxy = '',
    this.parsedDialerProxy,
    this.parseError,
    this.dialerError,
    this.launchLockEnabled = true,
  });

  bool get hasNodeLink => nodeLink.trim().isNotEmpty;

  bool get hasDialerProxy => dialerProxy.trim().isNotEmpty;

  bool get isDialerShareLink => isGuardShareLink(dialerProxy);

  bool get hasNamedDialerProxy => hasDialerProxy && !isDialerShareLink;

  String? get nodeDisplaySummary => _formatProxySummary(parsedProxy);

  String? get dialerDisplaySummary => _formatProxySummary(parsedDialerProxy);

  bool hasSameRoutingConfig(ClaudeGuardConfig other) {
    return other.nodeLink == nodeLink &&
        other.dialerProxy == dialerProxy &&
        other.parseError == parseError &&
        other.dialerError == dialerError &&
        _deepEquality.equals(other.parsedProxy, parsedProxy) &&
        _deepEquality.equals(other.parsedDialerProxy, parsedDialerProxy);
  }

  ClaudeGuardConfig copyWith({
    String? nodeLink,
    Map<String, dynamic>? parsedProxy,
    bool clearParsedProxy = false,
    String? dialerProxy,
    Map<String, dynamic>? parsedDialerProxy,
    bool clearParsedDialerProxy = false,
    String? parseError,
    bool clearParseError = false,
    String? dialerError,
    bool clearDialerError = false,
    bool? launchLockEnabled,
  }) {
    return ClaudeGuardConfig(
      nodeLink: nodeLink ?? this.nodeLink,
      parsedProxy: clearParsedProxy ? null : (parsedProxy ?? this.parsedProxy),
      dialerProxy: dialerProxy ?? this.dialerProxy,
      parsedDialerProxy: clearParsedDialerProxy
          ? null
          : (parsedDialerProxy ?? this.parsedDialerProxy),
      parseError: clearParseError ? null : (parseError ?? this.parseError),
      dialerError: clearDialerError ? null : (dialerError ?? this.dialerError),
      launchLockEnabled: launchLockEnabled ?? this.launchLockEnabled,
    );
  }

  Map<String, Object?> toJson() => {
    'nodeLink': nodeLink,
    'parsedProxy': ?parsedProxy,
    'dialerProxy': dialerProxy,
    'parsedDialerProxy': ?parsedDialerProxy,
    'parseError': ?parseError,
    'dialerError': ?dialerError,
    'launchLockEnabled': launchLockEnabled,
  };

  factory ClaudeGuardConfig.fromJson(Map<String, Object?>? json) {
    if (json == null) {
      return const ClaudeGuardConfig();
    }
    return ClaudeGuardConfig(
      nodeLink: json['nodeLink'] is String ? json['nodeLink']! as String : '',
      parsedProxy: _cloneProxyMap(json['parsedProxy']),
      dialerProxy: json['dialerProxy'] is String
          ? json['dialerProxy']! as String
          : '',
      parsedDialerProxy: _cloneProxyMap(json['parsedDialerProxy']),
      parseError: json['parseError'] is String
          ? json['parseError']! as String
          : null,
      dialerError: json['dialerError'] is String
          ? json['dialerError']! as String
          : null,
      launchLockEnabled: json['launchLockEnabled'] is bool
          ? json['launchLockEnabled']! as bool
          : true,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClaudeGuardConfig &&
            other.launchLockEnabled == launchLockEnabled &&
            hasSameRoutingConfig(other);
  }

  @override
  int get hashCode => Object.hash(
    nodeLink,
    dialerProxy,
    parseError,
    dialerError,
    launchLockEnabled,
    _deepEquality.hash(parsedProxy),
    _deepEquality.hash(parsedDialerProxy),
  );
}

class ClaudeGuardRuntime {
  final ClaudeGuardStatus status;
  final Map<String, dynamic>? guardProxy;
  final Map<String, dynamic>? relayProxy;
  final String? missingDialerName;

  const ClaudeGuardRuntime({
    required this.status,
    this.guardProxy,
    this.relayProxy,
    this.missingDialerName,
  });

  bool get isActive => status.isActive && guardProxy != null;

  List<Map<String, dynamic>> get injectedProxies => [?guardProxy, ?relayProxy];

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ClaudeGuardRuntime &&
            other.status == status &&
            other.missingDialerName == missingDialerName &&
            _deepEquality.equals(other.guardProxy, guardProxy) &&
            _deepEquality.equals(other.relayProxy, relayProxy);
  }

  @override
  int get hashCode => Object.hash(
    status,
    missingDialerName,
    _deepEquality.hash(guardProxy),
    _deepEquality.hash(relayProxy),
  );
}

Map<String, dynamic> normalizeGuardProxy(
  Map<String, dynamic> raw, {
  required String name,
  String? dialerProxy,
}) {
  final normalized = _deepCopyMap(raw);
  normalized['name'] = name;
  final type = (normalized['type'] ?? '').toString().toLowerCase();
  if (type != 'http' && !normalized.containsKey('udp')) {
    normalized['udp'] = true;
  }
  if (dialerProxy != null && dialerProxy.isNotEmpty) {
    normalized['dialer-proxy'] = dialerProxy;
  } else {
    normalized.remove('dialer-proxy');
  }
  return normalized;
}

ClaudeGuardRuntime resolveClaudeGuardRuntime(
  ClaudeGuardConfig config, {
  required bool effectiveTunEnabled,
  Set<String>? availableOutbounds,
}) {
  if (!effectiveTunEnabled) {
    return const ClaudeGuardRuntime(
      status: ClaudeGuardStatus.blockedTunInactive,
    );
  }
  if (!config.hasNodeLink) {
    return const ClaudeGuardRuntime(status: ClaudeGuardStatus.blockedNoNode);
  }
  final parsedNode = config.parsedProxy;
  if (parsedNode == null || config.parseError != null) {
    return const ClaudeGuardRuntime(
      status: ClaudeGuardStatus.blockedInvalidNode,
    );
  }
  if (config.hasDialerProxy) {
    final trimmedDialer = config.dialerProxy.trim();
    if (config.isDialerShareLink) {
      final parsedRelay = config.parsedDialerProxy;
      if (parsedRelay == null || config.dialerError != null) {
        return const ClaudeGuardRuntime(
          status: ClaudeGuardStatus.blockedDialerInvalid,
        );
      }
      return ClaudeGuardRuntime(
        status: ClaudeGuardStatus.active,
        guardProxy: normalizeGuardProxy(
          parsedNode,
          name: claudeGuardNodeName,
          dialerProxy: claudeGuardRelayName,
        ),
        relayProxy: normalizeGuardProxy(
          parsedRelay,
          name: claudeGuardRelayName,
        ),
      );
    }
    if (availableOutbounds == null ||
        !availableOutbounds.contains(trimmedDialer)) {
      return ClaudeGuardRuntime(
        status: ClaudeGuardStatus.blockedDialerMissing,
        missingDialerName: trimmedDialer,
      );
    }
    return ClaudeGuardRuntime(
      status: ClaudeGuardStatus.active,
      guardProxy: normalizeGuardProxy(
        parsedNode,
        name: claudeGuardNodeName,
        dialerProxy: trimmedDialer,
      ),
    );
  }
  return ClaudeGuardRuntime(
    status: ClaudeGuardStatus.active,
    guardProxy: normalizeGuardProxy(parsedNode, name: claudeGuardNodeName),
  );
}
