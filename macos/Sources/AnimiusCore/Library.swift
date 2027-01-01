import Foundation
import Observation

package struct ProgressRecord: Codable, Sendable {
    package let episode: Episode
    package var position: Double
    package var duration: Double
    package var date: Date
    package var completed: Bool { duration > 0 && position >= duration - min(10, duration * 0.03) }
    package var resume: Double { completed || position < 1 ? 0 : position }
    package var fraction: Double { duration > 0 ? min(1, position / duration) : 0 }
}

package struct LibraryEntry: Codable, Identifiable, Sendable {
    package var id: String { show.id }
    package var show: Show
    package var favorited: Date?
    package var progress: [String: ProgressRecord] = [:]
    package var latest: ProgressRecord? { progress.values.max { $0.date < $1.date } }
}

/// One small, versioned file. A failed read is never silently replaced with an empty library.
@MainActor @Observable
package final class Library {
    private let file: URL
    private var readable = true
    private let removalsFile: URL
    private var removals = SyncState()
    private var removalsReadable = true
    @ObservationIgnored package var onLocalChange: (() -> Void)?
    package private(set) var entries: [String: LibraryEntry] = [:]
    package private(set) var errorMessage: String?

    package init(directory: URL = URL.applicationSupportDirectory.appending(path: "com.kopang0730.Animius")) {
        file = directory.appending(path: "library-v1.json")
        removalsFile = directory.appending(path: "sync-removals-v1.json")
        if FileManager.default.fileExists(atPath: removalsFile.path) {
            do {
                removals = try JSONDecoder().decode(SyncState.self, from: Data(contentsOf: removalsFile))
                try removals.validate()
            } catch { removalsReadable = false }
        }
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                entries = try JSONDecoder().decode([String: LibraryEntry].self, from: Data(contentsOf: file))
            } catch {
                readable = false
                errorMessage = "无法读取收藏与历史，已保留原文件。本次更改仅在当前会话生效。"
            }
        }
    }

    package var favorites: [LibraryEntry] {
        entries.values.filter { $0.favorited != nil }.sorted { ($0.favorited ?? .distantPast) > ($1.favorited ?? .distantPast) }
    }
    package var history: [LibraryEntry] {
        entries.values.filter { !$0.progress.isEmpty }.sorted { ($0.latest?.date ?? .distantPast) > ($1.latest?.date ?? .distantPast) }
    }

    package func toggleFavorite(_ show: Show) {
        var entry = entries[show.id] ?? LibraryEntry(show: show)
        entry.favorited = entry.favorited == nil ? Date() : nil
        if entry.favorited == nil { removed(show.id, favorite: true) }
        store(entry)
    }

    package func record(_ show: Show, episode: Episode, position: Double, duration: Double) {
        guard position.isFinite, position > 0 else { return }
        var entry = entries[show.id] ?? LibraryEntry(show: show)
        entry.show = show
        let total = duration.isFinite && duration > 0 ? duration : entry.progress[episode.id]?.duration ?? 0
        entry.progress[episode.id] = ProgressRecord(episode: episode, position: position, duration: total, date: Date())
        store(entry)
    }

    package func forget(_ show: Show) {
        guard var entry = entries[show.id] else { return }
        removed(show.id, favorite: false)
        entry.progress.removeAll()
        store(entry)
    }

    package func clearHistory() {
        for entry in history { removed(entry.id, favorite: false) }
        entries = entries.filter { $0.value.favorited != nil }
        for key in Array(entries.keys) { entries[key]?.progress.removeAll() }
        save()
    }

    private func store(_ entry: LibraryEntry) {
        entries[entry.id] = entry.favorited == nil && entry.progress.isEmpty ? nil : entry
        save()
    }

    private func removed(_ id: String, favorite: Bool) {
        guard Provider.identify(id).supportsSync else { return }
        let now = milliseconds(Date())
        if favorite { removals.items[id, default: SyncShow()].unstar = now }
        else { removals.items[id, default: SyncShow()].cleared = now }
    }

    private func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    package func snapshot() throws -> SyncState {
        guard readable, removalsReadable, errorMessage == nil else { throw SyncError.corrupt }
        var result = removals
        // Older peers validate every path in a v1 snapshot. Keep local-only sources outside it.
        for (id, entry) in entries where entry.show.source.supportsSync {
            var item = SyncShow()
            item.title = entry.show.title
            item.poster = entry.show.poster?.absoluteString ?? ""
            item.star = entry.favorited.map(milliseconds) ?? 0
            item.episodes = entry.progress.mapValues {
                SyncPosition(name: $0.episode.name, at: milliseconds($0.date),
                             position: Int64((min(864_000, max(0, $0.position)) * 1000).rounded()),
                             duration: Int64((min(864_000, max(0, $0.duration)) * 1000).rounded()))
            }
            result.items[id] = item.merged(removals.items[id] ?? SyncShow())
        }
        try result.validate()
        return result
    }

    // Re-read local changes made while the request was in flight, including offline deletions.
    package func apply(_ incoming: SyncState) throws {
        try incoming.validate()
        let local = try snapshot()
        let state = local.merging(incoming)
        guard state != local else { return }
        var next = entries
        for (id, item) in state.items {
            if item.unstar > 0 || item.cleared > 0 {
                removals.items[id] = SyncShow(unstar: item.unstar, cleared: item.cleared)
            }
            guard item.star > item.unstar || !item.episodes.isEmpty else {
                next[id] = nil
                continue
            }
            let url = URL(string: item.poster)
            let show = Show(id: id, title: item.title, poster: url?.scheme == "https" ? url : nil,
                            subtitle: entries[id]?.show.subtitle ?? "", summary: entries[id]?.show.summary ?? "")
            func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
            var entry = LibraryEntry(show: show, favorited: item.star > item.unstar ? date(item.star) : nil)
            for (key, value) in item.episodes where value.at > item.cleared {
                entry.progress[key] = ProgressRecord(episode: Episode(id: key, name: value.name),
                    position: Double(value.position) / 1000, duration: Double(value.duration) / 1000, date: date(value.at))
            }
            next[id] = entry
        }
        entries = next
        save(notify: false)
        if errorMessage != nil { throw SyncError.corrupt }
    }

    private func save(notify: Bool = true) {
        guard readable else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if removalsReadable && !removals.items.isEmpty {
                try JSONEncoder().encode(removals).write(to: removalsFile, options: .atomic)
            }
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
            errorMessage = nil
            if notify { onLocalChange?() }
        } catch {
            errorMessage = "收藏与进度写入失败，请检查磁盘空间和文件权限。"
        }
    }
}
