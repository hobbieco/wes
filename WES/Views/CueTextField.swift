import AppKit
import SwiftUI

/// 표의 내용 입력칸. Return 이나 다른 곳을 누르면 확정, ⌥Return 은 줄바꿈, Esc 는 취소 (onFinish(nil))
struct CueTextField: View {
    private let original: String
    /// submitted 는 Return 으로 확정한 경우
    let onFinish: (_ text: String?, _ submitted: Bool) -> Void

    @State private var text: String
    @State private var isFinished = false
    @State private var hasFocused = false
    @FocusState private var isFocused: Bool

    init(text: String, onFinish: @escaping (_ text: String?, _ submitted: Bool) -> Void) {
        original = text
        self.onFinish = onFinish
        _text = State(initialValue: text)
    }

    var body: some View {
        TextField("Subtitle text", text: $text, axis: .vertical)
            .labelsHidden()
            // 표의 한 줄 제한을 풀어 여러 줄을 그대로 보여준다
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .focused($isFocused)
            .onSubmit {
                // 입력칸이 사라진 뒤에도 방향키·Return 이 표에 가게 한다
                let table = Self.editingTable()
                finish(text, submitted: true)
                if let table {
                    Task { table.window?.makeFirstResponder(table) }
                }
            }
            .onExitCommand { finish(nil) }
            .onChange(of: isFocused) { _, focused in
                if focused {
                    hasFocused = true
                } else if hasFocused {
                    finish(text)
                }
            }
            // 표 안의 입력칸은 SwiftUI 포커스로 잡히지 않아 직접 첫 응답자로 만든다
            .task {
                for _ in 0..<10 where !isFocused {
                    try? await Task.sleep(for: .milliseconds(30))
                    if Self.makeFirstResponder(fieldWith: original) { break }
                }
            }
    }

    /// 지금 입력칸이 든 표
    private static func editingTable() -> NSTableView? {
        var view = (NSApp.keyWindow?.firstResponder as? NSTextView)?.delegate as? NSView
        while let current = view, !(current is NSTableView) { view = current.superview }
        return view as? NSTableView
    }

    private static func makeFirstResponder(fieldWith value: String) -> Bool {
        guard let window = NSApp.keyWindow, let root = window.contentView else { return false }
        func find(_ view: NSView, inTable: Bool) -> NSTextField? {
            let inTable = inTable || view is NSTableView
            if inTable, let field = view as? NSTextField, field.isEditable, field.stringValue == value,
               !field.isHiddenOrHasHiddenAncestor {
                return field
            }
            return view.subviews.lazy.compactMap { find($0, inTable: inTable) }.first
        }
        guard let field = find(root, inTable: false) else { return false }
        return window.makeFirstResponder(field)
    }

    private func finish(_ result: String?, submitted: Bool = false) {
        guard !isFinished else { return }
        isFinished = true
        onFinish(result, submitted)
    }
}
