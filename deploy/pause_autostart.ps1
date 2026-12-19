# -*- coding: utf-8 -*-
# 暂时关闭 / 恢复 DTZK 所有实例的开机自启（不删除任何文件和任务，适合录视频/临时停用）
#
# 暂时关闭（停止服务 + 禁用计划任务，不删除 C:\dtzk 和计划任务）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1
#
# 同时隐藏桌面快捷方式、隐藏 C:\dtzk 文件夹（仅设置隐藏属性，不移动不删除，录视频用）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1 -Hide
#
# 恢复：
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1 -Restore

param(
    [switch]$Restore,
    [switch]$Hide
)

$ErrorActionPreference = 'Stop'
$InstallDir = 'C:\dtzk'
$VenvPy     = Join-Path $InstallDir '.venv\Scripts\python.exe'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $argList = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Restore) { $argList += '-Restore' }
    if ($Hide) { $argList += '-Hide' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    return
}

$desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
if (-not $desktop) { $desktop = Join-Path $env:PUBLIC 'Desktop' }
$lnk = Join-Path $desktop 'DTZK管理工具.lnk'

function Get-DtzkTasks {
    return @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
        $_.TaskName -eq 'DTZK' -or $_.TaskName -like 'DTZK-*'
    })
}

function Stop-DtzkProcess {
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -eq 'python.exe' -and $_.CommandLine -and
        $_.CommandLine -like "*$VenvPy*main.py*--run*"
    } | ForEach-Object {
        try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
}

function Set-TaskHidden($taskName, [bool]$hidden) {
    try {
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
        $task.Settings.Hidden = $hidden
        Set-ScheduledTask -TaskName $taskName -Settings $task.Settings | Out-Null
    } catch {
        # 个别系统版本不支持直接改 Hidden，忽略即可，不影响禁用/恢复
    }
}

Write-Host ""
if ($Restore) {
    Write-Host "正在恢复 DTZK 开机自启…" -ForegroundColor Cyan

    if (Test-Path $InstallDir) {
        try { & attrib.exe -h $InstallDir | Out-Null } catch {}
    }
    if (Test-Path $lnk) {
        try { & attrib.exe -h $lnk | Out-Null } catch {}
    }

    $tasks = @(Get-DtzkTasks)
    if ($tasks.Count -gt 0) {
        foreach ($task in $tasks) {
            $name = $task.TaskName
            Set-TaskHidden $name $false
            Enable-ScheduledTask -TaskName $name | Out-Null
            Write-Host "  [完成] 计划任务 $name 已重新启用" -ForegroundColor Green
            Start-ScheduledTask -TaskName $name
        }
        Start-Sleep -Seconds 3
        $procs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -eq 'python.exe' -and $_.CommandLine -and
            $_.CommandLine -like "*$VenvPy*main.py*--run*"
        })
        if ($procs.Count -gt 0) {
            Write-Host "  [完成] 已启动 $($procs.Count) 个后台服务进程" -ForegroundColor Green
        } else {
            Write-Host "  [注意] 暂时没检测到后台进程，可打开桌面「DTZK管理工具」查看状态" -ForegroundColor Yellow
        }
    } else {
        Write-Host "  [注意] 没有找到 DTZK 计划任务，请打开桌面「DTZK管理工具」完成配置并启动，或重新运行一键部署脚本。" -ForegroundColor Yellow
    }
    Write-Host ""
    Write-Host "  恢复完成。" -ForegroundColor Green
    return
}

Write-Host "正在临时关闭 DTZK 开机自启（不删除任何文件）…" -ForegroundColor Cyan
$tasks = @(Get-DtzkTasks)
if ($tasks.Count -gt 0) {
    foreach ($task in $tasks) {
        $name = $task.TaskName
        try { Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue } catch {}
        Start-Sleep -Milliseconds 500
        Disable-ScheduledTask -TaskName $name | Out-Null
        Write-Host "  [完成] 已停止并禁用计划任务 $name（任务本身保留，可随时恢复）" -ForegroundColor Green
    }
    Start-Sleep -Milliseconds 500
    Stop-DtzkProcess
} else {
    Write-Host "  [跳过] 未发现 DTZK 计划任务" -ForegroundColor DarkGray
}

if ($Hide) {
    if (Test-Path $lnk) {
        try { & attrib.exe +h $lnk | Out-Null } catch {}
        Write-Host "  [完成] 已隐藏桌面快捷方式（文件仍在原处）" -ForegroundColor Green
    }
    if (Test-Path $InstallDir) {
        try { & attrib.exe +h $InstallDir | Out-Null } catch {}
        Write-Host "  [完成] 已隐藏 $InstallDir 文件夹（文件仍在原处，只是资源管理器里不显示）" -ForegroundColor Green
    }
    foreach ($task in $tasks) { Set-TaskHidden $task.TaskName $true }
}

Write-Host ""
Write-Host "  已临时关闭开机自启，所有文件都完整保留。" -ForegroundColor Yellow
Write-Host "  恢复命令：" -ForegroundColor Yellow
Write-Host "    powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1 -Restore" -ForegroundColor Yellow
Write-Host ""
