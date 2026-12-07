# Claude Network Guard

面向 **macOS** 与 **Windows 10/11** 的 Claude & Chrome 防封防泄漏网络基座（基于 Clash Party / Mihomo + 原生防火墙双保险）。

> **设计原则**：本仓库只包含**通用、脱敏的网络分流规则、门禁策略、出口探针与防直连防火墙脚本**，不含任何私人订阅链接、节点密码或私人 IP。单账号同事可直接独立部署；需要多号切换时，可与配套的 `claude-account-switcher` 仓库无缝对接。

---

## 核心防护能力

1. **独立保护出口（零 `DIRECT`）**：Chrome 与 Claude 走独立固定代理策略组 `Claude-Chrome 保护出口`，自动剥离所有 `DIRECT` / 本地直连选项，并设 `empty-fallback: REJECT`。
2. **宿主机 Claude 熔断门禁**：Anthropic / Claude 域名、IP 段及 Claude Desktop / Claude Code CLI 进程强制经过 `宿主机 Claude 门禁`（`Claude-Chrome 保护出口` / `REJECT`）。熔断时仅阻断 Anthropic 流量，Chrome 的其他网页不受影响。
3. **本地只读出口探针（`127.0.0.1:7896`）**：独立 SOCKS5 监听（`sub-rules: host-claude-egress`），用于纯本地实测 `Claude-Chrome 保护出口` 的真实出站 IPv4、地区及 IPv6 阻断状态，全程 **0 远端 Anthropic 请求**。
4. **TUN 虚拟网卡 + Fake-IP DNS 防泄漏 + 国内直连**：内置 `find-process-mode: strict`、`tun`（`gvisor` / `auto-route` / `dns-hijack: any:53`）、`fake-ip-range: 198.18.128.1/17`（避开 `hosts` 陷阱段）、Anthropic 域名 DoH 强制绑定 `#Claude-Chrome 保护出口`、国内 115+ 域名与常用软件直连，以及微信/腾讯会议公网 IPv6 拦截防卡顿（详见 [docs/tun-and-dns.md](docs/tun-and-dns.md)）。
5. **系统防火墙防直连双保险**：
   - **Windows 10/11**：使用系统自带 Windows Defender Firewall（规则组 `ClaudeGuard-AntiDirect`），仅允许 Chrome 与 Claude 连接本机代理（`127.0.0.0/8`）与局域网，封死全部公网 IPv4/IPv6 与 QUIC/WebRTC 直连；附带开机/定时自动同步计划任务，防止 Claude 自动更新换路径失效。
   - **macOS**：配合 LuLu 出站规则 + `/etc/hosts` 离线陷阱区块，实现同等“宁断不直连”效果。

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

## 快速部署（同事通用指南）

### Windows 10 / 11

1. **安装并导入你自己的 Clash Party 订阅**
   - 保持左侧 **系统代理（`127.0.0.1:7890`）** 与 **虚拟网卡（TUN）** 开启，代理模式设为 **规则模式（Rule）**。
2. **加载 Clash Party 门禁覆写脚本**
   - 在 Clash Party → **覆写** → 新建 JavaScript 覆写，粘贴 `clash/windows/host-claude-gate-override.js` 的内容并启用；
   - 到 **代理组** 页面，为 `Claude-Chrome 保护出口` 选择你的固定海外家宽节点（不要选直连或频繁漂移的自动测速组），确认 `宿主机 Claude 门禁` 指向 `Claude-Chrome 保护出口`。
3. **开启 Windows 防直连防火墙（推荐）**
   - 进入 `firewall/windows/`，双击 `一键开启防直连.bat`（弹窗点「是」授权管理员）；
   - 双击 `一键实测防直连.bat` 核验所有规则为 `[OK]`；
   - 运行 `powershell -ExecutionPolicy Bypass -File clash\windows\verify_proxy.ps1` 验证 `7890`、`7896` 实测出口 IP 与 IPv6 阻断。

### macOS

1. 在 Clash Party → **覆写** 加载 `clash/macos/host-claude-gate-override.js` 并启用；
2. 在 **代理组** 中将 `Claude-Chrome 保护出口` 绑定到你的固定海外出口节点；
3. 按 `firewall/macos/README.md` 配置 LuLu 防直连规则与 `/etc/hosts` 离线兜底。

---

## 与 `claude-account-switcher` 对接

完成以上部署后，本机即满足 [docs/contract.md](docs/contract.md) 定义的 4 项标准契约，可直接安装并运行 `claude-account-switcher`，无需再手改 Clash 规则或防火墙。
