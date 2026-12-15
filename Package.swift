// swift-tools-version:6.0
// FOCUS METER — Swift Package.
//
// Xcode が無い環境（Command Line Tools のみ）でもビルドできるよう Swift Package として構成している。
// Xcode をインストールすれば、この Package.swift をそのまま Xcode で開いて開発できる。
import PackageDescription

let package = Package(
    name: "FocusMeter",
    defaultLocalization: "ja",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FocusMeter", targets: ["FocusMeterApp"]),
        .library(name: "FocusMeterCore", targets: ["FocusMeterCore"]),
    ],
    targets: [
        // UI に依存しないロジック（データモデル・永続化・セッション管理・分析計算）。テスト対象。
        .target(
            name: "FocusMeterCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // SwiftUI / AppKit による macOS アプリ本体。
        .executableTarget(
            name: "FocusMeterApp",
            dependencies: ["FocusMeterCore"]
        ),
        .testTarget(
            name: "FocusMeterCoreTests",
            dependencies: ["FocusMeterCore"]
        ),
    ]
)
