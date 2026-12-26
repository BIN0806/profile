// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Profile",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "profile-probe", targets: ["ProfileProbe"])],
    targets: [
        .executableTarget(name: "ProfileProbe"),
        .testTarget(name: "ProfileProbeTests", dependencies: ["ProfileProbe"])
    ]
)
