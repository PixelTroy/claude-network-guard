// Claude Network Guard — Clash Party JavaScript Override (macOS)
// Generic & sanitized: works with ANY Clash subscription without hardcoding personal node names.
// Preserves optional VM groups ('VM 保护出口', 'VM Claude 门禁', 127.0.0.1:7895) if already present.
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

  const primaryCandidateNames = ['宿主机出口', '🔰 节点选择', 'Proxy', 'PROXY', '节点选择'];
  const primary = groups.find(g => primaryCandidateNames.includes(g.name) && Array.isArray(g.proxies));
  const baseChoices = (primary ? primary.proxies : validProxyNames).filter(
    n => n && !directTokens.has(n) && n !== 'REJECT' && n !== 'REJECT-DROP' && n !== EXIT_GROUP && n !== GATE_GROUP
  );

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

  const noDirectGroups = new Set([EXIT_GROUP, '宿主机出口', 'VM 保护出口', 'Codex 出口', 'Gemini 出口']);
  for (const g of groups) {
    if (g.name !== 'GLOBAL') {
      g['empty-fallback'] = 'REJECT';
    }
    if (noDirectGroups.has(g.name) && Array.isArray(g.proxies)) {
      g.proxies = g.proxies.filter(n => n && !directTokens.has(n));
    }
  }
  config['proxy-groups'] = groups;

  // 3. Inject hardened macOS Claude Gate & Chrome routing rules at the top (deduplicated)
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
    `PROCESS-NAME-REGEX,^Claude( Helper.*)?$,${GATE_GROUP}`,
    `PROCESS-NAME,claude,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,^(/Users/[^/]+)?/Applications/Claude[.]app/.*$,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,.*/Application Support/Claude/claude-code(-spare)?/.*$,${GATE_GROUP}`,
    `PROCESS-NAME-REGEX,^Google Chrome.*$,${EXIT_GROUP}`,
    `PROCESS-PATH-REGEX,^(/Users/[^/]+)?/Applications/Google Chrome[.]app/.*$,${EXIT_GROUP}`
  ];

  const managedHeadKeys = new Set(
    managedPrefixRules.map(r => {
      const p = r.split(',');
      return `${p[0]},${p[1]}`;
    })
  );

  const rawRules = Array.isArray(config['rules']) ? config['rules'] : [];
  const keptTailRules = [];
  for (const r of rawRules) {
    if (typeof r !== 'string') continue;
    const parts = r.split(',');
    const key = parts.length >= 2 ? `${parts[0]},${parts[1]}` : '';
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
