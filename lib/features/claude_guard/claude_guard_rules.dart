import 'claude_guard_config.dart';

const claudeGuardDomainSuffixes = <String>[
  'anthropic.com',
  'claude.ai',
  'claude.com',
  'claude.app',
  'clau.de',
  'claudeusercontent.com',
  'claudemcpcontent.com',
  'claudemcpclient.com',
  'claude-artifacts.net',
  'muse.ai',
  'statsigapi.net',
  'featuregates.org',
  'featureassets.org',
  'prodregistryv2.org',
];

const claudeGuardExactDomains = <String>[
  'anthropic.auth0.com',
  'challenges.cloudflare.com',
  'servd-anthropic-website.b-cdn.net',
];

const claudeGuardBlockedStunExactDomains = <String>['stun.voip.blackberry.com'];

const claudeGuardBlockedStunSuffixes = <String>[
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

const claudeGuardBlockedDohDomains = <String>[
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

const _overseasDohBase = <String>[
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

const claudeGuardCnDirectRules = <String>[
  'GEOSITE,private,DIRECT',
  'GEOIP,LAN,DIRECT,no-resolve',
  'GEOSITE,cn,DIRECT',
  'GEOIP,CN,DIRECT,no-resolve',
];

const claudeGuardServiceGroups = <({String name, bool directFirst})>[
  (name: claudeGuardGoogleGroupName, directFirst: false),
  (name: claudeGuardAppleGroupName, directFirst: true),
];

const claudeGuardServiceGroupRules = <String>[
  'GEOSITE,youtube,$claudeGuardGoogleGroupName',
  'GEOSITE,google-gemini,$claudeGuardGoogleGroupName',
  'GEOSITE,google-deepmind,$claudeGuardGoogleGroupName',
  'GEOSITE,google-play,$claudeGuardGoogleGroupName',
  'GEOSITE,googlefcm,$claudeGuardGoogleGroupName',
  'GEOSITE,google,$claudeGuardGoogleGroupName',
  'GEOSITE,apple-intelligence,$claudeGuardAppleGroupName',
  'GEOSITE,apple-tvplus,$claudeGuardAppleGroupName',
  'GEOSITE,icloudprivaterelay,$claudeGuardAppleGroupName',
  'GEOSITE,icloud,$claudeGuardAppleGroupName',
  'GEOSITE,apple-dev,$claudeGuardAppleGroupName',
  'GEOSITE,apple-update,$claudeGuardAppleGroupName',
  'GEOSITE,apple,$claudeGuardAppleGroupName',
];

const _claudeQuicBlockRule =
    'AND,((NETWORK,UDP),(DST-PORT,443),(OR,((DOMAIN-SUFFIX,anthropic.com),'
    '(DOMAIN-SUFFIX,claude.ai),(DOMAIN-SUFFIX,claude.com),'
    '(DOMAIN-SUFFIX,claude.app),(DOMAIN-SUFFIX,clau.de),'
    '(DOMAIN-SUFFIX,claudeusercontent.com),'
    '(DOMAIN-SUFFIX,claudemcpcontent.com),'
    '(DOMAIN-SUFFIX,claudemcpclient.com),'
    '(DOMAIN-SUFFIX,claude-artifacts.net),(DOMAIN-SUFFIX,muse.ai),'
    '(DOMAIN,anthropic.auth0.com),(DOMAIN,challenges.cloudflare.com)))),'
    'REJECT-DROP';

String _overseasStunWildcardRule(String target) =>
    'AND,((NOT,((GEOSITE,cn))),(NOT,((GEOSITE,private))),'
    '(NOT,((DOMAIN-SUFFIX,cn))),(NOT,((GEOIP,LAN))),(NOT,((GEOIP,CN))),'
    '(OR,((DOMAIN-WILDCARD,stun.*),(DOMAIN-WILDCARD,*.stun.*),'
    '(DOMAIN-WILDCARD,turn.*),(DOMAIN-WILDCARD,*.turn.*)))),$target';

String _overseasStunUdpPortRule(String target) =>
    'AND,((NETWORK,UDP),(DST-PORT,3478/3479/5349/5350/19302-19309),'
    '(NOT,((GEOIP,LAN))),(NOT,((GEOIP,CN)))),$target';

String _overseasStunTcpPortRule(String target) =>
    'AND,((NETWORK,TCP),(DST-PORT,3478/5349/19302),'
    '(NOT,((GEOIP,LAN))),(NOT,((GEOIP,CN)))),$target';

List<String> claudeGuardQuicAndWebRtcRules(ClaudeGuardRuntime runtime) {
  final stunTarget = runtime.isActive ? claudeGuardNodeName : 'REJECT-DROP';
  return <String>[
    'DST-PORT,853,REJECT-DROP',
    for (final domain in claudeGuardBlockedDohDomains)
      'DOMAIN-SUFFIX,$domain,REJECT-DROP',
    _claudeQuicBlockRule,
    for (final domain in claudeGuardBlockedStunExactDomains)
      'DOMAIN,$domain,$stunTarget',
    for (final suffix in claudeGuardBlockedStunSuffixes)
      'DOMAIN-SUFFIX,$suffix,$stunTarget',
    _overseasStunWildcardRule(stunTarget),
    _overseasStunUdpPortRule(stunTarget),
    _overseasStunTcpPortRule(stunTarget),
  ];
}

List<String> claudeGuardClaudeRoutingRules(ClaudeGuardRuntime runtime) {
  final target = runtime.isActive ? claudeGuardNodeName : 'REJECT-DROP';
  return <String>[
    'PROCESS-PATH-REGEX,(?i)^/Applications/Claude\\.app/Contents/.*,$target',
    'PROCESS-PATH-REGEX,(?i).*[/\\\\]AnthropicClaude[/\\\\].*,$target',
    'PROCESS-NAME-REGEX,(?i)^(Claude.*|com\\.anthropic\\.claude)\$,$target',
    'PROCESS-NAME-REGEX,(?i)^claude(\\.exe)?\$,$target',
    for (final domain in claudeGuardExactDomains) 'DOMAIN,$domain,$target',
    for (final suffix in claudeGuardDomainSuffixes)
      'DOMAIN-SUFFIX,$suffix,$target',
  ];
}

List<String> claudeGuardPinnedRules(ClaudeGuardRuntime runtime) => <String>[
  ...claudeGuardQuicAndWebRtcRules(runtime),
  ...claudeGuardClaudeRoutingRules(runtime),
  ...claudeGuardServiceGroupRules,
];

List<String> claudeGuardFallbackRules(ClaudeGuardRuntime runtime) => <String>[
  runtime.isActive ? 'MATCH,$claudeGuardNodeName' : 'MATCH,REJECT-DROP',
];

bool hasMatchRule(Iterable<String> rules) {
  for (final rule in rules) {
    final comma = rule.indexOf(',');
    final kind = (comma < 0 ? rule : rule.substring(0, comma)).trim();
    if (kind.toUpperCase() == 'MATCH') {
      return true;
    }
  }
  return false;
}

bool hasCnDirectRule(Iterable<String> rules) {
  for (final rule in rules) {
    final parts = rule.split(',');
    if (parts.length < 3) {
      continue;
    }
    final kind = parts[0].trim().toUpperCase();
    final payload = parts[1].trim().toLowerCase();
    final target = parts[2].trim().toUpperCase();
    if (target != 'DIRECT') {
      continue;
    }
    if (kind == 'GEOSITE' && (payload == 'cn' || payload == 'geolocation-cn')) {
      return true;
    }
    if (kind == 'GEOIP' && payload == 'cn') {
      return true;
    }
    if (kind == 'RULE-SET' &&
        (payload.contains('cn') ||
            payload.contains('china') ||
            payload.contains('direct'))) {
      return true;
    }
  }
  return false;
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

Map<String, dynamic> hardenGuardDns(
  Map<String, dynamic> rawDns,
  ClaudeGuardRuntime runtime,
) {
  final dns = Map<String, dynamic>.from(rawDns);
  final overseasPinned = runtime.isActive
      ? [for (final url in _overseasDohBase) '$url#$claudeGuardNodeName']
      : List<String>.from(_overseasDohBase);
  final claudeDnsValue = runtime.isActive ? overseasPinned : 'rcode://refused';

  final policy = <String, dynamic>{};
  if (dns['nameserver-policy'] is Map) {
    for (final entry in (dns['nameserver-policy'] as Map).entries) {
      policy[entry.key.toString()] = entry.value;
    }
  }
  for (final domain in claudeGuardExactDomains) {
    policy[domain] = claudeDnsValue;
  }
  for (final suffix in claudeGuardDomainSuffixes) {
    policy['+.$suffix'] = claudeDnsValue;
  }
  for (final domain in claudeGuardBlockedStunExactDomains) {
    policy[domain] = claudeDnsValue;
  }
  for (final suffix in claudeGuardBlockedStunSuffixes) {
    policy['+.$suffix'] = claudeDnsValue;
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
    ..['nameserver'] = overseasPinned
    ..['nameserver-policy'] = policy
    ..remove('fallback')
    ..remove('fallback-filter');
  return dns;
}

Map<String, dynamic> hardenGuardSniffer(Object? rawSniffer) {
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

Map<String, dynamic> hardenGuardTun(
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
  if (injected.isEmpty) {
    return existingProxies is List
        ? [
            for (final item in existingProxies)
              if (item is Map) Map<String, dynamic>.from(item),
          ]
        : <Map<String, dynamic>>[];
  }
  final injectedNames = {
    for (final proxy in injected) proxy['name']?.toString() ?? '',
  };
  return [
    ...injected,
    if (existingProxies is List)
      for (final item in existingProxies)
        if (item is Map && !injectedNames.contains(item['name']?.toString()))
          Map<String, dynamic>.from(item),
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

bool _isTruthyFlag(Object? value) => value == true || value == 'true';

void injectGuardIntoProxyGroups(
  Map<dynamic, dynamic> rawConfig,
  ClaudeGuardRuntime runtime,
) {
  if (!runtime.isActive) {
    return;
  }
  final groups = rawConfig['proxy-groups'];
  if (groups is! List || groups.isEmpty) {
    return;
  }
  final dialerProxy = runtime.guardProxy?['dialer-proxy']?.toString().trim();
  final updated = <dynamic>[];
  for (final item in groups) {
    if (item is! Map) {
      updated.add(item);
      continue;
    }
    final group = Map<String, dynamic>.from(item);
    if (_shouldInjectGuardIntoGroup(group, dialerProxy: dialerProxy)) {
      final rawProxies = group['proxies'];
      final proxies = rawProxies is List
          ? [for (final entry in rawProxies) entry.toString()]
          : <String>[];
      if (proxies.isEmpty) {
        group['proxies'] = <String>[claudeGuardNodeName];
      } else {
        proxies.insert(1, claudeGuardNodeName);
        group['proxies'] = proxies;
      }
    }
    updated.add(group);
  }
  rawConfig['proxy-groups'] = updated;
}

bool _shouldInjectGuardIntoGroup(
  Map<String, dynamic> group, {
  String? dialerProxy,
}) {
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
  if (_isTruthyFlag(group['include-all']) ||
      _isTruthyFlag(group['include-all-proxies'])) {
    return false;
  }
  final name = (group['name'] ?? '').toString().trim();
  if (name == claudeGuardNodeName ||
      (dialerProxy != null && dialerProxy.isNotEmpty && name == dialerProxy)) {
    return false;
  }
  final hasUse =
      (group['use'] is List && (group['use'] as List).isNotEmpty) ||
      _isTruthyFlag(group['include-all-providers']);
  final rawProxies = group['proxies'];
  final proxies = rawProxies is List
      ? [for (final entry in rawProxies) entry.toString().trim()]
      : <String>[];
  if (proxies.isEmpty) {
    return hasUse;
  }
  if (proxies.contains(claudeGuardNodeName)) {
    return false;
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

const _autoGroupTypes = <String>{
  'url-test',
  'fallback',
  'load-balance',
  'smart',
};

void appendGuardServiceGroups(
  Map<dynamic, dynamic> rawConfig,
  ClaudeGuardRuntime runtime,
) {
  final rawGroups = rawConfig['proxy-groups'];
  final groups = rawGroups is List
      ? [
          for (final item in rawGroups)
            item is Map ? Map<String, dynamic>.from(item) : item,
        ]
      : <dynamic>[];
  final serviceNames = {for (final spec in claudeGuardServiceGroups) spec.name};
  final existingNames = <String>{};
  String? primarySelect;
  final otherGroups = <String>[];

  for (final item in groups) {
    if (item is! Map) {
      continue;
    }
    final map = Map<String, dynamic>.from(item);
    final name = (map['name'] ?? '').toString().trim();
    if (name.isEmpty) {
      continue;
    }
    existingNames.add(name);
    if (serviceNames.contains(name) || _isTruthyFlag(map['hidden'])) {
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

  final groupCandidates = <String>[
    ?primarySelect,
    for (final name in otherGroups)
      if (name != primarySelect) name,
  ];
  final proxyCandidates = <String>[];
  if (rawConfig['proxies'] is List) {
    for (final item in rawConfig['proxies'] as List) {
      if (item is! Map) {
        continue;
      }
      final name = (item['name'] ?? '').toString().trim();
      if (name.isEmpty ||
          name == claudeGuardNodeName ||
          name == claudeGuardRelayName ||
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

  void addUnique(List<String> target, String value) {
    if (value.isNotEmpty && !target.contains(value)) {
      target.add(value);
    }
  }

  for (final spec in claudeGuardServiceGroups) {
    if (existingNames.contains(spec.name)) {
      continue;
    }
    final proxies = <String>[];
    if (spec.directFirst) {
      addUnique(proxies, 'DIRECT');
      if (runtime.isActive) {
        addUnique(proxies, claudeGuardNodeName);
      }
      for (final name in groupCandidates) {
        addUnique(proxies, name);
      }
      for (final name in proxyCandidates) {
        addUnique(proxies, name);
      }
    } else {
      if (groupCandidates.isNotEmpty) {
        addUnique(proxies, groupCandidates.first);
      }
      if (runtime.isActive) {
        addUnique(proxies, claudeGuardNodeName);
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

const _ipRuleTypesNeedingNoResolve = <String>{
  'IP-CIDR',
  'IP-CIDR6',
  'GEOIP',
  'IP-ASN',
};

String ensureNoResolveOnRule(String rule) {
  final trimmed = rule.trim();
  final parts = trimmed.split(',');
  if (parts.length < 3) {
    return rule;
  }
  final kind = parts[0].trim().toUpperCase();
  if (!_ipRuleTypesNeedingNoResolve.contains(kind)) {
    return rule;
  }
  for (var i = 3; i < parts.length; i++) {
    final param = parts[i].trim().toLowerCase();
    if (param == 'no-resolve' || param == 'src') {
      return rule;
    }
  }
  return '$trimmed,no-resolve';
}

List<String> ensureNoResolveOnIpRules(Iterable<String> rules) => [
  for (final rule in rules) ensureNoResolveOnRule(rule),
];

void applyClaudeGuardToConfig(
  Map<dynamic, dynamic> rawConfig, {
  required ClaudeGuardRuntime runtime,
  required bool hasProfileBase,
  bool enforceStrictRoute = false,
}) {
  rawConfig['mode'] = 'rule';
  rawConfig['ipv6'] = false;
  if (rawConfig['find-process-mode'] != 'always') {
    rawConfig['find-process-mode'] = 'strict';
  }
  final currentTun = rawConfig['tun'] is Map
      ? Map<String, dynamic>.from(rawConfig['tun'] as Map)
      : <String, dynamic>{};
  rawConfig['tun'] = hardenGuardTun(
    currentTun,
    enforceStrictRoute: enforceStrictRoute,
  );
  rawConfig['sniffer'] = hardenGuardSniffer(rawConfig['sniffer']);
  final currentDns = rawConfig['dns'] is Map
      ? Map<String, dynamic>.from(rawConfig['dns'] as Map)
      : <String, dynamic>{};
  rawConfig['dns'] = hardenGuardDns(currentDns, runtime);

  final existingRules = rawConfig['rules'] is List
      ? ensureNoResolveOnIpRules([
          for (final item in rawConfig['rules'] as List) item.toString(),
        ])
      : <String>[];
  final pinnedRules = claudeGuardPinnedRules(runtime);
  final fallbackRules = claudeGuardFallbackRules(runtime);

  if (hasProfileBase) {
    rawConfig['rules'] = [...pinnedRules, ...existingRules];
    if (runtime.injectedProxies.isNotEmpty) {
      rawConfig[claudeGuardOverlayProxiesKey] = runtime.injectedProxies;
    } else {
      rawConfig.remove(claudeGuardOverlayProxiesKey);
    }
    if (runtime.isActive) {
      rawConfig[claudeGuardOverlayGroupMemberKey] = claudeGuardNodeName;
    } else {
      rawConfig.remove(claudeGuardOverlayGroupMemberKey);
    }
    rawConfig[claudeGuardOverlayServiceGroupsKey] = [
      for (final spec in claudeGuardServiceGroups)
        {'name': spec.name, 'direct-first': spec.directFirst},
    ];
    rawConfig[claudeGuardOverlayCnRulesKey] = List<String>.from(
      claudeGuardCnDirectRules,
    );
    rawConfig[claudeGuardOverlayFallbackRulesKey] = fallbackRules;
    return;
  }

  if (runtime.injectedProxies.isNotEmpty) {
    rawConfig['proxies'] = _mergeProxies(
      rawConfig['proxies'],
      runtime.injectedProxies,
    );
  }
  injectGuardIntoProxyGroups(rawConfig, runtime);
  appendGuardServiceGroups(rawConfig, runtime);
  final mergedRules = <String>[...pinnedRules, ...existingRules];
  if (!hasMatchRule(existingRules)) {
    if (!hasCnDirectRule(existingRules)) {
      mergedRules.addAll(claudeGuardCnDirectRules);
    }
    mergedRules.addAll(fallbackRules);
  }
  rawConfig['rules'] = mergedRules;
}
