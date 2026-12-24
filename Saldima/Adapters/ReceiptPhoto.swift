// SPDX-License-Identifier: AGPL-3.0-only
import UIKit
import Vision

import SaldimaPresentation

/// Gets a photo ready to send, and reads it. Both happen on the phone.
enum ReceiptPhoto {
    private static let longEdge: CGFloat = 2000

    /// One JPEG. The pages of a long receipt go below each other.
    @MainActor
    static func jpeg(from pages: [UIImage]) -> Data? {
        let width = pages.map(\.size.width).max() ?? 0
        guard width > 0 else { return nil }
        let heights = pages.map { $0.size.height * width / max($0.size.width, 1) }
        let height = heights.reduce(0, +)
        let scale = min(1, longEdge / max(width, height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: width * scale, height: height * scale)
        // Drawing it again also leaves out where and when it was taken.
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.7) { _ in
            var top: CGFloat = 0
            for (page, height) in zip(pages, heights) {
                page.draw(in: CGRect(x: 0, y: top * scale, width: width * scale, height: height * scale))
                top += height
            }
        }
    }

    /// The lines on it, from top to bottom. Empty when it cannot be read.
    static func lines(in jpeg: Data) async -> [String] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        // It would turn part numbers and shop names into words.
        request.usesLanguageCorrection = false
        let found = (try? await request.perform(on: jpeg)) ?? []
        return ReceiptText.lines(from: found.compactMap { piece in
            guard let text = piece.topCandidates(1).first?.string else { return nil }
            // Vision measures from the bottom.
            let box = piece.boundingBox.cgRect
            return TextPiece(text, left: box.minX, middle: 1 - box.midY, height: box.height)
        })
    }
}
