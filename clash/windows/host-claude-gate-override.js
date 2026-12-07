// Claude Network Guard — Clash Party JavaScript Override (Windows 10 / 11)
// Generic & sanitized: works with ANY Clash subscription without hardcoding personal node names.
//
// Guarantees:
// 1. Disables IPv6 globally & avoids Fake-IP collision with hosts trap range (198.18.1.0/27).
// 2. Ensures 'Claude-Chrome 保护出口' (zero DIRECT, empty-fallback: REJECT) &
//    '宿主机 Claude 门禁' (['Claude-Chrome 保护出口', 'REJECT']) exist.
// 3. Routes all Anthropic/Claude domains, CIDRs, and Windows Claude Desktop (MSIX + Squirrel) /
//    Claude Code CLI processes through '宿主机 Claude 门禁', while keeping non-Claude Chrome
//    traffic on 'Claude-Chrome 保护出口'.
// 4. Adds isolated local SOCKS5 probe listener 127.0.0.1:7896 (sub-rule 'host-claude-egress').
function main(config) {
  const EXIT_GROUP = 'Claude-Chrome 保护出口';
  const GATE_GROUP = '宿主机 Claude 门禁';
  const PROBE_PORT = 7896;

  // 1. Disable IPv6 + align Fake-IP range + enable TLS SNI sniffer
  config['ipv6'] = false;
  if (!config['dns'] || typeof config['dns'] !== 'object') {
    config['dns'] = {};
  }
  config['dns']['ipv6'] = false;
  config['dns']['fake-ip-range'] = '198.18.128.1/17';

  if (!config['sniffer'] || typeof config['sniffer'] !== 'object') {
    config['sniffer'] = {};
  }
  config['sniffer']['enable'] = true;
  config['sniffer']['parse-pure-ip'] = true;
  config['sniffer']['force-dns-mapping'] = true;
  if (!config['sniffer']['sniff'] || typeof config['sniffer']['sniff'] !== 'object') {
    config['sniffer']['sniff'] = {};
  }
  config['sniffer']['sniff']['TLS'] = Object.assign({}, config['sniffer']['sniff']['TLS'] || {}, {
    ports: [443],
    'override-destination': true
  });

  // 2. Deduplicate existing proxy-groups while preserving user's own subscription groups
  const rawGroups = Array.isArray(config['proxy-groups']) ? config['proxy-groups'] : [];
  const seenNames = new Set();
  const groups = [];
  for (const g of rawGroups) {
    if (!g || !g.name || seenNames.has(g.name)) continue;
    seenNames.add(g.name);
    groups.push(g);
  }

  const allProxies = Array.isArray(config['proxies']) ? config['proxies'] : [];
  const validProxyNames = allProxies.map(p => p && p.name).filter(Boolean);
  const directTokens = new Set(['DIRECT', '🎯 本地直连', '🎯 全球直连']);

  // Pick clean candidate choices from user's primary selector (or all proxies as fallback)
  const primaryCandidateNames = ['宿主机出口', '🔰 节点选择', 'Proxy', 'PROXY', '节点选择'];
  const primary = groups.find(g => primaryCandidateNames.includes(g.name) && Array.isArray(g.proxies));
  const baseChoices = (primary ? primary.proxies : validProxyNames).filter(
    n => n && !directTokens.has(n) && n !== 'REJECT' && n !== 'REJECT-DROP' && n !== EXIT_GROUP && n !== GATE_GROUP
  );

  // Ensure 'Claude-Chrome 保护出口' exists and strips all DIRECT options
  let exitGroup = groups.find(g => g.name === EXIT_GROUP);
  if (!exitGroup) {
    exitGroup = {
      name: EXIT_GROUP,
      type: 'select',
      proxies: baseChoices.length ? [...baseChoices] : ['REJECT'],
      'empty-fallback': 'REJECT'
    };
    groups.unshift(exitGroup);
  } else {
    if (Array.isArray(exitGroup.proxies)) {
      exitGroup.proxies = exitGroup.proxies.filter(n => n && !directTokens.has(n));
    }
    if (!Array.isArray(exitGroup.proxies) || exitGroup.proxies.length === 0) {
      exitGroup.proxies = baseChoices.length ? [...baseChoices] : ['REJECT'];
    }
    exitGroup['empty-fallback'] = 'REJECT';
  }

  // Ensure '宿主机 Claude 门禁' kill-switch exists right after 'Claude-Chrome 保护出口'
  const gateGroupObj = {
    name: GATE_GROUP,
    type: 'select',
    proxies: [EXIT_GROUP, 'REJECT'],
    'empty-fallback': 'REJECT'
  };
  const existingGateIdx = groups.findIndex(g => g.name === GATE_GROUP);
  if (existingGateIdx >= 0) {
    groups[existingGateIdx] = gateGroupObj;
  } else {
    const exitIdx = groups.findIndex(g => g.name === EXIT_GROUP);
    groups.splice(exitIdx >= 0 ? exitIdx + 1 : 0, 0, gateGroupObj);
  }

  // Strip DIRECT from well-known protected AI selectors if present
  const noDirectGroups = new Set([EXIT_GROUP, '宿主机出口', 'Codex 出口', 'Gemini 出口']);
  for (const g of groups) {
    if (g.name !== 'GLOBAL') {
      g['empty-fallback'] = 'REJECT';
    }
    if (noDirectGroups.has(g.name) && Array.isArray(g.proxies)) {
      g.proxies = g.proxies.filter(n => n && !directTokens.has(n));
    }
  }
  config['proxy-groups'] = groups;

  // 3. Inject hardened Windows Claude Gate & Chrome routing rules at the top (deduplicated)
  const managedPrefixRules = [
    `DOMAIN-SUFFIX,claude.ai,${GATE_GROUP}`,
    `DOMAIN-SUFFIX,claude.com,${GATE_GROUP}`,
    `DOMAIN-SUFFIX,claude.app,${GATE_GROUP}`,
    `DOMAIN-SUFFIX,anthropic.com,${GATE_GROUP}`,
    `DOMAIN-SUFFIX,claudeusercontent.com,${GATE_GROUP}`,
    `DOMAIN-SUFFIX,claudemcpcontent.com,${GATE_GROUP}`,
    `IP-CIDR,160.79.104.0/23,${GATE_GROUP},no-resolve`,
    `IP-CIDR,198.18.1.0/27,${GATE_GROUP},no-resolve`,
    'IP-CIDR6,fd7a:115c:a1de:1::/64,REJECT,no-resolve',
    `PROCESS-NAME,Claude.exe,${GATE_GROUP}`,
    `PROCESS-NAME,claude.exe,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]AnthropicClaude[\\\\/].*,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]WindowsApps[\\\\/]Claude_.*,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]Roaming[\\\\/]Claude[\\\\/]claude-code(-spare)?[\\\\/].*,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]LocalCache[\\\\/]Roaming[\\\\/]Claude[\\\\/]claude-code(-spare)?[\\\\/].*,${GATE_GROUP}`,
    `PROCESS-NAME,chrome.exe,${EXIT_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]Google[\\\\/]Chrome[\\\\/]Application[\\\\/].*,${EXIT_GROUP}`
  ];

  const managedHeadKeys = new Set(
    managedPrefixRules.map(r => {
      const p = r.split(',');
      return `${p[0]},${p[1]}`.toLowerCase();
    })
  );

  const rawRules = Array.isArray(config['rules']) ? config['rules'] : [];
  const keptTailRules = [];
  for (const r of rawRules) {
    if (typeof r !== 'string') continue;
    const parts = r.split(',');
    const key = parts.length >= 2 ? `${parts[0]},${parts[1]}`.toLowerCase() : '';
    if (managedHeadKeys.has(key)) continue;
    keptTailRules.push(r);
  }
  config['rules'] = [...managedPrefixRules, ...keptTailRules];

  // 4. Dedicated local egress probe sub-rule & SOCKS5 listener (127.0.0.1:7896)
  const existingSubRules = (config['sub-rules'] && typeof config['sub-rules'] === 'object')
    ? config['sub-rules']
    : {};
  config['sub-rules'] = Object.assign({}, existingSubRules, {
    'host-claude-egress': [
      `DOMAIN-SUFFIX,claude.ai,${GATE_GROUP}`,
      `DOMAIN-SUFFIX,claude.com,${GATE_GROUP}`,
      `DOMAIN-SUFFIX,claude.app,${GATE_GROUP}`,
      `DOMAIN-SUFFIX,anthropic.com,${GATE_GROUP}`,
      `DOMAIN-SUFFIX,claudeusercontent.com,${GATE_GROUP}`,
      `DOMAIN-SUFFIX,claudemcpcontent.com,${GATE_GROUP}`,
      `IP-CIDR,160.79.104.0/23,${GATE_GROUP},no-resolve`,
      `MATCH,${EXIT_GROUP}`
    ]
  });

  const existingListeners = Array.isArray(config['listeners']) ? config['listeners'] : [];
  const listeners = existingListeners.filter(
    l => l && l.name !== 'host-claude-probe-7896' && l.port !== PROBE_PORT
  );
  listeners.push({
    name: 'host-claude-probe-7896',
    type: 'socks',
    port: PROBE_PORT,
    listen: '127.0.0.1',
    udp: false,
    rule: 'host-claude-egress'
  });
  config['listeners'] = listeners;

  return config;
}
