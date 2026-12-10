// Claude Network Guard — Clash Party JavaScript Override (Windows 10 / 11)
// Generic & sanitized: works with ANY Clash subscription without hardcoding personal node names.
//
// Guarantees:
// 1. Enforces find-process-mode=strict, TUN baseline (gvisor, auto-route, dns-hijack), IPv6 off,
//    Fake-IP DNS (198.18.128.1/17) with default & Anthropic DoH unified on 'Claude-Chrome 保护出口', and TLS sniffer.
// 2. Unified single host exit (centralized control): retires legacy standalone '宿主机出口', pins
//    'Claude-Chrome 保护出口' at #1 and '宿主机 Claude 门禁' (['Claude-Chrome 保护出口', 'REJECT']) at #2
//    in both proxy-groups and GLOBAL.proxies (Clash Party UI order), while preserving all other groups.
// 3. Browser & traffic division:
//    - Firefox (firefox.exe) -> pure DIRECT at rule #1 (recommended daily self-use domestic/intranet browser; NEVER open Claude in Firefox).
//    - Anthropic/Claude domains, CIDRs, and Windows Claude Desktop (MSIX + Squirrel) / Claude Code CLI -> '宿主机 Claude 门禁'.
//    - Chrome (chrome.exe) non-Claude tabs -> 'Claude-Chrome 保护出口' (unaffected when gate is locked to REJECT).
//    - Domestic apps/domains -> DIRECT (with WeChat/WeMeet public IPv6 blocked); all remaining traffic (MATCH) -> 'Claude-Chrome 保护出口'.
// 4. Adds isolated local SOCKS5 egress probe 127.0.0.1:7896 (sub-rule 'host-claude-egress').
function main(config) {
  const LEGACY_HOST_EXIT = '宿主机出口';
  const CODEX_EXIT = 'Codex 出口';
  const GEMINI_EXIT = 'Gemini 出口';
  const EXIT_GROUP = 'Claude-Chrome 保护出口';
  const GATE_GROUP = '宿主机 Claude 门禁';
  const PROBE_PORT = 7896;

  const CLAUDE_DOMAINS = [
    'claude.ai',
    'claude.com',
    'claude.app',
    'anthropic.com',
    'claudeusercontent.com',
    'claudemcpcontent.com'
  ];

  const DOMESTIC_DOMAINS = [
    'weixin.qq.com', 'wx.qq.com', 'wxs.qq.com', 'wechat.com', 'servicewechat.com',
    'qpic.cn', 'qlogo.cn', 'qq.com', 'gtimg.cn', 'gtimg.com', 'idqqimg.com',
    'myqcloud.com', 'tencent.com', 'tencent-cloud.net', 'tencent-cloud.com',
    'dnspod.cn', 'video.qq.com', 'v.qq.com', 'tencentmeeting.com',
    'meeting.tencent.com', 'wemeet.tencent.com', 'voovmeeting.com',
    'feishu.cn', 'feishucdn.com', 'larkoffice.com', 'dingtalk.com', 'dingtalkapps.com',
    'wps.cn', 'kdocs.cn', 'todesk.com',
    'bilibili.com', 'bilibili.cn', 'bilivideo.com', 'bilivideo.cn', 'hdslb.com',
    'biliapi.net', 'biliapi.com', 'biliimg.com',
    'douyin.com', 'douyinpic.com', 'douyinvod.com', 'iesdouyin.com', 'snssdk.com',
    'amemv.com', 'qishui.com', 'byteimg.com', 'pstatp.com', 'toutiao.com', 'volces.com',
    'xiaohongshu.com', 'xhscdn.com', 'xhslink.com', 'weibo.com', 'weibocdn.com', 'sinaimg.cn',
    'zhihu.com', 'zhimg.com', 'douban.com', 'doubanio.com',
    'taobao.com', 'tmall.com', 'tb.cn', 'alicdn.com', 'aliyun.com', 'aliyuncs.com',
    'goofish.com', 'xianyu.mobi', 'pinduoduo.com', 'yangkeduo.com', 'pddpic.com',
    'jd.com', '360buyimg.com', 'jd.hk', 'alipay.com', 'alipayobjects.com',
    'meituan.com', 'meituan.net', 'dianping.com', 'dpfile.com', 'smzdm.com', 'vip.com',
    'amap.com', 'autonavi.com', 'gaode.com', '12306.cn', 'ctrip.com', 'qunar.com',
    'didiglobal.com', 'udache.com', 'sf-express.com', 'cainiao.com', 'gov.cn',
    '10jqka.com.cn', 'thsi.cn', 'eastmoney.com',
    'icbc.com.cn', 'cmbchina.com', 'abchina.com', 'ccb.com', 'boc.cn',
    'bankcomm.com', 'pingan.com', 'unionpay.com', '95516.com',
    'baidu.com', 'bdstatic.com', 'bdimg.com', 'baidustatic.com', 'baidubce.com',
    'gitee.com', 'gitee.io', 'oschina.net', 'csdn.net', 'csdnimg.cn', 'juejin.cn',
    '163.com', '126.com', '126.net', '127.net',
    'iqiyi.com', 'youku.com', 'mgtv.com',
    'mi.com', 'xiaomi.com', 'huawei.com', 'vmall.com', 'apple.com.cn', 'icloud.com.cn'
  ];

  // 1. Core process matching, IPv6 off, TUN baseline, DNS anti-leak & Sniffer
  config['ipv6'] = false;
  config['find-process-mode'] = 'strict';

  const prevTun = (config['tun'] && typeof config['tun'] === 'object') ? config['tun'] : {};
  config['tun'] = Object.assign({}, prevTun, {
    enable: typeof prevTun['enable'] === 'boolean' ? prevTun['enable'] : true,
    stack: prevTun['stack'] || 'gvisor',
    'auto-route': true,
    'auto-redirect': false,
    'auto-detect-interface': true,
    'dns-hijack': ['any:53'],
    mtu: prevTun['mtu'] || 1500,
    device: prevTun['device'] || 'Mihomo'
  });

  // 2. Deduplicate existing proxy-groups, retire legacy '宿主机出口', and pin #1/#2 for Clash Party UI
  const rawGroups = Array.isArray(config['proxy-groups']) ? config['proxy-groups'] : [];
  const seenNames = new Set();
  const dedupedGroups = [];
  for (const g of rawGroups) {
    if (!g || !g.name || seenNames.has(g.name)) continue;
    seenNames.add(g.name);
    dedupedGroups.push(g);
  }

  const allProxies = Array.isArray(config['proxies']) ? config['proxies'] : [];
  const validProxyNames = allProxies.map(p => p && p.name).filter(Boolean);
  const directTokens = new Set(['DIRECT', '🎯 本地直连', '🎯 全球直连']);
  const managedGroupNames = new Set([LEGACY_HOST_EXIT, CODEX_EXIT, GEMINI_EXIT, EXIT_GROUP, GATE_GROUP]);

  const primaryCandidateNames = [EXIT_GROUP, LEGACY_HOST_EXIT, '🔰 节点选择', 'Proxy', 'PROXY', '节点选择'];
  let baseChoices = [];
  for (const cand of primaryCandidateNames) {
    const grp = dedupedGroups.find(g => g.name === cand && Array.isArray(g.proxies));
    if (!grp) continue;
    const filtered = grp.proxies.filter(
      n => n && !directTokens.has(n) && n !== 'REJECT' && n !== 'REJECT-DROP' && !managedGroupNames.has(n)
    );
    if (filtered.length > 0) {
      baseChoices = filtered;
      break;
    }
  }
  if (baseChoices.length === 0) {
    baseChoices = validProxyNames.filter(
      n => n && !directTokens.has(n) && n !== 'REJECT' && n !== 'REJECT-DROP' && !managedGroupNames.has(n)
    );
  }
  const fallbackChoices = baseChoices.length ? [...baseChoices] : ['REJECT'];

  // Retire standalone '宿主机出口' so the whole host shares one unified exit ('Claude-Chrome 保护出口')
  const groups = dedupedGroups.filter(g => g.name !== LEGACY_HOST_EXIT);

  const newlyCreatedAux = [];
  for (const gName of [EXIT_GROUP, CODEX_EXIT, GEMINI_EXIT]) {
    let grp = groups.find(g => g.name === gName);
    if (!grp) {
      grp = {
        name: gName,
        type: 'select',
        proxies: [...fallbackChoices],
        'empty-fallback': 'REJECT'
      };
      if (gName === EXIT_GROUP) {
        groups.unshift(grp);
      } else {
        newlyCreatedAux.push(grp);
      }
    } else {
      if (Array.isArray(grp.proxies)) {
        grp.proxies = grp.proxies.filter(
          n => n && !directTokens.has(n) && n !== LEGACY_HOST_EXIT && n !== gName && n !== GATE_GROUP
        );
      }
      if (!Array.isArray(grp.proxies) || grp.proxies.length === 0) {
        grp.proxies = [...fallbackChoices];
      }
      grp['empty-fallback'] = 'REJECT';
    }
  }

  // Ensure '宿主机 Claude 门禁' kill-switch exists with fixed ['Claude-Chrome 保护出口', 'REJECT']
  const gateGroupObj = {
    name: GATE_GROUP,
    type: 'select',
    proxies: [EXIT_GROUP, 'REJECT'],
    'empty-fallback': 'REJECT'
  };

  // Pin #1 'Claude-Chrome 保护出口', #2 '宿主机 Claude 门禁', preserve relative order of all other groups
  const exitGroupObj = groups.find(g => g.name === EXIT_GROUP);
  const globalGroupObj = groups.find(g => g.name === 'GLOBAL');
  const otherGroups = groups.filter(
    g => g.name !== EXIT_GROUP && g.name !== GATE_GROUP && g.name !== 'GLOBAL'
  );
  const orderedGroups = [
    exitGroupObj,
    gateGroupObj,
    ...newlyCreatedAux,
    ...otherGroups,
    ...(globalGroupObj ? [globalGroupObj] : [])
  ];

  const noDirectGroups = new Set([CODEX_EXIT, GEMINI_EXIT, EXIT_GROUP]);
  for (const g of orderedGroups) {
    if (g.name !== 'GLOBAL') {
      g['empty-fallback'] = 'REJECT';
    }
    if (Array.isArray(g.proxies)) {
      const cleaned = [];
      const seen = new Set();
      for (const item of g.proxies) {
        if (!item) continue;
        const mapped = item === LEGACY_HOST_EXIT ? EXIT_GROUP : item;
        if (mapped === g.name) continue;
        if (noDirectGroups.has(g.name) && directTokens.has(mapped)) continue;
        if (seen.has(mapped)) continue;
        seen.add(mapped);
        cleaned.push(mapped);
      }
      g.proxies = cleaned.length ? cleaned : ['REJECT'];
    }
  }

  // Keep GLOBAL.proxies group order aligned so Clash Party UI shows #1 Exit and #2 Gate at the very top
  if (globalGroupObj && Array.isArray(globalGroupObj.proxies)) {
    const orderedNonGlobalNames = orderedGroups
      .filter(g => g.name !== 'GLOBAL')
      .map(g => g.name);
    const groupNameSet = new Set(orderedNonGlobalNames);
    const nonGroupEntries = [];
    const seenLeaf = new Set();
    for (const p of globalGroupObj.proxies) {
      if (!p || p === LEGACY_HOST_EXIT || groupNameSet.has(p) || seenLeaf.has(p)) continue;
      seenLeaf.add(p);
      nonGroupEntries.push(p);
    }
    globalGroupObj.proxies = [...orderedNonGlobalNames, ...nonGroupEntries];
  }
  config['proxy-groups'] = orderedGroups;

  // 3. Anti-DNS-leak Fake-IP configuration (default + Anthropic DoH unified on EXIT_GROUP; domestic DNS split)
  const prevDns = (config['dns'] && typeof config['dns'] === 'object') ? config['dns'] : {};
  const nsPolicy = {};
  for (const [k, v] of Object.entries(prevDns['nameserver-policy'] || {})) {
    if (Array.isArray(v)) {
      nsPolicy[k] = v.map(item =>
        typeof item === 'string' ? item.replace(`#${LEGACY_HOST_EXIT}`, `#${EXIT_GROUP}`) : item
      );
    } else if (typeof v === 'string') {
      nsPolicy[k] = v.replace(`#${LEGACY_HOST_EXIT}`, `#${EXIT_GROUP}`);
    } else {
      nsPolicy[k] = v;
    }
  }
  for (const d of DOMESTIC_DOMAINS) {
    nsPolicy[`+.${d}`] = ['223.5.5.5', '119.29.29.29'];
  }
  nsPolicy['+.local'] = ['system'];
  nsPolicy['+.localhost'] = ['system'];
  nsPolicy['+.home.arpa'] = ['system'];
  for (const d of CLAUDE_DOMAINS) {
    nsPolicy[`+.${d}`] = [
      `https://1.1.1.1/dns-query#${EXIT_GROUP}`,
      `https://1.0.0.1/dns-query#${EXIT_GROUP}`
    ];
  }
  config['dns'] = Object.assign({}, prevDns, {
    enable: true,
    ipv6: false,
    'enhanced-mode': 'fake-ip',
    'fake-ip-range': '198.18.128.1/17',
    'use-hosts': false,
    'use-system-hosts': false,
    'default-nameserver': ['223.5.5.5', '119.29.29.29'],
    'proxy-server-nameserver': ['223.5.5.5', '119.29.29.29'],
    nameserver: [
      `https://1.1.1.1/dns-query#${EXIT_GROUP}`,
      `https://1.0.0.1/dns-query#${EXIT_GROUP}`
    ],
    'nameserver-policy': nsPolicy,
    'fake-ip-filter': [
      '*.lan', '*.local', 'localhost.ptlogin2.qq.com',
      'time.*.com', 'time.*.gov', 'time.*.edu.cn', 'time.*.apple.com', 'time-ios.apple.com',
      'time1.*.com', 'time2.*.com', 'time3.*.com', 'time4.*.com', 'time5.*.com', 'time6.*.com', 'time7.*.com',
      'ntp.*.com', 'ntp1.*.com', 'ntp2.*.com', 'ntp3.*.com', 'ntp4.*.com', 'ntp5.*.com', 'ntp6.*.com', 'ntp7.*.com',
      '*.time.edu.cn', '*.ntp.org.cn', '+.pool.ntp.org', 'time.windows.com',
      '*.msftconnecttest.com', '*.msftncsi.com', '+.market.xiaomi.com'
    ]
  });

  // 4. Sniffer (restore SNI for pure-IP / TUN / hosts-trap flows)
  const prevSniffer = (config['sniffer'] && typeof config['sniffer'] === 'object') ? config['sniffer'] : {};
  const prevSniff = (prevSniffer['sniff'] && typeof prevSniffer['sniff'] === 'object') ? prevSniffer['sniff'] : {};
  config['sniffer'] = Object.assign({}, prevSniffer, {
    enable: true,
    'parse-pure-ip': true,
    'force-dns-mapping': true,
    'override-destination': false,
    sniff: Object.assign({}, prevSniff, {
      HTTP: { ports: [80, 443], 'override-destination': false },
      TLS: { ports: [443], 'override-destination': true }
    }),
    'skip-domain': ['+.push.apple.com'],
    'skip-dst-address': [
      '91.105.192.0/23', '91.108.4.0/22', '91.108.8.0/21', '91.108.16.0/21',
      '91.108.56.0/22', '95.161.64.0/20', '149.154.160.0/20', '185.76.151.0/24',
      '2001:67c:4e8::/48', '2001:b28:f23c::/47', '2001:b28:f23f::/48', '2a0a:f280:203::/48'
    ]
  });

  // 5. Hardened Windows routing rules (Firefox Direct -> Claude Gate -> Local/LAN -> AI/Chrome -> WeChat IPv6 Block -> Domestic Direct -> MATCH EXIT_GROUP)
  const managedPrefixRules = [
    'PROCESS-NAME-REGEX,(?i)^firefox\\.exe$,DIRECT',
    'PROCESS-PATH-REGEX,(?i).*[\\\\/]Mozilla Firefox[\\\\/].*,DIRECT',
    ...CLAUDE_DOMAINS.map(d => `DOMAIN-SUFFIX,${d},${GATE_GROUP}`),
    `IP-CIDR,160.79.104.0/23,${GATE_GROUP},no-resolve`,
    `IP-CIDR,198.18.1.0/27,${GATE_GROUP},no-resolve`,
    'IP-CIDR6,fd7a:115c:a1de:1::/64,REJECT,no-resolve',
    'DOMAIN-SUFFIX,localhost,DIRECT',
    'DOMAIN-SUFFIX,local,DIRECT',
    'DOMAIN-SUFFIX,home.arpa,DIRECT',
    'IP-CIDR,127.0.0.0/8,DIRECT,no-resolve',
    'IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
    'IP-CIDR,172.16.0.0/12,DIRECT,no-resolve',
    'IP-CIDR,192.168.0.0/16,DIRECT,no-resolve',
    'IP-CIDR,169.254.0.0/16,DIRECT,no-resolve',
    'IP-CIDR6,::1/128,DIRECT,no-resolve',
    'IP-CIDR6,fe80::/10,DIRECT,no-resolve',
    'IP-CIDR6,fc00::/7,DIRECT,no-resolve',
    `PROCESS-NAME,Claude.exe,${GATE_GROUP}`,
    `PROCESS-NAME,claude.exe,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]AnthropicClaude[\\\\/].*,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]WindowsApps[\\\\/]Claude_.*,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]Roaming[\\\\/]Claude[\\\\/]claude-code(-spare)?[\\\\/].*,${GATE_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]LocalCache[\\\\/]Roaming[\\\\/]Claude[\\\\/]claude-code(-spare)?[\\\\/].*,${GATE_GROUP}`,
    `PROCESS-NAME,chrome.exe,${EXIT_GROUP}`,
    `PROCESS-PATH-REGEX,(?i).*[\\\\/]Google[\\\\/]Chrome[\\\\/]Application[\\\\/].*,${EXIT_GROUP}`,
    `PROCESS-NAME-REGEX,(?i)^gemini.*\\.exe$,${GEMINI_EXIT}`,
    `PROCESS-NAME-REGEX,(?i)^(chatgpt|codex).*\\.exe$,${CODEX_EXIT}`,
    'AND,((IP-CIDR6,2000::/3,no-resolve),(PROCESS-NAME-REGEX,(?i)^(wechat|weixin|weapp).*\\.exe$)),REJECT',
    'AND,((IP-CIDR6,2000::/3,no-resolve),(PROCESS-NAME-REGEX,(?i)^(wemeet|tencentmeeting|xcast).*\\.exe$)),REJECT',
    'PROCESS-NAME-REGEX,(?i)^(wechat|weixin|weapp).*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^(wemeet|tencentmeeting|xcast).*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^(feishu|lark).*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^dingtalk.*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^todesk.*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^wetype.*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^qq(nt|sclauncher)?\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^cloudmusic.*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^qqmusic.*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^(baidunetdisk|yundetectservice).*\\.exe$,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^(wps.*|et|wpp|ksolaunch.*)\\.exe$,DIRECT',
    ...DOMESTIC_DOMAINS.map(d => `DOMAIN-SUFFIX,${d},DIRECT`),
    'IP-CIDR,100.64.0.0/10,DIRECT,no-resolve',
    'IP-CIDR,224.0.0.0/24,DIRECT,no-resolve',
    'IP-CIDR,255.255.255.255/32,DIRECT,no-resolve',
    'IP-CIDR6,ff01::/16,DIRECT,no-resolve',
    'IP-CIDR6,ff02::/16,DIRECT,no-resolve'
  ];

  const legacyTargetRe = new RegExp(`,${LEGACY_HOST_EXIT}(?=,|$)`, 'g');
  const ruleKey = r => {
    if (r.startsWith('AND,')) return r.toLowerCase();
    const p = r.split(',');
    return p.length >= 2 ? `${p[0]},${p[1]}`.toLowerCase() : r.toLowerCase();
  };
  const managedKeys = new Set(managedPrefixRules.map(ruleKey));
  const rawRules = Array.isArray(config['rules']) ? config['rules'] : [];
  const keptTailRules = [];
  let hasMatch = false;
  for (const r of rawRules) {
    if (typeof r !== 'string') continue;
    if (managedKeys.has(ruleKey(r))) continue;
    if (r.startsWith('MATCH,')) {
      hasMatch = true;
      keptTailRules.push(`MATCH,${EXIT_GROUP}`);
      continue;
    }
    keptTailRules.push(r.replace(legacyTargetRe, `,${EXIT_GROUP}`));
  }
  if (!hasMatch) {
    keptTailRules.push(`MATCH,${EXIT_GROUP}`);
  }
  config['rules'] = [...managedPrefixRules, ...keptTailRules];

  // 6. Dedicated local egress probe sub-rule & SOCKS5 listener (127.0.0.1:7896)
  const existingSubRules = {};
  if (config['sub-rules'] && typeof config['sub-rules'] === 'object') {
    for (const [k, list] of Object.entries(config['sub-rules'])) {
      existingSubRules[k] = Array.isArray(list)
        ? list.map(item => (typeof item === 'string' ? item.replace(legacyTargetRe, `,${EXIT_GROUP}`) : item))
        : list;
    }
  }
  config['sub-rules'] = Object.assign({}, existingSubRules, {
    'host-claude-egress': [
      ...CLAUDE_DOMAINS.map(d => `DOMAIN-SUFFIX,${d},${GATE_GROUP}`),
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
