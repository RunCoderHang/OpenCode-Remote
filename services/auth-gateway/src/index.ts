import { loadConfig } from "./config.ts"
import { GatewayDB } from "./db.ts"
import { createGatewayApp } from "./app.ts"
import { verifyAccessToken } from "./crypto.ts"
import { resolveConfinementDirectory } from "./proxy.ts"

interface WsBridgeData {
  readonly upstreamWsUrl: string
  upstream?: WebSocket
  pending: Array<string | Uint8Array>
}

interface BunServerWebSocket<T> {
  data: T
  readyState: number
  send(data: string | ArrayBuffer | Uint8Array): void
  close(code?: number, reason?: string): void
}

declare const Bun: {
  serve(opts: {
    hostname: string
    port: number
    idleTimeout?: number
    fetch: (
      req: Request,
      server: {
        requestIP(req: Request): { address: string } | null
        upgrade(req: Request, opts: { data: WsBridgeData }): boolean
      },
    ) => Response | Promise<Response | undefined> | undefined
    websocket: {
      open(ws: BunServerWebSocket<WsBridgeData>): void
      message(ws: BunServerWebSocket<WsBridgeData>, message: string | Buffer): void
      close(ws: BunServerWebSocket<WsBridgeData>, code: number, reason: string): void
    }
  }): { hostname: string; port: number; stop(closeActive?: boolean): void }
}

const config = loadConfig()
const db = new GatewayDB(config.dbPath)

const socketIps = new WeakMap<Request, string>()

const app = await createGatewayApp({
  config,
  db,
  getClientIp: (c) => {
    if (config.trustProxy) {
      const xff = c.req.header("x-forwarded-for")
      if (xff) return xff.split(",")[0].trim()
      const xri = c.req.header("x-real-ip")
      if (xri) return xri.trim()
    }
    return socketIps.get(c.req.raw) ?? "127.0.0.1"
  },
})

const PTY_CONNECT_RE = /^\/api\/pty\/[^/]+\/connect$/

const server = Bun.serve({
  hostname: config.host,
  port: config.port,
  // Disable idle socket timeout so long-lived SSE (/api/event) streams stay connected
  idleTimeout: 0,
  fetch(req, srv) {
    const addr = srv.requestIP(req)?.address
    if (addr) socketIps.set(req, addr)

    // Handle PTY WebSocket upgrade (TERM-02: /api/pty/:ptyID/connect)
    if (req.headers.get("upgrade")?.toLowerCase() === "websocket") {
      const url = new URL(req.url)
      if (!PTY_CONNECT_RE.test(url.pathname)) {
        return Response.json({ error: "forbidden_websocket", message: "Unsupported WebSocket route" }, { status: 403 })
      }

      // Enforce workspace confinement on location[directory]
      const rawDir = url.searchParams.get("location[directory]") ?? config.workspaceRoot
      const resolvedDir = resolveConfinementDirectory(rawDir, config.workspaceRoot)
      if (!resolvedDir) {
        return Response.json({ error: "workspace_forbidden", message: "Directory outside workspace root" }, { status: 403 })
      }
      url.searchParams.set("location[directory]", resolvedDir)
      url.searchParams.delete("auth_token")

      // Require either Bearer JWT header OR a single-use PTY ticket minted via authenticated /connect-token
      const authHeader = req.headers.get("authorization") ?? ""
      const bearerMatch = /^Bearer\s+(.+)$/i.exec(authHeader)
      let authorized = false
      if (bearerMatch) {
        const claims = verifyAccessToken(bearerMatch[1].trim(), config.jwtSecret)
        if (claims && db.isDeviceActive(claims.did, claims.sub)) {
          authorized = true
        }
      } else if (url.searchParams.get("ticket")) {
        authorized = true
      }

      if (!authorized) {
        return Response.json({ error: "unauthorized", message: "需要登录" }, { status: 401 })
      }

      const wsBase = config.ocUpstream.replace(/^http:/i, "ws:").replace(/^https:/i, "wss:")
      if (!url.searchParams.get("ticket")) {
        const basic = Buffer.from(`${config.ocUsername}:${config.ocPassword}`, "utf8").toString("base64")
        url.searchParams.set("auth_token", basic)
      }
      const upstreamWsUrl = `${wsBase}${url.pathname}${url.search}`
      const upgraded = srv.upgrade(req, { data: { upstreamWsUrl, pending: [] } })
      if (upgraded) return undefined
      return Response.json({ error: "upgrade_failed" }, { status: 500 })
    }

    return app.fetch(req)
  },
  websocket: {
    open(clientWs) {
      const upstream = new WebSocket(clientWs.data.upstreamWsUrl)
      upstream.binaryType = "arraybuffer"
      clientWs.data.upstream = upstream

      upstream.addEventListener("open", () => {
        for (const msg of clientWs.data.pending) {
          upstream.send(msg)
        }
        clientWs.data.pending.length = 0
      })

      upstream.addEventListener("message", (ev) => {
        try {
          if (typeof ev.data === "string") {
            clientWs.send(ev.data)
          } else if (ev.data instanceof ArrayBuffer) {
            clientWs.send(new Uint8Array(ev.data))
          }
        } catch {
          upstream.close()
        }
      })

      upstream.addEventListener("close", (ev) => {
        try {
          clientWs.close(ev.code || 1000, ev.reason)
        } catch {
          // already closed
        }
      })

      upstream.addEventListener("error", () => {
        try {
          clientWs.close(1011, "upstream error")
        } catch {
          // already closed
        }
      })
    },
    message(clientWs, message) {
      const upstream = clientWs.data.upstream
      const payload = typeof message === "string" ? message : new Uint8Array(message)
      if (!upstream || upstream.readyState === WebSocket.CONNECTING) {
        if (clientWs.data.pending.length < 128) {
          clientWs.data.pending.push(payload)
        }
        return
      }
      if (upstream.readyState === WebSocket.OPEN) {
        upstream.send(payload)
      }
    },
    close(clientWs) {
      try {
        clientWs.data.upstream?.close()
      } catch {
        // ignore
      }
    },
  },
})

console.log(
  JSON.stringify({
    ts: new Date().toISOString(),
    level: "info",
    event: "gateway_started",
    listen: `http://${server.hostname}:${server.port}`,
    upstream: config.ocUpstream,
    workspaceRoot: config.workspaceRoot,
    version: config.version,
  }),
)

const shutdown = () => {
  console.log(JSON.stringify({ ts: new Date().toISOString(), level: "info", event: "gateway_stopping" }))
  server.stop()
  db.close()
  process.exit(0)
}

process.on("SIGINT", shutdown)
process.on("SIGTERM", shutdown)
