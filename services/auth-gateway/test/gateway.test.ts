import { describe, it } from "node:test"
import assert from "node:assert/strict"
import { loadConfig } from "../src/config.ts"
import { GatewayDB } from "../src/db.ts"
import { hashPassword } from "../src/runtime.ts"
import { createGatewayApp } from "../src/app.ts"
import { generateTotpCode, generateTotpSecret } from "../src/crypto.ts"

const TEST_JWT_SECRET = "0123456789abcdef0123456789abcdef-super-secret"
const TEST_OC_PASSWORD = "opencode-upstream-secret-password"

async function setupHarness(opts?: { totp?: boolean }) {
  let currentNow = 1_766_480_000_000
  let currentIp = "203.0.113.10"

  const config = loadConfig({
    JWT_SECRET: TEST_JWT_SECRET,
    OC_PASSWORD: TEST_OC_PASSWORD,
    OC_UPSTREAM: "http://127.0.0.1:4096",
    WORKSPACE_ROOT: "/data/opencode-workspace",
    DB_PATH: ":memory:",
  })

  const db = new GatewayDB(":memory:")
  const pwHash = await hashPassword("correct-horse-battery")
  const user = db.createUser("hang", pwHash, currentNow)

  let totpSecret: string | null = null
  if (opts?.totp) {
    totpSecret = generateTotpSecret()
    db.setUserTotp(user.id, totpSecret, true, currentNow)
  }

  const upstreamRequests: Array<{ url: string; method: string; headers: Record<string, string>; body: string }> = []

  const fakeFetch: typeof fetch = async (input, init) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url
    const headersObj: Record<string, string> = {}
    new Headers(init?.headers).forEach((v, k) => {
      headersObj[k.toLowerCase()] = v
    })
    let bodyText = ""
    if (init?.body) {
      bodyText = await new Response(init.body as BodyInit).text()
    }
    upstreamRequests.push({ url, method: init?.method ?? "GET", headers: headersObj, body: bodyText })

    const parsed = new URL(url)
    const expectedAuth = `Basic ${Buffer.from(`opencode:${TEST_OC_PASSWORD}`).toString("base64")}`
    if (headersObj["authorization"] !== expectedAuth) {
      return Response.json(
        { _tag: "UnauthorizedError", message: "Authentication required" },
        { status: 401, headers: { "www-authenticate": 'Basic realm="Secure Area"' } },
      )
    }

    if (parsed.pathname === "/api/info") {
      return Response.json({ version: "2.4.3", hostname: "test-host" })
    }

    if (parsed.pathname === "/api/event") {
      const encoder = new TextEncoder()
      const stream = new ReadableStream({
        start(controller) {
          controller.enqueue(encoder.encode("event: server.connected\ndata: {\"ok\":true}\n\n"))
          controller.enqueue(encoder.encode("event: message.delta\ndata: {\"text\":\"hello\"}\n\n"))
          controller.close()
        },
      })
      return new Response(stream, {
        status: 200,
        headers: {
          "content-type": "text/event-stream; charset=utf-8",
          "set-cookie": "opencode_session_4096=should_be_stripped",
        },
      })
    }

    return Response.json({
      proxiedPath: parsed.pathname,
      query: Object.fromEntries(parsed.searchParams.entries()),
      dirHeader: headersObj["x-opencode-directory"] ?? null,
      receivedBody: bodyText || null,
    })
  }

  const app = await createGatewayApp({
    config,
    db,
    fetchImpl: fakeFetch,
    now: () => currentNow,
    getClientIp: () => currentIp,
  })

  return {
    app,
    db,
    user,
    totpSecret,
    upstreamRequests,
    advanceTimeMs: (ms: number) => {
      currentNow += ms
    },
    getNow: () => currentNow,
    setIp: (ip: string) => {
      currentIp = ip
    },
  }
}

describe("Auth Gateway (M0)", () => {
  it("reports gateway and upstream opencode health on GET /auth/health", async () => {
    const h = await setupHarness()
    const res = await h.app.request("http://localhost/auth/health")
    assert.equal(res.status, 200)
    const body = (await res.json()) as { ok: boolean; version: string; opencode: { up: boolean; version: string } }
    assert.equal(body.ok, true)
    assert.equal(body.opencode.up, true)
    assert.equal(body.opencode.version, "2.4.3")
    h.db.close()
  })

  it("rejects unauthenticated /api/* requests with 401 and no Basic challenge", async () => {
    const h = await setupHarness()
    const res = await h.app.request("http://localhost/api/session")
    assert.equal(res.status, 401)
    assert.equal(res.headers.get("www-authenticate"), null)
    assert.equal(h.upstreamRequests.length, 0)
    h.db.close()
  })

  it("authenticates valid credentials, rotates refresh tokens, and detects refresh token reuse", async () => {
    const h = await setupHarness()

    const loginRes = await h.app.request("http://localhost/auth/login", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        username: "hang",
        password: "correct-horse-battery",
        device: { id: "mac-1", name: "hang MacBook Pro", platform: "macOS" },
      }),
    })
    assert.equal(loginRes.status, 200)
    const tokens1 = (await loginRes.json()) as {
      accessToken: string
      refreshToken: string
      expiresIn: number
      deviceId: string
    }
    assert.equal(tokens1.expiresIn, 900)
    assert.ok(tokens1.accessToken)
    assert.ok(tokens1.refreshToken)

    // Rotate once -> succeeds
    h.advanceTimeMs(60_000)
    const refRes1 = await h.app.request("http://localhost/auth/refresh", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ refreshToken: tokens1.refreshToken }),
    })
    assert.equal(refRes1.status, 200)
    const tokens2 = (await refRes1.json()) as { accessToken: string; refreshToken: string }
    assert.notEqual(tokens2.refreshToken, tokens1.refreshToken)

    // Re-presenting old tokens1.refreshToken triggers reuse detection -> revokes entire family + device!
    const reuseRes = await h.app.request("http://localhost/auth/refresh", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ refreshToken: tokens1.refreshToken }),
    })
    assert.equal(reuseRes.status, 401)
    const reuseBody = (await reuseRes.json()) as { error: string }
    assert.equal(reuseBody.error, "refresh_reused")

    // Now even tokens2.refreshToken AND tokens2.accessToken are revoked!
    const refRes2 = await h.app.request("http://localhost/auth/refresh", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ refreshToken: tokens2.refreshToken }),
    })
    assert.equal(refRes2.status, 401)

    const apiRes = await h.app.request("http://localhost/api/session", {
      headers: { authorization: `Bearer ${tokens2.accessToken}` },
    })
    assert.equal(apiRes.status, 401)
    h.db.close()
  })

  it("locks IP with 429 for 15 minutes after 5 consecutive failed logins", async () => {
    const h = await setupHarness()

    for (let i = 1; i <= 4; i++) {
      const r = await h.app.request("http://localhost/auth/login", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ username: i % 2 === 0 ? "hang" : "nonexistent", password: "wrong" }),
      })
      assert.equal(r.status, 401)
      const b = (await r.json()) as { message: string; remainingAttempts: number }
      assert.equal(b.message, "用户名或密码错误")
      assert.equal(b.remainingAttempts, 5 - i)
    }

    // 5th failure triggers 429 lockout
    const r5 = await h.app.request("http://localhost/auth/login", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ username: "hang", password: "wrong" }),
    })
    assert.equal(r5.status, 429)
    assert.equal(r5.headers.get("retry-after"), "900")

    // Even correct password from same IP is blocked during lockout
    const blocked = await h.app.request("http://localhost/auth/login", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ username: "hang", password: "correct-horse-battery" }),
    })
    assert.equal(blocked.status, 429)

    // After 15 minutes + 1s, login works again
    h.advanceTimeMs(901_000)
    const recovered = await h.app.request("http://localhost/auth/login", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ username: "hang", password: "correct-horse-battery" }),
    })
    assert.equal(recovered.status, 200)
    h.db.close()
  })

  it("supports TOTP two-factor login when enabled", async () => {
    const h = await setupHarness({ totp: true })

    const step1 = await h.app.request("http://localhost/auth/login", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ username: "hang", password: "correct-horse-battery" }),
    })
    assert.equal(step1.status, 200)
    const s1Body = (await step1.json()) as { totpRequired: boolean; ticket: string }
    assert.equal(s1Body.totpRequired, true)
    assert.ok(s1Body.ticket)

    const validCode = generateTotpCode(h.totpSecret!, h.getNow())
    const step2 = await h.app.request("http://localhost/auth/totp", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ ticket: s1Body.ticket, code: validCode }),
    })
    assert.equal(step2.status, 200)
    const s2Body = (await step2.json()) as { accessToken: string }
    assert.ok(s2Body.accessToken)

    // Single-use ticket cannot be replayed
    const replay = await h.app.request("http://localhost/auth/totp", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ ticket: s1Body.ticket, code: validCode }),
    })
    assert.equal(replay.status, 401)
    h.db.close()
  })

  it("enforces workspace confinement, injects Basic Auth, streams SSE, and supports device revocation", async () => {
    const h = await setupHarness()
    const login = await h.app.request("http://localhost/auth/login", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        username: "hang",
        password: "correct-horse-battery",
        device: { id: "iphone-1", name: "hang iPhone", platform: "iOS" },
      }),
    })
    const { accessToken, deviceId } = (await login.json()) as { accessToken: string; deviceId: string }

    // Default directory header injected when omitted
    const okProxy = await h.app.request("http://localhost/api/session", {
      headers: { authorization: `Bearer ${accessToken}` },
    })
    assert.equal(okProxy.status, 200)
    const proxied = (await okProxy.json()) as { dirHeader: string }
    assert.equal(decodeURIComponent(proxied.dirHeader), "/data/opencode-workspace")

    // Subdirectory inside workspace root is allowed
    const subRes = await h.app.request("http://localhost/api/vcs/branch", {
      headers: {
        authorization: `Bearer ${accessToken}`,
        "x-opencode-directory": "/data/opencode-workspace/opencode",
      },
    })
    assert.equal(subRes.status, 200)

    // Directory traversal outside workspace root is rejected with 403
    const escapeHeader = await h.app.request("http://localhost/api/fs/list", {
      headers: {
        authorization: `Bearer ${accessToken}`,
        "x-opencode-directory": "/etc",
      },
    })
    assert.equal(escapeHeader.status, 403)

    const escapeQuery = await h.app.request(
      "http://localhost/api/fs/list?location%5Bdirectory%5D=/data/opencode-workspace/../..",
      { headers: { authorization: `Bearer ${accessToken}` } },
    )
    assert.equal(escapeQuery.status, 403)

    // SSE event stream is forwarded unbuffered without upstream cookies
    const sseRes = await h.app.request("http://localhost/api/event", {
      headers: { authorization: `Bearer ${accessToken}`, accept: "text/event-stream" },
    })
    assert.equal(sseRes.status, 200)
    assert.equal(sseRes.headers.get("x-accel-buffering"), "no")
    assert.equal(sseRes.headers.get("set-cookie"), null)
    const sseText = await sseRes.text()
    assert.match(sseText, /event: server\.connected/)
    assert.match(sseText, /event: message\.delta/)

    // Device list & remote device revocation immediately invalidates access token
    const devRes = await h.app.request("http://localhost/auth/devices", {
      headers: { authorization: `Bearer ${accessToken}` },
    })
    const { devices } = (await devRes.json()) as { devices: Array<{ id: string; current: boolean }> }
    assert.equal(devices.length, 1)
    assert.equal(devices[0].id, deviceId)
    assert.equal(devices[0].current, true)

    const delRes = await h.app.request(`http://localhost/auth/devices/${deviceId}`, {
      method: "DELETE",
      headers: { authorization: `Bearer ${accessToken}` },
    })
    assert.equal(delRes.status, 200)

    const afterRevoke = await h.app.request("http://localhost/api/session", {
      headers: { authorization: `Bearer ${accessToken}` },
    })
    assert.equal(afterRevoke.status, 401)
    h.db.close()
  })

  it("changes password with old password verification and logs out all other devices (AUTH-09)", async () => {
    const h = await setupHarness()

    const macLogin = await h.app.request("http://localhost/auth/login", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        username: "hang",
        password: "correct-horse-battery",
        device: { id: "mac-pro", name: "MacBook Pro", platform: "macOS" },
      }),
    })
    const macTokens = (await macLogin.json()) as { accessToken: string }

    const iosLogin = await h.app.request("http://localhost/auth/login", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        username: "hang",
        password: "correct-horse-battery",
        device: { id: "iphone-15", name: "iPhone", platform: "iOS" },
      }),
    })
    const iosTokens = (await iosLogin.json()) as { accessToken: string }

    // Wrong current password -> 401
    const wrongOld = await h.app.request("http://localhost/auth/password", {
      method: "POST",
      headers: {
        authorization: `Bearer ${macTokens.accessToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        currentPassword: "wrong-old-password",
        newPassword: "brand-new-secure-password",
      }),
    })
    assert.equal(wrongOld.status, 401)

    // Valid password change on Mac -> keeps Mac online with new token, revokes iPhone immediately!
    const changed = await h.app.request("http://localhost/auth/password", {
      method: "POST",
      headers: {
        authorization: `Bearer ${macTokens.accessToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({
        currentPassword: "correct-horse-battery",
        newPassword: "brand-new-secure-password",
      }),
    })
    assert.equal(changed.status, 200)
    const newMacTokens = (await changed.json()) as { ok: boolean; accessToken: string }
    assert.equal(newMacTokens.ok, true)

    // iPhone is immediately logged out
    const iosApi = await h.app.request("http://localhost/api/session", {
      headers: { authorization: `Bearer ${iosTokens.accessToken}` },
    })
    assert.equal(iosApi.status, 401)

    // Mac remains authenticated
    const macApi = await h.app.request("http://localhost/api/session", {
      headers: { authorization: `Bearer ${newMacTokens.accessToken}` },
    })
    assert.equal(macApi.status, 200)

    // fs path traversal via query param `path=../../etc` is also blocked with 403
    const fsPathEscape = await h.app.request("http://localhost/api/fs/list?path=../../etc", {
      headers: { authorization: `Bearer ${newMacTokens.accessToken}` },
    })
    assert.equal(fsPathEscape.status, 403)
    h.db.close()
  })
})
