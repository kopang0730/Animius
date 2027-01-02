// Exercise the compiled web UI with a deterministic bridge. Installed packages are tested by install.ps1.
import { preview } from 'vite'
import { chromium } from 'playwright'
import { mkdirSync, readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
const server = await preview({ preview: { host: '127.0.0.1', port: 0 } })
const browser = await chromium.launch({ executablePath: process.env.CHROME })
const errors = []
try {
  const page = await browser.newPage({ viewport: { width: 1220, height: 816 }, locale: 'zh-CN' })
  page.setDefaultTimeout(6500)
  page.on('pageerror', (e) => errors.push(String(e)))
  const data = process.env.CATALOG_FIXTURE
    ? JSON.parse(readFileSync(process.env.CATALOG_FIXTURE, 'utf8'))
    : null
  await page.addInitScript((data) => {
    const show = { id: '/detail/123', title: '测试作品', poster: '', note: '2024 · 全 12 集' }
    const ep = { id: '/play/123/2/4', name: '第4集' }
    const original = {
      items: {
        [show.id]: {
          ...show,
          star: 1,
          unstar: 0,
          episodes: { [ep.id]: { ...ep, position: 125000, duration: 1440000, at: 9 } },
        },
      },
    }
    let library = { items: {} }
    let paired = false
    window.calls = []
    window.__TAURI_INTERNALS__ = {
      invoke: async (cmd, { input }) => {
        const { op, code, ...args } = input
        window.calls.push({ op, ...args })
        switch (op) {
          case 'info':
            return { version: '1.5.0', host: paired ? 'example.org' : null, player: true }
          case 'library':
            return library
          case 'browse':
            if (input.site === 'animex') return { shows: [{ ...show, id: '/anime/8', title: '网页播放测试' }], more: false }
            return data ? (input.filter.popular ? data.pop : data.japanese) : { shows: [show], more: false }
          case 'schedule':
            return Array.from({ length: 7 }, () => [show])
          case 'details':
            if (input.show.id === '/anime/8') {
              return { show: input.show, tracks: [[{id: '/watch/abc_4', name: '04'}]], tags: [] }
            }
            return input.show.id === show.id
              ? { show, tracks: [[{ id: '/play/123/1/1', name: '第1集' }], [ep]], tags: ['日本', '2024'] }
              : data.detail
          case 'downloads':
            return []
          case 'favorite':
            library = {
              items: {
                ...library.items,
                [input.show.id]: { ...input.show, star: input.yes ? 2 : 0, unstar: 0, episodes: {} },
              },
            }
            return library
          case 'pair':
            paired = true
            return 'example.org'
          case 'sync':
            library = original
            return library
          case 'checkUpdate':
            return window.next ?? null
          case 'disconnect':
            paired = false
            return
          case 'checkpoint':
            return library
          case 'play':
          case 'install':
            return
          case 'download':
            return [input.video]
          default:
            throw new Error('Unexpected ' + op)
        }
      },
    }
  }, data)
  const output = process.env.SHOTS
  if (output) mkdirSync(output, { recursive: true })
  async function shot(name) {
    if (!output) return
    await page.waitForTimeout(750)
    await page.screenshot({ path: output + '/' + name + '.png' })
  }
  const btn = (name) => page.getByRole('button', { name, exact: true })
  const calls = (op) => page.evaluate((op) => window.calls.filter((c) => c.op === op), op)
  await page.goto(server.resolvedUrls.local[0])
  await btn('查看剧集').waitFor()
  await shot('home')
  await btn('番剧分类').click()
  const filters = page.locator('.filters select')
  assert.equal(await filters.first().inputValue(), '日本')
  await filters.nth(1).selectOption('2024')
  await filters.nth(2).selectOption('奇幻')
  await page.getByLabel('搜索番剧').fill('测试')
  await page.getByLabel('搜索番剧').press('Enter')
  await btn('AGE 动漫').click()
  await page.locator('.tile-title').first().waitFor()
  assert.deepEqual((await calls('browse')).at(-1), {
    op: 'browse',
    site: 'age',
    filter: { area: '日本', year: '2024', genre: '奇幻', query: '测试', page: 1 },
  })
  await page.locator('.tile').first().hover()
  await btn('收藏').first().click()
  await btn('我的收藏').click()
  assert.equal(await page.locator('.tile').count(), 1)
  await btn('更新时间表').click()
  await page.locator('.week button').first().click()
  await page.locator('.tile').first().waitFor()
  await btn('跨端同步').click()
  await page.getByLabel('配对码', { exact: true }).fill('bad')
  assert.equal(await btn('验证并合并').isDisabled(), true)
  await page
    .getByLabel('配对码', { exact: true })
    .fill('animius1:example.org:' + Buffer.alloc(32).toString('base64'))
  await btn('验证并合并').click()
  await page.getByText(/上次同步/).waitFor()
  assert.equal(
    await page.evaluate(() => Object.values(localStorage).some((v) => v.includes('animius1:'))),
    false,
  )
  await shot('sync')
  await btn('观看历史').click()
  await page.locator('.tile-title').first().click()
  await page.getByText(/继续观看.*02:05/).waitFor()
  await shot('resume')
  assert((await page.locator('.lines button.active').innerText()).includes('线路 2'))
  await page.getByLabel('倍速').selectOption('1.5')
  await page.locator('.watch button.primary').click()
  const played = (await calls('play'))[0]
  assert.equal(played.video.episode.id, '/play/123/2/4')
  assert.equal(played.speed, 1.5)
  await page.setViewportSize({ width: 900, height: 620 })
  await btn('首页推荐').click()
  await btn('查看剧集').click()
  await page.locator('.episodes button').first().waitFor()
  await shot('episodes')
  await btn('下载').click()
  await btn('离线下载').click()
  await btn('离线播放').click()
  await page.evaluate(() => (window.next = '1.5.1'))
  await btn('软件更新').click()
  await btn('检查更新').click()
  await btn('安装并重启').click()
  await btn('取消').click()
  assert.equal((await calls('install')).length, 0)
  await btn('安装并重启').click()
  await btn('确认安装').click()
  assert.equal((await calls('install'))[0].version, '1.5.1')
  await btn('番剧分类').click()
  await btn('AnimeX').click()
  await page.getByText('网页播放测试').first().click()
  await btn('记进度').click()
  await page.getByLabel('观看时间').fill('12:34')
  await btn('保存').click()
  const mark = (await calls('checkpoint')).at(-1)
  assert.equal(mark.video.episode.id, '/watch/abc_4')
  assert.equal(mark.position, 754000)
  await page.locator('.watch button.primary').click()
  assert.equal((await calls('play')).at(-1).video.episode.id, '/watch/abc_4')
  assert.deepEqual(errors, [])
  console.log(
    'UI ok: search / filters / source / saved / schedule / pairing / resume / download / confirm update',
  )
} finally {
  await browser.close()
  server.httpServer.close()
}
