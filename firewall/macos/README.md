# macOS 防直连双保险配置指南（LuLu + `/etc/hosts`）

在 macOS 上，配合 Clash Party 的「宿主机 Claude 门禁」，推荐叠加以下两层防直连兜底，确保即便 Clash Party 意外退出或崩溃，Chrome 与 Claude 也绝不走本地宽带直连：

## 1. LuLu 出站防火墙（开源免费）

1. 安装 [Objective-See LuLu](https://objective-see.org/products/lulu.html) 并启用全局拦截；
2. 为以下两个应用添加出站规则：
   - `/Applications/Claude.app`：
     - **Allow** `127.0.0.1`（或本地回环端口）
     - **Block** `*`（封锁全部公网外连）
   - `/Applications/Google Chrome.app`：
     - **Allow** `127.0.0.1`
     - **Block** `*`
3. 务必保持 Clash Party 的 **系统代理** 开启（让 Chrome / Claude 经 `127.0.0.1:<mixed-port>` 进入 Clash）。

## 2. `/etc/hosts` 离线陷阱兜底

将 `hosts-claude-guard.example` 中的 `# BEGIN CLAUDE-GUARD` ~ `# END CLAUDE-GUARD` 区块追加到 `/etc/hosts`：
- 原理：将 Anthropic / Claude 相关域名指向保留地址 `198.18.1.x` 与黑洞 IPv6 `fd7a:115c:a1de:1::x`；
- Clash 运行时，`host-claude-gate-override.js` 中的 `IP-CIDR,198.18.1.0/27,宿主机 Claude 门禁,no-resolve` 与 TLS Sniffer 会将其安全路由至保护出口（且 Fake-IP 段已避开至 `198.18.128.1/17`）；
- Clash 退出时，解析结果落入本地不可达保留段，直接阻断直连泄漏。
