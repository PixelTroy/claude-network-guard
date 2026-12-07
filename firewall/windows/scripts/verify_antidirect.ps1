#Requires -Version 5.1
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RuleGroup = "ClaudeGuard-AntiDirect"
$TaskName  = "ClaudeGuard-AntiDirect-AutoSync"

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "       Windows 10 防直连防火墙状态核验（Chrome + Claude）" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Firewall service & profiles
$svc = Get-Service -Name "MpsSvc" -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -eq "Running") {
    Write-Host "[OK] Windows 防火墙服务 (MpsSvc) 运行中" -ForegroundColor Green
} else {
    Write-Host "[FAIL] Windows 防火墙服务 (MpsSvc) 未运行！防直连规则不会生效！" -ForegroundColor Red
}

$profiles = Get-NetFirewallProfile -Profile Domain,Private,Public
$allEnabled = $true
foreach ($p in $profiles) {
    if ("$($p.Enabled)" -eq "True") {
        Write-Host ("[OK] 防火墙配置文件 " + $p.Name + " 已启用 (默认出站=" + $p.DefaultOutboundAction + ")") -ForegroundColor Green
    } else {
        Write-Host ("[FAIL] 防火墙配置文件 " + $p.Name + " 未启用！") -ForegroundColor Red
        $allEnabled = $false
    }
}

# Check 3rd-party firewall takeover
try {
    $fwProds = Get-CimInstance -Namespace "root/SecurityCenter2" -ClassName "FirewallProduct" -ErrorAction SilentlyContinue
    foreach ($fp in $fwProds) {
        if ($fp.displayName -and $fp.displayName -notmatch "Windows Defender") {
            Write-Host ("[WARN] 检测到第三方防火墙：" + $fp.displayName + "（请确认未关闭/接管 Windows 原生防火墙）") -ForegroundColor Yellow
        }
    }
} catch {}

# 2. Check installed rules & exact address filters
Write-Host ""
Write-Host "--- 已生效的防直连出站拦截规则 ---" -ForegroundColor Cyan
$rules = @(Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue)
if ($rules.Count -eq 0) {
    Write-Host "[FAIL] 未找到任何 [$RuleGroup] 规则！请先双击运行【一键开启防直连.bat】。" -ForegroundColor Red
} else {
    Write-Host ("[OK] 共检测到 " + $rules.Count + " 条防直连规则：") -ForegroundColor Green
    foreach ($r in $rules) {
        $appFilter  = $r | Get-NetFirewallApplicationFilter
        $addrFilter = $r | Get-NetFirewallAddressFilter
        $isBlockOut = ($r.Action -eq "Block" -and $r.Direction -eq "Outbound")
        $isAllowIn  = ($r.Action -eq "Allow" -and $r.Direction -eq "Inbound" -and $r.DisplayName -match "Allow Clash Core")
        $status = if ($r.Enabled -eq "True" -and ($isBlockOut -or $isAllowIn)) { "OK" } else { "WARN" }
        $color  = if ($status -eq "OK") { "Green" } else { "Yellow" }
        $sample = ($addrFilter.RemoteAddress | Select-Object -First 3) -join ", "
        Write-Host ("  [$status] " + $r.DisplayName) -ForegroundColor $color
        Write-Host ("       程序: " + $appFilter.Program) -ForegroundColor Gray
        Write-Host ("       拦截网段数: " + $addrFilter.RemoteAddress.Count + " (示例: " + $sample + " ...)") -ForegroundColor Gray
        if ($addrFilter.RemoteAddress -contains "127.0.0.1" -or $addrFilter.RemoteAddress -contains "127.0.0.0/8") {
            Write-Host "       [FAIL] 异常：规则误包含了 127.0.0.1！" -ForegroundColor Red
        }
    }
}

# 3. Check Scheduled Task
Write-Host ""
$task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($task) {
    Write-Host ("[OK] 自动同步计划任务已就绪：" + $TaskName + " (状态=" + $task.State + ")") -ForegroundColor Green
} else {
    Write-Host "[INFO] 未检测到自动同步计划任务（手动重跑脚本也可刷新路径）" -ForegroundColor Gray
}

# 4. Check Clash Party System Proxy (required under strict Option A!)
Write-Host ""
Write-Host "--- 配套 Clash Party 状态检查（严格模式 A 依赖 127.0.0.1:7890） ---" -ForegroundColor Cyan
$inet = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
if ($inet.ProxyEnable -eq 1 -and $inet.ProxyServer -match "7890") {
    Write-Host ("[OK] Windows 系统代理已指向 Clash：" + $inet.ProxyServer) -ForegroundColor Green
} else {
    Write-Host "[WARN] 当前 Windows 系统代理未指向 127.0.0.1:7890！严格模式下请务必在 Clash Party 打开【系统代理】开关，否则 Chrome / Claude 会被防火墙拦截无法联网。" -ForegroundColor Yellow
}
$p7890 = Test-NetConnection -ComputerName 127.0.0.1 -Port 7890 -WarningAction SilentlyContinue
if ($p7890.TcpTestSucceeded) {
    Write-Host "[OK] Clash 本地代理端口 127.0.0.1:7890 监听正常" -ForegroundColor Green
} else {
    Write-Host "[INFO] 127.0.0.1:7890 当前未监听（如果现在正在做“关梯子防直连测试”，这是预期状态！）" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  推荐 30 秒实测演练（亲眼验证“宁断不直连”）：" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "1. 保持 Clash 开启，用 Chrome 打开 https://ipinfo.io -> 应正常显示保护出口的海外 IP。" -ForegroundColor White
Write-Host "2. 右键托盘【退出 Clash Party】，在 Chrome 新开无痕窗口打开 https://www.baidu.com 或 https://claude.ai：" -ForegroundColor White
Write-Host "   -> 必须立刻打不开（绝不走本地宽带直连！）；同时用 Edge 打开百度依然正常直连。" -ForegroundColor Yellow
Write-Host "3. 重新打开 Clash Party，Chrome 立即恢复正常代理访问，验收完成！" -ForegroundColor White
