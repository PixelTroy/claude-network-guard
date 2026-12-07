#Requires -Version 5.1
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RuleGroup  = "ClaudeGuard-AntiDirect"
$TaskName   = "ClaudeGuard-AntiDirect-AutoSync"
$PersistDir = "C:\ProgramData\ClaudeGuard-AntiDirect"

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "       Windows 10 防直连防火墙 — 一键关闭与清理恢复" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

$rules = @(Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue)
if ($rules.Count -gt 0) {
    $rules | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    Write-Host "[OK] 已删除 $($rules.Count) 条 [$RuleGroup] 防火墙规则。" -ForegroundColor Green
} else {
    Write-Host "[INFO] 当前没有残留的 [$RuleGroup] 防火墙规则。" -ForegroundColor Gray
}

$task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($task) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host "[OK] 已移除自动同步计划任务：$TaskName" -ForegroundColor Green
} else {
    Write-Host "[INFO] 未检测到计划任务：$TaskName" -ForegroundColor Gray
}

if (Test-Path $PersistDir) {
    Remove-Item -Path $PersistDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "[OK] 已清理目录：$PersistDir" -ForegroundColor Green
}

Write-Host ""
Write-Host "已完全恢复！Chrome 与 Claude 的防直连限制已全部解除（未改动系统其他防火墙设置）。" -ForegroundColor Green
