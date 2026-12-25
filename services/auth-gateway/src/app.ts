import { Hono, type Context } from "hono"
import type { GatewayConfig } from "./config.ts"
import type { GatewayDB } from "./db.ts"
import { hashPassword, verifyPassword } from "./runtime.ts"
import { signAccessToken, verifyAccessToken, verifyTotpCode, type AccessTokenClaims } from "./crypto.ts"
import { proxyToOpenCode } from "./proxy.ts"

export interface AppDependencies {
  readonly config: GatewayConfig
  readonly db: GatewayDB
  readonly fetchImpl?: typeof fetch
  readonly now?: () => number
  readonly getClientIp?: (c: Context) => string
}

type Variables = {
  claims: AccessTokenClaims
  clientIp: string
}

export async function createGatewayApp(deps: AppDependencies): Promise<Hono<{ Variables: Variables }>> {
  const { config, db } = deps
  const fetchImpl = deps.fetchImpl ?? fetch
  const nowFn = deps.now ?? Date.now
  // Precompute dummy hash once so unknown-username logins take the exact same time as real password verification
  const dummyPasswordHash = await hashPassword("dummy-anti-enumeration-password-placeholder")

  const app = new Hono<{ Variables: Variables }>()

  const resolveIp = (c: Context): string => {
    if (deps.getClientIp) return deps.getClientIp(c)
    if (config.trustProxy) {
      const xff = c.req.header("x-forwarded-for")
      if (xff) return xff.split(",")[0].trim()
      const xri = c.req.header("x-real-ip")
      if (xri) return xri.trim()
    }
    return "127.0.0.1"
  }

  app.use("*", async (c, next) => {
    c.set("clientIp", resolveIp(c))
    await next()
  })

  /* ---------- GET /auth/health ---------- */
  app.get("/auth/health", async (c) => {
    const basic = Buffer.from(`${config.ocUsername}:${config.ocPassword}`, "utf8").toString("base64")
    let ocUp = false
    let ocVersion: string | null = null
    try {
      const ctrl = new AbortController()
      const timer = setTimeout(() => ctrl.abort(), 3000)
      const res = await fetchImpl(`${config.ocUpstream}/api/info`, {
        headers: { authorization: `Basic ${basic}` },
        signal: ctrl.signal,
      })
      clearTimeout(timer)
      if (res.ok) {
        const info = (await res.json()) as { version?: string }
        ocUp = true
        ocVersion = info.version ?? null
      }
    } catch {
      ocUp = false
    }

    return c.json({
      ok: true,
      version: config.version,
      opencode: {
        up: ocUp,
        version: ocVersion,
      },
    })
  })

  /* ---------- POST /auth/login ---------- */
  app.post("/auth/login", async (c) => {
    const ip = c.get("clientIp")
    const now = nowFn()

    const rl = db.checkRateLimit(ip, config.rateLimitMaxFailures, config.rateLimitWindowSeconds, now)
    if (!rl.allowed) {
      c.header("Retry-After", String(rl.retryAfterSeconds))
      return c.json(
        {
          error: "too_many_attempts",
          message: `登录失败次数过多，请 ${Math.ceil(rl.retryAfterSeconds / 60)} 分钟后再试`,
          retryAfterSeconds: rl.retryAfterSeconds,
        },
        429,
      )
    }

    let body: {
      username?: unknown
      password?: unknown
      device?: { id?: unknown; name?: unknown; platform?: unknown }
    }
    try {
      body = await c.req.json()
    } catch {
      return c.json({ error: "invalid_json", message: "请求格式错误" }, 400)
    }

    const username = typeof body.username === "string" ? body.username.trim() : ""
    const password = typeof body.password === "string" ? body.password : ""
    if (!username || !password) {
      return c.json({ error: "invalid_request", message: "用户名和密码不能为空" }, 400)
    }

    const deviceKey =
      typeof body.device?.id === "string" && body.device.id.trim() ? body.device.id.trim().slice(0, 128) : "default"
    const deviceName =
      typeof body.device?.name === "string" && body.device.name.trim()
        ? body.device.name.trim().slice(0, 128)
        : "Unknown Device"
    const devicePlatform =
      typeof body.device?.platform === "string" && body.device.platform.trim()
        ? body.device.platform.trim().slice(0, 64)
        : "unknown"

    const user = db.getUserByUsername(username)
    const passwordValid = await verifyPassword(password, user ? user.password_hash : dummyPasswordHash)

    if (!user || !passwordValid) {
      db.recordLoginAttempt(ip, false, now)
      db.audit({ event: "login_failed", username, ip, now })
      const after = db.checkRateLimit(ip, config.rateLimitMaxFailures, config.rateLimitWindowSeconds, now)
      if (!after.allowed) {
        c.header("Retry-After", String(after.retryAfterSeconds))
        return c.json(
          {
            error: "too_many_attempts",
            message: `登录失败次数过多，请 ${Math.ceil(after.retryAfterSeconds / 60)} 分钟后再试`,
            retryAfterSeconds: after.retryAfterSeconds,
          },
          429,
        )
      }
      return c.json(
        {
          error: "invalid_credentials",
          message: "用户名或密码错误",
          remainingAttempts: Math.max(0, config.rateLimitMaxFailures - after.consecutiveFailures),
        },
        401,
      )
    }

    // If TOTP 2FA is enabled on this account, return a short-lived single-use ticket
    if (user.totp_enabled === 1 && user.totp_secret) {
      const ticket = db.createTotpTicket({
        userId: user.id,
        deviceKey,
        deviceName,
        devicePlatform,
        ip,
        now,
      })
      db.audit({ event: "login_totp_challenged", username: user.username, userId: user.id, ip, now })
      return c.json({
        totpRequired: true,
        ticket,
      })
    }

    db.recordLoginAttempt(ip, true, now)
    const { deviceId, refreshToken } = db.issueSessionForUser({
      userId: user.id,
      deviceKey,
      deviceName,
      devicePlatform,
      ip,
      refreshTtlSeconds: config.refreshTtlSeconds,
      now,
    })
    const { token: accessToken } = signAccessToken(
      {
        userId: user.id,
        username: user.username,
        deviceId,
        ttlSeconds: config.accessTtlSeconds,
        nowMs: now,
      },
      config.jwtSecret,
    )
    db.audit({ event: "login_succeeded", username: user.username, userId: user.id, deviceId, ip, now })

    return c.json({
      accessToken,
      refreshToken,
      expiresIn: config.accessTtlSeconds,
      deviceId,
      user: { id: user.id, username: user.username },
    })
  })

  /* ---------- POST /auth/totp ---------- */
  app.post("/auth/totp", async (c) => {
    const ip = c.get("clientIp")
    const now = nowFn()

    const rl = db.checkRateLimit(ip, config.rateLimitMaxFailures, config.rateLimitWindowSeconds, now)
    if (!rl.allowed) {
      c.header("Retry-After", String(rl.retryAfterSeconds))
      return c.json(
        {
          error: "too_many_attempts",
          message: "尝试次数过多，请稍后再试",
          retryAfterSeconds: rl.retryAfterSeconds,
        },
        429,
      )
    }

    let body: { ticket?: unknown; code?: unknown }
    try {
      body = await c.req.json()
    } catch {
      return c.json({ error: "invalid_json", message: "请求格式错误" }, 400)
    }
    const ticket = typeof body.ticket === "string" ? body.ticket : ""
    const code = typeof body.code === "string" ? body.code : ""
    if (!ticket || !code) {
      return c.json({ error: "invalid_request", message: "验证码不能为空" }, 400)
    }

    const ticketData = db.consumeTotpTicket(ticket, now)
    if (!ticketData) {
      db.recordLoginAttempt(ip, false, now)
      return c.json({ error: "invalid_ticket", message: "验证会话已失效，请重新登录" }, 401)
    }

    const user = db.getUserById(ticketData.userId)
    if (!user || !user.totp_secret || !verifyTotpCode(user.totp_secret, code, now)) {
      db.recordLoginAttempt(ip, false, now)
      db.audit({ event: "totp_failed", userId: ticketData.userId, ip, now })
      return c.json({ error: "invalid_totp", message: "两步验证码错误" }, 401)
    }

    db.recordLoginAttempt(ip, true, now)
    const { deviceId, refreshToken } = db.issueSessionForUser({
      userId: user.id,
      deviceKey: ticketData.deviceKey,
      deviceName: ticketData.deviceName,
      devicePlatform: ticketData.devicePlatform,
      ip,
      refreshTtlSeconds: config.refreshTtlSeconds,
      now,
    })
    const { token: accessToken } = signAccessToken(
      {
        userId: user.id,
        username: user.username,
        deviceId,
        ttlSeconds: config.accessTtlSeconds,
        nowMs: now,
      },
      config.jwtSecret,
    )
    db.audit({ event: "login_totp_succeeded", username: user.username, userId: user.id, deviceId, ip, now })

    return c.json({
      accessToken,
      refreshToken,
      expiresIn: config.accessTtlSeconds,
      deviceId,
      user: { id: user.id, username: user.username },
    })
  })

  /* ---------- POST /auth/refresh ---------- */
  app.post("/auth/refresh", async (c) => {
    const ip = c.get("clientIp")
    const now = nowFn()
    let body: { refreshToken?: unknown }
    try {
      body = await c.req.json()
    } catch {
      return c.json({ error: "invalid_json", message: "请求格式错误" }, 400)
    }
    const refreshToken = typeof body.refreshToken === "string" ? body.refreshToken : ""
    if (!refreshToken) {
      return c.json({ error: "invalid_request", message: "refreshToken 不能为空" }, 400)
    }

    const rotated = db.rotateRefreshToken({
      refreshToken,
      ip,
      refreshTtlSeconds: config.refreshTtlSeconds,
      now,
    })
    if (!rotated.ok) {
      return c.json(
        {
          error: `refresh_${rotated.reason}`,
          message: "登录已过期，请重新登录",
        },
        401,
      )
    }

    const { token: accessToken } = signAccessToken(
      {
        userId: rotated.user.id,
        username: rotated.user.username,
        deviceId: rotated.deviceId,
        ttlSeconds: config.accessTtlSeconds,
        nowMs: now,
      },
      config.jwtSecret,
    )

    return c.json({
      accessToken,
      refreshToken: rotated.refreshToken,
      expiresIn: config.accessTtlSeconds,
      deviceId: rotated.deviceId,
    })
  })

  /* ---------- JWT Auth Middleware ---------- */
  const requireAuth = async (c: Context<{ Variables: Variables }>, next: () => Promise<void>) => {
    const now = nowFn()
    const authHeader = c.req.header("authorization") ?? ""
    const match = /^Bearer\s+(.+)$/i.exec(authHeader)
    if (!match) {
      return c.json({ error: "unauthorized", message: "需要登录" }, 401)
    }
    const claims = verifyAccessToken(match[1].trim(), config.jwtSecret, now)
    if (!claims) {
      return c.json({ error: "invalid_token", message: "访问令牌无效或已过期" }, 401)
    }
    if (!db.isDeviceActive(claims.did, claims.sub)) {
      return c.json({ error: "device_revoked", message: "当前设备已被注销，请重新登录" }, 401)
    }
    c.set("claims", claims)
    await next()
  }

  /* ---------- Authenticated /auth/* Routes ---------- */
  app.post("/auth/logout", requireAuth, async (c) => {
    const claims = c.get("claims")
    const ip = c.get("clientIp")
    const now = nowFn()
    db.revokeDevice(claims.sub, claims.did, now)
    db.audit({ event: "logout", username: claims.usr, userId: claims.sub, deviceId: claims.did, ip, now })
    return c.json({ ok: true })
  })

  /* ---------- POST /auth/password (AUTH-09) ---------- */
  app.post("/auth/password", requireAuth, async (c) => {
    const claims = c.get("claims")
    const ip = c.get("clientIp")
    const now = nowFn()

    let body: { currentPassword?: unknown; newPassword?: unknown }
    try {
      body = await c.req.json()
    } catch {
      return c.json({ error: "invalid_json", message: "请求格式错误" }, 400)
    }

    const currentPassword = typeof body.currentPassword === "string" ? body.currentPassword : ""
    const newPassword = typeof body.newPassword === "string" ? body.newPassword : ""
    if (!currentPassword || !newPassword) {
      return c.json({ error: "invalid_request", message: "旧密码与新密码均不能为空" }, 400)
    }
    if (newPassword.length < 8) {
      return c.json({ error: "weak_password", message: "新密码长度至少需要 8 位" }, 400)
    }

    const user = db.getUserById(claims.sub)
    if (!user) {
      return c.json({ error: "unauthorized", message: "账号不存在" }, 401)
    }

    const validOld = await verifyPassword(currentPassword, user.password_hash)
    if (!validOld) {
      db.audit({ event: "password_change_failed", username: user.username, userId: user.id, deviceId: claims.did, ip, now })
      return c.json({ error: "invalid_current_password", message: "当前旧密码不正确" }, 401)
    }

    const newHash = await hashPassword(newPassword)
    const { refreshToken } = db.changeUserPasswordKeepingDevice({
      userId: user.id,
      keepDeviceId: claims.did,
      passwordHash: newHash,
      ip,
      refreshTtlSeconds: config.refreshTtlSeconds,
      now,
    })
    const { token: accessToken } = signAccessToken(
      {
        userId: user.id,
        username: user.username,
        deviceId: claims.did,
        ttlSeconds: config.accessTtlSeconds,
        nowMs: now,
      },
      config.jwtSecret,
    )

    return c.json({
      ok: true,
      accessToken,
      refreshToken,
      expiresIn: config.accessTtlSeconds,
    })
  })

  app.get("/auth/devices", requireAuth, async (c) => {
    const claims = c.get("claims")
    const devices = db.listDevices(claims.sub).map((d) => ({
      ...d,
      current: d.id === claims.did,
    }))
    return c.json({ devices })
  })

  app.delete("/auth/devices/:id", requireAuth, async (c) => {
    const claims = c.get("claims")
    const ip = c.get("clientIp")
    const now = nowFn()
    const targetId = c.req.param("id")
    const revoked = db.revokeDevice(claims.sub, targetId, now)
    if (!revoked) {
      return c.json({ error: "not_found", message: "设备不存在或已注销" }, 404)
    }
    db.audit({
      event: "device_revoked",
      username: claims.usr,
      userId: claims.sub,
      deviceId: targetId,
      ip,
      now,
    })
    return c.json({ ok: true })
  })

  /* ---------- Transparent Authenticated Proxy: /api/* ---------- */
  const handleApiProxy = async (c: Context<{ Variables: Variables }>) => {
    const claims = c.get("claims")
    db.touchDevice(claims.did, c.get("clientIp"), nowFn())
    return proxyToOpenCode(c.req.raw, config, fetchImpl)
  }

  app.use("/api", requireAuth)
  app.use("/api/*", requireAuth)
  app.all("/api", handleApiProxy)
  app.all("/api/*", handleApiProxy)

  return app
}
