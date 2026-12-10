# Network Guard ↔ Account Switcher 接口契约

本文件定义 `claude-network-guard` 对外暴露的 4 项标准契约。只要目标机器（macOS 或 Windows）满足以下 4 项，`claude-account-switcher` 即可直接对接并实现零跨 IP 切号与后台防漂移熔断，无需耦合任何订阅细节。

---

## 1. 保护出口策略组（Protected Exit Selector / 宿主机统一单出口）

- **标准组名**：`Claude-Chrome 保护出口`（类型：`select`）
- **界面排序**：在 `proxy-groups` 与 `GLOBAL.proxies` 中均置顶为 **第 1 位**（取消旧版单独的 `宿主机出口`，避免两边选线不一致）
- **不变式**：
  - 选项列表中**绝不包含** `DIRECT`、`🎯 本地直连` 等直连策略；
  - 设置 `empty-fallback: REJECT`；
  - 宿主机默认海外兜底规则（`MATCH`）、默认与 Anthropic DoH DNS、Google Chrome（及 macOS Safari）的非 Anthropic 通用流量均统一命中本组，因此熔断 Claude 时不会打断浏览器中的其他网页，且宿主机默认代理 `7890` 与探针 `7896` 始终共享同一出口。

## 2. 宿主机熔断门禁策略组（Host Kill-Switch Gate）

- **标准组名**：`宿主机 Claude 门禁`（类型：`select`）
- **界面排序**：在 `proxy-groups` 与 `GLOBAL.proxies` 中均固定为 **第 2 位**（紧邻 `Claude-Chrome 保护出口`）
- **固定选项**：`['Claude-Chrome 保护出口', 'REJECT']`
- **不变式**：
  - 放行态：`now == "Claude-Chrome 保护出口"`；
  - 熔断态：`now == "REJECT"`；
  - 所有 Anthropic / Claude 域名（`claude.ai`、`claude.com`、`claude.app`、`anthropic.com`、`claudeusercontent.com`、`claudemcpcontent.com`）、IP 段（`160.79.104.0/23`、`198.18.1.0/27`）以及 Claude Desktop / Claude Code CLI 进程均强制指向本组；
  - IPv6 陷阱段 `fd7a:115c:a1de:1::/64` 直接 `REJECT`。

## 3. 本地只读出口探针监听（Local Egress Probe Listener）

- **监听地址**：`127.0.0.1:7896`（SOCKS5，`udp: false`）
- **监听器名称**：`host-claude-probe-7896`
- **绑定子规则**：`sub-rules['host-claude-egress']`
  - Anthropic 域名与 `160.79.104.0/23` → `宿主机 Claude 门禁`
  - `MATCH` → `Claude-Chrome 保护出口`
- **用途**：上层 switcher 通过 `socks5h://127.0.0.1:7896` 访问 `https://www.cloudflare.com/cdn-cgi/trace`（兜底 `1.1.1.1/cdn-cgi/trace` / `api.ipify.org`）和 `https://api6.ipify.org`，以 **0 Anthropic 请求** 精准验证真实出站 IPv4、地区与 IPv6 阻断状态；常态放行下，`127.0.0.1:7890` 与 `127.0.0.1:7896` 的实测出站 IPv4 应完全一致。

## 4. TUN、DNS、浏览器分工与防直连双保险（详见 `docs/tun-and-dns.md`）

- **TUN + DNS 基线**：
  - `find-process-mode: strict`、`tun`（`gvisor` + `auto-route: true` + `dns-hijack: [any:53]`）、`ipv6: false`；
  - `dns.enhanced-mode: fake-ip`、`dns.fake-ip-range: 198.18.128.1/17`、`use-hosts: false`；默认 DoH 与 Anthropic 6 个域名 DoH 均统一绑定 `#Claude-Chrome 保护出口`；
- **浏览器规则顺序不变式**：
  - **Firefox**（`firefox` / `firefox.exe`）位于规则最顶部指向 `DIRECT`，作为纯直连日常自用浏览器（严禁打开 Claude）；
  - **Claude 域名/IP 门禁与局域网 `DIRECT`** 必须位于 `Chrome` 与 `macOS Safari` 进程规则之前，防止浏览器通用规则抢跑绕过 `宿主机 Claude 门禁`；
- **Clash Party MCP（推荐开启）**：
  - `mihomo-party/config.yaml` 中的 `mcpEnabled: true`、`mcpPort`（默认 `28765`）、`mcpToken`；
  - Switcher 优先通过 MCP `mihomoChangeProxy` 切策略组（UI 实时刷新高亮），失败回落 Mihomo 底层 IPC（macOS Unix Socket / Windows Named Pipe）。
- **防直连防火墙健康检查锚点**：
  - **Windows**：
    - Windows Defender Firewall 服务 `MpsSvc` 运行且 Domain/Private/Public 均启用；
    - 防火墙规则组 `ClaudeGuard-AntiDirect` 包含 Chrome 与 Claude 的 Outbound Block 公网规则（以及 Mihomo `mihomo*.exe` 的 Inbound Allow 规则）；
    - 计划任务 `ClaudeGuard-AntiDirect-AutoSync`（自动跟随 Claude 更新刷新路径）；
    - 系统代理指向 `127.0.0.1:7890`（注册表 `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`）。
  - **macOS**：
    - LuLu 运行且启用，对 `Claude.app` 与 `Google Chrome.app` 配置外网 `*` 阻断；
    - `/etc/hosts` 包含 `# BEGIN CLAUDE-GUARD` ~ `# END CLAUDE-GUARD` 的 `198.18.1.x` 离线兜底条目。
- **VM 隔离兼容（如存在）**：
  - 若宿主机同时存在 `VM 保护出口`、`VM Claude 门禁`、`127.0.0.1:7895`（`vm-egress`），所有门禁脚本与 switcher 关连接操作必须**原样保留并严格跳过 VM 连接**。
