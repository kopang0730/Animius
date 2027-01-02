import Foundation

@main struct Peer {
    static func main() throws {
        let account = try SyncAccount(readLine()!)
        let path = "/detail/100", episode = "/play/100/2/4"
        var library = SyncState()
        library.items[path] = SyncShow(title: "同步测试", star: 10, episodes: [
            episode: SyncPosition(name: "第4集", at: 20, position: 125000, duration: 1400000)
        ])
        let extra = ["/GV12/": "/playGV12-2-7/", "/anime/12": "/watch/Ab_7", "/anime/mal/12": "/anime/mal/12/episode/%E7%AC%AC01%E9%9B%86(%E6%9A%82%E7%B9%81)"]
        for (key, ep) in extra {
            library.items[key] = SyncShow(title: "跨端测试", star: 10, episodes: [
                ep: SyncPosition(name: "07", at: 22, position: 96500, duration: 1400000)
            ])
        }
        precondition(library.partition(extended: true).items.count == 3)
        if let data = readLine() {
            let remote = try account.open(Data(base64Encoded: data)!)
            library = library.merging(remote)
            let age = library.items[path]!
            precondition(age.episodes.isEmpty && age.star == 0 && age.unstar == 40)
            let sili = library.items["/voddetail/test/"]!
            precondition(sili.star > 0 && sili.episodes["/vodplay/test/3/7/"]?.position == 93500)
            for (key, ep) in extra {
                let item = library.items[key]!
                precondition(item.star == 0 && item.unstar == 50 && item.episodes[ep]?.position == 33000)
            }
            print("5 sources Swift → Windows → Kotlin → Windows → Swift OK")
        } else {
            print(try account.seal(library).base64EncodedString())
        }
    }
}
