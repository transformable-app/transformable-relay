// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "RelayCore", platforms: [.macOS(.v13)], products: [], targets: [
    .target(name: "RelayCore", path: "ios", exclude: ["Relay", "Relay.xcodeproj", "RelayBroadcast/Info.plist", "RelayBroadcast/Relay.entitlements", "RelayBroadcast/SampleHandler.swift", "Shared/RelaySession.swift", "Podfile", "Podfile.lock", "Pods", "Relay.xcworkspace", "build"], sources: ["Shared/HLSPlaylist.swift", "Shared/HTTPResponse.swift", "RelayBroadcast/ScreenEncoder.swift", "RelayBroadcast/HLSServer.swift"]),
    .testTarget(name: "RelayCoreTests", dependencies: ["RelayCore"], path: "native-tests")
])
