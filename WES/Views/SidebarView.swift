import AppKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Bar {
                Button("Enclosing Folder", systemImage: "chevron.up") { model.openParent() }
                Button("Refresh", systemImage: "arrow.clockwise") { model.reload() }
                    .help("Refresh (⌘R)")
                Spacer()
                SidebarToggle()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            Divider()
            FileList()
        }
    }
}

/// WER 의 Select 목록과 같은 모양·방향키 이동
private struct FileList: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    private static let nameSize: CGFloat = 13
    /// 화살표 키에는 숫자 패드 표시가 붙어 있어서, 단축키에 쓰는 보조 키만 본다
    private static let shortcutModifiers: EventModifiers = [.command, .option, .control, .shift]

    var body: some View {
        ScrollViewReader { proxy in
            // Table은 행 값이 바뀌어야 행을 다시 그려서, 이름 바꾸기 여부를 행에 담는다
            Table(of: Row.self, selection: selection) {
                // 열을 나누면 열 사이 간격을 줄일 수 없고 가로 스크롤이 생겨, 한 열에 이름과 용량을 놓는다
                TableColumn("Name") { row in
                    let item = row.item
                    HStack(spacing: 0) {
                        Label {
                            if row.isRenaming {
                                InlineRenameField(item: item,
                                                  font: .monospacedSystemFont(ofSize: Self.nameSize, weight: .regular)) { name in
                                    finishRename(item.url, name: name)
                                }
                            } else {
                                Text(item.name)
                                    .font(.system(size: Self.nameSize, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        } icon: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path(percentEncoded: false)))
                                .resizable()
                                .frame(width: UIMetrics.listIconSize, height: UIMetrics.listIconSize)
                        }
                        Spacer(minLength: 6)
                        Text(item.size.map { $0.formatted(.byteCount(style: .file)) } ?? "--")
                            .font(.system(size: Self.nameSize - 3))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            // "000.00 MB" 가 들어가는 폭
                            .frame(width: 58, alignment: .trailing)
                    }
                    .background {
                        // 선택한 파일의 짝. 배치는 그대로 두고 선택 줄만큼 배경을 넓힌다
                        // 파랑은 같이 열림, 초록은 이름만 함께 바뀜(mkv)
                        if let mark = row.mark {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(mark)
                                .padding(.horizontal, -6)
                                .padding(.vertical, -3)
                        }
                    }
                }
            } rows: {
                let companions = model.companions
                let namePairs = model.namePairs
                ForEach(model.folder.items.map {
                    Row(item: $0, isRenaming: model.renamingURL == $0.url, 
                        mark: companions.contains($0.url) ? Color.accentColor.opacity(0.35)
                            : namePairs.contains($0.url) ? .green.opacity(0.18) : nil)
                }) { row in
                    TableRow(row)
                }
            }
            .tableColumnHeaders(.hidden)
            .focused($isFocused)
            .defaultFocus($isFocused, true)
            .onAppear { isFocused = true }
            .onChange(of: isFocused, initial: true) { model.isListFocused = isFocused }
            .onKeyPress(keys: [.rightArrow]) { press in
                // 이름을 고치는 중이면 입력칸의 커서 이동
                guard model.renamingURL == nil,
                      press.modifiers.isDisjoint(with: Self.shortcutModifiers) else { return .ignored }
                return model.enterSelectedFolder() ? .handled : .ignored
            }
            .onKeyPress(keys: [.leftArrow]) { press in
                guard model.renamingURL == nil,
                      press.modifiers.isDisjoint(with: Self.shortcutModifiers) else { return .ignored }
                model.openParent()
                return .handled
            }
            // Finder처럼 Return 은 이름 바꾸기
            .onKeyPress(.return) { model.beginRename() ? .handled : .ignored }
            .alert("Can’t Rename", isPresented: Binding {
                model.renameError != nil
            } set: {
                if !$0 { model.renameError = nil }
            }) {
                Button("OK") {}
            } message: {
                Text(model.renameError ?? "")
            }
            // 더블클릭하면 연다. 표는 Return 도 기본 동작으로 보내서 키 입력이면 이름 바꾸기를 시작한다
            .contextMenu(forSelectionType: URL.self) { _ in } primaryAction: { urls in
                if NSApp.currentEvent?.type == .keyDown {
                    _ = model.beginRename()
                    return
                }
                model.select(urls.first)
                model.openSelection()
            }
            // 영상을 열면 목록을 다시 누르기 전까지 방향키가 목록을 움직이지 않는다
            .onChange(of: model.playerOpenCount) {
                isFocused = false
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
            .onChange(of: model.openCount) {
                // 선택한 항목(상위 폴더로 나오면 방금 있던 폴더)으로, 선택이 없으면 맨 위로
                if let selected = model.selection {
                    proxy.scrollTo(selected, anchor: .center)
                } else if let first = model.folder.items.first {
                    proxy.scrollTo(first.url, anchor: .top)
                }
            }
        }
    }

    private struct Row: Identifiable {
        let item: FileItem
        let isRenaming: Bool
        let mark: Color?
        var id: URL { item.url }
    }

    /// 이름 바꾸기를 끝내고 목록으로 포커스를 돌린다. name이 nil이면 취소
    private func finishRename(_ url: URL, name: String?) {
        guard model.renamingURL == url else { return }
        model.renamingURL = nil
        if let name { model.rename(url, to: name) }
        isFocused = true
    }

    private var selection: Binding<URL?> {
        Binding(get: { model.selection }, set: { model.select($0) })
    }
}

/// 접기·펼치기 버튼. 접힌 상태에서는 영상 탭 줄 왼쪽에 놓인다
struct SidebarToggle: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Toggle Sidebar", systemImage: "sidebar.left") { model.showsSidebar.toggle() }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
    }
}
