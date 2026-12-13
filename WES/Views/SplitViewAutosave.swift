import AppKit
import SwiftUI

/// SwiftUI의 HSplitView·VSplitView는 경계 위치를 기억하지 않아서, 감싼 NSSplitView의 저장 기능을 켠다
struct SplitViewAutosave: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView { AutosaveView(name: name) }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class AutosaveView: NSView {
        let name: String

        init(name: String) {
            self.name = name
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                var view = self.superview
                while let current = view, !(current is NSSplitView) { view = current.superview }
                (view as? NSSplitView)?.autosaveName = self.name
            }
        }
    }
}
