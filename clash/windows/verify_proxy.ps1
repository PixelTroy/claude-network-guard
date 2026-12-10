#Requires -Version 5.1
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "   Claude Network Guard (Windows) 代理、门禁与 7896 探针自检" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Check Clash Party & Mihomo processes
$cp = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match "^(Clash Party|Mihomo Party|mihomo-party)$" }
$mh = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match "^mihomo(-smart)?$" }
if ($cp) { Write-Host "[OK] Clash Party 界面进程运行中" -ForegroundColor Green } else { Write-Host "[FAIL] 未检测到 Clash Party 运行" -ForegroundColor Red }
if ($mh) { Write-Host "[OK] Mihomo 内核进程运行中" -ForegroundColor Green } else { Write-Host "[FAIL] 未检测到 Mihomo 内核运行" -ForegroundColor Red }

# 2. Check ports 7890 (mixed proxy) & 7896 (host-claude-probe)
$p7890 = Test-NetConnection -ComputerName 127.0.0.1 -Port 7890 -WarningAction SilentlyContinue
if ($p7890.TcpTestSucceeded) {
    Write-Host "[OK] 本地混合代理端口 127.0.0.1:7890 监听正常" -ForegroundColor Green
} else {
    Write-Host "[FAIL] 127.0.0.1:7890 未监听，请确认 Clash Party 已启动且无报错" -ForegroundColor Red
}

$p7896 = Test-NetConnection -ComputerName 127.0.0.1 -Port 7896 -WarningAction SilentlyContinue
if ($p7896.TcpTestSucceeded) {
    Write-Host "[OK] Claude 独立出口探针端口 127.0.0.1:7896 监听正常" -ForegroundColor Green
} else {
    Write-Host "[WARN] 127.0.0.1:7896 未监听（请确认已启用 host-claude-gate-override.js）" -ForegroundColor Yellow
}

# 3. Check TUN adapter (Mihomo / Meta / Wintun)
$tun = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
    ($_.Name -match "Mihomo|Meta|Clash|tun") -or ($_.InterfaceDescription -match "Wintun|Meta|Mihomo")
} | Where-Object { $_.Status -eq "Up" }
if ($tun) {
    Write-Host ("[OK] 虚拟网卡（TUN）已启用：" + (($tun | ForEach-Object { $_.Name }) -join ", ")) -ForegroundColor Green
} else {
    Write-Host "[WARN] 尚未检测到启用的虚拟网卡（TUN），建议在 Clash Party 左侧开启虚拟网卡以获得完整进程分流" -ForegroundColor Yellow
}

# 4. Check Windows System Proxy registry
$inet = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
if ($inet.ProxyEnable -eq 1) {
    Write-Host ("[OK] Windows 系统代理已开启：" + $inet.ProxyServer) -ForegroundColor Green
} else {
    Write-Host "[WARN] Windows 系统代理未开启（如启用了严格防直连防火墙，务必同时开启系统代理）" -ForegroundColor Yellow
}

# 5. Live egress probe via 7896 & 7890 (0 Anthropic calls!) + unified exit parity + IPv6 block verification
Write-Host ""
Write-Host "--- 连通性、单出口一致性（7890 vs 7896）与 IPv6 阻断核验（0 Anthropic 请求） ---" -ForegroundColor Cyan
$curlExe = Get-Command curl.exe -ErrorAction SilentlyContinue
$ip7896 = $null
$ip7890 = $null

if ($curlExe -and $p7896.TcpTestSucceeded) {
    $trace7896 = & curl.exe -4 -sS --max-time 8 --proxy "socks5h://127.0.0.1:7896" "https://www.cloudflare.com/cdn-cgi/trace" 2>&1
    if ($LASTEXITCODE -eq 0) {
        $ipLineRaw  = ($trace7896 -split "`n" | Where-Object { $_ -like "ip=*" } | Select-Object -First 1)
        $locLineRaw = ($trace7896 -split "`n" | Where-Object { $_ -like "loc=*" } | Select-Object -First 1)
        $ipLine  = if ($ipLineRaw) { $ipLineRaw.Trim() } else { "" }
        $locLine = if ($locLineRaw) { $locLineRaw.Trim() } else { "" }
        $ip7896  = $ipLine -replace "^ip=", ""
        Write-Host ("[OK] 7896 实测「Claude-Chrome 保护出口」IPv4：$ipLine | $locLine") -ForegroundColor Green
        if ($locLine -eq "loc=CN") {
            Write-Host "[WARN] 检测到 7896 出口位于中国大陆 (loc=CN)，请立刻将「Claude-Chrome 保护出口」切为固定海外节点！" -ForegroundColor Yellow
        }
    } else {
        Write-Host "[FAIL] 7896 探针失败：$trace7896" -ForegroundColor Red
    }

    $v6 = & curl.exe -6 -sS --max-time 3 --proxy "socks5h://127.0.0.1:7896" "https://api6.ipify.org" 2>&1
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($v6)) {
        Write-Host "[OK] 7896 IPv6 已阻断（无 IPv6 旁路泄漏）" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] 检测到 7896 IPv6 泄漏：$v6" -ForegroundColor Red
    }
}

if ($curlExe -and $p7890.TcpTestSucceeded) {
    $trace7890 = & curl.exe -4 -sS --max-time 8 --proxy "http://127.0.0.1:7890" "https://www.cloudflare.com/cdn-cgi/trace" 2>&1
    if ($LASTEXITCODE -eq 0) {
        $ipLine0Raw  = ($trace7890 -split "`n" | Where-Object { $_ -like "ip=*" } | Select-Object -First 1)
        $locLine0Raw = ($trace7890 -split "`n" | Where-Object { $_ -like "loc=*" } | Select-Object -First 1)
        $ipLine0  = if ($ipLine0Raw) { $ipLine0Raw.Trim() } else { "" }
        $locLine0 = if ($locLine0Raw) { $locLine0Raw.Trim() } else { "" }
        $ip7890   = $ipLine0 -replace "^ip=", ""
        Write-Host ("[OK] 7890 宿主机默认混合代理 IPv4：$ipLine0 | $locLine0") -ForegroundColor Green
    } else {
        Write-Host "[FAIL] 7890 代理探针失败：$trace7890" -ForegroundColor Red
    }
}

if ($ip7896 -and $ip7890) {
    if ($ip7896 -eq $ip7890) {
        Write-Host "[OK] 7890 与 7896 出口 IP 一致（$ip7896），宿主机统一出口集中控制已生效" -ForegroundColor Green
    } else {
        Write-Host "[WARN] 7890（$ip7890）与 7896（$ip7896）出口 IP 不一致！请确认 Clash Party 已启用最新版 host-claude-gate-override.js 并重载配置" -ForegroundColor Yellow
    }
}
