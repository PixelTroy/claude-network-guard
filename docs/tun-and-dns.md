# TUN 虚拟网卡 + 系统代理双开与 DNS 防泄漏原理

本方案在 macOS 与 Windows 上均推荐 **「系统代理（`127.0.0.1:7890`）+ 虚拟网卡（TUN）」双开模式**，二者各司其职、互为兜底：

---

## 1. 为什么需要「系统代理 + TUN」双开？

| 维度 | 系统代理 (`127.0.0.1:7890`) | 虚拟网卡 (`TUN / gvisor`) |
| :--- | :--- | :--- |
| **Chrome & Claude 防直连严格锁定** | 配合 Windows Defender Firewall（`ClaudeGuard-AntiDirect`）或 macOS LuLu，只放行 `127.0.0.0/8`、封锁全部公网出站；Clash 崩溃即断网 | 负责接管不读系统代理的进程（如 `claude-code` CLI、终端工具、桌面子进程、原生 UDP） |
| **进程级精准分流（国内直连）** | 仅覆盖遵循系统代理的 HTTP/HTTPS 流量 | 配合 `find-process-mode: strict`，让微信、腾讯会议、飞书、钉钉、QQ、网盘、Firefox 精准直连，同时对微信/腾讯会议精准拦截公网 IPv6 (`2000::/3`) 避免发图转圈 |
| **DNS 劫持与防泄漏** | Chrome/Claude 通过代理远端解析 | `dns-hijack: [any:53]` + `enhanced-mode: fake-ip` 统一接管系统 DNS，杜绝 CLI / 应用绕过代理向本地运营商发明文 DNS |

---

## 2. 关键 TUN 参数说明（详见 `clash/common/mihomo-tun-dns-baseline.yaml`）

- **`find-process-mode: strict`**：必须开启，否则 TUN 侧的 `PROCESS-NAME` / `PROCESS-PATH-REGEX`（包括 Claude 门禁、Chrome 保护出口、微信直连与 IPv6 拦截）无法可靠匹配。
- **`tun.stack: gvisor`**：在 Windows（Wintun）与 macOS（`utun`）上兼顾稳定性与兼容性；如遇个别环境兼容性问题可改用 `mixed`。
- **`tun.auto-route: true` & `tun.auto-detect-interface: true`**：自动接管默认路由与物理出口网卡，避免 Wi-Fi / 有线切换断流。
- **`tun.dns-hijack: ['any:53']`**：劫持本机 53 端口 DNS 查询进入 Mihomo DNS 引擎。
- **Windows 防火墙配合（关键！）**：
  - `firewall/windows/scripts/enable_antidirect.ps1` 已内置 **Step 3.5**，自动为所有 `mihomo*.exe` 创建 **Inbound Allow** 防火墙规则，防止 Windows Defender Firewall 误拦截 TUN 入站包导致整个虚拟网卡断流！

---

## 3. Fake-IP 网段防冲突 & Anthropic DNS 绑定

1. **Fake-IP 网段错开 `198.18.1.0/27`**：
   - `/etc/hosts` 中的 `# BEGIN CLAUDE-GUARD` 离线陷阱使用 `198.18.1.1..25`；
   - 因此 Mihomo 的 `dns.fake-ip-range` 强制设为 **`198.18.128.1/17`**（`198.18.128.1` ~ `198.18.255.254`），与 `198.18.1.0/27` 零重叠！
2. **Anthropic DNS 强制绑定保护出口**：
   - 在 `dns.nameserver-policy` 中，6 个 Anthropic/Claude 域名（`+.claude.ai`、`+.claude.com`、`+.claude.app`、`+.anthropic.com`、`+.claudeusercontent.com`、`+.claudemcpcontent.com`）的 DoH 查询强制指定 `#Claude-Chrome 保护出口`，确保连 DNS 解析出口也与账号绑定 IP 一致，绝不走本地国内 DNS 或其他代理节点。
3. **国内主流域名 DNS 分流**：
   - 微信、QQ、腾讯会议、飞书、钉钉、淘宝、京东、B 站、百度等 115+ 国内域名走 `223.5.5.5` / `119.29.29.29`，保证国内直连访问速度与 CDN 就近解析。
4. **微信 & 腾讯会议防卡顿（拦截公网 IPv6）**：
   - 规则中前置 `AND,((IP-CIDR6,2000::/3,no-resolve),(PROCESS-NAME-REGEX,...)),REJECT`，防止宽带开启 IPv6 但 TUN 禁 IPv6 时微信发图/腾讯会议转圈卡顿。

---

## 4. 平台开启步骤核对

- **Windows 10 / 11**：
  1. 在 Clash Party 左侧打开 **虚拟网卡（TUN）** → UAC 弹窗点 **「是」**（软件以管理员重启生效）；
  2. 确认左侧 **系统代理** 同时为开启状态，底部模式为 **规则模式（Rule）**；
  3. 若启用了防直连防火墙，运行 `firewall/windows/一键开启防直连.bat`（会同步写入 `Allow Clash Core Inbound` 规则）；
  4. 运行 `clash/windows/verify_proxy.ps1` 核验 `Mihomo` / `Wintun` 网卡为 `Up` 且 `7896` 实测 IPv4 正常、IPv6 已阻断。
- **macOS**：
  1. 在 Clash Party 左侧打开 **虚拟网卡（TUN）** 并完成系统授权；
  2. 同时开启 **系统代理** 与 **规则模式（Rule）**；
  3. 核验 `utun` 已建立，且 `socks5h://127.0.0.1:7896` 实测出口 IPv4 正常、IPv6 不通。
