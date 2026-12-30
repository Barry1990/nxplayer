# 百度网盘 OAuth Token Proxy 部署说明

本目录提供商用公开分发时的服务端 Token 代理最小模板（零第三方依赖，仅使用 Python 标准库），用于将 `BAIDU_SECRET_KEY` 留在服务端，避免写入客户端二进制。

## 本地试运行

```bash
export BAIDU_APP_KEY="你的AppKey"
export BAIDU_SECRET_KEY="你的SecretKey"
export BAIDU_REDIRECT_URI="http://127.0.0.1:18080/baidu/callback"
python3 tool/token_proxy/server.py
```

健康检查：

```bash
curl http://127.0.0.1:8787/health
```

## 上线加固建议

- 部署在反向代理（Nginx / Caddy / Cloudflare）后强制启用 **HTTPS**。
- 增加按 IP / 设备 ID 的速率限制与 `redirect_uri` 白名单校验。
- 不要在任何访问日志或错误监控中记录请求体或响应体（包含 `code` / `access_token` / `refresh_token`）。
- 客户端接入时只需将 `BaiduOAuthService` 的换券与刷新接口指向该代理域名，无需再向客户端注入 `BAIDU_SECRET_KEY`。
