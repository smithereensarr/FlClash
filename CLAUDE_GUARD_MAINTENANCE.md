# Claude Guard 自定义功能与上游同步维护手册

本仓库基于上游 `chen08209/FlClash` 维护，采用 **「纯净 `main` + 独立 `custom` 分支 + 高内聚模块挂载」** 架构，确保长期同步上游新版时冲突最小化，同时持续保证内置 Claude 置顶路由、兜底规则、纯 TUN 模式、锁定规则模式以及 DNS / WebRTC 防泄露不退化。

---

## 1. 分支模型与日常同步上游流程

### 1.1 分支职责

- **`main`**：与 `upstream/main` 保持 100% 一致，**严禁在 `main` 上提交任何自定义代码**。
- **`custom`**：所有自定义功能（Claude Guard、纯 TUN、锁定规则模式等）均提交在此分支。
- 仓库已配置：
  - `upstream` 禁止推送（`pushurl = no_push`），防止误推上游。
  - `rerere.enabled = true`，Git 自动记住历史冲突解决方式。

### 1.2 标准同步步骤（上游发新版时执行）

```bash
# 1. 同步纯净 main（永远 fast-forward）
git checkout main
git fetch upstream
git merge --ff-only upstream/main
git push origin main

# 2. 将上游更新合入 custom 分支
git checkout custom
git merge main

# 3. 更新子模块（如上游升级了 Clash.Meta 或 prism_ui）
git submodule update --init --recursive
```

### 1.3 冲突处理原则

1. **ARB 与本地化文件（`arb/intl_*.arb`、`lib/l10n/*`）**：
   - `arb/intl_*.arb` 中本功能的词条全部集中在文件末尾，合并时保留双方词条、修正 JSON 尾逗号即可。
   - **不要手改 `lib/l10n/*`**，解决 `arb/` 后执行 `flutter gen-l10n` 自动重新生成。
2. **代码生成文件（`*.g.dart`、`*.freezed.dart`）**：
   - 本功能刻意**不改动上游 Freezed/Riverpod 数据结构**，正常不会在这些文件引入自定义冲突。若上游自身变更触发冲突，接受上游版本后运行：
     ```bash
     dart run build_runner build --delete-conflicting-outputs
     ```
3. **上游核心文件大改版时**：
   - 参考下文 **第 3 节「上游挂载点清单」**，核对每一处薄挂载是否仍就位。

### 1.4 双上游同步检查清单（每次执行「尝试更新 / 检查更新」时必查）

运行期的 `GEOSITE` / `GEOIP` 数据库已由 FlClash 默认 `geo-auto-update: true`（每 24 小时）自动同步，**但以下无法自动同步的部分每次更新时需同时检查两个上游仓库**：

1. **上游 1：`chen08209/FlClash`（应用与内核主上游）**
   - 执行 1.2 节步骤同步 `main` 并合入 `custom`，更新子模块。
   - 核对第 3 节全部挂载点未退化，**尤其确认 `lib/common/constant.dart` 中的 `repository` 仍为 `'smithereensarr/FlClash'`**，避免软件内置更新检测指回原版仓库覆盖自定义构建。
2. **上游 2：`Aethersailor/Custom_OpenClash_Rules`（防泄露与分流实践参考上游）**
   - 检查 `rule/Encrypted_DNS_Domain.yaml` 与 `overwrite/Block_Encrypted_DNS.conf`：对比 `lib/features/claude_guard/claude_guard_rules.dart` 中的 `claudeGuardBlockedDohDomains` 与 `DST-PORT,853`，补充新增的主流公共 DoH/DoT 域名。
   - 检查 `overwrite/Prevent_DNS_Leak.conf` 与 `overwrite/Add_No_Resolve.conf`：确认有无新的 DNS 防泄露、`fake-ip-filter` 策略或 IP 规则自动补 `,no-resolve` 的边界更新。
   - 按需浏览 `rule/Custom_Direct.list`：仅在出现 `geosite:cn` 尚未覆盖的常用国内直连/镜像域名时按需补充。
3. **生态变更核对（Anthropic / Claude 与 STUN）**
   - 确认 Claude / Anthropic / MCP 是否有新增域名或桌面/CLI 进程名，按 4.4 节同步到 `claude_guard_rules.dart`。

---

## 2. 自定义核心模块（独立文件，同步基本 0 冲突）

| 文件 | 职责 |
| :--- | :--- |
| `lib/features/claude_guard/claude_guard_config.dart` | 配置模型（`ClaudeGuardConfig`，含 macOS `launchLockEnabled` 开关）、运行时状态（`ClaudeGuardRuntime`、`ClaudeGuardStatus`）、Fail-Closed 状态判定与代理标准化 |
| `lib/features/claude_guard/claude_guard_parser.dart` | 分享链接解析与校验（原生稳健解析 `socks5://` / `http://` / `https://`，其余 `vless://` / `vmess://` / `trojan://` / `ss://` / `hysteria2://` 等复用内核 `decodeShareLinks`，并统一调用内核 `validateProxies` 验证） |
| `lib/features/claude_guard/claude_guard_rules.dart` | 全部内置 Claude 进程与域名规则、客户端 DoT(`853`)/DoH 旁路阻断、QUIC 阻断、WebRTC/STUN 防泄露规则、内置 `🌐 谷歌服务`/`🍎 苹果服务`/`🐟 兜底分流` 策略组与规则构造、DNS 防泄露加固（含 `fake-ip-filter` 放行 `geosite:private`/`geosite:cn`）、结构化 IP/`ipcidr` 规则集自动补 `,no-resolve`、`include-all` 隔离与多跳 `dialer-proxy` 防环、Sniffer/TUN 加固、以及统一国内/内网直连与 `MATCH,🐟 兜底分流` 接管逻辑 |
| `lib/features/claude_guard/claude_macos_guard.dart` | macOS 侧进程精准识别与强杀（`Claude.app` 含 Helper 与 `claude` CLI）、可执行权限锁（`chmod a-x` / `chmod +x`）、`open -a` 拉起及 `osascript` 原生系统通知封装 |
| `lib/features/claude_guard/claude_guard_provider.dart` | Riverpod 状态管理（独立持久化到 `SharedPreferences`，不侵入上游 `Config` Freezed 结构）、实时 TUN/可用出站监听、以及 macOS 启动管控控制器 `ClaudeDesktopGuardNotifier` |
| `lib/features/claude_guard/claude_guard_view.dart` | 原生 `prism_ui` 风格的「Claude 防护」配置页、macOS「启动 Claude」按钮与「启动锁定与退出强杀」开关、专属节点与可选前置代理表单、内置规则只读预览页 |
| `lib/features/claude_guard/claude_guard_card.dart` | 仪表盘「Claude 防护」状态磁贴（`ClaudeGuardTile`）、窄屏行组件与设置菜单入口 |
| `lib/features/claude_guard/claude_guard.dart` | 模块统一导出入口 |
| `core/guard_merge.go` | Go 侧订阅合并扩展：在 `mergeProfileBase` 阶段将 `x-claude-guard-proxies` 追加到 `proxies` 末尾，将 `Claude Guard` 注入合适的未过滤 `select` 策略组（跳过自动测速/故障转移/负载均衡、拦截/直连优先、带 `filter` 组及 `dialer-proxy` 多跳依赖链，并对 `include-all` / `include-all-proxies` 组用反引号 `exclude-filter` 隔离），追加内置 `🌐 谷歌服务`、`🍎 苹果服务` 与 `🐟 兜底分流`（激活时默认第 0 位为 `Claude Guard`），复用内核 `ParseRulePayload` 为 `IP-CIDR`/`IP-CIDR6`/`GEOIP`/`IP-ASN`/`IP-SUFFIX` 及 `behavior: ipcidr` 的 `RULE-SET` 结构化统一 `,no-resolve`，保证国内/内网直连规则在 `GEOIP,CN` 或最终 `MATCH` 前就位并统一收敛末尾为 `MATCH,🐟 兜底分流`，最后清除所有 `x-claude-guard-*` 临时键 |
| `core/guard_merge_test.go` | Go 侧 `applyGuardOverlay` 单元测试 |
| `test/features/claude_guard_test.dart` | Dart 侧规则、解析器、DNS/WebRTC/DoH 加固、`,no-resolve` 补全、Fail-Closed 熔断与 `makeRealProfileTask` 单元测试 |
| `test/features/claude_macos_guard_test.dart` | macOS 进程匹配、权限加解锁、强杀、退出/掉线守卫、CLI 同步与系统通知单元测试 |
| `test/views/claude_guard_view_test.dart` | 「Claude 防护」UI 页面（含 macOS 启动按钮与锁开关）与仪表盘磁贴组件测试 |

---

## 3. 上游挂载点清单（升级改版排查表）

如果上游升级后出现功能失效或合并冲突，按以下清单逐项核对挂载点即可快速修复：

### 3.1 配置构建、更新源与持久化管线

| 上游文件 | 挂载内容与不变量 |
| :--- | :--- |
| `lib/common/constant.dart` | `repository = 'smithereensarr/FlClash'`，将应用内置更新检测、Release 下载与「关于」页仓库链接统一指向本 Fork（合并上游时切勿还原为 `chen08209/FlClash`） |
| `core/profile_base.go` | `mergeProfileBase` 合并完 `rules` 后调用 `applyGuardOverlay(root, profile)` |
| `lib/common/preferences.dart` | 新增 `getClaudeGuardConfig()` / `saveClaudeGuardConfig()`，独立键名 `claude_guard_config` |
| `lib/common/task.dart` | `makeRealProfileTask` 接收可选 `claudeGuard`、`hasProfileBase`、`enforceStrictRoute`；有 `claudeGuard` 时跳过 `appendSystemDns`，并在编码 YAML 前调用 `applyClaudeGuardToConfig` |
| `lib/providers/action.dart` | 引入 `claude_guard_config.dart` 与 `claude_guard_provider.dart` 供各 `part` 使用 |
| `lib/providers/actions/setup.dart` | 1) `_effectivePatchConfig` 强制 `mode: Mode.rule`、`ipv6: false`、桌面端按授权态启用 TUN；2) `changeMode` 锁定规则模式；3) 新增 `retryTunAuthorization()`；4) `requestAdmin` 授权失败保持 `unauthorized` 不关闭 TUN 意图并发送 macOS 系统通知；5) `_stop` 停止代理撤 TUN 前先强杀并锁定 Claude；6) `getProfile` 在有/无订阅时均解析 `ClaudeGuardRuntime` 并传给 `makeRealProfileTask` |
| `lib/providers/actions/core.dart` | `startCore` 启动失败时发送 macOS 系统通知；`_runRestartWorker` 重启核心前若处于 TUN 保护态先强杀并锁定 Claude |
| `lib/providers/actions/backup.dart` | 备份 JSON 附加 `claudeGuard` 字段（含 `launchLockEnabled`），全量恢复时还原并持久化 |
| `lib/manager/core_manager.dart` | 仅当 `claudeGuardProvider` 路由字段变更时触发重新应用配置；挂载 macOS `ClaudeDesktopGuardNotifier` 初始化、TUN 防护失守强杀上锁与崩溃系统通知 |
| `lib/manager/tray_manager.dart` | macOS 监听 `claudeGuardCanLaunchProvider`、`coreStatusProvider` 与 `claudeGuardRuntimeProvider` 状态变化并实时刷新托盘菜单 |
| `lib/bootstrap.dart` | 启动时强制规范化已保存配置（规则模式、禁 IPv6、禁系统代理、禁追加系统 DNS、启用 TUN/VPN + DNS 劫持），并加载 `ClaudeGuardConfig` 注入容器 |

### 3.2 纯 TUN、禁用系统代理与锁定规则模式

| 上游文件 | 挂载内容与不变量 |
| :--- | :--- |
| `lib/providers/state/proxies.dart` | `proxyStateProvider` 强制输出 `systemProxy: false`（系统代理永远不写入操作系统） |
| `lib/providers/state/system.dart` | `updateParamsProvider` 强制 `mode: Mode.rule`、`ipv6: false` 与桌面有效 TUN；`trayStateProvider` 强制 `systemProxy: false`、`mode: Mode.rule`；`vpnOptionsProvider` 强制 Android `enable: !safeMode`、`systemProxy: false`、`ipv6: false`、`dnsHijacking: true` |
| `lib/providers/actions/common.dart` | `updateMode()` 锁定为 `Mode.rule` |
| `lib/providers/actions/system.dart` | `cleanupExitResources` 在关闭窗口与 `closeCore()` 撤 TUN **之前**调用 `prepareForAppExit()` 强杀并锁定 Claude；`updateSystemProxy()` 保持关闭；`updateTun()` 不可关闭 TUN，仅在未授权时触发重试授权 |
| `lib/common/tray.dart` | 托盘移除「系统代理」与「全局/直连」切换，仅保留规则模式与 TUN 状态项；macOS 非 Safe Mode 下新增「启动 Claude」菜单项（未就绪时置灰并展示原因） |
| `lib/manager/hotkey_manager.dart` & `lib/views/hotkey.dart` | 隐藏并禁用模式切换、系统代理、关闭 TUN 快捷键 |

### 3.3 UI 融合入口

| 上游文件 | 挂载内容 |
| :--- | :--- |
| `lib/views/dashboard/dashboard.dart` | 桌面控制行将原「系统代理」槽位替换为 `ClaudeGuardTile`，保留 `TUN` / `VPN` 磁贴 |
| `lib/views/dashboard/widgets/network_takeover.dart` | 移除系统代理行与关闭 TUN/VPN 开关；展示「Claude 防护」入口行与强制 TUN/VPN 状态（未授权时支持点击授权） |
| `lib/views/dashboard/widgets/outbound_mode.dart` | 展示锁定为「规则模式」的样式（带锁形图标），不提供全局/直连按钮 |
| `lib/views/config/network.dart` | 移除系统代理分区、Android VPN 系统代理与 IPv6/关闭 VPN 开关；保留 TUN 栈、MTU、路由与 Windows 回环工具 |
| `lib/views/config/general.dart` & `lib/views/config/general/overrides.dart` | 移除「追加系统 DNS」与 `IPv6` 覆写项 |
| `lib/views/config/advanced.dart` & `lib/views/tools.dart` | 在高级配置与工具设置顶部增加 `ClaudeGuardMenuEntry` 入口 |
| `arb/intl_{en,zh,ja,ko,ru,fr,es}.arb` | 7 种语言的 `claudeGuard*` 词条 |

---

## 4. 安全策略与防护机制说明

### 4.1 Fail-Closed 熔断机制

任何一项前置条件不满足时，**所有内置 Claude 置顶规则立即切为 `REJECT-DROP`，且 Claude 域名的 DNS 策略立即切为 `rcode://refused`**，绝不落入用户普通规则或 `DIRECT`：

| 状态 (`ClaudeGuardStatus`) | 触发条件 | 行为 |
| :--- | :--- | :--- |
| `active` | TUN 已激活、专属节点有效、可选前置代理有效且存在 | 注入 `Claude Guard`（及可选 `Claude Guard Relay`），Claude 流量与 DNS 严格经由专属节点 |
| `blockedTunInactive` | 处于 Safe Mode，或桌面端 TUN 未获系统管理员授权 | Claude 流量 `REJECT-DROP`，Claude DNS `rcode://refused` |
| `blockedNoNode` | 尚未填写专属节点链接 | 同上 |
| `blockedInvalidNode` | 专属节点链接解析或校验失败 | 同上 |
| `blockedDialerInvalid` | 前置代理填写了无效的分享链接 | 同上 |
| `blockedDialerMissing` | 前置代理填写了订阅中的节点/策略组名，但切换订阅后该名称不存在 | 同上（避免生成无效 `dialer-proxy` 导致整个配置加载失败） |

### 4.2 DNS 防泄露 + 大陆走大陆

在 `hardenGuardDns` 与规则合并管线中强制写入以下结构：
- `enable: true`、`ipv6: false`、`enhanced-mode: fake-ip`、`respect-rules: true`、`prefer-h3: false`；
- `fake-ip-filter`：
  - 内置加入 `geosite:private` 与 `geosite:cn`，大陆与内网域名经国内 DoH 直接返回真实国内 CDN IP（免 Fake-IP 转换，国内体验更顺且依赖自动更新的 GeoSite 数据库）；
  - 自动剔除含 `stun`/`turn` 的豁免项，防止海外 STUN 绕过 Fake-IP；
- 订阅规则结构化补全 `,no-resolve` 与国内/内网直连 + 兜底接管：在 Dart 与 Go `core/guard_merge.go`（复用 Mihomo `rules/common.ParseRulePayload`）对顶层 `IP-CIDR`、`IP-CIDR6`、`GEOIP`、`IP-ASN`、`IP-SUFFIX` 以及 `rule-providers` 中声明为 `behavior: ipcidr` 的 `RULE-SET` 规则结构化统一 `,no-resolve`（自动清理多余空格、尾逗号与冲突的 `resolve` 参数）；在最终 `MATCH` 之前无条件保证 `GEOSITE,private,DIRECT`、`GEOIP,LAN,DIRECT,no-resolve`、`GEOSITE,cn,<DIRECT或直连优先组>`、`GEOIP,CN,<DIRECT或直连优先组>,no-resolve` 就位（若订阅已有目的 `GEOIP,CN` 则补在其前，否则补在末尾），并统一收敛最终规则为 `MATCH,🐟 兜底分流`（激活时默认第 0 位为 `Claude Guard`，熔断时退回原 `MATCH` 目标或无配置时的 `REJECT-DROP`，且随时可在代理页手动切换）；
- `default-nameserver`：`223.5.5.5`、`119.29.29.29`（纯 IP 国内引导，用于解析 DoH 域名本身）；
- `proxy-server-nameserver` 与 `direct-nameserver`：阿里 DoH + 腾讯 DoH（直连解析节点域名和大陆直连域名）；
- `nameserver-policy`：
  - 所有 Claude / Anthropic / MCP / Cloudflare Turnstile / Statsig 域名与已知海外 STUN 域名：激活时绑定 `#Claude Guard` 走 `1.1.1.1` / `8.8.8.8` DoH，熔断时返回 `rcode://refused`；
  - `geosite:cn,private`：绑定 `#DIRECT` 走国内 DoH；
- `nameserver`（默认海外 DNS）：激活时绑定 `#Claude Guard` 走 `1.1.1.1` / `8.8.8.8` DoH；移除 `fallback` 避免并发回退导致国内 DNS 泄露；禁用 `system://` 追加。

### 4.3 加密 DNS 旁路 / WebRTC / STUN / QUIC 防护

- 置顶阻断客户端应用/浏览器自带加密 DNS 旁路：`DST-PORT,853,REJECT-DROP`（DoT/DoQ）及 `claudeGuardBlockedDohDomains` 列表中的主流公共 DoH 域名（`DOMAIN-SUFFIX,<doh>,REJECT-DROP`），迫使浏览器回退到系统 DNS 并由 TUN `dns-hijack` 统一接管（Mihomo 自身 DNS 模块经内部 dialer 直连上游 DoH，不受入站 `rules` 影响）；
- 置顶阻断 Claude 相关域名的 `UDP/443`（QUIC），强制走标准 TCP/TLS；
- 置顶将常见公共海外 STUN 域名（含 `stun.voip.blackberry.com`、`stun*.l.google.com`、`stun.cloudflare.com`、`stun.twilio.com` 等）及非大陆/非内网的 `stun.*`/`turn.*` 通配域名与标准 STUN/TURN 端口（UDP `3478/3479/5349/5350/19302-19309`、TCP `3478/5349/19302`）定向到 `Claude Guard`（熔断时立即切为 `REJECT-DROP`），从而**让海外 WebRTC 统一返回专属节点 IP 且 0 泄露本机宽带 IP，同时通过排除 `GEOSITE,cn` / `.cn` / `GEOIP,LAN` / `GEOIP,CN` 完整保留微信、腾讯会议、飞书、国内游戏等大陆音视频直连**。

### 4.4 macOS 启动锁、退出强杀与系统通知

仅在 macOS 非 Safe Mode 下生效，默认开启（可在「Claude 防护」页关闭以一键恢复所有可执行权限）：
- **退出前零泄露窗口**：`SystemAction.cleanupExitResources` 在 `closeCore()` 撤 TUN 之前，精准按路径/进程名 `SIGKILL` 强杀 `Claude.app`（含所有 Electron Helper）与 `claude` CLI（含原生二进制及 `@anthropic-ai/claude-code` Node/Bun 进程），随后对其可执行文件执行 `chmod a-x` 上锁。最小化到托盘不触发。
- **仅经 FlClash 按钮启动 `Claude.app`**：托盘菜单与「Claude 防护」页的「启动 Claude」按钮受 `claudeGuardCanLaunchProvider`（`CoreStatus.connected && isStart && !suspended && effectiveTun && runtime.isActive`）门控；启动后轻量监听进程，退出 `Claude.app` 即自动补锁。
- **`claude` CLI 自动同步**：防护完全就绪时自动解锁 `claude` CLI，未就绪或配置熔断时保持锁定（但配置熔断且 TUN 仍在工作时不强杀已运行的客户端或 CLI）。
- **防护失守与故障告警**：Core 启动失败、运行中崩溃、TUN 授权失败或 `claudeGuardTunProtectedProvider` 由真变假（如停止代理/核心崩溃）时，立即强杀并上锁（如已开启锁）并发送 macOS 原生系统通知（5 秒内同类去重）。

### 4.5 如何更新内置 Claude 与防护规则

所有内置规则均集中在 **`lib/features/claude_guard/claude_guard_rules.dart`**：
- 增删 Claude 域名：修改 `claudeGuardDomainSuffixes` 或 `claudeGuardExactDomains`（路由规则与 DNS `nameserver-policy` 会自动同步更新）。
- 增删进程匹配：修改 `claudeGuardClaudeRoutingRules`。
- 增删屏蔽的客户端 DoH 域名：修改 `claudeGuardBlockedDohDomains`（可定期对照 `Aethersailor/Custom_OpenClash_Rules` 的 `rule/Encrypted_DNS_Domain.yaml` 更新）。
- 增删 STUN 域名/端口：修改 `claudeGuardBlockedStunExactDomains`、`claudeGuardBlockedStunSuffixes` 或 `claudeGuardQuicAndWebRtcRules`。
- 修改完成后运行 `flutter test test/features/claude_guard_test.dart` 验证。

---

## 5. 升级同步后的回归验证清单

每次合并上游更新后，请依次执行：

```bash
# 1. 依赖与多语言生成
flutter pub get
flutter gen-l10n

# 2. 格式与静态分析（无 warning / error）
dart format --output=none --set-exit-if-changed lib test tool plugins
flutter analyze --no-fatal-infos

# 3. 覆盖测试（Dart 侧）
flutter test test/features/claude_guard_test.dart
flutter test test/features/claude_macos_guard_test.dart
flutter test test/views/claude_guard_view_test.dart
flutter test test/common/tray_menu_test.dart
flutter test test/providers/system_action_test.dart
flutter test test/views/network_config_test.dart
flutter test test/views/dashboard/network_takeover_test.dart
flutter test test/views/dashboard/outbound_mode_test.dart
flutter test test/lint/ test/l10n/

# 4. Go 内核合并层测试（需要 Go 工具链）
cd core && CGO_ENABLED=0 go test -run TestMergeProfileBase .
```

### 实机手工验收项

1. **熔断验证**：清空专属节点（或填错前置代理名）后访问 `claude.ai` 与启动 Claude Desktop / Claude Code -> 在「请求」记录中确认命中 `REJECT-DROP`，DNS 记录为 `REFUSED`，绝不走 `DIRECT`。
2. **专属节点与前置代理验证**：填入专属节点（及可选前置代理）并授权 TUN -> 访问 `claude.ai/cdn-cgi/trace` 与 `ipinfo.io`（在 Claude 规则外），确认 Claude 出口为专属节点 IP，普通海外站仍按用户订阅规则分流。
3. **兜底验证**：导入一份没有 `MATCH` 规则的订阅，在「配置预览」中确认末尾自动补入了大陆直连（如缺失）与 `MATCH,Claude Guard`。
4. **防泄露与大陆体验验证**：
   - `https://browserleaks.com/dns`：仅出现海外 DoH（Cloudflare/Google 节点地区），无任何大陆运营商/国内 DNS；
   - `https://browserleaks.com/webrtc`：公网 IP 不泄露本机宽带 IP；
   - 国内网站（淘宝/B站/微信语音）正常直连且解析到国内 CDN。
