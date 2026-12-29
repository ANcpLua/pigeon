// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "pigeon",
    platforms: [.macOS("27.0")],
    dependencies: [
        // The checklists, the reader of agent-mail's store and the key registry belong to Vitals. The commit is pinned,
        // so nothing that happens there changes or stops a build here.
        .package(url: "https://github.com/ANcpLua/vitals.git", revision: "15922b950e6bdc5b0999c05f99542a2cc95eb049")
    ],
    targets: [
        .executableTarget(name: "pigeon", dependencies: [
            .product(name: "VitalsCore", package: "vitals"),
            .product(name: "VitalsKernel", package: "vitals"),
            .product(name: "VitalsClaude", package: "vitals")
        ])
    ]
)
