// SPDX-License-Identifier: AGPL-3.0-only
import PDFKit
import SwiftUI

/// Wraps PDFKit's `PDFView` -- the real renderable, scrollable/zoomable
/// PDF component (`autoScales`/`displayMode` are its own built-in
/// behavior, no custom paging UI needed) -- as a `UIViewRepresentable` so
/// a picked PDF statement can be read directly inside `ReconcileView`'s
/// combined layout. First use of `PDFView` anywhere in this app;
/// `PDFDocument`/`PDFPage.string` text extraction (`PDFStatementReader.swift`)
/// was the only prior PDFKit use, and that's been removed along with the
/// line-parsing heuristic it fed.
struct PDFStatementPageView: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = document
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        guard uiView.document !== document else { return }
        uiView.document = document
    }
}
