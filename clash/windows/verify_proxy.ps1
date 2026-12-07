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

# 5. Live egress probe via 7896 (0 Anthropic calls!) + IPv6 block verification
Write-Host ""
Write-Host "--- 连通性与 7896 真实出口核验（0 Anthropic 请求） ---" -ForegroundColor Cyan
$curlExe = Get-Command curl.exe -ErrorAction SilentlyContinue
if ($curlExe -and $p7896.TcpTestSucceeded) {
    $trace7896 = & curl.exe -4 -sS --max-time 8 --proxy "socks5h://127.0.0.1:7896" "https://www.cloudflare.com/cdn-cgi/trace" 2>&1
    if ($LASTEXITCODE -eq 0) {
        $ipLine  = ($trace7896 -split "`n" | Where-Object { $_ -like "ip=*" } | Select-Object -First 1)
        $locLine = ($trace7896 -split "`n" | Where-Object { $_ -like "loc=*" } | Select-Object -First 1)
        Write-Host ("[OK] 7896 实测「Claude-Chrome 保护出口」IPv4：$ipLine | $locLine") -ForegroundColor Green
    } else {
        Write-Host "[FAIL] 7896 探针失败：$trace7896" -ForegroundColor Red
    }

    $v6 = & curl.exe -6 -sS --max-time 3 --proxy "socks5h://127.0.0.1:7896" "https://api6.ipify.org" 2>&1
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($v6)) {
        Write-Host "[OK] 7896 IPv6 已阻断（无 IPv6 旁路泄漏）" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] 检测到 7896 IPv6 泄漏：$v6" -ForegroundColor Red
    }
} elseif ($curlExe -and $p7890.TcpTestSucceeded) {
    $trace7890 = & curl.exe -4 -sS --max-time 8 --proxy "http://127.0.0.1:7890" "https://www.cloudflare.com/cdn-cgi/trace" 2>&1
    if ($LASTEXITCODE -eq 0) {
        $ipLine  = ($trace7890 -split "`n" | Where-Object { $_ -like "ip=*" } | Select-Object -First 1)
        $locLine = ($trace7890 -split "`n" | Where-Object { $_ -like "loc=*" } | Select-Object -First 1)
        Write-Host ("[OK] 7890 代理出口实测：$ipLine | $locLine") -ForegroundColor Green
    }
}
