// swift-tools-version: 6.2
// SPDX-License-Identifier: AGPL-3.0-only
import PackageDescription

// Everything here builds and tests on Linux. The SwiftUI app is a target of the
// generated Xcode project, not of this package.
func library(_ name: String, _ dependencies: [Target.Dependency] = []) -> Target {
    .target(
        name: name,
        dependencies: dependencies,
        path: name,
        swiftSettings: [.swiftLanguageMode(.v6)]
    )
}

func tests(_ name: String) -> Target {
    .testTarget(
        name: "\(name)Tests",
        dependencies: [.byName(name: name), "SaldimaTestKit"],
        path: "\(name)Tests",
        swiftSettings: [.swiftLanguageMode(.v6)]
    )
}

let package = Package(
    name: "Saldima",
    platforms: [.iOS("27.0"), .macOS(.v15)],
    products: [
        .library(name: "SaldimaCore", targets: ["SaldimaCore"]),
        .library(name: "SaldimaBook", targets: ["SaldimaBook"]),
        .library(name: "SaldimaClient", targets: ["SaldimaClient"]),
        .library(name: "SaldimaPresentation", targets: ["SaldimaPresentation"]),
    ],
    targets: [
        .systemLibrary(name: "CSQLite", path: "Support/CSQLite", pkgConfig: "sqlite3", providers: [.apt(["libsqlite3-dev"])]),
        .systemLibrary(name: "CZlib", path: "Support/CZlib", pkgConfig: "zlib", providers: [.apt(["zlib1g-dev"])]),
        library("SaldimaCore"),
        library("SaldimaBook", ["SaldimaCore", "CSQLite", "CZlib"]),
        library("SaldimaClient", ["SaldimaCore"]),
        library("SaldimaPresentation", ["SaldimaCore", "SaldimaBook", "SaldimaClient"]),
        library("SaldimaTestKit", ["SaldimaCore", "SaldimaBook", "SaldimaClient", "SaldimaPresentation"]),
        tests("SaldimaCore"),
        tests("SaldimaBook"),
        tests("SaldimaClient"),
        tests("SaldimaPresentation"),
    ]
)
