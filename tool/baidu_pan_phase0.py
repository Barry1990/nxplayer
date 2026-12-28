#!/usr/bin/env python3
"""Baidu Pan Phase 0 spike.

Verifies:
  1. Directory OAuth (show_dir=1) + code2token
  2. uinfo / file?method=list / multimedia?method=categorylist
  3. multimedia?method=filemetas (dlink/thumb/media_info) outside /apps
  4. dlink playback with User-Agent: pan.baidu.com + Range + 302 follow

Secrets are read from .secrets.local.json (gitignored); tokens are written to
.baidu_token.local.json (gitignored). Full tokens/dlinks are never printed.
"""

import json
import os
import secrets
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SECRETS_PATH = ROOT / ".secrets.local.json"
TOKEN_PATH = ROOT / ".baidu_token.local.json"

UA_PAN = "pan.baidu.com"


def log(title, value=""):
    print(f"\n=== {title} ===")
    if value != "":
        print(value)


def mask_secret(s, keep=4):
    if not s:
        return "<empty>"
    s = str(s)
    if len(s) <= keep * 2:
        return "*" * len(s)
    return f"{s[:keep]}...{s[-keep:]} (len={len(s)})"


def http_json(url, method="GET", body=None, headers=None, timeout=30):
    hdrs = {"User-Agent": UA_PAN}
    if headers:
        hdrs.update(headers)
    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        hdrs.setdefault("Content-Type", "application/json")
    req = urllib.request.Request(url, data=data, headers=hdrs, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            return resp.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            parsed = json.loads(raw) if raw else {}
        except Exception:
            parsed = {"_raw": raw[:500]}
        return e.code, parsed
    except Exception as e:  # noqa: BLE001
        return -1, {"_error": repr(e)}


def describe_err(payload):
    return {
        "errno": payload.get("errno"),
        "errmsg": payload.get("errmsg") or payload.get("_error") or payload.get("_raw"),
        "request_id": payload.get("request_id"),
    }


def load_secrets():
    if not SECRETS_PATH.exists():
        sys.exit(f"missing {SECRETS_PATH}")
    data = json.loads(SECRETS_PATH.read_text(encoding="utf-8"))
    for key in ("BAIDU_APP_KEY", "BAIDU_SECRET_KEY", "BAIDU_REDIRECT_URI"):
        if not data.get(key) or str(data[key]).startswith("REPLACE"):
            sys.exit(f"missing or placeholder {key} in {SECRETS_PATH}")
    return data


class CallbackServer(HTTPServer):
    allow_reuse_address = True


def run_auth(secrets_cfg):
    app_key = secrets_cfg["BAIDU_APP_KEY"]
    app_secret = secrets_cfg["BAIDU_SECRET_KEY"]
    redirect_uri = secrets_cfg["BAIDU_REDIRECT_URI"]
    parsed = urllib.parse.urlparse(redirect_uri)
    host = parsed.hostname or "127.0.0.1"
    port = parsed.port or 80
    callback_path = parsed.path or "/"

    state = secrets.token_urlsafe(16)
    result = {}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):  # silence default logging
            pass

        def do_GET(self):
            u = urllib.parse.urlparse(self.path)
            query = urllib.parse.parse_qs(u.query)
            if u.path != callback_path:
                self.send_response(404)
                self.end_headers()
                return
            result["code"] = (query.get("code") or [""])[0]
            result["state"] = (query.get("state") or [""])[0]
            result["errno"] = (query.get("errno") or [""])[0]
            result["errmsg"] = (query.get("errmsg") or [""])[0]
            ok = bool(result["code"]) and result["state"] == state
            msg = "授权成功，可以关闭此页面并回到终端。" if ok else "授权失败或 state 不匹配，请查看终端输出。"
            html = f"<!doctype html><meta charset='utf-8'><h2>{msg}</h2>".encode("utf-8")
            self.send_response(200 if ok else 400)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(html)))
            self.end_headers()
            self.wfile.write(html)

    server = CallbackServer((host, port), Handler)
    server.timeout = 1

    params = {
        "client_id": app_key,
        "redirect_uri": redirect_uri,
        "state": state,
        "show_dir": "1",
    }
    authorize_url = "https://pan.baidu.com/union/oauth/authorize?" + urllib.parse.urlencode(params)

    log("AUTHORIZE URL (open in browser on THIS Mac, log in with your Baidu account)")
    print(authorize_url)
    print("\nWaiting for callback on", redirect_uri, "for up to 10 minutes...")
    deadline = time.time() + 600
    while time.time() < deadline and "code" not in result:
        server.handle_request()
    server.server_close()

    if "code" not in result:
        sys.exit("timeout: no callback received")
    if result.get("errno"):
        sys.exit(f"authorize failed: errno={result['errno']} errmsg={result.get('errmsg')}")
    if result.get("state") != state:
        sys.exit("state mismatch; aborting")
    if not result.get("code"):
        sys.exit("callback has no code")

    log("CODE RECEIVED", f"code={mask_secret(result['code'])} state_ok=True")

    status, token_resp = http_json(
        "https://pan.baidu.com/xpan/oauth/code2token",
        method="POST",
        body={
            "client_id": app_key,
            "client_secret": app_secret,
            "code": result["code"],
            "redirect_uri": redirect_uri,
            "state": state,
        },
    )
    log("code2token HTTP", status)
    if token_resp.get("errno") not in (0, None):
        print(json.dumps(describe_err(token_resp), ensure_ascii=False, indent=2))
        sys.exit("code2token failed")
    if not token_resp.get("access_token"):
        print(json.dumps(token_resp, ensure_ascii=False, indent=2)[:1000])
        sys.exit("code2token returned no access_token")

    expires_in = int(token_resp.get("expires_in") or 0)
    now = int(time.time())
    token_data = {
        "obtained_at": now,
        "expires_at": now + expires_in,
        "expires_in": expires_in,
        "access_token": token_resp.get("access_token"),
        "refresh_token": token_resp.get("refresh_token"),
        "scope": token_resp.get("scope"),
        "authorized_paths": token_resp.get("authorized_paths") or [],
        "redirect_uri": token_resp.get("redirect_uri") or redirect_uri,
    }
    TOKEN_PATH.write_text(json.dumps(token_data, ensure_ascii=False, indent=2), encoding="utf-8")
    os.chmod(TOKEN_PATH, 0o600)
    log(
        "TOKEN SAVED",
        json.dumps(
            {
                "access_token": mask_secret(token_data["access_token"]),
                "refresh_token": mask_secret(token_data["refresh_token"]),
                "expires_in": expires_in,
                "scope": token_data["scope"],
                "authorized_paths": token_data["authorized_paths"],
                "file": str(TOKEN_PATH),
            },
            ensure_ascii=False,
            indent=2,
        ),
    )
    return token_data


def api_get(base, params, token):
    query = dict(params)
    query["access_token"] = token
    url = base + "?" + urllib.parse.urlencode(query, doseq=True)
    return http_json(url)


class RecordingRedirectHandler(urllib.request.HTTPRedirectHandler):
    def __init__(self):
        super().__init__()
        self.chain = []

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        self.chain.append({"status": code, "host": urllib.parse.urlparse(newurl).netloc})
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def run_checks(token_data):
    token = token_data["access_token"]
    paths = token_data.get("authorized_paths") or []
    root_path = paths[0] if paths else "/"
    log("AUTHORIZED PATHS", json.dumps(paths, ensure_ascii=False))

    # 1) uinfo
    status, uinfo = api_get(
        "https://pan.baidu.com/rest/2.0/xpan/nas",
        {"method": "uinfo", "vip_version": "v2"},
        token,
    )
    log("1) uinfo HTTP", status)
    print(
        json.dumps(
            {
                "errno": uinfo.get("errno"),
                "errmsg": uinfo.get("errmsg"),
                "baidu_name": uinfo.get("baidu_name"),
                "netdisk_name": uinfo.get("netdisk_name"),
                "vip_type": uinfo.get("vip_type"),
                "uk": uinfo.get("uk"),
                "avatar_url": "<present>" if uinfo.get("avatar_url") else None,
            },
            ensure_ascii=False,
            indent=2,
        )
    )

    # 2) file?method=list on authorized root (first non-/apps path if available)
    list_path = next((p for p in paths if not p.startswith("/apps/")), root_path)
    status, list_resp = api_get(
        "https://pan.baidu.com/rest/2.0/xpan/file",
        {"method": "list", "dir": list_path, "start": 0, "limit": 100, "order": "time", "desc": 1, "web": 1},
        token,
    )
    items = list_resp.get("list") or []
    dirs = [x for x in items if x.get("isdir") == 1]
    files = [x for x in items if x.get("isdir") != 1]
    log(f"2) file?method=list dir={list_path} HTTP", status)
    print(
        json.dumps(
            {
                **describe_err(list_resp),
                "count": len(items),
                "dirs_sample": [x.get("path") for x in dirs[:5]],
                "files_sample": [
                    {
                        "server_filename": x.get("server_filename"),
                        "size": x.get("size"),
                        "category": x.get("category"),
                        "server_mtime": x.get("server_mtime"),
                        "fs_id": x.get("fs_id"),
                    }
                    for x in files[:5]
                ],
            },
            ensure_ascii=False,
            indent=2,
        )
    )

    # 3) multimedia?method=categorylist (videos, recursion on authorized root)
    status, cat_resp = api_get(
        "https://pan.baidu.com/rest/2.0/xpan/multimedia",
        {"method": "categorylist", "category": 1, "parent_path": root_path, "recursion": 1, "start": 0, "limit": 100},
        token,
    )
    videos = cat_resp.get("list") or []
    log(f"3) categorylist parent_path={root_path} recursion=1 HTTP", status)
    print(
        json.dumps(
            {
                **describe_err(cat_resp),
                "count": len(videos),
                "has_more": cat_resp.get("has_more"),
                "cursor": cat_resp.get("cursor"),
                "videos_sample": [
                    {
                        "fs_id": v.get("fs_id"),
                        "path": v.get("path"),
                        "size": v.get("size"),
                        "server_mtime": v.get("server_mtime"),
                        "thumbs": "<present>" if v.get("thumbs") else None,
                    }
                    for v in videos[:5]
                ],
            },
            ensure_ascii=False,
            indent=2,
        )
    )

    # Determine candidate fs_ids to request dlink for (prefer videos found in step 3, else files from step 2)
    candidates = []
    for v in videos:
        if v.get("fs_id"):
            candidates.append(v)
    if not candidates:
        for f in files:
            if f.get("category") == 1 and f.get("fs_id"):
                candidates.append(f)
    candidates = candidates[:3]
    if not candidates:
        log("4) filemetas SKIPPED", "no video file found in scanned directory")
        return
    fsids = [int(c["fs_id"]) for c in candidates]

    # 4) multimedia?method=filemetas
    status, metas = api_get(
        "https://pan.baidu.com/rest/2.0/xpan/multimedia",
        {
            "method": "filemetas",
            "fsids": json.dumps(fsids),
            "dlink": 1,
            "thumb": 1,
            "needmedia": 1,
            "detail": 1,
        },
        token,
    )
    meta_list = metas.get("list") or []
    log(f"4) filemetas fsids={fsids} HTTP", status)
    meta_summary = []
    for m in meta_list:
        dlink = m.get("dlink") or ""
        meta_summary.append(
            {
                "errno": m.get("errno"),
                "fs_id": m.get("fs_id"),
                "filename": m.get("filename") or m.get("server_filename"),
                "size": m.get("size"),
                "dlink": f"<present len={len(dlink)} host={urllib.parse.urlparse(dlink).netloc}>" if dlink else None,
                "thumbs_present": bool(m.get("thumbs")),
                "media_info": m.get("media_info"),
                "category": m.get("category"),
            }
        )
    print(json.dumps({**describe_err(metas), "list": meta_summary}, ensure_ascii=False, indent=2))

    # 5) dlink playback test with UA + Range + redirect follow
    dlink_item = next((m for m in meta_list if m.get("dlink")), None)
    if not dlink_item:
        log("5) dlink test SKIPPED", "no dlink returned (check errno above)")
        return
    sep = "&" if "?" in dlink_item["dlink"] else "?"
    dl_url = dlink_item["dlink"] + sep + "access_token=" + urllib.parse.quote(token, safe="")

    redirect_handler = RecordingRedirectHandler()
    opener = urllib.request.build_opener(redirect_handler)
    req = urllib.request.Request(
        dl_url,
        headers={"User-Agent": UA_PAN, "Range": "bytes=0-1023"},
        method="GET",
    )
    log("5) dlink playback test (UA=pan.baidu.com, Range bytes=0-1023)")
    try:
        with opener.open(req, timeout=30) as resp:
            chunk = resp.read(1024)
            print(
                json.dumps(
                    {
                        "status": resp.status,
                        "final_host": urllib.parse.urlparse(resp.geturl()).netloc,
                        "redirect_chain": redirect_handler.chain,
                        "content_type": resp.headers.get("Content-Type"),
                        "content_range": resp.headers.get("Content-Range"),
                        "content_length": resp.headers.get("Content-Length"),
                        "bytes_read": len(chunk),
                        "first_bytes_hex": chunk[:16].hex(),
                    },
                    ensure_ascii=False,
                    indent=2,
                )
            )
    except urllib.error.HTTPError as e:
        body = e.read(500).decode("utf-8", errors="replace")
        log("5) dlink playback HTTP ERROR", f"status={e.code} body={body}")
    except Exception as e:  # noqa: BLE001
        log("5) dlink playback ERROR", repr(e))

    # 6) dlink without UA (informational only)
    try:
        req2 = urllib.request.Request(dl_url, headers={"Range": "bytes=0-15"}, method="GET")
        opener2 = urllib.request.build_opener(RecordingRedirectHandler())
        with opener2.open(req2, timeout=30) as resp:
            log("6) dlink without custom UA (informational)", f"status={resp.status} bytes={len(resp.read(16))}")
    except urllib.error.HTTPError as e:
        body = e.read(300).decode("utf-8", errors="replace")
        log("6) dlink without custom UA (informational)", f"status={e.code} body={body}")
    except Exception as e:  # noqa: BLE001
        log("6) dlink without custom UA (informational)", repr(e))


def run_refresh():
    if not TOKEN_PATH.exists():
        sys.exit("no token file; run auth first")
    secrets_cfg = load_secrets()
    token_data = json.loads(TOKEN_PATH.read_text(encoding="utf-8"))
    old_refresh = token_data.get("refresh_token")
    if not old_refresh:
        sys.exit("no refresh_token in token file")
    status, resp = http_json(
        "https://pan.baidu.com/xpan/oauth/refreshtoken",
        method="POST",
        body={
            "client_id": secrets_cfg["BAIDU_APP_KEY"],
            "client_secret": secrets_cfg["BAIDU_SECRET_KEY"],
            "refresh_token": old_refresh,
        },
    )
    log("refreshtoken HTTP", status)
    if resp.get("errno") not in (0, None) or not resp.get("access_token"):
        print(json.dumps(describe_err(resp), ensure_ascii=False, indent=2))
        print("NOTE: refresh failed; old refresh_token may now be invalid; re-run auth.")
        return
    now = int(time.time())
    expires_in = int(resp.get("expires_in") or 0)
    token_data.update(
        {
            "obtained_at": now,
            "expires_at": now + expires_in,
            "expires_in": expires_in,
            "access_token": resp.get("access_token"),
            "refresh_token": resp.get("refresh_token"),
            "scope": resp.get("scope") or token_data.get("scope"),
            "authorized_paths": resp.get("authorized_paths") or token_data.get("authorized_paths"),
        }
    )
    TOKEN_PATH.write_text(json.dumps(token_data, ensure_ascii=False, indent=2), encoding="utf-8")
    os.chmod(TOKEN_PATH, 0o600)
    log(
        "REFRESH OK",
        json.dumps(
            {
                "access_token": mask_secret(token_data["access_token"]),
                "refresh_token_changed": token_data["refresh_token"] != old_refresh,
                "expires_in": expires_in,
                "authorized_paths": token_data["authorized_paths"],
            },
            ensure_ascii=False,
            indent=2,
        ),
    )


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "auth"
    if mode == "auth":
        secrets_cfg = load_secrets()
        token_data = run_auth(secrets_cfg)
        run_checks(token_data)
    elif mode == "checks":
        if not TOKEN_PATH.exists():
            sys.exit("no token file; run auth first")
        run_checks(json.loads(TOKEN_PATH.read_text(encoding="utf-8")))
    elif mode == "refresh":
        run_refresh()
    else:
        sys.exit("usage: baidu_pan_phase0.py [auth|checks|refresh]")


if __name__ == "__main__":
    main()
