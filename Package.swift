// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "bar-stream-chart-swift",
    platforms: [.macOS(.v13)],
    products: [.library(name: "BarStreamChart", targets: ["BarStreamChart"])],
    dependencies: [],
    targets: [
        .target(name: "BarStreamChart"),
        .testTarget(name: "BarStreamChartTests", dependencies: ["BarStreamChart"]),
    ]
)
