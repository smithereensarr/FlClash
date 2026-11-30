import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_config.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_parser.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_provider.dart';
import 'package:fl_clash/features/custom_overlay/custom_overlay_rules.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';
import 'package:yaml/yaml.dart';

import '../helpers/preferences.dart';

class _MockCoreHandler extends Mock implements CoreHandlerInterface {}

const _sampleVlessProxy = <String, dynamic>{
  'name': 'US Home',
  'type': 'vless',
  'server': 'us.example.com',
  'port': 443,
  'uuid': '11111111-1111-1111-1111-111111111111',
  'tls': true,
  'udp': true,
};

const _sampleSocksProxy = <String, dynamic>{
  'name': 'JP Relay',
  'type': 'socks5',
  'server': 'jp.example.com',
  'port': 1080,
  'udp': true,
};

CustomNodeEntry _node({
  required String id,
  required String name,
  Map<String, dynamic> proxy = _sampleVlessProxy,
  String dialerProxy = '',
  bool enabled = true,
  bool injectIntoGroups = true,
  CustomNodeSourceType sourceType = CustomNodeSourceType.shareLink,
  String source =
      'vless://11111111-1111-1111-1111-111111111111@us.example.com:443#US%20Home',
}) {
  return CustomNodeEntry(
    id: id,
    name: name,
    sourceType: sourceType,
    source: source,
    proxy: proxy,
    dialerProxy: dialerProxy,
    enabled: enabled,
    injectIntoGroups: injectIntoGroups,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CustomOverlayConfig & runtime resolution', () {
    test('round-trips through JSON and preserves equality', () {
      final original = CustomOverlayConfig(
        stunMode: OverseasStunMode.block,
        nodes: [
          _node(
            id: 'n1',
            name: 'US Home',
            dialerProxy: 'JP Relay',
            injectIntoGroups: true,
          ),
          _node(
            id: 'n2',
            name: 'JP Relay',
            proxy: _sampleSocksProxy,
            sourceType: CustomNodeSourceType.yaml,
            source:
                'name: JP Relay\ntype: socks5\nserver: jp.example.com\nport: 1080',
            enabled: false,
            injectIntoGroups: false,
          ),
        ],
      );

      final encoded = jsonEncode(original.toJson());
      final decoded = CustomOverlayConfig.fromJson(
        Map<String, Object?>.from(jsonDecode(encoded) as Map),
      );

      expect(decoded, original);
      expect(decoded.hashCode, original.hashCode);
      expect(decoded.enabledCount, 1);
      expect(decoded.nodes.first.displaySummary, 'VLESS · us.example.com:443');
    });

    test('deduplicates names and normalizes proxy udp/dialer fields', () {
      expect(
        deduplicateCustomNodeName('US Home', ['US Home', 'US Home (2)']),
        'US Home (3)',
      );
      expect(deduplicateCustomNodeName('  ', const []), 'Custom Node');

      final httpProxy = normalizeCustomProxy(
        const {'type': 'http', 'server': 'proxy.example.com', 'port': 8080},
        name: 'HTTP Proxy',
        dialerProxy: 'Relay',
      );
      expect(httpProxy.containsKey('udp'), isFalse);
      expect(httpProxy['dialer-proxy'], 'Relay');

      final socksProxy = normalizeCustomProxy(const {
        'type': 'socks5',
        'server': 'socks.example.com',
        'port': 1080,
      }, name: 'Socks');
      expect(socksProxy['udp'], isTrue);
      expect(socksProxy.containsKey('dialer-proxy'), isFalse);
    });

    test(
      'resolves custom-to-custom dialer chains and skips missing/cyclic nodes',
      () {
        final config = CustomOverlayConfig(
          nodes: [
            _node(id: 'relay', name: 'JP Relay', proxy: _sampleSocksProxy),
            _node(id: 'landing', name: 'US Home', dialerProxy: 'JP Relay'),
            _node(id: 'missing', name: 'Broken', dialerProxy: 'MissingSub'),
            _node(id: 'cycA', name: 'Cycle A', dialerProxy: 'Cycle B'),
            _node(id: 'cycB', name: 'Cycle B', dialerProxy: 'Cycle A'),
            _node(id: 'disabled', name: 'Off', enabled: false),
            _node(
              id: 'hidden',
              name: 'Private Relay',
              proxy: _sampleSocksProxy,
              injectIntoGroups: false,
            ),
          ],
        );

        final runtime = resolveCustomOverlayRuntime(
          config,
          availableOutbounds: const {'HK-01', 'Proxy'},
        );

        expect(runtime.allInjectedNames, [
          'JP Relay',
          'US Home',
          'Private Relay',
        ]);
        expect(runtime.groupMemberNames, ['JP Relay', 'US Home']);
        expect(runtime.hasWarnings, isTrue);
        expect(runtime.skippedNodes['missing'], (
          reason: CustomNodeSkipReason.missingDialer,
          target: 'MissingSub',
        ));
        expect(
          runtime.skippedNodes['cycA']?.reason,
          CustomNodeSkipReason.dialerCycle,
        );
        expect(
          runtime.skippedNodes['cycB']?.reason,
          CustomNodeSkipReason.dialerCycle,
        );
        expect(runtime.skippedNodes.containsKey('disabled'), isFalse);
      },
    );
  });

  group('Custom node parser', () {
    late _MockCoreHandler handler;
    late CoreController core;

    setUp(() {
      handler = _MockCoreHandler();
      core = CoreController.scoped(handler);
    });

    test(
      'parses direct socks5/http/https URLs with base64 or plain credentials',
      () {
        final creds = base64Encode(utf8.encode('alice:p@ss'));
        final socks = tryParseDirectUrlProxy(
          'socks5://$creds@10.0.0.1:1080#My%20Socks',
        );
        expect(socks, isNotNull);
        expect(socks!['name'], 'My Socks');
        expect(socks['type'], 'socks5');
        expect(socks['username'], 'alice');
        expect(socks['password'], 'p@ss');
        expect(socks['udp'], isTrue);

        final https = tryParseDirectUrlProxy(
          'https://bob:secret@proxy.example.com:8443#TLS%20Proxy',
        );
        expect(https, isNotNull);
        expect(https!['type'], 'http');
        expect(https['tls'], isTrue);
        expect(https['skip-cert-verify'], isTrue);
        expect(https['name'], 'TLS Proxy');
      },
    );

    test(
      'parses batch share links and delegates non-direct links to core',
      () async {
        when(() => handler.decodeShareLinks(any())).thenAnswer(
          (_) async => [
            [_sampleVlessProxy],
          ],
        );
        when(() => handler.validateProxies(any())).thenAnswer((_) async => {});

        final result = await parseAndValidateCustomNodes(
          input:
              'socks5://user:pass@1.2.3.4:1080#Socks%20Node\n'
              'vless://11111111-1111-1111-1111-111111111111@us.example.com:443#US%20Home',
          core: core,
          invalidMessage: 'invalid',
        );

        expect(result.errors, isEmpty);
        expect(result.proxies, hasLength(2));
        expect(result.proxies[0].name, 'Socks Node');
        expect(result.proxies[1].name, 'US Home');
        verify(() => handler.decodeShareLinks(any())).called(1);
        verify(() => handler.validateProxies(any())).called(1);
      },
    );

    test(
      'parses Clash YAML mapping, sequence, and proxies block with dialer-proxy',
      () async {
        when(() => handler.validateProxies(any())).thenAnswer((_) async => {});

        const yamlSnippet = '''
proxies:
  - name: Home US
    type: socks5
    server: 192.0.2.10
    port: 1080
    dialer-proxy: HK-Group
  - name: Home JP
    type: http
    server: 192.0.2.11
    port: 8080
''';
        final result = await parseAndValidateCustomNodes(
          input: yamlSnippet,
          core: core,
          invalidMessage: 'invalid',
        );

        expect(result.errors, isEmpty);
        expect(result.proxies, hasLength(2));
        expect(result.proxies[0].name, 'Home US');
        expect(result.proxies[0].dialerProxy, 'HK-Group');
        expect(result.proxies[0].sourceType, CustomNodeSourceType.yaml);
        expect(result.proxies[0].proxy.containsKey('dialer-proxy'), isFalse);
        expect(result.proxies[1].name, 'Home JP');
      },
    );

    test('surfaces core validation issues and handles invalid input', () async {
      when(
        () => handler.validateProxies(any()),
      ).thenAnswer((_) async => {0: 'unsupported cipher'});

      final yamlResult = await parseAndValidateCustomNodes(
        input: 'name: Bad\ntype: ss\nserver: 1.2.3.4\nport: 443',
        core: core,
        invalidMessage: 'invalid',
      );
      expect(yamlResult.proxies, isEmpty);
      expect(yamlResult.errors.single, contains('unsupported cipher'));

      final bad = await parseAndValidateCustomNodes(
        input: 'not a link or yaml proxy',
        core: core,
        invalidMessage: 'invalid',
      );
      expect(bad.proxies, isEmpty);
      expect(bad.errors, ['invalid']);
    });
  });

  group('Anti-leak rules, DNS hardening, and config overlay', () {
    test(
      'STUN logic rules short-circuit before GEOIP checks and use chosen mode',
      () {
        final proxyRules = overlayAntiLeakRules(OverseasStunMode.proxy);
        expect(proxyRules, contains('DST-PORT,853,REJECT-DROP'));
        expect(proxyRules, contains('DOMAIN-SUFFIX,dns.google,REJECT-DROP'));
        final wildcardProxy = proxyRules.firstWhere(
          (rule) => rule.contains('DOMAIN-WILDCARD,stun.*'),
        );
        expect(
          wildcardProxy,
          startsWith(
            'AND,((OR,((DOMAIN-WILDCARD,stun.*),(DOMAIN-WILDCARD,*.stun.*),'
            '(DOMAIN-WILDCARD,turn.*),(DOMAIN-WILDCARD,*.turn.*))),',
          ),
        );
        expect(wildcardProxy, endsWith(',$overlayFallbackGroupName'));
        for (final logicRule in proxyRules.where(
          (rule) => rule.contains('GEOIP'),
        )) {
          expect(logicRule, contains('(GEOIP,LAN,no-resolve)'));
          expect(logicRule, contains('(GEOIP,CN,no-resolve)'));
        }

        final blockRules = overlayAntiLeakRules(OverseasStunMode.block);
        final wildcardBlock = blockRules.firstWhere(
          (rule) => rule.contains('DOMAIN-WILDCARD,stun.*'),
        );
        expect(wildcardBlock, endsWith(',REJECT-DROP'));
      },
    );

    test(
      'hardens DNS without fallback, cleans stun filter, and respects stun mode',
      () {
        final proxyDns = hardenOverlayDns({
          'fake-ip-filter': ['+.stun.l.google.com', '+.custom.local'],
          'fallback': ['114.114.114.114'],
        }, OverseasStunMode.proxy);
        expect(proxyDns['enable'], isTrue);
        expect(proxyDns['ipv6'], isFalse);
        expect(proxyDns['respect-rules'], isTrue);
        expect(proxyDns['enhanced-mode'], 'fake-ip');
        expect(proxyDns.containsKey('fallback'), isFalse);
        final filter = proxyDns['fake-ip-filter'] as List<String>;
        expect(
          filter,
          containsAll(['geosite:private', 'geosite:cn', '+.custom.local']),
        );
        expect(filter.any((item) => item.contains('stun')), isFalse);
        final policy = proxyDns['nameserver-policy'] as Map<String, dynamic>;
        expect(policy['geosite:cn,private'], [
          'https://dns.alidns.com/dns-query#DIRECT',
          'https://doh.pub/dns-query#DIRECT',
        ]);
        expect(policy['stun.voip.blackberry.com'], [
          'https://1.1.1.1/dns-query',
          'https://8.8.8.8/dns-query',
        ]);

        final blockDns = hardenOverlayDns(const {}, OverseasStunMode.block);
        final blockPolicy =
            blockDns['nameserver-policy'] as Map<String, dynamic>;
        expect(blockPolicy['stun.voip.blackberry.com'], 'rcode://refused');
        expect(blockPolicy['+.stun.cloudflare.com'], 'rcode://refused');
      },
    );

    test(
      'injects custom nodes into eligible groups and preserves outbound mode',
      () async {
        final runtime = resolveCustomOverlayRuntime(
          CustomOverlayConfig(
            nodes: [
              _node(id: 'n1', name: 'US Home', dialerProxy: 'RelayGroup'),
              _node(id: 'n2', name: 'JP Static', proxy: _sampleSocksProxy),
              _node(
                id: 'n3',
                name: 'Relay Only',
                proxy: _sampleSocksProxy,
                injectIntoGroups: false,
              ),
            ],
          ),
          availableOutbounds: const {'RelayGroup', 'Proxy', 'Auto', 'HK-01'},
        );

        final result = await makeRealProfileTask(
          const MakeRealProfileState(
            profilesPath: '/tmp',
            profileId: 1,
            rawConfig: {
              'proxies': [
                {
                  'name': 'HK-01',
                  'type': 'socks5',
                  'server': '1.1.1.1',
                  'port': 1080,
                },
              ],
              'proxy-groups': [
                {
                  'name': 'Proxy',
                  'type': 'select',
                  'proxies': ['Auto', 'HK-01'],
                },
                {
                  'name': 'RelayGroup',
                  'type': 'select',
                  'proxies': ['HK-01'],
                },
                {
                  'name': 'Auto',
                  'type': 'url-test',
                  'proxies': ['HK-01'],
                },
                {'name': 'AllAuto', 'type': 'url-test', 'include-all': true},
                {
                  'name': 'AllSelect',
                  'type': 'select',
                  'include-all-proxies': true,
                },
              ],
              'rules': ['IP-CIDR,8.8.8.8/32,Proxy', 'MATCH,Proxy'],
            },
            realPatchConfig: PatchClashConfig(mode: Mode.global, ipv6: true),
            appendSystemDns: true,
            proxyGroups: [],
            rules: [],
            addedRules: [],
            defaultUA: 'FlClash',
          ),
          customOverlay: runtime,
          hasProfileBase: false,
          enforceStrictRoute: true,
        );

        final parsed = loadYaml(result.yaml) as YamlMap;
        expect(parsed['mode'], 'global');
        expect(parsed['ipv6'], isFalse);
        expect(
          (parsed['dns']['nameserver'] as YamlList).contains('system://'),
          isFalse,
        );
        expect(parsed['tun']['strict-route'], isTrue);

        final groups = {
          for (final item in parsed['proxy-groups'] as YamlList)
            item['name'].toString(): item as YamlMap,
        };
        expect(List<String>.from(groups['Proxy']!['proxies'] as YamlList), [
          'Auto',
          'US Home',
          'JP Static',
          'HK-01',
        ]);
        expect(
          List<String>.from(groups['RelayGroup']!['proxies'] as YamlList),
          ['HK-01', 'JP Static'],
        );
        expect(List<String>.from(groups['Auto']!['proxies'] as YamlList), [
          'HK-01',
        ]);
        expect(
          groups['AllAuto']!['exclude-filter'].toString(),
          contains('US Home'),
        );
        expect(
          groups['AllAuto']!['exclude-filter'].toString(),
          contains('Relay Only'),
        );
        expect(
          groups['AllSelect']!['exclude-filter'].toString(),
          contains('Relay Only'),
        );
        expect(
          groups['AllSelect']!['exclude-filter'].toString(),
          isNot(contains('US Home')),
        );
        expect(
          List<String>.from(
            groups[overlayFallbackGroupName]!['proxies'] as YamlList,
          ),
          [
            'Proxy',
            'US Home',
            'JP Static',
            'Auto',
            'AllAuto',
            'DIRECT',
            'HK-01',
          ],
        );

        final rules = List<String>.from(parsed['rules'] as YamlList);
        expect(rules, contains('IP-CIDR,8.8.8.8/32,Proxy,no-resolve'));
        expect(rules, contains('GEOSITE,cn,DIRECT'));
        expect(rules, contains('GEOIP,CN,DIRECT,no-resolve'));
        expect(rules.last, 'MATCH,$overlayFallbackGroupName');
      },
    );

    test('works standalone without a subscription profile', () {
      final rawConfig = <String, dynamic>{'mode': 'rule'};
      final runtime = resolveCustomOverlayRuntime(
        CustomOverlayConfig(
          nodes: [_node(id: 'n1', name: 'Standalone US')],
        ),
        availableOutbounds: const <String>{},
      );
      applyCustomOverlayToConfig(
        rawConfig,
        runtime: runtime,
        hasProfileBase: false,
      );

      final groups = {
        for (final item in rawConfig['proxy-groups'] as List)
          (item as Map)['name'].toString(): item,
      };
      expect(groups[overlayFallbackGroupName]!['proxies'], [
        'Standalone US',
        'DIRECT',
      ]);
      expect(groups[overlayGoogleGroupName]!['proxies'], [
        'Standalone US',
        'DIRECT',
      ]);
      expect(groups[overlayAppleGroupName]!['proxies'], [
        'DIRECT',
        'Standalone US',
      ]);
    });
  });

  group('CustomOverlayNotifier', () {
    test(
      'persists add, rename with dialer propagation, toggle, reorder, remove',
      () async {
        await mockPreferences();
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(customOverlayProvider.notifier);
        await notifier.addNodes([
          _node(id: 'a', name: 'Relay', proxy: _sampleSocksProxy),
          _node(id: 'b', name: 'Landing', dialerProxy: 'Relay'),
        ]);
        expect(container.read(customOverlayProvider).nodes, hasLength(2));

        await notifier.updateNode(
          container
              .read(customOverlayProvider)
              .nodes
              .first
              .copyWith(name: 'Relay Renamed'),
        );
        expect(
          container.read(customOverlayProvider).nodes[1].dialerProxy,
          'Relay Renamed',
        );

        await notifier.toggleNodeEnabled('b', false);
        expect(container.read(customOverlayProvider).nodes[1].enabled, isFalse);

        await notifier.reorderNodes(0, 2);
        expect(
          container.read(customOverlayProvider).nodes.map((node) => node.id),
          ['b', 'a'],
        );

        await notifier.setStunMode(OverseasStunMode.block);
        final persisted = await preferences.getCustomOverlayConfig();
        expect(persisted.stunMode, OverseasStunMode.block);
        expect(persisted.nodes, hasLength(2));

        await notifier.removeNode('b');
        expect(container.read(customOverlayProvider).nodes.map((n) => n.id), [
          'a',
        ]);
      },
    );
  });
}
