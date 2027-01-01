import Foundation
import AVFoundation
import Observation

package struct Download: Identifiable, Codable, Sendable {
    package var id: String { episode.id }
    package let show: Show
    package let episode: Episode
    package var fraction: Double = 0
    package var file: URL?
    package var error: String?
    package var active: Bool { error == nil && file == nil }
    package var details: Details { Details(show: show, tags: [], tracks: [[episode]]) }
}

/// Use a single active transfer to bound network and disk pressure. URLs from the provider
/// are short-lived and are resolved at the start of each attempt, never stored in the index.
@MainActor @Observable
package final class Downloads {
    package private(set) var items = [Download]()
    package private(set) var warning: String?
    package private(set) var current: String?
    private let root: URL
    private let resolve: @Sendable (Episode) async throws -> URL
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var transfer: Transfer?
    @ObservationIgnored private var writable = true
    private var index: URL { root.appending(path: "index.json") }

    package init(directory: URL = URL.applicationSupportDirectory.appending(path: "com.kopang0730.Animius/Downloads"),
                 resolve: @escaping @Sendable (Episode) async throws -> URL) {
        self.root = directory
        self.resolve = resolve
        guard FileManager.default.fileExists(atPath: index.path) else { return }
        do {
            items = try JSONDecoder().decode([Download].self, from: Data(contentsOf: index))
            for i in items.indices {
                if items[i].active {
                    items[i].error = "上次下载中断，点按重试。"
                } else if let url = items[i].file, !owned(url) || !FileManager.default.fileExists(atPath: url.path) {
                    items[i].file = nil
                    items[i].error = "离线文件已失效，请重新下载。"
                }
            }
        } catch {
            writable = false
            warning = "下载记录读取失败，已保留原文件。"
        }
    }

    private func owned(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.resolvingSymlinksInPath()
        if path.pathExtension == "movpkg" {
            // nsurlsessiond can return a /.nofollow-prefixed URL. Preserve that URL for AVFoundation.
            let prefix = URL.libraryDirectory.resolvingSymlinksInPath().path
            let value = path.path.hasPrefix("/.nofollow/") ? String(path.path.dropFirst("/.nofollow".count)) : path.path
            return value.hasPrefix(prefix + "/Caches/com.apple.nsurlsessiond/Downloads/") ||
                   value.hasPrefix(prefix + "/com.apple.UserManagedAssets")
        }
        return path.pathExtension == "mp4" &&
            path.deletingLastPathComponent().path == root.resolvingSymlinksInPath().path
    }

    package func local(_ episode: Episode) -> URL? {
        guard let file = items.first(where: { $0.id == episode.id })?.file,
              owned(file), FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    package func enqueue(_ show: Show, _ episode: Episode) {
        guard writable else { return }
        if let i = items.firstIndex(where: { $0.id == episode.id }) {
            guard !items[i].active, local(episode) == nil else { return }
            items[i] = Download(show: show, episode: episode)
        } else { items.append(Download(show: show, episode: episode)) }
        save()
        advance()
    }

    package func remove(_ id: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if let url = items[i].file, owned(url), FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            catch { warning = "文件无法移到废纸篓，已保留下载记录。"; return }
        }
        if current == id { job?.cancel(); transfer?.cancel() }
        items.remove(at: i)
        save()
    }

    package func stop() {
        job?.cancel()
        transfer?.cancel()
        for i in items.indices where items[i].active { items[i].error = "下载已中断，点按重试。" }
        if !items.isEmpty { save() }
    }

    private func save() {
        guard writable else { return }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: index, options: .atomic)
            warning = nil
        } catch { warning = "下载记录写入失败，请检查磁盘空间。" }
    }

    private func advance() {
        guard current == nil, let next = items.first(where: \.active) else { return }
        current = next.id
        job = Task {
            defer { current = nil; transfer = nil; job = nil; save(); advance() }
            do {
                let url = try await resolve(next.episode)
                try Task.checkCancellation()
                let task = Transfer()
                transfer = task
                let file = try await task.run(url, folder: root, title: "\(next.show.title) · \(next.episode.name)") { [weak self] value in
                    guard let self, let i = items.firstIndex(where: { $0.id == next.id }) else { return }
                    items[i].fraction = min(0.99, max(0, value))
                }
                guard let i = items.firstIndex(where: { $0.id == next.id }), !Task.isCancelled else {
                    if owned(file) { try? FileManager.default.removeItem(at: file) }
                    return
                }
                guard owned(file) else { throw SourceError.invalidURL }
                items[i].file = file
                items[i].fraction = 1
                items[i].error = nil
            } catch {
                if !Task.isCancelled, let i = items.firstIndex(where: { $0.id == next.id }) {
                    items[i].error = error.localizedDescription
                }
            }
        }
    }
}

@MainActor
private final class Transfer: NSObject, @preconcurrency AVAssetDownloadDelegate, @preconcurrency URLSessionDownloadDelegate {
    private var waiter: CheckedContinuation<URL, Error>?
    private var downloaded: URL?
    private var destination: URL?
    private var transferError: Error?
    private var session: URLSession?
    private var task: URLSessionTask?
    private var timer: Task<Void, Never>?

    func run(_ url: URL, folder: URL, title: String, progress: @escaping (Double) -> Void) async throws -> URL {
        let uuid = UUID().uuidString
        let hls = ["m3u8", "php"].contains(url.pathExtension.lowercased())
        if hls {
            let config = URLSessionConfiguration.background(withIdentifier: "com.kopang0730.Animius.hls.\(uuid)")
            config.isDiscretionary = false
            config.sessionSendsLaunchEvents = false
            let assetSession = AVAssetDownloadURLSession(configuration: config, assetDownloadDelegate: self, delegateQueue: .main)
            session = assetSession
            guard let asset = Playback.makeItem(url).asset as? AVURLAsset else { throw SourceError.invalidURL }
            let settings = AVAssetDownloadConfiguration(asset: asset, title: title)
            task = assetSession.makeAssetDownloadTask(downloadConfiguration: settings)
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForResource = 7200
            session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
            destination = folder.appending(path: uuid + ".mp4")
            task = session?.downloadTask(with: url)
        }
        guard let task else { throw SourceError.noStream }
        timer = Task {
            while !Task.isCancelled {
                progress(task.progress.fractionCompleted)
                do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
            }
        }
        let result = try await withCheckedThrowingContinuation { continuation in
            waiter = continuation
            task.resume()
        }
        let asset = AVURLAsset(url: result)
        do {
            guard try await asset.load(.isPlayable), !hls || asset.assetCache?.isPlayableOffline == true else {
                throw SourceError.unplayable(-1)
            }
        } catch {
            try? FileManager.default.removeItem(at: result)
            throw error
        }
        return result
    }

    func cancel() { task?.cancel() }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let destination, let response = downloadTask.response as? HTTPURLResponse,
                  response.statusCode == 200, response.mimeType != "text/html" else { throw SourceError.noStream }
            try FileManager.default.moveItem(at: location, to: destination)
            downloaded = destination
        } catch { transferError = error }
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        downloaded = location
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        timer?.cancel()
        session.finishTasksAndInvalidate()
        if let issue = error ?? transferError {
            if let downloaded { try? FileManager.default.removeItem(at: downloaded) }
            waiter?.resume(throwing: issue)
        } else if let downloaded {
            waiter?.resume(returning: downloaded)
        } else { waiter?.resume(throwing: SourceError.noStream) }
        waiter = nil
    }
}
