# OpenCode Remote — 产品需求文档（PRD）

| 项目 | 内容 |
| --- | --- |
| 产品名称 | OpenCode Remote（暂定，代号 `ocr`） |
| 文档版本 | v1.1（新增决策记录、无域名过渡方案） |
| 编写日期 | 2026-12-23 |
| 目标平台 | macOS 14+（主）、iOS / iPadOS 17+（次） |
| 使用者 | 仅本人（单用户），但必须账号密码登录 |
| 远端依赖 | 云端服务器（`<your-server-ip>`）上的 opencode v2.4.3（`opencode serve`） |
| 远端工作区 | `/data/opencode-workspace`（示例项目：`/data/opencode-workspace/opencode`） |

## 0. 决策记录

| 日期 | 决策 | 说明 |
| --- | --- | --- |
| 2026-12-23 | 客户端：**SwiftUI 原生 App，macOS 为主，iOS 为辅** | 一套代码，共享 ≥ 80% |
| 2026-12-23 | 网关：**Bun + Hono + SQLite** | 和 opencode 技术栈一致（服务器上已经有 Bun），部署简单 |
| 2026-12-23 | 域名：**暂不提供，后续补充** | 过渡方案见 §3.4；拿到域名后切换到网关模式，客户端只需改地址 |

---

## 1. 背景与目标

### 1.1 背景
- 服务器上已经装好 opencode v2.4.3，它通过 `opencode serve` 提供 v2 HTTP API（`/api/*`）和 SSE 事件流（`/api/event`）。
- 目前只能 SSH 上去用终端界面（TUI），手机和平板没法用，切换设备也不方便。
- 希望有一个原生 Apple 客户端：随时随地连上服务器上的 opencode，让 AI 在服务器上读代码、改代码、跑命令，并且能实时看到过程、审批危险操作。

### 1.2 产品目标
| 编号 | 目标 | 衡量标准 |
| --- | --- | --- |
| G1 | 远程完整使用 opencode 的核心能力（会话、对话、工具调用、权限审批、diff） | 覆盖 TUI 90% 的日常操作 |
| G2 | 安全：只有本人能访问 | 公网只开放 443；必须登录；登录失败会被限流；opencode 端口不对外 |
| G3 | 体验：流式输出流畅，断线后能恢复 | 首个 token 延迟 < 1.5s（不含模型耗时）；断线 5s 内自动重连并补齐事件 |
| G4 | 多端：Mac 和 iPhone 共用同一套代码 | SwiftUI 共享代码 ≥ 80% |

### 1.3 非目标（本期不做）
- 多用户、团队协作、计费。
- 在客户端本地运行 opencode 或模型。
- 完整替代 IDE（不做代码编辑器，只做查看和 diff）。
- 应用商店上架（自用，通过 Xcode 或 TestFlight 安装）。

---

## 2. 用户画像与使用场景

**用户：** 本人，全栈开发者，熟悉 opencode 和命令行，有一台云服务器。

| 场景 | 描述 | 关键需求 |
| --- | --- | --- |
| S1 在 Mac 上远程开发 | 在 Mac 上让 opencode 在服务器项目里实现功能、修 bug | 多会话、流式输出、diff 审阅、文件浏览 |
| S2 手机上看进度 | 外出时查看长任务进度，审批权限请求 | 推送通知、快速审批、只读浏览 |
| S3 手机上临时修复 | 收到报警后，用手机让 agent 查日志、改代码 | 快捷指令、选模型和 agent、执行 shell |
| S4 多项目切换 | 服务器上有多个项目目录 | 工作区（目录）切换、最近项目 |
| S5 安全登录 | 新设备、令牌过期、可疑登录 | 密码登录 + 可选 TOTP、Face ID / Touch ID 快速解锁、设备管理 |

---

## 3. 总体架构

```mermaid
flowchart LR
  subgraph Client["Apple 客户端 (SwiftUI)"]
    UI[界面层] --> VM[ViewModel / Store]
    VM --> API[OpenCodeClient<br/>REST + SSE]
    VM --> KC[(Keychain)]
  end
  subgraph Server["远程服务器"]
    Caddy["Caddy :443<br/>TLS + 限流"] --> GW["Auth Gateway :8080<br/>登录 / JWT / TOTP"]
    GW -->|"Basic Auth 由网关注入"| OC["opencode serve<br/>127.0.0.1:4096"]
    OC --> WS[("/data/opencode-workspace")]
  end
  API -- "HTTPS / SSE<br/>Bearer JWT" --> Caddy
```

### 3.1 组件说明
| 组件 | 职责 | 技术选型 |
| --- | --- | --- |
| Apple 客户端 | 界面、会话管理、流式渲染、权限审批、本地缓存 | Swift 6、SwiftUI、Observation、URLSession（SSE）、SwiftData（缓存） |
| Caddy | 自动申请 HTTPS 证书、反向代理、请求体大小限制、基础限流 | Caddy 2 |
| Auth Gateway | **用户名密码登录**、签发 JWT（access + refresh）、TOTP、设备管理、登录审计；转发请求时注入 opencode 的 Basic Auth | Bun + Hono（或 Go），SQLite |
| opencode serve | AI agent 本体，只监听 127.0.0.1:4096 | opencode v2.4.3，systemd 托管 |

### 3.2 认证分两层（纵深防御）
1. **第一层（网关，面向用户）：** 用户名 + 密码（argon2id 哈希）+ 可选 TOTP → 签发 JWT。客户端只持有 JWT。
2. **第二层（opencode 自带）：** 配置 `OPENCODE_SERVER_PASSWORD`（用户名固定为 `opencode`，可通过 `OPENCODE_SERVER_USERNAME` 修改）。只有网关知道这个密码，转发请求时加上 `Authorization: Basic ...`。
3. opencode 只绑定 127.0.0.1，就算网关被绕过，从公网也访问不到。

### 3.3 开发和调试模式（可选）
- **SSH 隧道模式：** `ssh -L 4096:127.0.0.1:4096 root@<your-server-ip>`，客户端直连 `http://127.0.0.1:4096`，使用 opencode 自带的 Basic Auth。这时客户端的"登录页"直接收集 opencode 的密码。
- 客户端里加一个"连接方式"设置项：`网关模式（推荐）` / `直连模式（隧道或内网）`。

### 3.4 没有域名时的过渡方案（当前阶段）
- 网关照常开发和部署，但**只监听 127.0.0.1:8080**，暂时不装 Caddy，公网也不开放新端口。
- 客户端通过 SSH 隧道访问：`ssh -N -L 8080:127.0.0.1:8080 root@<your-server-ip>`，然后把服务器地址填成 `http://127.0.0.1:8080`，**走网关模式**，登录流程和正式环境完全一样。
- 客户端 Debug 版本只对 `127.0.0.1` 放开 ATS（`NSAllowsLocalNetworking`），Release 版本强制 HTTPS。
- 拿到域名后：配好 DNS → 装 Caddy 自动申请证书 → 安全组放行 443 → 客户端把地址改成 `https://<域名>`，不需要改代码。
- iPhone 在过渡阶段只能在 Mac 模拟器里验证；如果要用真机，可以临时用 Tailscale 等 VPN 组网（可选）。

---

## 4. 功能需求

> 优先级：P0 = MVP 必须有；P1 = 第二个迭代；P2 = 以后再做。

### 4.1 账号与登录（AUTH）

| 编号 | 需求 | 优先级 | 验收标准 |
| --- | --- | --- | --- |
| AUTH-01 | 首次启动显示"服务器配置"：服务器地址（默认 `https://<域名>`）、连接方式 | P0 | 地址格式校验；能用 `GET /auth/health` 测试连通性，并显示延迟和服务端版本 |
| AUTH-02 | 用户名 + 密码登录 | P0 | 错误提示统一为"用户名或密码错误"（防止用户名枚举）；按钮有加载状态 |
| AUTH-03 | 可选 TOTP 二次验证 | P1 | 服务端开启后，登录第二步输入 6 位验证码；支持粘贴、自动提交 |
| AUTH-04 | 令牌管理 | P0 | access token 15 分钟、refresh token 30 天（轮换）；存 Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`）；401 时自动刷新一次 |
| AUTH-05 | 生物识别解锁 | P1 | 开启后，冷启动或后台超过 N 分钟（默认 5）需要 Face ID / Touch ID；失败 3 次退回密码登录 |
| AUTH-06 | 登录限流和锁定 | P0 | 同一 IP 连续失败 5 次锁 15 分钟；网关返回 429 时客户端显示倒计时 |
| AUTH-07 | 设备管理 | P1 | 设置页列出已登录设备（名称、最后活跃时间、IP），可以远程注销 |
| AUTH-08 | 退出登录 | P0 | 吊销 refresh token，清空 Keychain 和本地缓存，回到登录页 |
| AUTH-09 | 修改密码 | P2 | 需要旧密码；修改后其他设备全部下线 |

### 4.2 工作区 / 项目（WS）

| 编号 | 需求 | 优先级 | 验收标准 |
| --- | --- | --- | --- |
| WS-01 | 列出可用工作区目录（`/api/fs/list`，根目录限定在 `/data/opencode-workspace`） | P0 | 显示目录名、git 分支（`/api/vcs/branch`）、最近活动时间 |
| WS-02 | 切换当前工作区（对应 opencode 的 location 或 directory） | P0 | 切换后会话列表、文件树、VCS 状态都随之刷新 |
| WS-03 | 最近 / 置顶项目 | P1 | 本地保存，最多 10 个 |
| WS-04 | Git worktree 列表和切换（`/api/worktree`） | P2 | — |

### 4.3 会话管理（SES）

| 编号 | 需求 | 优先级 | 验收标准 |
| --- | --- | --- | --- |
| SES-01 | 会话列表（`/api/session`），按更新时间倒序 | P0 | 显示标题、最后一条消息摘要、状态（空闲 / 运行中 / 等待审批 / 出错）、时间 |
| SES-02 | 新建会话 | P0 | 可以选择 agent（`/api/agent`，如 build / plan）和模型（`/api/model`） |
| SES-03 | 重命名、删除、分享（导出 Markdown） | P1 | 删除要二次确认 |
| SES-04 | 搜索会话（标题和内容） | P1 | 本地缓存加服务端结果 |
| SES-05 | 运行中会话标记（`/api/session/active`） | P0 | 列表里有脉冲动画 |
| SES-06 | 中断当前运行（abort） | P0 | 1 秒内停止，并显示"已中断" |
| SES-07 | 会话统计（token、费用，`/api/experimental/session/stats`） | P2 | — |

### 4.4 对话与流式输出（CHAT）—— 核心

| 编号 | 需求 | 优先级 | 验收标准 |
| --- | --- | --- | --- |
| CHAT-01 | 发送消息（多行输入；Mac 上 ⌘↩ 发送，iOS 上点发送按钮） | P0 | 发送后立即显示乐观更新的气泡 |
| CHAT-02 | 订阅 `/api/event` SSE，增量渲染助手回复 | P0 | 支持 Markdown、代码高亮、表格；渲染不卡顿（60fps） |
| CHAT-03 | 工具调用卡片：read / edit / write / bash / grep / glob / webfetch 等 | P0 | 卡片显示工具名、参数摘要、状态（pending / running / done / error）、耗时；可以展开看完整输入输出 |
| CHAT-04 | 推理（thinking）块折叠显示 | P1 | 默认折叠，显示"思考了 Ns" |
| CHAT-05 | 内联 diff：edit / write 工具结果用 diff 视图展示 | P0 | 支持单栏和双栏；行号；+/- 着色 |
| CHAT-06 | `/` 斜杠命令补全（`/api/command`） | P1 | 输入 `/` 弹出命令列表，可以模糊匹配 |
| CHAT-07 | `@` 引用文件（`/api/fs/find`） | P1 | 输入 `@` 弹出文件搜索，选中后插入路径 |
| CHAT-08 | 图片和附件上传（截图、粘贴） | P2 | 不超过 10MB |
| CHAT-09 | 消息操作：复制、重新生成、从这里分叉、撤销（revert） | P1 | — |
| CHAT-10 | 切换模型和 agent（输入框上方的选择器） | P0 | 只对后续消息生效 |
| CHAT-11 | 断线重连 | P0 | SSE 断开后指数退避重连（1s, 2s, 4s… 最多 30s）；重连后拉取会话消息补齐；顶部显示"重新连接中…"横幅 |
| CHAT-12 | Todo 列表展示（agent 的 todowrite） | P1 | 会话顶部可折叠的进度条 |

### 4.5 权限审批（PERM）

| 编号 | 需求 | 优先级 | 验收标准 |
| --- | --- | --- | --- |
| PERM-01 | 收到权限请求事件时弹出审批面板（`/api/permission/request`） | P0 | 显示工具、命令或文件路径、风险等级；按钮：允许一次 / 总是允许 / 拒绝 |
| PERM-02 | 高危命令（`rm -rf`、`git push --force`、`DROP` 等）标红，需要长按确认 | P0 | 客户端本地正则判断风险等级 |
| PERM-03 | 已保存的权限规则管理（`/api/permission/saved`） | P1 | 列表展示，可以删除 |
| PERM-04 | 后台推送：等待审批时发本地通知或 APNs | P1 | 通知支持直接操作"允许 / 拒绝" |

### 4.6 文件与版本控制（FILE / VCS）

| 编号 | 需求 | 优先级 | 验收标准 |
| --- | --- | --- | --- |
| FILE-01 | 文件树浏览（`/api/fs/list`），懒加载 | P0 | 忽略 `.git`、`node_modules`（可以配置） |
| FILE-02 | 文件只读查看，带语法高亮 | P0 | 大于 1MB 的文件提示"文件过大"；支持行号和跳转 |
| FILE-03 | 文件搜索（`/api/fs/find`） | P1 | 模糊搜索 |
| VCS-01 | Git 状态（`/api/vcs/status`） | P0 | 列出修改、新增、删除的文件 |
| VCS-02 | Diff 查看（`/api/vcs/diff`） | P0 | 按文件分组，可以折叠 |
| VCS-03 | 一键让 agent 提交（发送预设提示词"提交当前改动"） | P1 | — |

### 4.7 终端（TERM）

| 编号 | 需求 | 优先级 | 验收标准 |
| --- | --- | --- | --- |
| TERM-01 | 执行单条 shell 命令并查看输出（`/api/shell`） | P1 | 输出流式显示；可以中断 |
| TERM-02 | 交互式 PTY（`/api/pty`，WebSocket） | P2 | 用 SwiftTerm 渲染 |

### 4.8 设置（SET）

| 编号 | 需求 | 优先级 |
| --- | --- | --- |
| SET-01 | 服务器地址、连接方式、连接测试 | P0 |
| SET-02 | 默认模型、默认 agent | P0 |
| SET-03 | 外观：跟随系统 / 浅色 / 深色；字号；代码字体 | P1 |
| SET-04 | 安全：生物识别、自动锁定时间、设备管理、退出登录 | P0/P1 |
| SET-05 | 服务端信息（`/api/info`）：版本、运行时长、工作区路径 | P0 |
| SET-06 | MCP 服务器状态（`/api/mcp`） | P2 |
| SET-07 | 清除本地缓存、导出日志 | P1 |

---

## 5. 界面与交互

### 5.1 信息架构
```mermaid
flowchart TD
  A[启动] --> B{有有效令牌?}
  B -- 否 --> C[服务器配置] --> D[登录] --> D2[TOTP 可选] --> E
  B -- 是 --> L{需要生物识别?} -- 是 --> L2[解锁] --> E
  L -- 否 --> E[主界面]
  E --> F[会话列表 / 侧边栏]
  E --> G[对话页]
  E --> H[文件]
  E --> I[Git 改动]
  E --> J[终端]
  E --> K[设置]
  G --> P[权限审批面板]
  G --> Q[工具详情 / diff]
```

### 5.2 页面清单
| 页面 | macOS 布局 | iOS 布局 |
| --- | --- | --- |
| 服务器配置 | 居中卡片 | 全屏表单 |
| 登录 / TOTP | 居中卡片 | 全屏 |
| 主界面 | 三栏 `NavigationSplitView`：工作区和会话 \| 对话 \| 检查器（文件、diff、todo） | `TabView`：会话 / 文件 / Git / 设置；对话页 push 进入 |
| 对话页 | 中栏 | 全屏，底部输入框 |
| 权限审批 | 对话框（sheet） | 底部弹出面板（sheet，`.medium` 高度） |
| 文件 / 代码查看 | 右栏检查器 | push 页面 |
| 设置 | 独立 Settings 窗口（⌘,） | Tab 页 |

### 5.3 视觉规范
- 风格：遵循 Apple 人机界面指南（HIG），毛玻璃材质（Material），SF Pro / SF Mono 字体。
- 主色：`#6E56CF`（紫）；成功 `#30A46C`；警告 `#F5A524`；危险 `#E5484D`。
- 深色模式为主（开发者习惯），浅色模式完整适配。
- 动效：流式文字淡入；运行中状态用脉冲圆点；工具卡片展开用 spring 动画。

### 5.4 快捷键（macOS）
| 快捷键 | 功能 |
| --- | --- |
| ⌘N | 新建会话 |
| ⌘↩ | 发送 |
| ⌘. | 中断运行 |
| ⌘K | 命令面板（切换会话、项目、模型） |
| ⌘1 / ⌘2 / ⌘3 | 检查器切换：文件 / Git / Todo |
| ⌘⇧A / ⌘⇧D | 审批面板：允许 / 拒绝 |

---

## 6. 接口设计

### 6.1 Auth Gateway 接口（自研）
| 方法 | 路径 | 说明 | 请求 / 响应 |
| --- | --- | --- | --- |
| GET | `/auth/health` | 健康检查 | `{ ok, version, opencode: { version, up } }` |
| POST | `/auth/login` | 登录 | 请求 `{ username, password, device: { id, name, platform } }` → 返回 `{ accessToken, refreshToken, expiresIn }` 或 `{ totpRequired: true, ticket }` |
| POST | `/auth/totp` | 二次验证 | 请求 `{ ticket, code }` → 返回令牌 |
| POST | `/auth/refresh` | 刷新令牌（轮换） | 请求 `{ refreshToken }` → 返回新令牌对 |
| POST | `/auth/logout` | 注销当前设备 | — |
| GET | `/auth/devices` | 设备列表 | — |
| DELETE | `/auth/devices/:id` | 远程注销设备 | — |
| ANY | `/api/*` | **透明代理**到 opencode | 校验 JWT → 去掉 Authorization → 注入 Basic Auth → 转发；SSE 关闭缓冲 |

### 6.2 opencode v2 API（使用的部分）
| 能力 | 接口 |
| --- | --- |
| 服务信息 | `GET /api/info` |
| 事件流 | `GET /api/event`（SSE） |
| 会话 | `GET/POST /api/session`，`GET /api/session/active` |
| Agent / 模型 / 命令 | `GET /api/agent`，`GET /api/model`，`GET /api/model/default`，`GET /api/command` |
| 权限 | `/api/permission/request`，`/api/permission/saved` |
| 文件 | `GET /api/fs/list`，`GET /api/fs/find` |
| 版本控制 | `/api/vcs/status`，`/api/vcs/diff`，`/api/vcs/branch` |
| Shell / PTY | `/api/shell`，`/api/shell/:id/output`，`/api/pty` |
| MCP | `GET /api/mcp` |

> 实现时以服务器上的 `GET /api/reference`（OpenAPI 文档）为准，可以用 `packages/sdk` 或 OpenAPI 生成 Swift 客户端（swift-openapi-generator）。

### 6.3 SSE 处理要求
- 用 `URLSession.bytes(for:)` 按行解析 `event:` 和 `data:`；记录 `Last-Event-ID`（如果服务端支持）。
- 心跳超时 45 秒，没收到数据就判定断线并重连。
- 事件分发到 `SessionStore`，按 `sessionID` 路由；用 actor 保证线程安全。

---

## 7. 数据模型（客户端）

```mermaid
erDiagram
  ServerProfile ||--o{ Workspace : has
  Workspace ||--o{ Session : has
  Session ||--o{ Message : has
  Message ||--o{ Part : has
  Session ||--o{ PermissionRequest : raises
  ServerProfile { string id string baseURL string mode string username }
  Workspace { string path string branch date lastActive bool pinned }
  Session { string id string title string agent string model string status date updatedAt }
  Message { string id string role date createdAt }
  Part { string id string type string text json toolInput json toolOutput string state }
  PermissionRequest { string id string tool string pattern string risk string status }
```

- 令牌只存 Keychain，不进 SwiftData。
- 缓存最近 50 个会话的消息，支持离线只读查看。

---

## 8. 非功能需求

| 类别 | 要求 |
| --- | --- |
| 安全 | 只允许 TLS 1.2 及以上；可选证书固定（pinning）；JWT 用 HS256 签名，密钥 32 字节以上；密码用 argon2id 哈希；网关记录登录审计日志；opencode 不以 root 运行（建议新建 `opencode` 用户，工作区限定在 `/data/opencode-workspace`）；防火墙只放行 22 和 443 |
| 性能 | 冷启动 < 1.5s；会话列表 < 500ms；单个会话 1000 条消息时滚动保持 60fps（`LazyVStack` + 增量渲染） |
| 可靠性 | systemd 托管 opencode 和网关，崩溃自动重启；客户端断线自动重连并补齐 |
| 可观测 | 网关输出结构化访问日志；客户端本地日志（OSLog），可以导出 |
| 兼容性 | macOS 14+、iOS 17+；opencode ≥ 2.4 |
| 隐私 | 不接第三方统计；所有数据只在本机和自己的服务器上 |

---

## 9. 服务端部署方案

1. **创建运行用户：** `useradd -r -m opencode`，把 `/data/opencode-workspace` 的属主改成这个用户。
2. **opencode systemd 服务：**
   ```ini
   [Service]
   User=opencode
   Environment=OPENCODE_SERVER_PASSWORD=<随机 32 字节>
   ExecStart=/home/opencode/.opencode/bin/opencode serve --hostname 127.0.0.1 --port 4096
   WorkingDirectory=/data/opencode-workspace
   Restart=always
   ```
3. **Auth Gateway systemd 服务：** 监听 127.0.0.1:8080，环境变量 `JWT_SECRET`、`OC_UPSTREAM=http://127.0.0.1:4096`、`OC_PASSWORD`。
4. **Caddy：**
   ```
   oc.example.com {
     encode gzip
     reverse_proxy 127.0.0.1:8080 { flush_interval -1 }
   }
   ```
5. **初始化账号：** `gateway user create hang`（交互式输入密码，可选生成 TOTP 二维码）。
6. **防火墙：** 阿里云安全组只放行 22 和 443（80 端口只在申请证书时临时放行）。

---

## 10. 里程碑

| 阶段 | 时间 | 内容 |
| --- | --- | --- |
| M0 基础设施 | 第 1 周 | opencode 服务化、网关（登录、JWT、代理）、Caddy、HTTPS |
| M1 MVP | 第 2–3 周 | 所有 P0：登录、工作区、会话、流式对话、工具卡片、diff、权限审批、文件浏览、Git 状态、设置 |
| M2 增强 | 第 4–5 周 | P1：TOTP、生物识别、斜杠命令、@ 文件、推送通知、终端、Todo |
| M3 打磨 | 第 6 周 | P2、性能优化、TestFlight 自用分发 |

---

## 11. 风险与对策

| 风险 | 影响 | 对策 |
| --- | --- | --- |
| opencode v2 API 变化（版本更新快） | 客户端出错 | 从 `/api/reference` 生成客户端；网关上报版本，客户端检测兼容性 |
| SSE 被代理缓冲 | 流式输出卡顿 | Caddy 设 `flush_interval -1`；网关关闭压缩和缓冲 |
| agent 执行危险命令 | 服务器被破坏 | 非 root 运行、权限审批、高危命令二次确认、定期快照 |
| 令牌泄露 | 被他人控制 | access token 短有效期、refresh 轮换并检测重用、设备注销、可选 TOTP |
| 移动网络不稳定 | 体验差 | 断线重连、补齐事件、本地缓存 |

---

## 12. 验收清单（MVP）
- [ ] 公网扫描只能看到 22 和 443；直接访问 4096 被拒绝。
- [ ] 没登录时访问 `/api/*` 返回 401；密码错 5 次后返回 429。
- [ ] Mac 上新建会话，让 agent 修改一个文件：能看到流式输出、工具卡片、diff。
- [ ] agent 执行 bash 时弹出审批面板；拒绝后 agent 收到拒绝结果。
- [ ] 断网 10 秒后恢复，会话内容完整，没有重复也没有丢失。
- [ ] iPhone 上能完成登录、查看会话、审批、发消息。

---

## 附录 A：原型
可在浏览器中查看的原型位于 `prototype/index.html`（直接双击打开，或运行 `python3 -m http.server -d prototype 8000`）。
