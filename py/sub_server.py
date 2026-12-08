#!/usr/bin/env python3
"""Sing-box 用户订阅服务（极简只读）。

GET /<32位随机码> → base64 通用链接 + subscription-userinfo 响应头（小火箭格式）。
节点内容由管理脚本预先写入 index.json；流量与到期每次请求实时读取用户数据库。
用法: sub_server.py <订阅数据目录> <用户数据库路径>
"""
import calendar
import datetime
import http.server
import json
import os
import re
import socket
import sys
import threading

TOKEN_RE = re.compile(r"^/([A-Za-z0-9]{32})$")
GIB = 1073741824
BUSINESS_UTC_OFFSET = 8 * 3600  # 与脚本 BUSINESS_TZ=CST-8 一致


class JsonCache:
    """按文件修改时间缓存 JSON，文件损坏时沿用上一份有效内容。"""

    def __init__(self, path):
        self.path = path
        self.mtime = None
        self.data = {}
        self.lock = threading.Lock()

    def get(self):
        with self.lock:
            try:
                mtime = os.stat(self.path).st_mtime_ns
            except OSError:
                return {}
            if mtime != self.mtime:
                try:
                    with open(self.path, encoding="utf-8") as f:
                        data = json.load(f)
                    if isinstance(data, dict):
                        self.data = data
                        self.mtime = mtime
                except (OSError, ValueError):
                    pass
            return self.data


def _int(value):
    try:
        return int(float(value))
    except (TypeError, ValueError):
        return 0


def expire_epoch(expire_at):
    """到期日 YYYY-MM-DD 当天 00:00（东八区）即视为到期；0/空表示永久。"""
    text = str(expire_at or "0").strip()
    if text in ("", "0"):
        return None
    try:
        day = datetime.datetime.strptime(text, "%Y-%m-%d")
    except ValueError:
        return None
    return calendar.timegm(day.timetuple()) - BUSINESS_UTC_OFFSET


def userinfo_header(user):
    """subscription-userinfo: upload=; download=; total=; expire=（不限流量/永久则省略对应项）"""
    up = max(0, _int(user.get("used_up_bytes")))
    down = max(0, _int(user.get("used_down_bytes")))
    used = max(0, up + down + _int(user.get("manual_added_bytes")))
    upload = min(up, used)
    parts = ["upload=%d" % upload, "download=%d" % (used - upload)]
    quota_gb = _int(user.get("quota_gb"))
    if quota_gb > 0:
        parts.append("total=%d" % (quota_gb * GIB))
    expire = expire_epoch(user.get("expire_at"))
    if expire is not None:
        parts.append("expire=%d" % expire)
    return "; ".join(parts)


def lookup(index, users, token):
    """返回 (body, header)；随机码无效、用户已删除或同名新号（uid 不符）时返回 None。"""
    entry = (index.get("tokens") or {}).get(token)
    if not isinstance(entry, dict):
        return None
    name = entry.get("user") or ""
    user = (users.get("users") or {}).get(name)
    if not isinstance(user, dict):
        return None
    if str(user.get("uid") or "") != str(entry.get("uid") or ""):
        return None
    return str(entry.get("body") or ""), userinfo_header(user)


def make_handler(index_cache, db_cache):
    class Handler(http.server.BaseHTTPRequestHandler):
        server_version = "nginx"
        sys_version = ""

        def _serve(self, with_body):
            match = TOKEN_RE.match(self.path.split("?", 1)[0])
            found = lookup(index_cache.get(), db_cache.get(), match.group(1)) if match else None
            if found is None:
                self.send_response(404)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            body, header = found
            payload = body.encode("ascii", "ignore")
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("subscription-userinfo", header)
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            if with_body:
                self.wfile.write(payload)

        def do_GET(self):
            self._serve(True)

        def do_HEAD(self):
            self._serve(False)

        def log_message(self, *args):
            pass  # 不记访问日志，避免随机码落盘

    return Handler


class DualStackServer(http.server.ThreadingHTTPServer):
    daemon_threads = True
    address_family = socket.AF_INET6

    def server_bind(self):
        try:
            self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        except (AttributeError, OSError):
            pass
        super().server_bind()


def main():
    if len(sys.argv) != 3:
        print("usage: sub_server.py <subscription_dir> <user_db_file>", file=sys.stderr)
        return 2
    sub_dir, db_file = sys.argv[1], sys.argv[2]
    try:
        with open(os.path.join(sub_dir, "server.json"), encoding="utf-8") as f:
            port = int(json.load(f).get("port") or 25889)
    except (OSError, ValueError, TypeError):
        port = 25889
    handler = make_handler(JsonCache(os.path.join(sub_dir, "index.json")), JsonCache(db_file))
    try:
        server = DualStackServer(("::", port), handler)
    except OSError:
        server = http.server.ThreadingHTTPServer(("0.0.0.0", port), handler)
        server.daemon_threads = True
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
