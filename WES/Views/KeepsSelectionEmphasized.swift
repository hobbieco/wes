import SwiftUI

/// 표에서 포커스가 빠져도 선택한 줄을 강조색으로 둔다 (⌫·Return 같은 키가 그 줄에 적용되므로).
/// SwiftUI Table 에는 설정이 없어, 칸에서 줄 뷰를 찾아 강조가 꺼지면 다시 켠다
struct KeepsSelectionEmphasized: NSViewRepresentable {
    /// 표 스크롤에 쓰도록 찾은 표를 담아 둔다
    let table: TableBox

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.table = table
        return probe
    }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        private var observation: NSKeyValueObservation?
        var table: TableBox?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // 칸이 줄에 붙은 뒤에 찾는다
            DispatchQueue.main.async { [weak self] in self?.observeRow() }
        }

        private func observeRow() {
            observation = nil
            var view = superview
            while let current = view, !(current is NSTableRowView) { view = current.superview }
            guard let row = view as? NSTableRowView else { return }
            while let current = view, !(current is NSTableView) { view = current.superview }
            if let found = view as? NSTableView { table?.view = found }
            view = row
            observation = row.observe(\.isEmphasized, options: [.initial]) { row, _ in
                MainActor.assumeIsolated {
                    if !row.isEmphasized { row.isEmphasized = true }
                }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// SwiftUI 의 scrollTo 는 아직 그리지 않은 먼 줄로 못 갈 때가 있어, AppKit 표를 줄 번호로 옮긴다
final class TableBox {
    weak var view: NSTableView? {
        didSet { if view !== oldValue { observeScroll() } }
    }
    /// 위아래 스크롤을 함께 하는 표
    weak var partner: TableBox?
    private var scrollObserver: NSObjectProtocol?
    /// 맞은편을 따라 옮기는 중. 그 알림으로 맞은편을 다시 옮기지 않는다
    private var isFollowing = false

    private func observeScroll() {
        scrollObserver.map(NotificationCenter.default.removeObserver)
        guard let clip = view?.enclosingScrollView?.contentView else { return }
        // 새로 만든 표는 맞은편 위치에서 시작한다
        if let partner { follow(partner) }
        clip.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self { self.partner?.follow(self) }
                }
            }
    }

    /// 맨 위에 보이는 줄을 맞춘다. 표는 보여준 줄의 높이만 재서 두 표의 위치 값이 서로 다를 수 있다
    private func follow(_ other: TableBox) {
        guard !other.isFollowing, let source = other.view, let view,
              let sourceClip = source.enclosingScrollView?.contentView,
              let scroll = view.enclosingScrollView else { return }
        let clip = scroll.contentView
        // 머리글 아래의 첫 줄과, 그 줄에서 가려진 만큼
        let header = sourceClip.contentInsets.top
        let top = sourceClip.bounds.minY + header
        let row = source.row(at: NSPoint(x: source.bounds.midX, y: top))
        var y = sourceClip.bounds.minY
        if row >= 0, row < view.numberOfRows {
            y = view.rect(ofRow: row).minY + (top - source.rect(ofRow: row).minY) - header
        }
        guard abs(clip.bounds.minY - y) > 0.5 else { return }
        isFollowing = true
        defer { isFollowing = false }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scroll.reflectScrolledClipView(clip)
    }

    /// 칸 폭이 바뀐 뒤 보이는 줄의 높이를 다시 잰다
    func remeasure() {
        guard let view else { return }
        let rows = view.rows(in: view.visibleRect)
        view.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: rows.location..<NSMaxRange(rows)))
    }

    /// 줄 전체가 머리글에 가리지 않고 보이는지
    func shows(row: Int) -> Bool {
        guard let view, row >= 0, row < view.numberOfRows else { return false }
        var area = view.visibleRect
        let header = view.enclosingScrollView?.contentView.contentInsets.top ?? 0
        area.origin.y += header
        area.size.height -= header
        let rect = view.rect(ofRow: row)
        return rect.minY >= area.minY && rect.maxY <= area.maxY
    }

    /// centered 가 아니면 보이게만 한다
    func scroll(toRow row: Int, centered: Bool) {
        guard let view, row >= 0, row < view.numberOfRows else { return }
        guard centered else { return view.scrollRowToVisible(row) }
        // 가장자리를 거치지 않고 한 번에 가운데로
        let rect = view.rect(ofRow: row)
        view.scrollToVisible(rect.insetBy(dx: 0, dy: -max(view.visibleRect.height - rect.height, 0) / 2))
    }
}
