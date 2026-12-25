# OpenCode Remote

在 Mac 和 iPhone 上远程使用云端服务器上的 opencode 的原生客户端（本人自用，需要账号密码登录）。

## 目录
| 路径 | 说明 |
| --- | --- |
| `docs/PRD.md` | 产品需求文档（v1.1） |
| `prototype/` | 可在浏览器中查看的交互原型（index.html + styles.css + app.js） |
| `services/auth-gateway/` | M0/M3 认证与反向代理网关（Bun + Hono + SQLite + PTY WebSocket 桥接，已部署至服务器 `127.0.0.1:8080`，含 `deploy/Caddyfile.example` 后续域名模板） |
| `apps/OpenCodeRemote/` | M1–M3 Apple 原生客户端 v1.0.0（SwiftUI，macOS 主端 + iOS 共享核心与界面层） |

## 启动客户端（M1）
1. 在本地终端开启 SSH 隧道连接服务器网关：
   ```bash
   ssh -N -L 8080:127.0.0.1:8080 root@<your-server-ip>
   ```
2. 打包并运行 macOS 客户端：
   ```bash
   bash apps/OpenCodeRemote/scripts/build-macos-app.sh
   open apps/OpenCodeRemote/build/OpenCodeRemote.app
   ```
   （也可直接执行 `open apps/OpenCodeRemote/Package.swift` 在 Xcode 中运行或调试 macOS / iOS 目标）

## 查看原型
```bash
open prototype/index.html
# 或
python3 -m http.server -d prototype 8000   # 然后访问 http://localhost:8000
```
