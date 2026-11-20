package core

import (
	"slices"
	"testing"
)

func TestMergeProfileBaseAppliesGuardProxiesAndPreservesExistingMatch(t *testing.T) {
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
			guardOverlayCnRulesKey:       []string{"GEOSITE,cn,DIRECT"},
			guardOverlayFallbackRulesKey: []string{"MATCH,Claude Guard"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	root := doc.Content[0]
	for _, key := range []string{guardOverlayProxiesKey, guardOverlayCnRulesKey, guardOverlayFallbackRulesKey} {
		if mappingValue(root, key) != nil {
			t.Errorf("temporary key %s remained in merged YAML", key)
		}
	}

	var decoded struct {
		Proxies []map[string]any `yaml:"proxies"`
		Rules   []string         `yaml:"rules"`
	}
	if err := doc.Decode(&decoded); err != nil {
		t.Fatalf("decode merged = %v", err)
	}
	if len(decoded.Proxies) != 3 || decoded.Proxies[0]["name"] != "Claude Guard" {
		t.Errorf("proxies = %v, want Claude Guard prepended before a and b", decoded.Proxies)
	}
	if len(decoded.Rules) != 4 || decoded.Rules[0] != "DOMAIN-SUFFIX,claude.ai,Claude Guard" || decoded.Rules[3] != "MATCH,g" {
		t.Errorf("rules = %v, want existing MATCH preserved without extra tail", decoded.Rules)
	}
}

func TestMergeProfileBaseAppendsCnAndFallbackWhenProfileHasNoMatch(t *testing.T) {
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
			guardOverlayCnRulesKey:       []string{"GEOSITE,cn,DIRECT", "GEOIP,CN,DIRECT,no-resolve"},
			guardOverlayFallbackRulesKey: []string{"MATCH,Claude Guard"},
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
	if len(decoded.Proxies) != 2 || decoded.Proxies[0]["port"] != 1088 {
		t.Errorf("proxies = %v, want duplicate Claude Guard replaced by injected one", decoded.Proxies)
	}
	wantRules := []string{
		"DOMAIN-SUFFIX,claude.ai,Claude Guard",
		"DOMAIN-SUFFIX,example.com,user-node",
		"GEOSITE,cn,DIRECT",
		"GEOIP,CN,DIRECT,no-resolve",
		"MATCH,Claude Guard",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
}

func TestMergeProfileBaseSkipsCnRulesWhenProfileAlreadyRoutesCnDirect(t *testing.T) {
	profile := `proxies:
  - {name: user-node, type: socks5, server: 127.0.0.1, port: 1080}
rules:
  - GEOSITE,cn,DIRECT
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
			guardOverlayCnRulesKey:       []string{"GEOSITE,cn,DIRECT", "GEOIP,CN,DIRECT,no-resolve"},
			guardOverlayFallbackRulesKey: []string{"MATCH,Claude Guard"},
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
		"GEOSITE,cn,DIRECT",
		"MATCH,Claude Guard",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
}

func TestMergeProfileBaseInjectsGuardIntoEligibleSelectGroupsSafely(t *testing.T) {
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
  - name: DialerGroup
    type: select
    proxies:
      - Auto
      - node-a
  - name: Auto
    type: url-test
    proxies: *shared_nodes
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
  - name: FilteredRegion
    type: select
    filter: JP
    proxies:
      - node-a
  - name: IncludeAllSelect
    type: select
    include-all-proxies: true
    proxies:
      - Auto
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
					"dialer-proxy": "DialerGroup",
				},
			},
			guardOverlayGroupMemberKey:   "Claude Guard",
			guardOverlayCnRulesKey:       []string{"GEOSITE,cn,DIRECT"},
			guardOverlayFallbackRulesKey: []string{"MATCH,Claude Guard"},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	if mappingValue(doc.Content[0], guardOverlayGroupMemberKey) != nil {
		t.Errorf("temporary key %s remained in merged YAML", guardOverlayGroupMemberKey)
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
	byName := map[string][]string{}
	for _, group := range decoded.ProxyGroups {
		byName[group.Name] = group.Proxies
	}

	if !slices.Equal(byName["MainSelect"], []string{"Auto", "Claude Guard", "node-a"}) {
		t.Errorf("MainSelect = %v, want Claude Guard inserted at index 1", byName["MainSelect"])
	}
	if !slices.Equal(byName["AI"], []string{"MainSelect", "Claude Guard", "node-a"}) {
		t.Errorf("AI = %v, want Claude Guard inserted at index 1", byName["AI"])
	}
	if !slices.Equal(byName["Auto"], []string{"Auto", "node-a"}) {
		t.Errorf("Auto = %v, shared YAML anchor must not be mutated for url-test group", byName["Auto"])
	}
	if !slices.Equal(byName["DialerGroup"], []string{"Auto", "node-a"}) {
		t.Errorf("DialerGroup = %v, must skip dialer-proxy group to prevent loop", byName["DialerGroup"])
	}
	if !slices.Equal(byName["AdBlock"], []string{"REJECT", "DIRECT"}) {
		t.Errorf("AdBlock = %v, must skip REJECT-first group", byName["AdBlock"])
	}
	if !slices.Equal(byName["DirectGroup"], []string{"DIRECT", "MainSelect"}) {
		t.Errorf("DirectGroup = %v, must skip DIRECT-first group", byName["DirectGroup"])
	}
	if !slices.Equal(byName["FilteredRegion"], []string{"node-a"}) {
		t.Errorf("FilteredRegion = %v, must skip filtered group", byName["FilteredRegion"])
	}
	if !slices.Equal(byName["IncludeAllSelect"], []string{"Auto"}) {
		t.Errorf("IncludeAllSelect = %v, must skip include-all-proxies group", byName["IncludeAllSelect"])
	}
}

func TestMergeProfileBaseAppendsGoogleAndAppleServiceGroups(t *testing.T) {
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
  - name: Media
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
		[]string{
			"DOMAIN-SUFFIX,claude.ai,Claude Guard",
			"GEOSITE,youtube,🌐 谷歌服务",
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
				{"name": "🌐 谷歌服务", "direct-first": false},
				{"name": "🍎 苹果服务", "direct-first": true},
			},
		},
	)

	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("mergeProfileBase = %v", err)
	}
	if mappingValue(doc.Content[0], guardOverlayServiceGroupsKey) != nil {
		t.Errorf("temporary key %s remained in merged YAML", guardOverlayServiceGroupsKey)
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

	google, ok := byName["🌐 谷歌服务"]
	if !ok {
		t.Fatalf("missing 🌐 谷歌服务 group")
	}
	wantGoogle := []string{"MainSelect", "Claude Guard", "Auto", "US-Auto", "DIRECT", "US-01", "JP-01"}
	if google.typ != "select" || !slices.Equal(google.proxies, wantGoogle) || !slices.Equal(google.use, []string{"AirportPool"}) {
		t.Errorf("google = %+v, want proxies=%v use=[AirportPool]", google, wantGoogle)
	}

	apple, ok := byName["🍎 苹果服务"]
	if !ok {
		t.Fatalf("missing 🍎 苹果服务 group")
	}
	wantApple := []string{"DIRECT", "Claude Guard", "MainSelect", "Auto", "US-Auto", "US-01", "JP-01"}
	if apple.typ != "select" || !slices.Equal(apple.proxies, wantApple) || !slices.Equal(apple.use, []string{"AirportPool"}) {
		t.Errorf("apple = %+v, want proxies=%v use=[AirportPool]", apple, wantApple)
	}
}

func TestMergeProfileBaseAppendsNoResolveToIpRules(t *testing.T) {
	profile := `proxies:
  - {name: node-a, type: socks5, server: 127.0.0.1, port: 1080}
rules:
  - IP-CIDR,1.2.3.0/24,node-a
  - IP-CIDR6,2001:db8::/32,node-a
  - GEOIP,CN,DIRECT
  - IP-ASN,13335,node-a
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
		"GEOIP,CN,DIRECT,no-resolve",
		"IP-ASN,13335,node-a,no-resolve",
		"IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
		"GEOIP,CN,DIRECT,src",
		"DOMAIN-SUFFIX,example.com,node-a",
		"MATCH,node-a",
	}
	if !slices.Equal(decoded.Rules, wantRules) {
		t.Errorf("rules = %v, want %v", decoded.Rules, wantRules)
	}
}
