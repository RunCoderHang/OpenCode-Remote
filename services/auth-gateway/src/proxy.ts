import path from "node:path"
import type { GatewayConfig } from "./config.ts"

const HOP_BY_HOP_REQ_HEADERS = new Set([
  "authorization",
  "cookie",
  "host",
  "connection",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "te",
  "trailer",
  "transfer-encoding",
])

const STRIP_RES_HEADERS = new Set([
  "www-authenticate",
  "set-cookie",
  "connection",
  "keep-alive",
  "transfer-encoding",
])

export function resolveConfinementDirectory(rawDir: string, workspaceRoot: string): string | null {
  if (!rawDir || rawDir.includes("\0")) return null
  let decoded = rawDir
  try {
    decoded = decodeURIComponent(rawDir)
  } catch {
    // Keep raw value if not URI-encoded
  }
  if (decoded.includes("\0")) return null
  const root = path.posix.resolve(workspaceRoot)
  const resolved = path.posix.resolve(root, decoded)
  if (resolved === root || resolved.startsWith(root + "/")) {
    return resolved
  }
  return null
}

export async function proxyToOpenCode(
  req: Request,
  config: GatewayConfig,
  fetchImpl: typeof fetch = fetch,
): Promise<Response> {
  const incomingUrl = new URL(req.url)

  // Prevent query-based auth bypass or spoofing upstream
  incomingUrl.searchParams.delete("auth_token")

  // Validate workspace confinement on location[directory] and x-opencode-directory
  const queryDir = incomingUrl.searchParams.get("location[directory]")
  if (queryDir !== null) {
    const resolved = resolveConfinementDirectory(queryDir, config.workspaceRoot)
    if (!resolved) {
      return Response.json(
        {
          error: "workspace_forbidden",
          message: `Directory must be inside ${config.workspaceRoot}`,
        },
        { status: 403 },
      )
    }
    incomingUrl.searchParams.set("location[directory]", resolved)
  }

  const headerDir = req.headers.get("x-opencode-directory")
  let effectiveResolvedDir = config.workspaceRoot
  let effectiveHeaderDir: string | null = null
  if (headerDir !== null) {
    const resolved = resolveConfinementDirectory(headerDir, config.workspaceRoot)
    if (!resolved) {
      return Response.json(
        {
          error: "workspace_forbidden",
          message: `Directory must be inside ${config.workspaceRoot}`,
        },
        { status: 403 },
      )
    }
    effectiveResolvedDir = resolved
    effectiveHeaderDir = encodeURIComponent(resolved)
  } else if (queryDir !== null) {
    effectiveResolvedDir = queryDir
  } else {
    effectiveHeaderDir = encodeURIComponent(config.workspaceRoot)
  }

  // Secondary confinement check for `path` query param on `/api/fs/*` routes
  const fsPathParam = incomingUrl.searchParams.get("path")
  if (fsPathParam !== null && incomingUrl.pathname.includes("/fs/")) {
    if (fsPathParam.includes("\0")) {
      return Response.json({ error: "workspace_forbidden", message: "Invalid path" }, { status: 403 })
    }
    const candidate = path.posix.resolve(effectiveResolvedDir, fsPathParam)
    const root = path.posix.resolve(config.workspaceRoot)
    if (candidate !== root && !candidate.startsWith(root + "/")) {
      return Response.json(
        {
          error: "workspace_forbidden",
          message: `Target path must stay inside ${config.workspaceRoot}`,
        },
        { status: 403 },
      )
    }
  }

  const upstreamUrl = `${config.ocUpstream}${incomingUrl.pathname}${incomingUrl.search}`
  const headers = new Headers()
  req.headers.forEach((value, key) => {
    if (!HOP_BY_HOP_REQ_HEADERS.has(key.toLowerCase())) {
      headers.set(key, value)
    }
  })
  // Prevent compression so SSE / streaming chunks are never buffered by gzip/br
  if ((req.headers.get("accept") ?? "").includes("text/event-stream") || incomingUrl.pathname === "/api/event") {
    headers.set("accept-encoding", "identity")
  }
  if (effectiveHeaderDir !== null) {
    headers.set("x-opencode-directory", effectiveHeaderDir)
  }

  const basic = Buffer.from(`${config.ocUsername}:${config.ocPassword}`, "utf8").toString("base64")
  headers.set("authorization", `Basic ${basic}`)

  const hasBody = req.method !== "GET" && req.method !== "HEAD"
  let upstreamRes: Response
  try {
    upstreamRes = await fetchImpl(upstreamUrl, {
      method: req.method,
      headers,
      body: hasBody ? req.body : undefined,
      redirect: "manual",
      signal: req.signal,
      // @ts-expect-error Node fetch requires duplex: 'half' for ReadableStream request bodies
      duplex: hasBody ? "half" : undefined,
    })
  } catch (err) {
    if (req.signal.aborted) {
      return new Response(null, { status: 499 })
    }
    return Response.json(
      {
        error: "upstream_unavailable",
        message: "OpenCode server is unreachable",
        detail: err instanceof Error ? err.message : String(err),
      },
      { status: 502 },
    )
  }

  const outHeaders = new Headers()
  upstreamRes.headers.forEach((value, key) => {
    if (!STRIP_RES_HEADERS.has(key.toLowerCase())) {
      outHeaders.set(key, value)
    }
  })

  const contentType = upstreamRes.headers.get("content-type") ?? ""
  if (contentType.includes("text/event-stream")) {
    outHeaders.set("cache-control", "no-cache, no-transform")
    outHeaders.set("x-accel-buffering", "no")
    outHeaders.delete("content-length")
  }

  return new Response(upstreamRes.body, {
    status: upstreamRes.status,
    statusText: upstreamRes.statusText,
    headers: outHeaders,
  })
}
