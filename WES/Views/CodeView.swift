import AppKit
import SwiftUI

/// 자막 원문. 선택한 자막의 부분을 칠하고, 화면 밖이면 가운데로 옮긴다
struct CodeView: NSViewRepresentable {
    let source: String
    let selection: NSRange?

    final class Coordinator {
        var shown: NSRange?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = CodeTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.drawsBackground = false
            text.textContainerInset = NSSize(width: UIMetrics.barPadding / 2, height: UIMetrics.barPadding)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? CodeTextView, let storage = text.textStorage else { return }
        let changed = text.string != source
        if changed {
            text.string = source
            text.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            text.textColor = .labelColor
        }
        let range = selection.flatMap { NSMaxRange($0) <= storage.length ? $0 : nil }
        guard changed || range != context.coordinator.shown else { return }
        context.coordinator.shown = range
        text.highlight = range
        guard let range else { return }
        // 처음 열 때는 뷰의 크기가 정해진 뒤에
        DispatchQueue.main.async { Self.reveal(range, in: text) }
    }

    private static func reveal(_ range: NSRange, in text: CodeTextView) {
        // 아래쪽까지 배치해야 뷰가 다 늘어나 가운데로 옮길 수 있다
        if let layout = text.layoutManager, let container = text.textContainer {
            layout.ensureLayout(for: container)
            text.sizeToFit()
        }
        guard let rect = text.lineRect(of: range) else { return }
        let visible = text.visibleRect
        if rect.minY >= visible.minY && rect.maxY <= visible.maxY { return }
        text.scrollToVisible(rect.insetBy(dx: 0, dy: -max(visible.height - rect.height, 0) / 2))
    }
}

/// 고른 부분의 줄을 글자 길이와 상관없이 전체 폭으로 칠한다
private final class CodeTextView: NSTextView {
    var highlight: NSRange? {
        didSet { needsDisplay = true }
    }

    /// 그 부분이 놓인 줄들. 폭은 뷰 전체
    func lineRect(of range: NSRange) -> NSRect? {
        guard NSMaxRange(range) <= (textStorage?.length ?? 0), let layout = layoutManager,
              let container = textContainer else { return nil }
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(range)))
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let text = layout.boundingRect(forGlyphRange: glyphs, in: container)
        return NSRect(x: 0, y: text.minY + textContainerOrigin.y, width: bounds.width, height: text.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let highlight, let rect = lineRect(of: highlight) {
            NSColor.selectedContentBackgroundColor.withAlphaComponent(0.4).setFill()
            rect.fill()
        }
        super.draw(dirtyRect)
    }
}
