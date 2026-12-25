import fs from "node:fs"
import path from "node:path"
import { randomUUID } from "node:crypto"
import { openSqlite, type SqlDatabase } from "./runtime.ts"
import { randomOpaqueToken, sha256Hex } from "./crypto.ts"

export interface UserRecord {
  readonly id: string
  readonly username: string
  readonly password_hash: string
  readonly totp_secret: string | null
  readonly totp_enabled: number
  readonly created_at: number
  readonly updated_at: number
}

export interface DeviceInfo {
  readonly id: string
  readonly deviceKey: string
  readonly name: string
  readonly platform: string
  readonly lastIp: string | null
  readonly lastActiveAt: number
  readonly createdAt: number
}

export class GatewayDB {
  readonly sql: SqlDatabase
  private readonly logStdout: boolean

  constructor(dbPath: string, opts?: { logStdout?: boolean }) {
    if (dbPath !== ":memory:") {
      fs.mkdirSync(path.dirname(path.resolve(dbPath)), { recursive: true })
    }
    this.sql = openSqlite(dbPath)
    this.logStdout = opts?.logStdout ?? dbPath !== ":memory:"
    this.migrate()
  }

  private migrate(): void {
    this.sql.exec(`
      PRAGMA journal_mode = WAL;
      PRAGMA foreign_keys = ON;
      PRAGMA busy_timeout = 5000;

      CREATE TABLE IF NOT EXISTS users (
        id TEXT PRIMARY KEY,
        username TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        totp_secret TEXT,
        totp_enabled INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );

      CREATE TABLE IF NOT EXISTS devices (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        device_key TEXT NOT NULL,
        name TEXT NOT NULL,
        platform TEXT NOT NULL,
        last_ip TEXT,
        last_active_at INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        revoked_at INTEGER,
        UNIQUE(user_id, device_key)
      );

      CREATE TABLE IF NOT EXISTS refresh_tokens (
        token_hash TEXT PRIMARY KEY,
        family_id TEXT NOT NULL,
        user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
        expires_at INTEGER NOT NULL,
        used_at INTEGER,
        revoked_at INTEGER,
        created_at INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_refresh_family ON refresh_tokens(family_id);
      CREATE INDEX IF NOT EXISTS idx_refresh_device ON refresh_tokens(device_id);

      CREATE TABLE IF NOT EXISTS login_attempts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ip TEXT NOT NULL,
        attempted_at INTEGER NOT NULL,
        success INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_login_attempts_ip_time ON login_attempts(ip, attempted_at DESC);

      CREATE TABLE IF NOT EXISTS totp_tickets (
        ticket_hash TEXT PRIMARY KEY,
        user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        device_key TEXT NOT NULL,
        device_name TEXT NOT NULL,
        device_platform TEXT NOT NULL,
        ip TEXT NOT NULL,
        expires_at INTEGER NOT NULL,
        used_at INTEGER
      );

      CREATE TABLE IF NOT EXISTS audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        event TEXT NOT NULL,
        username TEXT,
        user_id TEXT,
        device_id TEXT,
        ip TEXT,
        detail TEXT,
        created_at INTEGER NOT NULL
      );
    `)
  }

  close(): void {
    this.sql.close()
  }

  /* ---------- Users ---------- */

  createUser(username: string, passwordHash: string, now = Date.now()): UserRecord {
    const id = randomUUID()
    this.sql
      .prepare(
        `INSERT INTO users (id, username, password_hash, totp_enabled, created_at, updated_at)
         VALUES (?, ?, ?, 0, ?, ?)`,
      )
      .run(id, username, passwordHash, now, now)
    this.audit({ event: "user_created", username, userId: id, now })
    return this.getUserById(id)!
  }

  getUserByUsername(username: string): UserRecord | undefined {
    return this.sql.prepare(`SELECT * FROM users WHERE username = ?`).get<UserRecord>(username)
  }

  getUserById(id: string): UserRecord | undefined {
    return this.sql.prepare(`SELECT * FROM users WHERE id = ?`).get<UserRecord>(id)
  }

  listUsers(): Array<Pick<UserRecord, "id" | "username" | "totp_enabled" | "created_at" | "updated_at">> {
    return this.sql
      .prepare(`SELECT id, username, totp_enabled, created_at, updated_at FROM users ORDER BY created_at ASC`)
      .all()
  }

  updateUserPassword(userId: string, passwordHash: string, now = Date.now()): void {
    this.sql.transaction(() => {
      this.sql
        .prepare(`UPDATE users SET password_hash = ?, updated_at = ? WHERE id = ?`)
        .run(passwordHash, now, userId)
      this.revokeAllUserSessions(userId, now)
    })
    this.audit({ event: "password_updated", userId, now })
  }

  changeUserPasswordKeepingDevice(input: {
    userId: string
    keepDeviceId: string
    passwordHash: string
    ip: string
    refreshTtlSeconds: number
    now?: number
  }): { refreshToken: string } {
    const now = input.now ?? Date.now()
    const refreshToken = randomOpaqueToken(32)
    const tokenHash = sha256Hex(refreshToken)
    const familyId = randomUUID()
    const expiresAt = now + input.refreshTtlSeconds * 1000

    this.sql.transaction(() => {
      this.sql
        .prepare(`UPDATE users SET password_hash = ?, updated_at = ? WHERE id = ?`)
        .run(input.passwordHash, now, input.userId)
      // Revoke all OTHER devices (AUTH-09)
      this.sql
        .prepare(`UPDATE devices SET revoked_at = COALESCE(revoked_at, ?) WHERE user_id = ? AND id != ?`)
        .run(now, input.userId, input.keepDeviceId)
      // Revoke every previous refresh token across all devices
      this.sql
        .prepare(`UPDATE refresh_tokens SET revoked_at = COALESCE(revoked_at, ?) WHERE user_id = ?`)
        .run(now, input.userId)
      // Keep calling device active and mint fresh refresh token family
      this.sql
        .prepare(`UPDATE devices SET last_ip = ?, last_active_at = ?, revoked_at = NULL WHERE id = ? AND user_id = ?`)
        .run(input.ip, now, input.keepDeviceId, input.userId)
      this.sql
        .prepare(
          `INSERT INTO refresh_tokens (token_hash, family_id, user_id, device_id, expires_at, created_at)
           VALUES (?, ?, ?, ?, ?, ?)`,
        )
        .run(tokenHash, familyId, input.userId, input.keepDeviceId, expiresAt, now)
    })

    this.audit({
      event: "password_changed_in_app",
      userId: input.userId,
      deviceId: input.keepDeviceId,
      ip: input.ip,
      now,
    })
    return { refreshToken }
  }

  setUserTotp(userId: string, secret: string | null, enabled: boolean, now = Date.now()): void {
    this.sql
      .prepare(`UPDATE users SET totp_secret = ?, totp_enabled = ?, updated_at = ? WHERE id = ?`)
      .run(secret, enabled ? 1 : 0, now, userId)
    this.audit({ event: enabled ? "totp_enabled" : "totp_disabled", userId, now })
  }

  /* ---------- Rate Limiting ---------- */

  checkRateLimit(
    ip: string,
    maxFailures: number,
    windowSeconds: number,
    now = Date.now(),
  ): { allowed: boolean; retryAfterSeconds: number; consecutiveFailures: number } {
    const windowStart = now - windowSeconds * 1000
    const recent = this.sql
      .prepare(
        `SELECT attempted_at, success FROM login_attempts
         WHERE ip = ? AND attempted_at >= ?
         ORDER BY attempted_at DESC
         LIMIT ?`,
      )
      .all<{ attempted_at: number; success: number }>(ip, windowStart, maxFailures)

    let consecutiveFailures = 0
    let latestFailureAt = 0
    for (const row of recent) {
      if (row.success === 1) break
      if (consecutiveFailures === 0) latestFailureAt = row.attempted_at
      consecutiveFailures++
    }

    if (consecutiveFailures >= maxFailures) {
      const unlockAt = latestFailureAt + windowSeconds * 1000
      const retryAfterSeconds = Math.max(1, Math.ceil((unlockAt - now) / 1000))
      return { allowed: false, retryAfterSeconds, consecutiveFailures }
    }
    return { allowed: true, retryAfterSeconds: 0, consecutiveFailures }
  }

  recordLoginAttempt(ip: string, success: boolean, now = Date.now()): void {
    this.sql
      .prepare(`INSERT INTO login_attempts (ip, attempted_at, success) VALUES (?, ?, ?)`)
      .run(ip, now, success ? 1 : 0)
  }

  /* ---------- TOTP Step-2 Tickets ---------- */

  createTotpTicket(input: {
    userId: string
    deviceKey: string
    deviceName: string
    devicePlatform: string
    ip: string
    ttlSeconds?: number
    now?: number
  }): string {
    const now = input.now ?? Date.now()
    const ticket = randomOpaqueToken(24)
    const expiresAt = now + (input.ttlSeconds ?? 300) * 1000
    this.sql
      .prepare(
        `INSERT INTO totp_tickets (ticket_hash, user_id, device_key, device_name, device_platform, ip, expires_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(
        sha256Hex(ticket),
        input.userId,
        input.deviceKey,
        input.deviceName,
        input.devicePlatform,
        input.ip,
        expiresAt,
      )
    return ticket
  }

  consumeTotpTicket(
    ticket: string,
    now = Date.now(),
  ): {
    userId: string
    deviceKey: string
    deviceName: string
    devicePlatform: string
  } | null {
    const hash = sha256Hex(ticket)
    return this.sql.transaction(() => {
      const row = this.sql
        .prepare(`SELECT * FROM totp_tickets WHERE ticket_hash = ?`)
        .get<{
          user_id: string
          device_key: string
          device_name: string
          device_platform: string
          expires_at: number
          used_at: number | null
        }>(hash)
      if (!row || row.used_at !== null || row.expires_at <= now) {
        return null
      }
      this.sql.prepare(`UPDATE totp_tickets SET used_at = ? WHERE ticket_hash = ?`).run(now, hash)
      return {
        userId: row.user_id,
        deviceKey: row.device_key,
        deviceName: row.device_name,
        devicePlatform: row.device_platform,
      }
    })
  }

  /* ---------- Devices & Refresh Tokens ---------- */

  issueSessionForUser(input: {
    userId: string
    deviceKey: string
    deviceName: string
    devicePlatform: string
    ip: string
    refreshTtlSeconds: number
    now?: number
  }): { deviceId: string; refreshToken: string } {
    const now = input.now ?? Date.now()
    const refreshToken = randomOpaqueToken(32)
    const tokenHash = sha256Hex(refreshToken)
    const familyId = randomUUID()
    const expiresAt = now + input.refreshTtlSeconds * 1000

    const deviceId = this.sql.transaction(() => {
      const existing = this.sql
        .prepare(`SELECT id FROM devices WHERE user_id = ? AND device_key = ?`)
        .get<{ id: string }>(input.userId, input.deviceKey)

      let devId: string
      if (existing) {
        devId = existing.id
        this.sql
          .prepare(
            `UPDATE devices
             SET name = ?, platform = ?, last_ip = ?, last_active_at = ?, revoked_at = NULL
             WHERE id = ?`,
          )
          .run(input.deviceName, input.devicePlatform, input.ip, now, devId)
      } else {
        devId = randomUUID()
        this.sql
          .prepare(
            `INSERT INTO devices (id, user_id, device_key, name, platform, last_ip, last_active_at, created_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
          )
          .run(devId, input.userId, input.deviceKey, input.deviceName, input.devicePlatform, input.ip, now, now)
      }

      this.sql
        .prepare(
          `INSERT INTO refresh_tokens (token_hash, family_id, user_id, device_id, expires_at, created_at)
           VALUES (?, ?, ?, ?, ?, ?)`,
        )
        .run(tokenHash, familyId, input.userId, devId, expiresAt, now)

      return devId
    })

    return { deviceId, refreshToken }
  }

  rotateRefreshToken(input: {
    refreshToken: string
    ip: string
    refreshTtlSeconds: number
    now?: number
  }):
    | { ok: true; user: UserRecord; deviceId: string; refreshToken: string }
    | { ok: false; reason: "invalid" | "expired" | "revoked" | "reused" } {
    const now = input.now ?? Date.now()
    const incomingHash = sha256Hex(input.refreshToken)

    return this.sql.transaction(() => {
      const row = this.sql
        .prepare(`SELECT * FROM refresh_tokens WHERE token_hash = ?`)
        .get<{
          token_hash: string
          family_id: string
          user_id: string
          device_id: string
          expires_at: number
          used_at: number | null
          revoked_at: number | null
        }>(incomingHash)

      if (!row) {
        return { ok: false, reason: "invalid" as const }
      }

      // Reuse detection: an already-rotated token was presented again -> compromise suspected!
      if (row.used_at !== null) {
        this.sql
          .prepare(`UPDATE refresh_tokens SET revoked_at = COALESCE(revoked_at, ?) WHERE family_id = ?`)
          .run(now, row.family_id)
        this.sql
          .prepare(`UPDATE devices SET revoked_at = COALESCE(revoked_at, ?) WHERE id = ?`)
          .run(now, row.device_id)
        this.audit({
          event: "refresh_reuse_detected",
          userId: row.user_id,
          deviceId: row.device_id,
          ip: input.ip,
          detail: `family=${row.family_id}`,
          now,
        })
        return { ok: false, reason: "reused" as const }
      }

      if (row.revoked_at !== null) {
        return { ok: false, reason: "revoked" as const }
      }
      if (row.expires_at <= now) {
        return { ok: false, reason: "expired" as const }
      }

      const dev = this.sql
        .prepare(`SELECT revoked_at FROM devices WHERE id = ? AND user_id = ?`)
        .get<{ revoked_at: number | null }>(row.device_id, row.user_id)
      if (!dev || dev.revoked_at !== null) {
        return { ok: false, reason: "revoked" as const }
      }

      const user = this.getUserById(row.user_id)
      if (!user) {
        return { ok: false, reason: "invalid" as const }
      }

      const nextRefreshToken = randomOpaqueToken(32)
      const nextHash = sha256Hex(nextRefreshToken)
      const nextExpiresAt = now + input.refreshTtlSeconds * 1000

      this.sql.prepare(`UPDATE refresh_tokens SET used_at = ? WHERE token_hash = ?`).run(now, incomingHash)
      this.sql
        .prepare(
          `INSERT INTO refresh_tokens (token_hash, family_id, user_id, device_id, expires_at, created_at)
           VALUES (?, ?, ?, ?, ?, ?)`,
        )
        .run(nextHash, row.family_id, row.user_id, row.device_id, nextExpiresAt, now)
      this.sql
        .prepare(`UPDATE devices SET last_ip = ?, last_active_at = ? WHERE id = ?`)
        .run(input.ip, now, row.device_id)

      return { ok: true, user, deviceId: row.device_id, refreshToken: nextRefreshToken }
    })
  }

  isDeviceActive(deviceId: string, userId: string): boolean {
    const row = this.sql
      .prepare(`SELECT revoked_at FROM devices WHERE id = ? AND user_id = ?`)
      .get<{ revoked_at: number | null }>(deviceId, userId)
    return !!row && row.revoked_at === null
  }

  touchDevice(deviceId: string, ip: string, now = Date.now()): void {
    this.sql
      .prepare(`UPDATE devices SET last_active_at = ?, last_ip = ? WHERE id = ? AND revoked_at IS NULL`)
      .run(now, ip, deviceId)
  }

  listDevices(userId: string): DeviceInfo[] {
    return this.sql
      .prepare(
        `SELECT id,
                device_key AS deviceKey,
                name,
                platform,
                last_ip AS lastIp,
                last_active_at AS lastActiveAt,
                created_at AS createdAt
         FROM devices
         WHERE user_id = ? AND revoked_at IS NULL
         ORDER BY last_active_at DESC`,
      )
      .all<DeviceInfo>(userId)
  }

  revokeDevice(userId: string, deviceId: string, now = Date.now()): boolean {
    return this.sql.transaction(() => {
      const res = this.sql
        .prepare(`UPDATE devices SET revoked_at = ? WHERE id = ? AND user_id = ? AND revoked_at IS NULL`)
        .run(now, deviceId, userId)
      this.sql
        .prepare(`UPDATE refresh_tokens SET revoked_at = COALESCE(revoked_at, ?) WHERE device_id = ? AND user_id = ?`)
        .run(now, deviceId, userId)
      return res.changes > 0
    })
  }

  revokeAllUserSessions(userId: string, now = Date.now()): void {
    this.sql
      .prepare(`UPDATE devices SET revoked_at = COALESCE(revoked_at, ?) WHERE user_id = ?`)
      .run(now, userId)
    this.sql
      .prepare(`UPDATE refresh_tokens SET revoked_at = COALESCE(revoked_at, ?) WHERE user_id = ?`)
      .run(now, userId)
  }

  /* ---------- Audit ---------- */

  audit(entry: {
    event: string
    username?: string
    userId?: string
    deviceId?: string
    ip?: string
    detail?: string
    now?: number
  }): void {
    const now = entry.now ?? Date.now()
    this.sql
      .prepare(
        `INSERT INTO audit_logs (event, username, user_id, device_id, ip, detail, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(
        entry.event,
        entry.username ?? null,
        entry.userId ?? null,
        entry.deviceId ?? null,
        entry.ip ?? null,
        entry.detail ?? null,
        now,
      )
    if (this.logStdout) {
      console.log(
        JSON.stringify({
          ts: new Date(now).toISOString(),
          level: "info",
          event: entry.event,
          username: entry.username,
          userId: entry.userId,
          deviceId: entry.deviceId,
          ip: entry.ip,
          detail: entry.detail,
        }),
      )
    }
  }
}
