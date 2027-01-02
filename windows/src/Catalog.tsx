import { useState, useEffect } from 'react'
import {
  ArrowRight,
  Bookmark,
  CalendarDays,
  Check,
  ChevronLeft,
  ChevronRight,
  Film,
  Play,
  RotateCcw,
  Trash2,
} from 'lucide-react'
import {
  call,
  sites,
  sources,
  siteOf,
  recent,
  type Library,
  type Page,
  type Show,
  type Filter,
  type Site,
} from './model'

export function Poster({ show }: { show: Show }) {
  const [broken, setBroken] = useState('')
  return (
    <div className="poster">
      <Film size={28} />
      {show.poster.startsWith('https://') && broken !== show.poster && (
        <img
          src={show.poster}
          alt=""
          loading="lazy"
          referrerPolicy="no-referrer"
          onError={() => setBroken(show.poster)}
        />
      )}
    </div>
  )
}
export function Empty({
  message,
  action,
  label = '重试',
}: {
  message: string
  action?: () => void
  label?: string
}) {
  return (
    <div className="empty">
      <Film size={35} />
      <p>{message}</p>
      {action && (
        <button className="soft" onClick={action}>
          {label}
        </button>
      )}
    </div>
  )
}
export function Loading() {
  return (
    <div className="grid loading" role="status" aria-label="加载中">
      {Array.from({ length: 10 }, (_, i) => (
        <div key={i} />
      ))}
    </div>
  )
}
export type Shelf = { library: Library; open: (s: Show) => void; star: (s: Show) => void }
export function Grid({
  shows,
  library,
  open,
  star,
  forget,
  local = false,
}: Shelf & { shows: Show[]; local?: boolean; forget?: (s: Show) => void }) {
  return (
    <div className="grid">
      {shows.map((s) => {
        const entry = library.items[s.id]
        const saved = !!entry?.star
        const pos = recent(entry)
        return (
          <article className="tile" key={s.id}>
            <button className="cover" title={s.title} onClick={() => open(s)}>
              <Poster show={s} />
              {local && <span className="site-label">{sites[siteOf(s.id)]}</span>}
              {pos && pos.duration > 0 && <progress value={pos.position} max={pos.duration} />}
            </button>
            <button
              className={'bookmark ' + (saved ? 'saved' : '')}
              aria-label={forget ? '删除历史' : saved ? '取消收藏' : '收藏'}
              onClick={() => (forget ? forget(s) : star(s))}
            >
              {forget ? <Trash2 size={16} /> : <Bookmark size={16} fill={saved ? 'currentColor' : 'none'} />}
            </button>
            <button className="tile-title" title={s.title} onClick={() => open(s)}>
              {s.title}
            </button>
            {s.note && <div className="muted ellipsis">{s.note}</div>}
          </article>
        )
      })}
    </div>
  )
}
function Feature({ shows, open }: { shows: Show[]; open: Shelf['open'] }) {
  const [index, setIndex] = useState(0)
  const item = shows[index % shows.length]
  return (
    <section className="hero">
      <div className="feature-copy">
        <div className="eyebrow">
          <span />
          今日推荐
          <i /> {sites[siteOf(item.id)]}
        </div>
        <h2 title={item.title}>{item.title}</h2>
        {item.note && <div className="feature-note ellipsis">{item.note}</div>}
        <div className="row">
          <button className="primary" onClick={() => open(item)}>
            <Play size={15} fill="currentColor" />
            查看剧集
          </button>
          <div className="dots">
            {shows.slice(0, 5).map((v, i) => (
              <button
                key={v.id}
                aria-label={'推荐 ' + (i + 1)}
                className={index === i ? 'active' : ''}
                onClick={() => setIndex(i)}
              />
            ))}
          </div>
        </div>
      </div>
      <div className="collage">
        {[2, 1, 0].map((i) => {
          const cover = shows[(index + i) % shows.length]
          return (
            <button className={'art art-' + i} key={i} title={cover.title} onClick={() => open(cover)}>
              <Poster show={cover} />
            </button>
          )
        })}
      </div>
    </section>
  )
}
type CatalogProps = Shelf & {
  section: 'home' | 'browse' | 'schedule'
  site: Site
  filter: Filter
  refresh: number
  choose: (s: Site) => void
  setFilter: (f: Filter) => void
  browse: () => void
  retry: () => void
}
const week = ['日', '一', '二', '三', '四', '五', '六']
const years = Array.from({ length: new Date().getFullYear() - 1949 }, (_, i) =>
  String(new Date().getFullYear() - i),
)
export default function Catalog(props: CatalogProps) {
  const { section, site, filter, choose, setFilter, refresh } = props
  const [page, setPage] = useState<Page>()
  const [days, setDays] = useState<Show[][]>([])
  const [day, setDay] = useState(new Date().getDay())
  const [error, setError] = useState('')
  const home = section === 'home'
  const calendar = section === 'schedule'
  useEffect(() => {
    let current = true
    setPage(undefined)
    setDays([])
    setError('')
    const result = calendar
      ? call<Show[][]>('schedule', { site }).then((data) => {
          if (current) setDays(data)
        })
      : call<Page>('browse', { site, filter: home ? { popular: true } : filter }).then((data) => {
          if (current) setPage(data)
        })
    result.catch((e) => {
      if (current) setError(String(e))
    })
    return () => {
      current = false
    }
  }, [site, home, calendar, filter, refresh])
  const list = calendar ? days[day] : page?.shows
  const filterSelect = (key: 'year' | 'genre' | 'area', label: string, all: string, items: string[]) => (
    <label>
      {label}
      <select value={filter[key]} onChange={(e) => setFilter({ ...filter, [key]: e.target.value, page: 1 })}>
        <option value="">{all}</option>
        {items.map((v) => (
          <option key={v}>{v}</option>
        ))}
      </select>
    </label>
  )
  const genres = [
    '奇幻',
    '冒险',
    '战斗',
    '搞笑',
    '爱情',
    '校园',
    '科幻',
    '日常',
    '治愈',
    '悬疑',
    '热血',
    '运动',
  ]
  const pageButton = (offset: number) => (
    <button
      className="soft"
      disabled={offset > 0 ? !page?.more : filter.page <= 1}
      onClick={() => setFilter({ ...filter, page: filter.page + offset })}
    >
      {offset > 0 ? (
        <>
          下一页
          <ChevronRight size={15} />
        </>
      ) : (
        <>
          <ChevronLeft size={15} />
          上一页
        </>
      )}
    </button>
  )
  return (
    <>
      <nav className="sources" aria-label="片源">
        {sources.map((s) => (
          <button className={site === s ? 'active' : ''} key={s} onClick={() => choose(s)}>
            {site === s && <Check size={15} />}
            {sites[s]}
          </button>
        ))}
      </nav>
      {section === 'browse' && (
        <>
          <div className="filters">
            {site === 'giri' ? (
              <b>日本动漫</b>
            ) : (
              filterSelect('area', '地区', '全部地区', ['日本', '中国大陆', '欧美'])
            )}
            {filterSelect('year', '年份', '全部年份', years)}
            {filterSelect(
              'genre',
              '题材',
              '全部题材',
              site === 'age' || site === 'sorani' ? [...genres, 'TV', '剧场版'] : genres,
            )}
            <button
              className="plain"
              onClick={() => setFilter({ ...filter, year: '', genre: '', area: '日本', page: 1 })}
            >
              <RotateCcw size={14} />
              重置
            </button>
          </div>
          {site === 'giri' && filter.query && (
            <p className="hint">按当前分类逐页匹配片名，也可在搜索框粘贴 GiriGiri 详情链接。</p>
          )}
          {site === 'sorani' && <p className="hint">搜索范围为青空次元首页。也可粘贴原站番剧详情链接。</p>}
        </>
      )}
      {calendar && (
        <div className="week">
          {[1, 2, 3, 4, 5, 6, 0].map((d) => (
            <button className={day === d ? 'active' : ''} key={d} onClick={() => setDay(d)}>
              {d === new Date().getDay() && <CalendarDays size={15} />}周{week[d]}
              {days[d] && <small>{days[d].length}</small>}
            </button>
          ))}
        </div>
      )}
      {error ? (
        <Empty message={error} action={props.retry} />
      ) : !list ? (
        <Loading />
      ) : (
        <>
          {home && list.length > 0 && <Feature key={site} shows={list} open={props.open} />}
          <div className="section-title">
            <h2>
              {home
                ? '人气番剧'
                : calendar
                  ? '本日更新'
                  : filter.query
                    ? '“' + filter.query + '” 的搜索结果'
                    : '全部番剧'}
            </h2>
            {home ? (
              <button className="plain" onClick={props.browse}>
                查看分类
                <ArrowRight size={16} />
              </button>
            ) : (
              <span className="muted">{list.length} 部</span>
            )}
          </div>
          {list.length ? (
            <Grid {...props} shows={list} />
          ) : (
            <Empty message={calendar ? '当天暂无排期' : '没有匹配的番剧，试试其他片源或放宽筛选条件。'} />
          )}
          {section === 'browse' && (filter.page > 1 || page?.more) && (
            <div className="pager">
              {pageButton(-1)}第 {filter.page} 页{pageButton(1)}
            </div>
          )}
        </>
      )}
    </>
  )
}
