import { useEffect, useRef, useState } from 'react'
import {
  Bookmark,
  Check,
  CirclePlay,
  Download,
  ExternalLink,
  MessageSquareText,
  Play,
  RotateCcw,
  Search,
  X,
} from 'lucide-react'
import { Poster, Empty, type Shelf } from './Catalog'
import {
  call,
  native,
  checkpointTime,
  sites,
  siteOf,
  selectedEpisode,
  time,
  type Show,
  type Details,
  type Video,
  type Episode,
} from './model'

type Props = Shelf & {
  toast: React.ReactNode
  show: Show
  close: () => void
  play: (v: Video, speed?: number, xml?: string, restart?: boolean) => void
  checkpoint: (v: Video, position: number) => void
  download: (v: Video) => void
  search: (name: string) => void
  notify: (msg: string) => void
  playing: boolean
  downloading: boolean
  downloads: Video[]
  player: boolean
}
export default function ShowDetails(props: Props) {
  const { show, library, close } = props
  const dialog = useRef<HTMLDialogElement>(null)
  const [data, setData] = useState<Details>()
  const [error, setError] = useState('')
  const [retry, setRetry] = useState(0)
  const [track, setTrack] = useState(0)
  const [ep, setEp] = useState<Episode>()
  const [manual, setManual] = useState<string>()
  const [speed, setSpeed] = useState(Number(localStorage.getItem('speed')) || 1)
  const [comments, setComments] = useState({ name: '', xml: '' })
  const entry = library.items[show.id]
  const picked = useRef(false)
  const s = siteOf(show.id)
  const inApp = native(s)
  const saved = !!entry?.star
  useEffect(() => {
    dialog.current?.showModal()
  }, [])
  useEffect(() => {
    let active = true
    setError('')
    call<Details>('details', { show })
      .then((d) => {
        if (!active) return
        setData(d)
      })
      .catch((e) => {
        if (active) setError(String(e))
      })
    return () => {
      active = false
    }
  }, [show, retry])
  useEffect(() => {
    if (!data || picked.current) return
    const selection = selectedEpisode(data.tracks, entry)
    setTrack(selection.track)
    setEp(selection.episode)
  }, [data, entry])
  const item = data?.show ?? show
  const position = ep && entry?.episodes[ep.id]
  const completed =
    !!position?.duration && position.position >= position.duration - Math.min(position.duration * 0.03, 10000)
  const video = ep && { show: item, episode: ep }
  const local = props.downloads.some((v) => v.episode.id === ep?.id)
  const browser = () => call('browser', { video }).catch((e) => props.notify(String(e)))
  const launch = (restart = false) => {
    if (!video) return
    props.play(video, speed, comments.xml, restart)
  }
  const pick = (v: Episode) => {
    picked.current = true
    setEp(v)
    setManual(undefined)
    setComments({ name: '', xml: '' })
  }
  const setLine = (index: number) => {
    const line = data?.tracks[index]
    if (!line?.length) return
    setTrack(index)
    pick(line.find((v) => v.name === ep?.name) ?? line[0])
  }
  return (
    <dialog
      className="detail"
      ref={dialog}
      onCancel={close}
      onClick={(e) => {
        if (e.target === dialog.current) close()
      }}
    >
      <div className="inside">
        <button aria-label="关闭详情" className="icon close" onClick={close}>
          <X />
        </button>
        <div className="summary">
          <Poster show={item} />
          <div>
            <div className="eyebrow">
              {sites[s]}
              <i />
              支持同步
            </div>
            <h2>{item.title || '正在打开番剧'}</h2>
            {data && (
              <div className="tags">
                {[...new Set(data.tags.filter((v) => v && v.length < 14))].slice(0, 5).map((t) => (
                  <span key={t}>{t}</span>
                ))}
              </div>
            )}
            {item.summary && <p>{item.summary}</p>}
            {item.title && (
              <div className="row wrap">
                <button className="soft" onClick={() => props.star(item)}>
                  <Bookmark size={16} fill={saved ? 'currentColor' : 'none'} />
                  {saved ? '已收藏' : '收藏'}
                </button>
                <button className="plain" onClick={() => props.search(item.title)}>
                  <Search size={15} />
                  换源搜索
                </button>
              </div>
            )}
          </div>
        </div>
        {error ? (
          <Empty message={error} action={() => setRetry((v) => v + 1)} />
        ) : !data ? (
          <p className="hint">正在读取线路和剧集…</p>
        ) : !ep ? (
          <p className="hint">原站暂未提供可播放的剧集。</p>
        ) : (
          <>
            <div className="watch row wrap">
              <button className="primary" disabled={props.playing} onClick={() => launch()}>
                <Play size={15} fill="currentColor" />
                {props.playing ? '播放器已打开' : completed ? '重新播放' : position ? '继续观看' : inApp ? '播放' : '原站观看'}{' '}
                · {ep.name}
                {position && !completed && ' ' + time(position.position)}
              </button>
              {inApp ? (
                <>
                  {position && !completed && (
                    <button
                      title="从头播放"
                      aria-label="从头播放"
                      disabled={props.playing}
                      className="icon"
                      onClick={() => launch(true)}
                    >
                      <RotateCcw size={17} />
                    </button>
                  )}
                  <select
                    aria-label="倍速"
                    value={speed}
                    onChange={(e) => {
                      setSpeed(Number(e.target.value))
                      localStorage.setItem('speed', e.target.value)
                    }}
                  >
                    {[0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3].map((n) => (
                      <option key={n} value={n}>
                        {n}×
                      </option>
                    ))}
                  </select>
                  <label className="plain file" title={comments.name || '为本集导入 B 站 XML 弹幕'}>
                    <MessageSquareText size={16} />
                    {comments.xml ? '已导入' : '弹幕'}
                    <input
                      type="file"
                      accept=".xml"
                      onChange={async (e) => {
                        picked.current = true
                        const file = e.target.files?.[0]
                        if (!file) return
                        if (file.size > 6000000) {
                          props.notify('弹幕文件不能超过 6 MB')
                          return
                        }
                        setComments({ name: file.name, xml: await file.text() })
                      }}
                    />
                  </label>
                  <button
                    className="plain"
                    disabled={props.downloading || local}
                    onClick={() => props.download(video!)}
                  >
                    {local ? <Check size={16} /> : <Download size={16} />}
                    {local ? '已下载' : '下载'}
                  </button>
                  <button className="plain" onClick={browser}>
                    <ExternalLink size={15} />
                    原站
                  </button>
                </>
              ) : (
                <>
                  <button className="plain" onClick={browser}>
                    <ExternalLink size={15} />
                    浏览器
                  </button>
                  {manual === undefined ? (
                    <button className="soft" onClick={() => setManual(position ? time(position.position) : '')}>
                      记进度
                    </button>
                  ) : (
                    <form className="row" onSubmit={(e) => {
                      e.preventDefault()
                      const ms = checkpointTime(manual)
                      if (!ms || !video) return props.notify('请填写有效时间，例如 12:35')
                      props.checkpoint(video, ms)
                      setManual(undefined)
                    }}>
                      <input aria-label="观看时间" placeholder="分钟:秒" size={8} autoFocus value={manual}
                        onChange={(e) => setManual(e.target.value)} />
                      <button className="soft" type="submit">保存</button>
                      <button type="button" className="plain" onClick={() => setManual(undefined)}>取消</button>
                    </form>
                  )}
                </>
              )}
            </div>
            <p className="hint">
              {!inApp
                ? '原站可能要求登录。无法自动读取时间或用浏览器观看时，可用「记进度」保存本集时间。'
                : !props.player
                  ? '首次播放会从 GitHub 下载约 33 MB 的 mpv 播放器并校验。'
                  : '双击或按 F 全屏，空格暂停，Esc 退出全屏。弹幕支持导入本集的 XML 文件。'}
            </p>
            <div className="row lines wrap">
              <b>选集</b>
              {data.tracks.map((t, i) => (
                <button className={track === i ? 'active' : ''} key={i} onClick={() => setLine(i)}>
                  线路 {i + 1} <small>{t.length}</small>
                </button>
              ))}
            </div>
            <div className="episodes">
              {data.tracks[track]?.map((v) => {
                const watched = entry?.episodes[v.id]
                return (
                  <button
                    className={ep.id === v.id ? 'active' : ''}
                    key={v.id}
                    onClick={() => pick(v)}
                    title={watched ? '上次观看 ' + time(watched.position) : v.name}
                  >
                    {watched && <CirclePlay size={13} />}
                    {v.name}
                  </button>
                )
              })}
            </div>
          </>
        )}
      </div>
      {props.toast}
    </dialog>
  )
}
