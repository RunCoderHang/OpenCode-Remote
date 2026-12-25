import fs from "node:fs"
import { GatewayDB } from "./db.ts"
import { hashPassword } from "./runtime.ts"
import { buildTotpUri, generateTotpSecret } from "./crypto.ts"

function usage(): never {
  console.error(`Usage:
  bun run src/cli.ts user create <username> [--password <pw> | --password-stdin]
  bun run src/cli.ts user set-password <username> [--password <pw> | --password-stdin]
  bun run src/cli.ts user totp-enable <username>
  bun run src/cli.ts user totp-disable <username>
  bun run src/cli.ts user list`)
  process.exit(1)
}

function readPasswordArg(args: string[]): string {
  const stdinIdx = args.indexOf("--password-stdin")
  if (stdinIdx !== -1) {
    return fs.readFileSync(0, "utf8").replace(/\r?\n$/, "")
  }
  const pwIdx = args.indexOf("--password")
  if (pwIdx !== -1 && args[pwIdx + 1]) {
    return args[pwIdx + 1]
  }
  throw new Error("Provide --password <pw> or --password-stdin")
}

const dbPath = process.env.DB_PATH ?? "./data/gateway.db"
const [group, action, username, ...rest] = process.argv.slice(2)
if (group !== "user" || !action) usage()

const db = new GatewayDB(dbPath, { logStdout: false })
try {
  if (action === "list") {
    const users = db.listUsers()
    console.table(
      users.map((u) => ({
        id: u.id,
        username: u.username,
        totp: u.totp_enabled === 1 ? "enabled" : "disabled",
        createdAt: new Date(u.created_at).toISOString(),
      })),
    )
  } else if (action === "create") {
    if (!username) usage()
    const pw = readPasswordArg(rest)
    if (pw.length < 8) throw new Error("Password must be at least 8 characters")
    if (db.getUserByUsername(username)) {
      throw new Error(`User '${username}' already exists (use set-password to update)`)
    }
    const hash = await hashPassword(pw)
    const user = db.createUser(username, hash)
    console.log(`Created user '${user.username}' (id=${user.id})`)
  } else if (action === "set-password") {
    if (!username) usage()
    const pw = readPasswordArg(rest)
    if (pw.length < 8) throw new Error("Password must be at least 8 characters")
    const user = db.getUserByUsername(username)
    if (!user) throw new Error(`User '${username}' not found`)
    const hash = await hashPassword(pw)
    db.updateUserPassword(user.id, hash)
    console.log(`Updated password for '${user.username}' and revoked all existing sessions`)
  } else if (action === "totp-enable") {
    if (!username) usage()
    const user = db.getUserByUsername(username)
    if (!user) throw new Error(`User '${username}' not found`)
    const secret = generateTotpSecret()
    db.setUserTotp(user.id, secret, true)
    console.log(`Enabled TOTP for '${user.username}'`)
    console.log(`Secret: ${secret}`)
    console.log(`URI:    ${buildTotpUri(user.username, secret)}`)
  } else if (action === "totp-disable") {
    if (!username) usage()
    const user = db.getUserByUsername(username)
    if (!user) throw new Error(`User '${username}' not found`)
    db.setUserTotp(user.id, null, false)
    console.log(`Disabled TOTP for '${user.username}'`)
  } else {
    usage()
  }
} finally {
  db.close()
}
