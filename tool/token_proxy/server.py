#!/usr/bin/env python3
"""极简百度网盘 OAuth Token Proxy 模板（仅依赖 Python 标准库）。

用途：
  商用公开分发时，将 BAIDU_SECRET_KEY 保存在服务端环境变量中，
  避免将 SecretKey 打包进客户端二进制文件。

环境变量：
  BAIDU_APP_KEY      (必填)
  BAIDU_SECRET_KEY   (必填)
  BAIDU_REDIRECT_URI (可选，默认 http://127.0.0.1:18080/baidu/callback)
  PORT               (可选，默认 8787)
  HOST               (可选，默认 127.0.0.1；容器部署可设为 0.0.0.0)

接口：
  GET  /health
  POST /oauth/code2token    body: {"code": "...", "redirect_uri": "..."}
  POST /oauth/refreshtoken  body: {"refresh_token": "..."}
"""

import json
import os
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer

APP_KEY = os.environ.get("BAIDU_APP_KEY", "").strip()
SECRET_KEY = os.environ.get("BAIDU_SECRET_KEY", "").strip()
DEFAULT_REDIRECT_URI = os.environ.get(
    "BAIDU_REDIRECT_URI", "http://127.0.0.1:18080/baidu/callback"
).strip()
HOST = os.environ.get("HOST", "127.0.0.1").strip()
PORT = int(os.environ.get("PORT", "8787"))

TOKEN_ENDPOINTS = {
    "/oauth/code2token": "https://pan.baidu.com/xpan/oauth/code2token",
    "/oauth/refreshtoken": "https://pan.baidu.com/xpan/oauth/refreshtoken",
}


class ProxyHandler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        # 仅记录路径与状态码，严禁打印请求体或 token。
        print(f"[token_proxy] {self.command} {self.path} - {args[1] if len(args) > 1 else ''}")

    def _send_json(self, status, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self._send_json(200, {"ok": True, "configured": bool(APP_KEY and SECRET_KEY)})
            return
        self._send_json(404, {"error": "not_found"})

    def do_POST(self):
        upstream = TOKEN_ENDPOINTS.get(self.path)
        if not upstream:
            self._send_json(404, {"error": "not_found"})
            return
        if not APP_KEY or not SECRET_KEY:
            self._send_json(500, {"error": "server_not_configured"})
            return

        length = int(self.headers.get("Content-Length", "0"))
        try:
            body = json.loads(self.rfile.read(length) or b"{}")
        except json.JSONDecodeError:
            self._send_json(400, {"error": "invalid_json"})
            return

        if self.path == "/oauth/code2token":
            code = str(body.get("code", "")).strip()
            redirect_uri = str(body.get("redirect_uri") or DEFAULT_REDIRECT_URI).strip()
            if not code:
                self._send_json(400, {"error": "missing_code"})
                return
            form = {
                "grant_type": "authorization_code",
                "code": code,
                "client_id": APP_KEY,
                "client_secret": SECRET_KEY,
                "redirect_uri": redirect_uri,
            }
        else:
            refresh_token = str(body.get("refresh_token", "")).strip()
            if not refresh_token:
                self._send_json(400, {"error": "missing_refresh_token"})
                return
            form = {
                "grant_type": "refresh_token",
                "refresh_token": refresh_token,
                "client_id": APP_KEY,
                "client_secret": SECRET_KEY,
            }

        req = urllib.request.Request(
            upstream,
            data=urllib.parse.urlencode(form).encode("utf-8"),
            headers={"Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                raw = resp.read().decode("utf-8", errors="replace")
                self._send_json(resp.status, json.loads(raw))
        except urllib.error.HTTPError as e:
            raw = e.read().decode("utf-8", errors="replace")
            try:
                payload = json.loads(raw)
            except json.JSONDecodeError:
                payload = {"error": "upstream_http_error", "status": e.code}
            self._send_json(e.code, payload)
        except Exception:
            self._send_json(502, {"error": "upstream_unreachable"})


def main():
    server = HTTPServer((HOST, PORT), ProxyHandler)
    print(f"[token_proxy] listening on http://{HOST}:{PORT}")
    server.serve_forever()


if __name__ == "__main__":
    main()
