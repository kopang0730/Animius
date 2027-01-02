import { chromium } from 'playwright'
import assert from 'node:assert/strict'
import { setTimeout as wait } from 'node:timers/promises'
import { writeFileSync } from 'node:fs'

// The private runner enables the WebView2 debug port for this one disposable installation.
const [phase, version] = process.argv.slice(2)
let browser, page
for (let n = 0; n < 50 && !page; n++) {
  try {
    browser ??= await chromium.connectOverCDP('http://127.0.0.1:9332', { timeout: 2500 })
    page = browser
      .contexts()
      .flatMap((c) => c.pages())
      .find((p) => p.url().includes('tauri.localhost'))
  } catch {}
  if (!page) await wait(1000)
}
assert(page, 'Animius WebView was not started')
await page.getByRole('heading', { name: '首页推荐' }).waitFor({ timeout: 20000 })
const request = (input) =>
  page.evaluate((input) => window.__TAURI_INTERNALS__.invoke('request', { input }), input)
const info = await request({ op: 'info' })
assert.equal(info.version, version)
assert.equal(info.host, null)
const show = { id: '/detail/123', title: '回归验证', poster: '' }
if (phase === 'before') await request({ op: 'favorite', show, yes: true })
const library = await request({ op: 'library' })
assert(library.items[show.id].star > 0)
await page.getByRole('button', { name: '跨端同步', exact: true }).click()
await page.getByLabel('配对码', { exact: true }).waitFor()
await page.getByRole('button', { name: '软件更新', exact: true }).click()
await page.getByText('当前版本 ' + version + ' · x64').waitFor()
console.log('Installed app', version, phase, 'IPC, settings and persisted favorite OK')
writeFileSync('installed-ok-' + phase, version)
process.exit(0)
