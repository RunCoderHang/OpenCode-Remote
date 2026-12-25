# OpenCode Remote — Apple 原生客户端 (`apps/OpenCodeRemote`)

基于 SwiftUI 的跨端原生客户端（macOS 为主，iOS 共享 `OpenCodeRemoteCore` + `OpenCodeRemoteUI` ≥ 95% 代码），已完成 `docs/PRD.md` **M1 (MVP)**、**M2 (增强)** 与 **M3 (进阶与 Release 打磨，v1.0.0)** 全部里程碑。

## 已支持特性（M1 + M2 + M3）
- **认证与安全**：网关账号密码登录、客户端内在线修改密码（自动下线其他已登录设备，`AUTH-09`）、可选 TOTP 两步验证、Keychain 令牌持久化、`401` 自动刷新、`429` 锁定倒计时、Touch ID / Face ID 生物识别快速解锁与后台超时自动锁定、已登录设备管理与远程注销。
- **流式对话与多媒体附件**：字节级 SSE 实时流、断线指数退避自动重连、`/` 斜杠命令模糊补全、`@` 远端文件模糊搜索引用、**图片/文件附件选择与剪贴板截图一键粘贴（`≤10MB` Base64 内联投递，`CHAT-08`）**、消息复制 / 重新生成 / 分叉（Fork）/ 撤销并回滚文件（Revert）、会话 Markdown 导出、顶部可折叠 Todo 进度栏。
- **权限审批与通知**：实时权限审批弹窗、高危命令禁用“总是允许”并强制长按 1 秒确认、已保存权限规则查看与删除、后台本地通知快捷审批。
- **检查器、统计、MCP 与双模终端**：Git Worktree 扫描与切换（`WS-04`）、懒加载文件树 + 文件模糊搜索 + 只读代码高亮预览、Git 改动与单/双栏 Diff、**单条命令 + WebSocket 交互式持久 PTY 双模远程终端（`TERM-01` & `TERM-02`）**、**全局会话与 Token/费用统计看板（`SES-07`）**、**MCP 服务器状态查看与运行时连接/断开（`SET-06`）**、`⌘K` 全局命令面板、深浅色外观与字号切换、诊断日志查看与 `.log` 导出、定制 `AppIcon.icns` 与 Release 优化构建。

## 1. 启动本地 SSH 隧道（无域名过渡阶段）
在终端保持运行：
```bash
ssh -N -L 8080:127.0.0.1:8080 root@<your-server-ip>
```
启动 App 后：
- **连接方式**：`网关模式（推荐）`
- **服务器地址**：`http://127.0.0.1:8080`
- **用户名**：`hang`（密码见服务器 `/root/.opencode-gateway-credentials` 或使用 `opencode-gateway-passwd hang` 重置）

## 2. 编译与打包 macOS `.app`
```bash
cd apps/OpenCodeRemote
bash scripts/build-macos-app.sh
open build/OpenCodeRemote.app
```

## 3. 在 Xcode 中打开双 Target 宿主工程（macOS + iPhone 模拟器 / 真机）
```bash
open apps/OpenCodeRemote/OpenCodeRemote.xcodeproj
```
- **在 Mac 上调试运行**：顶部 Scheme 选择 `OpenCodeRemote-macOS` → 运行目标选 `My Mac` → `⌘R`。
- **在 iPhone 模拟器上运行**：顶部 Scheme 选择 `OpenCodeRemote-iOS` → 运行目标选任意 iPhone 模拟器 → `⌘R`（模拟器可直接访问本机 `http://127.0.0.1:8080` SSH 隧道）。
- **安装到你自己的 iPhone 真机**：
  1. 在 Xcode 左侧点击 `OpenCodeRemote` 工程 → 选中 Targets 下的 `OpenCodeRemote-iOS` → 打开 **Signing & Capabilities**。
  2. 勾选 `Automatically manage signing`，在 **Team** 下拉框选择你的个人 Apple ID（`Personal Team`）；如提示 Bundle Identifier 已被占用，将 `com.hang.OpenCodeRemote.ios` 微调为你专属的前缀即可。
  3. 用数据线连接 iPhone，顶部目标选择你的真机并按 `⌘R` 安装（首次安装需在 iPhone「设置 → 通用 → VPN 与设备管理」中信任开发者证书；无域名阶段真机可通过同一局域网下 Mac 开启 `ssh -N -L 0.0.0.0:8080:127.0.0.1:8080 root@<your-server-ip>` 或 Tailscale 访问，有域名后直接填 `https://你的域名`）。
- **后续新增源码文件后同步更新 `.xcodeproj`**：
  ```bash
  python3 apps/OpenCodeRemote/scripts/generate-xcodeproj.py
  ```

## 4. 运行单元测试与端到端联调测试
```bash
cd apps/OpenCodeRemote
swift test
```
