// swift-tools-version: 6.2
// SPDX-License-Identifier: AGPL-3.0-only
//
// THROWAWAY EXPERIMENT -- not part of the shipped Saldima app.
//
// This is a deliberately standalone Swift package, separate from the main
// repo's Package.swift/project.yml, so it can never be accidentally linked
// into the Saldima app target. It exists only to answer one question: can
// Apple's on-device FoundationModels framework extract transactions from a
// bank/credit-card statement PDF meaningfully better than the regex
// heuristic this repo removed. See README.md in this directory for the
// full writeup and data provenance.
//
// macOS-only (FoundationModels, PDFKit and AppKit's PDF-drawing path are
// all Apple-only); there is no Linux target and this package is never
// built by the portable SaldimaCore CI job.
import PackageDescription

let package = Package(
    name: "FoundationModelsPdfExperiment",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "FoundationModelsPdfExperiment",
            path: "Sources/FoundationModelsPdfExperiment"
        )
    ]
)
