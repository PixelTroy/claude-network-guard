#Requires -Version 5.1
param(
    [switch]$Silent,
    [switch]$NoTask
)

$ErrorActionPreference = 'Stop'
if (-not $Silent) {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
}

$RuleGroup = "ClaudeGuard-AntiDirect"
$TaskName  = "ClaudeGuard-AntiDirect-AutoSync"

# Verify Administrator privileges
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "[错误] 本脚本需要管理员权限，请右键【一键开启防直连.bat】选择【以管理员身份运行】。" -ForegroundColor Red
    exit 1
}

function Log-Info($msg, $color = "White") {
    if (-not $Silent) { Write-Host $msg -ForegroundColor $color }
}

Log-Info "============================================================" "Cyan"
Log-Info "  Windows 10 防直连防火墙一键配置（Chrome + Claude 严格模式）" "Cyan"
Log-Info "============================================================" "Cyan"
Log-Info ""

# 1. Ensure Windows Defender Firewall service & profiles are active
Log-Info "[1/5] 正在检查 Windows 防火墙状态..." "Cyan"
$svc = Get-Service -Name "MpsSvc" -ErrorAction SilentlyContinue
if (-not $svc) {
    Log-Info "[错误] 未找到 Windows 防火墙服务 (MpsSvc)！" "Red"
    exit 1
}
if ($svc.Status -ne "Running") {
    try {
        Set-Service -Name "MpsSvc" -StartupType Automatic -ErrorAction SilentlyContinue
        Start-Service -Name "MpsSvc" -ErrorAction Stop
        Log-Info "      已启动 Windows 防火墙服务 (MpsSvc)" "Green"
    } catch {
        Log-Info "[错误] 无法启动 Windows 防火墙服务：$($_.Exception.Message)" "Red"
        exit 1
    }
}

# Check for 3rd-party firewall products that might override Windows Defender Firewall
try {
    $fwProds = Get-CimInstance -Namespace "root/SecurityCenter2" -ClassName "FirewallProduct" -ErrorAction SilentlyContinue
    if ($fwProds) {
        foreach ($fp in $fwProds) {
            if ($fp.displayName -and $fp.displayName -notmatch "Windows Defender") {
                Log-Info "[警告] 检测到第三方防火墙/安全软件：$($fp.displayName)" "Yellow"
                Log-Info "       若第三方软件接管并关闭了 Windows 防火墙，原生规则可能不生效，请留意确认！" "Yellow"
            }
        }
    }
} catch {}

$profiles = Get-NetFirewallProfile -Profile Domain,Private,Public
$disabledProfiles = @($profiles | Where-Object { "$($_.Enabled)" -ne "True" })
if ($disabledProfiles.Count -gt 0) {
    $names = ($disabledProfiles | ForEach-Object { $_.Name }) -join ", "
    Log-Info "      检测到以下防火墙配置文件未开启：$names，正在自动启用..." "Yellow"
    Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled True
}
Log-Info "      Windows 防火墙（域/专用/公用）已全部启用。" "Green"

# 2. Discover ALL Chrome & Claude executables across system + all user profiles + MSIX WindowsApps
Log-Info "[2/5] 正在全盘扫描 Google Chrome 与 Claude 可执行文件..." "Cyan"
$targets = New-Object System.Collections.Generic.List[object]
$seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

function Add-Target([string]$Category, [string]$ExePath) {
    if ([string]::IsNullOrWhiteSpace($ExePath)) { return }
    $clean = $ExePath.Trim('"').Trim()
    if (-not (Test-Path -LiteralPath $clean -PathType Leaf)) { return }
    try {
        $full = (Get-Item -LiteralPath $clean -ErrorAction Stop).FullName
    } catch {
        $full = $clean
    }
    if ($seenPaths.Add($full)) {
        $targets.Add([PSCustomObject]@{ Category = $Category; Path = $full })
    }
}

# 2a. Chrome standard locations + registry + running
$chromeCandidates = @(
    "C:\Program Files\Google\Chrome\Application\chrome.exe",
    "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe"
)
foreach ($uDir in (Get-ChildItem -Path "C:\Users" -Directory -ErrorAction SilentlyContinue)) {
    $chromeCandidates += (Join-Path $uDir.FullName "AppData\Local\Google\Chrome\Application\chrome.exe")
}
foreach ($rp in @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe",
    "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe"
)) {
    $val = (Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue).'(default)'
    if ($val) { $chromeCandidates += $val }
}
foreach ($p in (Get-Process -Name "chrome" -ErrorAction SilentlyContinue)) {
    try { if ($p.Path) { $chromeCandidates += $p.Path } } catch {}
}
foreach ($c in $chromeCandidates) { Add-Target "Chrome" $c }

# 2b. Claude Desktop (MSIX / WindowsApps + Squirrel / Program Files / all users)
$claudeCandidates = @(
    "C:\Program Files\Claude\Claude.exe",
    "C:\Program Files (x86)\Claude\Claude.exe"
)
foreach ($uDir in (Get-ChildItem -Path "C:\Users" -Directory -ErrorAction SilentlyContinue)) {
    $localApp = Join-Path $uDir.FullName "AppData\Local"
    $claudeCandidates += (Join-Path $localApp "AnthropicClaude\Claude.exe")
    $claudeCandidates += (Join-Path $localApp "Programs\Claude\Claude.exe")
    $claudeCandidates += (Join-Path $localApp "Programs\AnthropicClaude\Claude.exe")
    $squirrelRoot = Join-Path $localApp "AnthropicClaude"
    if (Test-Path $squirrelRoot) {
        foreach ($sub in (Get-ChildItem -Path $squirrelRoot -Directory -Filter "app-*" -ErrorAction SilentlyContinue)) {
            $claudeCandidates += (Join-Path $sub.FullName "Claude.exe")
        }
    }
    # Claude Code native CLI
    $claudeCandidates += (Join-Path $uDir.FullName ".local\bin\claude.exe")
    $claudeCandidates += (Join-Path $localApp "Programs\claude\claude.exe")
    $claudeCandidates += (Join-Path $uDir.FullName ".claude\local\claude.exe")
}

# MSIX packages (Claude Desktop official Windows installer)
$appxPkgs = @()
try { $appxPkgs += Get-AppxPackage -AllUsers -Name "*Claude*" -ErrorAction SilentlyContinue } catch {}
try { $appxPkgs += Get-AppxPackage -Name "*Claude*" -ErrorAction SilentlyContinue } catch {}
try { $appxPkgs += Get-AppxPackage -AllUsers -Name "*Anthropic*" -ErrorAction SilentlyContinue } catch {}
$appxLocs = $appxPkgs | Where-Object { $_.InstallLocation } | Select-Object -ExpandProperty InstallLocation -Unique
foreach ($loc in $appxLocs) {
    $claudeCandidates += (Join-Path $loc "app\Claude.exe")
    $claudeCandidates += (Join-Path $loc "Claude.exe")
    try {
        foreach ($exe in (Get-ChildItem -Path $loc -Recurse -Filter "*.exe" -ErrorAction SilentlyContinue)) {
            if ($exe.Name -match "^(claude|anthropic)") {
                $claudeCandidates += $exe.FullName
            }
        }
    } catch {}
}

# PATH / running Claude processes
$cmdClaude = Get-Command "claude.exe" -ErrorAction SilentlyContinue
if ($cmdClaude -and $cmdClaude.Source) { $claudeCandidates += $cmdClaude.Source }
foreach ($p in (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match "^claude" })) {
    try { if ($p.Path) { $claudeCandidates += $p.Path } } catch {}
}
foreach ($c in $claudeCandidates) { Add-Target "Claude" $c }

if ($targets.Count -eq 0) {
    Log-Info "[警告] 未扫描到任何 Chrome 或 Claude 可执行文件！请确认已安装后重试。" "Yellow"
    exit 1
}

foreach ($t in $targets) {
    Log-Info ("      [发现 $($t.Category)] $($t.Path)") "Green"
}
$hasClaude = @($targets | Where-Object { $_.Category -eq "Claude" }).Count -gt 0
if (-not $hasClaude) {
    Log-Info "      [提示] 暂未检测到 Claude 桌面端或 claude.exe（如后续安装 Claude，重跑一次本脚本或重启电脑自动同步即可自动锁定）。" "Yellow"
}

# 3. Rebuild Windows Firewall Outbound Block rules cleanly (Strict Option A: exact LuLu parity)
Log-Info "[3/5] 正在写入 Windows 防火墙出站防直连规则（仅放行 127.0.0.0/8 + 局域网，封锁全部公网 IPv4/IPv6 与 198.18/16）..." "Cyan"

$BlockedIPv4 = @(
    "1.0.0.0-9.255.255.255",
    "11.0.0.0-126.255.255.255",
    "128.0.0.0-169.253.255.255",
    "169.255.0.0-172.15.255.255",
    "172.32.0.0-192.167.255.255",
    "192.169.0.0-255.255.255.255"
)
$BlockedIPv6 = @(
    "0064:ff9b::/96",
    "0064:ff9b:1::/48",
    "0100::/8",
    "0200::/7",
    "0400::/6",
    "0800::/5",
    "1000::/4",
    "2000::/3",
    "4000::/2",
    "8000::/2",
    "c000::/3",
    "e000::/4",
    "f000::/5",
    "f800::/6",
    "fc00::/7",
    "fe00::/9",
    "fec0::/10",
    "ff00::/8"
)

# Remove previous rules in our dedicated group (idempotent)
try {
    $oldRules = @(Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue)
    if ($oldRules.Count -gt 0) {
        $oldRules | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    }
} catch {}

$idx = 0
foreach ($t in $targets) {
    $idx++
    $exeName = Split-Path -Leaf $t.Path
    $tag = "$($t.Category)-$idx ($exeName)"

    New-NetFirewallRule `
        -DisplayName "[$RuleGroup] Block Public IPv4 - $tag" `
        -Group $RuleGroup `
        -Description "Anti-direct-leak (LuLu Option A): block all non-loopback/non-LAN IPv4 (incl. 198.18/16) for $($t.Path)" `
        -Direction Outbound `
        -Action Block `
        -Enabled True `
        -Profile Any `
        -Program $t.Path `
        -Protocol Any `
        -RemoteAddress $BlockedIPv4 | Out-Null

    New-NetFirewallRule `
        -DisplayName "[$RuleGroup] Block Public IPv6 - $tag" `
        -Group $RuleGroup `
        -Description "Anti-direct-leak (LuLu Option A): block all non-loopback/non-link-local IPv6 for $($t.Path)" `
        -Direction Outbound `
        -Action Block `
        -Enabled True `
        -Profile Any `
        -Program $t.Path `
        -Protocol Any `
        -RemoteAddress $BlockedIPv6 | Out-Null
}

# 3.5 Explicitly whitelist Clash Party / Mihomo core inbound so Windows Firewall NEVER drops TUN (mixed/system/gvisor) traffic!
$mihomoSearchRoots = @(
    "C:\Program Files\Clash Party",
    "C:\Program Files\mihomo-party",
    "C:\Program Files (x86)\Clash Party"
)
foreach ($uDir in (Get-ChildItem -Path "C:\Users" -Directory -ErrorAction SilentlyContinue)) {
    $mihomoSearchRoots += (Join-Path $uDir.FullName "AppData\Local\Programs\mihomo-party")
    $mihomoSearchRoots += (Join-Path $uDir.FullName "AppData\Local\Programs\Clash Party")
}
$mihomoSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($root in $mihomoSearchRoots) {
    if (Test-Path -LiteralPath $root) {
        foreach ($exe in (Get-ChildItem -Path $root -Recurse -Filter "mihomo*.exe" -ErrorAction SilentlyContinue)) {
            if ($mihomoSeen.Add($exe.FullName)) {
                New-NetFirewallRule `
                    -DisplayName "[$RuleGroup] Allow Clash Core Inbound ($($exe.Name))" `
                    -Group $RuleGroup `
                    -Description "Allow Mihomo core TUN inbound traffic through Windows Defender Firewall" `
                    -Direction Inbound `
                    -Action Allow `
                    -Enabled True `
                    -Profile Any `
                    -Program $exe.FullName `
                    -Protocol Any | Out-Null
                Log-Info ("      [放行内核入站] $($exe.FullName)") "Green"
            }
        }
    }
}

$created = @(Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue)
Log-Info ("      已成功写入 $($created.Count) 条防火墙规则（Chrome/Claude 防直连双栈锁定 + Mihomo 内核 TUN 放行）。") "Green"

# 4. If Claude Code (~/.claude) exists or claude.exe was found, configure Claude Code settings.json proxy env (127.0.0.1:7890)
Log-Info "[4/5] 正在检查 Claude Code CLI 代理配置（如适用）..." "Cyan"
$claudeCliFound = @($targets | Where-Object { $_.Path -match "claude\.exe$" -and $_.Path -notmatch "WindowsApps|AnthropicClaude|Programs\\Claude" }).Count -gt 0
foreach ($uDir in (Get-ChildItem -Path "C:\Users" -Directory -ErrorAction SilentlyContinue)) {
    if ($uDir.Name -in @("Public", "Default", "Default User", "All Users")) { continue }
    $claudeDir = Join-Path $uDir.FullName ".claude"
    if ((Test-Path $claudeDir) -or ($claudeCliFound -and (Test-Path (Join-Path $uDir.FullName ".local\bin\claude.exe")))) {
        New-Item -ItemType Directory -Path $claudeDir -Force | Out-Null
        $settingsPath = Join-Path $claudeDir "settings.json"
        $settingsObj = @{}
        if (Test-Path $settingsPath) {
            try {
                $rawJson = Get-Content -Path $settingsPath -Raw -Encoding UTF8
                if (-not [string]::IsNullOrWhiteSpace($rawJson)) {
                    $parsed = $rawJson | ConvertFrom-Json
                    foreach ($prop in $parsed.PSObject.Properties) {
                        $settingsObj[$prop.Name] = $prop.Value
                    }
                }
            } catch {}
        }
        $envMap = @{}
        if ($settingsObj.ContainsKey("env") -and $settingsObj["env"]) {
            foreach ($ep in $settingsObj["env"].PSObject.Properties) {
                $envMap[$ep.Name] = $ep.Value
            }
        }
        $envMap["HTTP_PROXY"]  = "http://127.0.0.1:7890"
        $envMap["HTTPS_PROXY"] = "http://127.0.0.1:7890"
        $envMap["NO_PROXY"]    = "localhost,127.0.0.1"
        $settingsObj["env"]    = $envMap
        $jsonOut = $settingsObj | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($settingsPath, $jsonOut + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
        Log-Info "      已为 Claude Code 写入 127.0.0.1:7890 代理配置：$settingsPath" "Green"
    }
}

# 5. Install persistent auto-sync script + Scheduled Task (so Claude Desktop auto-updates stay locked!)
if (-not $NoTask) {
    Log-Info "[5/5] 正在安装路径自动同步计划任务（防止 Claude 自动更新换目录后规则失效）..." "Cyan"
    $persistDir = "C:\ProgramData\ClaudeGuard-AntiDirect"
    New-Item -ItemType Directory -Path $persistDir -Force | Out-Null
    $persistScript = Join-Path $persistDir "sync_antidirect.ps1"
    Copy-Item -Path $MyInvocation.MyCommand.Path -Destination $persistScript -Force

    try {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
        $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$persistScript`" -Silent -NoTask"
        $trigger1 = New-ScheduledTaskTrigger -AtLogOn
        $trigger2 = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(5) -RepetitionInterval (New-TimeSpan -Hours 6) -RepetitionDuration (New-TimeSpan -Days 3650)
        $principalSys = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($trigger1, $trigger2) -Principal $principalSys -Settings $settings -Description "Keep Windows Firewall anti-direct-leak rules synced for Chrome and Claude" | Out-Null
        Log-Info "      已注册计划任务：$TaskName（每次登录及每 6 小时以 SYSTEM 静默刷新路径，可扫描 MSIX WindowsApps）。" "Green"
    } catch {
        Log-Info "      [提示] 计划任务注册失败（不影响当前防火墙规则生效）：$($_.Exception.Message)" "Yellow"
    }
}

Log-Info ""
Log-Info "============================================================" "Green"
Log-Info "  防直连保护已生效！（Chrome + Claude 严格模式）" "Green"
Log-Info "============================================================" "Green"
Log-Info "- 仅允许连本机代理 (127.0.0.1:7890) 与局域网，全部公网直连 IPv4/IPv6 已封锁。" "White"
Log-Info "- 只要 Clash Party 退出/崩溃/系统代理关闭，Chrome 与 Claude 会立刻断网，绝不直连。" "White"
Log-Info "- Edge、Firefox、微信、腾讯会议等国内直连软件不受任何影响。" "White"
Log-Info ""
Log-Info "建议立即双击【一键实测防直连.bat】做验收检查！" "Cyan"
