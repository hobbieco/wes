import AppKit

enum UIMetrics {
    // 창 최소 크기는 WER 과 같게. 파일 목록을 접으면 최소 너비가 줄어든다
    static let windowMinWidth: CGFloat = 1022
    static let windowMinWidthCollapsed: CGFloat = 760
    static let windowMinHeight: CGFloat = 600
    static let barHeight: CGFloat = 30
    static let barPadding: CGFloat = 10
    static let listIconSize: CGFloat = 16
    /// 이보다 좁으면 표에 가로 스크롤이 생긴다
    static let sidebarMinWidth: Double = 166
    static let sidebarIdealWidth: Double = 240
    /// 오른쪽(영상·자막) 칸의 최소 폭. 시간 줄이 한 줄에 들어간다
    static let editorMinWidth: CGFloat = 760
    /// 자막표를 아래에 둘 때의 영상
    static let playerMinHeight: CGFloat = 170
    static let videoPanelWidth: CGFloat = 240
    static let timeBarHeight: CGFloat = 26
    /// 자막 파일 목록의 표시 칸(`[No Subtitle]` 이 들어가는 폭)
    static let fileTagWidth: CGFloat = 92
    /// 자막 목록의 언어 코드 칸(세 글자 코드까지)
    static let languageCodeWidth: CGFloat = 28
    static let editorMinHeight: CGFloat = 160
    /// 자막표를 옆에 둘 때의 영상·자막표 최소 폭
    static let sideVideoMinWidth: CGFloat = 360
    static let subtitleListMinWidth: CGFloat = 520
}

/// View > Subtitle List. 모든 탭 공통
enum SubtitleListPosition: String, CaseIterable {
    case bottom, left, right

    static let key = "subtitleListPosition"

    var name: String { rawValue.capitalized }
}

/// 영상을 숨겼는지, 비교 표를 둘 수 있는지와 그때의 최소 폭
struct EditorLayout {
    static let showsVideoKey = "showsVideo"

    var position: SubtitleListPosition
    var hidesVideo: Bool
    var showsPanel: Bool
    var isComparing: Bool

    init(_ model: AppModel, position: SubtitleListPosition, showsVideo: Bool, showsPanel: Bool) {
        self.position = position
        self.showsPanel = showsPanel
        hidesVideo = !showsVideo && model.canHideVideo
        isComparing = model.isComparing && !model.showsCode
        // 화면에 다 들어가지 않으면 비교하지 않는다 (영상을 숨기면 들어간다)
        if isComparing, !fitsScreen { isComparing = false }
    }

    /// 파일 목록을 접고 비교 표까지 화면에 들어가는지
    var fitsScreen: Bool {
        var compared = self
        compared.isComparing = true
        return compared.windowMinWidth(showsSidebar: false) <= NSScreen.main?.visibleFrame.width ?? .infinity
    }

    /// 오른쪽(영상·자막) 칸의 최소 폭. 옆에 둘 때는 영상, 설정 패널, 자막표가 나란히 들어간다
    var editorMinWidth: CGFloat {
        guard position != .bottom else { return UIMetrics.editorMinWidth }
        let tables = UIMetrics.subtitleListMinWidth * (isComparing ? 2 : 1)
        if hidesVideo { return max(UIMetrics.editorMinWidth, tables) }
        // 비교하지 않을 때는 설정 패널을 접어도 폭을 남긴다
        let panel = isComparing && !showsPanel ? 0 : UIMetrics.videoPanelWidth + 1
        return UIMetrics.sideVideoMinWidth + panel + tables + 1
    }

    func windowMinWidth(showsSidebar: Bool) -> CGFloat {
        let base = showsSidebar ? UIMetrics.windowMinWidth : UIMetrics.windowMinWidthCollapsed
        return base + editorMinWidth - UIMetrics.editorMinWidth
    }
}
