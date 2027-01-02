import Foundation
import AnimiusCore
import CryptoKit
import Security

@MainActor
enum SyncChecks {
    private static let show = Show(id: "/voddetail/SyncTest/", title: "跨端测试", poster: nil)
    private static let ep = Episode(id: "/vodplay/SyncTest/2/5/", name: "第05集")

    static func offline(_ directory: URL) throws {
        let a = Library(directory: directory.appending(path: "mac"))
        let b = Library(directory: directory.appending(path: "peer"))
        a.toggleFavorite(show)
        a.record(show, episode: ep, position: 128.45, duration: 1380)
        let before = try a.snapshot()
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
        let account = try SyncAccount("animius1:example.org:" + key)
        let encrypted = try account.seal(before)
        try b.apply(account.open(encrypted))
        try check(b.favorites.count == 1 && b.history.first?.latest?.resume == 128.45, "pair, exact line and millisecond position")
        var changed = encrypted
        changed[changed.startIndex] ^= 1
        try check((try? account.open(changed)) == nil, "unreadable sync data is never imported")
        let offline = Show(id: "/detail/123", title: "保留本机收藏", poster: nil)
        b.toggleFavorite(offline)
        var newer = before
        newer.items[show.id]?.episodes[ep.id]?.position = 61234
        newer.items[show.id]?.episodes[ep.id]?.at += 50
        try b.apply(newer)
        try b.apply(before)
        try check(b.favorites.count == 2 && b.history.first?.latest?.resume == 61.234,
                  "newer rewind wins and a local edit survives an in-flight pull")
        var deleted = before
        let later = Int64(Date.now.timeIntervalSince1970 * 1000) + 200
        deleted.items[show.id]?.cleared = later
        deleted.items[show.id]?.unstar = later
        try b.apply(deleted)
        let restored = Library(directory: directory.appending(path: "peer"))
        try restored.apply(before)
        try check(restored.history.isEmpty && restored.favorites.map(\.id) == [offline.id],
                  "deletions survive offline restart, old device cannot restore removed entries")
    }

    /// Opt-in integration test. Never read, replace, or delete the owner's real item.
    static func keychain() throws {
        let service = "com.kopang0730.Animius.test." + UUID().uuidString
        let store = PairingKeychain(service: service)
        let identity: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "owner"]
        defer { SecItemDelete(identity as CFDictionary) }
        do {
            _ = try store.read()
            throw Failure("new user should have no pairing")
        } catch PairingKeychainError.missing { print("PASS new Mac has an explicit missing-code state") }
        func account() throws -> SyncAccount {
            let bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            return try SyncAccount("animius1:example.org:" + bytes.base64EncodedString())
        }
        let a = try account()
        try store.save(a)
        try store.save(a)
        try check(try store.read().code == a.code, "import, reread and repeat pairing on a new Mac")
        do {
            try store.save(account())
            throw Failure("different pairing overwrote existing account")
        } catch PairingKeychainError.conflict {
            try check(try store.read().code == a.code, "a different code cannot overwrite the saved pairing")
        }
    }

    /// Accepts a disposable test account only, never the user's library or Keychain item.
    static func peer(_ mode: String, directory: URL) async throws {
        let account = try SyncAccount(readLine() ?? "")
        let library = Library(directory: directory.appending(path: "roundtrip"))
        if mode == "verify" {
            try await account.verifyPairing()
            print("PASS Mac verified pairing without writing a library")
        } else if mode == "send" {
            library.toggleFavorite(show)
            library.record(show, episode: ep, position: 128.45, duration: 1380)
            let result = try await account.exchange(library.snapshot(), extended: false)
            try check(result.items[show.id]?.episodes[ep.id]?.position == 128450, "Mac uploaded fixture")
        } else if mode == "receive" {
            let result = try await account.exchange(SyncState(), extended: false)
            try library.apply(result)
            let last = library.history.first?.latest
            try check(library.favorites.map(\.id) == ["/detail/123"] && last?.episode.id == ep.id &&
                      last?.resume == 61.234, "Mac received Android rewind, favorite and unfavorite")
        } else { throw Failure("Invalid sync test mode") }
    }
}
