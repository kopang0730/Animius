// Invoked by each client on the selected episode page. Only numeric times leave the page.
((episode, resumeMs) => {
  if (location.origin + location.pathname !== episode) return null
  const videos = []
  function find(root, depth) {
    for (const v of root.querySelectorAll('video')) {
      if (v.readyState < 1 || !Number.isFinite(v.duration) || v.duration <= 0 || v.duration > 864000) continue
      const rect = v.getBoundingClientRect()
      if (rect.width > 0 && rect.height > 0) videos.push({ v, area: rect.width * rect.height })
    }
    if (depth < 2) for (const frame of root.querySelectorAll('iframe')) {
      if (frame.contentDocument && frame.getClientRects().length) find(frame.contentDocument, depth + 1)
    }
  }
  find(document, 0)
  const video = videos.sort((a, b) => b.area - a.area)[0]?.v
  if (!video || video.error || video.seeking) return null
  const key = Symbol.for('animius.progress')
  if (video[key] !== episode) {
    if (resumeMs >= 1000 && resumeMs < video.duration * 1000 - Math.min(10000, video.duration * 30)) {
      if (!video.seekable.length) return null
      video.currentTime = resumeMs / 1000
      video[key] = episode
      return null
    }
    video[key] = episode
  }
  if (!video.played.length || !Number.isFinite(video.currentTime) || video.currentTime < 1 ||
      video.currentTime > video.duration || video.seeking) return null
  const position = Math.round(video.currentTime * 1000)
  // A paused tab must not overwrite a manual checkpoint or a newer position from another device.
  const reported = Symbol.for('animius.lastSample')
  if (video[reported] === position) return null
  video[reported] = position
  return [position, Math.round(video.duration * 1000)]
})
