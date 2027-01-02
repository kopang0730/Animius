import { invoke } from '@tauri-apps/api/core'

export const sites = {
  sili: 'Silisili',
  age: 'AGE 动漫',
  giri: 'GiriGiri',
  animex: 'AnimeX',
  sorani: '青空次元',
} as const
export type Site = keyof typeof sites
export const sources = Object.keys(sites) as Site[]
export type Section = 'home' | 'browse' | 'schedule' | 'stars' | 'history' | 'downloads' | 'sync' | 'update'
export type Show = { id: string; title: string; poster: string; note?: string; summary?: string }
export type Episode = { id: string; name: string }
export type Video = { show: Show; episode: Episode }
export type Details = { show: Show; tracks: Episode[][]; tags: string[] }
export type Position = { at: number; position: number; duration: number; name: string }
export type Entry = {
  title: string
  poster: string
  star: number
  unstar: number
  episodes: Record<string, Position>
}
export type Library = { items: Record<string, Entry> }
export type Info = { version: string; host: string | null; player: boolean; credentialError: boolean }
export type Filter = { year: string; area: string; genre: string; query: string; page: number }
export const initialFilter = { area: '日本', year: '', genre: '', query: '', page: 1 }
export type Page = { shows: Show[]; more: boolean }
export const call = <T>(op: string, data: Record<string, unknown> = {}) =>
  invoke<T>('request', { input: { op, ...data } })
export const siteOf = (id: string): Site =>
  id.startsWith('/voddetail/')
    ? 'sili'
    : id.startsWith('/detail/')
      ? 'age'
      : id.startsWith('/GV')
        ? 'giri'
        : id.startsWith('/anime/mal/')
          ? 'sorani'
          : 'animex'
export const native = (s: Site) => s !== 'animex' && s !== 'sorani'

export function checkpointTime(input: string) {
  const match = /^(\d{1,5})[:：]([0-5]?\d)$/.exec(input.trim())
  if (!match) return
  const seconds = Number(match[1]) * 60 + Number(match[2])
  return seconds > 0 && seconds <= 864000 ? seconds * 1000 : undefined
}

export function time(ms: number) {
  const sec = Math.floor(ms / 1000)
  return [Math.floor(sec / 60), sec % 60].map((n) => String(n).padStart(2, '0')).join(':')
}
export function recent(entry?: Entry) {
  if (!entry) return
  const last = Object.entries(entry.episodes).sort((a, b) => b[1].at - a[1].at)[0]
  return last && { id: last[0], ...last[1] }
}
export function libraryShows(library: Library, favorites: boolean) {
  return Object.entries(library.items)
    .flatMap(([id, item]) => {
      const latest = recent(item)
      const stamp = favorites ? item.star : latest?.at
      if (!stamp) return []
      return [
        {
          id,
          title: item.title,
          poster: item.poster,
          stamp,
          note: latest ? `${latest.name} · ${time(latest.position)}` : sites[siteOf(id)],
        },
      ]
    })
    .sort((a, b) => b.stamp - a.stamp)
}
export function selectedEpisode(tracks: Episode[][], entry?: Entry) {
  const last = recent(entry)
  const track = last
    ? Math.max(
        0,
        tracks.findIndex((t) => t.some((ep) => ep.id === last.id)),
      )
    : 0
  const episode = tracks[track]?.find((ep) => ep.id === last?.id) ?? tracks[track]?.[0]
  return { track, episode }
}
export function syncHost(code: string) {
  return /^animius1:((?:[a-z0-9-]+\.)+[a-z]+):[A-Za-z0-9+/]{43}=$/.exec(code.trim())?.[1]
}
