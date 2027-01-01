import Foundation
import AnimiusCore
import CryptoKit

enum UpdateChecks {
    private static let old = AppVersion("1.1.0")!
    private static let identifier = "com.kopang0730.Animius.FiltersQA"

    static func offline() throws {
        func release(_ version: String, _ arch: String = "arm64", draft: Bool = false, beta: Bool = false) -> String {
            let name = "Animius-\(version)-\(arch).zip"
            return """
            {"tag_name":"macos-v\(version)","draft":\(draft),"prerelease":\(beta),"assets":[
            {"name":"\(name)","size":100,"state":"uploaded"},{"name":"\(name).sig","size":89,"state":"uploaded"}]}
            """
        }
        let sample = [release("1.10.0"), release("2.0.0", draft: true), release("2.1.0", beta: true),
                      release("1.2.0"), release("9.9.9", "x86_64"), release("1.8.0-beta"), release("0.9.9")]
        let feed = Data(("[" + sample.joined(separator: ",") + "]").utf8)
        let result = try Release.latest(from: feed, newerThan: old, arch: "arm64")
        try check(result?.version.text == "1.10.0" && result?.url.host == "github.com" &&
                  (try Release.latest(from: feed, newerThan: result!.version, arch: "arm64")) == nil,
                  "newest stable Mac build only, numeric versions, no downgrades")
        let incomplete = Data(("[" + release("1.2.0").replacingOccurrences(of: ".zip.sig", with: ".apk") + "]").utf8)
        try check(try Release.latest(from: incomplete, newerThan: old, arch: "arm64") == nil &&
                  AppVersion("1.2.3/other") == nil, "ignore incomplete releases and malformed tags")
        let key = Curve25519.Signing.PrivateKey()
        let data = Data("isolated update fixture".utf8)
        let signature = try key.signature(for: data).base64EncodedData()
        let pub = key.publicKey.rawRepresentation.base64EncodedString()
        try Release.verify(data, signature: signature, key: pub)
        do {
            try Release.verify(data + Data([0]), signature: signature, key: pub)
            throw Failure("accepted modified archive")
        } catch UpdateFailure.signature { print("PASS reject modified archive") }
    }

    static func github() async throws {
        let data = try await UpdateDownload.fetch(Release.endpoint, limit: 4_000_000)
        let latest = try Release.latest(from: data, newerThan: old, arch: "arm64")
        print("PASS GitHub release feed", latest?.version.text ?? "no new Mac release")
    }

    /// All writes and atomic swap tests are scoped to a fresh directory containing only disposable clones.
    static func exercise(app: URL, directory: URL) async throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: directory.path) else { throw Failure("fixture must use a new path") }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = Curve25519.Signing.PrivateKey()
        let pub = key.publicKey.rawRepresentation.base64EncodedString()
        func run(_ tool: String, _ args: [String]) throws {
            let process = Process()
            process.executableURL = URL(filePath: tool)
            process.arguments = args
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 { throw Failure(tool + " failed") }
        }
        func copy(_ folder: String, version: String) throws -> URL {
            let output = directory.appending(path: folder + "/Animius.app")
            try run("/usr/bin/ditto", ["--noextattr", "--norsrc", app.path, output.path])
            let file = output.appending(path: "Contents/Info.plist")
            var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as! [String: Any]
            info["CFBundleIdentifier"] = identifier
            info["CFBundleShortVersionString"] = version
            info["SUPublicEDKey"] = pub
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: file)
            try run("/usr/bin/codesign", ["--force", "--sign", "-", output.path])
            return output
        }
        let target = try copy("installed", version: old.text)
        let new = try copy("new", version: "1.1.1")
        #if arch(arm64)
        let name = "Animius-1.1.1-arm64.zip"
        #else
        let name = "Animius-1.1.1-x86_64.zip"
        #endif
        let zip = directory.appending(path: name)
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", new.path, zip.path])
        let data = try Data(contentsOf: zip)
        let signature = try key.signature(for: data).base64EncodedData()
        try signature.write(to: zip.appendingPathExtension("sig"))
        let feed = Data("""
        [{"tag_name":"macos-v1.1.1","prerelease":false,"draft":false,"assets":[
        {"state":"uploaded","size":\(data.count),"name":"\(name)"},
        {"state":"uploaded","size":\(signature.count),"name":"\(name).sig"}]}]
        """.utf8)
        try feed.write(to: directory.appending(path: "releases.json"))
        let cache = directory.appending(path: "cache")
        let before = try Data(contentsOf: target.appending(path: "Contents/Info.plist"))
        let download = try await UpdateDownload.check(installed: old, key: pub, cache: cache) { url, _ in
            if url == Release.endpoint { return feed }
            return try Data(contentsOf: directory.appending(path: url.lastPathComponent))
        }
        let cached = try await UpdateDownload.check(installed: old, key: pub, cache: cache) { url, _ in
            if url == Release.endpoint { return feed }
            guard url.pathExtension == "sig" else { throw Failure("unnecessary download") }
            return signature
        }
        guard let download, let cached else { throw Failure("missing update") }
        try check(try download.archive == cached.archive && Data(contentsOf: target.appending(path: "Contents/Info.plist")) == before,
                  "background download and cache leave installed app untouched")
        func stage() throws -> Installation {
            try Installation(download, target: target, current: old, identifier: identifier, key: pub)
        }
        let attempt = try stage()
        do {
            try await attempt.install { _ in throw Failure("simulated launch failure") }
            throw Failure("launch failure ignored")
        } catch UpdateFailure.launch {
            try check(try Data(contentsOf: target.appending(path: "Contents/Info.plist")) == before, "failed launch restores 1.1.0")
        }
        let confirmed = try stage()
        try await confirmed.install { url in
            try check(try Data(contentsOf: url.appending(path: "Contents/Info.plist")) ==
                      Data(contentsOf: new.appending(path: "Contents/Info.plist")), "confirmed update replaces 1.1.0 with 1.1.1")
        }
        _ = try copy("ui", version: old.text)
    }
}
