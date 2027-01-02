// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "Serein",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "Serein", targets: ["Serein"]),
    ],
    targets: [
        .target(name: "SereinEPUB", path: "EPUB"),
        .executableTarget(
            name: "Serein",
            dependencies: ["SereinEPUB"],
            path: ".",
            exclude: [
                ".build",
                ".git",
                ".tmp",
                "EPUB",
                "Tests",
                "AGENTS.md",
                "CLAUDE.md",
                "CHANGELOG.md",
                "LICENSE",
                "PROJECT.md",
                "TASKS.md",
                "Justfile",
                "README.md",
                "REVIEW.md",
                "Resources",
                "Scripts",
                "Website",
                "build",
                "docs",
                "wrangler.website.jsonc",
            ],
            sources: [
                "App",
                "Core",
                "UI",
                "Features",
            ]
        ),
        .testTarget(
            name: "SereinTests",
            dependencies: ["Serein", "SereinEPUB"],
            path: "Tests/SereinTests"
        ),
    ]
)
