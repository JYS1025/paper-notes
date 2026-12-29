// swift-tools-version:6.1
import PackageDescription

let package = Package(
  name: "PaperKit",
  platforms: [.macOS(.v15), .iOS(.v18)],
  products: [.library(name: "PaperKit", targets: ["PaperKit"])],
  dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0")],
  targets: [
    .target(name: "PaperKit", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
    .testTarget(name: "PaperKitTests", dependencies: ["PaperKit"]),
  ]
)
