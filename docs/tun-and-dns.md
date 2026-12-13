# 网络架构原理：统一单出口、系统代理 + TUN 双开、DNS 防泄漏与浏览器分工

本方案适用于 **macOS** 与 **Windows 10/11**。本文重点解释**每一项核心配置「为什么要这么做」**，方便团队成员或新用户在照着部署时知其然、更知其所以然，避免误改关键参数导致隐蔽泄漏。

---

## 1. 为什么要做「宿主机统一单出口」？（取消单独的「宿主机出口」）

很多 Clash 配置习惯同时保留两个大组：「宿主机出口（兜底 `MATCH`）」和「Claude-Chrome 保护出口」。但长期实战中，**两套出口并存最大的隐患是「两边选线不一致」**：

- **不用账号管家、手动切节点时**：很容易只切了其中一个组、忘了切另一个组。
- **使用账号管家自动切号时**：账号管家切的是 `Claude-Chrome 保护出口`，如果另外还有一个独立的「宿主机出口」指在别的地区，就会产生以下真实风险：
  1. **OAuth / 浏览器回调串 IP**：登录授权或插件跳转若落到非 Chrome 进程或系统组件，会从另一个宿主机出口出去；
  2. **Claude Code 派生的子进程串 IP**：Claude Code 在终端里调用的 `git`、`curl`、`node`、Python、MCP Server 等子进程不受 `Claude.app` 进程规则覆盖，会走 `MATCH` 兜底出口；
  3. **DNS 解析出口与代理出口错位**：系统默认 DoH 若挂在旧的宿主机出口，解析地区和实际访问 IP 不在同一个出口。

**因此本方案采用「单出口集中控制」**：
- 彻底取消单独的 `宿主机出口`（旧配置中的残留引用也会由覆写脚本自动迁移）；
- 宿主机默认海外流量（`MATCH`）、默认与 Anthropic DoH DNS、Chrome、Claude 全部统一收敛到 **`Claude-Chrome 保护出口`**（Clash Party 自动置顶 **第 1 位**）；
- **`宿主机 Claude 门禁`**（`['Claude-Chrome 保护出口', 'REJECT']`）紧随其后排在 **第 2 位**，只控制 Anthropic/Claude 放行或熔断；
- 其他如 `Codex 出口`、`Gemini 出口`（以及可选的 `VM 保护出口` / `GitHub 出口`）保持原有顺序与独立性，按需使用即可。

> 这样一来，日常无论是手动使用还是配合 `claude-account-switcher`，你只需要关注一个总出口 `Claude-Chrome 保护出口`，彻底消除「两处选线不一致」的心智负担与串线风险。

---

## 2. 为什么必须「系统代理 + 虚拟网卡（TUN）」双开？

很多用户会问：「既然开了虚拟网卡（TUN）全局接管，为什么还要同时开系统代理（`127.0.0.1:7890`）？或者反过来，只开系统代理行不行？」

**答案是：两者各司其职、互为兜底，缺一不可。**

| 维度 | 系统代理 (`127.0.0.1:7890`) | 虚拟网卡 (`TUN / gvisor`) |
| :--- | :--- | :--- |
| **只开它够不够？** | **不够**：CLI 工具（`claude`、`curl`、`git`、`node`）、Electron 部分底层子进程、UDP 以及系统 53 端口 DNS 往往**不读系统代理**，会直接绕过 Clash 走本地宽带！ | **不够（配合严格防火墙时）**：系统防直连防火墙（Windows `ClaudeGuard-AntiDirect` / macOS LuLu）为了保证「Clash 崩溃即断网」，只放行 Chrome/Claude 连本机回环 `127.0.0.0/8`，封死所有公网目标 IP（含 TUN 虚拟网段）。如果关了系统代理，Chrome/Claude 试图直接连公网 IP 会被防火墙直接拦死！ |
| **核心职责** | 配合系统防火墙把 Chrome 与 Claude 死锁在本机 `127.0.0.1:7890` 上——只要 Clash 退出或崩溃，立刻断网，**宁断不直连** | 兜底接管一切不遵循系统代理的进程（`claude-code` CLI、终端、桌面后台子进程、原生流量），并用 `find-process-mode: strict` 精准做国内软件直连与 DNS 劫持 |
| **DNS 行为** | 浏览器把域名交给代理远端解析 | `dns-hijack: ['any:53']` + `Fake-IP` 把系统/终端所有 53 端口 DNS 统一收进 Mihomo，杜绝向本地宽带运营商发明文 DNS |

**一句话记住**：
- **系统代理 + 防火墙** = 锁死 Chrome 与 Claude 绝不直连（哪怕 Clash 崩了）；
- **TUN 虚拟网卡** = 补齐 CLI、子进程、DNS 与国内常用软件精准分流。

---

## 3. 关键 TUN 与内核参数：为什么要这么设？（对应 `clash/common/mihomo-tun-dns-baseline.yaml`）

| 参数 | 取值 | 为什么要这样配？ |
| :--- | :--- | :--- |
| `find-process-mode` | `strict` | **必须开启**。TUN 流量进入 Mihomo 时只有靠严格进程匹配，才能可靠识别 `Claude`、`chrome`、`firefox`、微信、腾讯会议等进程规则；若设为 `off` 或宽松模式，进程门禁与国内直连会漏命中 |
| `tun.stack` | `gvisor` | 在 Windows（Wintun）与 macOS（`utun`）上兼顾稳定性、隔离性与兼容性，不容易和宿主机系统协议栈打架（仅在极少数特殊网卡兼容异常时才考虑改 `mixed`） |
| `tun.auto-route` & `tun.auto-detect-interface` | `true` | 自动维护默认路由并跟踪当前物理网卡；笔记本在 Wi-Fi / 有线 / 热点间切换时不会断流或路由失灵 |
| `tun.dns-hijack` | `['any:53']` | 强行劫持任何发往 53 端口的明文 DNS 查询进入 Mihomo DNS 引擎，防止程序绕过系统代理偷查本地宽带 DNS |
| `ipv6` & `dns.ipv6` | `false` | 大量住宅/固定代理节点只代理 IPv4；关闭 IPv6 可彻底杜绝双栈环境下浏览器或系统绕过代理走本地公网 IPv6 直连 |
| **Windows 防火墙放行 `mihomo*.exe` 入站** | `Inbound Allow` | Windows Defender Firewall 默认可能拦截 TUN 虚拟网卡回到内核的入站包导致全网断流。本仓 `firewall/windows/scripts/enable_antidirect.ps1` 已内置 **Step 3.5** 自动放行所有 `mihomo*.exe` 入站，切勿手动删除该规则 |

---

## 4. Fake-IP DNS、防冲突网段、Sniffer 嗅探与国内防卡顿原理

### 4.1 为什么用 `enhanced-mode: fake-ip` 且网段必须是 `198.18.128.1/17`？
1. **Fake-IP 的作用**：在 TUN 模式下，应用发出的连接目标原本只是一个 IP；开启 Fake-IP 后，Mihomo 先返回一个虚拟内网地址，等连接进来再瞬间反查回原始域名，从而让所有 `DOMAIN-SUFFIX`（如 Claude 门禁、115+ 国内直连域名）100% 精准命中。
2. **为什么要错开 `198.18.1.0/27`**：
   - macOS（及可选 Windows）的离线防直连方案在 `/etc/hosts` 中写入了 `# BEGIN CLAUDE-GUARD` 陷阱区块，把 Anthropic/Claude 域名映射到保留地址 `198.18.1.1 ~ 198.18.1.25`；
   - 如果 Fake-IP 沿用默认的 `198.18.0.1/16`，就会与 `198.18.1.0/27` 冲突；
   - 因此强制把 `dns.fake-ip-range` 设为 **`198.18.128.1/17`**（`198.18.128.1` ~ `198.18.255.254`），与离线陷阱段 **0 重叠**。
3. **为什么 `use-hosts: false` & `use-system-hosts: false`**：
   - **Clash 正常运行时**：由 Mihomo 自己的 DNS 解析，忽略 `/etc/hosts` 里的陷阱地址，Claude 正常经保护出口访问；
   - **Clash 意外退出时**：系统回落读取 `/etc/hosts`，所有 Claude 域名立刻解析到不可达的 `198.18.1.x` / 黑洞 IPv6，实现离线防直连兜底。

### 4.2 为什么默认 DoH 与 Anthropic DoH 全部绑定 `#Claude-Chrome 保护出口`，同时国内域名分流？
- **防 DNS 泄漏 & 单出口一致**：`dns.nameserver` 与 6 个 Anthropic/Claude 域名的 `nameserver-policy` 均指向 `https://1.1.1.1/dns-query#Claude-Chrome 保护出口` 与 `1.0.0.1`，保证海外和 Claude 的 DNS 解析绝不走国内宽带运营商，也绝不走别的代理节点。
- **国内 115+ 域名分流**：微信、QQ、腾讯会议、飞书、钉钉、淘宝、京东、B 站、银行、高德、12306 等主流国内域名在 `nameserver-policy` 中指定 `223.5.5.5` / `119.29.29.29`，直连访问时能拿到最近的国内 CDN，不会绕海外变慢。
- **`default-nameserver` & `proxy-server-nameserver`**：用于启动阶段解析 DoH 服务器与你自己的机场/节点域名，走国内公共 DNS（`223.5.5.5` / `119.29.29.29`），避免「先有鸡还是先有蛋」的循环依赖。

### 4.3 为什么要开 TLS Sniffer（域名嗅探）？
- 开启 `parse-pure-ip: true`、`force-dns-mapping: true` 与 `TLS (443) override-destination: true` 后，即使某个客户端缓存了纯 IP 直连、或命中了 `/etc/hosts` 的 `198.18.1.x`，Mihomo 依然能从 TLS 握手的 SNI 字段里还原出真实域名，确保不会漏过 `宿主机 Claude 门禁`。

### 4.4 为什么要给微信和腾讯会议单独拦截公网 IPv6？
- 规则中前置了：
  - `AND,((IP-CIDR6,2000::/3,no-resolve),(PROCESS-NAME-REGEX,...wechat/weixin...)),REJECT`
  - `AND,((IP-CIDR6,2000::/3,no-resolve),(PROCESS-NAME-REGEX,...wemeet/tencentmeeting...)),REJECT`
- **原因**：许多国内宽带会给电脑下发公网 IPv6，而我们的 TUN 配置为了防泄漏关闭了 IPv6。微信发图/传文件、腾讯会议入会时如果先尝试连公网 IPv6，会傻等超时造成明显卡顿转圈；显式立即 `REJECT` 它们的公网 IPv6 后，客户端会毫秒级回退到 IPv4 直连，流畅不卡。

---

## 5. 为什么这样设计浏览器分工？（纯直连自用浏览器 vs Claude 专用浏览器）

宿主机统一单出口后，所有非国内白名单的默认海外流量都会走 `Claude-Chrome 保护出口`。为了兼顾**日常办公顺手**和**账号防封安全**，本方案明确划分浏览器职责：

1. **Firefox = 100% 纯直连自用浏览器（强烈推荐）**
   - 覆写脚本把 `firefox` / `firefox.exe` 的 `DIRECT` 规则放在了**最顶部第 1 条**；
   - 平时刷国内网站、登网银、进公司内网/办公后台、看国内视频，统一用 Firefox，完全不受代理节点切换、延迟波动或账号管家锁门禁影响；
   - ⚠️ **铁律：严禁在 Firefox 中打开、登录或测试任何 Claude / Anthropic 页面**（因为 Firefox 排在 Claude 门禁之前，会直接走本地宽带直连！）。
2. **Google Chrome = Claude 专用浏览器（建议设为系统默认浏览器）**
   - 规则排在 Claude 域名门禁与局域网直连之后，绑定到 `Claude-Chrome 保护出口`；
   - 访问 Claude 时先过 `宿主机 Claude 门禁`，访问其他海外网页时走 `Claude-Chrome 保护出口`（因此切号锁定门禁期间，Chrome 里的其他非 Claude 网页不会断网）；
   - 设为系统默认浏览器可避免桌面端 Claude OAuth 登录或外部链接误拉起直连浏览器；
   - 配合 `claude-account-switcher` 时，账号管家只针对 Chrome 按槽位隔离 Claude 插件、Claude IndexedDB 与 Claude 域 Cookie。
3. **macOS Safari / Windows Edge**
   - **macOS Safari**：覆写脚本显式把 Safari 放在 **Claude 门禁与局域网 `DIRECT` 之后**指向 `Claude-Chrome 保护出口`，既共享统一出口，又彻底封堵了旧规则把 Safari 放在门禁之前导致绕过 `REJECT` 的漏洞。
   - **Windows Edge**：无需特别绑定，自然走国内 115+ 域名 `DIRECT` + Claude 走门禁 + 其余海外 `MATCH` 走 `Claude-Chrome 保护出口`。

---

## 6. 进阶高可用：同一固定出口 IP 的「直连 + 中转前置」主备 `fallback`

如果你的某个固定海外出口节点（例如自建家宽/独享 VPS）平时用国内宽带直连延迟很低，但晚高峰偶尔会出现 15~40 秒跨境丢包超时，可以给它加一条经专线机场中转的 `dialer-proxy` 备线，并用 Mihomo 的 `type: fallback` 组自动容灾。

### 6.1 脱敏配置示例（写在自己的订阅或本地私有覆写中，勿提交公共仓库）

```yaml
proxies:
  - name: NodeA-Direct
    type: vless
    server: 203.0.113.10
    port: 443
    # ... 你的直连节点参数 ...
    udp: false

  - name: NodeA-Via-Relay
    type: vless
    server: 203.0.113.10       # 必须与 NodeA-Direct 指向完全相同的最终出口 IP！
    port: 443
    # ... 相同的节点参数 ...
    udp: false
    dialer-proxy: Relay-Select # 经你的中转机场前置组转发

proxy-groups:
  - name: NodeA-HA
    type: fallback
    proxies:
      - NodeA-Direct           # 优先直连
      - NodeA-Via-Relay        # 直连超时自动切中转，最终落地仍是 203.0.113.10
    url: https://www.gstatic.com/generate_204
    interval: 30
    timeout: 3000
    lazy: false
    empty-fallback: REJECT
```

然后把 `NodeA-HA` 放进 `Claude-Chrome 保护出口` 的候选列表即可（若配合 `claude-account-switcher`，在本地 `presets.json` 中把对应账号的 `clashGroup` 指向 `NodeA-HA`）。

### 6.2 为什么安全 & 必须遵守的两条红线

- **为什么不会串号**：`NodeA-Direct` 与 `NodeA-Via-Relay` 的差异只是前半段传输路径不同，最终到达 Anthropic/Claude 看到的**出口 IPv4 完全一致**；配合 `claude-account-switcher` 时，即便故障切换触发链路变更，账号管家在 1 秒内经 `7896` 复测确认出口 IP 不变后会自动无缝放行。
- ⚠️ **红线 1（严禁跨 IP 混组）**：**绝对不能**把不同出口 IP 的节点（例如家宽 A 和家宽 B）塞进同一个 `fallback` 组，否则主线一抖就会自动切到另一个 IP 造成同一账号跨 IP 串号。
- ⚠️ **红线 2（保留 `empty-fallback: REJECT`）**：主备两条路万一同时不可用，必须硬拦截 `REJECT`，绝不回落 `DIRECT` 或其他出口组。

---

## 7. 平台开启与验收核对

### Windows 10 / 11
1. 在 Clash Party 左侧打开 **虚拟网卡（TUN）** → UAC 弹窗点 **「是」**（软件以管理员重启生效）；
2. 确认左侧 **系统代理** 同时为开启状态，底部模式为 **规则模式（Rule）**；
3. 在 Clash Party → **覆写** 启用最新版 `clash/windows/host-claude-gate-override.js` 并**重载配置**，确认代理组 **第 1 位是 `Claude-Chrome 保护出口`、第 2 位是 `宿主机 Claude 门禁`**；
4. 若启用了防直连防火墙，运行 `firewall/windows/一键开启防直连.bat`（同步写入 `Allow Clash Core Inbound` 规则）；
5. 运行 `powershell -ExecutionPolicy Bypass -File clash\windows\verify_proxy.ps1` 核验：
   - `Mihomo` / `Wintun` 网卡为 `Up`；
   - `7896` 与 `7890` 实测出口 IPv4 **完全一致** 且地区非 `CN`；
   - `7896` IPv6 已阻断。

### macOS
1. 在 Clash Party 左侧打开 **虚拟网卡（TUN）** 并完成系统授权；
2. 同时开启 **系统代理** 与 **规则模式（Rule）**；
3. 在 Clash Party → **覆写** 启用最新版 `clash/macos/host-claude-gate-override.js` 并**重载配置**，确认代理组 **第 1 位是 `Claude-Chrome 保护出口`、第 2 位是 `宿主机 Claude 门禁`**；
4. 核验 `utun` 已建立，且 `socks5h://127.0.0.1:7896` 与 `http://127.0.0.1:7890` 实测出口 IPv4 **完全一致**、非 `CN`、IPv6 不通。
