# OpenCode Remote — Auth Gateway (`services/auth-gateway`)

面向单用户自用场景的认证与反向代理网关（Bun + Hono + SQLite），对应 `docs/PRD.md` M0 里程碑。

## 核心能力
- **账号与安全**：用户名 + Argon2id 密码哈希（Bun 原生 `Bun.password`）、可选 RFC 6238 TOTP 两步验证、同一 IP 连续失败 5 次锁定 15 分钟（`429` + `Retry-After`）、防用户名枚举耗时对齐、SQLite 结构化登录审计日志。
- **令牌与设备管理**：HS256 Access Token（默认 15 分钟）+ Refresh Token 轮换（默认 30 天）与**重用检测**（检测到旧 refresh 被重放时立即吊销整条令牌链与设备）；支持设备列表与远程注销（`DELETE /auth/devices/:id` 立即失效）。
- **透明代理与工作区隔离**：校验 JWT 后剥离客户端 `Authorization` / `Cookie`，注入 `opencode` 的 `Basic Auth` 转发至 `127.0.0.1:4096`；强制校验 `x-opencode-directory` 与 `location[directory]` 必须位于 `/data/opencode-workspace` 内；对 SSE（`/api/event`）禁用缓冲与空闲超时。

## 本地测试
```bash
cd services/auth-gateway
npm install
npm run test:node   # Node 24+
# 或在安装了 Bun 的环境中：
bun test
```

## 账号管理命令（服务器端）
```bash
cd /opt/opencode-gateway
# 创建用户（从标准输入读取密码，避免留在历史记录）
printf '%s\n' '你的新密码' | sudo -u opencode DB_PATH=/var/lib/opencode-gateway/gateway.db /usr/local/bin/bun run src/cli.ts user create hang --password-stdin

# 修改密码（会自动注销所有已登录设备）
printf '%s\n' '你的新密码' | sudo -u opencode DB_PATH=/var/lib/opencode-gateway/gateway.db /usr/local/bin/bun run src/cli.ts user set-password hang --password-stdin

# 启用 / 关闭 TOTP 两步验证
sudo -u opencode DB_PATH=/var/lib/opencode-gateway/gateway.db /usr/local/bin/bun run src/cli.ts user totp-enable hang
sudo -u opencode DB_PATH=/var/lib/opencode-gateway/gateway.db /usr/local/bin/bun run src/cli.ts user totp-disable hang
```

## 无域名阶段本地连接（SSH 隧道）
```bash
ssh -N -L 8080:127.0.0.1:8080 root@<your-server-ip>
# 客户端服务器地址填写：http://127.0.0.1:8080
```
