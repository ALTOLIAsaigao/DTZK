# -*- coding: utf-8 -*-
# DTZK 卸载脚本：停止并移除所有 DTZK 实例的开机自启计划任务、清理残留进程、删除桌面快捷方式
# 用法（管理员 PowerShell）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\uninstall.ps1
#
# 安全说明：本脚本不会删除 C:\dtzk，也不会删除任何代码、配置、统计或日志文件
# （多开实例的数据在 C:\dtzk\instances\<名称> 下，同样不会被删除）。
# 如果只是想暂时关闭开机自启（保留计划任务，以后随时恢复），请用 pause_autostart.ps1。

$ErrorActionPreference = 'Stop'
$InstallDir = 'C:\dtzk'
$VenvPy     = Join-Path $InstallDir '.venv\Scripts\python.exe'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $argList = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    return
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "   DTZK 卸载（停止并移除全部实例的开机自启）" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

$tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
    $_.TaskName -eq 'DTZK' -or $_.TaskName -like 'DTZK-*'
})
if ($tasks.Count -gt 0) {
    foreach ($task in $tasks) {
        try { Stop-ScheduledTask -TaskName $task.TaskName -ErrorAction SilentlyContinue } catch {}
        Start-Sleep -Milliseconds 500
        Unregister-ScheduledTask -TaskName $task.TaskName -Confirm:$false
        Write-Host "  [完成] 已停止并移除计划任务 $($task.TaskName)" -ForegroundColor Green
    }
} else {
    Write-Host "  [跳过] 未发现 DTZK 计划任务" -ForegroundColor DarkGray
}

# 清理残留的 DTZK 后台进程（匹配共用 venv 启动的 --run 进程）
$procs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $_.Name -eq 'python.exe' -and $_.CommandLine -and
    $_.CommandLine -like "*$VenvPy*main.py*--run*"
})
if ($procs.Count -gt 0) {
    foreach ($p in $procs) {
        try { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
    Write-Host "  [完成] 已结束 $($procs.Count) 个残留的后台进程" -ForegroundColor Green
}

$desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
if (-not $desktop) { $desktop = Join-Path $env:PUBLIC 'Desktop' }
$lnk = Join-Path $desktop 'DTZK管理工具.lnk'
if (Test-Path $lnk) {
    Remove-Item $lnk -Force -ErrorAction SilentlyContinue
    Write-Host "  [完成] 已删除桌面快捷方式：$lnk" -ForegroundColor Green
} else {
    Write-Host "  [跳过] 未发现桌面快捷方式" -ForegroundColor DarkGray
}

Write-Host ""
Write-Host "  已移除开机自启任务和桌面快捷方式。" -ForegroundColor Yellow
Write-Host "  C:\dtzk 安装目录完整保留（代码、.venv、所有实例的 config.json、stats.json、日志都没动）。" -ForegroundColor Yellow
Write-Host "  卸载完成。" -ForegroundColor Green
