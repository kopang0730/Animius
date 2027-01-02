import { describe, it, expect } from 'vitest'
import { libraryShows, selectedEpisode, siteOf, shared, syncHost, time } from '../src/model'
const tracks = [
  [{ id: '/play/123/1/4', name: '第4集' }],
  [
    { id: '/play/123/2/1', name: '第1集' },
    { id: '/play/123/2/4', name: '第4集' },
  ],
]
const entry = {
  title: '测试',
  poster: '',
  star: 0,
  unstar: 30,
  episodes: {
    '/play/123/2/4': { at: 20, name: '第4集', position: 24000, duration: 1000000 },
    '/play/123/1/4': { at: 10, name: '第4集', position: 125000, duration: 1000000 },
  },
}
describe('resume', () => {
  it('uses the most recent line even when the position is earlier', () => {
    expect(selectedEpisode(tracks, entry)).toEqual({ track: 1, episode: tracks[1][1] })
    expect(time(125000)).toBe('02:05')
  })
  it('does not restore a removed favorite when resuming', () => {
    const library = { items: { '/detail/123': entry } }
    expect(libraryShows(library, true)).toHaveLength(0)
    expect(libraryShows(library, false)[0].note).toBe('第4集 · 00:24')
  })
  it('limits sharing to the two interoperable sources', () => {
    expect(
      ['/detail/1', '/voddetail/abc/', '/GV20/', '/anime/10', '/anime/mal/11'].map((id) => shared(siteOf(id))),
    ).toEqual([true, true, false, false, false])
    expect(syncHost('incomplete')).toBeUndefined()
  })
})
