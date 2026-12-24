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
        .library(name: "SaldimaClient", targets: ["SaldimaClient"]),
        .library(name: "SaldimaPresentation", targets: ["SaldimaPresentation"]),
    ],
    targets: [
        library("SaldimaCore"),
        library("SaldimaClient", ["SaldimaCore"]),
        library("SaldimaPresentation", ["SaldimaCore", "SaldimaClient"]),
        library("SaldimaTestKit", ["SaldimaCore", "SaldimaClient"]),
        tests("SaldimaCore"),
        tests("SaldimaClient"),
        tests("SaldimaPresentation"),
    ]
)
