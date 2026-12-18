# -*- coding: utf-8 -*-
# DTZK 一键部署脚本（Windows Server 2019/2022/2025，境外服务器直接运行，无需代理）
# 用法（在服务器的 PowerShell 或 CMD 中执行一行）：
#   powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=3072; iex([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://raw.githubusercontent.com/ALTOLIAsaigao/DTZK/main/deploy/install.ps1')))"
#
# 脚本会完成：
#   1. 安装 Git（没有的话）
#   2. 安装 Python 3.12（没有的话）
#   3. 把 DTZK 开源脚本拉到 C:\dtzk
#   4. 创建虚拟环境并安装依赖（清华源 → 阿里源 → 官方源自动重试）
#   5. 首次运行时打开配置菜单
#   6. 注册 Windows 计划任务实现开机自启 + 崩溃自动重启
#   7. 在公共桌面创建「DTZK管理工具」快捷方式

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

# ---------------------------------------------------------------- 常量
# 默认拉取 GitHub 仓库；本地测试脚本会通过环境变量 DTZK_REPO_URL 指向本地快照
$RepoUrl    = if ($env:DTZK_REPO_URL) { $env:DTZK_REPO_URL } else { 'https://github.com/ALTOLIAsaigao/DTZK.git' }
$InstallDir = 'C:\dtzk'
$TaskName   = 'DTZK'
$GitSetupUrl    = 'https://github.com/git-for-windows/git/releases/download/v2.47.1.windows.1/Git-2.47.1-64-bit.exe'
$PythonSetupUrl = 'https://www.python.org/ftp/python/3.12.8/python-3.12.8-amd64.exe'

$VenvDir = Join-Path $InstallDir '.venv'
$VenvPy  = Join-Path $VenvDir 'Scripts\python.exe'

function Write-Step($n, $text) {
    Write-Host ""
    Write-Host "[$n/6] $text" -ForegroundColor Cyan
}
function Write-Ok($text)   { Write-Host "  [完成] $text" -ForegroundColor Green }
function Write-Warn2($text) { Write-Host "  [注意] $text" -ForegroundColor Yellow }

function Download-File($url, $outFile, $label) {
    for ($i = 1; $i -le 3; $i++) {
        try {
            if (Test-Path $outFile) { Remove-Item $outFile -Force -ErrorAction SilentlyContinue }
            Invoke-WebRequest -Uri $url -OutFile $outFile -UseBasicParsing -TimeoutSec 300
            if ((Test-Path $outFile) -and ((Get-Item $outFile).Length -gt 0)) { return }
            throw '下载文件为空'
        } catch {
            if ($i -ge 3) { throw "$label 下载失败：$($_.Exception.Message)" }
            Write-Host "  下载失败（第 $i 次），3 秒后重试…" -ForegroundColor Yellow
            Start-Sleep -Seconds 3
        }
    }
}

function Find-Git {
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and (Test-Path $cmd.Source)) { return $cmd.Source }
    foreach ($p in @('C:\Program Files\Git\cmd\git.exe', 'C:\Program Files\Git\bin\git.exe')) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

function Find-Python {
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($name in @('python.exe', 'python3.exe')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd -and $cmd.Source) { [void]$candidates.Add($cmd.Source) }
    }
    $pyLauncher = Get-Command py.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pyLauncher) {
        try {
            $p = & $pyLauncher.Source -3 -c "import sys; print(sys.executable)" 2>$null
            if ($LASTEXITCODE -eq 0 -and $p) { [void]$candidates.Add($p.Trim()) }
        } catch {}
    }
    foreach ($base in @('C:\Program Files', 'C:\Program Files (x86)')) {
        if (-not (Test-Path $base)) { continue }
        Get-ChildItem $base -Directory -Filter 'Python3*' -ErrorAction SilentlyContinue | ForEach-Object {
            [void]$candidates.Add((Join-Path $_.FullName 'python.exe'))
        }
    }
    foreach ($c in $candidates) {
        if (-not $c) { continue }
        if ($c -like '*WindowsApps*') { continue }   # 跳过微软商店占位符
        if (-not (Test-Path $c)) { continue }
        try {
            $ver = & $c -c "import sys, venv; print('%d.%d' % sys.version_info[:2])" 2>$null
            if ($LASTEXITCODE -ne 0 -or -not $ver) { continue }
            $parts = ($ver.Trim()) -split '\.'
            if ([int]$parts[0] -eq 3 -and [int]$parts[1] -ge 10) { return $c }
        } catch {}
    }
    return $null
}

function Refresh-Path {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = $machine + ';' + $user
}

function Stop-DtzkTask {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task) {
        try { Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue } catch {}
        Start-Sleep -Milliseconds 800
    }
    # 兜底：结束本实例残留的 python 进程（只匹配 C:\dtzk\.venv 下的进程）
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -eq 'python.exe' -and $_.CommandLine -and
        $_.CommandLine -like "*$VenvPy*main.py*"
    } | ForEach-Object {
        try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
    Start-Sleep -Milliseconds 300
}

function Register-DtzkTask {
    $action = New-ScheduledTaskAction -Execute $VenvPy -Argument '-u main.py --run' -WorkingDirectory $InstallDir
    $trigger = New-ScheduledTaskTrigger -AtStartup
    try { $trigger.Delay = 'PT30S' } catch {}
    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
        -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal `
        -Description 'DTZK OKX 定投策略（开机自启，崩溃自动重启）' -Force | Out-Null
}

function Test-ConfigComplete {
    $path = Join-Path $InstallDir 'config.json'
    if (-not (Test-Path $path)) { return $false }
    try {
        $j = Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch { return $false }
    if (-not $j.api -or -not $j.api.api_key) { return $false }
    if (-not $j.time -or -not $j.time.start_date -or -not $j.time.end_date) { return $false }
    if (-not $j.time.times -or @($j.time.times).Count -eq 0) { return $false }
    return $true
}

function Get-ConfiguredProxy {
    $path = Join-Path $InstallDir 'config.json'
    if (-not (Test-Path $path)) { return '' }
    try {
        $j = Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($j.runtime -and $j.runtime.proxy) { return [string]$j.runtime.proxy }
    } catch {}
    return ''
}

function Test-OkxReachable([string]$ProxyUrl = '') {
    # 检测服务器能否访问 OKX；有配置代理时按配置代理测，避免国内服务器误报
    try {
        $req = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create('https://www.okx.com/api/v5/public/time')
        $req.Method = 'GET'
        $req.Timeout = 8000
        $req.ReadWriteTimeout = 8000
        $req.UserAgent = 'dtzk-install-check'
        if ($ProxyUrl) {
            $req.Proxy = New-Object System.Net.WebProxy($ProxyUrl)
        }
        $resp = $req.GetResponse()
        try { return ([int]$resp.StatusCode -eq 200) } finally { $resp.Close() }
    } catch {
        return $false
    }
}

function New-DesktopShortcut {
    $desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
    if (-not $desktop) { $desktop = Join-Path $env:PUBLIC 'Desktop' }
    $lnkPath = Join-Path $desktop 'DTZK管理工具.lnk'
    $ws = New-Object -ComObject WScript.Shell
    $lnk = $ws.CreateShortcut($lnkPath)
    $lnk.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $lnk.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$InstallDir\deploy\manage.ps1`""
    $lnk.WorkingDirectory = $InstallDir
    $lnk.Description = 'DTZK 定投脚本管理工具（修改配置 / 启停服务 / 查看日志 / 更新）'
    $iconPath = Join-Path $InstallDir 'deploy\icons\dtzk.ico'
    if (Test-Path $iconPath) {
        $lnk.IconLocation = "$iconPath,0"
    } else {
        $lnk.IconLocation = (Join-Path $env:SystemRoot 'System32\shell32.dll') + ',21'
    }
    $lnk.Save()
    return $lnkPath
}

function Main {
    $script:InstallResult = 'ok'
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "   DTZK 定投做空脚本 · 一键部署" -ForegroundColor Cyan
    Write-Host "   安装目录：$InstallDir" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        throw '请用管理员身份打开 PowerShell 后再运行部署命令。'
    }

    # 时区设为北京时间，方便看日志（脚本调度时区本身由 config.json 固定为 Asia/Shanghai）
    try { & tzutil.exe /s 'China Standard Time' | Out-Null } catch {}

    # 如果之前装过，先停掉服务，避免更新文件时占用
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Write-Host ""
        Write-Host "检测到已安装过 DTZK，先停止现有后台服务…" -ForegroundColor Yellow
        Stop-DtzkTask
    }

    # ------------------------------------------------------------ 1. Git
    Write-Step 1 '检查 / 安装 Git'
    $git = Find-Git
    if (-not $git) {
        Write-Host "  未检测到 Git，正在下载安装（约 65MB，请耐心等待）…"
        $gitSetup = Join-Path $env:TEMP 'dtzk-git-setup.exe'
        Download-File $GitSetupUrl $gitSetup 'Git 安装包'
        $p = Start-Process -FilePath $gitSetup -ArgumentList '/VERYSILENT','/NORESTART','/SP-','/SUPPRESSMSGBOXES' -Wait -PassThru
        Remove-Item $gitSetup -Force -ErrorAction SilentlyContinue
        Refresh-Path
        $git = Find-Git
        if (-not $git) { throw "Git 安装失败（退出码 $($p.ExitCode)）。" }
    }
    Write-Ok "Git: $git"

    # ------------------------------------------------------------ 2. Python
    Write-Step 2 '检查 / 安装 Python 3'
    $python = Find-Python
    if (-not $python) {
        Write-Host "  未检测到 Python 3.10+，正在下载安装 Python 3.12（约 25MB）…"
        $pySetup = Join-Path $env:TEMP 'dtzk-python-setup.exe'
        Download-File $PythonSetupUrl $pySetup 'Python 安装包'
        $p = Start-Process -FilePath $pySetup -ArgumentList '/quiet','InstallAllUsers=1','PrependPath=1','Include_test=0' -Wait -PassThru
        Remove-Item $pySetup -Force -ErrorAction SilentlyContinue
        if ($p.ExitCode -ne 0 -and $p.ExitCode -ne 3010) {
            throw "Python 安装失败（退出码 $($p.ExitCode)）。"
        }
        Refresh-Path
        $python = Find-Python
        if (-not $python) { throw 'Python 安装完成但未找到可用的 python.exe，请重启服务器后再运行一次一键命令。' }
    }
    $pyVer = & $python --version 2>&1
    Write-Ok "Python: $python ($pyVer)"

    # ------------------------------------------------------------ 3. 拉取脚本
    Write-Step 3 '下载 / 更新 DTZK 脚本'
    if (-not (Test-Path $InstallDir)) {
        New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    }
    # 判断目录里是否已经是可用的仓库（.git 存在且已配置 origin、有 main.py）；
    # 如果上次安装中断只留下空 .git，就当作全新获取重新初始化，避免卡死。
    $hasRepo = $false
    if (Test-Path (Join-Path $InstallDir '.git')) {
        $originUrl = & $git -C $InstallDir config --get remote.origin.url
        if ($LASTEXITCODE -eq 0 -and $originUrl -and (Test-Path (Join-Path $InstallDir 'main.py'))) {
            $hasRepo = $true
        }
    }
    if ($hasRepo) {
        Write-Host "  已有仓库，拉取最新代码…"
        & $git -C $InstallDir pull --ff-only
        if ($LASTEXITCODE -ne 0) {
            Write-Warn2 'git pull 失败，尝试强制对齐到远程 main（不会动 config.json / stats.json）…'
            & $git -C $InstallDir fetch origin main
            if ($LASTEXITCODE -ne 0) { throw '连接 GitHub 失败，请检查服务器网络后重试。' }
            & $git -C $InstallDir reset --hard origin/main
            if ($LASTEXITCODE -ne 0) { throw '更新代码失败。' }
        }
    } else {
        Write-Host "  正在获取脚本到 $InstallDir …"
        & $git -C $InstallDir init -q
        & $git -C $InstallDir config remote.origin.url $RepoUrl
        & $git -C $InstallDir config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
        & $git -C $InstallDir fetch origin main
        if ($LASTEXITCODE -ne 0) { throw '连接 GitHub 失败，请检查服务器网络后重试。' }
        & $git -C $InstallDir checkout -f -B main origin/main
        if ($LASTEXITCODE -ne 0) { throw '检出代码失败。' }
        & $git -C $InstallDir branch --set-upstream-to=origin/main main | Out-Null
        if ($LASTEXITCODE -ne 0) { throw '设置上游分支失败。' }
    }
    if (-not (Test-Path (Join-Path $InstallDir 'main.py'))) { throw '代码拉取不完整，未找到 main.py。' }
    Write-Ok "代码已就绪: $InstallDir"

    # ------------------------------------------------------------ 4. 依赖
    Write-Step 4 '创建虚拟环境并安装 Python 依赖'
    if (-not (Test-Path $VenvPy)) {
        Write-Host "  创建虚拟环境 .venv …"
        & $python -m venv $VenvDir
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $VenvPy)) { throw '创建虚拟环境失败。' }
    }
    Write-Host "  安装依赖（约 1~2 分钟）…"
    $reqFile = Join-Path $InstallDir 'requirements.txt'
    $pipOk = $false
    foreach ($idx in @('https://pypi.tuna.tsinghua.edu.cn/simple', 'https://mirrors.aliyun.com/pypi/simple/', '')) {
        $pipArgs = @('-m','pip','install','--disable-pip-version-check','--no-warn-script-location','-r',$reqFile)
        if ($idx) {
            $hostName = ([Uri]$idx).Host
            $pipArgs += @('-i', $idx, '--trusted-host', $hostName)
        }
        & $VenvPy @pipArgs
        if ($LASTEXITCODE -eq 0) { $pipOk = $true; break }
        Write-Warn2 '当前源安装失败，换下一个源重试…'
    }
    if (-not $pipOk) { throw '依赖安装失败，请检查服务器网络后重试。' }
    & $VenvPy -c "import okx, requests, questionary, tzdata" 2>$null
    if ($LASTEXITCODE -ne 0) { throw '依赖校验失败，请重新运行一键部署命令。' }
    Write-Ok '依赖安装完成'

    # ------------------------------------------------------------ 5. 配置
    Write-Step 5 '配置策略'
    $cfgProxy = Get-ConfiguredProxy
    if (Test-OkxReachable $cfgProxy) {
        Write-Ok 'OKX 连接检测通过'
    } else {
        Write-Host ""
        Write-Host "  [注意] 当前服务器无法连接 OKX（www.okx.com 访问失败）！" -ForegroundColor Yellow
        Write-Host "  最常见原因：买成了国内地域服务器，大陆网络直连不了 OKX。" -ForegroundColor Yellow
        Write-Host "  一键部署本身已经装好，但接下来配置 API 前需要先准备代理：" -ForegroundColor Yellow
        Write-Host "    1. 按你自己的代理平台教程，在服务器上装好代理客户端（mihomo / Clash / v2rayN 等）"
        Write-Host "    2. 开启本地 HTTP 混合端口（例如 127.0.0.1:7890），设置开机自启/后台常驻"
        Write-Host "    3. 在配置菜单选「系统设置 → 代理地址」填 http://127.0.0.1:7890，再返回选「重新登陆」"
        Write-Host "  不想折腾代理的话，建议换境外地域服务器（免代理，一行命令全自动）。" -ForegroundColor Yellow
        Write-Host ""
    }
    if (-not (Test-ConfigComplete)) {
        Write-Host ""
        Write-Host "==================== 首次配置说明 ====================" -ForegroundColor Cyan
        Write-Host "接下来会打开配置菜单，请按顺序完成："
        Write-Host "  1. 填写 OKX API 信息（建议先用模拟盘：API 选模拟盘、环境选模拟盘）"
        Write-Host "  2. 合约配置（合约名 / 逐仓或全仓 / 杠杆 / 价格模式 / 数量 / 方向）"
        Write-Host "  3. 时间配置（开始结束日期 + 每天定投时间点）"
        Write-Host "  4. 暂停配置（强平线 / 目标价 / 安全边际，不需要的输入 n 关闭）"
        Write-Host "  5. 推送配置（可先跳过，之后再配）"
        Write-Host "  6. 全部配好后选择「退出」，脚本会自动安装并启动后台服务"
        Write-Host "======================================================" -ForegroundColor Cyan
        Read-Host "准备好后按回车开始配置" | Out-Null

        $env:PYTHONIOENCODING = 'utf-8'
        $env:PYTHONUTF8 = '1'
        for ($round = 1; $round -le 5; $round++) {
            Push-Location $InstallDir
            try { & $VenvPy main.py --edit } finally { Pop-Location }
            if (Test-ConfigComplete) { break }
            Write-Host ""
            Write-Warn2 '配置还不完整：需要 API Key、开始/结束日期、至少一个定投时间点。'
            $ans = Read-Host '重新进入配置菜单？(回车=重新配置 / 输入 n 取消安装)'
            if ($ans -match '^[nN]') {
                $script:InstallResult = 'cancelled'
                return
            }
        }
        if (-not (Test-ConfigComplete)) {
            throw '配置仍未完成，请重新运行一键部署命令。'
        }
        Write-Ok '配置已保存'
    } else {
        Write-Ok '检测到已有完整配置，跳过配置步骤'
    }

    # ------------------------------------------------------------ 6. 后台服务
    Write-Step 6 '安装开机自启后台服务并启动'
    Register-DtzkTask
    Write-Ok "计划任务已注册: $TaskName（开机自启，崩溃 1 分钟后自动重启）"

    Start-ScheduledTask -TaskName $TaskName
    Start-Sleep -Seconds 4

    $proc = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -eq 'python.exe' -and $_.CommandLine -and
        $_.CommandLine -like "*$VenvPy*main.py*"
    }
    $lnk = New-DesktopShortcut
    Write-Ok "桌面快捷方式已创建: $lnk"

    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Green
    if ($proc) {
        Write-Host "   DTZK 一键部署完成，后台服务正在运行！" -ForegroundColor Green
    } else {
        Write-Host "   部署完成，但后台服务暂未检测到运行中的进程" -ForegroundColor Yellow
        Write-Host "   请双击桌面「DTZK管理工具」查看状态和日志" -ForegroundColor Yellow
    }
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host "  安装目录  : $InstallDir"
    Write-Host "  后台服务  : Windows 计划任务 $TaskName（开机自启）"
    Write-Host "  管理工具  : 双击桌面「DTZK管理工具」"
    Write-Host "  日志文件  : $InstallDir\dtzk.log"
    Write-Host ""
    if (Test-Path (Join-Path $InstallDir 'dtzk.log')) {
        Write-Host "---- 最近 8 行日志 ----" -ForegroundColor DarkGray
        Get-Content (Join-Path $InstallDir 'dtzk.log') -Tail 8 -Encoding UTF8 -ErrorAction SilentlyContinue
        Write-Host "-----------------------" -ForegroundColor DarkGray
    }
}

$script:InstallResult = 'ok'
$global:DTZK_INSTALL_RESULT = 'running'
try {
    Main
    if ($script:InstallResult -eq 'cancelled') {
        $global:DTZK_INSTALL_RESULT = 'cancelled'
        Write-Host ""
        Write-Host "已取消：配置尚未完成，后台服务未安装。之后重新运行一键命令即可继续。" -ForegroundColor Yellow
    } else {
        $global:DTZK_INSTALL_RESULT = 'ok'
    }
} catch {
    $global:DTZK_INSTALL_RESULT = 'failed'
    Write-Host ""
    Write-Host "部署失败：$($_.Exception.Message)" -ForegroundColor Red
    Write-Host "请把上面的报错截图保存，检查服务器网络后重新运行一键命令。" -ForegroundColor Yellow
}
