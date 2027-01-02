import { useEffect, useRef, useState, useEffectEvent } from 'react'
import { call, type Info, type Library, type Show, type Video } from './model'

export type Confirmation = { question: string; confirm: string; action: () => void }
export function useDesktop() {
  const [detail, setDetail] = useState<Show>()
  const [library, setLibrary] = useState<Library>({ items: {} })
  const [info, setInfo] = useState<Info>()
  const [files, setFiles] = useState<Video[]>([])
  const [playing, setPlaying] = useState<Video>()
  const [downloading, setDownloading] = useState<Video>()
  const [percent, setPercent] = useState(0)
  const [syncNotice, setSyncNotice] = useState('')
  const [syncBusy, setSyncBusy] = useState(false)
  const [checking, setChecking] = useState(false)
  const [checkMessage, setCheckMessage] = useState('')
  const [available, setAvailable] = useState<string>()
  const [message, setMessage] = useState('')
  const [confirm, setConfirm] = useState<Confirmation>()
  const timer = useRef<number>(0)
  const syncing = useRef(false)
  const syncAgain = useRef(false)
  const notify = (text: unknown) => {
    setMessage(String(text))
    window.clearTimeout(timer.current)
    timer.current = window.setTimeout(() => setMessage(''), 5500)
  }
  const loadInfo = () => call<Info>('info').then(setInfo).catch(notify)
  const loadLibrary = () => call<Library>('library').then(setLibrary).catch(notify)
  async function sync() {
    if (!info?.host) return
    if (syncing.current) {
      syncAgain.current = true
      return
    }
    syncing.current = true
    setSyncBusy(true)
    setSyncNotice('正在合并收藏和进度…')
    try {
      // A local change can arrive after the network request took its snapshot.
      do {
        syncAgain.current = false
        setLibrary(await call<Library>('sync'))
      } while (syncAgain.current)
      setSyncNotice('上次同步 · ' + new Date().toLocaleTimeString('zh-CN'))
    } catch (e) {
      setSyncNotice(String(e) + '，稍后自动重试')
    } finally {
      syncing.current = false
      setSyncBusy(false)
    }
  }
  async function pair(code: string) {
    setSyncBusy(true)
    try {
      await call('pair', { code })
      await loadInfo()
    } catch (e) {
      notify(e)
    } finally {
      setSyncBusy(false)
    }
  }
  function disconnect() {
    setConfirm({
      question: '断开后保留本机收藏和历史，其他设备继续同步。确认移除本机配对码？',
      confirm: '断开同步',
      action: async () => {
        try {
          await call('disconnect')
          await loadInfo()
          setSyncNotice('')
        } catch (e) {
          notify(e)
        }
      },
    })
  }
  async function check() {
    if (checking) return
    setChecking(true)
    try {
      const found = await call<string | null>('checkUpdate')
      setAvailable(found || undefined)
      setCheckMessage(found ? '' : '已经是最新版本')
    } catch (e) {
      setCheckMessage('检查失败 · ' + String(e))
    } finally {
      setChecking(false)
    }
  }
  function install() {
    setConfirm({
      question: '确认关闭 Animius 并安装 ' + available + '？安装完成后会自动重新打开。',
      confirm: '确认安装',
      action: () => call('install', { version: available }).catch(notify),
    })
  }
  const autoCheck = useEffectEvent(() => {
    void check()
  })
  const autoSync = useEffectEvent(() => {
    void sync()
  })
  useEffect(() => {
    void loadInfo()
    void loadLibrary()
    autoCheck()
    call<Video[]>('downloads').then(setFiles).catch(notify)
    const id = setInterval(autoCheck, 6 * 60 * 60 * 1000)
    return () => {
      clearInterval(id)
      clearTimeout(timer.current)
    }
  }, [])
  useEffect(() => {
    if (!info?.host) return
    autoSync()
    const id = setInterval(autoSync, playing ? 10000 : 30000)
    window.addEventListener('focus', autoSync)
    return () => {
      clearInterval(id)
      window.removeEventListener('focus', autoSync)
    }
  }, [info?.host, !!playing])
  useEffect(() => {
    if (!playing) return
    const id = setInterval(loadLibrary, 3000)
    return () => clearInterval(id)
  }, [playing])
  useEffect(() => {
    if (!downloading) return
    const id = setInterval(() => {
      call<number>('progress').then(setPercent).catch(notify)
    }, 800)
    return () => clearInterval(id)
  }, [downloading])
  async function star(show: Show) {
    try {
      const yes = !library.items[show.id]?.star
      setLibrary(await call<Library>('favorite', { show, yes }))
      notify(yes ? '已加入我的收藏' : '已取消收藏')
      void sync()
    } catch (e) {
      notify(e)
    }
  }
  function forget(show: Show) {
    setConfirm({
      question: '删除《' + show.title + '》所有剧集的观看记录？已配对的设备也会同步删除。',
      confirm: '删除历史',
      action: async () => {
        try {
          setLibrary(await call<Library>('forget', { id: show.id }))
          void sync()
        } catch (e) {
          notify(e)
        }
      },
    })
  }
  async function checkpoint(video: Video, position: number) {
    try {
      setLibrary(await call<Library>('checkpoint', { video, position }))
      notify('已保存观看进度')
      void sync()
    } catch (e) {
      notify(e)
    }
  }
  async function play(video: Video, speed = 1, xml = '', restart = false) {
    if (playing) return
    setPlaying(video)
    setDetail(undefined)
    try {
      await call('play', { video, speed, xml, restart })
    } catch (e) {
      notify(e)
    } finally {
      setPlaying(undefined)
      void loadInfo()
      await loadLibrary()
    }
  }
  async function download(video: Video) {
    setDownloading(video)
    setPercent(0)
    setDetail(undefined)
    try {
      setFiles(await call<Video[]>('download', { video }))
      notify('下载完成')
    } catch (e) {
      notify(e)
    } finally {
      setDownloading(undefined)
    }
  }
  function remove(video: Video) {
    setConfirm({
      question: '删除本机文件《' + video.show.title + '》' + video.episode.name + '？',
      confirm: '删除文件',
      action: () => call<Video[]>('remove', { video }).then(setFiles).catch(notify),
    })
  }
  return {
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
  }
}
