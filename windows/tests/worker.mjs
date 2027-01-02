// End-to-end test of the Windows HTTP client with the unmodified sync Worker and an in-memory D1 stand-in.
import worker from '../../sync/worker.mjs'
import { createHash } from 'node:crypto'
import { DatabaseSync } from 'node:sqlite'
import { createServer } from 'node:https'
import { readFileSync, rmSync, mkdtempSync } from 'node:fs'
import { execFileSync, spawn } from 'node:child_process'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { once } from 'node:events'
import assert from 'node:assert/strict'

const db = new DatabaseSync(':memory:')
db.exec(readFileSync(new URL('../../sync/schema.sql', import.meta.url), 'utf8'))
const hash = (value) => createHash('sha256').update(value).digest('hex')
const token = hash(Buffer.concat([Buffer.from('animius-auth-v1'), Buffer.alloc(32, 42)]))
db.prepare('INSERT INTO libraries(account) VALUES (?)').run(hash(token))
const DB = {
  prepare(sql) {
    const statement = db.prepare(sql)
    return {
      bind(...args) {
        const values = args.map((v) => (v instanceof ArrayBuffer ? new Uint8Array(v) : v))
        return { first: () => statement.get(...values), run: () => ({ meta: statement.run(...values) }) }
      },
    }
  },
}
const temp = mkdtempSync(join(tmpdir(), 'animius-ci-'))
let server
try {
  const cert = join(temp, 'server.pem')
  const key = join(temp, 'key.pem')
  execFileSync(
    process.env.OPENSSL || 'openssl',
    [
      'req',
      '-new',
      '-x509',
      '-nodes',
      '-newkey',
      'ec',
      '-pkeyopt',
      'ec_paramgen_curve:prime256v1',
      '-keyout',
      key,
      '-out',
      cert,
      '-days',
      '1',
      '-subj',
      '/CN=localhost',
      '-addext',
      'subjectAltName=IP:127.0.0.1,DNS:media.example',
      '-addext',
      'basicConstraints=critical,CA:FALSE',
    ],
    { stdio: 'ignore' },
  )
  let conflict = true
  const statuses = []
  server = createServer({ cert: readFileSync(cert), key: readFileSync(key) }, async (req, res) => {
    if (req.url === '/bars.mp4') return res.end(readFileSync(new URL('./bars.mp4', import.meta.url)))
    if (req.url === '/invalid.mp4') return res.end('invalid file')
    const chunks = []
    for await (const chunk of req) chunks.push(chunk)
    const request = new Request('https://localhost' + req.url, {
      method: req.method,
      headers: req.headers,
      body: chunks.length ? Buffer.concat(chunks) : undefined,
    })
    if (req.method === 'PUT' && conflict) {
      // Another client wins revision zero immediately before the first commit.
      conflict = false
      assert.equal((await worker.fetch(request.clone(), { DB })).status, 204)
    }
    const response = await worker.fetch(request, { DB })
    statuses.push(response.status)
    res.writeHead(response.status, Object.fromEntries(response.headers))
    res.end(Buffer.from(await response.arrayBuffer()))
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  const task = spawn(
    'cargo',
    [
      'test',
      '--locked',
      '--manifest-path',
      'src-tauri/Cargo.toml',
      '--lib',
      '--test',
      'library',
      'local_worker',
      '--',
      '--ignored',
      '--nocapture',
    ],
    { stdio: 'inherit', env: { ...process.env, MOCK_CERT: cert, MOCK_PORT: String(server.address().port) } },
  )
  const [status] = await once(task, 'exit')
  assert.equal(status, 0)
  assert(statuses.includes(412) && statuses.includes(401) && statuses.includes(204))
  assert(!Buffer.from(db.prepare('SELECT ciphertext FROM libraries').get().ciphertext).includes('/detail/100'))
  console.log('Local Worker GET/PUT, conflict, unauthorized, opaque data and resume OK', statuses)
} finally {
  server?.close()
  rmSync(temp, { recursive: true, force: true })
}
