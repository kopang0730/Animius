import { useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import {
  ArrowUpCircle,
  Bookmark,
  CalendarDays,
  ChevronRight,
  Cloud,
  Compass,
  Download,
  FolderOpen,
  History,
  LayoutGrid,
  LoaderCircle,
  Play,
  RefreshCw,
  Search,
  Trash2,
  X,
} from 'lucide-react'
import brand from './brand.png'
import Catalog, { Empty, Grid, Poster } from './Catalog'
import ShowDetails from './Details'
import { SyncPanel, UpdatePanel } from './Settings'
import {
  call,
  initialFilter,
  libraryShows,
  siteOf,
  sites,
  sources,
  type Filter,
  type Section,
  type Show,
  type Site,
} from './model'
import { useDesktop } from './useDesktop'
import './style.css'

const navigation = [
  ['home', '首页推荐', Compass],
  ['browse', '番剧分类', LayoutGrid],
  ['schedule', '更新时间表', CalendarDays],
  ['stars', '我的收藏', Bookmark],
  ['history', '观看历史', History],
  ['downloads', '离线下载', Download],
  ['sync', '跨端同步', Cloud],
  ['update', '软件更新', ArrowUpCircle],
] as const
const titles = Object.fromEntries(navigation.map(([id, label]) => [id, label]))
const savedSite = localStorage.getItem('site') as Site
function App() {
  const [section, setSection] = useState<Section>('home')
  const [site, setSite] = useState<Site>(sources.includes(savedSite) ? savedSite : 'sili')
  const [query, setQuery] = useState('')
  const [filter, setFilter] = useState<Filter>({
    ...initialFilter,
    area: localStorage.getItem('area') ?? '日本',
    year: localStorage.getItem('year') ?? '',
    genre: localStorage.getItem('genre') ?? '',
  })
  const [refresh, setRefresh] = useState(0)
  const search = useRef<HTMLInputElement>(null)
  const main = useRef<HTMLElement>(null)
  const {
    library,
    detail,
    setDetail,
    star,
    forget,
    playing,
    downloading,
    play,
    checkpoint,
    download,
    files,
    remove,
    percent,
    sync,
    syncBusy,
    syncNotice,
    pair,
    disconnect,
    info,
    loadLibrary,
    check,
    checking,
    available,
    checkMessage,
    install,
    message,
    setMessage,
    notify,
    confirm,
    setConfirm,
  } = useDesktop()
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key.toLowerCase() === 'f' && e.ctrlKey && !detail) {
        e.preventDefault()
        search.current?.focus()
      }
      if (e.key === 'Escape' && confirm) setConfirm(undefined)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [detail, confirm, setConfirm])
  useEffect(() => {
    main.current?.scrollTo(0, 0)
    localStorage.setItem('site', site)
    for (const key of ['area', 'year', 'genre'] as const) localStorage.setItem(key, filter[key])
  }, [section, filter, site])
  function go(to: Section) {
    setMessage('')
    setDetail(undefined)
    setSection(to)
    setQuery('')
    if (to === 'browse') setFilter({ ...filter, query: '', page: 1 })
    main.current?.scrollTo(0, 0)
  }
  function choose(next: Site) {
    if (next === site) return
    setSite(next)
    setFilter({
      ...filter,
      area: next === 'giri' ? '日本' : filter.area,
      genre: ['TV', '剧场版'].includes(filter.genre) && !['sorani', 'age'].includes(next) ? '' : filter.genre,
      page: 1,
    })
  }
  async function find(input: string) {
    const text = input.trim()
    if (/^https:\/\//i.test(text)) {
      try {
        setDetail(await call<Show>('link', { url: text }))
      } catch (e) {
        notify(e)
      }
      return
    }
    setDetail(undefined)
    setQuery(text)
    setSection('browse')
    setFilter({ ...filter, query: text, page: 1 })
  }
  const shelf = { library, star, open: setDetail }
  const stars = libraryShows(library, true)
  const history = libraryShows(library, false)
  const items = section === 'stars' ? stars : history
  const toast = message && (
    <button className="toast" role="status" onClick={() => setMessage('')}>
      {message}
      <X size={14} />
    </button>
  )
  function nav(start: number, end: number) {
    return navigation.slice(start, end).map(([id, label, Icon]) => (
      <button key={id} className={section === id ? 'active' : ''} onClick={() => go(id)}>
        <Icon size={18} />
        {label}
        {id === 'update' && available && <span className="dot" />}
        {id === 'sync' && info?.host && <span className="dot online" />}
      </button>
    ))
  }
  return (
    <>
      <aside>
        <div className="brand">
          <img src={brand} alt="" />
          Animius
        </div>
        <nav>
          {nav(0, 3)}
          <h4>我的资料库</h4>
          {nav(3, 6)}
        </nav>
        <div className="spacer" />
        {playing && (
          <div className="task">
            <b>
              <Play size={14} />
              播放器
            </b>
            <div className="ellipsis">{playing.show.title}</div>
            {playing.episode.name}
          </div>
        )}
        {downloading && (
          <button className="task" onClick={() => go('downloads')}>
            <b>正在下载 · {percent}%</b>
            <div className="ellipsis">{downloading.show.title}</div>
            <progress value={percent} max={100} />
          </button>
        )}
        <nav className="bottom">{nav(6, 8)}</nav>
      </aside>
      <main ref={main}>
        <header>
          <h1>{section === 'browse' && filter.query ? '番剧搜索' : titles[section]}</h1>
          <form
            className="search"
            onSubmit={(e) => {
              e.preventDefault()
              void find(query)
            }}
          >
            <button aria-label="搜索">
              <Search size={18} />
            </button>
            <input
              ref={search}
              value={query}
              maxLength={256}
              onChange={(e) => setQuery(e.target.value)}
              placeholder="搜索番剧或粘贴详情链接"
              aria-label="搜索番剧"
            />
            {query ? (
              <button
                type="button"
                aria-label="清空搜索"
                onClick={() => {
                  setQuery('')
                  if (section === 'browse') void find('')
                }}
              >
                <X size={16} />
              </button>
            ) : (
              <kbd>Ctrl F</kbd>
            )}
          </form>
          <button
            className="icon"
            title="刷新"
            aria-label="刷新"
            onClick={() => {
              setRefresh((v) => v + 1)
              void loadLibrary()
              void sync()
              if (section === 'update') void check()
            }}
          >
            <RefreshCw size={18} />
          </button>
          <button
            className="icon"
            title={syncNotice || '跨端同步'}
            aria-label="同步设置"
            onClick={() => go('sync')}
          >
            {syncBusy ? <LoaderCircle className="spin" size={20} /> : <Cloud size={21} />}
          </button>
        </header>
        {available && section !== 'update' && (
          <button className="notice" onClick={() => go('update')}>
            新版本 {available} 已就绪，查看更新
            <ChevronRight size={15} />
          </button>
        )}
        {section === 'home' && history.length > 0 && (
          <button className="notice" onClick={() => setDetail(history[0])}>
            <Play size={14} />
            继续观看 · {history[0].title} · {history[0].note}
            <ChevronRight size={15} />
          </button>
        )}
        {(section === 'home' || section === 'browse' || section === 'schedule') && (
          <Catalog
            {...shelf}
            {...{ section, site, filter, choose, setFilter, refresh }}
            retry={() => setRefresh((v) => v + 1)}
            browse={() => go('browse')}
          />
        )}
        {(section === 'stars' || section === 'history') &&
          (items.length ? (
            <Grid {...shelf} shows={items} local forget={section === 'history' ? forget : undefined} />
          ) : (
            <Empty
              message={
                section === 'stars'
                  ? '还没有收藏，点封面右上角的书签即可添加。'
                  : '播放后可以在这里接着看，也可以从其他设备同步记录。'
              }
              action={() => go('sync')}
              label="跨端同步"
            />
          ))}
        {section === 'downloads' && (
          <>
            <div className="section-title">
              <h2>已下载 · {files.length}</h2>
              <button className="soft" onClick={() => call('folder').catch(notify)}>
                <FolderOpen size={16} />
                打开文件夹
              </button>
            </div>
            {downloading && (
              <div className="notice">
                正在下载 {downloading.show.title} · {downloading.episode.name} · {percent}%
              </div>
            )}
            {files.map((v) => (
              <div className="file-row" key={v.episode.id}>
                <Poster show={v.show} />
                <div>
                  <b>{v.show.title}</b>
                  <p>
                    {sites[siteOf(v.show.id)]} · {v.episode.name}
                  </p>
                </div>
                <button className="soft" disabled={!!playing} onClick={() => play(v)}>
                  <Play size={16} />
                  离线播放
                </button>
                <button className="icon" aria-label="删除下载" onClick={() => remove(v)}>
                  <Trash2 size={16} />
                </button>
              </div>
            ))}
            {!files.length && !downloading && (
              <Empty message="请在详情页选择可下载的剧集，下载完成后即可离线播放。" />
            )}
          </>
        )}
        {section === 'sync' && (
          <SyncPanel {...{ info, pair, disconnect }} notice={syncNotice} sync={sync} busy={syncBusy} />
        )}
        {section === 'update' && (
          <UpdatePanel
            version={info?.version}
            {...{ available, check, install }}
            busy={checking}
            message={checkMessage}
          />
        )}
      </main>
      {detail ? (
        <ShowDetails
          key={detail.id}
          show={detail}
          {...shelf}
          {...{ play, checkpoint, download, notify, toast }}
          search={find}
          close={() => setDetail(undefined)}
          player={!!info?.player}
          playing={!!playing}
          downloads={files}
          downloading={!!downloading}
        />
      ) : (
        toast
      )}
      {confirm && (
        <div className="veil">
          <div className="confirm" role="alertdialog">
            <p>{confirm.question}</p>
            <div className="row">
              <button autoFocus className="soft" onClick={() => setConfirm(undefined)}>
                取消
              </button>
              <button
                className="primary"
                onClick={() => {
                  setConfirm(undefined)
                  confirm.action()
                }}
              >
                {confirm.confirm}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  )
}
createRoot(document.getElementById('root')!).render(<App />)
