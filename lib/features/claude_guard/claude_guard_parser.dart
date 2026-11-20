import 'dart:convert';

import 'package:fl_clash/core/controller.dart';

import 'claude_guard_config.dart';

typedef GuardLinkParseResult = ({Map<String, dynamic>? proxy, String? error});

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

Map<String, dynamic>? tryParseDirectUrlProxy(
  String input, {
  String name = claudeGuardNodeName,
}) {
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
  return <String, dynamic>{
    'name': name,
    'type': isHttp ? 'http' : 'socks5',
    'server': uri.host,
    'port': uri.port,
    if (username.isNotEmpty) 'username': username,
    if (password.isNotEmpty) 'password': password,
    if (!isHttp) 'udp': true,
    if (scheme == 'https') 'tls': true,
    if (scheme == 'https') 'skip-cert-verify': true,
  };
}

Future<GuardLinkParseResult> parseAndValidateGuardLink({
  required String link,
  required CoreController core,
  required String proxyName,
  required String invalidMessage,
}) async {
  final trimmed = link.trim();
  if (trimmed.isEmpty) {
    return (proxy: null, error: null);
  }
  if (!isGuardShareLink(trimmed)) {
    return (proxy: null, error: invalidMessage);
  }
  Map<String, dynamic>? candidate = tryParseDirectUrlProxy(
    trimmed,
    name: proxyName,
  );
  if (candidate == null) {
    try {
      final decoded = await core.decodeShareLinks([trimmed]);
      if (decoded.isEmpty || decoded.first.isEmpty) {
        return (proxy: null, error: invalidMessage);
      }
      candidate = Map<String, dynamic>.from(decoded.first.first);
    } catch (error) {
      return (proxy: null, error: '$invalidMessage ($error)');
    }
  }
  final normalized = normalizeGuardProxy(candidate, name: proxyName);
  try {
    final issues = await core.validateProxies([normalized]);
    if (issues.isNotEmpty) {
      return (proxy: null, error: issues.values.first);
    }
  } catch (_) {
    // Offline or starting Core: keep structurally valid direct URL proxy.
    if (tryParseDirectUrlProxy(trimmed, name: proxyName) == null) {
      return (proxy: null, error: invalidMessage);
    }
  }
  return (proxy: normalized, error: null);
}
