# -*- coding: utf-8 -*-
# 本地全流程测试脚本（作者本机演练 / 录视频前彩排用，不会提交或推送任何东西）
#
# 作用：把当前工作区的代码（包含未提交的修改）做成临时本地 Git 快照，
# 然后用真正的 install.ps1 全流程部署到 C:\dtzk：
#   安装检测 -> 本地快照克隆 -> venv -> 依赖 -> 计划任务开机自启 -> 桌面管理工具
#
# 用法（任意 PowerShell 窗口执行，会自动弹 UAC 申请管理员）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File D:\pycharm\dtzk\pythonProject1\deploy\test_local.ps1
#
# 可选参数：
#   -FreshConfig  不复制本地 config.json，模拟全新用户走一遍首次配置菜单
#
# 测完暂停开机自启（不删任何文件，可恢复）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1
# 彻底移除自启任务和快捷方式（仍保留 C:\dtzk 全部文件）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\uninstall.ps1

param(
    [switch]$FreshConfig
)

$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $argList = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($FreshConfig) { $argList += '-FreshConfig' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    return
}

$scriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectDir = Split-Path -Parent $scriptDir
$InstallDir = 'C:\dtzk'

function Find-Git {
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and (Test-Path $cmd.Source)) { return $cmd.Source }
    foreach ($p in @('C:\Program Files\Git\cmd\git.exe', 'C:\Program Files\Git\bin\git.exe')) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

try { $Host.UI.RawUI.WindowTitle = 'DTZK 本地一键部署测试' } catch {}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "   DTZK 本地全流程测试（不联网拉 GitHub，使用当前工作区代码）" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  工作区：$projectDir"
Write-Host "  目标目录：$InstallDir（与真实一键部署一致）"

# ------------------------------------------------------------ 1. 当前工作区打成本地 Git 快照
$stage = Join-Path $env:TEMP 'dtzk-local-test-repo'
if (Test-Path $stage) { Remove-Item -Path $stage -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory -Path $stage -Force | Out-Null

$items = @(
    'main.py', 'okx_bot.py', 'config.py', 'menu.py', 'notifier.py', 'stats.py',
    'config.example.json', 'requirements.txt', 'README.md', 'LICENSE',
    'test_offline.py', 'test_live.py', '定投做空文档.txt', '.gitignore', 'deploy'
)
Write-Host ""
Write-Host "[快照] 复制当前工作区文件到临时 Git 仓库…" -ForegroundColor Cyan
foreach ($item in $items) {
    $srcPath = Join-Path $projectDir $item
    if (-not (Test-Path $srcPath)) { throw "工作区缺少文件：$srcPath" }
    Copy-Item -Path $srcPath -Destination $stage -Recurse -Force
}

$git = Find-Git
if (-not $git) { throw '未找到 Git，无法创建本地快照。' }
& $git -C $stage init -q
# 本地快照的默认分支必须是 main，和真实 GitHub 仓库保持一致
& $git -C $stage symbolic-ref HEAD refs/heads/main
& $git -C $stage add -A
& $git -C $stage -c user.name=dtzk-test -c user.email=test@local commit -q -m 'local test snapshot'
if ($LASTEXITCODE -ne 0) { throw '创建本地测试快照失败。' }
Write-Host "  [完成] 快照：$stage" -ForegroundColor Green

# ------------------------------------------------------------ 2. 准备测试用配置
if ($FreshConfig) {
    if (-not (Test-Path $InstallDir)) { New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null }
    $targetCfg = Join-Path $InstallDir 'config.json'
    if (Test-Path $targetCfg) {
        $bak = "$targetCfg.bak-" + (Get-Date -Format 'yyyyMMddHHmmss')
        Move-Item -Path $targetCfg -Destination $bak -Force
        Write-Host "  [FreshConfig] 已把旧配置改名备份到 $bak（没有删除）" -ForegroundColor Yellow
    }
    # 生成一份空白配置（从 config.example.json 来，清空 API 凭证）并写入本地代理，
    # 这样安装时会进入首次登录/配置菜单，配好后 SYSTEM 服务也能连上 OKX。
    $cfg = Get-Content -Path (Join-Path $projectDir 'config.example.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $cfg.api.api_key = ''
    $cfg.api.secret_key = ''
    $cfg.api.passphrase = ''
    $cfg.api.flag = '1'
    $sys = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($sys -and $sys.ProxyEnable -eq 1 -and $sys.ProxyServer) {
        $proxy = [string]$sys.ProxyServer
        if ($proxy -notmatch '^https?://') { $proxy = "http://$proxy" }
        if ($cfg.runtime.PSObject.Properties.Name -contains 'proxy') {
            $cfg.runtime.proxy = $proxy
        } else {
            $cfg.runtime | Add-Member -NotePropertyName proxy -NotePropertyValue $proxy
        }
        Write-Host "  [FreshConfig] 已生成空白 config.json 并写入本地代理 $proxy" -ForegroundColor Green
    } else {
        Write-Host "  [FreshConfig] 已生成空白 config.json（未检测到系统代理）" -ForegroundColor Yellow
    }
    $json = $cfg | ConvertTo-Json -Depth 20
    [IO.File]::WriteAllText($targetCfg, $json, (New-Object Text.UTF8Encoding($false)))
    Write-Host "  [FreshConfig] 安装时会进入首次登录与配置菜单" -ForegroundColor Yellow
} else {
    $localCfg = Join-Path $projectDir 'config.json'
    if (-not (Test-Path $localCfg)) {
        Write-Host "  [注意] 工作区没有 config.json，安装时会进入首次配置菜单" -ForegroundColor Yellow
    } else {
        if (-not (Test-Path $InstallDir)) { New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null }
        $targetCfg = Join-Path $InstallDir 'config.json'
        if (Test-Path $targetCfg) {
            Write-Host "  [配置] 检测到 $targetCfg 已存在，沿用现有测试配置" -ForegroundColor Green
        } else {
            $cfg = Get-Content -Path $localCfg -Raw -Encoding UTF8 | ConvertFrom-Json
            # 本机测试时服务以 SYSTEM 运行，拿不到当前用户的 Clash 系统代理，
            # 所以把系统代理显式写进测试配置的 runtime.proxy，服务才能真正连上 OKX。
            $sys = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
            if ($sys -and $sys.ProxyEnable -eq 1 -and $sys.ProxyServer -and -not $cfg.runtime.proxy) {
                $proxy = [string]$sys.ProxyServer
                if ($proxy -notmatch '^https?://') { $proxy = "http://$proxy" }
                if ($cfg.runtime.PSObject.Properties.Name -contains 'proxy') {
                    $cfg.runtime.proxy = $proxy
                } else {
                    $cfg.runtime | Add-Member -NotePropertyName proxy -NotePropertyValue $proxy
                }
                Write-Host "  [配置] 已为测试配置写入本地代理 runtime.proxy = $proxy" -ForegroundColor Green
            }
            $json = $cfg | ConvertTo-Json -Depth 20
            [IO.File]::WriteAllText($targetCfg, $json, (New-Object Text.UTF8Encoding($false)))
            Write-Host "  [配置] 已复制本地 config.json 到 $targetCfg（跳过首次配置）" -ForegroundColor Green
        }
    }
}

# ------------------------------------------------------------ 3. 运行真正的 install.ps1
$env:DTZK_REPO_URL = $stage
$installSrc = [IO.File]::ReadAllText((Join-Path $scriptDir 'install.ps1'), [Text.Encoding]::UTF8)
try {
    & ([scriptblock]::Create($installSrc))
} finally {
    Remove-Item Env:DTZK_REPO_URL -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------ 4. 测试后的提示
$installResult = $global:DTZK_INSTALL_RESULT
Remove-Variable DTZK_INSTALL_RESULT -Scope Global -ErrorAction SilentlyContinue
if ($installResult -ne 'ok') {
    Write-Host ""
    if ($installResult -eq 'cancelled') {
        Write-Host "  已取消：配置尚未完成，后台服务未安装。" -ForegroundColor Yellow
    } else {
        Write-Host "  部署没有成功，请查看上面的报错信息。" -ForegroundColor Red
    }
    Write-Host "  说明：没有删除你的项目文件夹，也没有删除 C:\dtzk 里的已有文件。"
    Write-Host "  修复后重新运行本脚本即可。"
    return
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Yellow
Write-Host "  本地测试部署流程执行完毕" -ForegroundColor Yellow
Write-Host "============================================================" -ForegroundColor Yellow
Write-Host "  管理工具快捷方式：公共桌面「DTZK管理工具」"
Write-Host "  日志文件：$InstallDir\dtzk.log"
Write-Host "  测试完成后暂时关闭开机自启（不删任何文件，可恢复）："
Write-Host "    powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1"
Write-Host "  录视频时顺便隐藏桌面快捷方式和 C:\dtzk 文件夹（仍不删除）："
Write-Host "    powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1 -Hide"
Write-Host "  恢复自启："
Write-Host "    powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1 -Restore"
Write-Host "  彻底移除自启任务和快捷方式（仍保留 C:\dtzk 全部文件）："
Write-Host "    powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\uninstall.ps1"
Write-Host "  本地测试快照（可删）：$stage"
Write-Host ""
