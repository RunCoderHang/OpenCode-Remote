import { createRequire } from "node:module"
import { randomBytes, scrypt as scryptCb, timingSafeEqual } from "node:crypto"
import { promisify } from "node:util"

const scryptAsync = promisify(scryptCb)
const require = createRequire(import.meta.url)

export interface SqlStatement {
  run(...params: unknown[]): { changes: number }
  get<T = Record<string, unknown>>(...params: unknown[]): T | undefined
  all<T = Record<string, unknown>>(...params: unknown[]): T[]
}

export interface SqlDatabase {
  exec(sql: string): void
  prepare(sql: string): SqlStatement
  transaction<T>(fn: () => T): T
  close(): void
}

declare const Bun:
  | undefined
  | {
      password: {
        hash(
          pw: string,
          opts: { algorithm: "argon2id"; memoryCost?: number; timeCost?: number },
        ): Promise<string>
        verify(pw: string, hash: string): Promise<boolean>
      }
      serve(opts: Record<string, unknown>): { port: number; stop(closeActive?: boolean): void }
    }

export const isBun = typeof Bun !== "undefined"

export function openSqlite(filename: string): SqlDatabase {
  if (isBun) {
    const { Database } = require("bun:sqlite") as {
      Database: new (path: string, opts?: { create?: boolean }) => {
        exec(sql: string): void
        query(sql: string): {
          run(...p: unknown[]): { changes: number }
          get(...p: unknown[]): unknown
          all(...p: unknown[]): unknown[]
        }
        transaction<T>(fn: () => T): () => T
        close(): void
      }
    }
    const db = new Database(filename, { create: true })
    return {
      exec: (sql) => db.exec(sql),
      prepare: (sql) => {
        const stmt = db.query(sql)
        return {
          run: (...params) => stmt.run(...params),
          get: <T>(...params: unknown[]) => (stmt.get(...params) ?? undefined) as T | undefined,
          all: <T>(...params: unknown[]) => stmt.all(...params) as T[],
        }
      },
      transaction: <T>(fn: () => T) => db.transaction(fn)(),
      close: () => db.close(),
    }
  }

  const { DatabaseSync } = require("node:sqlite") as {
    DatabaseSync: new (path: string) => {
      exec(sql: string): void
      prepare(sql: string): {
        run(...p: unknown[]): { changes: number | bigint }
        get(...p: unknown[]): unknown
        all(...p: unknown[]): unknown[]
      }
      close(): void
    }
  }
  const db = new DatabaseSync(filename)
  return {
    exec: (sql) => db.exec(sql),
    prepare: (sql) => {
      const stmt = db.prepare(sql)
      return {
        run: (...params) => ({ changes: Number(stmt.run(...params).changes) }),
        get: <T>(...params: unknown[]) => (stmt.get(...params) ?? undefined) as T | undefined,
        all: <T>(...params: unknown[]) => stmt.all(...params) as T[],
      }
    },
    transaction: <T>(fn: () => T) => {
      db.exec("BEGIN IMMEDIATE")
      try {
        const res = fn()
        db.exec("COMMIT")
        return res
      } catch (err) {
        db.exec("ROLLBACK")
        throw err
      }
    },
    close: () => db.close(),
  }
}

export async function hashPassword(password: string): Promise<string> {
  if (isBun && Bun) {
    return Bun.password.hash(password, {
      algorithm: "argon2id",
      memoryCost: 65536,
      timeCost: 2,
    })
  }
  // Fallback for Node local test runner when Bun is not installed locally
  const salt = randomBytes(16)
  const derived = (await scryptAsync(password, salt, 64)) as Buffer
  return `$scrypt$${salt.toString("base64url")}$${derived.toString("base64url")}`
}

export async function verifyPassword(password: string, storedHash: string): Promise<boolean> {
  if (storedHash.startsWith("$scrypt$")) {
    const parts = storedHash.split("$")
    if (parts.length !== 4) return false
    const salt = Buffer.from(parts[2], "base64url")
    const expected = Buffer.from(parts[3], "base64url")
    const actual = (await scryptAsync(password, salt, expected.length)) as Buffer
    return actual.length === expected.length && timingSafeEqual(actual, expected)
  }
  if (isBun && Bun) {
    return Bun.password.verify(password, storedHash)
  }
  throw new Error("Argon2id hash verification requires Bun runtime")
}
