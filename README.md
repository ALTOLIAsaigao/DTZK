# OKX 定投做空脚本（DTZK）v1.4

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Python](https://img.shields.io/badge/python-3.10%2B-3776AB.svg)](https://www.python.org/)
[![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Linux-lightgrey.svg)](#)

运行在自己电脑或服务器上的 OKX 永续合约定投脚本：按设定的日期和时间点自动下单，支持做空和做多，内置强平线自动补保证金、安全边际暂停、目标价停止、手机推送、定投统计和多实例运行。Windows 服务器可用一行命令完成部署并配置开机自启。

> 合约交易有爆仓风险。脚本只按你设定的规则执行，不预测行情，也不保证盈利。建议先在模拟盘完整验证，再考虑实盘。

---

## 目录

- [功能特性](#功能特性)
- [快速开始](#快速开始)
- [准备工作](#准备工作)
- [使用流程](#使用流程)
- [配置项说明](#配置项说明)
- [服务器部署与后台运行](#服务器部署与后台运行)
- [多实例：一台机器跑多个合约](#多实例一台机器跑多个合约)
- [网络与代理](#网络与代理)
- [推送通知](#推送通知)
- [常见问题](#常见问题)
- [错误码与容错机制](#错误码与容错机制)
- [更新日志](#更新日志)
- [项目结构](#项目结构)
- [测试](#测试)
- [免责声明](#免责声明)

---

## 功能特性

| 功能 | 说明 |
|---|---|
| 多空双向 | `sell` 做空 / `buy` 做多，同一套脚本通用 |
| 定时定投 | 自定义起止日期、每天或工作日、每天最多 10 个时间点，按 `Asia/Shanghai` 精确到分钟触发 |
| 委托价格可选 | 同向价 1/5 档（`post_only` 只挂单）或对手价 1/5 档（`limit` 吃单） |
| 挂单被拒自动重试 | `post_only` 被交易所取消后刷新盘口重新挂单，次数和间隔可配 |
| 强平线保护 | 定投后及安全边际监控期间检查强平价，未达设定强平线时自动追加保证金 |
| 安全边际暂停 | 强平价与标记价差距低于设定百分比时暂停定投，恢复后继续，并统计/通知暂停期间错过的时段 |
| 趋势补仓 | 两轮采样发现差距在缩小，自动触发补仓检查，不等下一个定投点 |
| 目标价停止 | 做空标记价 ≤ 目标价 / 做多标记价 ≥ 目标价时推送通知并退出 |
| 手机推送 | Server酱、PushPlus、Bark、企业微信机器人、钉钉机器人、飞书机器人、邮件 SMTP、Telegram |
| 定投统计 | 记录每段策略的成功、跳过、失败、未成交、暂停错过次数，保存到 `stats.json` |
| 网络容错 | 启动时网络未就绪持续重试不崩溃；请求重试前重建 API 连接；断网恢复后回溯是否错过定投 |
| 多实例 | 一份源码和一个 `.venv`，用 `--data-dir` 隔离各合约的配置、统计和日志 |
| 一键部署 | Windows 服务器一行命令安装 Git、Python、源码、依赖、开机自启和桌面管理工具 |

---

## 快速开始

### 方式一：Windows 服务器一键部署（推荐）

推荐使用**境外** Windows Server（如腾讯云轻量应用服务器 2核2G 30M，新客 99 元/年）。境外机器可以直接访问 OKX，不需要代理。购买、远程登录和视频演示流程见 [`deploy/一键部署教程.md`](deploy/一键部署教程.md)。

用 Windows 自带的远程桌面（`mstsc`）登录服务器，打开 **Windows PowerShell（管理员）**，执行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=3072; iex([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://raw.githubusercontent.com/ALTOLIAsaigao/DTZK/main/deploy/install.ps1')))"
```

脚本会全自动完成以下 6 步，全程无需输入，也不会中途弹出配置菜单：

1. 检查并安装 Git、Python 3.12
2. 把源码拉取到 `C:\dtzk`
3. 创建 `.venv` 并安装依赖（清华源 → 阿里源 → 官方源依次重试）
4. 检测 OKX 连通性（只提示不拦截，国内服务器会提醒之后配置前先准备代理）
5. 在公共桌面创建「DTZK管理工具」快捷方式
6. 若已有完整配置，注册计划任务 `DTZK`（开机 30 秒后启动，异常退出 1 分钟后自动重启，最多 999 次）并启动服务；首次安装尚未配置时跳过，等配置完成后自动注册启动

安装结束后双击桌面「DTZK管理工具」→ 选 `1. 配置 / 修改某个实例` 完成 API、合约、时间等配置；退出后自动注册自启任务并启动后台服务。

重复执行同一条命令会更新代码、同步依赖并重启服务，已有的 `config.json`、`stats.json` 不会被覆盖。

> 国内服务器（如 38 元/年 4核4G 秒杀机）连不上 OKX，需要自备本地代理并在「系统设置 → 代理地址」填写，步骤见 [`deploy/一键部署教程.md`](deploy/一键部署教程.md) 的「国内 38 元服务器」一节。不会配置代理的话直接买境外机器。

### 方式二：本地 / 源码运行

环境要求：Python 3.10+（推荐 3.12）、能访问 OKX API 的网络。

```bash
git clone https://github.com/ALTOLIAsaigao/DTZK.git
cd DTZK

python -m venv .venv
# Windows
.venv\Scripts\pip install -r requirements.txt
.venv\Scripts\python main.py
# Linux / macOS
# .venv/bin/pip install -r requirements.txt
# .venv/bin/python main.py
```

也可以直接用系统 Python：`pip install -r requirements.txt && python main.py`。

首次运行进入登录引导，配置保存在程序同目录的 `config.json`（含 API 密钥，已被 `.gitignore` 排除）。

---

## 准备工作

### 创建 OKX API Key

1. 登录 OKX → 个人中心 → **API** → 创建 API Key
2. 权限勾选 **读取 + 交易**（不要勾选提现）；用途必须包含合约/加密资产交易
3. 设置并记住 **Passphrase**（自己设定的密码）
4. 保存 `API Key`、`Secret Key`（只显示一次）和 `Passphrase`
5. **关闭 IP 白名单**：使用代理或切换网络时出口 IP 会变化，开启白名单会导致请求被拒

常见问题：

- 报错 `This API Key does not have trading permission for the Crypto`：Key 能读余额、App 里也能手动下单，但创建时「用途」没覆盖合约交易。重新创建 Key 时选对用途。
- 模拟盘和实盘的 API Key 不通用：登录时选择的环境（模拟盘 `flag=1` / 实盘 `flag=0`）必须和 Key 所属环境一致。建议先在模拟盘创建 Key 完整跑通。
- 一套 API Key 可以同时给多个合约实例使用，多实例不需要创建多个 Key，见[多实例](#多实例一台机器跑多个合约)。

### 安装依赖

`requirements.txt`：

```text
python-okx>=0.4.3
requests>=2.31
tzdata>=2024.1
questionary>=2.1.0
```

`tzdata` 为 Windows 提供 `Asia/Shanghai` 时区数据。定投调度固定按 `runtime.timezone`（默认 `Asia/Shanghai`）计算，与服务器系统时区无关。

---

## 使用流程

运行 `python main.py` 进入交互菜单，支持方向键选择和数字输入两种方式。输入框会自动把中文输入法打出的全角符号转成半角。主菜单：

```text
执行策略 / 合约配置 / 时间配置 / 暂停配置 / 推送配置 / 系统设置 / 定投统计 / 重新登陆 / 退出
```

### 1. 登录

选择运行环境（模拟盘 / 实盘），依次输入 API Key、Secret Key、Passphrase。脚本会读取账户余额测试连接，成功后保存到 `config.json`。

### 2. 合约配置

| 字段 | 说明 |
|---|---|
| 合约 | OKX 永续合约 ID，如 `BTC-USDT-SWAP`、`XAU-USDT-SWAP` |
| 保证金模式 | 逐仓 `isolated` / 全仓 `cross` |
| 杠杆 | 如 `1`、`5`、`50`，启动时调用 OKX 设置 |
| 委托价格 | 见下表，推荐同向价 1 |
| 下单数量 | 单位 **USDT**，按委托价与合约面值换算成张数，向下取整到 `lotSz` 倍数（支持小数张）；不足最小下单量时跳过并推送 |
| 方向 | `sell` 卖出做空 / `buy` 买入做多 |

委托价格模式（5 档按 `tickSz` 推算）：

| 模式 | 做空 `sell` 委托价 | 做多 `buy` 委托价 | 订单类型 | 说明 |
|---|---|---|---|---|
| `same_1` 同向价1 | 卖一价 `askPx` | 买一价 `bidPx` | `post_only` | 挂在同方向一档，只做 maker，手续费低，推荐 |
| `same_5` 同向价5 | `askPx + 4×tickSz` | `bidPx - 4×tickSz` | `post_only` | 挂在同方向五档，价格更好但成交概率更低 |
| `opposite_1` 对手价1 | 买一价 `bidPx` | 卖一价 `askPx` | `limit` | 直接吃对手一档，优先成交，taker 手续费 |
| `opposite_5` 对手价5 | `bidPx - 4×tickSz` | `askPx + 4×tickSz` | `limit` | 吃对手五档，价格更优，可能部分成交或等待 |

`post_only` 挂单如果因盘口瞬间变化被取消，会等待 `retry_interval_sec` 秒后刷新盘口重新挂单，最多 `retry_max` 次；对手价模式被取消不重试。

### 3. 时间配置

包含「日期配置」和「频率与具体定投时间配置」两个子菜单：

- 开始/结束日期：`YYYY-MM-DD`
- 日期类型：`everyday` 每天 / `weekday` 工作日（周一至周五）
- 每天定投次数：1~10 次，时间格式 `HH:MM`（`3:43` 会自动规范化为 `03:43`）
- 只在精确到分钟匹配时触发一次；超过 `end_date` 后推送「定投结束」并退出

> **时间点间距要求**：脚本单线程串行执行，一次定投最长阻塞 `retry_max × retry_interval_sec + fill_wait_sec` 秒（默认 `5×1 + 300 = 305` 秒）。两个时间点至少间隔 **6 分钟**，否则后一个时间点会被跳过。

### 4. 暂停配置

| 项目 | 字段 | 行为 |
|---|---|---|
| 设定仓位强平线 | `pause.set_liq_px` | 定投后及暂停监控期间检查实际强平价，未达到设定值时自动追加保证金；输入 `n` 关闭 |
| 设定目标价格 | `pause.target_px` | 做空标记价 ≤ 目标价 / 做多标记价 ≥ 目标价时推送并退出；输入 `n` 关闭 |
| 设定安全边际 | `pause.safety_margin_pct` | 强平价与标记价差距 `\|标记价 - 强平价\| / 标记价 × 100` 小于 X% 时暂停定投，恢复后继续；设为 `0` 关闭 |

启动前校验：做空时强平线必须大于目标价；做多时强平线必须小于目标价。

自动补保证金（`ensure_liq_level`）：

- 最多尝试 6 次；每次按 `margin × (目标差距 / 当前差距 - 1)` 估算补仓金额，单次最多使用可用余额的 90%
- 可用余额不足 1 USDT 时推送「余额不足」并停止
- 补保证金接口连续失败 3 次推送「补仓失败」；6 次后仍未达标推送「补仓未达标」
- 暂停期间如果配置了强平线，也会自动尝试补仓来恢复安全边际

安全边际监控：

- 独立于定投时间点，按 `runtime.monitor_interval_sec` 周期检查（默认 60 秒）
- 每次定投下单前也会强制检查一次，覆盖周期检查的窗口期
- 连续两轮采样发现差距缩小，自动触发补仓检查（趋势补仓）
- 暂停期间错过的定投时段在恢复后推送「定投错过」并计入统计的 `paused`
- 无持仓时跳过检查

### 5. 推送配置

同一时间只启用一个渠道，切换渠道时其他渠道的凭证会保留在 `config.json` 中。配置后可发送测试消息验证。

| 渠道 | `channel` | 需要填写 | 获取方式 |
|---|---|---|---|
| Server酱（微信） | `serverchan` | `serverchan_key` | <https://sct.ftqq.com> 微信扫码登录，拿 SendKey |
| PushPlus（微信） | `pushplus` | `pushplus_token` | <https://www.pushplus.plus> 注册，个人中心复制 token |
| Bark（iPhone） | `bark` | `bark_url` | 安装 Bark App，填完整地址，如 `https://api.day.app/你的设备key` |
| 企业微信机器人 | `wecom` | `wecom_webhook` | 企业微信群 → 群机器人 → 添加机器人 → 复制 Webhook 地址 |
| 钉钉机器人 | `dingtalk` | `dingtalk_webhook`、`dingtalk_secret`（可选） | 钉钉群 → 机器人 → 自定义机器人；安全设置推荐加签填 Secret，或关键词填 `OKX`（所有通知标题都带 OKX） |
| 飞书机器人 | `feishu` | `feishu_webhook`、`feishu_secret`（可选） | 飞书群 → 群机器人 → 自定义机器人；开启签名校验时填 Secret |
| 邮件（SMTP） | `email` | `smtp_host`、`smtp_port`、`smtp_user`、`smtp_password`、`mail_to` | QQ 邮箱：设置 → 账户 → 开启 SMTP → 生成授权码，`smtp.qq.com:465`；多个收件人用英文逗号分隔 |
| Telegram | `telegram` | `telegram_bot_token`、`telegram_chat_id` | `@BotFather` 创建 Bot 拿 token，`@userinfobot` 拿 chat_id |

- 钉钉加签和飞书签名在发送时按时间戳实时计算
- 邮件端口 `465` 使用 SSL，其他端口（如 `587`）自动尝试 STARTTLS
- 推送失败只写日志，不影响下单和监控

### 6. 系统设置

| 设置项 | 字段 | 默认值 | 说明 |
|---|---|---|---|
| 安全边际检测间隔 | `runtime.monitor_interval_sec` | 60 秒 | 30s / 60s / 2min / 3min / 5min / 10min 可选。**多实例请求频率主要靠这一项控制**：单实例 30~60s，多实例 60~120s，10+ 实例 300s（菜单选项已标注） |
| 主循环轮询间隔 | `runtime.interval_sec` | 20 秒 | 检查定投时间点、目标价、网络恢复的间隔 |
| 下单后等待成交超时 | `runtime.fill_wait_sec` | 300 秒 | 限价单等待成交的最长时间；超时推送并计为未成交，订单仍留在 OKX |
| 同向价挂单被拒重试次数 | `runtime.retry_max` | 5 次 | 设为 0 表示被拒不重试 |
| 同向价挂单被拒重试间隔 | `runtime.retry_interval_sec` | 1 秒 | 两次重试之间的等待时间 |
| 代理地址 | `runtime.proxy` | 空 | 如 `http://127.0.0.1:7890`；境外服务器留空（输入 `n` 关闭）。修改后需重启服务或回主菜单「重新登陆」生效 |
| 推送走代理 | `notify.use_proxy` | 关闭 | 默认推送直连。Telegram 在国内服务器直连失败时开启；Bark 直连一般可用可保持关闭；邮件 SMTP 不走代理 |

`runtime.monitor_sec`（暂停期间监控轮询间隔，固定 30 秒）不暴露在菜单中。

### 7. 执行策略

显示配置摘要和账户可用余额，确认后启动：

1. 初始化持仓模式（优先切换为单向持仓 `net_mode`，失败则适配当前模式）和杠杆
2. 校验合约是否存在；网络未就绪时持续重试，合约 ID 无效才退出
3. 进入主循环：网络恢复检查 → 结束日期检查 → 目标价检查 → 安全边际周期检查 → 定投时间点检查 → 下单 → 自动补保证金

运行中按 `Ctrl+C` 推送「手动停止」并退出，仓位不受影响。已执行的定投时间点只记录在内存中：重启后不会补执行当天已经过去的时间点，但尽量不要在定投时间点所在的那一分钟内重启，否则可能重复触发。

### 8. 定投统计

每次策略启动到退出记为一段，保存在 `stats.json`：

- `success`：订单成交
- `skipped`：下单数量不足最小下单量被跳过
- `failed`：下单接口返回失败
- `unfilled`：超时未成交 / 挂单被取消且重试用尽
- `paused`：安全边际暂停期间错过的定投时段

### 9. 重新登陆

更换 API Key 或切换模拟盘/实盘时使用，会重新测试连接并覆盖保存 `api` 配置。

---

## 配置项说明

`config.py` 中的完整默认配置（旧配置缺少的字段会自动用默认值补齐）：

```json
{
  "api": {
    "api_key": "",
    "secret_key": "",
    "passphrase": "",
    "flag": "1"
  },
  "contract": {
    "inst_id": "BTC-USDT-SWAP",
    "mgn_mode": "isolated",
    "leverage": "1",
    "order_type": "post_only",
    "price_mode": "same_1",
    "amount_usdt": "50",
    "side": "sell"
  },
  "time": {
    "start_date": "",
    "end_date": "",
    "date_type": "everyday",
    "times": ["10:00"]
  },
  "pause": {
    "set_liq_px": null,
    "target_px": null,
    "safety_margin_pct": 0.0
  },
  "notify": {
    "enabled": true,
    "use_proxy": false,
    "channel": "none",
    "serverchan_key": "",
    "pushplus_token": "",
    "bark_url": "",
    "wecom_webhook": "",
    "dingtalk_webhook": "",
    "dingtalk_secret": "",
    "feishu_webhook": "",
    "feishu_secret": "",
    "smtp_host": "",
    "smtp_port": 465,
    "smtp_user": "",
    "smtp_password": "",
    "mail_to": "",
    "telegram_bot_token": "",
    "telegram_chat_id": ""
  },
  "runtime": {
    "interval_sec": 20,
    "monitor_interval_sec": 60,
    "monitor_sec": 30,
    "fill_wait_sec": 300,
    "retry_max": 5,
    "retry_interval_sec": 1,
    "timezone": "Asia/Shanghai",
    "log_file": "dtzk.log",
    "proxy": ""
  }
}
```

补充说明：

- `api.flag`：`"1"` 模拟盘，`"0"` 实盘
- `contract.order_type`：兼容旧配置保留；实际订单类型由 `price_mode` 决定（`same_*` → `post_only`，`opposite_*` → `limit`）
- `time.times`：`HH:MM` 数组，加载时自动去重、排序、补零
- `notify.channel`：`none` / `serverchan` / `pushplus` / `bark` / `wecom` / `dingtalk` / `feishu` / `email` / `telegram`
- `notify.use_proxy`：仅对 HTTP 推送渠道生效；邮件 SMTP 不走代理
- `runtime.proxy`：显式代理地址；为空时沿用系统代理或 `HTTP_PROXY` / `HTTPS_PROXY` 环境变量
- `runtime.log_file`：保留字段，实际日志固定写入数据目录下的 `dtzk.log`
- `config.json` 含 API 密钥且已被 `.gitignore` 排除，不要提交或发给他人

---

## 服务器部署与后台运行

### 命令行参数

| 参数 | 作用 |
|---|---|
| 无参数 | 交互式主菜单 |
| `--edit` | 只打开配置菜单（无「执行策略」），供服务器修改配置 |
| `--run` | 无头模式：跳过菜单，直接按已保存配置执行策略 |
| `--data-dir <目录>` | 指定实例数据目录，`config.json` / `stats.json` / `dtzk.log` 都放在该目录；不指定时使用程序所在目录 |

### Windows：一键部署

部署后的结构：

- 安装目录：`C:\dtzk`
- 运行方式：计划任务 `DTZK` 以 `SYSTEM` 身份执行 `C:\dtzk\.venv\Scripts\python.exe -u main.py --run`，工作目录 `C:\dtzk`
- 开机自启：开机 30 秒后启动；异常退出 1 分钟后自动重启，最多 999 次
- 日志：`C:\dtzk\dtzk.log`（1MB 轮转，保留 5 份），未捕获异常也会写入堆栈

桌面「DTZK管理工具」菜单：

| 选项 | 作用 |
|---|---|
| 1. 配置 / 修改某个实例 | 选择实例 → 停止该实例 → 打开配置菜单（`--edit`）→ 退出后自动注册自启任务并启动/重启；首次安装也用它配置 |
| 2. 查看全部实例运行状态 | 列出每个实例的合约、进程是否在运行、计划任务状态、数据目录 |
| 3. 查看某个实例最近日志 | 查看该实例 `dtzk.log` 最近 40 行 |
| 4. 新增合约实例（多开） | 输入实例名 → 创建 `C:\dtzk\instances\<名称>` → 打开配置菜单 → 注册并启动 `DTZK-<名称>` 计划任务 |
| 5. 启动全部实例 | 依次启动所有已配置实例 |
| 6. 停止全部实例 | 依次停止所有实例并清理进程 |
| 7. 重启全部实例 | 先全部停止再全部启动 |
| 8. 更新脚本到最新版 | 停止全部实例 → `git pull` + 更新依赖 → 重启原本在运行的实例 |
| 9. 重装所有实例的开机自启任务 | 计划任务丢失或被误删时重新注册并启动 |
| 10. 打开安装目录 | 打开 `C:\dtzk` |

脚本工具：

```powershell
# 暂时停止服务并禁用开机自启（不删除任务和文件，可恢复）
powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1

# 同时隐藏公共桌面快捷方式和 C:\dtzk 文件夹（只加隐藏属性，不移动不删除）
powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1 -Hide

# 恢复自启、启动服务并取消隐藏
powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\pause_autostart.ps1 -Restore

# 移除所有计划任务和桌面快捷方式（不会删除 C:\dtzk 里的任何文件）
powershell -NoProfile -ExecutionPolicy Bypass -File C:\dtzk\deploy\uninstall.ps1
```

也可以手动用 NSSM 等工具部署，本质就是让 `C:\dtzk\.venv\Scripts\python.exe -u main.py --run` 在 `C:\dtzk` 目录下常驻运行。

### Linux：systemd

```bash
sudo apt update && sudo apt install python3 python3-pip python3-venv git -y
sudo mkdir -p /opt/dtzk && sudo chown $USER /opt/dtzk
git clone https://github.com/ALTOLIAsaigao/DTZK.git /opt/dtzk
cd /opt/dtzk
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt

# 交互配置（建议设置 UTF-8 避免中文报错乱码）
PYTHONIOENCODING=utf-8 .venv/bin/python main.py
# 或只改配置
PYTHONIOENCODING=utf-8 .venv/bin/python main.py --edit
```

`/etc/systemd/system/dtzk.service`：

```ini
[Unit]
Description=DTZK OKX DCA Bot
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=你的用户名
WorkingDirectory=/opt/dtzk
ExecStart=/opt/dtzk/.venv/bin/python -u main.py --run
Environment=PYTHONIOENCODING=utf-8
Restart=on-failure
RestartSec=30

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now dtzk
journalctl -u dtzk -f

# 更新代码（config.json / stats.json 不在仓库追踪范围，不会被覆盖）
cd /opt/dtzk && git pull
sudo systemctl restart dtzk
```

临时调试可以用 `screen -S dtzk` 或 `tmux` 运行 `PYTHONIOENCODING=utf-8 .venv/bin/python main.py --run`。

---

## 多实例：一台机器跑多个合约

每个合约作为一个独立实例、独立进程运行，某个实例等待限价单成交时不会阻塞其他实例。

### Windows 一键部署多开

所有实例共用一份源码、一个 `.venv` 和一个桌面管理工具：

```text
C:\dtzk\
├── main.py / okx_bot.py / ...   ← 源码（一份）
├── .venv\                       ← 依赖（一份）
├── deploy\                      ← 管理工具
├── config.json / stats.json / dtzk.log   ← 主实例 main（计划任务 DTZK）
└── instances\
    ├── btc\                     ← 实例 btc（计划任务 DTZK-btc）
    │   ├── config.json
    │   ├── stats.json
    │   └── dtzk.log
    └── eth\
        └── ...
```

操作：双击「DTZK管理工具」→ 选 `4. 新增合约实例（多开）` → 输入实例名（英文字母/数字/下划线）→ 按菜单完成该实例配置 → 退出后自动注册并启动 `DTZK-<名称>` 计划任务。之后用管理工具 `1` 改配置、`2` 看状态、`3` 看日志、`8` 统一更新。

计划任务实际执行的命令类似：

```text
C:\dtzk\.venv\Scripts\python.exe -u main.py --run --data-dir "C:\dtzk\instances\btc"
```

### Linux 多开

共用 `/opt/dtzk` 源码和 `.venv`，每个实例使用独立数据目录，例如 `/opt/dtzk/instances/btc`。在 systemd unit 的 `ExecStart` 中加 `--data-dir`：

```ini
ExecStart=/opt/dtzk/.venv/bin/python -u main.py --run --data-dir /opt/dtzk/instances/btc
```

复制多份 unit 分别命名（如 `dtzk-main.service`、`dtzk-btc.service`），首次配置时执行 `PYTHONIOENCODING=utf-8 /opt/dtzk/.venv/bin/python main.py --edit --data-dir /opt/dtzk/instances/btc`。

### 多实例注意事项

- **不需要为每个实例创建新的 API Key**：多个实例直接共用同一个 OKX API Key 和同一个账户即可，每个实例配置时填同一套凭证。同一台服务器出口 IP 相同，多建 Key 没有意义。
- **请求频率用系统设置里的间隔变量控制**：总请求量由各实例的检测/轮询间隔决定，与 API Key 数量无关。用管理工具 `1` 进入每个实例的「系统设置 → 安全边际检测间隔」（`runtime.monitor_interval_sec`），按实例数量调大：单实例 30~60 秒，多实例 60~120 秒，10+ 实例 300 秒。必要时也可以把「主循环轮询间隔」（`runtime.interval_sec`）调大。收到 `50011` 频率超限时优先调大检测间隔。
- **同一账户共享可用余额**：开启自动补保证金时，一个合约补仓会占用可用资金，可能影响其他合约；资金要留足，或使用子账户分开。
- 每个实例的配置、统计、日志分别保存在自己的数据目录，互不干扰。
- 2GB 内存的服务器跑 10 个以内实例通常没问题；每个实例是一个独立 Python 进程。

---

## 网络与代理

OKX 不服务中国大陆 IP：

- **境外服务器**：原生网络直连，`runtime.proxy` 留空
- **本地 / 国内服务器**：必须配置可用代理。在「系统设置 → 代理地址」填本地混合端口，如 `http://127.0.0.1:7890`（mihomo / Clash），或直接改 `config.json` 的 `runtime.proxy`
- 修改代理后需要重启服务或回主菜单「重新登陆」重建客户端才会生效
- 手机推送默认**不走代理**（直连）。Bark 直连一般可用；Telegram 在国内服务器直连失败时到「系统设置 → 推送走代理」开启，推送会复用上面的代理地址；企业微信、钉钉、飞书、Server酱、PushPlus、邮件等国内服务建议保持关闭；邮件 SMTP 不走代理

### 网络波动与启动容错

1. 单次接口调用失败会在 `_retry` 中重试 3 次，每次重试前关闭并重建四个 API 客户端，丢弃可能半死的 HTTP/2 长连接，解决走代理时节点断连后网络恢复仍持续失败的问题
2. 运行中主循环捕获异常后只写日志并休眠，不退出；非定投时段的网络波动不推送通知
3. 每轮循环开头探活，确认恢复后回溯波动区间 `[error_start, 恢复时刻)` 内未执行的定投点，有错过才推送一次「定投错过」（支持跨午夜）
4. 启动时网络/代理未就绪（如开机自启早于网络或代理启动）不再崩溃退出，而是按轮询间隔持续重试；恢复后补做持仓模式和杠杆初始化
5. 合约 ID 无效属于参数错误，记录日志后直接退出

---

## 推送通知

未配置渠道（`channel=none`）时通知只写日志；配置后可在「推送配置 → 发送测试消息」验证。所有通知标题都带 `OKX` 前缀（方便钉钉关键词校验）。

| 通知标题 | 触发场景 |
|---|---|
| 策略执行成功，本次定投订单已成交 | 订单成交（含部分成交状态） |
| 下单跳过 | USDT 金额换算后不足最小下单量，通知中给出最少所需金额 |
| 下单失败 | OKX 返回下单错误，包含真实 API 错误信息和当前可用余额 |
| 订单未成交 | 等待 `fill_wait_sec` 超时（订单仍留在 OKX）；或同向价挂单被取消且重试用尽 |
| 余额不足 | 自动补保证金时可用余额 < 1 USDT |
| 补仓失败 | 调整保证金接口连续失败 3 次 |
| 补仓未达标 | 6 次尝试后强平价仍未达到设定值 |
| 暂停定投 / 恢复定投 | 强平价与标记价差距跌破 / 恢复到安全边际 |
| 目标价到达 | 标记价达到目标价，停止并退出 |
| 定投结束 | 当前日期超过 `end_date`，停止并退出 |
| 定投错过 | 安全边际暂停期间或网络波动期间错过的时段，需手动补单 |
| 手动停止 | 执行策略时收到 `Ctrl+C` |
| 异常退出 | 主程序未捕获异常，日志写入堆栈并推送 ASCII 安全错误信息 |

---

## 常见问题

**Q：怎么从模拟盘切换到实盘？**

A：Windows 管理工具选 `1` → 选择实例 → 选「重新登陆」→ 选「实盘」并填入实盘 API Key、Secret Key、Passphrase → 返回并选择「退出」，实例自动重启生效。模拟盘和实盘的 Key 不能混用；Linux 用 `main.py --edit --data-dir <目录>` 重新登陆后重启服务。

**Q：登录失败或运行中提示权限不足，怎么排查？**

A：依次检查：① API Key 权限和用途是否包含合约交易（报 `does not have trading permission for the Crypto` 基本都是创建时用途选错，需要重建 Key）；② 所选模拟盘/实盘环境是否和 Key 对应；③ IP 白名单是否关闭，或已加入当前出口 IP；④ 网络是否能访问 OKX——国内网络需配置可用代理，`getaddrinfo failed` / `timed out` 多为代理未开、端口填错或节点不通；⑤ 服务器系统时间是否与标准时间同步（偏差过大报 `50113`）。

**Q：到了设定时间为什么没有下单，或者某个时间点被跳过？**

A：常见原因：① 当天不在 `start_date` ~ `end_date` 内，或 `date_type=weekday` 且当天是周末；② 两个定投时间点间距太近，前一笔等待成交/重试把后一个时间点阻塞过去了（需大于 `fill_wait_sec + retry_max × retry_interval_sec`，默认至少 6 分钟）；③ 当时处于安全边际暂停或网络波动，恢复后会推送「定投错过」，需要手动在 OKX 补单；④ 该时间点属于今天已经执行过的时段，或重启正好发生在该分钟内。

**Q：同向价挂单为什么会被取消？超时未成交怎么办？**

A：`post_only` 要求挂单价不能立刻成交。提交瞬间盘口变化导致委托价跨过对手价时，交易所会直接撤单，脚本会自动等待后刷新盘口重新挂单（最多 `retry_max` 次）。如果等待 `fill_wait_sec` 秒仍未完全成交，脚本推送「订单未成交」并回到主循环，但**订单本身仍留在 OKX**，后续可能成交，需要自己到 OKX 确认或撤单；部分成交状态会按成交处理。

**Q：自动补保证金怎么算？会把余额补光吗？**

A：只在强平价未达到你设定的强平线时才补；每次按当前保证金和差距估算金额，单次最多使用可用余额的 90%，最多 6 次，达到设定强平线立即停止；可用余额不足 1 USDT 时停止并推送提醒。多实例共用同一账户余额时，一个合约补仓会占用其他合约的可用资金。

**Q：安全边际暂停期间错过的定投会自动补吗？**

A：不会自动补。恢复定投后会推送「定投错过」列出时段，并计入统计的 `paused`，需要手动在 OKX 下补单。如果配置了强平线，暂停期间脚本会尝试自动补保证金来恢复差距；没有配置强平线时只能等待行情恢复或手动加保证金。

**Q：推送收不到怎么办？**

A：先在「推送配置」里点「发送测试消息」，失败原因会记录在 `dtzk.log`。常见检查点：Server酱 SendKey、PushPlus token、Bark 完整地址、机器人的 Webhook 是否填全；钉钉若开了关键词校验，关键词需填 `OKX` 或改用加签 Secret；邮件密码必须填邮箱授权码而不是登录密码；国内服务器用 Telegram 或 Bark 直连失败时，到「系统设置 → 推送走代理」开启。

**Q：一台服务器跑多个实例需要多个 API Key 吗？**

A：不需要。所有实例直接共用同一个 API Key 即可；同一服务器出口 IP 相同，多建 Key 没有必要。多实例的请求频率通过在「系统设置 → 安全边际检测间隔」（`runtime.monitor_interval_sec`）里调大检测间隔来控制：多实例建议 60~120 秒，10+ 实例 300 秒。详见[多实例注意事项](#多实例注意事项)。

**Q：服务器重启或断网后脚本能自己恢复吗？**

A：Windows 一键部署通过计划任务开机 30 秒后自动启动，异常退出 1 分钟后重启；启动时若网络或代理未就绪会持续重试而不是崩溃。国内服务器请确保代理客户端本身也设置了开机自启。恢复后脚本会检查断网期间是否覆盖了定投时间点，有则推送「定投错过」。可以在管理工具选 `2` 或查 `dtzk.log` 确认状态。

**Q：怎么修改配置、查看日志、更新版本？**

A：Windows 下都用桌面「DTZK管理工具」：`1` 改配置（自动停服务、改完重启）、`3` 看日志、`8` 更新脚本（自动 `git pull`、更新依赖并重启原本在运行的实例）。Linux 下：`git pull` 后 `sudo systemctl restart dtzk`，日志用 `journalctl -u dtzk -f` 或查看数据目录下的 `dtzk.log`。`config.json`、`stats.json` 不被 Git 追踪，更新不会覆盖。

---

## 错误码与容错机制

网络层错误（请求未到达 OKX）：

| 报错 | 含义 | 常见原因 |
|---|---|---|
| `getaddrinfo failed` | DNS 解析失败 | 国内未配代理 / DNS 异常 |
| `timed out` | 请求发出未收到回复 | 网络或代理延迟、节点不稳 |
| `Connection reset by peer` | 对端断开 | 偶发波动，重试可恢复 |
| `Connection refused` | 端口不通 | 代理未启动或地址端口填错 |
| `ConnectionNotAvailable` / 空异常 | HTTP/2 长连接已失效 | 代理节点断连；重试前重建客户端 |

OKX 返回错误码：

| 错误码 | 含义 | 处理 |
|---|---|---|
| `50011` | 请求频率超限 | 调大 `runtime.monitor_interval_sec`（必要时也调大 `interval_sec`） |
| `50113` | 签名无效 / 时间戳错误 | 服务器时间未同步，开启 NTP 或等待后重试 |
| `50111` | API Key 无效 | Key 填错、被删或过期；检查模拟盘/实盘环境是否匹配 |
| `51000` | 参数错误 | 检查合约 ID、数量、价格精度 |
| `50026` | OKX 系统内部错误 | OKX 自身问题，稍后恢复 |

容错层次：

```text
单次接口调用失败
  └─ _retry 重试 3 次（每次重建 API 客户端，丢弃坏连接）
       └─ 主循环捕获异常：写日志、休眠，记录波动起点；恢复后回溯错过的定投点
            └─ 最外层未捕获异常：写堆栈到 dtzk.log + 推送「异常退出」+ 退出码 1
                 └─ Windows 计划任务 / systemd 自动重启
```

下单、补仓等业务错误会推送真实 API 错误信息，不做无意义重试。

---

## 更新日志

### v1.4（2026-12-19）

- **Windows 一键部署**：新增 `deploy/install.ps1`，一行命令全自动安装 Git、Python 3.12、拉取源码到 `C:\dtzk`、创建虚拟环境、检测 OKX 连通性、创建桌面管理工具，全程无输入；已有完整配置时注册开机自启和崩溃重启计划任务，首次安装则在桌面管理工具配置完成后自动注册启动
- **桌面管理工具**：新增 `deploy/manage.ps1`，统一管理配置修改、状态/日志、启停重启、多实例新增、脚本更新和自启任务重装；新增 `deploy/一键部署教程.md`
- **多实例**：`main.py --data-dir` 隔离各实例的 `config.json`、`stats.json`、`dtzk.log`；所有实例共用一份源码和 `.venv`，共用同一 API Key，请求频率通过系统设置中的安全边际检测间隔调节
- **推送渠道扩展**：新增企业微信机器人、钉钉机器人（可选加签）、飞书机器人（可选签名校验）、邮件 SMTP（465 SSL / 其他端口 STARTTLS）；发送时校验各平台返回码；新增「推送走代理」开关 `notify.use_proxy`；通知标题统一带 `OKX`
- **启动容错**：开机时网络/代理未就绪不再崩溃退出，改为持续重试并在恢复后补做账户初始化；合约 ID 无效时直接报错退出
- **其他脚本**：新增 `deploy/pause_autostart.ps1`（临时停自启 / 隐藏，不删除文件）、`deploy/uninstall.ps1`（只移除计划任务和快捷方式，不删目录）、`deploy/test_local.ps1`（本机全流程演练）
- `main.py` 新增 `--edit` 纯配置菜单模式；合约杠杆、下单金额输入增加大于 0 校验；未捕获异常写入日志堆栈并推送
- 离线测试扩充到 103 项

> 2026-12-19 修订：一键部署改为全程非交互，第 5 步仅检测 OKX 连通性，不再在安装过程中弹出配置菜单；首次配置改在桌面「DTZK管理工具」→ `1. 配置 / 修改某个实例` 中完成，退出后自动注册自启任务并启动服务

### v1.3（2026-09-12）

- 修复走代理时网络故障后不自愈的死循环：重试前关闭并重建四个 API 客户端；异常信息为空时显示异常类型名
- 系统设置新增「代理地址」
- 非定投时段的网络波动静默；恢复后回溯波动区间内错过的定投点并推送一次「定投错过」

### v1.2（2026-08-11）

- 新增同向价 1/5、对手价 1/5 委托价格模式；`post_only` 被拒自动刷新盘口重试，次数和间隔可配
- 系统设置新增成交等待超时、重试次数、重试间隔；优化推送文案

### v1.1

- 周期性安全边际监控、差距缩小趋势补仓、下单前强制安全检查
- 暂停期间错过的定投恢复后通知并计入 `paused`；新增系统设置菜单
- 全角符号自动规范化；非 UTF-8 环境 ASCII 安全兜底；菜单中 Ctrl+C 正确退出

### v1.0

- 基础定投执行、多空双向、逐仓/全仓、强平线自动补保证金、安全边际暂停、目标价停止、手机推送、定投统计

---

## 项目结构

```text
DTZK/
├── main.py                  # 入口：交互菜单、配置界面、--run / --edit / --data-dir
├── okx_bot.py               # OKX API 封装 + 定投、补仓、安全边际、网络容错、调度循环
├── config.py                # config.json 默认配置与读写合并
├── menu.py                  # 方向键菜单（questionary，无终端时退化为数字输入）
├── notifier.py              # 手机推送（8 个渠道）
├── stats.py                 # 定投统计（stats.json）
├── config.example.json      # 配置模板
├── requirements.txt         # Python 依赖
├── test_offline.py          # 离线单元测试（103 项，不联网）
├── test_live.py             # 模拟盘在线接口测试
├── deploy/
│   ├── install.ps1          # Windows 服务器一键部署
│   ├── manage.ps1           # 桌面管理工具
│   ├── pause_autostart.ps1  # 临时关闭/恢复自启，-Hide 隐藏快捷方式和安装目录（不删除）
│   ├── uninstall.ps1        # 移除自启任务和快捷方式（不删除文件）
│   ├── test_local.ps1       # 本机部署流程演练脚本
│   ├── icons/dtzk.ico       # 管理工具图标
│   └── 一键部署教程.md       # 买服务器、部署与视频演示流程
├── 定投做空文档.txt          # 策略原始思路文档
├── LICENSE                  # MIT License
└── README.md
```

运行时生成、不纳入 Git 的文件：`config.json`（含密钥）、`stats.json`、`dtzk.log`、`.venv/`。

---

## 测试

离线测试不联网、不需要 API、不修改真实配置：

```bash
# Windows
.venv\Scripts\python.exe test_offline.py
# Linux / macOS
.venv/bin/python test_offline.py
```

覆盖配置合并与时间规范化、统计器、金额换算、价格模式、订单成交/取消/超时、安全边际与错过时段回溯、启动容错、推送渠道签名与返回校验等，共 103 项。

在线测试 `test_live.py` 会读取同目录 `config.json`，要求配置好**模拟盘** API（`flag="1"`）且合约为 `XAU-USDT-SWAP`，会实际请求 OKX 并下一笔模拟盘订单：

```bash
.venv\Scripts\python.exe test_live.py
```

> 脚本对 `flag` 只有测试断言，没有强制中止。运行前确认 `config.json` 的 `api.flag` 为 `"1"` 且使用模拟盘 API，不要在实盘配置上运行。

---

## 免责声明

**本脚本仅供学习和技术交流，使用者自行承担一切交易风险。**

- 加密货币合约交易风险极高，可能导致全部本金损失甚至穿仓负债
- 作者不提供投资建议，不对使用本脚本产生的盈亏、爆仓、穿仓或资金损失承担责任
- 定投策略不保证盈利，历史表现不代表未来收益
- 请先在模拟盘充分验证再考虑实盘，实盘从小仓位开始
- 脚本不保证无 bug 或持续稳定运行，使用者应自行监控仓位并在必要时手动干预
- OKX API 的可用性、接口变更和频率限制不在作者控制范围内
- 不要投入你无法承受损失的资金

---

## 作者与致谢

**梦中分解与 AI 助手 dsv4**

此脚本完全免费，旨在帮助喜欢做模式外的家人们管住手降低赌性。希望牧原和东瑞一路长红，豆家军大获全胜。

- 项目地址：<https://github.com/ALTOLIAsaigao/DTZK>
- 问题反馈：QQ **2334947006**
