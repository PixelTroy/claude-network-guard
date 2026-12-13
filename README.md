# Claude Network Guard

面向 **macOS** 与 **Windows 10/11** 的 Claude & Chrome 防封防泄漏网络基座（基于 Clash Party / Mihomo + 原生防火墙双保险）。

> **设计原则**：本仓库只包含**通用、脱敏的网络分流规则、门禁策略、出口探针与防直连防火墙脚本**，不含任何私人订阅链接、节点密码或私人 IP。单账号同事可直接独立部署；需要多号切换时，可与配套的 `claude-account-switcher` 仓库无缝对接。

---

## 核心防护能力

1. **宿主机统一单出口（集中控制，零 `DIRECT`）**：取消容易选错或漏同步的单独「宿主机出口」，将全宿主机默认海外流量（`MATCH`）、默认 DoH DNS、Chrome 与 Claude 全部统一收敛到 **`Claude-Chrome 保护出口`**，自动剥离所有 `DIRECT` / 本地直连选项、设置 `empty-fallback: REJECT`，并在 Clash Party 界面自动置顶为 **第 1 位**。
2. **宿主机 Claude 熔断门禁（第 2 位）**：Anthropic / Claude 域名、IP 段及 Claude Desktop / Claude Code CLI 进程强制经过 **`宿主机 Claude 门禁`**（`Claude-Chrome 保护出口` / `REJECT`，自动排在 Clash Party **第 2 位**）。切号或检测到线路漂移时仅熔断 Anthropic/Claude，Chrome 的其他网页与国内直连不受影响。
3. **内置浏览器分工（推荐日常用法）**：
   - **Firefox（纯直连自用浏览器）**：规则第 1 条内置 `DIRECT`，建议日常访问国内网站、网银、办公后台、内网系统统一用 Firefox，完全不受代理切换或门禁开关影响；⚠️ **红线：严禁在 Firefox 中打开或登录 Claude**。
   - **Google Chrome（Claude 专用浏览器）**：进程规则绑定 `Claude-Chrome 保护出口`（访问 Claude 域名先过 `宿主机 Claude 门禁`），专用于 Claude 网页版 / OAuth 授权与海外访问；建议设为系统默认浏览器，防止登录回调误跳到直连浏览器。
   - **macOS Safari / Windows Edge**：macOS 显式将 Safari 放在 Claude 门禁与局域网直连规则之后指向 `Claude-Chrome 保护出口`（杜绝绕过门禁）；Windows Edge 自然遵循国内域名直连 + 其余海外 `MATCH` 走 `Claude-Chrome 保护出口`。
4. **系统代理 + TUN 虚拟网卡双开 & Fake-IP DNS 防泄漏**：内置 `find-process-mode: strict`、`tun`（`gvisor` / `auto-route` / `dns-hijack: any:53`）、全局关闭 IPv6、`fake-ip-range: 198.18.128.1/17`（避开 `hosts` 离线陷阱段）、默认与 Anthropic DoH 统一绑定 `#Claude-Chrome 保护出口`、TLS Sniffer 嗅探、国内 115+ 域名与常用软件直连，以及微信/腾讯会议公网 IPv6 拦截防卡顿（详细原理见 [docs/tun-and-dns.md](docs/tun-and-dns.md)）。
5. **本地只读出口探针（`127.0.0.1:7896`）**：独立 SOCKS5 监听（`sub-rules: host-claude-egress`），纯本地实测 `Claude-Chrome 保护出口` 的真实出站 IPv4、地区及 IPv6 阻断状态，全程 **0 远端 Anthropic 请求**；Windows 自检脚本同时核验 `7890` 与 `7896` 出口 IP 一致。
6. **系统防火墙防直连双保险**：
   - **Windows 10/11**：使用系统自带 Windows Defender Firewall（规则组 `ClaudeGuard-AntiDirect`），仅允许 Chrome 与 Claude 连接本机代理（`127.0.0.0/8`）与局域网，封死全部公网 IPv4/IPv6 与 QUIC/WebRTC 直连；附带开机/定时自动同步计划任务，防止 Claude 自动更新换路径失效。
   - **macOS**：配合 LuLu 出站规则 + `/etc/hosts` 离线陷阱区块，实现同等「宁断不直连」效果。

---

## 为什么要这样配置？（设计原理速览）

| 关键配置 | 为什么要这样做？ | 如果不这样配会有什么问题？ |
| :--- | :--- | :--- |
| **统一单出口**（取消「宿主机出口」，全并入 `Claude-Chrome 保护出口` 并置顶第 1 位） | 整个宿主机只需要管一个海外出口，和账号管家联动切换，绝不会两边选线不一致 | 宿主机默认出口与 Claude 出口不同步时，OAuth 回调、Claude Code 派生的 CLI/MCP/curl 子进程、或系统 DNS 会从另一个 IP 出去，造成同一账号瞬间双 IP 串线 |
| **系统代理 + TUN 虚拟网卡双开** | **系统代理**配合防直连防火墙（只放行 `127.0.0.0/8`）保证 Clash 退出即断网；**TUN** 接管不读系统代理的 CLI、子进程、UDP 与系统 53 端口 DNS | 只开系统代理：CLI/终端/子进程和系统 DNS 会绕过代理直连本地宽带；只开 TUN 不开系统代理：防直连防火墙会直接拦死 Chrome/Claude 出网 |
| **Fake-IP（`198.18.128.1/17`）+ DoH 绑定保护出口 + 国内 DNS 分流** | 错开 `/etc/hosts` 的 `198.18.1.0/27` 离线陷阱；海外与 Anthropic 的 DNS 经保护出口 DoH 解析；115+ 国内域名走 `223.5.5.5` / `119.29.29.29` | 沿用默认 `198.18.0.1/16` 会与离线 hosts 冲突；不绑定 DoH 会泄露本地宽带 DNS 或解析地区不符；不分流国内 DNS 会导致国内网站慢或 CDN 绕远 |
| **全局 `ipv6: false` + 微信/腾讯会议禁公网 IPv6** | 很多海外节点仅代理 IPv4，禁 IPv6 杜绝双栈旁路直连；同时拦截微信/腾讯会议的 `2000::/3` 防止宽带 IPv6 环境下发图/开会转圈 | 浏览器或系统优先走 IPv6 时可能直接暴露本地公网 IPv6；微信/腾讯会议在「系统有 IPv6 但 TUN 禁 IPv6」时会卡顿超时 |
| **TLS Sniffer 域名嗅探** | 即便进程直接连 IP 或触发了 hosts 离线地址，也能从 TLS 握手里还原真实域名再走门禁规则 | 纯 IP 连接可能绕过 `DOMAIN-SUFFIX` 域名门禁规则 |
| **Firefox 纯直连 + Chrome 专用 Claude** | 日常国内办公/网银用 Firefox 完全不受代理切换干扰；Chrome 专用于 Claude 且由账号管家按槽位隔离插件与 Cookie | 所有事混在同一个 Chrome 里：切号锁门禁或重开 Chrome 会打断国内办公，或者为了逛国内站频繁手动切节点导致误伤 Claude |
| **零 `DIRECT` + `empty-fallback: REJECT` + 7896 探针** | 订阅刷新或节点失效时自动熔断而非回落直连；`7896` 专测保护出口，0 Anthropic 请求即可验证真出口 | 节点掉线静默回落 `DIRECT` 极易触发风控；直接请求 Anthropic 测连通性又会留下无意义的跨 IP 记录 |

> 更完整的 TUN 参数拆解、DNS 分流与排障说明见 **[docs/tun-and-dns.md](docs/tun-and-dns.md)**。

---

## 目录结构

```text
claude-network-guard/
├── README.md
├── config.example.json                       # 可选策略组自定义模板（脱敏）
├── docs/
│   ├── contract.md                           # 暴露给 claude-account-switcher 的标准接口契约
│   └── tun-and-dns.md                        # TUN + 系统代理双开与 Fake-IP DNS 防泄漏说明
├── clash/
│   ├── common/
│   │   └── mihomo-tun-dns-baseline.yaml      # Mihomo TUN + DNS + Sniffer 完整基线配置模板
│   ├── macos/
│   │   └── host-claude-gate-override.js      # macOS Clash Party 通用覆写（含 TUN/DNS/门禁/国内直连）
│   └── windows/
│       ├── host-claude-gate-override.js      # Windows Clash Party 通用覆写（含 TUN/DNS/门禁/国内直连）
│       └── verify_proxy.ps1                  # Windows 代理、TUN 与 7896 探针一键核验脚本
└── firewall/
    ├── windows/
    │   ├── README.md                         # Windows 防直连套件说明
    │   ├── 一键开启防直连.bat
    │   ├── 一键实测防直连.bat
    │   ├── 一键关闭恢复.bat
    │   └── scripts/
    │       ├── enable_antidirect.ps1
    │       ├── verify_antidirect.ps1
    │       └── disable_antidirect.ps1
    └── macos/
        ├── README.md                         # macOS LuLu + /etc/hosts 双保险配置指南
        └── hosts-claude-guard.example        # /etc/hosts 离线兜底模板
```

---

## 快速部署（通用指南）

### Windows 10 / 11

1. **安装并导入你自己的 Clash Party 订阅**
   - 保持左侧 **系统代理（`127.0.0.1:7890`）** 与 **虚拟网卡（TUN）** 同时开启（开 TUN 会弹出 UAC 管理员授权，点「是」），底部代理模式设为 **规则模式（Rule）**；
   - 如需配合 `claude-account-switcher` 自动切节点，建议同时在 Clash Party 设置里开启 **MCP 服务**。
2. **加载 Clash Party 门禁覆写脚本**
   - 在 Clash Party → **覆写** → 新建（或更新）JavaScript 覆写，粘贴 `clash/windows/host-claude-gate-override.js` 的内容并启用，随后在 Clash Party 内**重载/刷新配置**；
   - 到 **代理组** 页面确认顶部排序：**第 1 位为 `Claude-Chrome 保护出口`，第 2 位为 `宿主机 Claude 门禁`**（不再出现旧版单独的「宿主机出口」）；
   - 为 `Claude-Chrome 保护出口` 选择你的固定海外家宽节点（不要选直连或频繁漂移的自动测速组；若同一出口 IP 有直连 + 中转前置双链路，可按 [docs/tun-and-dns.md §6](docs/tun-and-dns.md) 建**单 IP 专属 `fallback` 主备组**），确认 `宿主机 Claude 门禁` 指向 `Claude-Chrome 保护出口`。
3. **浏览器分工设置（推荐）**
   - 将 **Google Chrome** 设为系统默认浏览器，专用于 Claude 网页/OAuth 与海外站点；
   - 安装 **Firefox** 作为日常纯直连自用浏览器（访问国内网站、网银、公司内网），**切勿在 Firefox 打开或登录 Claude**。
4. **开启 Windows 防直连防火墙并验收（推荐）**
   - 进入 `firewall/windows/`，双击 `一键开启防直连.bat`（弹窗点「是」授权管理员）；
   - 双击 `一键实测防直连.bat` 核验所有规则为 `[OK]`；
   - 运行 `powershell -ExecutionPolicy Bypass -File clash\windows\verify_proxy.ps1`，确认 `7896` 与 `7890` 实测出口 IPv4 **完全一致**、地区非 `CN`、且 IPv6 已阻断。

### macOS

1. 在 Clash Party 左侧同时开启 **系统代理** 与 **虚拟网卡（TUN）**（完成系统授权），底部设为 **规则模式（Rule）**；如需联动账号管家，同步开启 Clash Party **MCP 服务**；
2. 在 Clash Party → **覆写** 加载 `clash/macos/host-claude-gate-override.js` 并启用、重载配置，确认代理组 **第 1 位为 `Claude-Chrome 保护出口`，第 2 位为 `宿主机 Claude 门禁`**，并将 `Claude-Chrome 保护出口` 绑定到固定海外节点；
3. 浏览器分工同上：**Chrome** 设为默认浏览器专用于 Claude，**Firefox** 用于纯直连日常国内/办公访问（不碰 Claude）；
4. 按 `firewall/macos/README.md` 配置 LuLu 防直连规则与 `/etc/hosts` 离线兜底，并用 `curl -4 --proxy socks5h://127.0.0.1:7896 https://www.cloudflare.com/cdn-cgi/trace` 与 `curl -4 --proxy http://127.0.0.1:7890 https://www.cloudflare.com/cdn-cgi/trace` 核验两者出口 IP 一致。

---

## 与 `claude-account-switcher` 对接

完成以上部署后，本机即满足 [docs/contract.md](docs/contract.md) 定义的 4 项标准契约，可直接安装并运行 `claude-account-switcher`（详见 `claude-account-switcher/README.md` 中的配套日常用法），无需再手改 Clash 规则或防火墙。
