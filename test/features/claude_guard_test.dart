import 'dart:convert';

import 'package:fl_clash/common/task.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/claude_guard/claude_guard_config.dart';
import 'package:fl_clash/features/claude_guard/claude_guard_parser.dart';
import 'package:fl_clash/features/claude_guard/claude_guard_rules.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:yaml/yaml.dart';

class _MockCoreHandler extends Mock implements CoreHandlerInterface {}

void main() {
  const sampleVlessProxy = <String, dynamic>{
    'name': 'raw-node',
    'type': 'vless',
    'server': 'us.example.com',
    'port': 443,
    'uuid': '2a70e3a9-b4ce-4f20-908d-e99950a0a611',
  };

  const sampleRelayProxy = <String, dynamic>{
    'name': 'raw-relay',
    'type': 'trojan',
    'server': 'hk.example.com',
    'port': 443,
    'password': 'secret',
  };

  group('ClaudeGuardConfig', () {
    test('serializes and restores cleanly with deep equality', () {
      const config = ClaudeGuardConfig(
        nodeLink: 'vless://id@us.example.com:443#US',
        parsedProxy: sampleVlessProxy,
        dialerProxy: 'Proxy',
      );
      final restored = ClaudeGuardConfig.fromJson(config.toJson());
      expect(restored, config);
      expect(restored.hashCode, config.hashCode);
      expect(restored.nodeDisplaySummary, 'VLESS · us.example.com:443');
      expect(restored.hasNamedDialerProxy, isTrue);
      expect(restored.isDialerShareLink, isFalse);
    });

    test(
      'recognizes supported share link schemes including http and socks5',
      () {
        for (final link in const [
          'vless://u@a.example:443',
          'vmess://eyJ2IjoiMiJ9',
          'trojan://pw@a.example:443',
          'ss://aes-256-gcm:pw@a.example:8388',
          'hysteria2://pw@a.example:443',
          'hy2://pw@a.example:443',
          'socks5://user:pass@1.2.3.4:1080',
          'http://user:pass@1.2.3.4:8080',
          'https://user:pass@1.2.3.4:443',
        ]) {
          expect(isGuardShareLink(link), isTrue, reason: link);
        }
        expect(isGuardShareLink('Proxy Group'), isFalse);
        expect(isGuardShareLink(''), isFalse);
      },
    );
  });

  group('tryParseDirectUrlProxy', () {
    test('parses socks5 with plain and percent-encoded credentials', () {
      final proxy = tryParseDirectUrlProxy(
        'socks5://alice:p%40ss%3A1@1.2.3.4:1080#my-node',
      );
      expect(proxy, isNotNull);
      expect(proxy!['type'], 'socks5');
      expect(proxy['server'], '1.2.3.4');
      expect(proxy['port'], 1080);
      expect(proxy['username'], 'alice');
      expect(proxy['password'], 'p@ss:1');
      expect(proxy['udp'], isTrue);
    });

    test('parses base64 userinfo socks5 and https proxy', () {
      final b64 = base64.encode(utf8.encode('bob:secret'));
      final socks = tryParseDirectUrlProxy('socks5://$b64@5.6.7.8:1081');
      expect(socks?['username'], 'bob');
      expect(socks?['password'], 'secret');

      final https = tryParseDirectUrlProxy('https://u:p@proxy.example:443');
      expect(https?['type'], 'http');
      expect(https?['tls'], isTrue);
      expect(https?.containsKey('udp'), isFalse);
    });

    test('rejects missing port or unsupported schemes', () {
      expect(tryParseDirectUrlProxy('socks5://1.2.3.4'), isNull);
      expect(tryParseDirectUrlProxy('vless://u@a.example:443'), isNull);
    });
  });

  group('parseAndValidateGuardLink', () {
    test('decodes vless link through core and validates proxy', () async {
      final handler = _MockCoreHandler();
      when(
        () => handler.decodeShareLinks(['vless://id@us.example.com:443']),
      ).thenAnswer(
        (_) async => [
          [sampleVlessProxy],
        ],
      );
      when(() => handler.validateProxies(any())).thenAnswer((_) async => {});
      final core = CoreController.scoped(handler);

      final result = await parseAndValidateGuardLink(
        link: 'vless://id@us.example.com:443',
        core: core,
        proxyName: claudeGuardNodeName,
        invalidMessage: 'invalid',
      );

      expect(result.error, isNull);
      expect(result.proxy?['name'], claudeGuardNodeName);
      expect(result.proxy?['type'], 'vless');
      expect(result.proxy?['udp'], isTrue);
    });

    test('returns core validation error when proxy fails validation', () async {
      final handler = _MockCoreHandler();
      when(
        () => handler.validateProxies(any()),
      ).thenAnswer((_) async => {0: 'bad socks5 port'});
      final core = CoreController.scoped(handler);

      final result = await parseAndValidateGuardLink(
        link: 'socks5://u:p@1.2.3.4:1080',
        core: core,
        proxyName: claudeGuardNodeName,
        invalidMessage: 'invalid',
      );

      expect(result.proxy, isNull);
      expect(result.error, 'bad socks5 port');
    });
  });

  group('resolveClaudeGuardRuntime (fail-closed)', () {
    test('blocks when TUN is inactive even with a valid node', () {
      const config = ClaudeGuardConfig(
        nodeLink: 'vless://id@us.example.com:443',
        parsedProxy: sampleVlessProxy,
      );
      final runtime = resolveClaudeGuardRuntime(
        config,
        effectiveTunEnabled: false,
      );
      expect(runtime.status, ClaudeGuardStatus.blockedTunInactive);
      expect(runtime.isActive, isFalse);
      expect(runtime.injectedProxies, isEmpty);
    });

    test('blocks when node is unset or invalid', () {
      expect(
        resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(),
          effectiveTunEnabled: true,
        ).status,
        ClaudeGuardStatus.blockedNoNode,
      );
      expect(
        resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(
            nodeLink: 'vless://broken',
            parseError: 'invalid',
          ),
          effectiveTunEnabled: true,
        ).status,
        ClaudeGuardStatus.blockedInvalidNode,
      );
    });

    test('blocks when named dialer-proxy is missing from profile', () {
      const config = ClaudeGuardConfig(
        nodeLink: 'vless://id@us.example.com:443',
        parsedProxy: sampleVlessProxy,
        dialerProxy: 'MissingGroup',
      );
      final runtime = resolveClaudeGuardRuntime(
        config,
        effectiveTunEnabled: true,
        availableOutbounds: {'Proxy', 'Auto'},
      );
      expect(runtime.status, ClaudeGuardStatus.blockedDialerMissing);
      expect(runtime.missingDialerName, 'MissingGroup');
      expect(runtime.isActive, isFalse);
    });

    test('activates with named dialer-proxy present in profile', () {
      const config = ClaudeGuardConfig(
        nodeLink: 'vless://id@us.example.com:443',
        parsedProxy: sampleVlessProxy,
        dialerProxy: 'Proxy',
      );
      final runtime = resolveClaudeGuardRuntime(
        config,
        effectiveTunEnabled: true,
        availableOutbounds: {'Proxy'},
      );
      expect(runtime.isActive, isTrue);
      expect(runtime.guardProxy?['name'], claudeGuardNodeName);
      expect(runtime.guardProxy?['dialer-proxy'], 'Proxy');
      expect(runtime.relayProxy, isNull);
    });

    test('activates with share-link relay node chaining via dialer-proxy', () {
      const config = ClaudeGuardConfig(
        nodeLink: 'vless://id@us.example.com:443',
        parsedProxy: sampleVlessProxy,
        dialerProxy: 'trojan://secret@hk.example.com:443',
        parsedDialerProxy: sampleRelayProxy,
      );
      final runtime = resolveClaudeGuardRuntime(
        config,
        effectiveTunEnabled: true,
      );
      expect(runtime.isActive, isTrue);
      expect(runtime.guardProxy?['dialer-proxy'], claudeGuardRelayName);
      expect(runtime.relayProxy?['name'], claudeGuardRelayName);
      expect(runtime.injectedProxies, hasLength(2));
    });
  });

  group('applyClaudeGuardToConfig', () {
    test(
      'hardens mode, ipv6, dns, tun, sniffer, pinned rules and fallback when active',
      () {
        final runtime = resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(
            nodeLink: 'vless://id@us.example.com:443',
            parsedProxy: sampleVlessProxy,
          ),
          effectiveTunEnabled: true,
        );
        final rawConfig = <String, dynamic>{
          'mode': 'direct',
          'ipv6': true,
          'tun': {
            'enable': true,
            'dns-hijack': ['any:53'],
          },
          'dns': {
            'enable': false,
            'ipv6': true,
            'fake-ip-filter': ['+.stun.*.*', '*.lan'],
            'fallback': ['114.114.114.114'],
          },
          'rules': ['DOMAIN-SUFFIX,example.com,UserGroup'],
        };

        applyClaudeGuardToConfig(
          rawConfig,
          runtime: runtime,
          hasProfileBase: false,
          enforceStrictRoute: true,
        );

        expect(rawConfig['mode'], 'rule');
        expect(rawConfig['ipv6'], isFalse);
        expect(rawConfig['find-process-mode'], 'strict');

        final tun = rawConfig['tun'] as Map<String, dynamic>;
        expect(tun['dns-hijack'], containsAll(['any:53', 'tcp://any:53']));
        expect(tun['strict-route'], isTrue);

        final sniffer = rawConfig['sniffer'] as Map<String, dynamic>;
        expect(sniffer['enable'], isTrue);
        expect(sniffer['override-destination'], isTrue);

        final dns = rawConfig['dns'] as Map<String, dynamic>;
        expect(dns['enable'], isTrue);
        expect(dns['ipv6'], isFalse);
        expect(dns['respect-rules'], isTrue);
        expect(dns['prefer-h3'], isFalse);
        expect(dns['enhanced-mode'], 'fake-ip');
        expect(dns.containsKey('fallback'), isFalse);
        expect(
          dns['nameserver'],
          contains('https://1.1.1.1/dns-query#$claudeGuardNodeName'),
        );
        expect(
          dns['direct-nameserver'],
          contains('https://dns.alidns.com/dns-query'),
        );
        final fakeIpFilter = dns['fake-ip-filter'] as List<String>;
        expect(fakeIpFilter.any((e) => e.contains('stun')), isFalse);
        expect(fakeIpFilter, containsAll(['geosite:private', 'geosite:cn']));

        final policy = dns['nameserver-policy'] as Map<String, dynamic>;
        expect(
          policy['+.claude.ai'],
          contains('https://1.1.1.1/dns-query#$claudeGuardNodeName'),
        );
        expect(
          policy['stun.voip.blackberry.com'],
          contains('https://1.1.1.1/dns-query#$claudeGuardNodeName'),
        );
        expect(
          policy['geosite:cn,private'],
          contains('https://dns.alidns.com/dns-query#DIRECT'),
        );

        final rules = rawConfig['rules'] as List<String>;
        final dotIdx = rules.indexOf('DST-PORT,853,REJECT-DROP');
        final dohIdx = rules.indexOf('DOMAIN-SUFFIX,dns.google,REJECT-DROP');
        final claudeIdx = rules.indexOf(
          'DOMAIN-SUFFIX,claude.ai,$claudeGuardNodeName',
        );
        final userIdx = rules.indexOf('DOMAIN-SUFFIX,example.com,UserGroup');
        expect(dotIdx, greaterThanOrEqualTo(0));
        expect(dohIdx, greaterThan(dotIdx));
        expect(claudeIdx, greaterThan(dohIdx));
        expect(claudeIdx, lessThan(userIdx));
        expect(
          rules,
          contains('DOMAIN,stun.voip.blackberry.com,$claudeGuardNodeName'),
        );
        expect(rules, contains('GEOSITE,cn,DIRECT'));
        expect(rules, contains('GEOIP,CN,DIRECT,no-resolve'));
        expect(rules.last, 'MATCH,$claudeGuardFallbackGroupName');
      },
    );

    test(
      'normalizes IP rules and ipcidr RULE-SETs structurally without touching logic or src rules',
      () {
        expect(
          ensureNoResolveOnIpRules(
            const [
              'IP-CIDR,1.2.3.0/24,Proxy',
              'IP-CIDR6,2001:db8::/32,Proxy',
              'IP-SUFFIX,1.2.3.4/24,Proxy',
              'GEOIP,CN,DIRECT',
              'GEOIP, cn , DIRECT , resolve ',
              'GEOIP,CN,DIRECT,',
              'IP-ASN,13335,Proxy',
              'RULE-SET,cn_ip,DIRECT',
              'RULE-SET,cn_domain,DIRECT',
              'IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
              'GEOIP,CN,DIRECT,src',
              'AND,((NETWORK,UDP),(NOT,((GEOIP,CN)))),Claude Guard',
              'DOMAIN-SUFFIX,example.com,Proxy',
              'MATCH,Proxy',
            ],
            ipCidrRuleSets: const {'cn_ip'},
          ),
          const [
            'IP-CIDR,1.2.3.0/24,Proxy,no-resolve',
            'IP-CIDR6,2001:db8::/32,Proxy,no-resolve',
            'IP-SUFFIX,1.2.3.4/24,Proxy,no-resolve',
            'GEOIP,CN,DIRECT,no-resolve',
            'GEOIP,cn,DIRECT,no-resolve',
            'GEOIP,CN,DIRECT,no-resolve',
            'IP-ASN,13335,Proxy,no-resolve',
            'RULE-SET,cn_ip,DIRECT,no-resolve',
            'RULE-SET,cn_domain,DIRECT',
            'IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
            'GEOIP,CN,DIRECT,src',
            'AND,((NETWORK,UDP),(NOT,((GEOIP,CN)))),Claude Guard',
            'DOMAIN-SUFFIX,example.com,Proxy',
            'MATCH,Proxy',
          ],
        );
      },
    );

    test(
      'inserts missing CN domain and private rules before GEOIP,CN and takes over MATCH',
      () {
        final runtime = resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(
            nodeLink: 'vless://id@us.example.com:443',
            parsedProxy: sampleVlessProxy,
          ),
          effectiveTunEnabled: true,
        );
        final rawConfig = <String, dynamic>{
          'proxy-groups': [
            {
              'name': 'Ghelper',
              'type': 'select',
              'proxies': ['US-01'],
            },
          ],
          'rules': [
            'DOMAIN-SUFFIX,ip138.com,DIRECT',
            'DOMAIN-SUFFIX,openai.com,Ghelper',
            'GEOIP,CN,DIRECT',
            'MATCH, Ghelper',
          ],
        };

        applyClaudeGuardToConfig(
          rawConfig,
          runtime: runtime,
          hasProfileBase: false,
        );

        final rules = rawConfig['rules'] as List<String>;
        final tailStart = rules.indexOf('DOMAIN-SUFFIX,ip138.com,DIRECT');
        expect(rules.sublist(tailStart), const [
          'DOMAIN-SUFFIX,ip138.com,DIRECT',
          'DOMAIN-SUFFIX,openai.com,Ghelper',
          'GEOSITE,private,DIRECT',
          'GEOIP,LAN,DIRECT,no-resolve',
          'GEOSITE,cn,DIRECT',
          'GEOIP,CN,DIRECT,no-resolve',
          'MATCH,$claudeGuardFallbackGroupName',
        ]);
      },
    );

    test(
      'resolves multi-hop direct-first group for GEOSITE,cn and normalizes ipcidr RULE-SET',
      () {
        final runtime = resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(
            nodeLink: 'vless://id@us.example.com:443',
            parsedProxy: sampleVlessProxy,
          ),
          effectiveTunEnabled: true,
        );
        final rawConfig = <String, dynamic>{
          'rule-providers': {
            'cncidr': {'type': 'file', 'behavior': 'ipcidr'},
            'MyCustomDirect': {'type': 'file', 'behavior': 'domain'},
          },
          'proxy-groups': [
            {
              'name': 'Proxy',
              'type': 'select',
              'proxies': ['US-01'],
            },
            {
              'name': 'DirectBase',
              'type': 'select',
              'proxies': ['DIRECT', 'Proxy'],
            },
            {
              'name': 'Domestic',
              'type': 'select',
              'proxies': ['DirectBase', 'Proxy'],
            },
          ],
          'rules': [
            'RULE-SET,MyCustomDirect,Domestic',
            'RULE-SET,cncidr,Domestic',
            'GEOIP,CN,Domestic,src',
            'GEOIP,CN,Domestic,resolve',
            'MATCH,Proxy',
          ],
        };

        applyClaudeGuardToConfig(
          rawConfig,
          runtime: runtime,
          hasProfileBase: false,
        );

        final rules = rawConfig['rules'] as List<String>;
        final tailStart = rules.indexOf('RULE-SET,MyCustomDirect,Domestic');
        expect(rules.sublist(tailStart), const [
          'RULE-SET,MyCustomDirect,Domestic',
          'RULE-SET,cncidr,Domestic,no-resolve',
          'GEOIP,CN,Domestic,src',
          'GEOSITE,private,DIRECT',
          'GEOIP,LAN,DIRECT,no-resolve',
          'GEOSITE,cn,Domestic',
          'GEOIP,CN,Domestic,no-resolve',
          'MATCH,$claudeGuardFallbackGroupName',
        ]);
      },
    );

    test('avoids duplicating CN rules when GEOIP,CN exists without MATCH', () {
      final runtime = resolveClaudeGuardRuntime(
        const ClaudeGuardConfig(
          nodeLink: 'vless://id@us.example.com:443',
          parsedProxy: sampleVlessProxy,
        ),
        effectiveTunEnabled: true,
      );
      final rawConfig = <String, dynamic>{
        'rules': ['DOMAIN-SUFFIX,example.com,Proxy', 'GEOIP,CN,DIRECT'],
      };

      applyClaudeGuardToConfig(
        rawConfig,
        runtime: runtime,
        hasProfileBase: false,
      );

      final rules = rawConfig['rules'] as List<String>;
      final tailStart = rules.indexOf('DOMAIN-SUFFIX,example.com,Proxy');
      expect(rules.sublist(tailStart), const [
        'DOMAIN-SUFFIX,example.com,Proxy',
        'GEOSITE,private,DIRECT',
        'GEOIP,LAN,DIRECT,no-resolve',
        'GEOSITE,cn,DIRECT',
        'GEOIP,CN,DIRECT,no-resolve',
        'MATCH,$claudeGuardFallbackGroupName',
      ]);
    });

    test(
      'fails closed on Claude rules and DNS when inactive and routes fallback group cleanly',
      () {
        final runtime = resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(),
          effectiveTunEnabled: true,
        );
        final withProfile = <String, dynamic>{
          'proxy-groups': [
            {
              'name': 'UserProxy',
              'type': 'select',
              'proxies': ['NodeA'],
            },
          ],
          'rules': ['DOMAIN-SUFFIX,example.com,UserProxy', 'MATCH,UserProxy'],
        };

        applyClaudeGuardToConfig(
          withProfile,
          runtime: runtime,
          hasProfileBase: false,
        );

        final dns = withProfile['dns'] as Map<String, dynamic>;
        final policy = dns['nameserver-policy'] as Map<String, dynamic>;
        expect(policy['+.claude.ai'], 'rcode://refused');
        expect(policy['+.anthropic.com'], 'rcode://refused');
        expect(policy['stun.voip.blackberry.com'], 'rcode://refused');
        expect(
          policy['geosite:cn,private'],
          contains('https://dns.alidns.com/dns-query#DIRECT'),
        );

        final rules = withProfile['rules'] as List<String>;
        expect(rules, contains('DOMAIN-SUFFIX,claude.ai,REJECT-DROP'));
        expect(rules, contains('DOMAIN,stun.voip.blackberry.com,REJECT-DROP'));
        expect(rules.where((r) => r.startsWith('MATCH,')), [
          'MATCH,$claudeGuardFallbackGroupName',
        ]);
        final groups = {
          for (final g in withProfile['proxy-groups'] as List)
            (g as Map)['name'] as String: g,
        };
        expect(groups[claudeGuardFallbackGroupName]!['proxies'], [
          'UserProxy',
          'DIRECT',
        ]);

        final emptyConfig = <String, dynamic>{'rules': <String>[]};
        applyClaudeGuardToConfig(
          emptyConfig,
          runtime: runtime,
          hasProfileBase: false,
        );
        final emptyGroups = {
          for (final g in emptyConfig['proxy-groups'] as List)
            (g as Map)['name'] as String: g,
        };
        expect(emptyGroups[claudeGuardFallbackGroupName]!['proxies'], [
          'REJECT-DROP',
        ]);
      },
    );

    test('writes overlay keys when merging against a profile base', () {
      final runtime = resolveClaudeGuardRuntime(
        const ClaudeGuardConfig(
          nodeLink: 'vless://id@us.example.com:443',
          parsedProxy: sampleVlessProxy,
        ),
        effectiveTunEnabled: true,
      );
      final rawConfig = <String, dynamic>{'rules': <String>[]};

      applyClaudeGuardToConfig(
        rawConfig,
        runtime: runtime,
        hasProfileBase: true,
      );

      expect(rawConfig[claudeGuardOverlayProxiesKey], hasLength(1));
      expect(rawConfig[claudeGuardOverlayGroupMemberKey], claudeGuardNodeName);
      expect(rawConfig[claudeGuardOverlayServiceGroupsKey], hasLength(3));
      expect(rawConfig[claudeGuardOverlayCnRulesKey], claudeGuardCnDirectRules);
      expect(rawConfig[claudeGuardOverlayFallbackRulesKey], [
        'MATCH,$claudeGuardFallbackGroupName',
      ]);
    });

    test(
      'injects eligible select groups, prevents multi-hop dialer cycles, and isolates include-all',
      () {
        final runtime = resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(
            nodeLink: 'vless://id@us.example.com:443',
            parsedProxy: sampleVlessProxy,
            dialerProxy: 'DialerTop',
          ),
          effectiveTunEnabled: true,
          availableOutbounds: const {'DialerTop'},
        );
        final rawConfig = <String, dynamic>{
          'proxies': [
            {
              'name': 'NodeA',
              'type': 'socks5',
              'server': '1.1.1.1',
              'port': 1080,
            },
          ],
          'proxy-groups': [
            {
              'name': 'MainSelect',
              'type': 'select',
              'proxies': ['Auto', 'NodeA'],
            },
            {
              'name': 'AI',
              'type': 'select',
              'proxies': ['MainSelect', 'NodeA'],
            },
            {
              'name': 'DialerTop',
              'type': 'select',
              'proxies': ['DialerSub', 'NodeA'],
            },
            {
              'name': 'DialerSub',
              'type': 'select',
              'proxies': ['NodeA'],
            },
            {
              'name': 'Auto',
              'type': 'url-test',
              'proxies': ['NodeA'],
            },
            {
              'name': 'Failover',
              'type': 'fallback',
              'proxies': ['NodeA'],
            },
            {
              'name': 'AdBlock',
              'type': 'select',
              'proxies': ['REJECT', 'DIRECT'],
            },
            {
              'name': 'Domestic',
              'type': 'select',
              'proxies': ['DIRECT', 'MainSelect'],
            },
            {
              'name': 'FilteredMain',
              'type': 'select',
              'include-all': true,
              'filter': '(?!.*剩余流量|到期).*',
              'exclude-filter': '官网`',
            },
            {
              'name': 'AutoAll',
              'type': 'url-test',
              'include-all': true,
              'exclude-filter': '到期|流量',
            },
            {
              'name': 'AllManual',
              'type': 'select',
              'include-all-proxies': true,
              'proxies': ['Auto'],
            },
          ],
          'rules': ['MATCH,MainSelect'],
        };

        applyClaudeGuardToConfig(
          rawConfig,
          runtime: runtime,
          hasProfileBase: false,
        );

        final proxies = rawConfig['proxies'] as List;
        expect((proxies.first as Map)['name'], 'NodeA');
        expect((proxies.last as Map)['name'], claudeGuardNodeName);

        final groups = {
          for (final g in rawConfig['proxy-groups'] as List)
            (g as Map)['name'] as String: g,
        };
        expect(groups['MainSelect']!['proxies'], [
          'Auto',
          claudeGuardNodeName,
          'NodeA',
        ]);
        expect(groups['AI']!['proxies'], [
          'MainSelect',
          claudeGuardNodeName,
          'NodeA',
        ]);
        expect(groups['DialerTop']!['proxies'], ['DialerSub', 'NodeA']);
        expect(groups['DialerSub']!['proxies'], ['NodeA']);
        expect(groups['Auto']!['proxies'], ['NodeA']);
        expect(groups['Failover']!['proxies'], ['NodeA']);
        expect(groups['AdBlock']!['proxies'], ['REJECT', 'DIRECT']);
        expect(groups['Domestic']!['proxies'], ['DIRECT', 'MainSelect']);
        expect(
          groups['FilteredMain']!['exclude-filter'],
          r'官网`^(?:Claude Guard|Claude Guard Relay)$',
        );
        expect(
          groups['AutoAll']!['exclude-filter'],
          r'到期|流量`^(?:Claude Guard|Claude Guard Relay)$',
        );
        expect(groups['AllManual']!['proxies'], ['Auto']);
      },
    );

    test('does not inject Claude Guard into proxy groups when fail-closed', () {
      final runtime = resolveClaudeGuardRuntime(
        const ClaudeGuardConfig(),
        effectiveTunEnabled: true,
      );
      final rawConfig = <String, dynamic>{
        'proxy-groups': [
          {
            'name': 'MainSelect',
            'type': 'select',
            'proxies': ['NodeA'],
          },
        ],
        'rules': ['MATCH,MainSelect'],
      };

      applyClaudeGuardToConfig(
        rawConfig,
        runtime: runtime,
        hasProfileBase: false,
      );

      final groups = [
        for (final g in rawConfig['proxy-groups'] as List) g as Map,
      ];
      expect(groups.first['proxies'], ['NodeA']);
      expect(
        groups.map((g) => g['name']),
        containsAll([
          claudeGuardGoogleGroupName,
          claudeGuardAppleGroupName,
          claudeGuardFallbackGroupName,
        ]),
      );
    });

    test(
      'appends Google, Apple, and guard-first Fallback groups with expected order and rules',
      () {
        final runtime = resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(
            nodeLink: 'vless://id@us.example.com:443',
            parsedProxy: sampleVlessProxy,
          ),
          effectiveTunEnabled: true,
        );
        final rawConfig = <String, dynamic>{
          'proxies': [
            {
              'name': 'US-01',
              'type': 'socks5',
              'server': '1.1.1.1',
              'port': 1080,
            },
            {
              'name': 'JP-01',
              'type': 'socks5',
              'server': '2.2.2.2',
              'port': 1080,
            },
          ],
          'proxy-groups': [
            {
              'name': 'MainSelect',
              'type': 'select',
              'proxies': ['Auto', 'US-01', 'JP-01'],
            },
            {
              'name': 'Auto',
              'type': 'url-test',
              'proxies': ['US-01', 'JP-01'],
            },
            {
              'name': 'LegacyMatch',
              'type': 'select',
              'proxies': ['MainSelect', 'US-01'],
            },
            {
              'name': 'AdBlock',
              'type': 'select',
              'proxies': ['REJECT', 'DIRECT'],
            },
            {
              'name': 'US-Auto',
              'type': 'url-test',
              'proxies': ['US-01'],
            },
          ],
          'rules': ['MATCH,LegacyMatch'],
        };

        applyClaudeGuardToConfig(
          rawConfig,
          runtime: runtime,
          hasProfileBase: false,
        );

        final groups = {
          for (final g in rawConfig['proxy-groups'] as List)
            (g as Map)['name'] as String: g,
        };
        expect(groups[claudeGuardGoogleGroupName]!['proxies'], [
          'MainSelect',
          claudeGuardNodeName,
          'Auto',
          'US-Auto',
          'DIRECT',
          'US-01',
          'JP-01',
        ]);
        expect(groups[claudeGuardAppleGroupName]!['proxies'], [
          'DIRECT',
          claudeGuardNodeName,
          'MainSelect',
          'Auto',
          'US-Auto',
          'US-01',
          'JP-01',
        ]);
        expect(groups[claudeGuardFallbackGroupName]!['proxies'], [
          claudeGuardNodeName,
          'LegacyMatch',
          'MainSelect',
          'Auto',
          'US-Auto',
          'DIRECT',
          'US-01',
          'JP-01',
        ]);

        final rules = rawConfig['rules'] as List<String>;
        final stunIdx = rules.indexOf(
          'DOMAIN-SUFFIX,stun.l.google.com,$claudeGuardNodeName',
        );
        final claudeIdx = rules.indexOf(
          'DOMAIN-SUFFIX,claude.ai,$claudeGuardNodeName',
        );
        final ytIdx = rules.indexOf(
          'GEOSITE,youtube,$claudeGuardGoogleGroupName',
        );
        final googleIdx = rules.indexOf(
          'GEOSITE,google,$claudeGuardGoogleGroupName',
        );
        final appleIdx = rules.indexOf(
          'GEOSITE,apple,$claudeGuardAppleGroupName',
        );
        final cnIdx = rules.indexOf('GEOSITE,cn,DIRECT');
        final matchIdx = rules.indexOf('MATCH,$claudeGuardFallbackGroupName');
        expect(stunIdx, lessThan(claudeIdx));
        expect(claudeIdx, lessThan(ytIdx));
        expect(ytIdx, lessThan(googleIdx));
        expect(googleIdx, lessThan(appleIdx));
        expect(appleIdx, lessThan(cnIdx));
        expect(cnIdx, lessThan(matchIdx));
      },
    );

    test(
      'makeRealProfileTask omits system:// DNS when claudeGuard is applied',
      () async {
        final runtime = resolveClaudeGuardRuntime(
          const ClaudeGuardConfig(
            nodeLink: 'vless://id@us.example.com:443',
            parsedProxy: sampleVlessProxy,
          ),
          effectiveTunEnabled: true,
        );

        final real = await makeRealProfileTask(
          const MakeRealProfileState(
            profilesPath: '/tmp/profiles',
            profileId: 1,
            rawConfig: {},
            realPatchConfig: PatchClashConfig(mode: Mode.direct, ipv6: true),
            appendSystemDns: true,
            proxyGroups: [],
            rules: [],
            addedRules: [],
            defaultUA: 'FlClash/test',
          ),
          claudeGuard: runtime,
          hasProfileBase: false,
        );

        final decoded = loadYaml(real.yaml) as YamlMap;
        expect(decoded['mode'], 'rule');
        expect(decoded['ipv6'], isFalse);
        final dns = decoded['dns'] as YamlMap;
        expect((dns['nameserver'] as YamlList).contains('system://'), isFalse);
      },
    );
  });
}
