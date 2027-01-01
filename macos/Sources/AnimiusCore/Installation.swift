import Foundation
import Darwin

/// Notification and caching never call this type. The UI must obtain affirmative consent first.
package struct Installation: Sendable {
    package let target: URL
    package let replacement: URL
    private let folder: URL
    private let identifier: String
    private let key: String
    private let oldVersion: AppVersion
    private let newVersion: AppVersion

    package init(_ update: UpdateDownload, target: URL, current: AppVersion, identifier: String, key: String) throws {
        try Release.verify(update.archive, signature: update.signature, key: key)
        let manager = FileManager.default
        let parent = target.deletingLastPathComponent()
        guard target.pathExtension == "app", !target.path.contains("/AppTranslocation/"),
              try target.resourceValues(forKeys: [.volumeIsReadOnlyKey, .isSymbolicLinkKey]).volumeIsReadOnly != true,
              try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              manager.isWritableFile(atPath: parent.path) else { throw UpdateFailure.readOnly }
        guard update.version > current else { throw UpdateFailure.incompatible }
        self.target = target
        self.identifier = identifier
        self.key = key
        self.oldVersion = current
        self.newVersion = update.version
        folder = parent.appending(path: ".animius-update-\(UUID())", directoryHint: .isDirectory)
        replacement = folder.appending(path: "Animius.app", directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let zip = folder.appending(path: "update.zip")
            try update.archive.write(to: zip, options: .withoutOverwriting)
            try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
            try validate()
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw UpdateFailure.incompatible }
    }

    private func matches(_ app: URL, _ version: AppVersion) throws -> Bool {
        // Read the actual disk contents. Bundle caches can still describe a previous installation.
        let file = app.appending(path: "Contents/Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]
        if let minimum = plist?["LSMinimumSystemVersion"] as? String {
            let parts = minimum.split(separator: ".").compactMap { Int($0) }
            guard (1...3).contains(parts.count) else { return false }
            let required = OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts.count > 1 ? parts[1] : 0,
                                                  patchVersion: parts.count > 2 ? parts[2] : 0)
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(required) else { return false }
        }
        return plist?["CFBundleIdentifier"] as? String == identifier &&
            plist?["CFBundleExecutable"] as? String == "Animius" &&
            plist?["CFBundleShortVersionString"] as? String == version.text &&
            plist?["SUPublicEDKey"] as? String == key &&
            FileManager.default.isExecutableFile(atPath: app.appending(path: "Contents/MacOS/Animius").path)
    }

    private func validate() throws {
        guard try matches(target, oldVersion) else { throw UpdateFailure.changed }
        guard try replacement.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              try matches(replacement, newVersion) else { throw UpdateFailure.incompatible }
        try Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", replacement.path])
    }

    private func swap() throws {
        // Same-volume atomic exchange leaves the original bundle available for rollback.
        if renamex_np(target.path, replacement.path, UInt32(RENAME_SWAP)) != 0 {
            throw UpdateFailure.readOnly
        }
    }

    package func install(launch: @Sendable (URL) async throws -> Void) async throws {
        do {
            try validate()
            try swap()
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        do {
            try await launch(target)
        } catch {
            do { try swap() } catch { throw UpdateFailure.recovery(replacement.path) }
            try? FileManager.default.removeItem(at: folder)
            throw UpdateFailure.launch
        }
        // Only discard the staging directory once the replacement has launched.
        try? FileManager.default.removeItem(at: folder)
    }
}
