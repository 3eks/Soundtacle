// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Soundtacle",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Soundtacle",
            path: "Sources/Soundtacle"
        ),
        .testTarget(
            name: "SoundtacleTests",
            dependencies: ["Soundtacle"],
            path: "Tests/SoundtacleTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
