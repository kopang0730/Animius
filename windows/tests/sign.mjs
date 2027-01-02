import { createHash, createPrivateKey, createPublicKey, sign, verify } from 'node:crypto'
import { readFileSync, writeFileSync } from 'node:fs'
import assert from 'node:assert/strict'
const [version, publicFile] = process.argv.slice(2)
assert.match(version, /^\d+\.\d+\.\d+$/)
const file = 'Animius-' + version + '-windows-x64-setup.exe'
const seed = Buffer.from(process.env.WINDOWS_UPDATE_SEED ?? '', 'base64')
assert.equal(seed.length, 32)
const key = createPrivateKey({
  format: 'der',
  type: 'pkcs8',
  key: Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), seed]),
})
const publicKey = createPublicKey(key)
const expected = readFileSync(publicFile, 'utf8').trim()
assert(
  publicKey.export({ format: 'der', type: 'spki' }).subarray(-32).toString('base64') === expected,
  'Windows update key mismatch',
)
const digest = createHash('sha256').update(readFileSync(file)).digest('hex')
const message = Buffer.from('Animius-Windows-x64:' + version + ':' + digest)
const sig = sign(null, message, key)
assert(verify(null, message, publicKey, sig))
writeFileSync(file + '.sig', sig.toString('base64') + '\n')
writeFileSync('SHA256SUMS.txt', digest + '  ' + file + '\n')
