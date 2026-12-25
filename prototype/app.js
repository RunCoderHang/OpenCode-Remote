/* OpenCode Remote 原型 —— 纯前端模拟，无真实网络请求 */
const state = { device: "mac", screen: "main", theme: "dark", running: false, activeSes: "s1", insTab: "files", iosTab: "sessions", iosChat: false };
const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const dev = $("#device");

/* ---------- 模拟数据 ---------- */
const sessions = [
  { id: "s1", title: "为网关增加 JWT 刷新令牌轮换", sum: "正在修改 src/auth/refresh.ts …", time: "刚刚", st: "run" },
  { id: "s2", title: "修复 SSE 在 Caddy 下被缓冲", sum: "等待审批：bash systemctl reload caddy", time: "3 分钟", st: "warn" },
  { id: "s3", title: "README 中文翻译校对", sum: "已完成 12 处修改", time: "1 小时", st: "ok" },
  { id: "s4", title: "排查 opencode serve 内存占用", sum: "heap dump 分析完成", time: "昨天", st: "ok" },
  { id: "s5", title: "迁移 v1 会话数据", sum: "错误：migration 超时", time: "周一", st: "err" },
  { id: "s6", title: "plan：Apple 客户端架构", sum: "使用 plan agent 生成了 8 步计划", time: "12/20", st: "ok" },
];
const stLabel = { run: ["运行中", "accent"], warn: ["待审批", "warn"], ok: ["空闲", ""], err: ["出错", "danger"] };
const tree = `
<div>📁 opencode-workspace</div>
<div style="padding-left:16px">📂 opencode</div>
<div style="padding-left:32px">📁 .opencode</div>
<div style="padding-left:32px">📂 packages</div>
<div style="padding-left:48px">📁 cli</div>
<div style="padding-left:48px">📂 server</div>
<div style="padding-left:64px">📂 src</div>
<div style="padding-left:80px" class="m">📄 auth.ts  M</div>
<div style="padding-left:80px">📄 routes.ts</div>
<div style="padding-left:80px">📄 event-feed.ts</div>
<div style="padding-left:80px" class="a">📄 refresh.ts  A</div>
<div style="padding-left:48px">📁 sdk</div>
<div style="padding-left:48px">📁 tui</div>
<div style="padding-left:32px">📄 package.json</div>
<div style="padding-left:32px">📄 AGENTS.md</div>
<div style="padding-left:32px">📄 README.zh.md</div>
<div style="padding-left:16px">📁 MyBlog</div>`;
const changes = [["M", "packages/server/src/auth.ts", "+18 −4"], ["A", "packages/server/src/refresh.ts", "+64"], ["M", "packages/server/test/auth.test.ts", "+32 −2"], ["D", "packages/server/src/legacy-token.ts", "−41"]];
const diffHTML = `
<div class="diff">
  <div class="fh"><span>packages/server/src/auth.ts</span><span><span style="color:var(--ok)">+3</span> <span style="color:var(--danger)">−1</span></span></div>
  <div class="l x"><span class="n">58</span><span class="c">export function issueSession(config: Info, now = Date.now()) {</span></div>
  <div class="l x"><span class="n">59</span><span class="c">  if (Option.isNone(config.password)) return</span></div>
  <div class="l d"><span class="n">60</span><span class="c">  const expires = String(Math.floor(now / 1000) + SESSION_TTL_SECONDS)</span></div>
  <div class="l a"><span class="n">60</span><span class="c">  const expires = String(Math.floor(now / 1000) + ACCESS_TTL_SECONDS)</span></div>
  <div class="l a"><span class="n">61</span><span class="c">  const refresh = issueRefresh(config, now)</span></div>
  <div class="l a"><span class="n">62</span><span class="c">  return { access: sign(expires, config), refresh }</span></div>
  <div class="l x"><span class="n">63</span><span class="c">}</span></div>
</div>`;

/* ---------- 外壳 ---------- */
const macChrome = (title, body) => `<div class="titlebar"><div class="lights"><i></i><i></i><i></i></div><div class="t">${title}</div><div style="width:52px"></div></div>${body}`;
const iosChrome = (body) => `<div class="statusbar"><span>9:41</span><span>􀙇 5G 􀛨</span></div>${body}`;
const wrap = (title, body) => (state.device === "mac" ? macChrome(title, body) : iosChrome(body));

/* ---------- 认证页 ---------- */
function vSetup() {
  return wrap("OpenCode Remote — 服务器配置", `
  <div class="auth-wrap"><div class="auth-card">
    <div class="app-icon">◆</div>
    <h2>连接到你的 OpenCode 服务器</h2>
    <p class="desc">首次使用需配置服务器地址。推荐走 HTTPS 网关，opencode 本身只监听 127.0.0.1。</p>
    <div class="radio-row" id="modeRow">
      <label class="on"><b>网关模式</b><small>HTTPS + 账号登录（推荐）</small></label>
      <label><b>直连模式</b><small>SSH 隧道 / 内网</small></label>
    </div>
    <label class="field"><span>服务器地址</span><input value="https://oc.example.com" /></label>
    <div class="test-ok">✓ 连接成功 · 延迟 38ms · opencode v2.4.3 · 网关 v0.1.0</div>
    <div style="display:flex;gap:8px"><button class="btn ghost" style="flex:1" onclick="toast('正在测试连接… GET /auth/health')">测试连接</button><button class="btn" style="flex:1" onclick="go('login')">下一步</button></div>
  </div></div>`);
}
function vLogin() {
  return wrap("OpenCode Remote — 登录", `
  <div class="auth-wrap"><div class="auth-card">
    <div class="app-icon">◆</div>
    <h2>登录</h2>
    <p class="desc">oc.example.com <a href="#" onclick="go('setup');return false" style="color:var(--accent2)">更换</a></p>
    <div class="err-box" id="loginErr">用户名或密码错误（剩余 4 次尝试）</div>
    <label class="field"><span>用户名</span><input id="u" value="hang" /></label>
    <label class="field"><span>密码</span><input id="p" type="password" placeholder="输入密码（演示：任意非空；输入 wrong 模拟失败）" /></label>
    <label style="display:flex;gap:8px;align-items:center;margin-bottom:16px;color:var(--sub);font-size:12px"><input type="checkbox" checked /> 此设备启用 Face ID / Touch ID 快速解锁</label>
    <button class="btn block" id="loginBtn">登录</button>
    <p class="muted" style="font-size:11px;text-align:center;margin-top:14px">连续失败 5 次将锁定 15 分钟 · 令牌安全保存在钥匙串</p>
  </div></div>`);
}
function vTotp() {
  return wrap("OpenCode Remote — 二次验证", `
  <div class="auth-wrap"><div class="auth-card">
    <div class="app-icon">🔐</div>
    <h2>两步验证</h2>
    <p class="desc">请输入身份验证器 App 中的 6 位验证码。</p>
    <div class="otp">${"<input maxlength=1 />".repeat(6)}</div>
    <button class="btn block" onclick="go('main')">验证</button>
    <p class="muted" style="font-size:11px;text-align:center;margin-top:14px">输满 6 位自动提交 · <a href="#" style="color:var(--accent2)" onclick="go('login');return false">返回</a></p>
  </div></div>`);
}
function vUnlock() {
  return wrap("OpenCode Remote — 已锁定", `
  <div class="auth-wrap"><div class="auth-card" style="text-align:center">
    <div class="faceid">${state.device === "mac" ? "☝︎" : "☺︎"}</div>
    <h2>OpenCode Remote 已锁定</h2>
    <p class="desc">${state.device === "mac" ? "使用 Touch ID 解锁" : "使用 Face ID 解锁"} · 已在后台超过 5 分钟</p>
    <button class="btn block" onclick="go('main')">解锁</button>
    <button class="btn ghost block" style="margin-top:8px" onclick="go('login')">使用密码</button>
  </div></div>`);
}

/* ---------- 对话内容 ---------- */
function msgsHTML() {
  return `
  <div class="msg user"><div class="bubble">把网关的登录令牌改成 access(15min) + refresh(30d) 轮换，旧 refresh 被重用时吊销整条令牌链。顺便补测试。</div></div>
  <div class="msg ai">
    <div class="who"><span class="av">◆</span> build · claude-sonnet · 14:02</div>
    <div class="think" onclick="this.nextElementSibling.style.display=this.nextElementSibling.style.display==='block'?'none':'block'">思考了 6 秒</div>
    <div style="display:none;font-size:12px;color:var(--sub);border-left:2px solid var(--line);padding-left:10px;margin-bottom:8px">需要先读 auth.ts 了解现有 session 签发方式，再新建 refresh.ts 存储令牌族…</div>
    <div class="text"><p>我先看一下现有的认证实现。</p></div>
    ${tool("read", "packages/server/src/auth.ts", "0.1s", "ok", `<pre>export const SESSION_TTL_SECONDS = 30 * 24 * 60 * 60\n\nexport function issueSession(config: Info, now = Date.now()) {\n  ...\n}</pre>`)}
    ${tool("grep", "\"issueSession\" packages/", "0.3s", "ok", `<pre>packages/server/src/auth.ts:58\npackages/server/src/pairing.ts:21\npackages/server/test/auth.test.ts:12</pre>`)}
    <div class="text"><p>现有令牌有效期固定 30 天。我将拆分为 <code>access</code> 与 <code>refresh</code>，并新增令牌族（family）用于重用检测。</p></div>
    ${tool("edit", "packages/server/src/auth.ts", "0.2s", "ok", diffHTML, true)}
    ${tool("write", "packages/server/src/refresh.ts", "0.1s", "ok", `<pre>export function rotate(token: string) {\n  const rec = store.get(hash(token))\n  if (rec?.used) { revokeFamily(rec.family); throw new ReuseDetected() }\n  ...\n}</pre>`)}
    ${tool("bash", "bun test packages/server/test/auth.test.ts", "运行中", "run", `<pre>bun test v1.2.x\n\n✓ issues access + refresh\n✓ rotates refresh token\n… running</pre>`)}
  </div>`;
}
function tool(name, arg, dur, st, body, open) {
  const icon = { ok: '<span class="dot ok"></span>', run: '<span class="dot run"></span>', err: '<span class="dot err"></span>' }[st];
  return `<div class="tool ${open ? "open" : ""}"><div class="tool-h" onclick="this.parentNode.classList.toggle('open')">${icon}<span class="tn">${name}</span><span class="ta">${arg}</span><span class="dur">${dur}</span><span class="muted">⌄</span></div><div class="tool-b">${body}</div></div>`;
}
function composer() {
  return `
  <div class="popover" id="pop"></div>
  <div class="composer">
    <div class="comp-bar">
      <span class="chip" onclick="toast('切换 agent：build / plan / general')">🤖 <b>build</b> ⌄</span>
      <span class="chip" onclick="toast('切换模型：GET /api/model')">✦ <b>claude-sonnet</b> ⌄</span>
      <span class="chip" onclick="toast('@ 引用文件')">@ 文件</span>
      <span class="chip" onclick="toast('附件（P2）')">📎</span>
    </div>
    <div class="comp-box"><textarea id="ta" placeholder="给 opencode 发消息，/ 命令，@ 引用文件…"></textarea><button class="send ${state.running ? "stop" : ""}" id="sendBtn">${state.running ? "■" : "↑"}</button></div>
    <div class="comp-hint"><span><span class="kbd">⌘↩</span> 发送 · <span class="kbd">⌘.</span> 中断 · <span class="kbd">⌘K</span> 命令面板</span><span>/data/opencode-workspace/opencode · main</span></div>
  </div>`;
}
const todo = `<div class="todo-bar" onclick="this.classList.toggle('open')"><b>Todo 3/5</b> <span class="muted">· 正在运行测试</span><div class="prog"><i></i></div>
  <div class="todo-items"><div class="done">✓ 阅读现有 auth 实现</div><div class="done">✓ 拆分 access / refresh</div><div class="done">✓ 新增 refresh.ts 令牌族</div><div>◐ 运行并修复测试</div><div>○ 更新文档</div></div></div>`;
const banner = `<div class="banner" id="banner">⟳ 连接已断开，正在重连（第 2 次，4s）… 恢复后将自动补齐事件</div>`;

/* ---------- 主界面（mac） ---------- */
function sessList() {
  return sessions.map((s) => `<div class="ses ${s.id === state.activeSes ? "on" : ""}" data-ses="${s.id}"><div class="row1"><span class="dot ${s.st}"></span><b>${s.title}</b><time>${s.time}</time></div><div class="row2">${s.sum}</div></div>`).join("");
}
function sidebar() {
  return `<div class="sidebar">
    <div class="ws-switch" onclick="toast('切换工作区：GET /api/fs/list /data/opencode-workspace')"><div class="ic">O</div><div style="flex:1"><b>opencode</b><small>⎇ main · your-server</small></div>⌄</div>
    <div class="side-search" onclick="openPalette()"><span>🔍 搜索会话…</span><span class="kbd">⌘K</span></div>
    <div class="side-sec"><span>会话</span><button title="新建会话 ⌘N" onclick="toast('新建会话 POST /api/session')">＋</button></div>
    <div class="ses-list">${sessList()}</div>
    <div class="side-foot"><div class="avatar">H</div><div style="flex:1">hang<div class="muted" style="font-size:11px"><span class="dot ok"></span> 已连接 · 38ms</div></div><button onclick="go('settings')">⚙︎</button></div>
  </div>`;
}
function inspector() {
  const t = state.insTab;
  let body = "";
  if (t === "files") body = `<div class="tree">${tree}</div>`;
  if (t === "git") body = changes.map((c) => `<div class="chg"><span class="s ${c[0]}">${c[0]}</span><span class="f">${c[1].split("/").pop()}</span><span class="muted">${c[2]}</span></div>`).join("") + `<div style="margin-top:12px">${diffHTML}</div><button class="btn ghost block" style="margin-top:12px" onclick="toast('已发送：请提交当前改动')">让 agent 提交改动</button>`;
  if (t === "info") body = [["服务端", "opencode v2.4.3"], ["工作区", "/data/opencode-workspace/opencode"], ["Agent", "build"], ["模型", "claude-sonnet"], ["Tokens", "48.2k in / 6.1k out"], ["费用", "$0.21"], ["MCP", "2 已连接"]].map((k) => `<div class="kv"><span class="muted">${k[0]}</span><span>${k[1]}</span></div>`).join("");
  return `<div class="inspector"><div class="tabs">${[["files", "文件 ⌘1"], ["git", "改动 ⌘2"], ["info", "信息 ⌘3"]].map((x) => `<button data-ins="${x[0]}" class="${t === x[0] ? "on" : ""}">${x[1]}</button>`).join("")}</div><div class="ins-body">${body}</div></div>`;
}
function vMainMac(withPerm) {
  const s = sessions.find((x) => x.id === state.activeSes);
  return macChrome("OpenCode Remote", `<div class="app">${sidebar()}
    <div class="chat">
      <div class="chat-head"><h3>${s.title}</h3><span class="pill ${stLabel[s.st][1]}"><span class="dot ${s.st}"></span>${stLabel[s.st][0]}</span><button class="btn ghost" style="padding:5px 10px" onclick="toggleBanner()">模拟断线</button><button class="btn ghost" style="padding:5px 10px" onclick="go('perm')">模拟审批</button></div>
      ${banner}${todo}
      <div class="msgs" id="msgs">${msgsHTML()}</div>
      ${composer()}
    </div>${inspector()}</div>${withPerm ? permSheet() : ""}`);
}

/* ---------- 权限审批 ---------- */
function permSheet() {
  return `<div class="overlay" id="permOv"><div class="sheet">
    <h3>⚠️ 需要你的批准 <span class="pill danger">高危</span></h3>
    <p class="muted">会话「修复 SSE 在 Caddy 下被缓冲」中，build agent 请求执行 shell 命令：</p>
    <div class="cmd danger">$ rm -rf /var/lib/caddy/.cache && systemctl reload caddy</div>
    <p class="muted" style="font-size:12px;margin-bottom:14px">工作目录 /data/opencode-workspace/opencode · 命中高危规则 <code>rm -rf</code>，需要长按确认</p>
    <div class="acts">
      <button class="btn danger" onclick="closePerm('已拒绝，agent 将收到拒绝结果')">拒绝 ⌘⇧D</button>
      <button class="btn ghost" onclick="toast('高危命令不允许“总是允许”')">总是允许</button>
      <button class="btn ok hold" id="holdBtn"><i></i>长按 1 秒允许一次</button>
    </div>
  </div></div>`;
}

/* ---------- 文件 / Git / 终端 / 设置 ---------- */
const codeLines = [
  '<span class="kw">export</span> <span class="kw">const</span> ACCESS_TTL_SECONDS = <span class="num">15</span> * <span class="num">60</span>',
  '<span class="kw">export</span> <span class="kw">const</span> REFRESH_TTL_SECONDS = <span class="num">30</span> * <span class="num">24</span> * <span class="num">60</span> * <span class="num">60</span>',
  "",
  '<span class="cm">// 会话签名密钥由服务器密码派生，修改密码即吊销所有会话</span>',
  '<span class="kw">export function</span> <span class="fn">issueSession</span>(config: Info, now = Date.<span class="fn">now</span>()) {',
  '  <span class="kw">if</span> (Option.<span class="fn">isNone</span>(config.password)) <span class="kw">return</span>',
  '  <span class="kw">const</span> expires = <span class="fn">String</span>(Math.<span class="fn">floor</span>(now / <span class="num">1000</span>) + ACCESS_TTL_SECONDS)',
  '  <span class="kw">const</span> refresh = <span class="fn">issueRefresh</span>(config, now)',
  '  <span class="kw">return</span> { access: <span class="fn">sign</span>(expires, config), refresh }',
  "}",
  "",
  '<span class="kw">export function</span> <span class="fn">authorized</span>(credentials: DecodedCredentials, config: Info) {',
  '  <span class="kw">if</span> (Option.<span class="fn">isNone</span>(config.password)) <span class="kw">return false</span>',
  '  <span class="kw">return</span> <span class="fn">verify</span>(credentials, config)',
  "}",
];
const codeHTML = `<div class="code">${codeLines.map((l, i) => `<div class="ln"><span class="n">${i + 1}</span><span>${l}</span></div>`).join("")}</div>`;
function pageMac(title, inner, extra = "") {
  return macChrome("OpenCode Remote", `<div class="app">${sidebar()}<div class="page"><div class="page-head"><h3>${title}</h3>${extra}</div>${inner}</div></div>`);
}
const vFilesMac = () => pageMac("文件 · /data/opencode-workspace/opencode", `<div class="split"><div class="l"><div class="side-search" style="margin:0 0 8px">🔍 查找文件…</div><div class="tree">${tree}</div></div><div class="r"><div class="diff"><div class="fh"><span>packages/server/src/auth.ts · TypeScript · 4.2 KB · 只读</span><span>⌘L 跳转行</span></div></div>${codeHTML}</div></div>`, '<span class="pill">只读</span>');
const vGitMac = () => pageMac("Git 改动 · ⎇ main", `<div class="split"><div class="l">${changes.map((c) => `<div class="chg"><span class="s ${c[0]}">${c[0]}</span><span class="f">${c[1].split("/").pop()}</span><span class="muted">${c[2]}</span></div>`).join("")}</div><div class="r">${diffHTML}${diffHTML.replace("auth.ts", "refresh.ts")}</div></div>`, '<span class="pill warn">4 个文件改动</span><button class="btn" style="padding:5px 12px" onclick="toast(\'已发送：请提交当前改动\')">让 agent 提交</button>');
const termBody = `<div class="term" id="term"><span class="p">opencode@your-server</span>:<span class="y">/data/opencode-workspace/opencode</span>$ git status -s<br> M packages/server/src/auth.ts<br>A  packages/server/src/refresh.ts<br><span class="p">opencode@your-server</span>:<span class="y">/data/opencode-workspace/opencode</span>$ bun test packages/server<br><span class="g">✓</span> issues access + refresh <span class="muted">[2.1ms]</span><br><span class="g">✓</span> rotates refresh token <span class="muted">[1.4ms]</span><br><span class="g">✓</span> revokes family on reuse <span class="muted">[0.9ms]</span><br><br> <span class="g">3 pass</span>  0 fail<br></div><div class="term-in"><input id="termIn" placeholder="输入命令，回车执行（POST /api/shell）" /><button class="btn danger" style="padding:6px 12px">中断</button></div>`;
const vTermMac = () => pageMac("终端", termBody, '<span class="pill">单条命令模式 · PTY 为 P2</span>');
function settingsBody() {
  const it = (l, s, r) => `<div class="item"><div class="lbl">${l}${s ? `<small>${s}</small>` : ""}</div>${r}</div>`;
  const tg = (on) => `<div class="toggle ${on ? "on" : ""}" onclick="this.classList.toggle('on')"></div>`;
  return `<div class="set-wrap">
    <h4>服务器</h4><div class="group">${it("服务器地址", "网关模式", '<span class="muted">https://oc.example.com</span>')}${it("连接状态", "opencode v2.4.3 · 运行 3 天 4 小时", '<span class="pill ok">● 38ms</span>')}${it("工作区根目录", "", '<span class="muted mono">/data/opencode-workspace</span>')}</div>
    <h4>默认</h4><div class="group">${it("默认 Agent", "", '<span class="chip">build ⌄</span>')}${it("默认模型", "", '<span class="chip">claude-sonnet ⌄</span>')}</div>
    <h4>安全</h4><div class="group">${it("Face ID / Touch ID 解锁", "", tg(1))}${it("自动锁定", "后台超过该时长需要解锁", '<span class="chip">5 分钟 ⌄</span>')}${it("两步验证（TOTP）", "已启用", tg(1))}${it("高危命令长按确认", "rm -rf, git push --force, DROP …", tg(1))}</div>
    <h4>已登录设备</h4><div class="group">${it("💻 hang 的 MacBook Pro（本机）", "121.40.x.x · 当前活跃", "")}${it("📱 hang 的 iPhone", "最后活跃 2 小时前 · 上海", '<button class="btn ghost" style="padding:4px 10px;color:var(--danger)">注销</button>')}</div>
    <h4>外观</h4><div class="group">${it("主题", "", '<span class="chip">跟随系统 ⌄</span>')}${it("代码字体", "", '<span class="chip mono">SF Mono 13 ⌄</span>')}</div>
    <h4>其他</h4><div class="group">${it("清除本地缓存", "约 12.4 MB", '<button class="btn ghost" style="padding:4px 10px">清除</button>')}${it("导出日志", "", '<button class="btn ghost" style="padding:4px 10px">导出</button>')}</div>
    <button class="btn danger block" style="margin:20px 0" onclick="go('login')">退出登录</button>
  </div>`;
}
const vSettingsMac = () => pageMac("设置", settingsBody());

/* ---------- iOS ---------- */
function tabbar() {
  const t = [["sessions", "💬", "会话"], ["files", "📁", "文件"], ["git", "⎇", "改动"], ["settings", "⚙︎", "设置"]];
  return `<div class="ios-tabbar">${t.map((x) => `<button data-iostab="${x[0]}" class="${state.iosTab === x[0] ? "on" : ""}"><span>${x[1]}</span>${x[2]}</button>`).join("")}</div>`;
}
function vIos() {
  const sc = state.screen;
  if (sc === "perm") { state.iosChat = true; }
  if ((sc === "main" || sc === "perm") && state.iosChat) {
    const s = sessions.find((x) => x.id === state.activeSes);
    return iosChrome(`<div class="ios-screen"><div class="ios-nav"><span class="back" onclick="state.iosChat=false;render()">‹ 会话</span><h2 style="font-size:14px">${s.title.slice(0, 12)}…</h2><span class="act" onclick="go('perm')">⋯</span></div>${banner}${todo}<div class="msgs" id="msgs">${msgsHTML()}</div>${composer()}${sc === "perm" ? permSheet() : ""}</div>`);
  }
  let body = "";
  const tab = { main: state.iosTab, files: "files", git: "git", settings: "settings", term: "term" }[sc] || "sessions";
  if (tab === "sessions") body = `<div class="ios-nav"><h1>会话</h1><span class="act" onclick="toast('新建会话')">✎</span></div><div class="ios-body"><div class="side-search" style="margin:0 0 12px">🔍 搜索</div><div class="pill" style="margin-bottom:10px">⎇ opencode · main</div><div class="ios-list">${sessList()}</div></div>`;
  if (tab === "files") body = `<div class="ios-nav"><h1>文件</h1></div><div class="ios-body"><div class="ios-list" style="padding:8px"><div class="tree">${tree}</div></div></div>`;
  if (tab === "git") body = `<div class="ios-nav"><h1>改动</h1></div><div class="ios-body"><div class="ios-list" style="padding:6px">${changes.map((c) => `<div class="chg"><span class="s ${c[0]}">${c[0]}</span><span class="f">${c[1].split("/").pop()}</span><span class="muted">${c[2]}</span></div>`).join("")}</div><div class="ios-list">${diffHTML}</div></div>`;
  if (tab === "settings") body = `<div class="ios-nav"><h1>设置</h1></div><div class="ios-body" style="padding:0">${settingsBody().replace('class="set-wrap"', 'class="set-wrap" style="padding:0 16px"')}</div>`;
  if (tab === "term") body = `<div class="ios-nav"><h1>终端</h1></div><div style="flex:1;display:flex;flex-direction:column;min-height:0">${termBody}</div>`;
  if (sc === "main") state.iosTab = tab;
  return iosChrome(`<div class="ios-screen">${body}${tabbar()}</div>`);
}

/* ---------- 路由与渲染 ---------- */
const views = { setup: vSetup, login: vLogin, totp: vTotp, unlock: vUnlock };
function render() {
  document.documentElement.dataset.theme = state.theme;
  dev.className = "device " + state.device;
  const sc = state.screen;
  if (views[sc]) dev.innerHTML = views[sc]();
  else if (state.device === "ios") dev.innerHTML = vIos();
  else dev.innerHTML = { main: () => vMainMac(false), perm: () => vMainMac(true), files: vFilesMac, git: vGitMac, term: vTermMac, settings: vSettingsMac }[sc]();
  $$("#screenNav a").forEach((a) => a.classList.toggle("on", a.dataset.screen === sc));
  bind();
}
function go(sc) { state.screen = sc; render(); }
window.go = go;

function bind() {
  $$("[data-ses]", dev).forEach((el) => el.onclick = () => { state.activeSes = el.dataset.ses; if (state.device === "ios") state.iosChat = true; state.screen = "main"; render(); });
  $$("[data-ins]", dev).forEach((el) => el.onclick = () => { state.insTab = el.dataset.ins; render(); });
  $$("[data-iostab]", dev).forEach((el) => el.onclick = () => { state.iosTab = el.dataset.iostab; state.screen = "main"; state.iosChat = false; render(); });
  const mr = $("#modeRow", dev); if (mr) $$("label", mr).forEach((l) => l.onclick = () => { $$("label", mr).forEach((x) => x.classList.remove("on")); l.classList.add("on"); });
  const lb = $("#loginBtn", dev);
  if (lb) lb.onclick = () => {
    const p = $("#p", dev).value;
    if (!p || p === "wrong") { $("#loginErr", dev).style.display = "block"; return; }
    lb.textContent = "登录中…"; setTimeout(() => go("totp"), 600);
  };
  const otps = $$(".otp input", dev);
  otps.forEach((o, i) => o.oninput = () => { if (o.value && otps[i + 1]) otps[i + 1].focus(); if (otps.every((x) => x.value)) setTimeout(() => go("main"), 300); });
  if (otps[0]) otps[0].focus();
  const ta = $("#ta", dev);
  if (ta) {
    ta.oninput = () => {
      const pop = $("#pop", dev); const v = ta.value;
      if (v.startsWith("/")) { pop.innerHTML = [["/init", "生成 AGENTS.md"], ["/review", "审阅当前改动"], ["/compact", "压缩上下文"], ["/undo", "撤销上一步"], ["/share", "导出会话"]].map((c, i) => `<div class="${i ? "" : "on"}"><span class="mono">${c[0]}</span><small>${c[1]}</small></div>`).join(""); pop.classList.add("show"); }
      else if (/@\S*$/.test(v)) { pop.innerHTML = ["packages/server/src/auth.ts", "packages/server/src/routes.ts", "packages/server/src/event-feed.ts", "AGENTS.md"].map((f, i) => `<div class="${i ? "" : "on"}"><span class="mono">${f}</span></div>`).join(""); pop.classList.add("show"); }
      else pop.classList.remove("show");
      $$("#pop div", dev).forEach((d) => d.onclick = () => { ta.value = v.startsWith("/") ? d.querySelector("span").textContent + " " : v.replace(/@\S*$/, "@" + d.textContent + " "); pop.classList.remove("show"); ta.focus(); });
    };
    ta.onkeydown = (e) => { if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) { e.preventDefault(); send(); } };
  }
  const sb = $("#sendBtn", dev); if (sb) sb.onclick = () => state.running ? stop() : send();
  const msgs = $("#msgs", dev); if (msgs) msgs.scrollTop = msgs.scrollHeight;
  const hb = $("#holdBtn", dev);
  if (hb) {
    let t, start; const bar = hb.querySelector("i");
    const down = () => { start = Date.now(); t = setInterval(() => { const p = Math.min(1, (Date.now() - start) / 1000); bar.style.width = p * 100 + "%"; if (p >= 1) { clearInterval(t); closePerm("已允许一次，命令继续执行"); } }, 16); };
    const up = () => { clearInterval(t); bar.style.width = 0; };
    hb.onmousedown = down; hb.ontouchstart = down; hb.onmouseup = up; hb.onmouseleave = up; hb.ontouchend = up;
  }
  const ti = $("#termIn", dev);
  if (ti) ti.onkeydown = (e) => { if (e.key === "Enter" && ti.value) { const term = $("#term", dev); term.innerHTML += `<span class="p">opencode@your-server</span>:<span class="y">/data/opencode-workspace/opencode</span>$ ${ti.value}<br><span class="muted">（原型：模拟输出）</span><br>`; ti.value = ""; term.scrollTop = term.scrollHeight; } };
}

/* ---------- 交互模拟 ---------- */
function send() {
  const ta = $("#ta", dev); const v = ta.value.trim(); if (!v) return;
  const msgs = $("#msgs", dev);
  msgs.insertAdjacentHTML("beforeend", `<div class="msg user"><div class="bubble">${v.replace(/</g, "&lt;")}</div></div><div class="msg ai" id="live"><div class="who"><span class="av">◆</span> build · claude-sonnet · 现在</div><div class="text"><p id="liveText"></p></div></div>`);
  ta.value = ""; state.running = true;
  const sbtn = $("#sendBtn", dev); sbtn.classList.add("stop"); sbtn.textContent = "■";
  const reply = "收到。我会先在服务器上检索相关代码，然后给出修改方案并执行。所有写操作和 shell 命令都会实时展示在下方，危险命令会请求你的批准。";
  let i = 0; const p = $("#liveText", dev);
  state.timer = setInterval(() => {
    i += 2; p.innerHTML = reply.slice(0, i) + '<span class="cursor"></span>'; msgs.scrollTop = msgs.scrollHeight;
    if (i >= reply.length) {
      clearInterval(state.timer); p.innerHTML = reply;
      $("#live", dev).insertAdjacentHTML("beforeend", tool("glob", "packages/**/*.ts", "0.2s", "ok", "<pre>412 files</pre>") + tool("read", "packages/server/src/routes.ts", "0.1s", "ok", "<pre>…</pre>"));
      $("#live", dev).removeAttribute("id"); stop(true);
    }
  }, 30);
}
function stop(done) {
  clearInterval(state.timer); state.running = false;
  const sbtn = $("#sendBtn", dev); if (sbtn) { sbtn.classList.remove("stop"); sbtn.textContent = "↑"; }
  const live = $("#live", dev); if (live) { live.insertAdjacentHTML("beforeend", '<span class="pill danger">已中断</span>'); live.removeAttribute("id"); }
  if (!done) toast("已中断当前运行（⌘.）");
}
function closePerm(msg) { const o = $("#permOv", dev); if (o) o.remove(); state.screen = "main"; $$("#screenNav a").forEach((a) => a.classList.toggle("on", a.dataset.screen === "main")); toast(msg); }
function toggleBanner() { const b = $("#banner", dev); b.classList.add("show"); setTimeout(() => { b.classList.remove("show"); toast("✓ 已重连，补齐 3 条事件"); }, 2500); }
function toast(msg) { const t = document.createElement("div"); t.className = "toast"; t.textContent = msg; dev.appendChild(t); setTimeout(() => t.remove(), 2400); }
function openPalette() {
  if ($(".palette", dev)) return;
  const items = [["会话", sessions.slice(0, 4).map((s) => [s.title, ""])], ["操作", [["新建会话", "⌘N"], ["切换模型…", ""], ["切换工作区…", ""], ["打开设置", "⌘,"]]]];
  dev.insertAdjacentHTML("beforeend", `<div class="overlay" id="palOv" style="align-items:flex-start;background:rgba(0,0,0,.25)"></div><div class="palette"><input placeholder="搜索会话、命令、文件…" />${items.map((g) => `<div class="grp">${g[0]}</div>` + g[1].map((x, i) => `<div class="it">${x[0]}<span class="kbd" style="${x[1] ? "" : "display:none"}">${x[1]}</span></div>`).join("")).join("")}</div>`);
  $(".palette input", dev).focus();
  const close = () => { $(".palette", dev)?.remove(); $("#palOv", dev)?.remove(); };
  $("#palOv", dev).onclick = close; $$(".palette .it", dev).forEach((x) => x.onclick = () => { close(); toast(x.firstChild.textContent); });
}
Object.assign(window, { toast, toggleBanner, closePerm, openPalette, state, render });

/* ---------- 原型导航 ---------- */
$$("#screenNav a").forEach((a) => a.onclick = () => go(a.dataset.screen));
$$("#deviceSeg button").forEach((b) => b.onclick = () => { $$("#deviceSeg button").forEach((x) => x.classList.remove("on")); b.classList.add("on"); state.device = b.dataset.device; state.iosChat = false; render(); });
$$("#themeSeg button").forEach((b) => b.onclick = () => { $$("#themeSeg button").forEach((x) => x.classList.remove("on")); b.classList.add("on"); state.theme = b.dataset.theme; render(); });
document.addEventListener("keydown", (e) => {
  if (e.metaKey && e.key === "k") { e.preventDefault(); openPalette(); }
  if (e.key === "Escape") { $(".palette", dev)?.remove(); $("#palOv", dev)?.remove(); }
  if (e.metaKey && e.key === ".") { e.preventDefault(); if (state.running) stop(); }
  if (e.metaKey && ["1", "2", "3"].includes(e.key) && state.screen === "main") { e.preventDefault(); state.insTab = ["files", "git", "info"][+e.key - 1]; render(); }
});
render();
