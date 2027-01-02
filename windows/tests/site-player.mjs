// Exercise the same script packaged in all three apps, offline with the silent test clip.
import { chromium } from 'playwright'
import { readFileSync } from 'node:fs'
import assert from 'node:assert/strict'

const code = readFileSync(new URL('../../app/src/main/assets/animius-progress.js', import.meta.url), 'utf8')
const clip = readFileSync(new URL('bars.mp4', import.meta.url)).toString('base64')
const browser = await chromium.launch({ executablePath: process.env.CHROME })
try {
  const page = await browser.newPage()
  page.setDefaultTimeout(5000)
  await page.route('**/*', (route) => route.fulfill({ contentType: 'text/html', body: '<main>登录</main>' }))
  for (const path of ['/watch/Test_07', '/anime/mal/4/episode/%E7%AC%AC01%E9%9B%86(%E6%9A%82%E7%B9%81)']) {
    const url = 'https://fixture.example' + path
    const sample = () => page.evaluate(`${code}(${JSON.stringify(url)}, 2500)`)
    await page.goto(url)
    assert.equal(await sample(), null)
    await page.setContent(`<video muted preload="auto" src="data:video/mp4;base64,${clip}"></video>`)
    await page.waitForFunction(() => document.querySelector('video').seekable.length)
    assert.equal(await sample(), null)
    await page.waitForFunction(() => !document.querySelector('video').seeking)
    const pos = () => page.evaluate(() => document.querySelector('video').currentTime)
    assert(Math.abs((await pos()) - 2.5) < 0.05)
    assert.equal(await sample(), null, 'opening without playback must not record progress')
    await page.evaluate(() => document.querySelector('video').play())
    await page.waitForFunction(() => document.querySelector('video').currentTime > 2.7)
    await page.evaluate(() => document.querySelector('video').pause())
    const [at, duration] = await sample()
    assert(at >= 2700 && at <= duration)
    assert.equal(await sample(), null, 'paused time must not overwrite another device')
    await page.evaluate(() => { document.querySelector('video').currentTime = 1.25 })
    await page.waitForFunction(() => !document.querySelector('video').seeking)
    assert.equal((await sample())[0], 1250)
    await page.evaluate(() => history.pushState({}, '', '/different-episode'))
    assert.equal(await sample(), null)
    console.log('Offline login / seek / play / rewind / episode scope OK', path)
  }
} finally {
  await browser.close()
}
