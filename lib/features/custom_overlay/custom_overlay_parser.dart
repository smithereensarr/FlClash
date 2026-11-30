import 'dart:convert';

import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/core/controller.dart';

import 'custom_overlay_config.dart';

typedef ParsedCustomProxy = ({
  String name,
  CustomNodeSourceType sourceType,
  String source,
  Map<String, dynamic> proxy,
  String dialerProxy,
});

typedef CustomNodeParseResult = ({
  List<ParsedCustomProxy> proxies,
  List<String> errors,
});

const _directUrlSchemes = {'socks', 'socks5', 'socks5h', 'http', 'https'};

bool _isBase64UserInfo(String raw) {
  if (raw.isEmpty || raw.contains(':') || raw.contains('%')) {
    return false;
  }
  if (raw.length % 4 == 1) {
    return false;
  }
  try {
    final padded = base64.normalize(raw);
    final decoded = utf8.decode(base64.decode(padded));
    return decoded.contains(':');
  } catch (_) {
    return false;
  }
}

(String, String) _parseUserInfo(String userInfo) {
  if (userInfo.isEmpty) {
    return ('', '');
  }
  final colonIndex = userInfo.indexOf(':');
  if (colonIndex >= 0) {
    return (
      Uri.decodeComponent(userInfo.substring(0, colonIndex)),
      Uri.decodeComponent(userInfo.substring(colonIndex + 1)),
    );
  }
  if (_isBase64UserInfo(userInfo)) {
    final decoded = utf8.decode(base64.decode(base64.normalize(userInfo)));
    final idx = decoded.indexOf(':');
    return (decoded.substring(0, idx), decoded.substring(idx + 1));
  }
  return (Uri.decodeComponent(userInfo), '');
}

String _defaultProxyName(Map<String, dynamic> proxy, {String? fragment}) {
  final fromFragment = fragment == null
      ? ''
      : _safeDecodeComponent(fragment).trim();
  if (fromFragment.isNotEmpty) {
    return fromFragment;
  }
  final rawName = (proxy['name'] ?? '').toString().trim();
  if (rawName.isNotEmpty) {
    return rawName;
  }
  final type = (proxy['type'] ?? 'proxy').toString().trim().toUpperCase();
  final server = (proxy['server'] ?? '').toString().trim();
  final port = proxy['port']?.toString().trim() ?? '';
  if (server.isEmpty) {
    return type.isEmpty ? 'Custom Node' : type;
  }
  return port.isEmpty ? '$type $server' : '$type $server:$port';
}

String _safeDecodeComponent(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}

Map<String, dynamic>? tryParseDirectUrlProxy(String input, {String? name}) {
  final trimmed = input.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !_directUrlSchemes.contains(uri.scheme.toLowerCase())) {
    return null;
  }
  final scheme = uri.scheme.toLowerCase();
  final isHttp = scheme == 'http' || scheme == 'https';
  if (uri.host.isEmpty ||
      (!isHttp && !uri.hasPort) ||
      uri.port <= 0 ||
      uri.port > 65535) {
    return null;
  }
  final (username, password) = _parseUserInfo(uri.userInfo);
  final map = <String, dynamic>{
    'type': isHttp ? 'http' : 'socks5',
    'server': uri.host,
    'port': uri.port,
    if (username.isNotEmpty) 'username': username,
    if (password.isNotEmpty) 'password': password,
    if (!isHttp) 'udp': true,
    if (scheme == 'https') 'tls': true,
    if (scheme == 'https') 'skip-cert-verify': true,
  };
  final resolvedName = name?.trim().isNotEmpty == true
      ? name!.trim()
      : _defaultProxyName(map, fragment: uri.fragment);
  map['name'] = resolvedName;
  return map;
}

List<Map<String, dynamic>>? tryParseYamlProxyMaps(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  try {
    final loaded = loadPlainYaml(trimmed);
    if (loaded is Map) {
      final rawProxies = loaded['proxies'];
      if (rawProxies is List) {
        final items = [
          for (final item in rawProxies)
            if (item is Map) deepCopyProxyMap(item),
        ];
        return items.isEmpty ? null : items;
      }
      if (loaded.containsKey('type') || loaded.containsKey('server')) {
        return [deepCopyProxyMap(loaded)];
      }
      return null;
    }
    if (loaded is List) {
      final items = [
        for (final item in loaded)
          if (item is Map) deepCopyProxyMap(item),
      ];
      return items.isEmpty ? null : items;
    }
  } catch (_) {
    return null;
  }
  return null;
}

List<String> _splitNonEmptyLines(String input) {
  return [
    for (final raw in input.split(RegExp(r'\r?\n')))
      if (raw.trim().isNotEmpty && !raw.trim().startsWith('#')) raw.trim(),
  ];
}

Future<CustomNodeParseResult> parseAndValidateCustomNodes({
  required String input,
  required CoreController core,
  required String invalidMessage,
  String? preferredName,
  String? overrideDialerProxy,
}) async {
  final trimmed = input.trim();
  if (trimmed.isEmpty) {
    return (proxies: const <ParsedCustomProxy>[], errors: <String>[]);
  }
  final lines = _splitNonEmptyLines(trimmed);
  final looksLikeShareLinks =
      lines.isNotEmpty && lines.every(isCustomNodeShareLink);

  final candidates = <ParsedCustomProxy>[];
  final directIndices = <int>{};
  final errors = <String>[];

  if (looksLikeShareLinks) {
    final coreLines = <int, String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final direct = tryParseDirectUrlProxy(line);
      if (direct != null) {
        directIndices.add(candidates.length);
        candidates.add((
          name: _defaultProxyName(direct),
          sourceType: CustomNodeSourceType.shareLink,
          source: line,
          proxy: normalizeCustomProxy(direct, name: _defaultProxyName(direct)),
          dialerProxy: '',
        ));
      } else {
        coreLines[i] = line;
      }
    }
    if (coreLines.isNotEmpty) {
      final orderedCoreLines = coreLines.values.toList();
      try {
        final decoded = await core.decodeShareLinks(orderedCoreLines);
        for (var i = 0; i < orderedCoreLines.length; i++) {
          final line = orderedCoreLines[i];
          if (i >= decoded.length || decoded[i].isEmpty) {
            errors.add(invalidMessage);
            continue;
          }
          for (final rawMap in decoded[i]) {
            final copy = deepCopyProxyMap(rawMap);
            final dialer = (copy.remove('dialer-proxy') ?? '')
                .toString()
                .trim();
            final name = _defaultProxyName(copy);
            candidates.add((
              name: name,
              sourceType: CustomNodeSourceType.shareLink,
              source: line,
              proxy: normalizeCustomProxy(copy, name: name),
              dialerProxy: dialer,
            ));
          }
        }
      } catch (error) {
        errors.add('$invalidMessage ($error)');
      }
    }
  } else {
    final yamlMaps = tryParseYamlProxyMaps(trimmed);
    if (yamlMaps == null || yamlMaps.isEmpty) {
      return (proxies: const <ParsedCustomProxy>[], errors: [invalidMessage]);
    }
    for (final rawMap in yamlMaps) {
      final copy = deepCopyProxyMap(rawMap);
      final dialer = (copy.remove('dialer-proxy') ?? '').toString().trim();
      final name = _defaultProxyName(copy);
      final normalized = normalizeCustomProxy(copy, name: name);
      final sourceYaml = yamlMaps.length == 1
          ? trimmed
          : yaml.encode(
              dialer.isEmpty
                  ? normalized
                  : {...normalized, 'dialer-proxy': dialer},
            );
      candidates.add((
        name: name,
        sourceType: CustomNodeSourceType.yaml,
        source: sourceYaml,
        proxy: normalized,
        dialerProxy: dialer,
      ));
    }
  }

  if (candidates.isEmpty) {
    return (
      proxies: const <ParsedCustomProxy>[],
      errors: errors.isEmpty ? [invalidMessage] : errors,
    );
  }

  final adjusted = <ParsedCustomProxy>[];
  for (var i = 0; i < candidates.length; i++) {
    final item = candidates[i];
    final name =
        candidates.length == 1 && preferredName?.trim().isNotEmpty == true
        ? preferredName!.trim()
        : item.name;
    final dialer = overrideDialerProxy != null
        ? overrideDialerProxy.trim()
        : item.dialerProxy;
    adjusted.add((
      name: name,
      sourceType: item.sourceType,
      source: item.source,
      proxy: normalizeCustomProxy(item.proxy, name: name),
      dialerProxy: dialer,
    ));
  }

  try {
    final issues = await core.validateProxies([
      for (final item in adjusted) item.proxy,
    ]);
    final valid = <ParsedCustomProxy>[];
    for (var i = 0; i < adjusted.length; i++) {
      final issue = issues[i];
      if (issue != null && issue.isNotEmpty) {
        errors.add('${adjusted[i].name}: $issue');
      } else {
        valid.add(adjusted[i]);
      }
    }
    return (proxies: valid, errors: errors);
  } catch (_) {
    final valid = <ParsedCustomProxy>[];
    for (var i = 0; i < adjusted.length; i++) {
      if (directIndices.contains(i)) {
        valid.add(adjusted[i]);
      } else {
        errors.add(invalidMessage);
      }
    }
    return (proxies: valid, errors: errors);
  }
}
