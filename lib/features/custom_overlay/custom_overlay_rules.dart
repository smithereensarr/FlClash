import 'custom_overlay_config.dart';

const overlayStunExactDomains = <String>['stun.voip.blackberry.com'];

const overlayStunSuffixes = <String>[
  'stun.l.google.com',
  'stun1.l.google.com',
  'stun2.l.google.com',
  'stun3.l.google.com',
  'stun4.l.google.com',
  'stun.cloudflare.com',
  'stun.twilio.com',
  'stunprotocol.org',
  'stun.nextcloud.com',
  'stun.ekiga.net',
  'stun.ideasip.com',
  'stun.schlund.de',
  'stun.sipgate.net',
  'stun.voiparound.com',
  'stun.voipbuster.com',
  'stun.voipstunt.com',
  'stun.counterpath.com',
  'stun.xten.com',
  'stun.services.mozilla.com',
];

const overlayBlockedDohDomains = <String>[
  'dns.google',
  'dns.google.com',
  'cloudflare-dns.com',
  'mozilla.cloudflare-dns.com',
  'dns.cloudflare.com',
  'dns.quad9.net',
  'doh.opendns.com',
  'doh.umbrella.com',
  'dns.adguard-dns.com',
  'dns.adguard.com',
  'dns.nextdns.io',
  'doh.dns.sb',
  'dns.alidns.com',
  'doh.pub',
  'sm2.doh.pub',
  'doh.360.cn',
  'dns.twnic.tw',
  'doh.cleanbrowsing.org',
  'freedns.controld.com',
  'doh.mullvad.net',
];

const _domesticBootstrapDns = <String>['223.5.5.5', '119.29.29.29'];

const _domesticDohServers = <String>[
  'https://dns.alidns.com/dns-query',
  'https://doh.pub/dns-query',
];

const _domesticDirectDohServers = <String>[
  'https://dns.alidns.com/dns-query#DIRECT',
  'https://doh.pub/dns-query#DIRECT',
];

const _overseasDohServers = <String>[
  'https://1.1.1.1/dns-query',
  'https://8.8.8.8/dns-query',
];

const _defaultFakeIpFilter = <String>[
  '*.lan',
  '*.local',
  '*.localhost',
  'localhost.ptlogin2.qq.com',
  'localhost.sec.qq.com',
  '+.msftconnecttest.com',
  '+.msftncsi.com',
  'time.*.com',
  'ntp.*.com',
  'geosite:private',
  'geosite:cn',
];

const overlayCnDirectRules = <String>[
  'GEOSITE,private,DIRECT',
  'GEOIP,LAN,DIRECT,no-resolve',
  'GEOSITE,cn,DIRECT',
  'GEOIP,CN,DIRECT,no-resolve',
];

enum OverlayServiceGroupMode {
  proxyFirst('proxy-first'),
  directFirst('direct-first'),
  fallbackFirst('fallback-first');

  final String wireValue;

  const OverlayServiceGroupMode(this.wireValue);
}

const overlayServiceGroups = <({String name, OverlayServiceGroupMode mode})>[
  (name: overlayGoogleGroupName, mode: OverlayServiceGroupMode.proxyFirst),
  (name: overlayAppleGroupName, mode: OverlayServiceGroupMode.directFirst),
  (name: overlayFallbackGroupName, mode: OverlayServiceGroupMode.fallbackFirst),
];

const overlayServiceGroupRules = <String>[
  'GEOSITE,youtube,$overlayGoogleGroupName',
  'GEOSITE,google-gemini,$overlayGoogleGroupName',
  'GEOSITE,google-deepmind,$overlayGoogleGroupName',
  'GEOSITE,google-play,$overlayGoogleGroupName',
  'GEOSITE,googlefcm,$overlayGoogleGroupName',
  'GEOSITE,google,$overlayGoogleGroupName',
  'GEOSITE,apple-intelligence,$overlayAppleGroupName',
  'GEOSITE,apple-tvplus,$overlayAppleGroupName',
  'GEOSITE,icloudprivaterelay,$overlayAppleGroupName',
  'GEOSITE,icloud,$overlayAppleGroupName',
  'GEOSITE,apple-dev,$overlayAppleGroupName',
  'GEOSITE,apple-update,$overlayAppleGroupName',
  'GEOSITE,apple,$overlayAppleGroupName',
];

String _overseasStunWildcardRule(String target) =>
    'AND,((OR,((DOMAIN-WILDCARD,stun.*),(DOMAIN-WILDCARD,*.stun.*),'
    '(DOMAIN-WILDCARD,turn.*),(DOMAIN-WILDCARD,*.turn.*))),'
    '(NOT,((GEOSITE,cn))),(NOT,((GEOSITE,private))),'
    '(NOT,((DOMAIN-SUFFIX,cn))),(NOT,((GEOIP,LAN,no-resolve))),'
    '(NOT,((GEOIP,CN,no-resolve)))),$target';

String _overseasStunUdpPortRule(String target) =>
    'AND,((NETWORK,UDP),(DST-PORT,3478/3479/5349/5350/19302-19309),'
    '(NOT,((GEOSITE,cn))),(NOT,((GEOSITE,private))),'
    '(NOT,((DOMAIN-SUFFIX,cn))),(NOT,((GEOIP,LAN,no-resolve))),'
    '(NOT,((GEOIP,CN,no-resolve)))),$target';

String _overseasStunTcpPortRule(String target) =>
    'AND,((NETWORK,TCP),(DST-PORT,3478/5349/19302),'
    '(NOT,((GEOSITE,cn))),(NOT,((GEOSITE,private))),'
    '(NOT,((DOMAIN-SUFFIX,cn))),(NOT,((GEOIP,LAN,no-resolve))),'
    '(NOT,((GEOIP,CN,no-resolve)))),$target';

List<String> overlayAntiLeakRules(OverseasStunMode stunMode) {
  final stunTarget = stunMode == OverseasStunMode.block
      ? 'REJECT-DROP'
      : overlayFallbackGroupName;
  return <String>[
    'DST-PORT,853,REJECT-DROP',
    for (final domain in overlayBlockedDohDomains)
      'DOMAIN-SUFFIX,$domain,REJECT-DROP',
    for (final domain in overlayStunExactDomains) 'DOMAIN,$domain,$stunTarget',
    for (final suffix in overlayStunSuffixes)
      'DOMAIN-SUFFIX,$suffix,$stunTarget',
    _overseasStunWildcardRule(stunTarget),
    _overseasStunUdpPortRule(stunTarget),
    _overseasStunTcpPortRule(stunTarget),
  ];
}

List<String> overlayPinnedRules(OverseasStunMode stunMode) => <String>[
  ...overlayAntiLeakRules(stunMode),
  ...overlayServiceGroupRules,
];

List<String> overlayFallbackRules() => const <String>[
  'MATCH,$overlayFallbackGroupName',
];

const _commaPayloadRuleTypes = <String>{
  'NOT',
  'OR',
  'AND',
  'SUB-RULE',
  'DOMAIN-REGEX',
  'PROCESS-NAME-REGEX',
  'PROCESS-PATH-REGEX',
};

const _ipRuleTypesNeedingNoResolve = <String>{
  'IP-CIDR',
  'IP-CIDR6',
  'GEOIP',
  'IP-ASN',
  'IP-SUFFIX',
};

class _ParsedRule {
  final String type;
  final String payload;
  final String target;
  final List<String> params;

  const _ParsedRule({
    required this.type,
    required this.payload,
    required this.target,
    required this.params,
  });

  bool get hasSrc => params.any((param) => param.trim().toLowerCase() == 'src');
}

_ParsedRule _parseRule(String raw) {
  final item = [for (final part in raw.split(',')) part.trim()];
  if (item.isEmpty) {
    return const _ParsedRule(type: '', payload: '', target: '', params: []);
  }
  final type = item[0].toUpperCase();
  if (item.length == 1) {
    return _ParsedRule(type: type, payload: '', target: '', params: const []);
  }
  if (type == 'MATCH') {
    return _ParsedRule(
      type: type,
      payload: '',
      target: item[1],
      params: const [],
    );
  }
  if (_commaPayloadRuleTypes.contains(type)) {
    final target = item.last;
    final payload = item.sublist(1, item.length - 1).join(',');
    return _ParsedRule(
      type: type,
      payload: payload,
      target: target,
      params: const [],
    );
  }
  final payload = item[1];
  final target = item.length > 2 ? item[2] : '';
  final params = item.length > 3 ? item.sublist(3) : const <String>[];
  return _ParsedRule(
    type: type,
    payload: payload,
    target: target,
    params: params,
  );
}

String? _firstMatchTarget(Iterable<String> rules) {
  for (final rule in rules) {
    final parsed = _parseRule(rule);
    if (parsed.type == 'MATCH' && parsed.target.isNotEmpty) {
      return parsed.target;
    }
  }
  return null;
}

bool _isDirectLikeTarget(String target, Set<String> directGroups) {
  final trimmed = target.trim();
  return trimmed.toUpperCase() == 'DIRECT' || directGroups.contains(trimmed);
}

const _maxGroupResolutionDepth = 8;

Set<String> _directFirstSelectGroupNames(Object? rawGroups) {
  if (rawGroups is! List || rawGroups.isEmpty) {
    return const <String>{};
  }
  final firstTargetBySelect = <String, String>{};
  for (final item in rawGroups) {
    if (item is! Map) {
      continue;
    }
    final type = (item['type'] ?? '').toString().trim().toLowerCase();
    if (type != 'select') {
      continue;
    }
    final name = (item['name'] ?? '').toString().trim();
    if (name.isEmpty) {
      continue;
    }
    final rawProxies = item['proxies'];
    if (rawProxies is! List || rawProxies.isEmpty) {
      continue;
    }
    final first = rawProxies.first.toString().trim();
    if (first.isNotEmpty) {
      firstTargetBySelect[name] = first;
    }
  }
  final result = <String>{};
  for (final name in firstTargetBySelect.keys) {
    var current = firstTargetBySelect[name];
    final visited = <String>{name};
    var depth = 0;
    while (current != null && depth < _maxGroupResolutionDepth) {
      if (current.toUpperCase() == 'DIRECT') {
        result.add(name);
        break;
      }
      if (!visited.add(current)) {
        break;
      }
      current = firstTargetBySelect[current];
      depth++;
    }
  }
  return result;
}

Set<String> _ipCidrRuleProviderNames(Object? rawProviders) {
  if (rawProviders is! Map || rawProviders.isEmpty) {
    return const <String>{};
  }
  final result = <String>{};
  for (final entry in rawProviders.entries) {
    final value = entry.value;
    if (value is! Map) {
      continue;
    }
    final behavior = (value['behavior'] ?? '').toString().trim().toLowerCase();
    if (behavior == 'ipcidr') {
      final name = entry.key.toString().trim();
      if (name.isNotEmpty) {
        result.add(name);
      }
    }
  }
  return result;
}

bool _hasCnDirectRule(Iterable<String> rules, Set<String> directGroups) {
  for (final rule in rules) {
    final parsed = _parseRule(rule);
    if (parsed.type == 'GEOSITE' &&
        parsed.payload.toLowerCase() == 'cn' &&
        _isDirectLikeTarget(parsed.target, directGroups)) {
      return true;
    }
  }
  return false;
}

bool _hasPrivateDomainDirectRule(
  Iterable<String> rules,
  Set<String> directGroups,
) {
  for (final rule in rules) {
    final parsed = _parseRule(rule);
    if (parsed.type == 'GEOSITE' &&
        parsed.payload.toLowerCase() == 'private' &&
        _isDirectLikeTarget(parsed.target, directGroups)) {
      return true;
    }
  }
  return false;
}

bool _hasLanIpDirectRule(Iterable<String> rules, Set<String> directGroups) {
  for (final rule in rules) {
    final parsed = _parseRule(rule);
    if (parsed.hasSrc || !_isDirectLikeTarget(parsed.target, directGroups)) {
      continue;
    }
    final payload = parsed.payload.toLowerCase();
    if (parsed.type == 'GEOIP' && (payload == 'lan' || payload == 'private')) {
      return true;
    }
    if (parsed.type == 'IP-CIDR' && payload == '192.168.0.0/16') {
      return true;
    }
  }
  return false;
}

({int index, String target})? _findFirstGeoIpCnDirect(
  List<String> rules,
  Set<String> directGroups,
) {
  for (var i = 0; i < rules.length; i++) {
    final parsed = _parseRule(rules[i]);
    if (parsed.type == 'GEOIP' &&
        parsed.payload.toLowerCase() == 'cn' &&
        !parsed.hasSrc &&
        _isDirectLikeTarget(parsed.target, directGroups)) {
      return (
        index: i,
        target: parsed.target.toUpperCase() == 'DIRECT'
            ? 'DIRECT'
            : parsed.target,
      );
    }
  }
  return null;
}

List<String> _buildFinalRules({
  required List<String> pinnedRules,
  required List<String> profileRules,
  required List<String> fallbackRules,
  required Set<String> directGroups,
}) {
  final kept = <String>[
    for (final rule in profileRules)
      if (fallbackRules.isEmpty || _parseRule(rule).type != 'MATCH') rule,
  ];
  final hasPrivate = _hasPrivateDomainDirectRule(kept, directGroups);
  final hasLan = _hasLanIpDirectRule(kept, directGroups);
  final hasCnDomain = _hasCnDirectRule(kept, directGroups);
  final anchor = _findFirstGeoIpCnDirect(kept, directGroups);

  final merged = <String>[...pinnedRules];
  if (anchor != null) {
    merged.addAll(kept.sublist(0, anchor.index));
    if (!hasPrivate) {
      merged.add('GEOSITE,private,DIRECT');
    }
    if (!hasLan) {
      merged.add('GEOIP,LAN,DIRECT,no-resolve');
    }
    if (!hasCnDomain) {
      merged.add('GEOSITE,cn,${anchor.target}');
    }
    merged.addAll(kept.sublist(anchor.index));
  } else {
    merged.addAll(kept);
    if (fallbackRules.isNotEmpty) {
      if (!hasPrivate) {
        merged.add('GEOSITE,private,DIRECT');
      }
      if (!hasLan) {
        merged.add('GEOIP,LAN,DIRECT,no-resolve');
      }
      if (!hasCnDomain) {
        merged.add('GEOSITE,cn,DIRECT');
      }
      merged.add('GEOIP,CN,DIRECT,no-resolve');
    }
  }
  merged.addAll(fallbackRules);
  return merged;
}

bool _isStunBypassEntry(String entry) {
  final lower = entry.toLowerCase();
  return lower.contains('stun') || lower.contains('turn');
}

List<String> _sanitizedFakeIpFilter(Object? existing) {
  final result = <String>[..._defaultFakeIpFilter];
  if (existing is List) {
    for (final item in existing) {
      final text = item.toString().trim();
      if (text.isEmpty ||
          _isStunBypassEntry(text) ||
          text.contains(',') ||
          result.contains(text)) {
        continue;
      }
      result.add(text);
    }
  }
  return result;
}

Map<String, dynamic> hardenOverlayDns(
  Map<String, dynamic> rawDns,
  OverseasStunMode stunMode,
) {
  final dns = Map<String, dynamic>.from(rawDns);
  final stunDnsValue = stunMode == OverseasStunMode.block
      ? 'rcode://refused'
      : List<String>.from(_overseasDohServers);

  final policy = <String, dynamic>{};
  if (dns['nameserver-policy'] is Map) {
    for (final entry in (dns['nameserver-policy'] as Map).entries) {
      policy[entry.key.toString()] = entry.value;
    }
  }
  for (final domain in overlayStunExactDomains) {
    policy[domain] = stunDnsValue;
  }
  for (final suffix in overlayStunSuffixes) {
    policy['+.$suffix'] = stunDnsValue;
  }
  policy['geosite:cn,private'] = List<String>.from(_domesticDirectDohServers);

  final fakeIpRange = dns['fake-ip-range'];
  final validRange = fakeIpRange is String && fakeIpRange.trim().isNotEmpty
      ? fakeIpRange.trim()
      : '198.18.0.1/16';

  dns
    ..['enable'] = true
    ..['ipv6'] = false
    ..['respect-rules'] = true
    ..['prefer-h3'] = false
    ..['enhanced-mode'] = 'fake-ip'
    ..['fake-ip-range'] = validRange
    ..['fake-ip-filter-mode'] = 'blacklist'
    ..['fake-ip-filter'] = _sanitizedFakeIpFilter(dns['fake-ip-filter'])
    ..['default-nameserver'] = List<String>.from(_domesticBootstrapDns)
    ..['proxy-server-nameserver'] = List<String>.from(_domesticDohServers)
    ..['direct-nameserver'] = List<String>.from(_domesticDohServers)
    ..['direct-nameserver-follow-policy'] = false
    ..['nameserver'] = List<String>.from(_overseasDohServers)
    ..['nameserver-policy'] = policy
    ..remove('fallback')
    ..remove('fallback-filter');
  return dns;
}

Map<String, dynamic> hardenOverlaySniffer(Object? rawSniffer) {
  final sniffer = rawSniffer is Map
      ? Map<String, dynamic>.from(rawSniffer)
      : <String, dynamic>{};
  final sniff = sniffer['sniff'] is Map
      ? Map<String, dynamic>.from(sniffer['sniff'] as Map)
      : <String, dynamic>{};
  sniff.putIfAbsent(
    'HTTP',
    () => {
      'ports': ['80', '8080-8880'],
      'override-destination': true,
    },
  );
  sniff.putIfAbsent(
    'TLS',
    () => {
      'ports': ['443', '8443'],
    },
  );
  sniff.putIfAbsent(
    'QUIC',
    () => {
      'ports': ['443', '8443'],
    },
  );
  sniffer
    ..['enable'] = true
    ..['override-destination'] = true
    ..['force-dns-mapping'] = true
    ..['parse-pure-ip'] = true
    ..['sniff'] = sniff;
  return sniffer;
}

Map<String, dynamic> hardenOverlayTun(
  Map<String, dynamic> rawTun, {
  required bool enforceStrictRoute,
}) {
  final tun = Map<String, dynamic>.from(rawTun);
  final hijack = <String>[
    if (tun['dns-hijack'] is List)
      for (final item in tun['dns-hijack'] as List) item.toString(),
  ];
  for (final required in const ['any:53', 'tcp://any:53']) {
    if (!hijack.contains(required)) {
      hijack.add(required);
    }
  }
  tun['auto-route'] = true;
  tun['auto-detect-interface'] = true;
  tun['dns-hijack'] = hijack;
  if (enforceStrictRoute && !tun.containsKey('strict-route')) {
    tun['strict-route'] = true;
  }
  return tun;
}

List<Map<String, dynamic>> _mergeProxies(
  Object? existingProxies,
  List<Map<String, dynamic>> injected,
) {
  final injectedNames = {
    for (final proxy in injected) proxy['name']?.toString() ?? '',
  };
  return [
    if (existingProxies is List)
      for (final item in existingProxies)
        if (item is Map && !injectedNames.contains(item['name']?.toString()))
          Map<String, dynamic>.from(item),
    ...injected,
  ];
}

const _builtinNonProxyTargets = <String>{
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'PASS',
  'COMPATIBLE',
};

const _skippedFirstGroupTargets = <String>{
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'PASS',
};

bool _isTruthyFlag(Object? value) =>
    value == true || value.toString().trim().toLowerCase() == 'true';

String _exactNamesExcludePattern(List<String> names) {
  if (names.length == 1) {
    return '^${RegExp.escape(names.first)}\$';
  }
  final escaped = [for (final name in names) RegExp.escape(name)];
  return '^(?:${escaped.join('|')})\$';
}

String _appendExcludeFilter(Object? existing, String pattern) {
  final raw = (existing ?? '').toString().trim();
  if (raw.isEmpty) {
    return pattern;
  }
  final segments = [
    for (final part in raw.split('`'))
      if (part.isNotEmpty) part,
  ];
  if (segments.contains(pattern)) {
    return segments.join('`');
  }
  return [...segments, pattern].join('`');
}

Map<String, Set<String>> _blockedGroupsByCustomNode(
  Object? rawGroups,
  List<Map<String, dynamic>> injectedProxies, {
  List<String> serviceGroupCandidates = const <String>[],
}) {
  final edges = <String, List<String>>{};
  final groupNames = <String>{...overlayServiceGroupNames};
  if (rawGroups is List) {
    for (final item in rawGroups) {
      if (item is! Map) {
        continue;
      }
      final name = (item['name'] ?? '').toString().trim();
      if (name.isEmpty) {
        continue;
      }
      groupNames.add(name);
      final rawProxies = item['proxies'];
      edges[name] = rawProxies is List
          ? [for (final entry in rawProxies) entry.toString().trim()]
          : const <String>[];
    }
  }
  for (final serviceName in overlayServiceGroupNames) {
    edges.putIfAbsent(serviceName, () => serviceGroupCandidates);
  }
  final dialerByCustomName = <String, String>{};
  for (final proxy in injectedProxies) {
    final name = (proxy['name'] ?? '').toString().trim();
    final dialer = (proxy['dialer-proxy'] ?? '').toString().trim();
    if (name.isNotEmpty && dialer.isNotEmpty) {
      dialerByCustomName[name] = dialer;
    }
  }

  final result = <String, Set<String>>{};
  for (final entry in dialerByCustomName.entries) {
    final blocked = <String>{};
    final visited = <String>{entry.key};
    final queue = <String>[entry.value];
    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      if (current.isEmpty || !visited.add(current)) {
        continue;
      }
      if (groupNames.contains(current)) {
        blocked.add(current);
      }
      final members = edges[current];
      if (members != null) {
        queue.addAll(members);
      }
      final chainedDialer = dialerByCustomName[current];
      if (chainedDialer != null) {
        queue.add(chainedDialer);
      }
    }
    result[entry.key] = blocked;
  }
  return result;
}

bool _isEligibleUnfilteredSelect(Map<String, dynamic> group) {
  final type = (group['type'] ?? '').toString().trim().toLowerCase();
  if (type != 'select') {
    return false;
  }
  if (_isTruthyFlag(group['hidden'])) {
    return false;
  }
  final filter = (group['filter'] ?? '').toString().trim();
  if (filter.isNotEmpty) {
    return false;
  }
  final hasUse =
      (group['use'] is List && (group['use'] as List).isNotEmpty) ||
      _isTruthyFlag(group['include-all-providers']) ||
      _isTruthyFlag(group['include-all']) ||
      _isTruthyFlag(group['include-all-proxies']);
  final rawProxies = group['proxies'];
  final proxies = rawProxies is List
      ? [for (final entry in rawProxies) entry.toString().trim()]
      : <String>[];
  if (proxies.isEmpty) {
    return hasUse;
  }
  if (_skippedFirstGroupTargets.contains(proxies.first.toUpperCase())) {
    return false;
  }
  if (!hasUse &&
      proxies.every(
        (entry) => _builtinNonProxyTargets.contains(entry.toUpperCase()),
      )) {
    return false;
  }
  return true;
}

void injectCustomNodesIntoProxyGroups(
  Map<dynamic, dynamic> rawConfig,
  CustomOverlayRuntime runtime, {
  Map<String, Set<String>>? blockedByNode,
}) {
  if (runtime.allInjectedNames.isEmpty) {
    return;
  }
  final groups = rawConfig['proxy-groups'];
  if (groups is! List || groups.isEmpty) {
    return;
  }
  final blocked =
      blockedByNode ??
      _blockedGroupsByCustomNode(groups, runtime.injectedProxies);
  final memberSet = runtime.groupMemberNames.toSet();
  final updated = <dynamic>[];
  for (final item in groups) {
    if (item is! Map) {
      updated.add(item);
      continue;
    }
    final group = Map<String, dynamic>.from(item);
    final groupName = (group['name'] ?? '').toString().trim();
    final includeAll =
        _isTruthyFlag(group['include-all']) ||
        _isTruthyFlag(group['include-all-proxies']);
    final eligibleSelect = _isEligibleUnfilteredSelect(group);
    if (includeAll) {
      final excluded = <String>[
        for (final name in runtime.allInjectedNames)
          if (!eligibleSelect ||
              !memberSet.contains(name) ||
              name == groupName ||
              (blocked[name]?.contains(groupName) ?? false))
            name,
      ];
      if (excluded.isNotEmpty) {
        group['exclude-filter'] = _appendExcludeFilter(
          group['exclude-filter'],
          _exactNamesExcludePattern(excluded),
        );
      }
      updated.add(group);
      continue;
    }
    if (eligibleSelect) {
      final rawProxies = group['proxies'];
      final proxies = rawProxies is List
          ? [for (final entry in rawProxies) entry.toString()]
          : <String>[];
      final existingTrimmed = {for (final entry in proxies) entry.trim()};
      final toInsert = <String>[
        for (final name in runtime.groupMemberNames)
          if (name != groupName &&
              !existingTrimmed.contains(name) &&
              !(blocked[name]?.contains(groupName) ?? false))
            name,
      ];
      if (toInsert.isNotEmpty) {
        if (proxies.isEmpty) {
          group['proxies'] = toInsert;
        } else {
          proxies.insertAll(1, toInsert);
          group['proxies'] = proxies;
        }
      }
    }
    updated.add(group);
  }
  rawConfig['proxy-groups'] = updated;
}

const _autoGroupTypes = <String>{
  'url-test',
  'fallback',
  'load-balance',
  'smart',
};

List<String> _serviceGroupCandidatesOf(Object? rawGroups) {
  if (rawGroups is! List) {
    return const <String>[];
  }
  String? primarySelect;
  final otherGroups = <String>[];
  for (final item in rawGroups) {
    if (item is! Map) {
      continue;
    }
    final map = Map<String, dynamic>.from(item);
    final name = (map['name'] ?? '').toString().trim();
    if (name.isEmpty ||
        overlayServiceGroupNames.contains(name) ||
        _isTruthyFlag(map['hidden'])) {
      continue;
    }
    final type = (map['type'] ?? '').toString().trim().toLowerCase();
    final filter = (map['filter'] ?? '').toString().trim();
    if (type == 'select') {
      if (filter.isNotEmpty) {
        otherGroups.add(name);
      } else if (primarySelect == null && _isPrimarySelectCandidate(map)) {
        primarySelect = name;
      }
    } else if (_autoGroupTypes.contains(type)) {
      otherGroups.add(name);
    }
  }
  return <String>[
    ?primarySelect,
    for (final name in otherGroups)
      if (name != primarySelect) name,
  ];
}

void appendOverlayServiceGroups(
  Map<dynamic, dynamic> rawConfig,
  CustomOverlayRuntime runtime, {
  String? originalMatchTarget,
  Map<String, Set<String>>? blockedByNode,
}) {
  final rawGroups = rawConfig['proxy-groups'];
  final groups = rawGroups is List
      ? [
          for (final item in rawGroups)
            item is Map ? Map<String, dynamic>.from(item) : item,
        ]
      : <dynamic>[];
  final existingNames = <String>{};
  for (final item in groups) {
    if (item is Map) {
      final name = (item['name'] ?? '').toString().trim();
      if (name.isNotEmpty) {
        existingNames.add(name);
      }
    }
  }
  final groupCandidates = _serviceGroupCandidatesOf(groups);
  final blocked =
      blockedByNode ??
      _blockedGroupsByCustomNode(
        groups,
        runtime.injectedProxies,
        serviceGroupCandidates: groupCandidates,
      );
  final allCustomNames = runtime.allInjectedNames.toSet();
  final proxyCandidates = <String>[];
  if (rawConfig['proxies'] is List) {
    for (final item in rawConfig['proxies'] as List) {
      if (item is! Map) {
        continue;
      }
      final name = (item['name'] ?? '').toString().trim();
      if (name.isEmpty ||
          allCustomNames.contains(name) ||
          proxyCandidates.contains(name)) {
        continue;
      }
      proxyCandidates.add(name);
    }
  }
  final providerNames = <String>[
    if (rawConfig['proxy-providers'] is Map)
      for (final key in (rawConfig['proxy-providers'] as Map).keys)
        if (key.toString().trim().isNotEmpty) key.toString().trim(),
  ];

  String? resolveValidMatchTarget(String groupName) {
    final trimmed = originalMatchTarget?.trim() ?? '';
    if (trimmed.isEmpty ||
        trimmed == groupName ||
        allCustomNames.contains(trimmed)) {
      return null;
    }
    final upper = trimmed.toUpperCase();
    if (_skippedFirstGroupTargets.contains(upper)) {
      return upper;
    }
    if (existingNames.contains(trimmed) || proxyCandidates.contains(trimmed)) {
      return trimmed;
    }
    return null;
  }

  void addUnique(List<String> target, String? value) {
    if (value != null && value.isNotEmpty && !target.contains(value)) {
      target.add(value);
    }
  }

  List<String> allowedCustomMembers(String groupName) => [
    for (final name in runtime.groupMemberNames)
      if (name != groupName && !(blocked[name]?.contains(groupName) ?? false))
        name,
  ];

  for (final spec in overlayServiceGroups) {
    if (existingNames.contains(spec.name)) {
      continue;
    }
    final customMembers = allowedCustomMembers(spec.name);
    final proxies = <String>[];
    switch (spec.mode) {
      case OverlayServiceGroupMode.directFirst:
        addUnique(proxies, 'DIRECT');
        for (final name in customMembers) {
          addUnique(proxies, name);
        }
        for (final name in groupCandidates) {
          addUnique(proxies, name);
        }
        for (final name in proxyCandidates) {
          addUnique(proxies, name);
        }
      case OverlayServiceGroupMode.proxyFirst:
        if (groupCandidates.isNotEmpty) {
          addUnique(proxies, groupCandidates.first);
        }
        for (final name in customMembers) {
          addUnique(proxies, name);
        }
        for (final name in groupCandidates.skip(1)) {
          addUnique(proxies, name);
        }
        addUnique(proxies, 'DIRECT');
        for (final name in proxyCandidates) {
          addUnique(proxies, name);
        }
        if (proxies.isEmpty && providerNames.isEmpty) {
          proxies.add('DIRECT');
        }
      case OverlayServiceGroupMode.fallbackFirst:
        final validMatch = resolveValidMatchTarget(spec.name);
        if (validMatch != null) {
          addUnique(proxies, validMatch);
        } else if (groupCandidates.isNotEmpty) {
          addUnique(proxies, groupCandidates.first);
        }
        for (final name in customMembers) {
          addUnique(proxies, name);
        }
        for (final name in groupCandidates) {
          addUnique(proxies, name);
        }
        addUnique(proxies, 'DIRECT');
        for (final name in proxyCandidates) {
          addUnique(proxies, name);
        }
        if (proxies.isEmpty && providerNames.isEmpty) {
          proxies.add('DIRECT');
        }
    }
    final group = <String, dynamic>{
      'name': spec.name,
      'type': 'select',
      if (proxies.isNotEmpty) 'proxies': proxies,
      if (providerNames.isNotEmpty) 'use': List<String>.from(providerNames),
    };
    groups.add(group);
  }
  rawConfig['proxy-groups'] = groups;
}

bool _isPrimarySelectCandidate(Map<String, dynamic> group) {
  final rawProxies = group['proxies'];
  final proxies = rawProxies is List
      ? [for (final entry in rawProxies) entry.toString().trim()]
      : <String>[];
  final hasUse =
      (group['use'] is List && (group['use'] as List).isNotEmpty) ||
      _isTruthyFlag(group['include-all']) ||
      _isTruthyFlag(group['include-all-proxies']) ||
      _isTruthyFlag(group['include-all-providers']);
  if (proxies.isEmpty) {
    return hasUse;
  }
  if (_skippedFirstGroupTargets.contains(proxies.first.toUpperCase())) {
    return false;
  }
  return hasUse ||
      !proxies.every(
        (entry) => _builtinNonProxyTargets.contains(entry.toUpperCase()),
      );
}

String ensureNoResolveOnRule(
  String rule, {
  Set<String> ipCidrRuleSets = const <String>{},
}) {
  final parsed = _parseRule(rule);
  if (parsed.payload.isEmpty || parsed.target.isEmpty) {
    return rule;
  }
  final needsNoResolve =
      _ipRuleTypesNeedingNoResolve.contains(parsed.type) ||
      (parsed.type == 'RULE-SET' && ipCidrRuleSets.contains(parsed.payload));
  if (!needsNoResolve) {
    return rule;
  }
  final cleanedParams = <String>[];
  var hadNoise = false;
  var hasNoResolveOrSrc = false;
  for (final param in parsed.params) {
    final lower = param.toLowerCase();
    if (lower.isEmpty || lower == 'resolve') {
      hadNoise = true;
      continue;
    }
    if (lower == 'no-resolve' || lower == 'src') {
      hasNoResolveOrSrc = true;
    }
    if (!cleanedParams.any((item) => item.toLowerCase() == lower)) {
      cleanedParams.add(param);
    } else {
      hadNoise = true;
    }
  }
  if (hasNoResolveOrSrc) {
    if (!hadNoise) {
      return rule;
    }
    return [
      parsed.type,
      parsed.payload,
      parsed.target,
      ...cleanedParams,
    ].join(',');
  }
  return [
    parsed.type,
    parsed.payload,
    parsed.target,
    ...cleanedParams,
    'no-resolve',
  ].join(',');
}

List<String> ensureNoResolveOnIpRules(
  Iterable<String> rules, {
  Set<String> ipCidrRuleSets = const <String>{},
}) => [
  for (final rule in rules)
    ensureNoResolveOnRule(rule, ipCidrRuleSets: ipCidrRuleSets),
];

void applyCustomOverlayToConfig(
  Map<dynamic, dynamic> rawConfig, {
  required CustomOverlayRuntime runtime,
  required bool hasProfileBase,
  bool enforceStrictRoute = false,
}) {
  rawConfig['ipv6'] = false;
  final currentTun = rawConfig['tun'] is Map
      ? Map<String, dynamic>.from(rawConfig['tun'] as Map)
      : <String, dynamic>{};
  rawConfig['tun'] = hardenOverlayTun(
    currentTun,
    enforceStrictRoute: enforceStrictRoute,
  );
  rawConfig['sniffer'] = hardenOverlaySniffer(rawConfig['sniffer']);
  final currentDns = rawConfig['dns'] is Map
      ? Map<String, dynamic>.from(rawConfig['dns'] as Map)
      : <String, dynamic>{};
  rawConfig['dns'] = hardenOverlayDns(currentDns, runtime.stunMode);

  final ipCidrRuleSets = _ipCidrRuleProviderNames(rawConfig['rule-providers']);
  final rawRules = rawConfig['rules'] is List
      ? [for (final item in rawConfig['rules'] as List) item.toString()]
      : <String>[];
  final existingRules = ensureNoResolveOnIpRules(
    rawRules,
    ipCidrRuleSets: ipCidrRuleSets,
  );
  final pinnedRules = overlayPinnedRules(runtime.stunMode);
  final fallbackRules = overlayFallbackRules();

  if (hasProfileBase) {
    rawConfig['rules'] = [...pinnedRules, ...existingRules];
    if (runtime.injectedProxies.isNotEmpty) {
      rawConfig[overlayProxiesKey] = runtime.injectedProxies;
    } else {
      rawConfig.remove(overlayProxiesKey);
    }
    if (runtime.groupMemberNames.isNotEmpty) {
      rawConfig[overlayInjectedMembersKey] = List<String>.from(
        runtime.groupMemberNames,
      );
    } else {
      rawConfig.remove(overlayInjectedMembersKey);
    }
    if (runtime.allInjectedNames.isNotEmpty) {
      rawConfig[overlayAllCustomNamesKey] = List<String>.from(
        runtime.allInjectedNames,
      );
    } else {
      rawConfig.remove(overlayAllCustomNamesKey);
    }
    rawConfig[overlayServiceGroupsKey] = [
      for (final spec in overlayServiceGroups)
        {'name': spec.name, 'mode': spec.mode.wireValue},
    ];
    rawConfig[overlayCnRulesKey] = List<String>.from(overlayCnDirectRules);
    rawConfig[overlayFallbackRulesKey] = fallbackRules;
    return;
  }

  final originalMatchTarget = _firstMatchTarget(existingRules);
  if (runtime.injectedProxies.isNotEmpty) {
    rawConfig['proxies'] = _mergeProxies(
      rawConfig['proxies'],
      runtime.injectedProxies,
    );
  }
  final groupCandidates = _serviceGroupCandidatesOf(rawConfig['proxy-groups']);
  final blockedByNode = _blockedGroupsByCustomNode(
    rawConfig['proxy-groups'],
    runtime.injectedProxies,
    serviceGroupCandidates: groupCandidates,
  );
  final directGroups = _directFirstSelectGroupNames(rawConfig['proxy-groups']);
  injectCustomNodesIntoProxyGroups(
    rawConfig,
    runtime,
    blockedByNode: blockedByNode,
  );
  appendOverlayServiceGroups(
    rawConfig,
    runtime,
    originalMatchTarget: originalMatchTarget,
    blockedByNode: blockedByNode,
  );
  rawConfig['rules'] = _buildFinalRules(
    pinnedRules: pinnedRules,
    profileRules: existingRules,
    fallbackRules: fallbackRules,
    directGroups: directGroups,
  );
}
