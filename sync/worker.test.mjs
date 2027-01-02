import { test } from "node:test"
import assert from "node:assert/strict"
import { createHash, randomBytes } from "node:crypto"
import { DatabaseSync } from "node:sqlite"
import { readFileSync } from "node:fs"
import worker from "./worker.mjs"

test("only the provisioned library may be read or conditionally replaced", async () => {
  const database = new DatabaseSync(":memory:")
  database.exec(readFileSync(new URL("schema.sql", import.meta.url), "utf8"))
  const auth = randomBytes(32).toString("hex")
  database.prepare("INSERT INTO libraries(account) VALUES (?)").run(createHash("sha256").update(auth).digest("hex"))
  const DB = { prepare(sql) {
    const stmt = database.prepare(sql)
    return { bind(...args) {
      const values = args.map(v => v instanceof ArrayBuffer ? new Uint8Array(v) : v)
      return { first: () => stmt.get(...values), run: () => ({ meta: stmt.run(...values) }) }
    } }
  } }
  const send = (token, body, rev, part = "library") => worker.fetch(new Request("https://localhost/v1/" + part, {
    method: body ? "PUT" : "GET", headers: { Authorization: "Bearer " + token,
      [body ? "If-Match" : "If-None-Match"]: rev ?? "" }, body
  }), { DB })
  const bytes = randomBytes(128)
  assert.equal((await send("")).status, 401)
  assert.equal((await send("0".repeat(64))).status, 401)
  assert.equal((await send("0".repeat(64), bytes, '"0"')).status, 412)
  assert.equal((await send(auth)).headers.get("ETag"), '"0"')
  assert.equal((await send(auth, bytes)).status, 428)
  assert.equal((await send(auth, randomBytes(1500001), '"0"')).status, 413)
  const results = await Promise.all([send(auth, bytes, '"0"'), send(auth, bytes, '"0"')])
  assert.deepEqual(results.map(r => r.status).sort(), [204, 412])
  assert.equal((await send(auth, null, '"1"')).status, 304)
  assert.deepEqual(Buffer.from(await (await send(auth)).arrayBuffer()), bytes)
  const extension = (token, data, tag) => send(token, data, tag, "extended")
  assert.equal((await extension("0".repeat(64))).status, 401)
  assert.equal((await extension("0".repeat(64), bytes, '"0"')).status, 412)
  assert.equal((await extension(auth)).headers.get("ETag"), '"0"')
  const extra = randomBytes(156)
  const inserts = await Promise.all([extension(auth, extra, '"0"'), extension(auth, extra, '"0"')])
  assert.deepEqual(inserts.map(r => r.status).sort(), [204, 412])
  assert.equal((await extension(auth, null, '"1"')).status, 304)
  assert.deepEqual(Buffer.from(await (await extension(auth)).arrayBuffer()), extra)
  assert.equal((await extension(auth, extra, '"1"')).status, 204)
  assert.equal((await extension(auth, bytes, '"1"')).status, 412)
  assert.deepEqual(Buffer.from(await (await send(auth)).arrayBuffer()), bytes)
  assert.equal((await send(auth, randomBytes(120), '"1"')).status, 204)
  assert.deepEqual(Buffer.from(await (await extension(auth)).arrayBuffer()), extra)
  database.exec("DELETE FROM libraries")
  assert.equal((await extension(auth)).status, 401)
  assert.equal(database.prepare("SELECT count(*) AS n FROM library_extensions").get().n, 0)
  database.close()
})
