import SwiftUI

struct SubtitlePane: View {
    @Environment(AppModel.self) private var model
    @State private var tableBox = TableBox()
    @AppStorage(SubtitleListPosition.key) private var listPosition = SubtitleListPosition.bottom
    @AppStorage(EditorLayout.showsVideoKey) private var showsVideo = true
    @AppStorage("showsVideoPanel") private var showsPanel = true
    @State private var tableWidth: CGFloat = 1040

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
                // 비교 자막은 항상 오른쪽. 드롭다운이 Compare 버튼 바로 뒤에 온다
                if layout.isComparing { compareBar }
            }
            Divider()
            if model.showsCode {
                ScrollView {
                    Text(model.subtitleSource)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(UIMetrics.barPadding)
                }
            } else {
                cueTable
            }
        }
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

    private var cueTable: some View {
        Table(of: CompareRow.self, selection: Binding(get: { model.selectedCue ?? model.otherSelection },
                                                      set: { select(row: $0) })) {
            currentColumns
            if layout.isComparing { otherColumns }
        } rows: {
            ForEach(rows) { TableRow($0) }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { tableWidth = $0 }
        // 더블클릭(Return)하면 내용을 고친다. 태그도 같이 보인다
        .contextMenu(forSelectionType: SubtitleCue.ID.self) { ids in
            if ids.count == 1, let id = ids.first, id < CompareRow.otherOnlyID {
                SwapButtons(model: model, row: id)
            }
        } primaryAction: { ids in
            guard let id = ids.first else { return }
            // 더블클릭한 쪽의 줄을 고친다
            if clickedOtherColumn() {
                if let other = rows.first(where: { $0.id == id })?.other { model.editOtherText(of: other.id) }
            } else {
                model.editText(of: id)
            }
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
        .onChange(of: Selected(id: model.selectedCue, reveals: model.revealCount)) { old, new in
            guard let id = new.id else { return }
            let jumped = new.reveals != old.reveals
            if !jumped, model.playback.isPlaying,
               let row = rows.firstIndex(where: { $0.id == id }), tableBox.shows(row: row) { return }
            reveal(id, centered: jumped || model.playback.isPlaying)
        }
        // 자막을 바꾸면 맨 위부터 보여준다
        .id(model.subtitle)
    }

    /// 비교 자막의 줄 번호(otherOnlyID 를 더한 것)가 든 행
    private func rowID(of id: Int) -> Int {
        guard id >= CompareRow.otherOnlyID else { return id }
        return rows.first { $0.other?.id == id - CompareRow.otherOnlyID }?.id ?? id
    }

    private func clickedOtherColumn() -> Bool {
        guard layout.isComparing, let view = tableBox.view, let event = NSApp.currentEvent,
              [.leftMouseDown, .leftMouseUp].contains(event.type) else { return false }
        let column = view.column(at: view.convert(event.locationInWindow, from: nil))
        // 보는 쪽 5 칸 뒤가 비교 쪽
        return column >= 5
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
            Group {
                if let cue = row.cue {
                    if model.editingCue == cue.id {
                        CueTextField(text: cue.markup) {
                            model.finishEditing($0, advances: $1)
                        }
                    } else {
                        textCell(cue)
                    }
                } else {
                    missingCell
                }
            }
            .topAligned()
        }
        // 초 단위 길이. 끝이 없으면 비운다
        TableColumn("Duration") { (row: CompareRow) in
            Text(row.cue.flatMap { duration(of: $0) }.map { String(format: "%.3f", Double($0) / 1000) } ?? "")
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .topAligned()
        }
        .width(70)
    }

    /// 비교 자막은 글자만 고친다. 두 쪽이 같은 폭이 되게 내용 칸의 폭을 정한다
    @TableColumnBuilder<CompareRow, Never>
    private var otherColumns: some TableColumnContent<CompareRow, Never> {
        TableColumn("Start") { (row: CompareRow) in
            let start = row.other.map { otherDraft(of: $0)?.start ?? $0.start }
            timeCell(start, missing: row.other == nil, differs: differs(row, \.start))
        }
        .width(85)
        TableColumn("End") { (row: CompareRow) in
            let end = row.other.flatMap { cue in otherDraft(of: cue).map(\.end) ?? cue.end }
            timeCell(end, missing: row.other == nil, differs: differs(row, \.end))
        }
        .width(85)
        TableColumn("Text") { (row: CompareRow) in
            Group {
                if let other = row.other {
                    if model.editingCue == CompareRow.otherOnlyID + other.id {
                        CueTextField(text: other.markup) { text, _ in model.finishEditing(text) }
                    } else {
                        // 저장 전인 줄은 글자 앞에 점
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            if model.state(ofOther: other) != .saved {
                                Image(systemName: "circle.fill").imageScale(.small)
                                    .foregroundStyle(model.state(ofOther: other).color)
                            }
                            textCell(other)
                        }
                    }
                } else {
                    missingCell
                }
            }
            .topAligned()
        }
        .width(max(tableWidth / 2 - 200, 100))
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

    // 여러 줄이면 줄 높이를 늘려 모두 보여준다. 표는 기본이 한 줄이라 제한을 푼다
    private func textCell(_ cue: SubtitleCue) -> some View {
        Text(model.showsTags ? cue.markup : cue.text).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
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
    private func duration(of cue: SubtitleCue) -> Int? {
        let changing = draft(of: cue)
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
            .disabled(model.subtitleChoices.count < 2 || model.showsCode || !fits)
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
    /// 여러 줄인 행에서 칸의 내용을 위에 맞춘다
    func topAligned() -> some View {
        frame(maxHeight: .infinity, alignment: .top)
    }
}
