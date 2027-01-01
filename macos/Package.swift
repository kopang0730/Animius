// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AnimiusMac",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Animius", targets: ["Animius"])],
    dependencies: [.package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.15.1")],
    targets: [
        .target(name: "AnimiusCore", dependencies: ["SwiftSoup"]),
        .executableTarget(name: "Animius", dependencies: ["AnimiusCore"]),
        .executableTarget(name: "AnimiusCheck", dependencies: ["AnimiusCore"])
    ]
)
