package core

import (
	"slices"
	"testing"
)

func TestMergeProfileBaseAppendsGuardProxiesAndTakesOverMatchWithFallbackGroup(t *testing.T) {
	path := writeBaseProfile(t, baseProfile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{"DOMAIN-SUFFIX,claude.ai,Claude Guard"},
		map[string]any{
			guardOverlayProxiesKey: []map[string]any{
				{
					"name":   "Claude Guard",
					"type":   "socks5",
					"server": "127.0.0.1",
					"port":   1088,
				},
			},
			guardOverlayGroupMemberKey: "Claude Guard",
			guardOverlayServiceGroupsKey: []map[string]any{
				{"name": "🐟 兜底分流", "mode": "guard-first"},
			},
			guardOverlayCnRulesKey: []string{
				"GEOSITE,private,DIRECT",
				"GEOIP,LAN,DIRECT,no-resolve",
				"GEOSITE,cn,DIRECT",
				"GEOIP,CN,DIRECT,no-resolve",
			},
			guardOverlayFallbackRulesKey: []string{"MATCH,🐟 兜底分流"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	root := doc.Content[0]
	for _, key := range []string{
		guardOverlayProxiesKey,
		guardOverlayGroupMemberKey,
		guardOverlayServiceGroupsKey,
		guardOverlayCnRulesKey,
		guardOverlayFallbackRulesKey,
	} {
		if mappingValue(root, key) != nil {
			t.Errorf("temporary key %s remained in merged YAML", key)
		}
	}

	var decoded struct {
		Proxies     []map[string]any `yaml:"proxies"`
		ProxyGroups []struct {
			Name    string   `yaml:"name"`
			Proxies []string `yaml:"proxies"`
		} `yaml:"proxy-groups"`
		Rules []string `yaml:"rules"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	if len(decoded.Proxies) != 3 || decoded.Proxies[2]["name"] != "Claude Guard" {
		t.Errorf("proxies = %v, want Claude Guard appended after a and b", decoded.Proxies)
	}
	wantRules := []string{
		"DOMAIN-SUFFIX,claude.ai,Claude Guard",
		"DOMAIN-SUFFIX,example.com,g",
		"GEOSITE,private,DIRECT",
		"GEOIP,LAN,DIRECT,no-resolve",
		"GEOSITE,cn,DIRECT",
		"GEOIP,CN,DIRECT,no-resolve",
		"MATCH,🐟 兜底分流",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
	var fallbackProxies []string
	for _, group := range decoded.ProxyGroups {
		if group.Name == "🐟 兜底分流" {
			fallbackProxies = group.Proxies
		}
	}
	wantFallback := []string{"Claude Guard", "DIRECT", "g", "a", "b"}
	if !slices.Equal(fallbackProxies, wantFallback) {
		t.Errorf("fallback group proxies = %v, want %v", fallbackProxies, wantFallback)
	}
}

func TestMergeProfileBaseReplacesDuplicateProxyAndAppendsCnWhenNoMatch(t *testing.T) {
	profile := `proxies:
  - {name: Claude Guard, type: socks5, server: 1.1.1.1, port: 1080}
  - {name: user-node, type: socks5, server: 127.0.0.1, port: 1080}
rules:
  - DOMAIN-SUFFIX,example.com,user-node
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{"DOMAIN-SUFFIX,claude.ai,Claude Guard"},
		map[string]any{
			guardOverlayProxiesKey: []map[string]any{
				{
					"name":   "Claude Guard",
					"type":   "socks5",
					"server": "127.0.0.1",
					"port":   1088,
				},
			},
			guardOverlayCnRulesKey: []string{
				"GEOSITE,private,DIRECT",
				"GEOIP,LAN,DIRECT,no-resolve",
				"GEOSITE,cn,DIRECT",
				"GEOIP,CN,DIRECT,no-resolve",
			},
			guardOverlayFallbackRulesKey: []string{"MATCH,🐟 兜底分流"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	var decoded struct {
		Proxies []map[string]any `yaml:"proxies"`
		Rules   []string         `yaml:"rules"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	if len(decoded.Proxies) != 2 || decoded.Proxies[0]["name"] != "user-node" || decoded.Proxies[1]["port"] != 1088 {
		t.Errorf("proxies = %v, want user-node first and replaced Claude Guard appended", decoded.Proxies)
	}
	wantRules := []string{
		"DOMAIN-SUFFIX,claude.ai,Claude Guard",
		"DOMAIN-SUFFIX,example.com,user-node",
		"GEOSITE,private,DIRECT",
		"GEOIP,LAN,DIRECT,no-resolve",
		"GEOSITE,cn,DIRECT",
		"GEOIP,CN,DIRECT,no-resolve",
		"MATCH,🐟 兜底分流",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
}

func TestMergeProfileBaseInjectsSelectGroupsAvoidsMultiHopDialerAndIsolatesIncludeAll(t *testing.T) {
	profile := `proxies:
  - {name: node-a, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - name: MainSelect
    type: select
    proxies: &shared_nodes
      - Auto
      - node-a
  - name: AI
    type: select
    proxies:
      - MainSelect
      - node-a
  - name: DialerTop
    type: select
    proxies:
      - DialerSub
      - node-a
  - name: DialerSub
    type: select
    proxies:
      - node-a
  - name: Auto
    type: url-test
    proxies: *shared_nodes
  - name: Failover
    type: fallback
    proxies:
      - node-a
  - name: AdBlock
    type: select
    proxies:
      - REJECT
      - DIRECT
  - name: DirectGroup
    type: select
    proxies:
      - DIRECT
      - MainSelect
  - name: FilteredMain
    type: select
    include-all: true
    filter: "(?!.*剩余流量|到期).*"
    exclude-filter: "官网` + "`" + `"
  - name: AutoIncludeAll
    type: url-test
    include-all: true
    exclude-filter: "到期|流量"
  - name: PlainIncludeAllSelect
    type: select
    include-all-proxies: true
rules:
  - MATCH,MainSelect
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{"DOMAIN-SUFFIX,claude.ai,Claude Guard"},
		map[string]any{
			guardOverlayProxiesKey: []map[string]any{
				{
					"name":         "Claude Guard",
					"type":         "socks5",
					"server":       "127.0.0.1",
					"port":         1088,
					"dialer-proxy": "DialerTop",
				},
				{
					"name":   "Claude Guard Relay",
					"type":   "socks5",
					"server": "127.0.0.1",
					"port":   1089,
				},
			},
			guardOverlayGroupMemberKey: "Claude Guard",
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}

	var decoded struct {
		ProxyGroups []struct {
			Name          string   `yaml:"name"`
			Proxies       []string `yaml:"proxies"`
			ExcludeFilter string   `yaml:"exclude-filter"`
		} `yaml:"proxy-groups"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	byName := map[string]struct {
		proxies       []string
		excludeFilter string
	}{}
	for _, group := range decoded.ProxyGroups {
		byName[group.Name] = struct {
			proxies       []string
			excludeFilter string
		}{proxies: group.Proxies, excludeFilter: group.ExcludeFilter}
	}

	if !slices.Equal(byName["MainSelect"].proxies, []string{"Auto", "Claude Guard", "node-a"}) {
		t.Errorf("MainSelect = %v, want Claude Guard inserted at index 1", byName["MainSelect"].proxies)
	}
	if !slices.Equal(byName["AI"].proxies, []string{"MainSelect", "Claude Guard", "node-a"}) {
		t.Errorf("AI = %v, want Claude Guard inserted at index 1", byName["AI"].proxies)
	}
	if !slices.Equal(byName["Auto"].proxies, []string{"Auto", "node-a"}) {
		t.Errorf("Auto = %v, shared YAML anchor must not be mutated", byName["Auto"].proxies)
	}
	if !slices.Equal(byName["Failover"].proxies, []string{"node-a"}) {
		t.Errorf("Failover = %v, fallback group must stay untouched", byName["Failover"].proxies)
	}
	if !slices.Equal(byName["DialerTop"].proxies, []string{"DialerSub", "node-a"}) {
		t.Errorf("DialerTop = %v, must skip direct dialer-proxy group", byName["DialerTop"].proxies)
	}
	if !slices.Equal(byName["DialerSub"].proxies, []string{"node-a"}) {
		t.Errorf("DialerSub = %v, must skip transitive dialer-proxy dependency", byName["DialerSub"].proxies)
	}
	if !slices.Equal(byName["AdBlock"].proxies, []string{"REJECT", "DIRECT"}) {
		t.Errorf("AdBlock = %v, must skip REJECT-first group", byName["AdBlock"].proxies)
	}
	if !slices.Equal(byName["DirectGroup"].proxies, []string{"DIRECT", "MainSelect"}) {
		t.Errorf("DirectGroup = %v, must skip DIRECT-first group", byName["DirectGroup"].proxies)
	}
	if want := "官网`" + guardExcludeBothPattern; byName["FilteredMain"].excludeFilter != want {
		t.Errorf("FilteredMain exclude-filter = %q, want %q", byName["FilteredMain"].excludeFilter, want)
	}
	if want := "到期|流量`" + guardExcludeBothPattern; byName["AutoIncludeAll"].excludeFilter != want {
		t.Errorf("AutoIncludeAll exclude-filter = %q, want %q", byName["AutoIncludeAll"].excludeFilter, want)
	}
	if byName["PlainIncludeAllSelect"].excludeFilter != guardExcludeRelayPattern {
		t.Errorf("PlainIncludeAllSelect exclude-filter = %q, want %q", byName["PlainIncludeAllSelect"].excludeFilter, guardExcludeRelayPattern)
	}
}

func TestMergeProfileBaseAppendsGoogleAppleAndGuardFirstFallbackServiceGroups(t *testing.T) {
	profile := `proxies:
  - {name: US-01, type: socks5, server: 127.0.0.1, port: 1080}
  - {name: JP-01, type: socks5, server: 127.0.0.2, port: 1080}
proxy-providers:
  AirportPool:
    type: file
    path: ./pool.yaml
proxy-groups:
  - name: MainSelect
    type: select
    proxies:
      - Auto
      - US-01
  - name: Auto
    type: url-test
    proxies:
      - US-01
      - JP-01
  - name: LegacyMatch
    type: select
    proxies:
      - MainSelect
  - name: AdBlock
    type: select
    proxies:
      - REJECT
      - DIRECT
  - name: US-Auto
    type: url-test
    proxies:
      - US-01
rules:
  - MATCH,LegacyMatch
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{
			"DOMAIN-SUFFIX,claude.ai,Claude Guard",
			"GEOSITE,google,🌐 谷歌服务",
			"GEOSITE,apple,🍎 苹果服务",
		},
		map[string]any{
			guardOverlayProxiesKey: []map[string]any{
				{
					"name":   "Claude Guard",
					"type":   "socks5",
					"server": "127.0.0.1",
					"port":   1088,
				},
				{
					"name":   "Claude Guard Relay",
					"type":   "socks5",
					"server": "127.0.0.1",
					"port":   1089,
				},
			},
			guardOverlayGroupMemberKey: "Claude Guard",
			guardOverlayServiceGroupsKey: []map[string]any{
				{"name": "🌐 谷歌服务", "mode": "proxy-first"},
				{"name": "🍎 苹果服务", "mode": "direct-first"},
				{"name": "🐟 兜底分流", "mode": "guard-first"},
			},
			guardOverlayCnRulesKey: []string{
				"GEOSITE,private,DIRECT",
				"GEOIP,LAN,DIRECT,no-resolve",
				"GEOSITE,cn,DIRECT",
				"GEOIP,CN,DIRECT,no-resolve",
			},
			guardOverlayFallbackRulesKey: []string{"MATCH,🐟 兜底分流"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}

	var decoded struct {
		ProxyGroups []struct {
			Name    string   `yaml:"name"`
			Type    string   `yaml:"type"`
			Proxies []string `yaml:"proxies"`
			Use     []string `yaml:"use"`
		} `yaml:"proxy-groups"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	byName := map[string]struct {
		typ     string
		proxies []string
		use     []string
	}{}
	for _, group := range decoded.ProxyGroups {
		byName[group.Name] = struct {
			typ     string
			proxies []string
			use     []string
		}{typ: group.Type, proxies: group.Proxies, use: group.Use}
	}

	wantGoogle := []string{"MainSelect", "Claude Guard", "Auto", "US-Auto", "DIRECT", "US-01", "JP-01"}
	if google := byName["🌐 谷歌服务"]; google.typ != "select" || !slices.Equal(google.proxies, wantGoogle) || !slices.Equal(google.use, []string{"AirportPool"}) {
		t.Errorf("google = %+v, want proxies=%v use=[AirportPool]", google, wantGoogle)
	}

	wantApple := []string{"DIRECT", "Claude Guard", "MainSelect", "Auto", "US-Auto", "US-01", "JP-01"}
	if apple := byName["🍎 苹果服务"]; apple.typ != "select" || !slices.Equal(apple.proxies, wantApple) || !slices.Equal(apple.use, []string{"AirportPool"}) {
		t.Errorf("apple = %+v, want proxies=%v use=[AirportPool]", apple, wantApple)
	}

	wantFallback := []string{"Claude Guard", "LegacyMatch", "MainSelect", "Auto", "US-Auto", "DIRECT", "US-01", "JP-01"}
	if fb := byName["🐟 兜底分流"]; fb.typ != "select" || !slices.Equal(fb.proxies, wantFallback) || !slices.Equal(fb.use, []string{"AirportPool"}) {
		t.Errorf("fallback = %+v, want proxies=%v use=[AirportPool]", fb, wantFallback)
	}
}

func TestMergeProfileBaseFallbackGroupDegradesCleanlyWhenInactive(t *testing.T) {
	profile := `proxies:
  - {name: US-01, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - name: Ghelper
    type: select
    proxies:
      - US-01
rules:
  - MATCH, Ghelper
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{"DOMAIN-SUFFIX,claude.ai,REJECT-DROP"},
		map[string]any{
			guardOverlayServiceGroupsKey: []map[string]any{
				{"name": "🐟 兜底分流", "mode": "guard-first"},
			},
			guardOverlayCnRulesKey: []string{
				"GEOSITE,private,DIRECT",
				"GEOIP,LAN,DIRECT,no-resolve",
				"GEOSITE,cn,DIRECT",
				"GEOIP,CN,DIRECT,no-resolve",
			},
			guardOverlayFallbackRulesKey: []string{"MATCH,🐟 兜底分流"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	var decoded struct {
		ProxyGroups []struct {
			Name    string   `yaml:"name"`
			Proxies []string `yaml:"proxies"`
		} `yaml:"proxy-groups"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	var fb []string
	for _, group := range decoded.ProxyGroups {
		if group.Name == "🐟 兜底分流" {
			fb = group.Proxies
		}
	}
	if !slices.Equal(fb, []string{"Ghelper", "DIRECT", "US-01"}) {
		t.Errorf("inactive fallback group = %v, want [Ghelper DIRECT US-01]", fb)
	}
}

func TestMergeProfileBaseNormalizesStructuredIpRulesAndIpCidrRuleSets(t *testing.T) {
	profile := `proxies:
  - {name: node-a, type: socks5, server: 127.0.0.1, port: 1080}
rule-providers:
  cn_ip:
    type: file
    behavior: ipcidr
    path: ./cn_ip.yaml
  cn_domain:
    type: file
    behavior: domain
    path: ./cn_domain.yaml
rules:
  - IP-CIDR,1.2.3.0/24,node-a
  - IP-CIDR6,2001:db8::/32,node-a
  - IP-SUFFIX,1.2.3.4/24,node-a
  - GEOIP, CN , DIRECT , resolve
  - GEOIP,CN,DIRECT,
  - IP-ASN,13335,node-a
  - RULE-SET,cn_ip,DIRECT
  - RULE-SET,cn_domain,DIRECT
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - GEOIP,CN,DIRECT,src
  - DOMAIN-SUFFIX,example.com,node-a
  - MATCH,node-a
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{
			"DST-PORT,853,REJECT-DROP",
			"AND,((NETWORK,UDP),(NOT,((GEOIP,CN)))),Claude Guard",
		},
		nil,
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	var decoded struct {
		Rules []string `yaml:"rules"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	wantRules := []string{
		"DST-PORT,853,REJECT-DROP",
		"AND,((NETWORK,UDP),(NOT,((GEOIP,CN)))),Claude Guard",
		"IP-CIDR,1.2.3.0/24,node-a,no-resolve",
		"IP-CIDR6,2001:db8::/32,node-a,no-resolve",
		"IP-SUFFIX,1.2.3.4/24,node-a,no-resolve",
		"GEOIP,CN,DIRECT,no-resolve",
		"GEOIP,CN,DIRECT,no-resolve",
		"IP-ASN,13335,node-a,no-resolve",
		"RULE-SET,cn_ip,DIRECT,no-resolve",
		"RULE-SET,cn_domain,DIRECT",
		"IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
		"GEOIP,CN,DIRECT,src",
		"DOMAIN-SUFFIX,example.com,node-a",
		"MATCH,node-a",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
}

func TestMergeProfileBaseInsertsCnPrivateBeforeGeoIpAndTakesOverGhelperMatch(t *testing.T) {
	profile := `proxies:
  - {name: node-a, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - name: Ghelper
    type: select
    proxies:
      - node-a
rules:
  - DOMAIN-SUFFIX,ip138.com,DIRECT
  - DOMAIN-SUFFIX,openai.com,Ghelper
  - GEOIP,CN,DIRECT
  - MATCH, Ghelper
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{"DOMAIN-SUFFIX,claude.ai,Claude Guard"},
		map[string]any{
			guardOverlayCnRulesKey: []string{
				"GEOSITE,private,DIRECT",
				"GEOIP,LAN,DIRECT,no-resolve",
				"GEOSITE,cn,DIRECT",
				"GEOIP,CN,DIRECT,no-resolve",
			},
			guardOverlayFallbackRulesKey: []string{"MATCH,🐟 兜底分流"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	var decoded struct {
		Rules []string `yaml:"rules"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	wantRules := []string{
		"DOMAIN-SUFFIX,claude.ai,Claude Guard",
		"DOMAIN-SUFFIX,ip138.com,DIRECT",
		"DOMAIN-SUFFIX,openai.com,Ghelper",
		"GEOSITE,private,DIRECT",
		"GEOIP,LAN,DIRECT,no-resolve",
		"GEOSITE,cn,DIRECT",
		"GEOIP,CN,DIRECT,no-resolve",
		"MATCH,🐟 兜底分流",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
}

func TestMergeProfileBaseResolvesMultiHopDirectGroupAndIgnoresRuleSetNameGuessing(t *testing.T) {
	profile := `proxies:
  - {name: node-a, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - name: Proxy
    type: select
    proxies:
      - node-a
  - name: DirectBase
    type: select
    proxies:
      - DIRECT
      - Proxy
  - name: Domestic
    type: select
    proxies:
      - DirectBase
      - Proxy
rules:
  - RULE-SET,MyCustomDirect,Domestic
  - GEOIP,CN,Domestic,src
  - GEOIP,CN,Domestic,resolve
  - MATCH,Proxy
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{"DOMAIN-SUFFIX,claude.ai,Claude Guard"},
		map[string]any{
			guardOverlayCnRulesKey: []string{
				"GEOSITE,private,DIRECT",
				"GEOIP,LAN,DIRECT,no-resolve",
				"GEOSITE,cn,DIRECT",
				"GEOIP,CN,DIRECT,no-resolve",
			},
			guardOverlayFallbackRulesKey: []string{"MATCH,🐟 兜底分流"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	var decoded struct {
		Rules []string `yaml:"rules"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	wantRules := []string{
		"DOMAIN-SUFFIX,claude.ai,Claude Guard",
		"RULE-SET,MyCustomDirect,Domestic",
		"GEOIP,CN,Domestic,src",
		"GEOSITE,private,DIRECT",
		"GEOIP,LAN,DIRECT,no-resolve",
		"GEOSITE,cn,Domestic",
		"GEOIP,CN,Domestic,no-resolve",
		"MATCH,🐟 兜底分流",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
}

func TestMergeProfileBaseDoesNotDuplicateExistingCnDomainAndPrivateRules(t *testing.T) {
	profile := `proxies:
  - {name: node-a, type: socks5, server: 127.0.0.1, port: 1080}
rules:
  - GEOSITE,private,DIRECT
  - GEOIP,LAN,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,node-a
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(
		t,
		base,
		[]string{"DOMAIN-SUFFIX,claude.ai,Claude Guard"},
		map[string]any{
			guardOverlayCnRulesKey: []string{
				"GEOSITE,private,DIRECT",
				"GEOIP,LAN,DIRECT,no-resolve",
				"GEOSITE,cn,DIRECT",
				"GEOIP,CN,DIRECT,no-resolve",
			},
			guardOverlayFallbackRulesKey: []string{"MATCH,🐟 兜底分流"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	var decoded struct {
		Rules []string `yaml:"rules"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	wantRules := []string{
		"DOMAIN-SUFFIX,claude.ai,Claude Guard",
		"GEOSITE,private,DIRECT",
		"GEOIP,LAN,DIRECT,no-resolve",
		"GEOSITE,cn,DIRECT",
		"GEOIP,CN,DIRECT,no-resolve",
		"MATCH,🐟 兜底分流",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
}
