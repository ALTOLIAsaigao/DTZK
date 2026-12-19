# -*- coding: utf-8 -*-
# DTZK 管理工具（桌面快捷方式「DTZK管理工具」启动）
# 统一管理所有合约实例：
#   - 主实例 main：数据目录 C:\dtzk（计划任务 DTZK）
#   - 多开实例 <name>：数据目录 C:\dtzk\instances\<name>（计划任务 DTZK-<name>）
#   所有实例共用同一份源码和 .venv，更新脚本只需更新一次。

$ErrorActionPreference = 'Stop'
$InstallDir    = 'C:\dtzk'
$InstancesRoot = Join-Path $InstallDir 'instances'
$VenvPy        = Join-Path $InstallDir '.venv\Scripts\python.exe'
$ReqFile       = Join-Path $InstallDir 'requirements.txt'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`""
    )
    return
}

try { $Host.UI.RawUI.WindowTitle = 'DTZK 管理工具' } catch {}

function Find-Git {
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and (Test-Path $cmd.Source)) { return $cmd.Source }
    foreach ($p in @('C:\Program Files\Git\cmd\git.exe', 'C:\Program Files\Git\bin\git.exe')) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

# ---------------------------------------------------------------- 实例发现

function Get-Instances {
    $result = @()
    $primaryCfg = Join-Path $InstallDir 'config.json'
    # 首次一键部署后 C:\dtzk 可能还没有 config.json，此时也要列出主实例，
    # 用户才能通过「配置 / 修改某个实例」完成首次配置。
    if ((Test-Path $primaryCfg) -or (Test-Path (Join-Path $InstallDir 'main.py'))) {
        $result += [pscustomobject]@{
            Name     = 'main'
            DataDir  = $InstallDir
            TaskName = 'DTZK'
            Args     = '-u main.py --run'
        }
    }
    if (Test-Path $InstancesRoot) {
        Get-ChildItem $InstancesRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object {
            $cfg = Join-Path $_.FullName 'config.json'
            if (Test-Path $cfg) {
                $result += [pscustomobject]@{
                    Name     = $_.Name
                    DataDir  = $_.FullName
                    TaskName = 'DTZK-' + $_.Name
                    Args     = '-u main.py --run --data-dir "' + $_.FullName + '"'
                }
            }
        }
    }
    return $result
}

function Get-InstanceContract($inst) {
    try {
        $j = Get-Content -Path (Join-Path $inst.DataDir 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($j.contract -and $j.contract.inst_id) { return [string]$j.contract.inst_id }
    } catch {}
    return '未配置'
}

function Test-ConfigCompleteAt([string]$cfgPath) {
    if (-not (Test-Path $cfgPath)) { return $false }
    try { $j = Get-Content -Path $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $false }
    if (-not $j.api -or -not $j.api.api_key) { return $false }
    if (-not $j.time -or -not $j.time.start_date -or -not $j.time.end_date) { return $false }
    if (-not $j.time.times -or @($j.time.times).Count -eq 0) { return $false }
    return $true
}

function Apply-SystemProxyIfMissing([string]$cfgPath) {
    # 服务以 SYSTEM 身份运行不会继承当前用户的系统代理；如果配置里没填 proxy
    # 但本机系统代理是开启的，自动把它写进 runtime.proxy（境外无系统代理时不受影响）。
    if (-not (Test-Path $cfgPath)) { return }
    try {
        $j = Get-Content -Path $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $j.runtime) { return }
        if ($j.runtime.PSObject.Properties.Name -contains 'proxy' -and $j.runtime.proxy) { return }
        $sys = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        if (-not $sys -or $sys.ProxyEnable -ne 1 -or -not $sys.ProxyServer) { return }
        $proxy = [string]$sys.ProxyServer
        if ($proxy -notmatch '^https?://') { $proxy = 'http://' + $proxy }
        if ($j.runtime.PSObject.Properties.Name -contains 'proxy') {
            $j.runtime.proxy = $proxy
        } else {
            $j.runtime | Add-Member -NotePropertyName proxy -NotePropertyValue $proxy
        }
        $json = $j | ConvertTo-Json -Depth 20
        [IO.File]::WriteAllText($cfgPath, $json, (New-Object Text.UTF8Encoding($false)))
        Write-Host "  检测到本机系统代理，已自动写入 runtime.proxy = $proxy" -ForegroundColor DarkGray
    } catch {}
}

# ---------------------------------------------------------------- 进程与任务

function Get-InstanceProcess($inst) {
    $all = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -eq 'python.exe' -and $_.CommandLine -and
        $_.CommandLine -like "*$VenvPy*main.py*--run*"
    })
    if ($inst.Name -eq 'main') {
        return @($all | Where-Object { $_.CommandLine -notlike '*--data-dir*' })
    }
    return @($all | Where-Object { $_.CommandLine -like "*--data-dir*$($inst.DataDir)*" })
}

function Test-InstanceRunning($inst) {
    return (@(Get-InstanceProcess $inst).Count -gt 0)
}

function Register-InstanceTask($inst) {
    if (-not (Test-Path $VenvPy)) { throw "未找到 $VenvPy，请先重新运行一键部署命令。" }
    $action = New-ScheduledTaskAction -Execute $VenvPy -Argument $inst.Args -WorkingDirectory $InstallDir
    $trigger = New-ScheduledTaskTrigger -AtStartup
    try { $trigger.Delay = 'PT30S' } catch {}
    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
        -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $inst.TaskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal `
        -Description "DTZK OKX 定投策略 - $($inst.Name)（开机自启，崩溃自动重启）" -Force | Out-Null
}

function Stop-Instance($inst, [switch]$Quiet) {
    $task = Get-ScheduledTask -TaskName $inst.TaskName -ErrorAction SilentlyContinue
    if ($task) {
        try { Stop-ScheduledTask -TaskName $inst.TaskName -ErrorAction SilentlyContinue } catch {}
        Start-Sleep -Milliseconds 700
    }
    $procs = @(Get-InstanceProcess $inst)
    foreach ($p in $procs) {
        try { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
    Start-Sleep -Milliseconds 300
    if (-not $Quiet) { Write-Host "  [$($inst.Name)] 已停止。" -ForegroundColor Yellow }
}

function Start-Instance($inst, [switch]$Quiet) {
    if (-not (Test-Path $VenvPy)) {
        Write-Host "  未找到 $VenvPy，请先重新运行一键部署命令。" -ForegroundColor Red
        return
    }
    if (-not (Test-ConfigCompleteAt (Join-Path $inst.DataDir 'config.json'))) {
        if (-not $Quiet) {
            Write-Host "  [$($inst.Name)] 尚未完成配置（需要 API Key、开始/结束日期、至少一个定投时间点），请先选「1」完成配置。" -ForegroundColor Yellow
        }
        return
    }
    if (Test-InstanceRunning $inst) {
        if (-not $Quiet) { Write-Host "  [$($inst.Name)] 已经在运行中。" -ForegroundColor Green }
        return
    }
    if (-not (Get-ScheduledTask -TaskName $inst.TaskName -ErrorAction SilentlyContinue)) {
        Register-InstanceTask $inst
    }
    Start-ScheduledTask -TaskName $inst.TaskName
    Start-Sleep -Seconds 2
    if (Test-InstanceRunning $inst) {
        if (-not $Quiet) { Write-Host "  [$($inst.Name)] 已启动。" -ForegroundColor Green }
    } else {
        Write-Host "  [$($inst.Name)] 未检测到运行中的进程，请查看日志排查。" -ForegroundColor Red
        Show-Log $inst 20
    }
}

# ---------------------------------------------------------------- 展示 / 日志

function Show-Log($inst, $lines = 30) {
    $logFile = Join-Path $inst.DataDir 'dtzk.log'
    if (-not (Test-Path $logFile)) {
        Write-Host "  [$($inst.Name)] 暂无日志文件（$logFile）。" -ForegroundColor DarkGray
        return
    }
    Write-Host ""
    Write-Host "---- [$($inst.Name)] $logFile 最近 $lines 行 ----" -ForegroundColor DarkGray
    Get-Content -Path $logFile -Tail $lines -Encoding UTF8 -ErrorAction SilentlyContinue
    Write-Host "------------------------------------------------------------" -ForegroundColor DarkGray
}

function Show-Status {
    $insts = @(Get-Instances)
    Write-Host ""
    Write-Host "================ 全部实例状态 ================" -ForegroundColor Cyan
    if ($insts.Count -eq 0) {
        Write-Host "  未发现任何已配置的实例。" -ForegroundColor Yellow
    }
    foreach ($inst in $insts) {
        $running = Test-InstanceRunning $inst
        $task = Get-ScheduledTask -TaskName $inst.TaskName -ErrorAction SilentlyContinue
        $contract = Get-InstanceContract $inst
        $runText = if ($running) { '运行中' } else { '未运行' }
        $taskText = if ($task) { [string]$task.State } else { '任务未安装' }
        $color = if ($running) { 'Green' } else { 'Yellow' }
        Write-Host ("  [{0}] 合约: {1}  服务: {2}  计划任务: {3}" -f $inst.Name, $contract, $runText, $taskText) -ForegroundColor $color
        Write-Host ("         数据目录: {0}" -f $inst.DataDir) -ForegroundColor DarkGray
        Write-Host ("         任务名  : {0}" -f $inst.TaskName) -ForegroundColor DarkGray
    }
    Write-Host "==============================================" -ForegroundColor Cyan
}

function Select-Instance([string]$title = '请选择实例') {
    $insts = @(Get-Instances)
    if ($insts.Count -eq 0) {
        Write-Host "  没有可用实例。" -ForegroundColor Yellow
        return $null
    }
    if ($insts.Count -eq 1) { return $insts[0] }
    Write-Host ""
    for ($i = 0; $i -lt $insts.Count; $i++) {
        $inst = $insts[$i]
        Write-Host ("  {0}. [{1}] {2}" -f ($i + 1), $inst.Name, (Get-InstanceContract $inst))
    }
    while ($true) {
        $sel = Read-Host "  $title（输入序号，回车默认 1）"
        if ($sel -eq '') { return $insts[0] }
        if ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $insts.Count) {
            return $insts[[int]$sel - 1]
        }
        Write-Host "  输入无效，请重新选择。" -ForegroundColor Yellow
    }
}

# ---------------------------------------------------------------- 操作

function Edit-Config {
    if (-not (Test-Path $VenvPy)) {
        Write-Host "  未找到 $VenvPy，请先重新运行一键部署命令。" -ForegroundColor Red
        return
    }
    $inst = Select-Instance '请选择要修改配置的实例'
    if (-not $inst) { return }
    $wasRunning = Test-InstanceRunning $inst
    if ($wasRunning) {
        Write-Host "  先停止 [$($inst.Name)]，避免修改配置时冲突…" -ForegroundColor Yellow
        Stop-Instance $inst -Quiet
    }
    $env:PYTHONIOENCODING = 'utf-8'
    $env:PYTHONUTF8 = '1'
    Push-Location $InstallDir
    try {
        if ($inst.Name -eq 'main') {
            & $VenvPy main.py --edit
        } else {
            & $VenvPy main.py --edit --data-dir $inst.DataDir
        }
    } finally {
        Pop-Location
    }
    $cfgPath = Join-Path $inst.DataDir 'config.json'
    if (-not (Test-ConfigCompleteAt $cfgPath)) {
        Write-Host ""
        Write-Host "  [$($inst.Name)] 配置还不完整（需要 API Key、开始/结束日期、至少一个定投时间点），未启动后台服务。" -ForegroundColor Yellow
        Write-Host "  之后在管理工具里再选「1」继续配置即可。" -ForegroundColor Yellow
        if ($wasRunning) {
            $ans = Read-Host "  是否用原有配置重新启动 [$($inst.Name)]？(回车=启动 / 输入 n 不启动)"
            if ($ans -notmatch '^[nN]') { Start-Instance $inst }
        }
        return
    }
    Apply-SystemProxyIfMissing $cfgPath
    if ($wasRunning) {
        Write-Host "  配置已保存，正在重启 [$($inst.Name)]…" -ForegroundColor Cyan
        Start-Instance $inst
    } else {
        $ans = Read-Host "  [$($inst.Name)] 配置已保存，是否现在启动并安装开机自启？(回车=启动 / 输入 n 不启动)"
        if ($ans -notmatch '^[nN]') { Start-Instance $inst }
    }
}

function Show-InstanceLog {
    $inst = Select-Instance '请选择要查看日志的实例'
    if (-not $inst) { return }
    Show-Log $inst 40
}

function Add-Instance {
    if (-not (Test-Path $VenvPy)) {
        Write-Host "  未找到 $VenvPy，请先重新运行一键部署命令。" -ForegroundColor Red
        return
    }
    Write-Host ""
    Write-Host "=============== 新增合约实例（多开） ===============" -ForegroundColor Cyan
    Write-Host "  每个实例是一个独立进程，负责一个合约；源码和 .venv 共用，不用复制代码。"
    Write-Host "  所有实例可直接共用同一个 OKX API Key，无需新建多个。"
    Write-Host "  多实例请在「系统设置 → 安全边际检测间隔」调为 60~120 秒（10+ 实例 300 秒）。"
    Write-Host "====================================================" -ForegroundColor Cyan

    $name = ''
    while ($true) {
        $inputName = (Read-Host "请输入实例名称（英文字母/数字/下划线，如 btc；直接回车取消）").Trim()
        if ($inputName -eq '') { return }
        if ($inputName -notmatch '^[A-Za-z0-9_]{1,24}$') {
            Write-Host "  名称不合法：只能包含英文字母、数字、下划线，长度 1~24。" -ForegroundColor Yellow
            continue
        }
        if ($inputName -ieq 'main') {
            Write-Host "  'main' 是主实例的保留名称，请换一个，比如 btc。" -ForegroundColor Yellow
            continue
        }
        $dataDir = Join-Path $InstancesRoot $inputName
        if (Test-Path $dataDir) {
            $existingCfg = Join-Path $dataDir 'config.json'
            if (Test-ConfigCompleteAt $existingCfg) {
                Write-Host "  实例目录已存在且已配置完成：$dataDir，请换一个名称。" -ForegroundColor Yellow
                continue
            }
            Write-Host "  目录 $dataDir 已存在但配置未完成，将沿用该目录继续配置。" -ForegroundColor Yellow
        }
        $name = $inputName
        break
    }

    $dataDir = Join-Path $InstancesRoot $name
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $inst = [pscustomobject]@{
        Name     = $name
        DataDir  = $dataDir
        TaskName = 'DTZK-' + $name
        Args     = '-u main.py --run --data-dir "' + $dataDir + '"'
    }

    Write-Host ""
    Write-Host "接下来打开 [$name] 实例的配置菜单（登录、合约、时间、暂停、推送等）。" -ForegroundColor Cyan
    Write-Host "配好后选择「退出」，会自动注册并启动这个实例。" -ForegroundColor Cyan
    $env:PYTHONIOENCODING = 'utf-8'
    $env:PYTHONUTF8 = '1'
    Push-Location $InstallDir
    try {
        & $VenvPy main.py --edit --data-dir $dataDir
    } finally {
        Pop-Location
    }

    $cfgPath = Join-Path $dataDir 'config.json'
    if (-not (Test-ConfigCompleteAt $cfgPath)) {
        Write-Host ""
        Write-Host "  [$name] 配置还没完成（需要 API Key、开始/结束日期、至少一个定投时间点），未注册后台服务。" -ForegroundColor Yellow
        Write-Host "  目录 $dataDir 已保留，之后可以在管理工具里重新配置或再次新增。" -ForegroundColor Yellow
        return
    }

    Apply-SystemProxyIfMissing $cfgPath
    Register-InstanceTask $inst
    Write-Host "  [$name] 计划任务已注册: $($inst.TaskName)（开机自启，崩溃 1 分钟后自动重启）" -ForegroundColor Green
    Start-Instance $inst
}

function Stop-AllInstances {
    $insts = @(Get-Instances)
    if ($insts.Count -eq 0) { Write-Host "  没有可用实例。" -ForegroundColor Yellow; return }
    foreach ($inst in $insts) { Stop-Instance $inst -Quiet }
    Write-Host "  已停止全部 $($insts.Count) 个实例。" -ForegroundColor Yellow
}

function Start-AllInstances {
    $insts = @(Get-Instances)
    if ($insts.Count -eq 0) { Write-Host "  没有可用实例。" -ForegroundColor Yellow; return }
    foreach ($inst in $insts) { Start-Instance $inst }
}

function Restart-AllInstances {
    $insts = @(Get-Instances)
    if ($insts.Count -eq 0) { Write-Host "  没有可用实例。" -ForegroundColor Yellow; return }
    foreach ($inst in $insts) { Stop-Instance $inst -Quiet }
    foreach ($inst in $insts) { Start-Instance $inst }
}

function Update-Dtzk {
    $git = Find-Git
    if (-not $git) {
        Write-Host "  未找到 Git，请重新运行一键部署命令。" -ForegroundColor Red
        return
    }
    $insts = @(Get-Instances)
    $wasRunning = @()
    foreach ($inst in $insts) {
        if (Test-InstanceRunning $inst) { $wasRunning += $inst.Name }
    }
    if ($insts.Count -gt 0) {
        Write-Host "  先停止全部实例，避免更新文件冲突…" -ForegroundColor Yellow
        foreach ($inst in $insts) { Stop-Instance $inst -Quiet }
    }

    Write-Host "  正在拉取最新代码（所有实例共用同一份代码，只需更新一次）…" -ForegroundColor Cyan
    & $git -C $InstallDir pull --ff-only
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  更新失败：本地文件有改动或网络异常。下面显示 git 报错信息：" -ForegroundColor Red
        foreach ($inst in $insts) {
            if ($wasRunning -contains $inst.Name) { Start-Instance $inst }
        }
        return
    }

    if (Test-Path $ReqFile) {
        Write-Host "  同步更新依赖…" -ForegroundColor Cyan
        & $VenvPy -m pip install --disable-pip-version-check --no-warn-script-location -r $ReqFile -i https://pypi.tuna.tsinghua.edu.cn/simple --trusted-host pypi.tuna.tsinghua.edu.cn
        if ($LASTEXITCODE -ne 0) {
            & $VenvPy -m pip install --disable-pip-version-check --no-warn-script-location -r $ReqFile
        }
    }

    foreach ($inst in $insts) {
        if ($wasRunning -contains $inst.Name) {
            Write-Host "  重启之前正在运行的实例 [$($inst.Name)]…" -ForegroundColor Cyan
            Start-Instance $inst
        }
    }
    if ($wasRunning.Count -eq 0) {
        Write-Host "  代码已更新。当前没有正在运行的实例。" -ForegroundColor Green
    } else {
        Write-Host "  更新完成：代码 1 份，实例 $($insts.Count) 个，已重启 $($wasRunning.Count) 个。" -ForegroundColor Green
    }
}

function Reinstall-AllTasks {
    $insts = @(Get-Instances)
    if ($insts.Count -eq 0) { Write-Host "  没有可用实例。" -ForegroundColor Yellow; return }
    foreach ($inst in $insts) {
        if (-not (Test-ConfigCompleteAt (Join-Path $inst.DataDir 'config.json'))) {
            Write-Host "  [$($inst.Name)] 尚未完成配置，跳过（先选「1」完成配置）。" -ForegroundColor Yellow
            continue
        }
        if (Test-InstanceRunning $inst) { Stop-Instance $inst -Quiet }
        Register-InstanceTask $inst
        Write-Host "  [$($inst.Name)] 已重新注册任务 $($inst.TaskName)" -ForegroundColor Green
        Start-Instance $inst -Quiet
    }
    Write-Host "  已配置实例的自启任务已重装并启动。" -ForegroundColor Green
}

# ---------------------------------------------------------------- 主循环

$menu = @"

============================================================
   DTZK 定投脚本 · 管理工具（支持多合约多开）
   安装目录：$InstallDir
============================================================
   1. 配置 / 修改某个实例（首次使用选这个）
   2. 查看全部实例运行状态
   3. 查看某个实例最近日志
   4. 新增合约实例（多开）
   5. 启动全部实例
   6. 停止全部实例
   7. 重启全部实例
   8. 更新脚本到最新版（更新一次，重启所有实例）
   9. 重装所有实例的开机自启任务
   10. 打开安装目录
   0. 退出
============================================================
"@

while ($true) {
    Write-Host $menu -ForegroundColor Cyan
    $choice = (Read-Host "请选择 [0-10]").Trim()
    Write-Host ""
    try {
        switch ($choice) {
            '1'  { Edit-Config }
            '2'  { Show-Status }
            '3'  { Show-InstanceLog }
            '4'  { Add-Instance }
            '5'  { Start-AllInstances }
            '6'  { Stop-AllInstances }
            '7'  { Restart-AllInstances }
            '8'  { Update-Dtzk }
            '9'  { Reinstall-AllTasks }
            '10' { Start-Process explorer.exe -ArgumentList $InstallDir }
            '0'  { break }
            default { Write-Host "  输入无效，请输入 0-10 的数字。" -ForegroundColor Yellow }
        }
    } catch {
        Write-Host "  操作出错：$($_.Exception.Message)" -ForegroundColor Red
    }
    if ($choice -eq '0') { break }
    Write-Host ""
    Read-Host "按回车返回主菜单" | Out-Null
}
