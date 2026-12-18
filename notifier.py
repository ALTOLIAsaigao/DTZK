# -*- coding: utf-8 -*-
"""
notifier.py —— 第三方手机推送

OKX API 没有给 App 发任意文字的接口，所以脚本里的自定义警告
（手动加保证金、暂停/恢复、目标价到达等）通过第三方渠道推到手机。

支持渠道（config.json -> notify.channel）：
  - serverchan : Server酱，免费推微信（sct.ftqq.com 注册拿 SendKey）
  - pushplus   : PushPlus，免费推微信（pushplus.plus 注册拿 token）
  - bark       : Bark，iPhone 专用（填完整推送地址）
  - wecom      : 企业微信群机器人（群机器人 Webhook）
  - dingtalk   : 钉钉群机器人（Webhook，可选加签 Secret）
  - feishu     : 飞书群机器人（Webhook，可选签名校验 Secret）
  - email      : 邮件推送（SMTP，支持 465 SSL / 587 STARTTLS）
  - telegram   : Telegram Bot

任何渠道发送失败只记日志，不影响主流程。
"""
import base64
import hashlib
import hmac
import logging
import smtplib
import time
from email.message import EmailMessage
from urllib.parse import quote, quote_plus

import requests

logger = logging.getLogger("dtzk")


class Notifier:
    def __init__(self, cfg=None, proxy=""):
        self.cfg = cfg or {}
        self.proxy = str(proxy or "").strip()

    def _proxies(self):
        """HTTP 推送请求的代理设置；notify.use_proxy 关闭或代理地址为空时直连。"""
        if not self.cfg.get("use_proxy") or not self.proxy:
            return None
        return {"http": self.proxy, "https": self.proxy}

    @property
    def channel(self):
        return self.cfg.get("channel", "none")

    @property
    def enabled(self):
        return self.cfg.get("enabled", True) and self.channel != "none"

    @staticmethod
    def _resp_json(resp):
        try:
            data = resp.json()
            return data if isinstance(data, dict) else {}
        except ValueError:
            return {}

    @staticmethod
    def _dingtalk_sign(secret, timestamp_ms):
        """钉钉加签：HMAC-SHA256(key=secret, msg='timestamp\\nsecret') → base64 → urlencode。"""
        string_to_sign = f"{timestamp_ms}\n{secret}"
        code = hmac.new(secret.encode("utf-8"), string_to_sign.encode("utf-8"),
                        hashlib.sha256).digest()
        return quote_plus(base64.b64encode(code).decode("utf-8"))

    @staticmethod
    def _feishu_sign(secret, timestamp):
        """飞书签名校验：HMAC-SHA256(key='timestamp\\nsecret', msg='') → base64。"""
        string_to_sign = f"{timestamp}\n{secret}"
        code = hmac.new(string_to_sign.encode("utf-8"), b"", hashlib.sha256).digest()
        return base64.b64encode(code).decode("utf-8")

    def send(self, title, content):
        """发送通知（失败只记日志，返回是否成功）。"""
        if not self.enabled:
            return False
        ch = self.channel
        try:
            if ch == "serverchan":
                self._send_serverchan(title, content)
            elif ch == "pushplus":
                self._send_pushplus(title, content)
            elif ch == "bark":
                self._send_bark(title, content)
            elif ch == "wecom":
                self._send_wecom(title, content)
            elif ch == "dingtalk":
                self._send_dingtalk(title, content)
            elif ch == "feishu":
                self._send_feishu(title, content)
            elif ch == "email":
                self._send_email(title, content)
            elif ch == "telegram":
                self._send_telegram(title, content)
            else:
                return False
            logger.info("已推送通知[%s]: %s", ch, title)
            return True
        except Exception as e:
            logger.warning("推送[%s]失败: %s", ch, e)
            return False

    def test(self):
        """发送一条测试消息，返回 (ok, 说明)。"""
        if not self.enabled:
            return False, "当前未配置推送渠道（channel=none），请先在菜单里选择一个渠道"
        ok = self.send("OKX定投做空 · 测试", "这是一条测试通知，收到即表示配置成功 ✅")
        if ok:
            return True, f"已发送到 {self.channel}"
        return False, f"发送失败（渠道: {self.channel}），请检查上面的配置或网络，详细错误见日志"

    # ---------------------------------------------------------- 各渠道实现

    def _send_serverchan(self, title, content):
        key = self.cfg.get("serverchan_key", "")
        if not key:
            raise ValueError("未配置 Server酱 SendKey")
        r = requests.post(
            f"https://sctapi.ftqq.com/{key}.send",
            data={"title": title, "desp": content}, timeout=10,
            proxies=self._proxies())
        r.raise_for_status()
        data = self._resp_json(r)
        if data.get("code") != 0:
            raise RuntimeError(f"Server酱返回 code={data.get('code')} msg={data.get('message')}")

    def _send_pushplus(self, title, content):
        token = self.cfg.get("pushplus_token", "")
        if not token:
            raise ValueError("未配置 PushPlus token")
        r = requests.post(
            "https://www.pushplus.plus/send",
            json={"token": token, "title": title, "content": content}, timeout=10,
            proxies=self._proxies())
        r.raise_for_status()
        data = self._resp_json(r)
        if data.get("code") != 200:
            raise RuntimeError(f"PushPlus返回 code={data.get('code')} msg={data.get('msg')}")

    def _send_bark(self, title, content):
        url = self.cfg.get("bark_url", "").rstrip("/")
        if not url:
            raise ValueError("未配置 Bark 推送地址（如 https://api.day.app/你的设备key）")
        r = requests.get(
            f"{url}/{quote(title)}/{quote(content)}", timeout=10,
            proxies=self._proxies())
        r.raise_for_status()

    def _send_wecom(self, title, content):
        url = str(self.cfg.get("wecom_webhook", "")).strip()
        if not url:
            raise ValueError("未配置企业微信机器人 Webhook 地址")
        r = requests.post(
            url,
            json={"msgtype": "text", "text": {"content": f"{title}\n{content}"}},
            timeout=10, proxies=self._proxies())
        r.raise_for_status()
        data = self._resp_json(r)
        if data.get("errcode") != 0:
            raise RuntimeError(f"企业微信返回 errcode={data.get('errcode')} errmsg={data.get('errmsg')}")

    def _send_dingtalk(self, title, content):
        url = str(self.cfg.get("dingtalk_webhook", "")).strip()
        if not url:
            raise ValueError("未配置钉钉机器人 Webhook 地址")
        secret = str(self.cfg.get("dingtalk_secret", "")).strip()
        if secret:
            ts = str(int(time.time() * 1000))
            sep = "&" if "?" in url else "?"
            url = f"{url}{sep}timestamp={ts}&sign={self._dingtalk_sign(secret, ts)}"
        r = requests.post(
            url,
            json={"msgtype": "text", "text": {"content": f"{title}\n{content}"}},
            timeout=10, proxies=self._proxies())
        r.raise_for_status()
        data = self._resp_json(r)
        if data.get("errcode") != 0:
            raise RuntimeError(f"钉钉返回 errcode={data.get('errcode')} errmsg={data.get('errmsg')}")

    def _send_feishu(self, title, content):
        url = str(self.cfg.get("feishu_webhook", "")).strip()
        if not url:
            raise ValueError("未配置飞书机器人 Webhook 地址")
        payload = {"msg_type": "text", "content": {"text": f"{title}\n{content}"}}
        secret = str(self.cfg.get("feishu_secret", "")).strip()
        if secret:
            ts = str(int(time.time()))
            payload["timestamp"] = ts
            payload["sign"] = self._feishu_sign(secret, ts)
        r = requests.post(url, json=payload, timeout=10, proxies=self._proxies())
        r.raise_for_status()
        data = self._resp_json(r)
        code = data.get("code", data.get("StatusCode"))
        if code != 0:
            raise RuntimeError(
                f"飞书返回 code={code} msg={data.get('msg') or data.get('StatusMessage')}")

    def _send_email(self, title, content):
        host = str(self.cfg.get("smtp_host", "")).strip()
        user = str(self.cfg.get("smtp_user", "")).strip()
        password = str(self.cfg.get("smtp_password", "")).strip()
        to_raw = str(self.cfg.get("mail_to", "")).strip()
        if not host:
            raise ValueError("未配置 SMTP 服务器")
        if not user or not password:
            raise ValueError("未配置 SMTP 发件邮箱或密码/授权码")
        if not to_raw:
            raise ValueError("未配置收件邮箱")
        try:
            port = int(self.cfg.get("smtp_port", 465) or 465)
        except (TypeError, ValueError):
            port = 465
        to_list = [x.strip() for x in to_raw.replace(";", ",").split(",") if x.strip()]
        if not to_list:
            raise ValueError("收件邮箱格式不正确")

        msg = EmailMessage()
        msg["Subject"] = title
        msg["From"] = user
        msg["To"] = ", ".join(to_list)
        msg.set_content(f"{title}\n\n{content}")

        if port == 465:
            with smtplib.SMTP_SSL(host, port, timeout=15) as smtp:
                smtp.login(user, password)
                smtp.send_message(msg, from_addr=user, to_addrs=to_list)
        else:
            with smtplib.SMTP(host, port, timeout=15) as smtp:
                smtp.ehlo()
                if smtp.has_extn("starttls"):
                    smtp.starttls()
                    smtp.ehlo()
                smtp.login(user, password)
                smtp.send_message(msg, from_addr=user, to_addrs=to_list)

    def _send_telegram(self, title, content):
        token = self.cfg.get("telegram_bot_token", "")
        chat = self.cfg.get("telegram_chat_id", "")
        if not token or not chat:
            raise ValueError("未配置 Telegram bot token / chat_id")
        r = requests.post(
            f"https://api.telegram.org/bot{token}/sendMessage",
            json={"chat_id": chat, "text": f"{title}\n{content}"}, timeout=10,
            proxies=self._proxies())
        r.raise_for_status()
        data = self._resp_json(r)
        if data.get("ok") is not True:
            raise RuntimeError(f"Telegram 返回: {data.get('description') or data}")
