// SPDX-License-Identifier: AGPL-3.0-only
import PhotosUI
import SwiftUI
import VisionKit

enum PhotoSource: Identifiable {
    case camera, library
    var id: Self { self }
}

/// Asks where the photo of a receipt comes from. It only asks: a camera that hung
/// on a menu, in a toolbar or in a list, would go away together with it.
struct ReceiptPhotoMenu<Title: View>: View {
    @Binding var source: PhotoSource?
    @ViewBuilder let label: Title

    var body: some View {
        Menu {
            if VNDocumentCameraViewController.isSupported {
                Button("Scan with the camera", systemImage: "camera") { source = .camera }
            }
            Button("Choose a photo", systemImage: "photo") { source = .library }
        } label: {
            label
        }
    }
}

extension View {
    /// Shows the camera or the library over this whole screen, and hands over the
    /// photo with the lines that were read off it.
    func takesReceiptPhoto(
        from source: Binding<PhotoSource?>, use: @escaping (Data, [String]) -> Void
    ) -> some View {
        modifier(TakesReceiptPhoto(source: source, use: use))
    }
}

private struct TakesReceiptPhoto: ViewModifier {
    @Binding var source: PhotoSource?
    let use: (Data, [String]) -> Void
    @State private var pages: [UIImage] = []
    @State private var picked: PhotosPickerItem?
    @State private var isReading = false
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: shows(.camera)) {
                // Not before the camera is gone: what comes next may be a screen of its own.
                guard !pages.isEmpty else { return }
                let taken = pages
                pages = []
                Task { await read(taken) }
            } content: {
                DocumentCamera { found in
                    pages = found
                    source = nil
                }
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: shows(.library), selection: $picked, matching: .images)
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
            .overlay { if isReading { ProgressView("Reading the photo").padding().glassEffect() } }
            .disabled(isReading)
    }

    private func shows(_ wanted: PhotoSource) -> Binding<Bool> {
        Binding(get: { source == wanted }, set: { if !$0, source == wanted { source = nil } })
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
