// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "pigeon",
    platforms: [.macOS("27.0")],
    dependencies: [
        // The checklists, the reader of agent-mail's store and the key registry belong to Vitals. The commit is pinned,
        // so nothing that happens there changes or stops a build here.
        .package(url: "https://github.com/ANcpLua/vitals.git", revision: "c31ae53c8379d322cee61c0a3102dc418221c527")
    ],
    targets: [
        .executableTarget(name: "pigeon", dependencies: [
            .product(name: "VitalsCore", package: "vitals"),
            .product(name: "VitalsKernel", package: "vitals"),
            .product(name: "VitalsClaude", package: "vitals"),
            .product(name: "VitalsMail", package: "vitals")
        ])
    ]
)
