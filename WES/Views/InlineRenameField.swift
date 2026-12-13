import AppKit
import SwiftUI

/// 파일 목록 행의 이름 입력칸. Finder처럼 확장자를 뺀 부분을 골라 둔 채 시작한다.
/// Return이나 다른 곳을 누르면 확정, Esc는 취소 (onFinish(nil)).
/// SwiftUI TextField 는 긴 이름에서 커서를 따라 가로로 스크롤되지 않아 AppKit 입력칸을 쓴다
struct InlineRenameField: NSViewRepresentable {
    let item: FileItem
    let font: NSFont
    let onFinish: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeNSView(context: Context) -> NSTextField {
        let field = Field(string: item.name)
        field.stemLength = stemLength
        field.font = font
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.textColor = .textColor
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    /// 입력 중인 글자와 커서를 건드리지 않는다
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    /// 이름 길이와 상관없이 칸 너비에 맞춘다
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: nsView.intrinsicContentSize.height)
    }

    /// 처음 골라 둘 길이. 파일은 마지막 "." 앞까지, 폴더와 점으로 시작하는 이름은 전체
    private var stemLength: Int {
        let name = item.name
        guard !item.isDirectory, let dot = name.lastIndex(of: "."), dot > name.startIndex else {
            return name.utf16.count
        }
        return name[..<dot].utf16.count
    }

    private final class Field: NSTextField {
        var stemLength = 0
        private var hasFocused = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !hasFocused else { return }
            hasFocused = true
            // 표가 행을 다 놓은 다음에 포커스를 받는다
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, window.makeFirstResponder(self) else { return }
                currentEditor()?.selectedRange = NSRange(location: 0, length: stemLength)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onFinish: (String?) -> Void
        private var isFinished = false

        init(onFinish: @escaping (String?) -> Void) {
            self.onFinish = onFinish
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)): finish(control.stringValue)
            case #selector(NSResponder.cancelOperation(_:)): finish(nil)
            default: return false
            }
            return true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            finish(field.stringValue)
        }

        private func finish(_ result: String?) {
            guard !isFinished else { return }
            isFinished = true
            onFinish(result)
        }
    }
}
