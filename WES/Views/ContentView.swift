import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("sidebarWidth") private var sidebarWidth = Double(UIMetrics.sidebarIdealWidth)
    @State private var dragStartWidth: Double?
    @AppStorage(SubtitleListPosition.key) private var listPosition = SubtitleListPosition.bottom
    @AppStorage(EditorLayout.showsVideoKey) private var showsVideo = true
    @AppStorage("showsVideoPanel") private var showsPanel = true

    private var layout: EditorLayout {
        EditorLayout(model, position: listPosition, showsVideo: showsVideo, showsPanel: showsPanel)
    }

    var body: some View {
        VStack(spacing: 0) {
            PathBar()
            Divider()
            // HSplitView 는 접었다 펴면 폭이 초기값으로 돌아가서, 파일 목록 폭을 직접 저장한다 (WER 과 같은 방식)
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    if model.showsSidebar {
                        SidebarView()
                            .frame(width: shownSidebarWidth(in: geometry.size.width))
                        SplitHandle { dragSidebar(by: $0) } onEnded: {
                            dragStartWidth = nil
                        }
                    }
                    // 자막표는 VideoPane 안에 둔다
                    VideoPane()
                        .frame(minWidth: layout.editorMinWidth, maxWidth: .infinity)
                }
            }
            Divider()
            StatusBar()
        }
        .frame(minWidth: layout.windowMinWidth(showsSidebar: model.showsSidebar),
               minHeight: UIMetrics.windowMinHeight)
        .background(WindowFrameKeeper())
        // 자막표를 옆으로 옮기거나 비교 표를 켜서 창이 좁아지면 넓힌다
        .onChange(of: layout.editorMinWidth) { fitWindow() }
        .sheet(item: Bindable(model).adjusting) { AdjustTimesView(kind: $0) }
        // 화면이 최소 너비보다 좁으면 파일 목록을 접은 채 연다 (창이 화면 밖으로 나가지 않게)
        .onAppear {
            if let width = NSScreen.main?.visibleFrame.width,
               width < layout.windowMinWidth(showsSidebar: true) {
                model.showsSidebar = false
            }
        }
        #if DEBUG
        .task {
            // 화면 확인용: WES_FOLDER, WES_VIDEO 환경 변수
            let env = ProcessInfo.processInfo.environment
            if let path = env["WES_FOLDER"] {
                model.open(URL(filePath: path))
                if let name = env["WES_VIDEO"] {
                    model.select(model.folder.videos.first { $0.lastPathComponent == name })
                    model.openSelection()
                }
            }
        }
        #endif
    }

    /// 창이 최소 폭보다 좁으면 화면 안에서 넓힌다. 화면에 다 안 들어가면 파일 목록을 접는다
    private func fitWindow() {
        guard let window = NSApp.keyWindow, let screen = window.screen?.visibleFrame else { return }
        if screen.width < layout.windowMinWidth(showsSidebar: model.showsSidebar) {
            model.showsSidebar = false
        }
        let width = min(layout.windowMinWidth(showsSidebar: model.showsSidebar), screen.width)
        guard window.frame.width < width else { return }
        var frame = window.frame
        frame.size.width = width
        frame.origin.x = max(min(frame.origin.x, screen.maxX - width), screen.minX)
        window.setFrame(frame, display: true)
    }

    /// 오른쪽 칸이 최소 폭을 지키는 범위의 파일 목록 폭. 창을 줄이면 저장한 값보다 좁게 보여준다
    private func shownSidebarWidth(in total: CGFloat) -> CGFloat {
        let limit = total - layout.editorMinWidth - 1
        return max(min(sidebarWidth, limit), UIMetrics.sidebarMinWidth)
    }

    /// 파일 목록 폭을 끈다. 오른쪽 칸이 최소 폭이 될 때까지 밀고, 그 뒤에는 창을 오른쪽으로 넓힌다.
    /// 창을 더 넓힐 수 없으면(화면 끝) 거기서 멈춘다. 목록을 줄여도 넓어진 창은 그대로 둔다
    private func dragSidebar(by translation: CGFloat) {
        guard let window = NSApp.keyWindow else { return }
        let start = dragStartWidth ?? shownSidebarWidth(in: window.frame.width)
        dragStartWidth = start
        let rest = layout.editorMinWidth + 1
        let desired = max(start + translation, UIMetrics.sidebarMinWidth)
        let maxWidth = (window.screen?.visibleFrame.maxX ?? .greatestFiniteMagnitude) - window.frame.minX
        let target = max(min(desired + rest, maxWidth), window.frame.width)
        if target - window.frame.width > 0.5 {
            var frame = window.frame
            frame.size.width = target
            window.setFrame(frame, display: true)
        }
        sidebarWidth = max(min(desired, target - rest), UIMetrics.sidebarMinWidth)
    }
}

/// 영역 ②④⑥⑧ 의 가로 줄
struct Bar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack { content }
            .padding(.horizontal, UIMetrics.barPadding)
            // minWidth 0: 내용이 칸보다 넓어도 가운데 정렬로 밀려 앞이 잘리지 않게 한다
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: UIMetrics.barHeight,
                   maxHeight: UIMetrics.barHeight, alignment: .leading)
    }
}

struct PathBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Bar {
            PlacesButton(current: model.folderURL) { model.open($0) }
            Text(model.folderURL.path(percentEncoded: false))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer()
            Text("Videos \(model.folder.videos.count) · Subtitles \(model.folder.subtitles.count)")
                .foregroundStyle(.secondary)
        }
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Bar {
            Text(model.statusLine)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            // 보는 영상의 문제는 알림·파일명과 상관없이 계속 보인다
            if let warning = model.playback.mediaWarning {
                Text(warning)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Spacer()
            if let count = model.subtitleCount {
                Text(count)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.trailing, 12)
            }
            if let info = model.subtitleInfo {
                HStack(spacing: 4) {
                    Text("\(info.type) ·")
                    saveMenu(info.encoding, model.saveEncodings, isEnabled: model.canSave(as:),
                             select: model.setEncoding)
                        .help("Encoding used when saving")
                    Text("·")
                    saveMenu(info.lineEnding, model.saveLineEndings, select: model.setLineEnding)
                        .help("Line ending used when saving")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize()
            }
        }
    }

    /// 저장할 때 쓸 값(인코딩, 줄바꿈)
    private func saveMenu(_ current: String, _ options: [String],
                          isEnabled: @escaping (String) -> Bool = { _ in true },
                          select: @escaping (String) -> Void) -> some View {
        Menu(current) {
            ForEach(options, id: \.self) { option in
                Toggle(option, isOn: Binding(get: { option == current }, set: { _ in select(option) }))
                    .disabled(!isEnabled(option))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}
