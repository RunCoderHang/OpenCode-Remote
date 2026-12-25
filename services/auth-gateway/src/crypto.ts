import { createHash, createHmac, randomBytes, randomUUID, timingSafeEqual } from "node:crypto"

export interface AccessTokenClaims {
  readonly iss: "opencode-gateway"
  readonly sub: string
  readonly usr: string
  readonly did: string
  readonly jti: string
  readonly iat: number
  readonly exp: number
}

const JWT_HEADER = Buffer.from(JSON.stringify({ alg: "HS256", typ: "JWT" })).toString("base64url")

export function signAccessToken(
  input: { userId: string; username: string; deviceId: string; ttlSeconds: number; nowMs?: number },
  secret: string,
): { token: string; claims: AccessTokenClaims } {
  const iat = Math.floor((input.nowMs ?? Date.now()) / 1000)
  const claims: AccessTokenClaims = {
    iss: "opencode-gateway",
    sub: input.userId,
    usr: input.username,
    did: input.deviceId,
    jti: randomUUID(),
    iat,
    exp: iat + input.ttlSeconds,
  }
  const payload = Buffer.from(JSON.stringify(claims)).toString("base64url")
  const signingInput = `${JWT_HEADER}.${payload}`
  const sig = createHmac("sha256", secret).update(signingInput).digest("base64url")
  return { token: `${signingInput}.${sig}`, claims }
}

export function verifyAccessToken(
  token: string,
  secret: string,
  nowMs = Date.now(),
): AccessTokenClaims | null {
  const parts = token.split(".")
  if (parts.length !== 3) return null
  const [headerB64, payloadB64, sigB64] = parts
  const expectedSig = createHmac("sha256", secret).update(`${headerB64}.${payloadB64}`).digest()
  let actualSig: Buffer
  try {
    actualSig = Buffer.from(sigB64, "base64url")
  } catch {
    return null
  }
  if (actualSig.length !== expectedSig.length || !timingSafeEqual(actualSig, expectedSig)) {
    return null
  }
  try {
    const header = JSON.parse(Buffer.from(headerB64, "base64url").toString("utf8")) as {
      alg?: string
      typ?: string
    }
    if (header.alg !== "HS256" || header.typ !== "JWT") return null
    const claims = JSON.parse(Buffer.from(payloadB64, "base64url").toString("utf8")) as AccessTokenClaims
    const nowSec = Math.floor(nowMs / 1000)
    if (
      claims.iss !== "opencode-gateway" ||
      typeof claims.sub !== "string" ||
      typeof claims.usr !== "string" ||
      typeof claims.did !== "string" ||
      typeof claims.exp !== "number" ||
      claims.exp <= nowSec
    ) {
      return null
    }
    return claims
  } catch {
    return null
  }
}

export function randomOpaqueToken(bytes = 32): string {
  return randomBytes(bytes).toString("base64url")
}

export function sha256Hex(value: string): string {
  return createHash("sha256").update(value).digest("hex")
}

/* ---------- RFC 6238 TOTP (SHA-1, 6 digits, 30s period) ---------- */

const BASE32_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"

export function base32Encode(buf: Buffer): string {
  let bits = 0
  let value = 0
  let out = ""
  for (const byte of buf) {
    value = (value << 8) | byte
    bits += 8
    while (bits >= 5) {
      out += BASE32_ALPHABET[(value >>> (bits - 5)) & 31]
      bits -= 5
    }
  }
  if (bits > 0) {
    out += BASE32_ALPHABET[(value << (5 - bits)) & 31]
  }
  return out
}

export function base32Decode(input: string): Buffer {
  const cleaned = input.toUpperCase().replace(/=+$/g, "").replace(/[\s-]/g, "")
  let bits = 0
  let value = 0
  const bytes: number[] = []
  for (const ch of cleaned) {
    const idx = BASE32_ALPHABET.indexOf(ch)
    if (idx === -1) throw new Error("Invalid Base32 character")
    value = (value << 5) | idx
    bits += 5
    if (bits >= 8) {
      bytes.push((value >>> (bits - 8)) & 0xff)
      bits -= 8
    }
  }
  return Buffer.from(bytes)
}

export function generateTotpSecret(bytes = 20): string {
  return base32Encode(randomBytes(bytes))
}

export function buildTotpUri(username: string, secret: string, issuer = "OpenCode Remote"): string {
  const label = encodeURIComponent(`${issuer}:${username}`)
  return `otpauth://totp/${label}?secret=${encodeURIComponent(secret)}&issuer=${encodeURIComponent(issuer)}&algorithm=SHA1&digits=6&period=30`
}

export function generateTotpCode(secretBase32: string, nowMs = Date.now(), stepOffset = 0): string {
  const key = base32Decode(secretBase32)
  const counter = BigInt(Math.floor(nowMs / 1000 / 30) + stepOffset)
  const counterBuf = Buffer.alloc(8)
  counterBuf.writeBigUInt64BE(counter)
  const hmac = createHmac("sha1", key).update(counterBuf).digest()
  const offset = hmac[hmac.length - 1] & 0x0f
  const binary =
    ((hmac[offset] & 0x7f) << 24) |
    ((hmac[offset + 1] & 0xff) << 16) |
    ((hmac[offset + 2] & 0xff) << 8) |
    (hmac[offset + 3] & 0xff)
  return String(binary % 1_000_000).padStart(6, "0")
}

export function verifyTotpCode(secretBase32: string, code: string, nowMs = Date.now()): boolean {
  const normalized = code.trim()
  if (!/^\d{6}$/.test(normalized)) return false
  const actual = Buffer.from(normalized)
  for (const offset of [-1, 0, 1]) {
    const expected = Buffer.from(generateTotpCode(secretBase32, nowMs, offset))
    if (timingSafeEqual(actual, expected)) return true
  }
  return false
}
