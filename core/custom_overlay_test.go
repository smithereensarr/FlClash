package core

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"go.yaml.in/yaml/v3"
)

func decodeYamlMap(t *testing.T, document *yaml.Node) map[string]any {
	t.Helper()
	var out map[string]any
	if err := document.Decode(&out); err != nil {
		t.Fatalf("decode merged yaml: %v", err)
	}
	return out
}

func yamlStringList(t *testing.T, raw any) []string {
	t.Helper()
	items, ok := raw.([]any)
	if !ok {
		t.Fatalf("expected list, got %T (%v)", raw, raw)
	}
	out := make([]string, 0, len(items))
	for _, item := range items {
		out = append(out, item.(string))
	}
	return out
}

func findGroupByName(t *testing.T, config map[string]any, name string) map[string]any {
	t.Helper()
	groups, ok := config["proxy-groups"].([]any)
	if !ok {
		t.Fatalf("proxy-groups missing or invalid: %T", config["proxy-groups"])
	}
	for _, item := range groups {
		group := item.(map[string]any)
		if group["name"] == name {
			return group
		}
	}
	t.Fatalf("proxy-group %q not found", name)
	return nil
}

func mergeFixture(t *testing.T, profileYaml, overlayYaml string) map[string]any {
	t.Helper()
	path := filepath.Join(t.TempDir(), "profile.yaml")
	if err := os.WriteFile(path, []byte(profileYaml), 0o600); err != nil {
		t.Fatalf("write profile: %v", err)
	}
	doc, err := mergeProfileBase(&SetupBase{Path: path, Overlay: overlayYaml})
	if err != nil {
		t.Fatalf("mergeProfileBase failed: %v", err)
	}
	return decodeYamlMap(t, doc)
}

func TestMergeProfileBaseInjectsMultipleCustomNodesAndServiceGroups(t *testing.T) {
	profile := `
proxies:
  - name: HK-01
    type: socks5
    server: 1.1.1.1
    port: 1080
  - name: US-Home
    type: socks5
    server: 9.9.9.9
    port: 1080
proxy-groups:
  - name: Proxy
    type: select
    proxies:
      - Auto
      - HK-01
  - name: Auto
    type: url-test
    url: https://www.gstatic.com/generate_204
    interval: 300
    proxies:
      - HK-01
  - name: RegionHK
    type: select
    filter: HK
    proxies:
      - HK-01
  - name: DirectFirst
    type: select
    proxies:
      - DIRECT
      - Proxy
  - name: AdBlock
    type: select
    proxies:
      - REJECT
      - DIRECT
  - name: HiddenGroup
    type: select
    hidden: true
    proxies:
      - HK-01
rules:
  - DOMAIN-SUFFIX,example.com,Proxy
  - IP-CIDR,1.2.3.4/32,Proxy
  - IP-CIDR6,2001:db8::/32,Proxy,resolve
  - GEOIP,JP,Proxy
  - IP-ASN,13335,Proxy,src
  - RULE-SET,custom_ip,DIRECT
  - RULE-SET,custom_domain,Proxy
  - GEOIP,CN,DirectFirst
  - MATCH,Proxy
rule-providers:
  custom_ip:
    type: http
    behavior: ipcidr
    url: https://example.com/ip.yaml
  custom_domain:
    type: http
    behavior: domain
    url: https://example.com/domain.yaml
`
	overlay := `
rule-providers:
  custom_ip:
    type: http
    behavior: ipcidr
    url: https://example.com/ip.yaml
  custom_domain:
    type: http
    behavior: domain
    url: https://example.com/domain.yaml
rules:
  - DST-PORT,853,REJECT-DROP
x-custom-overlay-proxies:
  - name: US-Home
    type: vless
    server: us.example.com
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    reality-opts:
      public-key: pub
      short-id: 01234567
  - name: JP-Static
    type: socks5
    server: jp.example.com
    port: 1080
    udp: true
  - name: Relay-Only
    type: socks5
    server: relay.example.com
    port: 1080
    udp: true
x-custom-overlay-injected-members:
  - US-Home
  - JP-Static
x-custom-overlay-all-custom-names:
  - US-Home
  - JP-Static
  - Relay-Only
x-custom-overlay-service-groups:
  - name: "🌐 谷歌服务"
    mode: proxy-first
  - name: "🍎 苹果服务"
    mode: direct-first
  - name: "🐟 兜底分流"
    mode: fallback-first
x-custom-overlay-cn-rules:
  - GEOSITE,private,DIRECT
  - GEOIP,LAN,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT,no-resolve
x-custom-overlay-fallback-rules:
  - "MATCH,🐟 兜底分流"
`
	merged := mergeFixture(t, profile, overlay)

	for _, key := range []string{
		overlayProxiesKey,
		overlayInjectedMembersKey,
		overlayAllCustomNamesKey,
		overlayServiceGroupsKey,
		overlayCnRulesKey,
		overlayFallbackRulesKey,
	} {
		if _, exists := merged[key]; exists {
			t.Errorf("temporary key %q leaked into merged config", key)
		}
	}

	proxies := merged["proxies"].([]any)
	proxyNames := make([]string, 0, len(proxies))
	for _, item := range proxies {
		m := item.(map[string]any)
		proxyNames = append(proxyNames, m["name"].(string))
		if m["name"] == "US-Home" {
			if m["type"] != "vless" {
				t.Errorf("US-Home should replace subscription proxy, got type=%v", m["type"])
			}
			reality := m["reality-opts"].(map[string]any)
			if got, ok := reality["short-id"].(string); !ok || got != "01234567" {
				t.Errorf("short-id = %T(%v), want string 01234567", reality["short-id"], reality["short-id"])
			}
		}
	}
	wantProxies := []string{"HK-01", "US-Home", "JP-Static", "Relay-Only"}
	if !slices.Equal(proxyNames, wantProxies) {
		t.Errorf("proxies = %v, want %v", proxyNames, wantProxies)
	}

	proxyGroup := findGroupByName(t, merged, "Proxy")
	if got := yamlStringList(t, proxyGroup["proxies"]); !slices.Equal(got, []string{"Auto", "US-Home", "JP-Static", "HK-01"}) {
		t.Errorf("Proxy members = %v, want custom nodes at index 1", got)
	}
	for _, skipped := range []string{"Auto", "RegionHK", "DirectFirst", "AdBlock", "HiddenGroup"} {
		group := findGroupByName(t, merged, skipped)
		members := yamlStringList(t, group["proxies"])
		if slices.Contains(members, "US-Home") || slices.Contains(members, "JP-Static") || slices.Contains(members, "Relay-Only") {
			t.Errorf("group %q unexpectedly received custom nodes: %v", skipped, members)
		}
	}

	googleGroup := findGroupByName(t, merged, "🌐 谷歌服务")
	if got := yamlStringList(t, googleGroup["proxies"]); !slices.Equal(got, []string{"Proxy", "US-Home", "JP-Static", "Auto", "RegionHK", "DIRECT", "HK-01"}) {
		t.Errorf("Google group members = %v", got)
	}
	appleGroup := findGroupByName(t, merged, "🍎 苹果服务")
	if got := yamlStringList(t, appleGroup["proxies"]); !slices.Equal(got, []string{"DIRECT", "US-Home", "JP-Static", "Proxy", "Auto", "RegionHK", "HK-01"}) {
		t.Errorf("Apple group members = %v", got)
	}
	fallbackGroup := findGroupByName(t, merged, "🐟 兜底分流")
	if got := yamlStringList(t, fallbackGroup["proxies"]); !slices.Equal(got, []string{"Proxy", "US-Home", "JP-Static", "Auto", "RegionHK", "DIRECT", "HK-01"}) {
		t.Errorf("Fallback group members = %v", got)
	}

	rules := yamlStringList(t, merged["rules"])
	wantContains := []string{
		"DST-PORT,853,REJECT-DROP",
		"IP-CIDR,1.2.3.4/32,Proxy,no-resolve",
		"IP-CIDR6,2001:db8::/32,Proxy,no-resolve",
		"GEOIP,JP,Proxy,no-resolve",
		"IP-ASN,13335,Proxy,src",
		"RULE-SET,custom_ip,DIRECT,no-resolve",
		"RULE-SET,custom_domain,Proxy",
		"GEOSITE,private,DIRECT",
		"GEOIP,LAN,DIRECT,no-resolve",
		"GEOSITE,cn,DirectFirst",
		"GEOIP,CN,DirectFirst,no-resolve",
	}
	for _, rule := range wantContains {
		if !slices.Contains(rules, rule) {
			t.Errorf("missing expected rule %q in %v", rule, rules)
		}
	}
	if rules[len(rules)-1] != "MATCH,🐟 兜底分流" {
		t.Errorf("final rule = %q, want MATCH,🐟 兜底分流", rules[len(rules)-1])
	}
	if slices.Contains(rules, "MATCH,Proxy") {
		t.Errorf("original MATCH,Proxy should be replaced by fallback group")
	}
	geoSiteCnIdx := slices.Index(rules, "GEOSITE,cn,DirectFirst")
	geoIpCnIdx := slices.Index(rules, "GEOIP,CN,DirectFirst,no-resolve")
	if geoSiteCnIdx < 0 || geoIpCnIdx < 0 || geoSiteCnIdx > geoIpCnIdx {
		t.Errorf("GEOSITE,cn (%d) should precede GEOIP,CN (%d)", geoSiteCnIdx, geoIpCnIdx)
	}
}

func TestMergeProfileBaseIsolatesIncludeAllDialerCyclesAndYamlAnchors(t *testing.T) {
	profile := `
base-select: &base_select
  type: select
  proxies:
    - HK-01

proxies:
  - name: HK-01
    type: socks5
    server: 1.1.1.1
    port: 1080
proxy-groups:
  - name: RelayGroup
    type: select
    proxies:
      - RelaySub
  - name: RelaySub
    type: select
    proxies:
      - HK-01
  - name: AllSelect
    type: select
    include-all-proxies: true
  - name: AllAuto
    type: url-test
    include-all: true
    exclude-filter: "expired"
  - <<: *base_select
    name: AnchorOne
  - <<: *base_select
    name: AnchorTwo
rules:
  - DOMAIN,foo.example,RelayGroup
`
	overlay := `
x-custom-overlay-proxies:
  - name: "[US] Home (1)+"
    type: socks5
    server: us.example.com
    port: 1080
    dialer-proxy: RelayGroup
  - name: "Relay-Hidden"
    type: socks5
    server: jp.example.com
    port: 1080
x-custom-overlay-injected-members:
  - "[US] Home (1)+"
x-custom-overlay-all-custom-names:
  - "[US] Home (1)+"
  - "Relay-Hidden"
x-custom-overlay-service-groups:
  - name: "🐟 兜底分流"
    mode: fallback-first
x-custom-overlay-cn-rules:
  - GEOSITE,private,DIRECT
  - GEOIP,LAN,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT,no-resolve
x-custom-overlay-fallback-rules:
  - "MATCH,🐟 兜底分流"
`
	merged := mergeFixture(t, profile, overlay)

	relayGroup := findGroupByName(t, merged, "RelayGroup")
	if members := yamlStringList(t, relayGroup["proxies"]); slices.Contains(members, "[US] Home (1)+") {
		t.Errorf("RelayGroup must block node whose dialer-proxy targets it: %v", members)
	}
	relaySub := findGroupByName(t, merged, "RelaySub")
	if members := yamlStringList(t, relaySub["proxies"]); slices.Contains(members, "[US] Home (1)+") {
		t.Errorf("RelaySub must block node via multi-hop dialer-proxy cycle check: %v", members)
	}

	allSelect := findGroupByName(t, merged, "AllSelect")
	allSelectExclude, _ := allSelect["exclude-filter"].(string)
	if !strings.Contains(allSelectExclude, `^Relay-Hidden$`) {
		t.Errorf("AllSelect exclude-filter = %q, want Relay-Hidden excluded", allSelectExclude)
	}
	if strings.Contains(allSelectExclude, `Home`) {
		t.Errorf("AllSelect exclude-filter = %q, should not exclude eligible custom node", allSelectExclude)
	}

	allAuto := findGroupByName(t, merged, "AllAuto")
	allAutoExclude, _ := allAuto["exclude-filter"].(string)
	if !strings.HasPrefix(allAutoExclude, "expired`") || !strings.Contains(allAutoExclude, `\[US\] Home \(1\)\+`) {
		t.Errorf("AllAuto exclude-filter = %q, want regex-escaped custom nodes appended after backtick", allAutoExclude)
	}

	anchorOne := findGroupByName(t, merged, "AnchorOne")
	anchorTwo := findGroupByName(t, merged, "AnchorTwo")
	if got := yamlStringList(t, anchorOne["proxies"]); !slices.Equal(got, []string{"HK-01", "[US] Home (1)+"}) {
		t.Errorf("AnchorOne proxies = %v", got)
	}
	if got := yamlStringList(t, anchorTwo["proxies"]); !slices.Equal(got, []string{"HK-01", "[US] Home (1)+"}) {
		t.Errorf("AnchorTwo proxies = %v", got)
	}

	rules := yamlStringList(t, merged["rules"])
	if !slices.Contains(rules, "GEOSITE,cn,DIRECT") || !slices.Contains(rules, "GEOIP,CN,DIRECT,no-resolve") {
		t.Errorf("missing fallback CN direct rules in %v", rules)
	}
}
