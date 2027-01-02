// Personal libraries are provisioned by the owner. There is no registration endpoint.
// Only a digest of the bearer credential and an opaque AES-GCM envelope reach D1.
const limit = 1_500_000
function reply(status, body = null, revision) {
  const headers = new Headers({ "Cache-Control": "private, no-store", "Content-Type": "application/octet-stream" })
  if (revision != null) headers.set("ETag", '"' + revision + '"')
  return new Response(body, { status, headers })
}

async function boundedBody(request) {
  const reader = request.body?.getReader()
  if (!reader) return null
  let length = 0
  const chunks = []
  for (;;) {
    const { done, value } = await reader.read()
    if (done) break
    length += value.byteLength
    if (length > limit) { await reader.cancel(); return null }
    chunks.push(value)
  }
  return length < 28 ? null : new Blob(chunks).arrayBuffer()
}

export default {
  async fetch(request, { DB }) {
    const url = new URL(request.url)
    const extended = url.pathname === "/v1/extended"
    if (url.protocol !== "https:" || (!extended && url.pathname !== "/v1/library") || url.search) return reply(404)
    const token = /^Bearer ([0-9a-f]{64})$/.exec(request.headers.get("Authorization") ?? "")?.[1]
    if (!token) return reply(401)
    const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token))
    const account = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, "0")).join("")
    try {
      if (request.method === "GET") {
        const row = await DB.prepare(extended
          ? "SELECT COALESCE(e.revision, 0) AS revision, e.ciphertext FROM libraries l LEFT JOIN library_extensions e ON l.account=e.account WHERE l.account=?"
          : "SELECT revision, ciphertext FROM libraries WHERE account=?")
          .bind(account).first()
        if (!row) return reply(401)
        if (request.headers.get("If-None-Match") === '"' + row.revision + '"') return reply(304, null, row.revision)
        return reply(200, row.ciphertext ? new Uint8Array(row.ciphertext) : null, row.revision)
      }
      if (request.method !== "PUT") return reply(405)
      const revision = /^"([0-9]{1,15})"$/.exec(request.headers.get("If-Match") ?? "")?.[1]
      if (!revision) return reply(428)
      if (Number(request.headers.get("Content-Length")) > limit) return reply(413)
      const data = await boundedBody(request)
      if (!data) return reply(413)
      // The first insert and subsequent updates both compare revisions atomically.
      const result = extended && Number(revision) === 0
        ? await DB.prepare("INSERT OR IGNORE INTO library_extensions(account, revision, ciphertext) SELECT account, 1, ? FROM libraries WHERE account=?")
          .bind(data, account).run()
        : await DB.prepare(extended
          ? "UPDATE library_extensions SET revision=revision+1, ciphertext=? WHERE account=? AND revision=?"
          : "UPDATE libraries SET revision=revision+1, ciphertext=? WHERE account=? AND revision=?")
          .bind(data, account, Number(revision)).run()
      if (result.meta.changes !== 1) return reply(412)
      return reply(204, null, Number(revision) + 1)
    } catch {
      return reply(503)
    }
  }
}
