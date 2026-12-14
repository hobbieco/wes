import SwiftUI

struct SubtitlePane: View {
    @Environment(AppModel.self) private var model
    /// 왼쪽(보는 자막) 표와 비교 표. 스크롤은 함께 움직인다
    @State private var tableBox = TableBox()
    @State private var otherBox = TableBox()
    @AppStorage(SubtitleListPosition.key) private var listPosition = SubtitleListPosition.bottom
    @AppStorage(EditorLayout.showsVideoKey) private var showsVideo = true
    @AppStorage("showsVideoPanel") private var showsPanel = true
    @State private var paneWidth: CGFloat = 1040
    /// 입력칸의 높이. 입력칸은 줄을 접어 높아지므로 맞은편 줄도 같게 한다
    @State private var editorHeight: CGFloat = 0
    @State private var dragStartSplit: CGFloat?
    /// 비교 중 왼쪽 표의 비율
    @AppStorage("compareSplit") private var splitRatio = 0.5

    private enum Side {
        case current, other
    }

    private var layout: EditorLayout {
        EditorLayout(model, position: listPosition, showsVideo: showsVideo, showsPanel: showsPanel)
    }

    private var rows: [CompareRow] {
        layout.isComparing ? CompareRow.pair(model.tableCues, model.comparedCues)
            : model.tableCues.map { CompareRow(cue: $0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                currentBar
                    .frame(width: layout.isComparing ? splitX : nil)
                // 비교 자막은 항상 오른쪽. 드롭다운이 Compare 버튼 바로 뒤에 온다
                if layout.isComparing { compareBar }
            }
            Divider()
            ZStack {
                // 코드 보기에서 돌아올 때 스크롤 위치가 남도록 표는 두고 가린다
                cueTables
                    .opacity(model.showsCode ? 0 : 1)
                    .disabled(model.showsCode)
                    .accessibilityHidden(model.showsCode)
                if model.showsCode { codeView }
            }
        }
        // 가려진 표가 방향키를 받지 않게 한다
        .onChange(of: model.showsCode) { _, shows in
            if shows { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { paneWidth = $0 }
    }

    private var currentBar: some View {
        Bar {
            Toggle("Show Code", systemImage: "chevron.left.forwardslash.chevron.right",
                   isOn: Bindable(model).showsCode)
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .disabled(model.subtitleTabs.isEmpty)
                .help("Show Code (⌥⌘U)")
            if model.subtitleTabs.isEmpty {
                Text("No Subtitle").foregroundStyle(.secondary)
            } else {
                subtitleChooser
            }
        }
    }

    private var compareBar: some View {
        Bar {
            SubtitlePopUp(items: popUpItems, selection: model.compareSource, label: "Compare With") {
                model.compareSource = $0
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var popUpItems: [(source: CompareSource, state: CueState)] {
        model.subtitleChoices.map { ($0, model.state(ofSubtitle: $0.url)) }
    }

    /// 비교 중이면 표 두 개. 줄은 같은 목록이라 선택도 같고, 짝이 없는 쪽은 빈 줄이 된다
    private var cueTables: some View {
        let rows = rows
        return HStack(spacing: 0) {
            configured(Table(of: CompareRow.self, selection: selection) {
                currentColumns
            } rows: {
                ForEach(rows) { TableRow($0) }
            }, side: .current)
            // 비교 중에는 오른쪽 표의 스크롤 막대만 둔다
            .scrollIndicators(layout.isComparing ? .never : .automatic)
            .frame(width: layout.isComparing ? splitX : nil)
            if layout.isComparing {
                splitHandle
                configured(Table(of: CompareRow.self, selection: selection) {
                    otherColumns
                } rows: {
                    ForEach(rows) { TableRow($0) }
                }, side: .other)
                // 경계를 끄는 동안 칸 폭이 한 박자 늦게 줄어 가로 스크롤 막대가 깜빡인다
                .scrollIndicators(.never, axes: .horizontal)
            }
        }
        // 맞은편 줄에 입력칸 높이가 놓인 뒤에 줄 높이를 다시 잰다
        .onChange(of: model.editingCue == nil ? 0 : editorHeight) {
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                tableBox.remeasure()
                otherBox.remeasure()
            }
        }
        .onAppear {
            tableBox.partner = otherBox
            otherBox.partner = tableBox
        }
        // 막대를 잡을 때와 놓을 때 그 줄이 보이게 한다
        .onChange(of: model.draft?.id) { old, new in
            if let id = new ?? old { reveal(rowID(of: id), centered: true) }
        }
        // Return 으로 편집에 들어갈 때 줄이 화면 밖이면 입력칸이 만들어지지 않는다
        .onChange(of: model.editingCue) { _, id in
            if let id { reveal(rowID(of: id), centered: false) }
        }
        // 고른 줄이 화면 밖이면 보이게 한다. 점프·되돌리기는 가운데에 두고,
        // 재생 따라가기는 줄이 보이면 그대로 두고 벗어났을 때만 가운데로 옮긴다.
        // 선택과 점프를 한 번에 받아야 가장자리를 거쳐 두 번 움직이지 않는다
        .onChange(of: Selected(id: model.selectedCue ?? model.otherSelection, reveals: model.revealCount)) { old, new in
            guard let id = new.id.map({ rowID(of: $0) }) else { return }
            let jumped = new.reveals != old.reveals
            if !jumped, model.playback.isPlaying,
               let row = rows.firstIndex(where: { $0.id == id }), tableBox.shows(row: row) { return }
            reveal(id, centered: jumped || model.playback.isPlaying)
        }
        // 자막을 바꾸면 맨 위부터 보여준다
        .id(model.subtitle)
    }

    private var splitHandle: some View {
        SplitHandle {
            let start = dragStartSplit ?? splitX
            dragStartSplit = start
            dragDivider(to: start + $0)
        } onEnded: {
            dragStartSplit = nil
        }
    }

    /// 비교 중이면 표처럼 좌우로 나눠 두 파일을 보여준다
    private var codeView: some View {
        HStack(spacing: 0) {
            CodeView(source: model.subtitleSource, selection: model.codeSelection(other: false))
                .frame(width: layout.isComparing ? splitX : nil)
            if layout.isComparing {
                splitHandle
                CodeView(source: model.comparedSource, selection: model.codeSelection(other: true))
            }
        }
    }

    private var selection: Binding<SubtitleCue.ID?> {
        Binding(get: { model.selectedCue ?? model.otherSelection }, set: { select(row: $0) })
    }

    private func configured(_ table: some View, side: Side) -> some View {
        table
            // 더블클릭(Return)하면 내용을 고친다. 태그도 같이 보인다
            .contextMenu(forSelectionType: SubtitleCue.ID.self) { ids in
                if ids.count == 1, let id = ids.first, id < CompareRow.otherOnlyID {
                    SwapButtons(model: model, row: id)
                }
            } primaryAction: { ids in
                guard let id = ids.first else { return }
                if side == .other {
                    if let other = rows.first(where: { $0.id == id })?.other { model.editOtherText(of: other.id) }
                } else {
                    model.editText(of: id)
                }
            }
    }

    /// 비교 자막의 줄 번호(otherOnlyID 를 더한 것)가 든 행
    private func rowID(of id: Int) -> Int {
        guard id >= CompareRow.otherOnlyID else { return id }
        return rows.first { $0.other?.id == id - CompareRow.otherOnlyID }?.id ?? id
    }

    private func select(row id: Int?) {
        if let id, id >= CompareRow.otherOnlyID, let other = rows.first(where: { $0.id == id })?.other {
            model.seek(toOther: other)
            model.otherSelection = id
        } else {
            model.otherSelection = nil
            model.selectInTable(id)
        }
    }

    // 표시 칸: 마커 구간, 상태(편집 중·저장 전), 여러 줄
    @TableColumnBuilder<CompareRow, Never>
    private var currentColumns: some TableColumnContent<CompareRow, Never> {
        TableColumn("") { (row: CompareRow) in
            HStack(spacing: 4) {
                Group {
                    if let cue = row.cue {
                        if model.draft?.id == cue.id {
                            Image(systemName: "pencil").foregroundStyle(.red).help("Editing")
                        } else if model.state(of: cue) != .saved {
                            Image(systemName: "circle.fill").imageScale(.small)
                                .foregroundStyle(model.state(of: cue).color)
                                .help(model.state(of: cue) == .new ? "New, not saved" : "Modified, not saved")
                        }
                    }
                }
                .frame(width: 16)
                if row.cue?.text.contains("\n") == true {
                    Image(systemName: "text.alignleft").foregroundStyle(.secondary).help("Multiple lines")
                }
            }
            .topAligned()
            .background(KeepsSelectionEmphasized(table: tableBox))
            .frame(maxWidth: .infinity, alignment: .leading)
            .deletionLines(row.cue, in: model.visibleCues, deletions: model.deletions)
            // 줄 배경 왼쪽의 여백에 긋는다
            .overlay(alignment: .leading) {
                if let cue = row.cue { rangeLine(rangeParts(of: cue)) }
            }
        }
        .width(36)
        TableColumn("Start") { (row: CompareRow) in
            let start = row.cue.map { draft(of: $0)?.start ?? $0.start }
            timeCell(start, missing: row.cue == nil, differs: differs(row, \.start))
        }
        .width(85)
        TableColumn("End") { (row: CompareRow) in
            let end = row.cue.flatMap { cue in draft(of: cue).map(\.end) ?? cue.end }
            timeCell(end, missing: row.cue == nil, differs: differs(row, \.end))
        }
        .width(85)
        TableColumn("Text") { (row: CompareRow) in
            rowSized(row, side: .current) {
                if let cue = row.cue {
                    if model.editingCue == cue.id {
                        CueTextField(text: cue.markup) {
                            model.finishEditing($0, advances: $1)
                        }
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { editorHeight = $0 }
                    } else {
                        textCell(cue)
                    }
                } else {
                    missingCell
                }
            }
        }
        TableColumn("Duration") { (row: CompareRow) in
            durationCell(row.cue.flatMap { duration(of: $0, draft: draft(of: $0)) })
        }
        .width(70)
    }

    /// 비교 자막은 글자만 고친다
    @TableColumnBuilder<CompareRow, Never>
    private var otherColumns: some TableColumnContent<CompareRow, Never> {
        TableColumn("Start") { (row: CompareRow) in
            let start = row.other.map { otherDraft(of: $0)?.start ?? $0.start }
            timeCell(start, missing: row.other == nil, differs: differs(row, \.start))
                .background(KeepsSelectionEmphasized(table: otherBox))
                .frame(maxWidth: .infinity, alignment: .leading)
                .deletionLines(row.other, in: model.comparedCues, deletions: model.comparedDeletions)
        }
        .width(85)
        TableColumn("End") { (row: CompareRow) in
            let end = row.other.flatMap { cue in otherDraft(of: cue).map(\.end) ?? cue.end }
            timeCell(end, missing: row.other == nil, differs: differs(row, \.end))
        }
        .width(85)
        TableColumn("Text") { (row: CompareRow) in
            rowSized(row, side: .other) {
                if let other = row.other {
                    if model.editingCue == CompareRow.otherOnlyID + other.id {
                        CueTextField(text: other.markup) { text, _ in model.finishEditing(text) }
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { editorHeight = $0 }
                    } else {
                        otherTextCell(other)
                    }
                } else {
                    missingCell
                }
            }
        }
        TableColumn("Duration") { (row: CompareRow) in
            if let other = row.other {
                durationCell(duration(of: other, draft: otherDraft(of: other)))
            } else {
                missingCell.topAligned()
            }
        }
        .width(70)
    }

    /// 좌우 표의 경계. 구분선을 끌어 정한 비율이고, 좁아서 양쪽 최소 폭이 안 나오면 반반
    private var splitX: CGFloat {
        splitRange.map { min(max(paneWidth * splitRatio, $0.lowerBound), $0.upperBound) } ?? paneWidth / 2
    }

    /// 양쪽 Text 칸이 100 이상 남는 경계의 범위
    private var splitRange: ClosedRange<CGFloat>? {
        let upper = paneWidth - Self.minRightWidth
        return upper > Self.minLeftWidth ? Self.minLeftWidth...upper : nil
    }

    private func dragDivider(to x: CGFloat) {
        guard let range = splitRange else { return }
        // 가운데 근처에 놓으면 반반
        splitRatio = abs(x - paneWidth / 2) < 8 ? 0.5 : min(max(x, range.lowerBound), range.upperBound) / paneWidth
    }

    private static let minLeftWidth: CGFloat = 460
    private static let minRightWidth: CGFloat = 430

    /// 맞은편 글자를 폭 0 으로 함께 놓아 두 표의 줄 높이를 같게 한다. 줄바꿈이 없어 높이는 폭과 상관없다
    private func rowSized(_ row: CompareRow, side: Side, @ViewBuilder content: () -> some View) -> some View {
        let opposite: Side = side == .current ? .other : .current
        return HStack(alignment: .top, spacing: 0) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
            if layout.isComparing {
                Group {
                    if side == .current {
                        if let other = row.other { otherTextCell(other) }
                    } else if let cue = row.cue {
                        textCell(cue)
                    }
                }
                .fixedSize()
                .frame(width: 0, alignment: .leading)
                .hidden()
                .accessibilityHidden(true)
            }
        }
        .frame(minHeight: isEditing(row, side: opposite) ? editorHeight : nil, alignment: .top)
        .topAligned()
    }

    private func isEditing(_ row: CompareRow, side: Side) -> Bool {
        let id = side == .current ? row.cue?.id : row.other.map { CompareRow.otherOnlyID + $0.id }
        return id != nil && model.editingCue == id
    }

    /// 저장 전인 줄은 글자 앞에 점
    private func otherTextCell(_ other: SubtitleCue) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if model.state(ofOther: other) != .saved {
                Image(systemName: "circle.fill").imageScale(.small)
                    .foregroundStyle(model.state(ofOther: other).color)
            }
            textCell(other)
        }
    }

    /// 초 단위 길이. 끝이 없으면 비운다
    private func durationCell(_ duration: Int?) -> some View {
        Text(duration.map { String(format: "%.3f", Double($0) / 1000) } ?? "")
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .trailing)
            .topAligned()
    }

    private func otherDraft(of cue: SubtitleCue) -> CueDraft? {
        draft(of: CompareRow.otherOnlyID + cue.id)
    }

    /// 비교 중에 짝의 시간이 다른지
    private func differs(_ row: CompareRow, _ time: KeyPath<SubtitleCue, Int>) -> Bool {
        layout.isComparing && row.cue.flatMap { cue in
            row.other.map { CompareRow.differs(cue[keyPath: time], $0[keyPath: time]) }
        } == true
    }

    private func differs(_ row: CompareRow, _ time: KeyPath<SubtitleCue, Int?>) -> Bool {
        layout.isComparing && row.cue.flatMap { cue in
            row.other.map { CompareRow.differs(cue[keyPath: time], $0[keyPath: time]) }
        } == true
    }

    /// 다른 시간은 노랑, 짝이 없는 쪽은 회색
    @ViewBuilder
    private func timeCell(_ time: Int?, missing: Bool, differs: Bool) -> some View {
        if missing {
            missingCell.topAligned()
        } else {
            Text(time.map { SubtitleCue.clock($0) } ?? "").monospacedDigit()
                .background(differs ? Color.yellow.opacity(0.35) : .clear)
                .topAligned()
        }
    }

    /// 파일의 줄만 나눠 보여주고 긴 줄은 … 로 자른다. 화면의 줄 수가 파일의 줄 수와 같다
    private func textCell(_ cue: SubtitleCue) -> some View {
        let lines = (model.showsTags ? cue.markup : cue.text)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line.isEmpty ? " " : String(line)).lineLimit(1)
            }
        }
    }

    private var missingCell: some View {
        RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.15))
            .frame(maxWidth: .infinity, minHeight: 16)
    }

    private struct Selected: Equatable {
        let id: SubtitleCue.ID?
        let reveals: Int
    }

    private func reveal(_ id: SubtitleCue.ID, centered: Bool) {
        let scroll = {
            guard let row = rows.firstIndex(where: { $0.id == id }) else { return }
            tableBox.scroll(toRow: row, centered: centered)
        }
        // 방금 바뀐 줄이 표에 들어간 뒤에 옮기고, 줄 높이를 잰 뒤 한 번 더 맞춘다
        // 지금 한 번 옮겨야 선택 표시와 함께 움직인다
        scroll()
        Task {
            scroll()
            try? await Task.sleep(for: .milliseconds(150))
            scroll()
        }
    }

    /// 밀리초. 파형에서 끄는 중에는 바뀌는 값
    private func duration(of cue: SubtitleCue, draft changing: CueDraft?) -> Int? {
        guard let end = changing.map(\.end) ?? cue.end else { return nil }
        return end - (changing?.start ?? cue.start)
    }

    /// 줄 높이를 넷으로 나눠 구간 선을 그릴 곳. 다 안이면 전부, 마커에 걸치면 반만:
    /// 시작에 걸치면 아래, 끝에 걸치면 위, 둘 다면 가운데
    private func rangeParts(of cue: SubtitleCue) -> [Bool] {
        let none = [false, false, false, false]
        guard let range = model.adjustRange else { return none }
        let end = cue.end ?? .max
        guard cue.start < range.upperBound, end > range.lowerBound else { return none }
        switch (cue.start < range.lowerBound, end > range.upperBound) {
        case (false, false): return [true, true, true, true]
        case (true, false): return [false, false, true, true]
        case (false, true): return [true, true, false, false]
        case (true, true): return [false, true, true, false]
        }
    }

    /// 줄 사이 여백까지 늘려 이어 보이게 한다. 색은 파형의 구간 색
    private func rangeLine(_ parts: [Bool]) -> some View {
        let color = Color.green.opacity(model.playback.usesAutoMarker ? 0.4 : 1)
        return VStack(spacing: 0) {
            ForEach(parts.indices, id: \.self) { Rectangle().fill(parts[$0] ? color : .clear) }
        }
        .frame(width: 3)
        .padding(.vertical, -Self.rowGap)
        .offset(x: -Self.rangeOutset)
    }

    private static let rowGap: CGFloat = 6
    /// 칸의 왼쪽 끝에서 표 가장자리 여백까지
    private static let rangeOutset: CGFloat = 13

    private func draft(of cue: SubtitleCue) -> CueDraft? {
        draft(of: cue.id)
    }

    private func draft(of id: Int) -> CueDraft? {
        model.draft.flatMap { $0.id == id ? $0 : nil }
    }

    /// 남는 폭을 채우는 드롭다운, 선택한 자막 닫기, 몇 번째/개수, 비교
    @ViewBuilder
    private var subtitleChooser: some View {
        let subtitles = model.subtitleTabs
        let choices = model.subtitleChoices
        let index = model.currentSource.flatMap { choices.firstIndex(of: $0) }
        // 파일명 길이와 상관없이 닫기 버튼 앞까지 채운다
        SubtitlePopUp(items: popUpItems, selection: model.currentSource) {
            model.choose($0)
        }
        .frame(maxWidth: .infinity)
        Button("Close Subtitle", systemImage: "xmark") {
            if let subtitle = model.subtitle { model.close(subtitle: subtitle) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .help("Close selected subtitle")
        // 하나뿐이면 닫지 않는다
        .disabled(model.subtitle == nil || subtitles.count == 1)
        // 두 자리(99/99) 폭으로 고정해 개수가 바뀌어도 버튼이 움직이지 않는다
        Text("99/99")
            .hidden()
            .overlay { Text("\((index ?? -1) + 1)/\(choices.count)") }
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize()
        let fits = layout.fitsScreen
        Toggle("Compare", isOn: Binding(get: { layout.isComparing }, set: { model.isComparing = $0 }))
            .toggleStyle(.button)
            .fixedSize()
            .disabled(model.subtitleChoices.count < 2 || !fits)
            .help(fits ? "Show another subtitle side by side" : "Turn off View > Show Video to compare")
    }
}

/// 메뉴 막대와 줄의 오른쪽 클릭 메뉴에 같이 쓴다
struct SwapButtons: View {
    let model: AppModel
    /// 오른쪽 클릭한 줄. 누르면 먼저 선택한다
    var row: Int?

    var body: some View {
        button("Swap with Previous", key: .upArrow, next: false)
        button("Swap with Next", key: .downArrow, next: true)
        mergeButton("Merge with Previous", key: .upArrow, next: false)
        mergeButton("Merge with Next", key: .downArrow, next: true)
        // ⌫ 는 PlaybackKeyRouter 가 받는다. 메뉴 단축키로 두면 입력칸의 ⌫ 를 가로챈다
        if let row {
            Divider()
            Button("Delete") {
                model.selectedCue = row
                model.deleteSelected()
            }
        }
    }

    private func mergeButton(_ title: String, key: KeyEquivalent, next: Bool) -> some View {
        Button(title) {
            if let row { model.selectedCue = row }
            model.merge(next: next)
        }
        .keyboardShortcut(key, modifiers: [.option, .shift])
        .disabled(row == nil || row == model.selectedCue ? !model.canMerge(next: next) : false)
    }

    private func button(_ title: String, key: KeyEquivalent, next: Bool) -> some View {
        Button(title) {
            if let row { model.selectedCue = row }
            model.swap(next: next)
        }
        .keyboardShortcut(key, modifiers: .option)
        // 오른쪽 클릭한 줄이 선택한 줄과 다르면 눌러 보고 판단한다
        .disabled(row == nil || row == model.selectedCue ? !model.canSwap(next: next) : false)
    }
}

private extension View {
    /// 지운 자리의 빨간 선을 줄 사이에. 끝에서 지운 것은 마지막 줄 아래에
    func deletionLines(_ cue: SubtitleCue?, in cues: [SubtitleCue], deletions: Deletions) -> some View {
        let above = cue.map { deletions.before.contains($0.id) } == true
        let below = cue.map { $0.id == cues.last?.id && deletions.atEnd.contains($0.language.uppercased()) } == true
        let line = { (isShown: Bool, offset: CGFloat) in
            Rectangle().fill(isShown ? Color.red : .clear).frame(height: 2).offset(y: offset)
                .allowsHitTesting(false)
        }
        return overlay(alignment: .top) { line(above, -5) }
            .overlay(alignment: .bottom) { line(below, 5) }
    }

    /// 여러 줄인 행에서 칸의 내용을 위에 맞춘다
    func topAligned() -> some View {
        frame(maxHeight: .infinity, alignment: .top)
    }
}
