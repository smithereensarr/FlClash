package core

import (
	"fmt"
	"strings"

	RC "github.com/metacubex/mihomo/rules/common"
	"go.yaml.in/yaml/v3"
)

const (
	guardOverlayProxiesKey       = "x-claude-guard-proxies"
	guardOverlayGroupMemberKey   = "x-claude-guard-group-member"
	guardOverlayServiceGroupsKey = "x-claude-guard-service-groups"
	guardOverlayCnRulesKey       = "x-claude-guard-cn-rules"
	guardOverlayFallbackRulesKey = "x-claude-guard-fallback-rules"
	guardRelayProxyName          = "Claude Guard Relay"
	guardExcludeBothPattern      = `^(?:Claude Guard|Claude Guard Relay)$`
	guardExcludeRelayPattern     = `^Claude Guard Relay$`
	maxGroupResolutionDepth      = 8
)

const (
	serviceGroupModeProxyFirst  = "proxy-first"
	serviceGroupModeDirectFirst = "direct-first"
	serviceGroupModeGuardFirst  = "guard-first"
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

	memberName := resolvedScalarTrimmed(groupMember)
	dialerProxy := guardDialerProxyName(guardProxies, memberName)
	groupsNode := mappingValue(root, "proxy-groups")
	dialerBlocked := dialerBlockedGroupNames(groupsNode, dialerProxy)
	directGroups := directFirstSelectGroupNames(groupsNode)

	profileRules := resolveAlias(mappingValue(profile, "rules"))
	originalMatchTarget := firstMatchTarget(profileRules)

	if err := injectGuardIntoProxyGroups(root, memberName, guardProxies, dialerBlocked); err != nil {
		return err
	}
	if err := appendGuardServiceGroups(root, serviceGroups, memberName, originalMatchTarget, dialerBlocked); err != nil {
		return err
	}

	ipCidrRuleSets := ipCidrRuleProviderNames(mappingValue(root, "rule-providers"))
	if err := normalizeIpRulesNoResolve(root, ipCidrRuleSets); err != nil {
		return err
	}

	cnItems, err := sequenceItems(cnRules)
	if err != nil {
		return err
	}
	fallbackItems, err := sequenceItems(fallbackRules)
	if err != nil {
		return err
	}
	return applyGuardRules(root, profileRules, cnItems, fallbackItems, directGroups)
}

func resolvedScalarTrimmed(node *yaml.Node) string {
	node = resolveAlias(node)
	if node == nil || node.Kind != yaml.ScalarNode {
		return ""
	}
	return strings.TrimSpace(node.Value)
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
	content := make([]*yaml.Node, 0, len(existing)+len(injected))
	for _, item := range existing {
		if _, replaced := injectedNames[proxyNodeName(item)]; !replaced {
			content = append(content, item)
		}
	}
	content = append(content, injected...)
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

func hasInjectedProxyNamed(guardProxies *yaml.Node, target string) bool {
	items, err := sequenceItems(guardProxies)
	if err != nil {
		return false
	}
	for _, item := range items {
		if proxyNodeName(item) == target {
			return true
		}
	}
	return false
}

func guardDialerProxyName(guardProxies *yaml.Node, memberName string) string {
	if memberName == "" {
		return ""
	}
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

func dialerBlockedGroupNames(groupsNode *yaml.Node, dialerProxy string) map[string]struct{} {
	start := strings.TrimSpace(dialerProxy)
	if start == "" {
		return nil
	}
	membersByGroup := map[string][]string{}
	groups, err := sequenceItems(groupsNode)
	if err == nil {
		for _, rawGroup := range groups {
			group := resolveAlias(rawGroup)
			if group == nil || group.Kind != yaml.MappingNode {
				continue
			}
			name := strings.TrimSpace(groupScalarField(group, "name"))
			if name == "" {
				continue
			}
			membersByGroup[name] = sequenceScalarStrings(groupFieldValue(group, "proxies"))
		}
	}
	blocked := map[string]struct{}{start: {}}
	queue := []string{start}
	for len(queue) > 0 {
		current := queue[len(queue)-1]
		queue = queue[:len(queue)-1]
		for _, rawMember := range membersByGroup[current] {
			member := strings.TrimSpace(rawMember)
			if _, isGroup := membersByGroup[member]; !isGroup {
				continue
			}
			if _, seen := blocked[member]; !seen {
				blocked[member] = struct{}{}
				queue = append(queue, member)
			}
		}
	}
	return blocked
}

func appendExcludeFilter(existing, pattern string) string {
	raw := strings.TrimSpace(existing)
	if raw == "" {
		return pattern
	}
	segments := make([]string, 0, 4)
	for _, part := range strings.Split(raw, "`") {
		if part != "" {
			segments = append(segments, part)
		}
	}
	if containsExactString(segments, pattern) {
		return strings.Join(segments, "`")
	}
	segments = append(segments, pattern)
	return strings.Join(segments, "`")
}

func injectGuardIntoProxyGroups(
	root *yaml.Node,
	memberName string,
	guardProxies *yaml.Node,
	dialerBlocked map[string]struct{},
) error {
	injectedItems, err := sequenceItems(guardProxies)
	if err != nil {
		return err
	}
	hasInjected := len(injectedItems) > 0
	if memberName == "" && !hasInjected {
		return nil
	}
	groupsNode := resolveAlias(mappingValue(root, "proxy-groups"))
	if groupsNode == nil || isNull(groupsNode) {
		return nil
	}
	if groupsNode.Kind != yaml.SequenceNode {
		return fmt.Errorf("line %d: proxy-groups must be a list", groupsNode.Line)
	}
	hasRelay := hasInjectedProxyNamed(guardProxies, guardRelayProxyName)

	updatedGroups := make([]*yaml.Node, len(groupsNode.Content))
	for i, rawGroup := range groupsNode.Content {
		resolved := resolveAlias(rawGroup)
		if resolved == nil || resolved.Kind != yaml.MappingNode {
			updatedGroups[i] = rawGroup
			continue
		}
		includeAll := isTruthyScalar(groupFieldValue(resolved, "include-all")) ||
			isTruthyScalar(groupFieldValue(resolved, "include-all-proxies"))
		eligibleSelect := isEligibleUnfilteredSelect(resolved, memberName, dialerBlocked)

		if includeAll {
			var pattern string
			if hasInjected && !eligibleSelect {
				pattern = guardExcludeBothPattern
			} else if hasRelay {
				pattern = guardExcludeRelayPattern
			}
			if pattern == "" {
				updatedGroups[i] = rawGroup
				continue
			}
			targetGroup := mutableGroupMapping(rawGroup, resolved)
			nextFilter := appendExcludeFilter(groupScalarField(resolved, "exclude-filter"), pattern)
			setMappingValue(targetGroup, "exclude-filter", &yaml.Node{
				Kind:  yaml.ScalarNode,
				Tag:   "!!str",
				Value: nextFilter,
			})
			updatedGroups[i] = targetGroup
			continue
		}

		if memberName == "" || !eligibleSelect {
			updatedGroups[i] = rawGroup
			continue
		}
		proxies := sequenceScalarStrings(groupFieldValue(resolved, "proxies"))
		if containsTrimmedString(proxies, memberName) {
			updatedGroups[i] = rawGroup
			continue
		}
		targetGroup := mutableGroupMapping(rawGroup, resolved)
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

func mutableGroupMapping(rawGroup, resolved *yaml.Node) *yaml.Node {
	if rawGroup.Kind == yaml.AliasNode || resolved.Anchor != "" {
		return cloneMappingShallow(resolved)
	}
	return resolved
}

func isEligibleUnfilteredSelect(
	group *yaml.Node,
	memberName string,
	dialerBlocked map[string]struct{},
) bool {
	if !strings.EqualFold(strings.TrimSpace(groupScalarField(group, "type")), "select") {
		return false
	}
	if isTruthyScalar(groupFieldValue(group, "hidden")) {
		return false
	}
	if strings.TrimSpace(groupScalarField(group, "filter")) != "" {
		return false
	}
	name := strings.TrimSpace(groupScalarField(group, "name"))
	if name == memberName {
		return false
	}
	if _, blocked := dialerBlocked[name]; blocked {
		return false
	}

	hasUse := sequenceHasItems(groupFieldValue(group, "use")) ||
		isTruthyScalar(groupFieldValue(group, "include-all-providers")) ||
		isTruthyScalar(groupFieldValue(group, "include-all")) ||
		isTruthyScalar(groupFieldValue(group, "include-all-proxies"))
	proxies := sequenceScalarStrings(groupFieldValue(group, "proxies"))
	if len(proxies) == 0 {
		return hasUse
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

func containsTrimmedString(values []string, target string) bool {
	for _, value := range values {
		if strings.TrimSpace(value) == target {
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
	name string
	mode string
}

func appendGuardServiceGroups(
	root, specsNode *yaml.Node,
	memberName, originalMatchTarget string,
	dialerBlocked map[string]struct{},
) error {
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
		mode := strings.ToLower(strings.TrimSpace(scalarFieldValue(item, "mode")))
		if mode == "" {
			if isTruthyScalar(mappingValue(item, "direct-first")) {
				mode = serviceGroupModeDirectFirst
			} else {
				mode = serviceGroupModeProxyFirst
			}
		}
		specs = append(specs, guardServiceGroupSpec{name: name, mode: mode})
		serviceNames[name] = struct{}{}
	}
	if len(specs) == 0 {
		return nil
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
		guardOption := memberName
		if _, blocked := dialerBlocked[spec.name]; blocked {
			guardOption = ""
		}
		validMatch := resolveValidMatchTarget(
			originalMatchTarget,
			spec.name,
			memberName,
			existingNames,
			seenProxy,
		)
		proxies := buildServiceGroupProxies(
			spec,
			guardOption,
			validMatch,
			groupCandidates,
			proxyCandidates,
			len(providerNames) > 0,
		)
		resultGroups = append(resultGroups, buildSelectGroupNode(spec.name, proxies, providerNames))
	}

	setMappingValue(root, "proxy-groups", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: resultGroups,
	})
	return nil
}

func resolveValidMatchTarget(
	originalMatchTarget, groupName, memberName string,
	existingGroups, existingProxies map[string]struct{},
) string {
	trimmed := strings.TrimSpace(originalMatchTarget)
	if trimmed == "" || trimmed == groupName || trimmed == memberName || trimmed == guardRelayProxyName {
		return ""
	}
	upper := strings.ToUpper(trimmed)
	switch upper {
	case "DIRECT", "REJECT", "REJECT-DROP", "PASS":
		return upper
	}
	if _, ok := existingGroups[trimmed]; ok {
		return trimmed
	}
	if _, ok := existingProxies[trimmed]; ok {
		return trimmed
	}
	return ""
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
	memberName, validMatchTarget string,
	groupCandidates, proxyCandidates []string,
	hasProviders bool,
) []string {
	out := make([]string, 0, len(groupCandidates)+len(proxyCandidates)+3)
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

	switch spec.mode {
	case serviceGroupModeDirectFirst:
		add("DIRECT")
		add(memberName)
		for _, name := range groupCandidates {
			add(name)
		}
		for _, name := range proxyCandidates {
			add(name)
		}
		return out
	case serviceGroupModeGuardFirst:
		hasSubscriptionOutbounds := len(groupCandidates) > 0 || len(proxyCandidates) > 0 || hasProviders
		if memberName != "" {
			add(memberName)
			add(validMatchTarget)
			for _, name := range groupCandidates {
				add(name)
			}
			add("DIRECT")
			for _, name := range proxyCandidates {
				add(name)
			}
			return out
		}
		add(validMatchTarget)
		for _, name := range groupCandidates {
			add(name)
		}
		if hasSubscriptionOutbounds {
			add("DIRECT")
		}
		for _, name := range proxyCandidates {
			add(name)
		}
		if len(out) == 0 && !hasProviders {
			add("REJECT-DROP")
		}
		return out
	default:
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

func ipCidrRuleProviderNames(providersNode *yaml.Node) map[string]struct{} {
	mapping := resolveAlias(providersNode)
	if mapping == nil || mapping.Kind != yaml.MappingNode {
		return nil
	}
	result := map[string]struct{}{}
	for i := 0; i+1 < len(mapping.Content); i += 2 {
		keyNode := mapping.Content[i]
		valNode := resolveAlias(mapping.Content[i+1])
		if keyNode == nil || keyNode.Kind != yaml.ScalarNode || valNode == nil || valNode.Kind != yaml.MappingNode {
			continue
		}
		if strings.EqualFold(strings.TrimSpace(groupScalarField(valNode, "behavior")), "ipcidr") {
			if name := strings.TrimSpace(keyNode.Value); name != "" {
				result[name] = struct{}{}
			}
		}
	}
	return result
}

func normalizeIpRulesNoResolve(root *yaml.Node, ipCidrRuleSets map[string]struct{}) error {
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
		updated := ensureNoResolveOnRule(resolved.Value, ipCidrRuleSets)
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

func ensureNoResolveOnRule(rule string, ipCidrRuleSets map[string]struct{}) string {
	tp, payload, target, params := RC.ParseRulePayload(rule, true)
	if payload == "" || target == "" {
		return rule
	}
	needsNoResolve := false
	switch tp {
	case "IP-CIDR", "IP-CIDR6", "GEOIP", "IP-ASN", "IP-SUFFIX":
		needsNoResolve = true
	case "RULE-SET":
		_, needsNoResolve = ipCidrRuleSets[payload]
	}
	if !needsNoResolve {
		return rule
	}

	cleanedParams := make([]string, 0, len(params)+1)
	seen := map[string]struct{}{}
	hadNoise := false
	hasNoResolveOrSrc := false
	for _, rawParam := range params {
		param := strings.TrimSpace(rawParam)
		lower := strings.ToLower(param)
		if lower == "" || lower == "resolve" {
			hadNoise = true
			continue
		}
		if lower == "no-resolve" || lower == "src" {
			hasNoResolveOrSrc = true
		}
		if _, dup := seen[lower]; dup {
			hadNoise = true
			continue
		}
		seen[lower] = struct{}{}
		cleanedParams = append(cleanedParams, param)
	}
	if hasNoResolveOrSrc {
		if !hadNoise {
			return rule
		}
		parts := append([]string{tp, payload, target}, cleanedParams...)
		return strings.Join(parts, ",")
	}
	parts := append([]string{tp, payload, target}, cleanedParams...)
	parts = append(parts, "no-resolve")
	return strings.Join(parts, ",")
}

func directFirstSelectGroupNames(groupsNode *yaml.Node) map[string]struct{} {
	groups, err := sequenceItems(groupsNode)
	if err != nil || len(groups) == 0 {
		return nil
	}
	firstTargetBySelect := map[string]string{}
	for _, rawGroup := range groups {
		group := resolveAlias(rawGroup)
		if group == nil || group.Kind != yaml.MappingNode {
			continue
		}
		if !strings.EqualFold(strings.TrimSpace(groupScalarField(group, "type")), "select") {
			continue
		}
		name := strings.TrimSpace(groupScalarField(group, "name"))
		if name == "" {
			continue
		}
		proxies := sequenceScalarStrings(groupFieldValue(group, "proxies"))
		if len(proxies) == 0 {
			continue
		}
		if first := strings.TrimSpace(proxies[0]); first != "" {
			firstTargetBySelect[name] = first
		}
	}
	result := map[string]struct{}{}
	for name := range firstTargetBySelect {
		current := firstTargetBySelect[name]
		visited := map[string]struct{}{name: {}}
		for depth := 0; current != "" && depth < maxGroupResolutionDepth; depth++ {
			if strings.EqualFold(current, "DIRECT") {
				result[name] = struct{}{}
				break
			}
			if _, seen := visited[current]; seen {
				break
			}
			visited[current] = struct{}{}
			current = firstTargetBySelect[current]
		}
	}
	return result
}

func isDirectLikeTarget(target string, directGroups map[string]struct{}) bool {
	trimmed := strings.TrimSpace(target)
	if strings.EqualFold(trimmed, "DIRECT") {
		return true
	}
	_, ok := directGroups[trimmed]
	return ok
}

func firstMatchTarget(rulesNode *yaml.Node) string {
	if rulesNode == nil || rulesNode.Kind != yaml.SequenceNode {
		return ""
	}
	for _, item := range rulesNode.Content {
		item = resolveAlias(item)
		if item == nil || item.Kind != yaml.ScalarNode {
			continue
		}
		tp, _, target, _ := RC.ParseRulePayload(item.Value, true)
		if tp == "MATCH" && target != "" {
			return target
		}
	}
	return ""
}

func paramsHasSrc(params []string) bool {
	for _, param := range params {
		if strings.EqualFold(strings.TrimSpace(param), "src") {
			return true
		}
	}
	return false
}

type cnTemplateFlags struct {
	private  bool
	lan      bool
	cnDomain bool
	geoIpCn  bool
}

func parseCnTemplateFlags(cnItems []*yaml.Node) cnTemplateFlags {
	var flags cnTemplateFlags
	for _, item := range cnItems {
		item = resolveAlias(item)
		if item == nil || item.Kind != yaml.ScalarNode {
			continue
		}
		tp, payload, _, _ := RC.ParseRulePayload(item.Value, true)
		lower := strings.ToLower(payload)
		switch {
		case tp == "GEOSITE" && lower == "private":
			flags.private = true
		case tp == "GEOIP" && lower == "lan":
			flags.lan = true
		case tp == "GEOSITE" && lower == "cn":
			flags.cnDomain = true
		case tp == "GEOIP" && lower == "cn":
			flags.geoIpCn = true
		}
	}
	return flags
}

func applyGuardRules(
	root, profileRules *yaml.Node,
	cnItems, fallbackItems []*yaml.Node,
	directGroups map[string]struct{},
) error {
	if len(cnItems) == 0 && len(fallbackItems) == 0 {
		return nil
	}
	mergedNode := resolveAlias(mappingValue(root, "rules"))
	var mergedContent []*yaml.Node
	if mergedNode != nil && !isNull(mergedNode) {
		if mergedNode.Kind != yaml.SequenceNode {
			return fmt.Errorf("line %d: rules must be a list", mergedNode.Line)
		}
		mergedContent = mergedNode.Content
	}

	profileLen := 0
	if profileRules != nil && profileRules.Kind == yaml.SequenceNode {
		profileLen = len(profileRules.Content)
	}
	offset := len(mergedContent) - profileLen
	if offset < 0 {
		offset = 0
	}

	pinnedPart := mergedContent[:offset]
	profilePart := mergedContent[offset:]

	keptProfile := make([]*yaml.Node, 0, len(profilePart))
	for _, item := range profilePart {
		if len(fallbackItems) > 0 {
			resolved := resolveAlias(item)
			if resolved != nil && resolved.Kind == yaml.ScalarNode {
				tp, _, _, _ := RC.ParseRulePayload(resolved.Value, true)
				if tp == "MATCH" {
					continue
				}
			}
		}
		keptProfile = append(keptProfile, item)
	}

	flags := parseCnTemplateFlags(cnItems)
	hasPrivate, hasLan, hasCnDomain := false, false, false
	geoIpCnIdx := -1
	geoIpCnTarget := ""

	for i, item := range keptProfile {
		resolved := resolveAlias(item)
		if resolved == nil || resolved.Kind != yaml.ScalarNode {
			continue
		}
		tp, payload, target, params := RC.ParseRulePayload(resolved.Value, true)
		if !isDirectLikeTarget(target, directGroups) {
			continue
		}
		lower := strings.ToLower(payload)
		switch tp {
		case "GEOSITE":
			if lower == "private" {
				hasPrivate = true
			} else if lower == "cn" {
				hasCnDomain = true
			}
		case "GEOIP":
			if paramsHasSrc(params) {
				continue
			}
			if lower == "lan" || lower == "private" {
				hasLan = true
			} else if lower == "cn" && geoIpCnIdx < 0 {
				geoIpCnIdx = i
				if strings.EqualFold(target, "DIRECT") {
					geoIpCnTarget = "DIRECT"
				} else {
					geoIpCnTarget = target
				}
			}
		case "IP-CIDR":
			if !paramsHasSrc(params) && lower == "192.168.0.0/16" {
				hasLan = true
			}
		}
	}

	result := make([]*yaml.Node, 0, len(pinnedPart)+len(keptProfile)+len(fallbackItems)+4)
	result = append(result, pinnedPart...)

	if len(cnItems) > 0 && geoIpCnIdx >= 0 {
		result = append(result, keptProfile[:geoIpCnIdx]...)
		if flags.private && !hasPrivate {
			result = append(result, scalarRuleNode("GEOSITE,private,DIRECT"))
		}
		if flags.lan && !hasLan {
			result = append(result, scalarRuleNode("GEOIP,LAN,DIRECT,no-resolve"))
		}
		if flags.cnDomain && !hasCnDomain {
			result = append(result, scalarRuleNode("GEOSITE,cn,"+geoIpCnTarget))
		}
		result = append(result, keptProfile[geoIpCnIdx:]...)
	} else {
		result = append(result, keptProfile...)
		if len(cnItems) > 0 && len(fallbackItems) > 0 {
			if flags.private && !hasPrivate {
				result = append(result, scalarRuleNode("GEOSITE,private,DIRECT"))
			}
			if flags.lan && !hasLan {
				result = append(result, scalarRuleNode("GEOIP,LAN,DIRECT,no-resolve"))
			}
			if flags.cnDomain && !hasCnDomain {
				result = append(result, scalarRuleNode("GEOSITE,cn,DIRECT"))
			}
			if flags.geoIpCn {
				result = append(result, scalarRuleNode("GEOIP,CN,DIRECT,no-resolve"))
			}
		}
	}

	result = append(result, fallbackItems...)
	setMappingValue(root, "rules", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: result,
	})
	return nil
}

func scalarRuleNode(value string) *yaml.Node {
	return &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: value}
}
