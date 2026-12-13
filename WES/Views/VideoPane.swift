import AVKit
import SwiftUI

struct VideoPane: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showsVideoPanel") private var showsPanel = true
    @AppStorage(SubtitleListPosition.key) private var listPosition = SubtitleListPosition.bottom
    @AppStorage("subtitleListWidth") private var listWidth = 560.0
    @AppStorage(EditorLayout.showsVideoKey) private var showsVideo = true
    @State private var dragStartWidth: Double?

    private var layout: EditorLayout {
        EditorLayout(model, position: listPosition, showsVideo: showsVideo, showsPanel: showsPanel)
    }

    private var isPlayable: Bool {
        model.video.map { !MediaFolder.needsConversion($0) } ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            Bar {
                if !model.showsSidebar { SidebarToggle() }
                let urls = model.openVideos.map(\.url)
                let selection = Binding(get: { model.video }, set: { model.show(video: $0) })
                if !urls.isEmpty {
                    TabNavigator(urls: urls, title: model.tabTitle, selection: selection)
                }
                Button("New Tab", systemImage: "plus") { model.newTab() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("New empty tab")
                FileTabs(urls: urls, title: model.tabTitle, selection: selection,
                         onClose: { model.close(video: $0) })
                // 탭이 길어 칸을 다 채워도 버튼과 띄운다
                Spacer(minLength: 12)
                // 설정 패널이 없는 화면(영상 없음·변환)에서는 비활성
                Button("Toggle Panel", systemImage: "sidebar.right") { showsPanel.toggle() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Show or hide the video and subtitle settings")
                    .disabled(!isPlayable || layout.hidesVideo)
            }
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 영상·파형 등 어디를 눌러도 (원래 동작과 같이)
                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in model.releaseListFocus() })
                .contentShape(.rect)
                .dropDestination(for: URL.self) { urls, _ in model.drop(urls) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let video = model.video {
            if MediaFolder.needsConversion(video) {
                ConversionView(conversion: model.conversion(for: video))
                    .id(video)
            } else {
                // 재생 막대·시간 줄·파형은 항상 맨 아래, 전체 폭
                VStack(spacing: 0) {
                    if listPosition == .bottom && !layout.hidesVideo {
                        // 아래에 둔 자막표는 영상과 높이를 나눈다
                        VSplitView {
                            videoAndPanel
                                .background(SplitViewAutosave(name: "videoTableSplit"))
                                .frame(minHeight: UIMetrics.playerMinHeight)
                            SubtitlePane()
                                .frame(minHeight: UIMetrics.editorMinHeight)
                        }
                    } else {
                        upperArea
                    }
                    Divider()
                    PlaybackBar(playback: model.playback)
                    Divider()
                    TimeBar()
                    WaveformView()
                }
                .task {
                    while !Task.isCancelled {
                        model.playback.refresh()
                        model.followPlayback()
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                }
            }
        } else {
            Text("Select a video on the left and press ⌘O")
                .foregroundStyle(.secondary)
        }
    }

    /// 영상과 설정 패널. 자막표를 옆에 두면 같은 높이로 나란히 두고, 설정 패널은 항상 맨 오른쪽
    @ViewBuilder
    private var upperArea: some View {
        if layout.hidesVideo {
            SubtitlePane()
        } else {
            GeometryReader { geometry in
                // 영상이 최소 폭을 지키는 범위. 창을 줄이면 저장한 값보다 좁게 보여준다
                let panel = showsPanel ? UIMetrics.videoPanelWidth + 1 : 0
                // 비교 중이면 같은 폭의 표가 하나 더 붙는다
                let count: CGFloat = layout.isComparing ? 2 : 1
                let limit = (geometry.size.width - UIMetrics.sideVideoMinWidth - panel - 1) / count
                let width = max(min(listWidth, limit), UIMetrics.subtitleListMinWidth)
                HStack(spacing: 0) {
                    if listPosition == .left {
                        SubtitlePane().frame(width: width * count)
                        listHandle(width: width, limit: limit, direction: 1 / count)
                    }
                    video
                    if listPosition == .right {
                        listHandle(width: width, limit: limit, direction: -1 / count)
                        SubtitlePane().frame(width: width * count)
                    }
                    settingsPanel
                }
            }
        }
    }

    private func listHandle(width: Double, limit: Double, direction: Double) -> some View {
        SplitHandle { translation in
            let start = dragStartWidth ?? width
            dragStartWidth = start
            listWidth = max(min(start + translation * direction, limit), UIMetrics.subtitleListMinWidth)
        } onEnded: {
            dragStartWidth = nil
        }
    }

    private var videoAndPanel: some View {
        HStack(spacing: 0) {
            video
            settingsPanel
        }
    }

    /// 비교 중이면 영상 두 개. 아래 자막표는 좌우로, 옆 자막표는 위아래로 나누고 표와 같은 순서로 둔다
    private var video: some View {
        let beside = listPosition == .bottom
        let stack = beside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return stack {
            screen(compared: false)
            if layout.isComparing {
                // 검은 화면끼리 구분하는 선
                Color.gray.frame(width: beside ? 1 : nil, height: beside ? nil : 1)
                screen(compared: true)
            }
        }
    }

    @ViewBuilder
    private func screen(compared: Bool) -> some View {
        let size = VideoSize.scaled(model.playback.videoSize, percent: model.display.videoSize)
        if model.isVirtual, let video = model.playback.videoSize {
            VirtualScreen(videoSize: video, scaled: size, compared: compared)
        } else if model.playback.unplayableCodec != nil {
            VirtualScreen(videoSize: model.playback.videoSize ?? CGSize(width: 1920, height: 1080),
                          scaled: size, compared: compared)
        } else {
            PlayerView(player: model.playback.player, videoSize: size,
                       originalSize: model.playback.videoSize)
                .overlay { SubtitleOverlay(compared: compared, scaled: size) }
        }
    }

    @ViewBuilder
    private var settingsPanel: some View {
        if showsPanel {
            Divider()
            VideoPanel()
        }
    }
}

/// 영상 크기 선택. 원본 기준 퍼센트, 0 은 칸에 맞춤
enum VideoSize {
    static let fit = 0
    static let percents = [25, 50, 75, 100, 200]

    static func scaled(_ original: CGSize?, percent: Int) -> CGSize? {
        guard percent != fit, let original else { return nil }
        let ratio = CGFloat(percent) / 100
        return CGSize(width: original.width * ratio, height: original.height * ratio)
    }

    /// 비율을 지키며 area 에 맞춘 크기
    static func fitted(_ original: CGSize, in area: CGSize) -> CGSize {
        let scale = max(min(area.width / original.width, area.height / original.height), 0)
        return CGSize(width: original.width * scale, height: original.height * scale)
    }

    /// 16:9 처럼 흔한 비율은 그대로, 그 밖에는 2.39:1
    static func ratioLabel(_ size: CGSize) -> String {
        guard size.height > 0 else { return "" }
        let ratio = size.width / size.height
        let common: [(String, CGFloat)] = [("16:9", 16 / 9), ("9:16", 9 / 16), ("4:3", 4 / 3), ("1:1", 1)]
        return common.first { abs($0.1 - ratio) < 0.01 }?.0 ?? String(format: "%.2f:1", ratio)
    }
}

/// 영상 그림 바깥의 색. 영상에 든 검은 띠와 구분되게 검정보다 조금 밝다
private let videoMargin = 0.12

/// 그림이 없는 화면(빈 탭의 가상 영상, 재생할 수 없는 영상): 검은 화면에 자막만. 영상의 끝을 알 수 있게 테두리를 두른다
struct VirtualScreen: View {
    let videoSize: CGSize
    /// 고른 크기. nil 이면 칸에 맞춘다
    let scaled: CGSize?
    /// 비교 자막을 보여주는 화면
    let compared: Bool

    var body: some View {
        GeometryReader { geometry in
            let box = scaled ?? VideoSize.fitted(
                videoSize, in: CGSize(width: geometry.size.width - 16, height: geometry.size.height - 16))
            ZStack {
                Color.black
                    .frame(width: box.width, height: box.height)
                SubtitleOverlay(compared: compared, scaled: box)
                Rectangle()
                    .strokeBorder(Color.gray, lineWidth: 1)
                    .frame(width: box.width, height: box.height)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(Color(white: videoMargin))
        .clipped()
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    /// nil 이면 칸에 맞춘다. 칸보다 크면 가운데만 보인다
    let videoSize: CGSize?
    /// 영상의 원래 크기. 칸에 맞출 때 플레이어를 그림 크기로 줄여 바깥 색이 보이게 한다
    let originalSize: CGSize?

    func makeNSView(context: Context) -> PlayerContainer {
        let view = PlayerContainer()
        view.playerView.player = player
        return view
    }

    func updateNSView(_ view: PlayerContainer, context: Context) {
        view.videoSize = videoSize
        view.originalSize = originalSize
    }
}

final class PlayerContainer: NSView {
    let playerView = AVPlayerView()
    var videoSize: CGSize? {
        didSet { needsLayout = true }
    }
    var originalSize: CGSize? {
        didSet { needsLayout = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // 큰 영상이 옆 칸을 덮지 않게 자른다
        clipsToBounds = true
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: videoMargin, alpha: 1).cgColor
        // 컨트롤은 영상 아래 PlaybackBar 가 그린다
        playerView.controlsStyle = .none
        // 끌어 놓은 파일은 SwiftUI 가 받는다
        playerView.unregisterDraggedTypes()
        addSubview(playerView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 조작이 없는 화면이라 클릭은 SwiftUI 가 받게 둔다
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard let videoSize = videoSize ?? originalSize.map({ VideoSize.fitted($0, in: bounds.size) }) else {
            playerView.frame = bounds
            return
        }
        playerView.frame = NSRect(x: (bounds.width - videoSize.width) / 2, y: (bounds.height - videoSize.height) / 2,
                                  width: videoSize.width, height: videoSize.height)
    }
}
