import Foundation

@main struct Peer {
    static func main() throws {
        let account = try SyncAccount(readLine()!)
        let path = "/detail/100", episode = "/play/100/2/4"
        var library = SyncState()
        library.items[path] = SyncShow(title: "同步测试", star: 10, episodes: [
            episode: SyncPosition(name: "第4集", at: 20, position: 125000, duration: 1400000)
        ])
        if let data = readLine() {
            let remote = try account.open(Data(base64Encoded: data)!)
            library = library.merging(remote)
            let age = library.items[path]!
            precondition(age.episodes.isEmpty && age.star == 0 && age.unstar == 40)
            let sili = library.items["/voddetail/test/"]!
            precondition(sili.star > 0 && sili.episodes["/vodplay/test/3/7/"]?.position == 93500)
            print("Swift → Windows → Kotlin → Windows → Swift OK")
        } else {
            print(try account.seal(library).base64EncodedString())
        }
    }
}
