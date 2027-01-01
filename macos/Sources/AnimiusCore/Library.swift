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
    package private(set) var entries: [String: LibraryEntry] = [:]
    package private(set) var errorMessage: String?

    package init(directory: URL = URL.applicationSupportDirectory.appending(path: "com.kopang0730.Animius")) {
        file = directory.appending(path: "library-v1.json")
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
        entry.progress.removeAll()
        store(entry)
    }

    package func clearHistory() {
        entries = entries.filter { $0.value.favorited != nil }
        for key in Array(entries.keys) { entries[key]?.progress.removeAll() }
        save()
    }

    private func store(_ entry: LibraryEntry) {
        entries[entry.id] = entry.favorited == nil && entry.progress.isEmpty ? nil : entry
        save()
    }

    private func save() {
        guard readable else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
            errorMessage = nil
        } catch {
            errorMessage = "收藏与进度写入失败，请检查磁盘空间和文件权限。"
        }
    }
}
