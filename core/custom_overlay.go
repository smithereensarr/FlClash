package core

import (
	"fmt"
	"regexp"
	"strings"

	RC "github.com/metacubex/mihomo/rules/common"
	"go.yaml.in/yaml/v3"
)

const (
	overlayProxiesKey         = "x-custom-overlay-proxies"
	overlayInjectedMembersKey = "x-custom-overlay-injected-members"
	overlayAllCustomNamesKey  = "x-custom-overlay-all-custom-names"
	overlayServiceGroupsKey   = "x-custom-overlay-service-groups"
	overlayCnRulesKey         = "x-custom-overlay-cn-rules"
	overlayFallbackRulesKey   = "x-custom-overlay-fallback-rules"
	maxGroupResolutionDepth   = 8
)

const (
	serviceGroupModeProxyFirst    = "proxy-first"
	serviceGroupModeDirectFirst   = "direct-first"
	serviceGroupModeFallbackFirst = "fallback-first"
)

type overlayServiceGroupSpec struct {
	Name string
	Mode string
}

func applyCustomOverlay(root, profile *yaml.Node) error {
	overlayProxies := popMappingValue(root, overlayProxiesKey)
	injectedMembersNode := popMappingValue(root, overlayInjectedMembersKey)
	allCustomNamesNode := popMappingValue(root, overlayAllCustomNamesKey)
	serviceGroupsNode := popMappingValue(root, overlayServiceGroupsKey)
	cnRulesNode := popMappingValue(root, overlayCnRulesKey)
	fallbackRulesNode := popMappingValue(root, overlayFallbackRulesKey)

	if err := mergeOverlayProxies(root, overlayProxies); err != nil {
		return err
	}

	injectedMembers, err := scalarList(injectedMembersNode)
	if err != nil {
		return err
	}
	allCustomNames, err := scalarList(allCustomNamesNode)
	if err != nil {
		return err
	}
	if len(allCustomNames) == 0 {
		allCustomNames = proxyNodeNames(overlayProxies)
	}
	serviceSpecs, err := parseServiceGroupSpecs(serviceGroupsNode)
	if err != nil {
		return err
	}

	groupsNode := mappingValue(root, "proxy-groups")
	serviceNameSet := make(map[string]struct{}, len(serviceSpecs))
	for _, spec := range serviceSpecs {
		serviceNameSet[spec.Name] = struct{}{}
	}
	groupCandidates := serviceGroupCandidatesOf(groupsNode, serviceNameSet)
	blockedByNode := blockedGroupsByCustomNode(groupsNode, overlayProxies, serviceNameSet, groupCandidates)
	directGroups := directFirstSelectGroupNames(groupsNode)

	profileRules := resolveAlias(mappingValue(profile, "rules"))
	originalMatchTarget := firstMatchTarget(profileRules)

	if err := injectCustomNodesIntoGroups(root, injectedMembers, allCustomNames, blockedByNode); err != nil {
		return err
	}
	if err := appendOverlayServiceGroups(root, serviceSpecs, injectedMembers, allCustomNames, originalMatchTarget, blockedByNode); err != nil {
		return err
	}

	ipCidrRuleSets := ipCidrRuleProviderNames(mappingValue(root, "rule-providers"))
	if err := normalizeIpRulesNoResolve(root, ipCidrRuleSets); err != nil {
		return err
	}

	cnItems, err := sequenceItems(cnRulesNode)
	if err != nil {
		return err
	}
	fallbackItems, err := sequenceItems(fallbackRulesNode)
	if err != nil {
		return err
	}
	return applyOverlayRules(root, cnItems, fallbackItems, directGroups)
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
		return nil, fmt.Errorf("line %d: overlay section must be a list", node.Line)
	}
	return node.Content, nil
}

func scalarList(node *yaml.Node) ([]string, error) {
	items, err := sequenceItems(node)
	if err != nil {
		return nil, err
	}
	out := make([]string, 0, len(items))
	seen := make(map[string]struct{}, len(items))
	for _, item := range items {
		value := resolvedScalarTrimmed(item)
		if value == "" {
			continue
		}
		if _, dup := seen[value]; dup {
			continue
		}
		seen[value] = struct{}{}
		out = append(out, value)
	}
	return out, nil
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
	return strings.TrimSpace(nameNode.Value)
}

func proxyNodeNames(node *yaml.Node) []string {
	items, err := sequenceItems(node)
	if err != nil {
		return nil
	}
	names := make([]string, 0, len(items))
	for _, item := range items {
		if name := proxyNodeName(item); name != "" {
			names = append(names, name)
		}
	}
	return names
}

func mergeOverlayProxies(root, overlayProxies *yaml.Node) error {
	injected, err := sequenceItems(overlayProxies)
	if err != nil || len(injected) == 0 {
		return err
	}
	injectedNames := make(map[string]struct{}, len(injected))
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

func parseServiceGroupSpecs(node *yaml.Node) ([]overlayServiceGroupSpec, error) {
	items, err := sequenceItems(node)
	if err != nil {
		return nil, err
	}
	specs := make([]overlayServiceGroupSpec, 0, len(items))
	for _, item := range items {
		resolved := resolveAlias(item)
		if resolved == nil || resolved.Kind != yaml.MappingNode {
			continue
		}
		name := resolvedScalarTrimmed(mappingValue(resolved, "name"))
		mode := resolvedScalarTrimmed(mappingValue(resolved, "mode"))
		if name == "" {
			continue
		}
		if mode == "" {
			mode = serviceGroupModeProxyFirst
		}
		specs = append(specs, overlayServiceGroupSpec{Name: name, Mode: mode})
	}
	return specs, nil
}

func blockedGroupsByCustomNode(
	groupsNode, overlayProxies *yaml.Node,
	serviceNameSet map[string]struct{},
	serviceGroupCandidates []string,
) map[string]map[string]struct{} {
	edges := map[string][]string{}
	groupNames := make(map[string]struct{}, len(serviceNameSet))
	for name := range serviceNameSet {
		groupNames[name] = struct{}{}
	}
	if groups, err := sequenceItems(groupsNode); err == nil {
		for _, item := range groups {
			group := resolveAlias(item)
			if group == nil || group.Kind != yaml.MappingNode {
				continue
			}
			name := resolvedScalarTrimmed(mappingValue(group, "name"))
			if name == "" {
				continue
			}
			groupNames[name] = struct{}{}
			if proxyItems, err := sequenceItems(mappingValue(group, "proxies")); err == nil {
				members := make([]string, 0, len(proxyItems))
				for _, entry := range proxyItems {
					if member := resolvedScalarTrimmed(entry); member != "" {
						members = append(members, member)
					}
				}
				edges[name] = members
			}
		}
	}
	for name := range serviceNameSet {
		if _, exists := edges[name]; !exists {
			edges[name] = serviceGroupCandidates
		}
	}

	dialerByCustomName := map[string]string{}
	if proxies, err := sequenceItems(overlayProxies); err == nil {
		for _, item := range proxies {
			resolved := resolveAlias(item)
			if resolved == nil || resolved.Kind != yaml.MappingNode {
				continue
			}
			name := proxyNodeName(resolved)
			dialer := resolvedScalarTrimmed(mappingValue(resolved, "dialer-proxy"))
			if name != "" && dialer != "" {
				dialerByCustomName[name] = dialer
			}
		}
	}

	result := make(map[string]map[string]struct{}, len(dialerByCustomName))
	for customName, startDialer := range dialerByCustomName {
		blocked := map[string]struct{}{}
		visited := map[string]struct{}{customName: {}}
		queue := []string{startDialer}
		for len(queue) > 0 {
			current := queue[len(queue)-1]
			queue = queue[:len(queue)-1]
			if current == "" {
				continue
			}
			if _, seen := visited[current]; seen {
				continue
			}
			visited[current] = struct{}{}
			if _, isGroup := groupNames[current]; isGroup {
				blocked[current] = struct{}{}
			}
			if members, ok := edges[current]; ok {
				queue = append(queue, members...)
			}
			if nextDialer, ok := dialerByCustomName[current]; ok {
				queue = append(queue, nextDialer)
			}
		}
		result[customName] = blocked
	}
	return result
}

func isOverlayTruthy(node *yaml.Node) bool {
	node = resolveAlias(node)
	if node == nil || node.Kind != yaml.ScalarNode {
		return false
	}
	return strings.EqualFold(strings.TrimSpace(node.Value), "true")
}

func isOverlayBuiltinTarget(value string) bool {
	switch strings.ToUpper(strings.TrimSpace(value)) {
	case "DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE":
		return true
	default:
		return false
	}
}

func isOverlaySkippedFirstTarget(value string) bool {
	switch strings.ToUpper(strings.TrimSpace(value)) {
	case "DIRECT", "REJECT", "REJECT-DROP", "PASS":
		return true
	default:
		return false
	}
}

func isOverlayAutoGroupType(kind string) bool {
	switch strings.ToLower(strings.TrimSpace(kind)) {
	case "url-test", "fallback", "load-balance", "smart":
		return true
	default:
		return false
	}
}

func hasGroupUseOrInclude(group *yaml.Node) bool {
	if useItems, err := sequenceItems(mappingValue(group, "use")); err == nil && len(useItems) > 0 {
		return true
	}
	return isOverlayTruthy(mappingValue(group, "include-all")) ||
		isOverlayTruthy(mappingValue(group, "include-all-proxies")) ||
		isOverlayTruthy(mappingValue(group, "include-all-providers"))
}

func isEligibleUnfilteredSelect(group *yaml.Node) bool {
	if !strings.EqualFold(resolvedScalarTrimmed(mappingValue(group, "type")), "select") {
		return false
	}
	if isOverlayTruthy(mappingValue(group, "hidden")) {
		return false
	}
	if resolvedScalarTrimmed(mappingValue(group, "filter")) != "" {
		return false
	}
	hasUse := hasGroupUseOrInclude(group)
	proxyItems, err := sequenceItems(mappingValue(group, "proxies"))
	if err != nil {
		return false
	}
	if len(proxyItems) == 0 {
		return hasUse
	}
	if isOverlaySkippedFirstTarget(resolvedScalarTrimmed(proxyItems[0])) {
		return false
	}
	if !hasUse {
		allBuiltin := true
		for _, item := range proxyItems {
			if !isOverlayBuiltinTarget(resolvedScalarTrimmed(item)) {
				allBuiltin = false
				break
			}
		}
		if allBuiltin {
			return false
		}
	}
	return true
}

func isPrimarySelectGroup(group *yaml.Node) bool {
	hasUse := hasGroupUseOrInclude(group)
	proxyItems, err := sequenceItems(mappingValue(group, "proxies"))
	if err != nil {
		return false
	}
	if len(proxyItems) == 0 {
		return hasUse
	}
	if isOverlaySkippedFirstTarget(resolvedScalarTrimmed(proxyItems[0])) {
		return false
	}
	if hasUse {
		return true
	}
	for _, item := range proxyItems {
		if !isOverlayBuiltinTarget(resolvedScalarTrimmed(item)) {
			return true
		}
	}
	return false
}

func shallowCloneMappingNode(node *yaml.Node) *yaml.Node {
	content := make([]*yaml.Node, len(node.Content))
	copy(content, node.Content)
	return &yaml.Node{
		Kind:    yaml.MappingNode,
		Style:   node.Style,
		Tag:     node.Tag,
		Content: content,
	}
}

func exactNamesExcludePattern(names []string) string {
	if len(names) == 1 {
		return "^" + regexp.QuoteMeta(names[0]) + "$"
	}
	escaped := make([]string, len(names))
	for i, name := range names {
		escaped[i] = regexp.QuoteMeta(name)
	}
	return "^(?:" + strings.Join(escaped, "|") + ")$"
}

func appendExcludeFilter(group *yaml.Node, pattern string) {
	existing := resolvedScalarTrimmed(mappingValue(group, "exclude-filter"))
	if existing == "" {
		setMappingValue(group, "exclude-filter", stringScalarNode(pattern))
		return
	}
	parts := strings.Split(existing, "`")
	kept := make([]string, 0, len(parts)+1)
	for _, part := range parts {
		if part == "" {
			continue
		}
		if part == pattern {
			return
		}
		kept = append(kept, part)
	}
	kept = append(kept, pattern)
	setMappingValue(group, "exclude-filter", stringScalarNode(strings.Join(kept, "`")))
}

func isNodeBlockedForGroup(blockedByNode map[string]map[string]struct{}, nodeName, groupName string) bool {
	blocked, ok := blockedByNode[nodeName]
	if !ok {
		return false
	}
	_, isBlocked := blocked[groupName]
	return isBlocked
}

func injectCustomNodesIntoGroups(
	root *yaml.Node,
	injectedMembers, allCustomNames []string,
	blockedByNode map[string]map[string]struct{},
) error {
	if len(allCustomNames) == 0 {
		return nil
	}
	groupsNode := resolveAlias(mappingValue(root, "proxy-groups"))
	groups, err := sequenceItems(groupsNode)
	if err != nil || len(groups) == 0 {
		return err
	}
	memberSet := make(map[string]struct{}, len(injectedMembers))
	for _, name := range injectedMembers {
		memberSet[name] = struct{}{}
	}
	clonedGroups := make([]*yaml.Node, len(groups))
	copy(clonedGroups, groups)
	for i, item := range clonedGroups {
		group := resolveAlias(item)
		if group == nil || group.Kind != yaml.MappingNode {
			continue
		}
		groupName := resolvedScalarTrimmed(mappingValue(group, "name"))
		includeAll := isOverlayTruthy(mappingValue(group, "include-all")) ||
			isOverlayTruthy(mappingValue(group, "include-all-proxies"))
		eligibleSelect := isEligibleUnfilteredSelect(group)
		if includeAll {
			excluded := make([]string, 0, len(allCustomNames))
			for _, name := range allCustomNames {
				_, isMember := memberSet[name]
				if !eligibleSelect || !isMember || name == groupName || isNodeBlockedForGroup(blockedByNode, name, groupName) {
					excluded = append(excluded, name)
				}
			}
			if len(excluded) > 0 {
				target := group
				if item.Kind == yaml.AliasNode || group.Anchor != "" {
					target = shallowCloneMappingNode(group)
					clonedGroups[i] = target
				}
				appendExcludeFilter(target, exactNamesExcludePattern(excluded))
			}
			continue
		}
		if !eligibleSelect || len(injectedMembers) == 0 {
			continue
		}
		proxyItems, err := sequenceItems(mappingValue(group, "proxies"))
		if err != nil {
			return err
		}
		existing := make(map[string]struct{}, len(proxyItems))
		for _, entry := range proxyItems {
			existing[resolvedScalarTrimmed(entry)] = struct{}{}
		}
		toInsert := make([]*yaml.Node, 0, len(injectedMembers))
		for _, name := range injectedMembers {
			if name == groupName || isNodeBlockedForGroup(blockedByNode, name, groupName) {
				continue
			}
			if _, present := existing[name]; present {
				continue
			}
			toInsert = append(toInsert, stringScalarNode(name))
		}
		if len(toInsert) == 0 {
			continue
		}
		target := group
		if item.Kind == yaml.AliasNode || group.Anchor != "" {
			target = shallowCloneMappingNode(group)
			clonedGroups[i] = target
		}
		updated := make([]*yaml.Node, 0, len(proxyItems)+len(toInsert))
		if len(proxyItems) == 0 {
			updated = append(updated, toInsert...)
		} else {
			updated = append(updated, proxyItems[0])
			updated = append(updated, toInsert...)
			updated = append(updated, proxyItems[1:]...)
		}
		setMappingValue(target, "proxies", &yaml.Node{
			Kind:    yaml.SequenceNode,
			Tag:     "!!seq",
			Content: updated,
		})
	}
	setMappingValue(root, "proxy-groups", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: clonedGroups,
	})
	return nil
}

func serviceGroupCandidatesOf(groupsNode *yaml.Node, serviceNames map[string]struct{}) []string {
	groups, err := sequenceItems(groupsNode)
	if err != nil {
		return nil
	}
	primarySelect := ""
	otherGroups := []string{}
	for _, item := range groups {
		group := resolveAlias(item)
		if group == nil || group.Kind != yaml.MappingNode {
			continue
		}
		name := resolvedScalarTrimmed(mappingValue(group, "name"))
		if name == "" || isOverlayTruthy(mappingValue(group, "hidden")) {
			continue
		}
		if _, isService := serviceNames[name]; isService {
			continue
		}
		kind := strings.ToLower(resolvedScalarTrimmed(mappingValue(group, "type")))
		filter := resolvedScalarTrimmed(mappingValue(group, "filter"))
		if kind == "select" {
			if filter != "" {
				otherGroups = append(otherGroups, name)
			} else if primarySelect == "" && isPrimarySelectGroup(group) {
				primarySelect = name
			}
		} else if isOverlayAutoGroupType(kind) {
			otherGroups = append(otherGroups, name)
		}
	}
	candidates := make([]string, 0, len(otherGroups)+1)
	if primarySelect != "" {
		candidates = append(candidates, primarySelect)
	}
	for _, name := range otherGroups {
		if name != primarySelect {
			candidates = append(candidates, name)
		}
	}
	return candidates
}

func appendOverlayServiceGroups(
	root *yaml.Node,
	specs []overlayServiceGroupSpec,
	injectedMembers, allCustomNames []string,
	originalMatchTarget string,
	blockedByNode map[string]map[string]struct{},
) error {
	if len(specs) == 0 {
		return nil
	}
	existingGroups, err := sequenceItems(mappingValue(root, "proxy-groups"))
	if err != nil {
		return err
	}
	serviceNames := make(map[string]struct{}, len(specs))
	for _, spec := range specs {
		serviceNames[spec.Name] = struct{}{}
	}
	existingNames := map[string]struct{}{}
	for _, item := range existingGroups {
		group := resolveAlias(item)
		if group == nil || group.Kind != yaml.MappingNode {
			continue
		}
		if name := resolvedScalarTrimmed(mappingValue(group, "name")); name != "" {
			existingNames[name] = struct{}{}
		}
	}
	groupCandidates := serviceGroupCandidatesOf(mappingValue(root, "proxy-groups"), serviceNames)

	allCustomSet := make(map[string]struct{}, len(allCustomNames))
	for _, name := range allCustomNames {
		allCustomSet[name] = struct{}{}
	}
	proxyCandidates := []string{}
	proxySet := map[string]struct{}{}
	if proxies, err := sequenceItems(mappingValue(root, "proxies")); err == nil {
		for _, item := range proxies {
			name := proxyNodeName(item)
			if name == "" {
				continue
			}
			if _, isCustom := allCustomSet[name]; isCustom {
				continue
			}
			if _, exists := proxySet[name]; exists {
				continue
			}
			proxySet[name] = struct{}{}
			proxyCandidates = append(proxyCandidates, name)
		}
	}

	providerNames := []string{}
	if providersNode := resolveAlias(mappingValue(root, "proxy-providers")); providersNode != nil && providersNode.Kind == yaml.MappingNode {
		for i := 0; i+1 < len(providersNode.Content); i += 2 {
			if name := resolvedScalarTrimmed(providersNode.Content[i]); name != "" {
				providerNames = append(providerNames, name)
			}
		}
	}

	resolveValidMatchTarget := func(groupName string) string {
		trimmed := strings.TrimSpace(originalMatchTarget)
		if trimmed == "" || trimmed == groupName {
			return ""
		}
		if _, isCustom := allCustomSet[trimmed]; isCustom {
			return ""
		}
		upper := strings.ToUpper(trimmed)
		if isOverlaySkippedFirstTarget(upper) {
			return upper
		}
		if _, ok := existingNames[trimmed]; ok {
			return trimmed
		}
		if _, ok := proxySet[trimmed]; ok {
			return trimmed
		}
		return ""
	}

	addUnique := func(list *[]string, seen map[string]struct{}, value string) {
		if value == "" {
			return
		}
		if _, exists := seen[value]; exists {
			return
		}
		seen[value] = struct{}{}
		*list = append(*list, value)
	}

	content := make([]*yaml.Node, 0, len(existingGroups)+len(specs))
	content = append(content, existingGroups...)
	for _, spec := range specs {
		if _, exists := existingNames[spec.Name]; exists {
			continue
		}
		customMembers := make([]string, 0, len(injectedMembers))
		for _, name := range injectedMembers {
			if name != spec.Name && !isNodeBlockedForGroup(blockedByNode, name, spec.Name) {
				customMembers = append(customMembers, name)
			}
		}
		members := []string{}
		seen := map[string]struct{}{}
		switch spec.Mode {
		case serviceGroupModeDirectFirst:
			addUnique(&members, seen, "DIRECT")
			for _, name := range customMembers {
				addUnique(&members, seen, name)
			}
			for _, name := range groupCandidates {
				addUnique(&members, seen, name)
			}
			for _, name := range proxyCandidates {
				addUnique(&members, seen, name)
			}
		case serviceGroupModeFallbackFirst:
			validMatch := resolveValidMatchTarget(spec.Name)
			if validMatch != "" {
				addUnique(&members, seen, validMatch)
			} else if len(groupCandidates) > 0 {
				addUnique(&members, seen, groupCandidates[0])
			}
			for _, name := range customMembers {
				addUnique(&members, seen, name)
			}
			for _, name := range groupCandidates {
				addUnique(&members, seen, name)
			}
			addUnique(&members, seen, "DIRECT")
			for _, name := range proxyCandidates {
				addUnique(&members, seen, name)
			}
			if len(members) == 0 && len(providerNames) == 0 {
				addUnique(&members, seen, "DIRECT")
			}
		default:
			if len(groupCandidates) > 0 {
				addUnique(&members, seen, groupCandidates[0])
			}
			for _, name := range customMembers {
				addUnique(&members, seen, name)
			}
			for i := 1; i < len(groupCandidates); i++ {
				addUnique(&members, seen, groupCandidates[i])
			}
			addUnique(&members, seen, "DIRECT")
			for _, name := range proxyCandidates {
				addUnique(&members, seen, name)
			}
			if len(members) == 0 && len(providerNames) == 0 {
				addUnique(&members, seen, "DIRECT")
			}
		}

		groupContent := []*yaml.Node{
			stringScalarNode("name"),
			stringScalarNode(spec.Name),
			stringScalarNode("type"),
			stringScalarNode("select"),
		}
		if len(members) > 0 {
			groupContent = append(groupContent, stringScalarNode("proxies"), stringSequenceNode(members))
		}
		if len(providerNames) > 0 {
			groupContent = append(groupContent, stringScalarNode("use"), stringSequenceNode(providerNames))
		}
		content = append(content, &yaml.Node{
			Kind:    yaml.MappingNode,
			Tag:     "!!map",
			Content: groupContent,
		})
	}
	setMappingValue(root, "proxy-groups", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: content,
	})
	return nil
}

type parsedRuleLine struct {
	Kind    string
	Payload string
	Target  string
	Params  []string
}

func parseRuleLine(raw string) parsedRuleLine {
	kind, payload, target, params := RC.ParseRulePayload(raw, true)
	return parsedRuleLine{
		Kind:    strings.ToUpper(strings.TrimSpace(kind)),
		Payload: strings.TrimSpace(payload),
		Target:  strings.TrimSpace(target),
		Params:  params,
	}
}

func hasRuleParam(params []string, target string) bool {
	for _, param := range params {
		if strings.EqualFold(strings.TrimSpace(param), target) {
			return true
		}
	}
	return false
}

func firstMatchTarget(rulesNode *yaml.Node) string {
	items, err := sequenceItems(rulesNode)
	if err != nil {
		return ""
	}
	for _, item := range items {
		parsed := parseRuleLine(resolvedScalarTrimmed(item))
		if parsed.Kind == "MATCH" && parsed.Target != "" {
			return parsed.Target
		}
	}
	return ""
}

func ipCidrRuleProviderNames(providersNode *yaml.Node) map[string]struct{} {
	providers := resolveAlias(providersNode)
	if providers == nil || providers.Kind != yaml.MappingNode {
		return nil
	}
	result := map[string]struct{}{}
	for i := 0; i+1 < len(providers.Content); i += 2 {
		name := resolvedScalarTrimmed(providers.Content[i])
		spec := resolveAlias(providers.Content[i+1])
		if name == "" || spec == nil || spec.Kind != yaml.MappingNode {
			continue
		}
		if strings.EqualFold(resolvedScalarTrimmed(mappingValue(spec, "behavior")), "ipcidr") {
			result[name] = struct{}{}
		}
	}
	return result
}

func directFirstSelectGroupNames(groupsNode *yaml.Node) map[string]struct{} {
	groups, err := sequenceItems(groupsNode)
	if err != nil || len(groups) == 0 {
		return nil
	}
	firstTargetBySelect := map[string]string{}
	for _, item := range groups {
		group := resolveAlias(item)
		if group == nil || group.Kind != yaml.MappingNode {
			continue
		}
		if !strings.EqualFold(resolvedScalarTrimmed(mappingValue(group, "type")), "select") {
			continue
		}
		name := resolvedScalarTrimmed(mappingValue(group, "name"))
		if name == "" {
			continue
		}
		proxyItems, err := sequenceItems(mappingValue(group, "proxies"))
		if err != nil || len(proxyItems) == 0 {
			continue
		}
		if first := resolvedScalarTrimmed(proxyItems[0]); first != "" {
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

func ensureNoResolveOnRule(rule string, ipCidrRuleSets map[string]struct{}) string {
	parsed := parseRuleLine(rule)
	if parsed.Payload == "" || parsed.Target == "" {
		return rule
	}
	needsNoResolve := false
	switch parsed.Kind {
	case "IP-CIDR", "IP-CIDR6", "GEOIP", "IP-ASN", "IP-SUFFIX":
		needsNoResolve = true
	case "RULE-SET":
		_, needsNoResolve = ipCidrRuleSets[parsed.Payload]
	}
	if !needsNoResolve {
		return rule
	}

	cleaned := make([]string, 0, len(parsed.Params)+1)
	seen := map[string]struct{}{}
	hadNoise := false
	hasNoResolveOrSrc := false
	for _, rawParam := range parsed.Params {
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
		cleaned = append(cleaned, param)
	}
	if hasNoResolveOrSrc {
		if !hadNoise {
			return rule
		}
		parts := append([]string{parsed.Kind, parsed.Payload, parsed.Target}, cleaned...)
		return strings.Join(parts, ",")
	}
	parts := append([]string{parsed.Kind, parsed.Payload, parsed.Target}, cleaned...)
	parts = append(parts, "no-resolve")
	return strings.Join(parts, ",")
}

func normalizeIpRulesNoResolve(root *yaml.Node, ipCidrRuleSets map[string]struct{}) error {
	rulesNode := resolveAlias(mappingValue(root, "rules"))
	items, err := sequenceItems(rulesNode)
	if err != nil || len(items) == 0 {
		return err
	}
	updated := make([]*yaml.Node, len(items))
	for i, item := range items {
		resolved := resolveAlias(item)
		if resolved == nil || resolved.Kind != yaml.ScalarNode {
			updated[i] = item
			continue
		}
		normalized := ensureNoResolveOnRule(resolved.Value, ipCidrRuleSets)
		if normalized == resolved.Value {
			updated[i] = item
			continue
		}
		updated[i] = stringScalarNode(normalized)
	}
	setMappingValue(root, "rules", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: updated,
	})
	return nil
}

func applyOverlayRules(
	root *yaml.Node,
	cnItems, fallbackItems []*yaml.Node,
	directGroups map[string]struct{},
) error {
	if len(cnItems) == 0 && len(fallbackItems) == 0 {
		return nil
	}
	existing, err := sequenceItems(mappingValue(root, "rules"))
	if err != nil {
		return err
	}

	kept := make([]*yaml.Node, 0, len(existing)+len(cnItems)+len(fallbackItems))
	for _, item := range existing {
		if len(fallbackItems) > 0 && parseRuleLine(resolvedScalarTrimmed(item)).Kind == "MATCH" {
			continue
		}
		kept = append(kept, item)
	}

	hasPrivate := hasPrivateDomainDirectRule(kept, directGroups)
	hasLan := hasLanIpDirectRule(kept, directGroups)
	hasCnDomain := hasCnDirectRule(kept, directGroups)
	anchorIndex, anchorTarget := findFirstGeoIpCnDirect(kept, directGroups)

	content := make([]*yaml.Node, 0, len(kept)+4+len(fallbackItems))
	if anchorIndex >= 0 {
		content = append(content, kept[:anchorIndex]...)
		if !hasPrivate {
			content = append(content, stringScalarNode("GEOSITE,private,DIRECT"))
		}
		if !hasLan {
			content = append(content, stringScalarNode("GEOIP,LAN,DIRECT,no-resolve"))
		}
		if !hasCnDomain {
			content = append(content, stringScalarNode("GEOSITE,cn,"+anchorTarget))
		}
		content = append(content, kept[anchorIndex:]...)
	} else {
		content = append(content, kept...)
		if len(fallbackItems) > 0 {
			if !hasPrivate {
				content = append(content, stringScalarNode("GEOSITE,private,DIRECT"))
			}
			if !hasLan {
				content = append(content, stringScalarNode("GEOIP,LAN,DIRECT,no-resolve"))
			}
			if !hasCnDomain {
				content = append(content, stringScalarNode("GEOSITE,cn,DIRECT"))
			}
			content = append(content, stringScalarNode("GEOIP,CN,DIRECT,no-resolve"))
		}
	}
	content = append(content, fallbackItems...)
	setMappingValue(root, "rules", &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: content,
	})
	return nil
}

func hasPrivateDomainDirectRule(rules []*yaml.Node, directGroups map[string]struct{}) bool {
	for _, item := range rules {
		parsed := parseRuleLine(resolvedScalarTrimmed(item))
		if parsed.Kind == "GEOSITE" && strings.EqualFold(parsed.Payload, "private") && isDirectLikeTarget(parsed.Target, directGroups) {
			return true
		}
	}
	return false
}

func hasLanIpDirectRule(rules []*yaml.Node, directGroups map[string]struct{}) bool {
	for _, item := range rules {
		parsed := parseRuleLine(resolvedScalarTrimmed(item))
		if hasRuleParam(parsed.Params, "src") || !isDirectLikeTarget(parsed.Target, directGroups) {
			continue
		}
		if parsed.Kind == "GEOIP" && (strings.EqualFold(parsed.Payload, "lan") || strings.EqualFold(parsed.Payload, "private")) {
			return true
		}
		if parsed.Kind == "IP-CIDR" && parsed.Payload == "192.168.0.0/16" {
			return true
		}
	}
	return false
}

func hasCnDirectRule(rules []*yaml.Node, directGroups map[string]struct{}) bool {
	for _, item := range rules {
		parsed := parseRuleLine(resolvedScalarTrimmed(item))
		if parsed.Kind == "GEOSITE" && strings.EqualFold(parsed.Payload, "cn") && isDirectLikeTarget(parsed.Target, directGroups) {
			return true
		}
	}
	return false
}

func findFirstGeoIpCnDirect(rules []*yaml.Node, directGroups map[string]struct{}) (int, string) {
	for i, item := range rules {
		parsed := parseRuleLine(resolvedScalarTrimmed(item))
		if parsed.Kind == "GEOIP" &&
			strings.EqualFold(parsed.Payload, "cn") &&
			!hasRuleParam(parsed.Params, "src") &&
			isDirectLikeTarget(parsed.Target, directGroups) {
			if strings.EqualFold(parsed.Target, "DIRECT") {
				return i, "DIRECT"
			}
			return i, parsed.Target
		}
	}
	return -1, ""
}

func stringScalarNode(value string) *yaml.Node {
	return &yaml.Node{
		Kind:  yaml.ScalarNode,
		Tag:   "!!str",
		Value: value,
	}
}

func stringSequenceNode(values []string) *yaml.Node {
	content := make([]*yaml.Node, len(values))
	for i, value := range values {
		content[i] = stringScalarNode(value)
	}
	return &yaml.Node{
		Kind:    yaml.SequenceNode,
		Tag:     "!!seq",
		Content: content,
	}
}
