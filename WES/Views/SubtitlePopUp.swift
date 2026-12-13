import AppKit
import SwiftUI

/// 자막 드롭다운. 저장 전이면 파일명 앞에 점(새 자막은 하늘색, 고친 자막은 주황).
/// macOS 27 은 메뉴의 그림을 숨기는데 Picker 로는 보이게 할 수 없어 AppKit 버튼을 쓴다
struct SubtitlePopUp: NSViewRepresentable {
    let items: [(source: CompareSource, state: CueState)]
    let selection: CompareSource?
    var label = "Subtitle"
    let select: (CompareSource) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose)
        button.refusesFirstResponder = true
        button.cell?.lineBreakMode = .byTruncatingMiddle
        button.setAccessibilityLabel(label)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.select = select
        button.removeAllItems()
        for (source, state) in items {
            // addItem(withTitle:) 은 같은 이름의 항목을 지우므로 메뉴에 직접 넣는다
            let item = NSMenuItem(title: source.title, action: nil, keyEquivalent: "")
            item.representedObject = source
            item.image = Self.dot(state)
            item.preferredImageVisibility = .visible
            button.menu?.addItem(item)
        }
        button.select(button.itemArray.first { $0.representedObject as? CompareSource == selection })
    }

    /// 남는 폭을 채운다
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.fittingSize.width, height: nsView.fittingSize.height)
    }

    private static func dot(_ state: CueState) -> NSImage? {
        guard state != .saved else { return nil }
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(state.color).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).fill()
            return true
        }
        image.accessibilityDescription = state == .new ? "New, not saved" : "Modified, not saved"
        return image
    }

    final class Coordinator: NSObject {
        var select: (CompareSource) -> Void = { _ in }

        @objc func choose(_ button: NSPopUpButton) {
            if let source = button.selectedItem?.representedObject as? CompareSource { select(source) }
        }
    }
}
