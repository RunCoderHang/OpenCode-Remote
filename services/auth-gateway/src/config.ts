import path from "node:path"

export interface GatewayConfig {
  readonly host: string
  readonly port: number
  readonly dbPath: string
  readonly jwtSecret: string
  readonly ocUpstream: string
  readonly ocUsername: string
  readonly ocPassword: string
  readonly workspaceRoot: string
  readonly accessTtlSeconds: number
  readonly refreshTtlSeconds: number
  readonly rateLimitMaxFailures: number
  readonly rateLimitWindowSeconds: number
  readonly trustProxy: boolean
  readonly version: string
}

export function loadConfig(env: Record<string, string | undefined> = process.env): GatewayConfig {
  const jwtSecret = env.JWT_SECRET ?? ""
  if (Buffer.byteLength(jwtSecret, "utf8") < 32) {
    throw new Error("JWT_SECRET must be at least 32 bytes")
  }
  const ocPassword = env.OC_PASSWORD ?? ""
  if (!ocPassword) {
    throw new Error("OC_PASSWORD is required")
  }
  const workspaceRoot = path.posix.resolve(env.WORKSPACE_ROOT ?? "/data/opencode-workspace")
  if (workspaceRoot === "/") {
    throw new Error("WORKSPACE_ROOT cannot be '/'")
  }
  return {
    host: env.GW_HOST ?? "127.0.0.1",
    port: parsePositiveInt(env.GW_PORT, 8080, "GW_PORT"),
    dbPath: env.DB_PATH ?? "./data/gateway.db",
    jwtSecret,
    ocUpstream: (env.OC_UPSTREAM ?? "http://127.0.0.1:4096").replace(/\/+$/, ""),
    ocUsername: env.OC_USERNAME ?? "opencode",
    ocPassword,
    workspaceRoot,
    accessTtlSeconds: parsePositiveInt(env.ACCESS_TTL_SECONDS, 15 * 60, "ACCESS_TTL_SECONDS"),
    refreshTtlSeconds: parsePositiveInt(env.REFRESH_TTL_SECONDS, 30 * 24 * 60 * 60, "REFRESH_TTL_SECONDS"),
    rateLimitMaxFailures: parsePositiveInt(env.RATE_LIMIT_MAX_FAILURES, 5, "RATE_LIMIT_MAX_FAILURES"),
    rateLimitWindowSeconds: parsePositiveInt(env.RATE_LIMIT_WINDOW_SECONDS, 15 * 60, "RATE_LIMIT_WINDOW_SECONDS"),
    trustProxy: env.TRUST_PROXY === "true" || env.TRUST_PROXY === "1",
    version: "0.1.0",
  }
}

function parsePositiveInt(raw: string | undefined, fallback: number, name: string): number {
  if (raw === undefined || raw === "") return fallback
  const n = Number(raw)
  if (!Number.isInteger(n) || n <= 0) {
    throw new Error(`${name} must be a positive integer`)
  }
  return n
}
