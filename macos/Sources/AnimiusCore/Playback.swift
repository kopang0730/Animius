import Foundation
import Observation
import AVFoundation

@MainActor @Observable
package final class Playback {
    package let player = AVPlayer()
    package private(set) var episode: Episode?
    package private(set) var waiting = false
    package private(set) var retrying = false
    package private(set) var problem: String?
    private var show: Show?
    private let library: Library
    private let resolve: @Sendable (Episode) async throws -> URL
    @ObservationIgnored private var load: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var lastCheckpoint: Double?

    package init(library: Library, resolve: @escaping @Sendable (Episode) async throws -> URL) {
        self.resolve = resolve
        self.library = library
        player.allowsExternalPlayback = false
    }

    package func open(_ details: Details, _ episode: Episode, fromStart: Bool = false) {
        stop()
        show = details.show
        let seconds = fromStart ? 0 : library.entries[details.show.id]?.progress[episode.id]?.resume ?? 0
        start(details.playbackOrder(for: episode), index: 0, at: seconds)
    }

    private func start(_ order: [Episode], index: Int, at seconds: Double) {
        let targetEpisode = order[index]
        episode = targetEpisode
        retrying = index > 0
        waiting = true
        load = Task { [weak self, resolve] in
            do {
                let url = try await resolve(targetEpisode)
                try Task.checkCancellation()
                let item = Playback.makeItem(url)
                guard let player = self?.player else { return }
                player.replaceCurrentItem(with: item)
                let deadline = ContinuousClock.now + .seconds(index == order.count - 1 ? 25 : 12)
                var seeking = seconds > 0
                if !seeking { player.play() }
                var lastSaved = -1.0
                var paused = false
                var stalledSince: ContinuousClock.Instant?
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(self?.started == true ? 450 : 120))
                    guard let self, player.currentItem === item else { return }
                    if item.status == .failed || player.status == .failed {
                        throw SourceError.unplayable(((item.error ?? player.error) as NSError?)?.code ?? -1)
                    }
                    if !started && .now >= deadline { throw SourceError.timedOut }
                    if item.status != .readyToPlay { continue }
                    if seeking {
                        seeking = false
                        let target = CMTime(seconds: seconds, preferredTimescale: 600)
                        // A stalled seek must remain subject to the same startup deadline.
                        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
                        player.play()
                        continue
                    }
                    let now = player.currentTime().seconds
                    let playing = player.timeControlStatus == .playing
                    let isPaused = player.timeControlStatus == .paused
                    if !started, playing, now.isFinite, now > 0, now >= seconds - 3 {
                        retrying = false
                        started = true
                        waiting = false
                        checkpoint()
                        lastSaved = now
                    }
                    guard started else { continue }
                    if !playing && !isPaused {
                        let since = stalledSince ?? .now
                        stalledSince = since
                        if since.duration(to: .now) > .seconds(32) { throw SourceError.timedOut }
                    } else {
                        stalledSince = nil
                    }
                    if abs(now - lastSaved) >= 5 || (isPaused && !paused) {
                        checkpoint()
                        lastSaved = now
                    }
                    paused = isPaused
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                let wasPlaying = started
                checkpoint()
                started = false
                player.pause()
                player.replaceCurrentItem(with: nil)
                // Only fail over during startup. A user pause or stop never restarts playback.
                if index + 1 < order.count && !wasPlaying && player.status != .failed {
                    start(order, index: index + 1, at: seconds)
                } else {
                    waiting = false
                    retrying = false
                    problem = error.localizedDescription
                }
            }
        }
    }

    package static func makeItem(_ url: URL) -> AVPlayerItem {
        // Silisili also serves HLS through a .php endpoint labelled text/html.
        let hls = url.pathExtension.lowercased() == "php" && (url.host?.hasSuffix(".silisililove.com") == true)
        let asset = hls ? AVURLAsset(url: url, options: [AVURLAssetOverrideMIMETypeKey: "application/vnd.apple.mpegurl"])
                        : AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 15
        return item
    }

    package func checkpoint() {
        guard started, let show, let episode, let item = player.currentItem else { return }
        let position = player.currentTime().seconds
        guard position.isFinite, position > 0, lastCheckpoint.map({ abs($0 - position) > 0.01 }) ?? true else { return }
        lastCheckpoint = position
        library.record(show, episode: episode, position: position, duration: item.duration.seconds)
    }

    package func stop() {
        load?.cancel()
        load = nil
        checkpoint()
        player.pause()
        player.replaceCurrentItem(with: nil)
        started = false
        problem = nil
        retrying = false
        waiting = false
        lastCheckpoint = nil
        episode = nil
        show = nil
    }
}
