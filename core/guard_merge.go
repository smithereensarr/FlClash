package core

import (
	"fmt"
	"strings"

	"go.yaml.in/yaml/v3"
)

const (
	guardOverlayProxiesKey       = "x-claude-guard-proxies"
	guardOverlayGroupMemberKey   = "x-claude-guard-group-member"
	guardOverlayServiceGroupsKey = "x-claude-guard-service-groups"
	guardOverlayCnRulesKey       = "x-claude-guard-cn-rules"
	guardOverlayFallbackRulesKey = "x-claude-guard-fallback-rules"
	guardRelayProxyName          = "Claude Guard Relay"
)

func applyGuardOverlay(root, profile *yaml.Node) error {
	guardProxies := popMappingValue(root, guardOverlayProxiesKey)
	groupMember := popMappingValue(root, guardOverlayGroupMemberKey)
	serviceGroups := popMappingValue(root, guardOverlayServiceGroupsKey)
	cnRules := popMappingValue(root, guardOverlayCnRulesKey)
	fallbackRules := popMappingValue(root, guardOverlayFallbackRulesKey)

	if err := mergeGuardProxies(root, guardProxies); err != nil {
		return err
	}
	if err := injectGuardIntoProxyGroups(root, groupMember, guardProxies); err != nil {
		return err
	}
	if err := appendGuardServiceGroups(root, serviceGroups, groupMember); err != nil {
		return err
	}
	if err := normalizeIpRulesNoResolve(root); err != nil {
		return err
	}

	profileRules := resolveAlias(mappingValue(profile, "rules"))
	if sequenceHasMatchRule(profileRules) {
		return nil
	}

	tail := make([]*yaml.Node, 0, 8)
	if !sequenceHasCnDirectRule(profileRules) {
		if items, err := sequenceItems(cnRules); err != nil {
			return err
		} else {
			tail = append(tail, items...)
		}
	}
	if items, err := sequenceItems(fallbackRules); err != nil {
		return err
	} else {
		tail = append(tail, items...)
	}
	if len(tail) == 0 {
		return nil
	}

	merged, err := appendRuleNodes(mappingValue(root, "rules"), tail)
	if err != nil {
		return err
	}
	setMappingValue(root, "rules", merged)
	return nil
}

func popMappingValue(mapping *yaml.Node, key string) *yaml.Node {
	for i := 0; i+1 < len(mapping.Content); i += 2 {
		if name := mapping.Content[i]; name.Kind == yaml.ScalarNode && name.Value == key {
			value := mapping.Content[i+1]
			mapping.Content = append(mapping.Content[:i], mapping.Content[i+2:]...)
			return value
		}
	}
	return nil
}

func sequenceItems(node *yaml.Node) ([]*yaml.Node, error) {
	node = resolveAlias(node)
	if node == nil || isNull(node) {
		return nil, nil
	}
	if node.Kind != yaml.SequenceNode {
		return nil, fmt.Errorf("line %d: guard section must be a list", node.Line)
	}
	return node.Content, nil
}

func mergeGuardProxies(root, guardProxies *yaml.Node) error {
	injected, err := sequenceItems(guardProxies)
	if err != nil || len(injected) == 0 {
		return err
	}
	injectedNames := map[string]struct{}{}
	for _, item := range injected {
		if name := proxyNodeName(item); name != "" {
			injectedNames[name] = struct{}{}
		}
	}

	existing, err := sequenceItems(mappingValue(root, "proxies"))
	if err != nil {
		return err
	}
	content := make([]*yaml.Node, 0, len(injected)+len(existing))
	content = append(content, injected...)
	for _, item := range existing {
		if _, replaced := injectedNames[proxyNodeName(item)]; !replaced {
			content = append(content, item)
		}
	}
	setMappingValue(root, "proxies", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: content,
	})
	return nil
}

func proxyNodeName(node *yaml.Node) string {
	node = resolveAlias(node)
	if node == nil || node.Kind != yaml.MappingNode {
		return ""
	}
	nameNode := resolveAlias(mappingValue(node, "name"))
	if nameNode == nil || nameNode.Kind != yaml.ScalarNode {
		return ""
	}
	return nameNode.Value
}

func injectGuardIntoProxyGroups(root, groupMember, guardProxies *yaml.Node) error {
	memberNode := resolveAlias(groupMember)
	if memberNode == nil || memberNode.Kind != yaml.ScalarNode {
		return nil
	}
	memberName := strings.TrimSpace(memberNode.Value)
	if memberName == "" {
		return nil
	}
	groupsNode := resolveAlias(mappingValue(root, "proxy-groups"))
	if groupsNode == nil || isNull(groupsNode) {
		return nil
	}
	if groupsNode.Kind != yaml.SequenceNode {
		return fmt.Errorf("line %d: proxy-groups must be a list", groupsNode.Line)
	}
	dialerProxy := guardDialerProxyName(guardProxies, memberName)

	updatedGroups := make([]*yaml.Node, len(groupsNode.Content))
	for i, rawGroup := range groupsNode.Content {
		resolved := resolveAlias(rawGroup)
		if resolved == nil || resolved.Kind != yaml.MappingNode {
			updatedGroups[i] = rawGroup
			continue
		}
		if !shouldInjectGuardIntoGroup(resolved, memberName, dialerProxy) {
			updatedGroups[i] = rawGroup
			continue
		}
		targetGroup := resolved
		if rawGroup.Kind == yaml.AliasNode || resolved.Anchor != "" {
			targetGroup = cloneMappingShallow(resolved)
		}
		setMappingValue(targetGroup, "proxies", insertGuardMember(groupFieldValue(resolved, "proxies"), memberName))
		updatedGroups[i] = targetGroup
	}
	setMappingValue(root, "proxy-groups", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: updatedGroups,
	})
	return nil
}

func guardDialerProxyName(guardProxies *yaml.Node, memberName string) string {
	items, err := sequenceItems(guardProxies)
	if err != nil {
		return ""
	}
	for _, item := range items {
		if proxyNodeName(item) != memberName {
			continue
		}
		resolved := resolveAlias(item)
		if resolved == nil || resolved.Kind != yaml.MappingNode {
			return ""
		}
		return strings.TrimSpace(scalarFieldValue(resolved, "dialer-proxy"))
	}
	return ""
}

func shouldInjectGuardIntoGroup(group *yaml.Node, memberName, dialerProxy string) bool {
	if !strings.EqualFold(strings.TrimSpace(groupScalarField(group, "type")), "select") {
		return false
	}
	if isTruthyScalar(groupFieldValue(group, "hidden")) {
		return false
	}
	if strings.TrimSpace(groupScalarField(group, "filter")) != "" {
		return false
	}
	if isTruthyScalar(groupFieldValue(group, "include-all")) ||
		isTruthyScalar(groupFieldValue(group, "include-all-proxies")) {
		return false
	}
	name := strings.TrimSpace(groupScalarField(group, "name"))
	if name == memberName || (dialerProxy != "" && name == dialerProxy) {
		return false
	}

	hasUse := sequenceHasItems(groupFieldValue(group, "use")) ||
		isTruthyScalar(groupFieldValue(group, "include-all-providers"))
	proxies := sequenceScalarStrings(groupFieldValue(group, "proxies"))
	if len(proxies) == 0 {
		return hasUse
	}
	if containsExactString(proxies, memberName) {
		return false
	}
	switch strings.ToUpper(strings.TrimSpace(proxies[0])) {
	case "DIRECT", "REJECT", "REJECT-DROP", "PASS":
		return false
	}
	if !hasUse && allBuiltinNonProxyTargets(proxies) {
		return false
	}
	return true
}

func insertGuardMember(existingProxies *yaml.Node, memberName string) *yaml.Node {
	memberScalar := &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: memberName}
	seq := resolveAlias(existingProxies)
	if seq == nil || seq.Kind != yaml.SequenceNode || len(seq.Content) == 0 {
		return &yaml.Node{
			Kind:    yaml.SequenceNode,
			Tag:     "!!seq",
			Content: []*yaml.Node{memberScalar},
		}
	}
	content := make([]*yaml.Node, 0, len(seq.Content)+1)
	content = append(content, seq.Content[0], memberScalar)
	content = append(content, seq.Content[1:]...)
	return &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: content,
	}
}

func cloneMappingShallow(src *yaml.Node) *yaml.Node {
	cloned := *src
	cloned.Anchor = ""
	cloned.Content = append([]*yaml.Node(nil), src.Content...)
	return &cloned
}

func groupFieldValue(mapping *yaml.Node, key string) *yaml.Node {
	if value := mappingValue(mapping, key); value != nil {
		return resolveAlias(value)
	}
	merge := resolveAlias(mappingValue(mapping, "<<"))
	if merge == nil {
		return nil
	}
	if merge.Kind == yaml.MappingNode {
		return groupFieldValue(merge, key)
	}
	if merge.Kind == yaml.SequenceNode {
		for _, item := range merge.Content {
			item = resolveAlias(item)
			if item != nil && item.Kind == yaml.MappingNode {
				if value := groupFieldValue(item, key); value != nil {
					return value
				}
			}
		}
	}
	return nil
}

func groupScalarField(mapping *yaml.Node, key string) string {
	node := groupFieldValue(mapping, key)
	if node == nil || node.Kind != yaml.ScalarNode {
		return ""
	}
	return node.Value
}

func scalarFieldValue(mapping *yaml.Node, key string) string {
	node := resolveAlias(mappingValue(mapping, key))
	if node == nil || node.Kind != yaml.ScalarNode {
		return ""
	}
	return node.Value
}

func isTruthyScalar(node *yaml.Node) bool {
	node = resolveAlias(node)
	return node != nil && node.Kind == yaml.ScalarNode && strings.EqualFold(strings.TrimSpace(node.Value), "true")
}

func sequenceHasItems(node *yaml.Node) bool {
	node = resolveAlias(node)
	return node != nil && node.Kind == yaml.SequenceNode && len(node.Content) > 0
}

func sequenceScalarStrings(node *yaml.Node) []string {
	node = resolveAlias(node)
	if node == nil || node.Kind != yaml.SequenceNode {
		return nil
	}
	out := make([]string, 0, len(node.Content))
	for _, item := range node.Content {
		item = resolveAlias(item)
		if item != nil && item.Kind == yaml.ScalarNode {
			out = append(out, item.Value)
		}
	}
	return out
}

func containsExactString(values []string, target string) bool {
	for _, value := range values {
		if value == target {
			return true
		}
	}
	return false
}

func allBuiltinNonProxyTargets(values []string) bool {
	for _, value := range values {
		switch strings.ToUpper(strings.TrimSpace(value)) {
		case "DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE":
		default:
			return false
		}
	}
	return true
}

type guardServiceGroupSpec struct {
	name        string
	directFirst bool
}

func appendGuardServiceGroups(root, specsNode, groupMember *yaml.Node) error {
	specItems, err := sequenceItems(specsNode)
	if err != nil || len(specItems) == 0 {
		return err
	}
	specs := make([]guardServiceGroupSpec, 0, len(specItems))
	serviceNames := map[string]struct{}{}
	for _, raw := range specItems {
		item := resolveAlias(raw)
		if item == nil || item.Kind != yaml.MappingNode {
			continue
		}
		name := strings.TrimSpace(scalarFieldValue(item, "name"))
		if name == "" {
			continue
		}
		specs = append(specs, guardServiceGroupSpec{
			name:        name,
			directFirst: isTruthyScalar(mappingValue(item, "direct-first")),
		})
		serviceNames[name] = struct{}{}
	}
	if len(specs) == 0 {
		return nil
	}

	var memberName string
	if resolved := resolveAlias(groupMember); resolved != nil && resolved.Kind == yaml.ScalarNode {
		memberName = strings.TrimSpace(resolved.Value)
	}

	existingGroupNodes, err := sequenceItems(mappingValue(root, "proxy-groups"))
	if err != nil {
		return err
	}
	existingNames := map[string]struct{}{}
	var primarySelect string
	otherGroups := make([]string, 0, len(existingGroupNodes))

	for _, rawGroup := range existingGroupNodes {
		group := resolveAlias(rawGroup)
		if group == nil || group.Kind != yaml.MappingNode {
			continue
		}
		name := strings.TrimSpace(groupScalarField(group, "name"))
		if name == "" {
			continue
		}
		existingNames[name] = struct{}{}
		if _, isService := serviceNames[name]; isService || isTruthyScalar(groupFieldValue(group, "hidden")) {
			continue
		}
		kind := strings.ToLower(strings.TrimSpace(groupScalarField(group, "type")))
		filter := strings.TrimSpace(groupScalarField(group, "filter"))
		switch kind {
		case "select":
			if filter != "" {
				otherGroups = append(otherGroups, name)
			} else if primarySelect == "" && isPrimarySelectCandidate(group) {
				primarySelect = name
			}
		case "url-test", "fallback", "load-balance", "smart":
			otherGroups = append(otherGroups, name)
		}
	}

	groupCandidates := make([]string, 0, len(otherGroups)+1)
	if primarySelect != "" {
		groupCandidates = append(groupCandidates, primarySelect)
	}
	for _, name := range otherGroups {
		if name != primarySelect {
			groupCandidates = append(groupCandidates, name)
		}
	}

	proxyNodes, err := sequenceItems(mappingValue(root, "proxies"))
	if err != nil {
		return err
	}
	proxyCandidates := make([]string, 0, len(proxyNodes))
	seenProxy := map[string]struct{}{}
	for _, rawProxy := range proxyNodes {
		name := strings.TrimSpace(proxyNodeName(rawProxy))
		if name == "" || name == memberName || name == guardRelayProxyName {
			continue
		}
		if _, dup := seenProxy[name]; dup {
			continue
		}
		seenProxy[name] = struct{}{}
		proxyCandidates = append(proxyCandidates, name)
	}

	providerNames := mappingKeys(resolveAlias(mappingValue(root, "proxy-providers")))

	resultGroups := make([]*yaml.Node, 0, len(existingGroupNodes)+len(specs))
	resultGroups = append(resultGroups, existingGroupNodes...)

	for _, spec := range specs {
		if _, exists := existingNames[spec.name]; exists {
			continue
		}
		proxies := buildServiceGroupProxies(spec, memberName, groupCandidates, proxyCandidates, len(providerNames) > 0)
		resultGroups = append(resultGroups, buildSelectGroupNode(spec.name, proxies, providerNames))
	}

	setMappingValue(root, "proxy-groups", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: resultGroups,
	})
	return nil
}

func isPrimarySelectCandidate(group *yaml.Node) bool {
	hasUse := sequenceHasItems(groupFieldValue(group, "use")) ||
		isTruthyScalar(groupFieldValue(group, "include-all")) ||
		isTruthyScalar(groupFieldValue(group, "include-all-proxies")) ||
		isTruthyScalar(groupFieldValue(group, "include-all-providers"))
	proxies := sequenceScalarStrings(groupFieldValue(group, "proxies"))
	if len(proxies) == 0 {
		return hasUse
	}
	switch strings.ToUpper(strings.TrimSpace(proxies[0])) {
	case "DIRECT", "REJECT", "REJECT-DROP", "PASS":
		return false
	}
	return hasUse || !allBuiltinNonProxyTargets(proxies)
}

func buildServiceGroupProxies(
	spec guardServiceGroupSpec,
	memberName string,
	groupCandidates, proxyCandidates []string,
	hasProviders bool,
) []string {
	out := make([]string, 0, len(groupCandidates)+len(proxyCandidates)+2)
	seen := map[string]struct{}{}
	add := func(value string) {
		if value == "" {
			return
		}
		if _, ok := seen[value]; ok {
			return
		}
		seen[value] = struct{}{}
		out = append(out, value)
	}

	if spec.directFirst {
		add("DIRECT")
		add(memberName)
		for _, name := range groupCandidates {
			add(name)
		}
		for _, name := range proxyCandidates {
			add(name)
		}
		return out
	}

	if len(groupCandidates) > 0 {
		add(groupCandidates[0])
	}
	add(memberName)
	for _, name := range groupCandidates[1:] {
		add(name)
	}
	add("DIRECT")
	for _, name := range proxyCandidates {
		add(name)
	}
	if len(out) == 0 && !hasProviders {
		add("DIRECT")
	}
	return out
}

func buildSelectGroupNode(name string, proxies, providers []string) *yaml.Node {
	content := []*yaml.Node{
		{Kind: yaml.ScalarNode, Tag: "!!str", Value: "name"},
		{Kind: yaml.ScalarNode, Tag: "!!str", Value: name},
		{Kind: yaml.ScalarNode, Tag: "!!str", Value: "type"},
		{Kind: yaml.ScalarNode, Tag: "!!str", Value: "select"},
	}
	if len(proxies) > 0 {
		content = append(content,
			&yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: "proxies"},
			stringSequenceNode(proxies),
		)
	}
	if len(providers) > 0 {
		content = append(content,
			&yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: "use"},
			stringSequenceNode(providers),
		)
	}
	return &yaml.Node{Kind: yaml.MappingNode, Tag: "!!map", Content: content}
}

func stringSequenceNode(values []string) *yaml.Node {
	content := make([]*yaml.Node, 0, len(values))
	for _, value := range values {
		content = append(content, &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: value})
	}
	return &yaml.Node{Kind: yaml.SequenceNode, Tag: "!!seq", Content: content}
}

func mappingKeys(mapping *yaml.Node) []string {
	if mapping == nil || mapping.Kind != yaml.MappingNode {
		return nil
	}
	keys := make([]string, 0, len(mapping.Content)/2)
	for i := 0; i+1 < len(mapping.Content); i += 2 {
		if k := mapping.Content[i]; k != nil && k.Kind == yaml.ScalarNode {
			if name := strings.TrimSpace(k.Value); name != "" {
				keys = append(keys, name)
			}
		}
	}
	return keys
}

func normalizeIpRulesNoResolve(root *yaml.Node) error {
	rulesNode := resolveAlias(mappingValue(root, "rules"))
	if rulesNode == nil || isNull(rulesNode) {
		return nil
	}
	if rulesNode.Kind != yaml.SequenceNode {
		return fmt.Errorf("line %d: rules must be a list", rulesNode.Line)
	}
	changed := false
	content := make([]*yaml.Node, len(rulesNode.Content))
	for i, item := range rulesNode.Content {
		resolved := resolveAlias(item)
		if resolved == nil || resolved.Kind != yaml.ScalarNode {
			content[i] = item
			continue
		}
		updated := ensureNoResolveOnRule(resolved.Value)
		if updated == resolved.Value {
			content[i] = item
			continue
		}
		changed = true
		content[i] = &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: updated}
	}
	if changed {
		setMappingValue(root, "rules", &yaml.Node{
			Kind:    yaml.SequenceNode,
			Tag:     "!!seq",
			Content: content,
		})
	}
	return nil
}

func ensureNoResolveOnRule(rule string) string {
	trimmed := strings.TrimSpace(rule)
	parts := strings.Split(trimmed, ",")
	if len(parts) < 3 {
		return rule
	}
	switch strings.ToUpper(strings.TrimSpace(parts[0])) {
	case "IP-CIDR", "IP-CIDR6", "GEOIP", "IP-ASN":
	default:
		return rule
	}
	for _, extra := range parts[3:] {
		param := strings.TrimSpace(extra)
		if strings.EqualFold(param, "no-resolve") || strings.EqualFold(param, "src") {
			return rule
		}
	}
	return trimmed + ",no-resolve"
}

func appendRuleNodes(existing *yaml.Node, tail []*yaml.Node) (*yaml.Node, error) {
	existing = resolveAlias(existing)
	if existing == nil || isNull(existing) {
		return &yaml.Node{Kind: yaml.SequenceNode, Tag: "!!seq", Content: tail}, nil
	}
	if existing.Kind != yaml.SequenceNode {
		return nil, fmt.Errorf("line %d: rules must be a list", existing.Line)
	}
	content := make([]*yaml.Node, 0, len(existing.Content)+len(tail))
	content = append(content, existing.Content...)
	content = append(content, tail...)
	return &yaml.Node{Kind: yaml.SequenceNode, Tag: "!!seq", Content: content}, nil
}

func sequenceHasMatchRule(node *yaml.Node) bool {
	if node == nil || node.Kind != yaml.SequenceNode {
		return false
	}
	for _, item := range node.Content {
		item = resolveAlias(item)
		if item != nil && item.Kind == yaml.ScalarNode && isMatchRule(item.Value) {
			return true
		}
	}
	return false
}

func sequenceHasCnDirectRule(node *yaml.Node) bool {
	if node == nil || node.Kind != yaml.SequenceNode {
		return false
	}
	for _, item := range node.Content {
		item = resolveAlias(item)
		if item != nil && item.Kind == yaml.ScalarNode && isCnDirectRule(item.Value) {
			return true
		}
	}
	return false
}

func isCnDirectRule(rule string) bool {
	parts := strings.Split(rule, ",")
	if len(parts) < 3 {
		return false
	}
	kind := strings.ToUpper(strings.TrimSpace(parts[0]))
	payload := strings.ToLower(strings.TrimSpace(parts[1]))
	target := strings.ToUpper(strings.TrimSpace(parts[2]))
	if target != "DIRECT" {
		return false
	}
	switch kind {
	case "GEOSITE":
		return payload == "cn" || payload == "geolocation-cn"
	case "GEOIP":
		return payload == "cn"
	case "RULE-SET":
		return strings.Contains(payload, "cn") ||
			strings.Contains(payload, "china") ||
			strings.Contains(payload, "direct")
	default:
		return false
	}
}
