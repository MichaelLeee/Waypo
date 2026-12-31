// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WaypoModel",
    platforms: [.iOS(.v26), .macOS(.v26), .visionOS(.v26)],
    products: [.library(name: "WaypoModel", targets: ["WaypoModel"])],
    targets: [.target(name: "WaypoModel")]
)
