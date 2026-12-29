// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "EkycIOS",
    platforms: [
        .iOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(name: "EkycCore", targets: ["EkycCore"]),
        .library(name: "EkycSDK", targets: ["EkycSDK"]),
    ],
    targets: [
        .target(
            name: "EkycCore",
            path: "Sources/EkycCore"
        ),
        .target(
            name: "EkycSDK",
            dependencies: ["EkycCore"],
            path: "Sources/EkycSDK"
        ),
    ]
)
