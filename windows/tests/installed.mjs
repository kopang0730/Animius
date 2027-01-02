import { chromium } from 'playwright'
import assert from 'node:assert/strict'
import { setTimeout as wait } from 'node:timers/promises'

// The hosted runner enables the WebView2 debug port for this one disposable installation.
const [phase, version] = process.argv.slice(2)
const upgrade = phase === 'upgrade'
const afterUpgrade = phase === 'upgraded'
let browser, page
for (let n = 0; n < 50 && !page; n++) {
  try {
    if (!browser?.isConnected()) {
      const info = await (await fetch('http://127.0.0.1:9332/json/version')).json()
      console.log('WebView2 browser',info.Browser)
      browser = await chromium.connectOverCDP(info.webSocketDebuggerUrl, { timeout: 4000 })
    }
    const pages = browser.contexts().flatMap(c=>c.pages())
    if(n%10===0)console.log('Views',pages.map(p=>p.url().slice(0,90)))
    page = pages.find(p=>p.url()!=='about:blank')
  } catch (err) {
    if (n%10===0) console.log('Waiting for WebView2:',String(err).slice(0,240))
  }
  if (!page) await wait(1000)
}
assert(page, 'Animius WebView was not started')
await page.getByRole('heading', { name: '首页推荐' }).waitFor({ timeout: 20000 })
const request = (input) =>
  page.evaluate((input) => window.__TAURI_INTERNALS__.invoke('request', { input }), input)
const info = await request({ op: 'info' })
if (afterUpgrade) assert.notEqual(info.version, version)
else assert.equal(info.version, version)
assert.equal(info.host, null)
const show = { id: '/detail/123', title: '回归验证', poster: '' }
if (phase === 'before') await request({ op: 'favorite', show, yes: true })
const library = await request({ op: 'library' })
assert(library.items[show.id].star > 0)
await page.getByRole('button', { name: '跨端同步', exact: true }).click()
await page.getByLabel('配对码', { exact: true }).waitFor()
await page.getByRole('button', { name: '软件更新', exact: true }).click()
await page.getByText('当前版本 ' + info.version + ' · x64').waitFor()
if (upgrade) {
  // Use the real, unauthenticated GitHub feed and public installer like an ordinary user.
  const install = page.getByRole('button', { name: '安装并重启', exact: true })
  await install.waitFor({ timeout: 150000 })
  await install.click()
  await page.getByRole('button', { name: '取消', exact: true }).click()
  assert.equal((await request({ op: 'info' })).version, version)
  await install.click()
  await page.getByRole('button', { name: '确认安装', exact: true }).click({ noWaitAfter: true })
}
if (afterUpgrade) console.log('Public update and automatic relaunch:', version, '->', info.version)
console.log('Installed app', version, phase, 'IPC, settings and persisted favorite OK')
process.exit(0)
