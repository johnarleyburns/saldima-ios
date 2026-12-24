// SPDX-License-Identifier: AGPL-3.0-only
import PhotosUI
import SwiftUI
import VisionKit

/// Asks for a photo of a receipt, from the camera or the library, and hands it
/// over with the lines that were read off it.
struct ReceiptPhotoButton<Title: View>: View {
    let use: (Data, [String]) -> Void
    @ViewBuilder let label: Title
    @State private var scans = false
    @State private var picks = false
    @State private var picked: PhotosPickerItem?
    @State private var isReading = false
    @State private var failed = false

    var body: some View {
        Menu {
            if VNDocumentCameraViewController.isSupported {
                Button("Scan with the camera", systemImage: "camera") { scans = true }
            }
            Button("Choose a photo", systemImage: "photo") { picks = true }
        } label: {
            if isReading { ProgressView() } else { label }
        }
        .disabled(isReading)
        .fullScreenCover(isPresented: $scans) {
            DocumentCamera { pages in
                scans = false
                if !pages.isEmpty { Task { await read(pages) } }
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $picks, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                isReading = true
                let data = try? await item.loadTransferable(type: Data.self)
                await read(data.flatMap(UIImage.init).map { [$0] } ?? [])
            }
        }
        .alert("That photo could not be used", isPresented: $failed) {
            Button("OK") {}
        }
    }

    private func read(_ pages: [UIImage]) async {
        isReading = true
        defer { isReading = false }
        guard let jpeg = ReceiptPhoto.jpeg(from: pages) else { return failed = true }
        use(jpeg, await ReceiptPhoto.lines(in: jpeg))
    }
}

/// Apple's document scanner, which finds the edges by itself.
private struct DocumentCamera: UIViewControllerRepresentable {
    /// The pages, or none when it was called off.
    let done: ([UIImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_: VNDocumentCameraViewController, context _: Context) {}

    @MainActor
    final class Coordinator: NSObject, @MainActor VNDocumentCameraViewControllerDelegate {
        private let done: ([UIImage]) -> Void

        init(done: @escaping ([UIImage]) -> Void) { self.done = done }

        func documentCameraViewController(
            _: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan
        ) {
            done((0..<scan.pageCount).map(scan.imageOfPage))
        }

        func documentCameraViewControllerDidCancel(_: VNDocumentCameraViewController) { done([]) }

        func documentCameraViewController(_: VNDocumentCameraViewController, didFailWithError _: any Error) {
            done([])
        }
    }
}
