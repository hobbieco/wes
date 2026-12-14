import AppKit
import Observation

/// 열어 둔 영상 탭 하나. 자막 목록은 열 때의 것을 담아 다른 폴더로 가도 남는다.
/// 영상 없는 빈 탭은 url 이 wes-tab: 이고 가상 영상을 보여준다
struct OpenVideo {
    let url: URL
    var subtitles: [URL]
    var subtitle: URL?
    /// 가상 영상을 9:16 으로
    var isPortrait = false
    /// 비교 표를 켰는지와 고른 비교 자막
    var comparing = false
    var compared: CompareSource?

    static func isEmptyTab(_ url: URL) -> Bool { url.scheme == "wes-tab" }
}

/// 파형에서 끌고 있는 자막의 바뀌는 시간. 표도 같이 보여준다
struct CueDraft: Equatable {
    let id: Int
    var start: Int
    var end: Int?
}

/// 자막 줄의 저장 상태
enum CueState {
    case saved, modified, new
}

/// 직접 찍은 시작·끝 마커
struct Markers: Equatable {
    var start: Double?
    var end: Double?
}

@Observable
final class AppModel {
    private(set) var folderURL: URL
    private(set) var folder = MediaFolder()
    /// 파일 목록에서 고른 항목
    private(set) var selection: URL? {
        didSet { notify("") }
    }
    /// 열어 둔 영상. 닫기 전까지 남는다
    private(set) var openVideos: [OpenVideo] = []
    /// 지금 보는 영상
    private(set) var video: URL?
    private(set) var subtitle: URL?
    /// 지금 자막의 전체 줄 (SMI 는 모든 언어)
    private(set) var cues: [SubtitleCue] = [] {
        didSet {
            updateAutoMarker()
            updateVirtualLength()
        }
    }
    /// 탭의 자막 목록(SMI 는 언어별). 양쪽 드롭다운이 같이 쓴다
    private(set) var subtitleChoices: [CompareSource] = []
    /// 자막 바의 줄 배치 (보는 자막, 비교 자막)
    private(set) var barLanes = SubtitleLanes()
    private(set) var comparedBarLanes = SubtitleLanes()
    /// 비교 중이면 비교 자막의 줄. All 은 모든 언어
    private(set) var comparedCues: [SubtitleCue] = []
    private(set) var comparedAll: [SubtitleCue] = []
    private var comparedModified: Set<Int> = []
    private var comparedNew: Set<Int> = []
    /// 비교 자막에만 있는 행의 선택 (CompareRow.id)
    var otherSelection: Int?
    /// 그 행을 골라 이동한 시간(밀리초). 이 근처에서는 재생 위치를 따라 선택을 옮기지 않는다
    @ObservationIgnored private var otherTime: Int?
    /// 저장한 것과 다른 줄
    private(set) var modifiedCues: Set<Int> = []
    /// 저장한 것에 없던 줄
    private(set) var newCues: Set<Int> = []
    /// 지운 줄이 있던 자리 (보는 자막, 비교 자막)
    private(set) var deletions = Deletions()
    private(set) var comparedDeletions = Deletions()
    var draft: CueDraft? {
        didSet { updateAutoMarker() }
    }
    /// 내용을 입력 중인 줄
    private(set) var editingCue: Int?
    /// 내용을 넣기 전의 새 줄. 원문에는 내용을 넣은 뒤에 쓴다
    private(set) var newCue: SubtitleCue?
    static let newCueID = -1
    /// 마지막으로 따라간 재생 위치(밀리초)
    @ObservationIgnored private var followedTime: Int?
    private static let followSlack = 50
    /// 선택한 줄이 번호가 같아도 표가 다시 보여줘야 할 때 늘어난다
    private(set) var revealCount = 0
    /// 표와 파형에서 같이 보이는 선택한 줄
    var selectedCue: Int? {
        didSet {
            if selectedCue != nil { otherSelection = nil }
            updateAutoMarker()
        }
    }

    private var documents: [URL: SubtitleDocument] = [:]

    /// 되돌릴 수 있는 일. 자막은 문서가 원문을 갖고, 마커는 바뀌기 전 위치를 담는다
    private enum Change {
        case subtitle(URL)
        case markers(Markers)
    }
    private var history: [Change] = []
    private var redoHistory: [Change] = []
    private(set) var status = ""
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    var showsCode = false
    /// 자막표의 글자를 태그까지 보여준다
    var showsTags = true
    /// 열린 시간 조정 창
    var adjusting: AdjustTimesView.Kind?
    /// 파일 목록에서 Return 으로 이름을 바꾸는 중인 항목
    var renamingURL: URL?
    /// 이름 바꾸기 실패 이유 (알림용)
    var renameError: String?
    /// mkv 별 변환 상태. 탭을 오가도 남는다
    @ObservationIgnored private var conversions: [URL: Conversion] = [:]
    /// 파일 목록이 키 입력을 받는 중인지 (⌘↑ 메뉴를 켠다)
    var isListFocused = false
    /// 영상 쪽을 누르면 목록의 포커스를 뺀다. 남아 있으면 Return·⌫ 가 목록으로 간다
    func releaseListFocus() {
        if isListFocused { playerOpenCount += 1 }
    }

    /// 재생할 영상을 열 때마다 늘어난다. 목록이 포커스를 내놓아 방향키가 영상에 가게 한다
    private(set) var playerOpenCount = 0
    /// 폴더를 열 때마다 늘어난다 (목록 스크롤용)
    private(set) var openCount = 0
    var showsSidebar = true {
        didSet { defaults.set(showsSidebar, forKey: Self.showsSidebarKey) }
    }

    let playback: Playback
    /// 지금 화면에 쓰는 값. 패널에서 바꾼 것은 저장하지 않는다
    var display: DisplaySettings {
        didSet {
            playback.waveformSeconds = display.waveformSeconds
            playback.readsWaveform = display.showsWaveform
            updateAutoMarker()
        }
    }
    /// 설정 창의 기본값. 바꾼 부분은 지금 화면에도 적용한다
    var defaultSettings: DisplaySettings {
        didSet {
            defaultSettings.save(to: defaults)
            if defaultSettings.videoSize != oldValue.videoSize { display.videoSize = defaultSettings.videoSize }
            if defaultSettings.showsWaveform != oldValue.showsWaveform {
                display.showsWaveform = defaultSettings.showsWaveform
            }
            if defaultSettings.waveformSeconds != oldValue.waveformSeconds {
                display.waveformSeconds = defaultSettings.waveformSeconds
            }
            if defaultSettings.barRows != oldValue.barRows { display.barRows = defaultSettings.barRows }
            if defaultSettings.usesAutoMarker != oldValue.usesAutoMarker {
                display.usesAutoMarker = defaultSettings.usesAutoMarker
            }
            if defaultSettings.markerLead != oldValue.markerLead { display.markerLead = defaultSettings.markerLead }
            if defaultSettings.newDuration != oldValue.newDuration { display.newDuration = defaultSettings.newDuration }
            if defaultSettings.subtitle != oldValue.subtitle { display.subtitle = defaultSettings.subtitle }
            if defaultSettings.speed != oldValue.speed {
                playback.defaultSpeed = defaultSettings.speed
                playback.speed = defaultSettings.speed
            }
        }
    }
    private let defaults: UserDefaults
    private static let lastFolderKey = "lastFolderPath"
    private static let showsSidebarKey = "showsSidebar"

    /// 시작 폴더: 마지막 폴더. 없거나 읽을 수 없으면 홈
    init(defaults: UserDefaults = .standard,
         home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.defaults = defaults
        playback = Playback(defaults: defaults)
        let settings = DisplaySettings(defaults)
        display = settings
        defaultSettings = settings
        playback.defaultSpeed = settings.speed
        playback.speed = settings.speed
        playback.usesAutoMarker = settings.usesAutoMarker
        playback.waveformSeconds = settings.waveformSeconds
        playback.readsWaveform = settings.showsWaveform
        folderURL = home
        showsSidebar = defaults.object(forKey: Self.showsSidebarKey) as? Bool ?? true
        let last = defaults.string(forKey: Self.lastFolderKey).map { URL(filePath: $0) }
        if let last, open(last) { return }
        open(home)
    }

    /// 자막 탭: 보는 탭의 자막
    var subtitleTabs: [URL] {
        openVideos.first { $0.url == video }?.subtitles ?? []
    }

    /// 지금 탭이 영상 없는 빈 탭인지
    var isVirtual: Bool { video.map(OpenVideo.isEmptyTab) ?? false }

    /// 빈 탭은 첫 자막 이름
    func tabTitle(_ url: URL) -> String {
        guard OpenVideo.isEmptyTab(url) else { return url.lastPathComponent }
        return openVideos.first { $0.url == url }?.subtitles.first?.lastPathComponent ?? "New Tab"
    }

    /// 가상 영상의 방향. 그 탭에만 적용한다
    var isPortrait: Bool {
        get { openVideos.first { $0.url == video }?.isPortrait ?? false }
        set {
            guard isVirtual, let index = openVideos.firstIndex(where: { $0.url == video }) else { return }
            openVideos[index].isPortrait = newValue
            playback.setPortrait(newValue)
        }
    }

    /// 아무것도 없는 빈 탭이 이미 있으면 그리로 간다
    func newTab() {
        let empty = openVideos.first { OpenVideo.isEmptyTab($0.url) && $0.subtitles.isEmpty }
        show(video: empty?.url ?? addEmptyTab())
    }

    private func addEmptyTab() -> URL {
        let url = URL(string: "wes-tab:\(UUID().uuidString)")!
        openVideos.append(OpenVideo(url: url, subtitles: []))
        return url
    }

    /// 영상 영역에 끌어 놓은 파일. 자막은 보는 탭에 넣고, 빈 탭에 놓은 영상은 그 탭을 채운다
    @discardableResult
    func drop(_ urls: [URL]) -> Bool {
        let urls = urls.filter(\.isFileURL).map(\.standardizedFileURL)
        let movie = isVirtual ? urls.first(where: MediaFolder.isVideo) : nil
        if let movie { fill(with: movie) }
        let subtitles = urls.filter(MediaFolder.isSubtitle)
        for url in subtitles { attach(url, to: video) }
        guard movie != nil || !subtitles.isEmpty else { return false }
        if playback.hasItem { playerOpenCount += 1 }
        return true
    }

    /// target 탭에 자막을 넣고 보여준다. 없거나 변환해야 하는 영상(mkv)이면 빈 탭
    private func attach(_ url: URL, to target: URL?) {
        let usable = target.flatMap { MediaFolder.needsConversion($0) ? nil : $0 }
        // mkv 를 보며 자막을 열 때마다 빈 탭이 늘지 않게 있는 것을 쓴다
        let empty = openVideos.first { OpenVideo.isEmptyTab($0.url) }?.url
        let target = usable ?? empty ?? addEmptyTab()
        guard let index = openVideos.firstIndex(where: { $0.url == target }) else { return }
        if !openVideos[index].subtitles.contains(url) { openVideos[index].subtitles.append(url) }
        removeFromEmptyTabs([url], except: target)
        show(video: target)
        select(subtitle: url)
    }

    /// 다른 탭으로 옮긴 자막은 빈 탭에서 빼고, 그래서 비는 빈 탭은 닫는다
    private func removeFromEmptyTabs(_ urls: [URL], except target: URL) {
        for tab in openVideos where tab.url != target && OpenVideo.isEmptyTab(tab.url)
            && tab.subtitles.contains(where: urls.contains) {
            guard let index = openVideos.firstIndex(where: { $0.url == tab.url }) else { continue }
            openVideos[index].subtitles.removeAll(where: urls.contains)
            if openVideos[index].subtitles.isEmpty {
                openVideos.remove(at: index)
            } else if openVideos[index].subtitle.map(urls.contains) == true {
                openVideos[index].subtitle = openVideos[index].subtitles.first
            }
        }
    }

    /// 보고 있는 빈 탭을 영상 탭으로 바꾼다. 이미 열린 영상이면 그 탭에 합친다
    private func fill(with movie: URL) {
        // mkv 는 자막을 읽지 않으므로 빈 탭은 두고 따로 연다
        if MediaFolder.needsConversion(movie) {
            addVideo(movie)
            show(video: movie)
            return
        }
        guard let index = openVideos.firstIndex(where: { $0.url == video }) else { return }
        let empty = openVideos[index]
        let matching = folder.subtitles(for: movie)
        if let open = openVideos.firstIndex(where: { $0.url == movie }) {
            openVideos[open].subtitles += empty.subtitles.filter { !openVideos[open].subtitles.contains($0) }
            openVideos[open].subtitle = empty.subtitle ?? openVideos[open].subtitle
            openVideos.removeAll { $0.url == empty.url }
        } else {
            let subtitles = matching + empty.subtitles.filter { !matching.contains($0) }
            openVideos[index] = OpenVideo(url: movie, subtitles: subtitles, subtitle: empty.subtitle ?? matching.first)
        }
        removeFromEmptyTabs(matching, except: movie)
        show(video: movie)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        }
    }

    @discardableResult
    func open(_ url: URL) -> Bool {
        do {
            folder = try MediaFolder(contentsOf: url)
        } catch {
            notify("Can’t read the folder: \(error.localizedDescription)", stays: true)
            return false
        }
        folderURL = url.standardizedFileURL
        selection = nil
        renamingURL = nil
        openCount += 1
        notify("Folder opened")
        defaults.set(folderURL.path(percentEncoded: false), forKey: Self.lastFolderKey)
        Places.remember(folderURL)
        return true
    }

    /// 상위 폴더로 나가고 방금 있던 폴더를 선택한다 (←, ⌘↑, 상위 폴더 버튼)
    func openParent() {
        guard folderURL.path != "/" else { return }
        let current = folderURL.standardizedFileURL.path(percentEncoded: false)
        guard open(folderURL.deletingLastPathComponent()) else { return }
        selection = folder.items.first { Self.isSamePath($0.url, current) }?.url
    }

    /// 선택한 폴더로 들어가 첫 항목을 선택한다 (→). 폴더를 고르지 않았으면 false
    @discardableResult
    func enterSelectedFolder() -> Bool {
        guard let item = selectedItem, item.isDirectory else { return false }
        if open(item.url) { select(folder.items.first?.url) }
        return true
    }

    /// 선택만 한다. 여는 것은 openSelection
    func select(_ url: URL?) {
        selection = url
    }

    var canOpenSelection: Bool {
        guard let item = selectedItem else { return false }
        return item.isDirectory || folder.videos.contains(item.url) || folder.subtitles.contains(item.url)
    }

    /// 선택한 항목을 연다 (⌘O, 더블클릭). 폴더는 들어가고, 영상은 재생 칸에, 자막은 짝 영상과 함께 연다
    func openSelection() {
        guard canOpenSelection, let url = selection, !enterSelectedFolder() else { return }
        defer { if playback.hasItem { playerOpenCount += 1 } }
        if folder.videos.contains(url) {
            addVideo(url)
            show(video: url)
            return
        }
        // 짝이 없으면 보는 탭에 넣고, 탭이 없으면 빈 탭을 만든다.
        // 짝이 mkv 뿐이면 영상 없는 자막처럼 빈 탭에 연다
        let match = pairedVideo(for: url)
        if let match { addVideo(match) }
        let hasPair = folder.videos.contains { folder.subtitles(for: $0).contains(url) }
        attach(url, to: match ?? (hasPair ? nil : video))
    }

    /// 선택한 파일을 열면 영상 탭에 같이 열리는 다른 파일 (목록 표시용)
    var companions: Set<URL> {
        guard let url = selection else { return [] }
        if folder.videos.contains(url) { return Set(subtitles(opening: url)) }
        guard let match = pairedVideo(for: url) else { return [] }
        return Set(subtitles(opening: match) + [match]).subtracting([url])
    }

    /// 같이 열리지는 않고 이름만 함께 바뀌는 파일 (목록 표시용). mkv 와 그 자막
    var namePairs: Set<URL> {
        guard let url = selection else { return [] }
        let video = folder.videos.contains(url) ? url : namedVideo(for: url)
        guard let video, MediaFolder.needsConversion(video) else { return [] }
        return Set(namedSubtitles(of: video) + [video]).subtracting([url])
    }

    /// 자막과 함께 열 영상. mkv 는 뺀다
    private func pairedVideo(for subtitle: URL) -> URL? {
        longestMatch(for: subtitle, in: folder.videos.filter { !MediaFolder.needsConversion($0) })
    }

    /// 자막과 이름이 짝인 영상. 열 수 있는 영상이 먼저이고, 없으면 mkv
    private func namedVideo(for subtitle: URL) -> URL? {
        pairedVideo(for: subtitle) ?? longestMatch(for: subtitle, in: folder.videos)
    }

    /// 영상과 이름이 짝인 자막. mkv 는 같은 이름의 mp4 등이 가진 자막을 뺀다
    private func namedSubtitles(of video: URL) -> [URL] {
        let subtitles = folder.subtitles(for: video)
        return MediaFolder.needsConversion(video) ? subtitles.filter { namedVideo(for: $0) == video } : subtitles
    }

    /// 짝이 여럿이면 이름이 가장 길게 맞는 것
    private func longestMatch(for subtitle: URL, in videos: [URL]) -> URL? {
        videos.filter { folder.subtitles(for: $0).contains(subtitle) }
            .max { $0.deletingPathExtension().lastPathComponent.count < $1.deletingPathExtension().lastPathComponent.count }
    }

    /// 영상을 열면 보이는 자막. 이미 열린 영상은 그 탭의 것, 변환해야 하는 영상(mkv)은 읽지 않는다
    private func subtitles(opening video: URL) -> [URL] {
        if let open = openVideos.first(where: { $0.url == video }) { return open.subtitles }
        return MediaFolder.needsConversion(video) ? [] : folder.subtitles(for: video)
    }

    private func addVideo(_ url: URL) {
        guard !openVideos.contains(where: { $0.url == url }) else { return }
        let subtitles = subtitles(opening: url)
        openVideos.append(OpenVideo(url: url, subtitles: subtitles, subtitle: subtitles.first))
        removeFromEmptyTabs(subtitles, except: url)
    }

    /// 영상 탭을 고른다. nil 이면 영상 칸을 비운다
    func show(video url: URL?) {
        guard url != video else { return }
        notify("")
        load(video: url)
        select(subtitle: openVideos.first { $0.url == url }?.subtitle)
    }

    func conversion(for url: URL) -> Conversion {
        if let conversion = conversions[url] { return conversion }
        let conversion = Conversion(source: url)
        // 끝나도 만든 파일을 열지 않고 목록만 다시 읽는다
        conversion.onFinish = { [weak self] in
            self?.reload()
            self?.notify("Conversion finished: \(url.lastPathComponent)")
        }
        conversion.onBatchFinish = { [weak self] summary in
            self?.reload()
            self?.notify(summary)
        }
        conversions[url] = conversion
        return conversion
    }

    func copyCommand(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        notify("Command copied")
    }

    /// 실행 권한을 준 .sh 로 저장한다. 처음 이름은 영상(일괄이면 폴더) 이름
    func saveScript(_ command: String, for conversion: Conversion) {
        let directory = conversion.source.deletingLastPathComponent()
        let name = conversion.batch == nil
            ? conversion.source.deletingPathExtension().lastPathComponent : directory.lastPathComponent
        let panel = NSSavePanel()
        panel.directoryURL = directory
        panel.nameFieldStringValue = "\(name).sh"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try "#!/bin/sh\n\(command)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: url.path(percentEncoded: false))
            notify("Script saved: \(url.lastPathComponent)")
        } catch {
            notify("Can’t save the script: \(error.localizedDescription)", stays: true)
        }
    }

    /// 지금 폴더를 다시 읽는다 (⌘R). 남아 있는 항목의 선택은 그대로 둔다
    func reload() {
        do {
            folder = try MediaFolder(contentsOf: folderURL)
        } catch {
            notify("Can’t read the folder: \(error.localizedDescription)", stays: true)
            return
        }
        // 사라진 항목은 선택과 이름 바꾸기를 끝낸다
        if let url = selection, !folder.items.contains(where: { $0.url == url }) { selection = nil }
        if let url = renamingURL, !folder.items.contains(where: { $0.url == url }) { renamingURL = nil }
    }

    /// 영상 탭에 열려 있는 파일. 이름을 바꿀 수 없다
    private func isOpen(_ url: URL) -> Bool {
        openVideos.contains { $0.url == url || $0.subtitles.contains(url) }
    }

    /// 선택한 항목의 이름 바꾸기를 시작한다 (Return). 선택이 없으면 false
    func beginRename() -> Bool {
        guard renamingURL == nil, let url = selection else { return false }
        renamingURL = url
        return true
    }

    /// 파일 목록에서 고친 이름을 적용한다. 짝 파일도 함께 바꾸며, 하나라도 못 바꾸면 아무것도 바꾸지 않는다.
    /// 빈 이름이나 같은 이름이면 그대로 두고, 문제가 있으면 renameError 에 이유를 남긴다
    func rename(_ url: URL, to newName: String) {
        guard let item = folder.items.first(where: { $0.url == url }),
              !newName.isEmpty, newName != item.name else { return }
        if newName.contains("/") || newName.contains(":") {
            renameError = "Names can’t contain “/” or “:”."
            return
        }
        if newName.hasPrefix("."), !item.name.hasPrefix(".") {
            renameError = "Names starting with “.” are reserved for hidden files."
            return
        }
        let renames = [(url: item.url, name: newName)] + partnerRenames(item.url, to: newName)
        if let open = renames.first(where: { isOpen($0.url) }) {
            notify("Can’t rename: “\(open.url.lastPathComponent)” is open in a tab", stays: true)
            return
        }
        for rename in renames {
            let old = rename.url.lastPathComponent
            let path = folderURL.appending(path: rename.name).path(percentEncoded: false)
            if rename.name.compare(old, options: .caseInsensitive) != .orderedSame,
               FileManager.default.fileExists(atPath: path) {
                renameError = "“\(rename.name)” already exists."
                return
            }
        }
        var done: [(url: URL, name: String)] = []
        do {
            for rename in renames {
                try move(rename.url, to: folderURL.appending(path: rename.name))
                done.append(rename)
            }
        } catch {
            for rename in done.reversed() {
                try? move(folderURL.appending(path: rename.name), to: rename.url)
            }
            renameError = error.localizedDescription
            reload()
            return
        }
        reload()
        for rename in renames {
            guard let renamed = folder.items.first(where: { $0.name == rename.name })?.url else { continue }
            moveReferences(from: rename.url, to: renamed)
        }
        selection = folder.items.first { $0.name == newName }?.url
        if renames.count > 1 { notify("\(renames.count) files renamed") }
    }

    /// 함께 바꿀 짝 파일과 새 이름. 영상 이름 부분이 바뀌고 자막의 언어 코드가 그대로일 때만 있다
    private func partnerRenames(_ url: URL, to newName: String) -> [(url: URL, name: String)] {
        let base = { (name: String) in (name as NSString).deletingPathExtension }
        let isSubtitle = folder.subtitles.contains(url)
        guard let video = isSubtitle ? namedVideo(for: url) : folder.videos.first(where: { $0 == url }) else { return [] }
        let oldBase = base(video.lastPathComponent)
        var newBase = base(newName)
        if isSubtitle {
            let suffix = base(url.lastPathComponent).dropFirst(oldBase.count)
            // 코드가 없던 자막에 코드를 붙인 경우
            let code = (newBase as NSString).pathExtension
            let addsCode = suffix.isEmpty && (2...3).contains(code.count) && code.allSatisfy(\.isLetter)
            guard newBase.hasSuffix(suffix), !addsCode, !newBase.hasPrefix(oldBase + ".") else { return [] }
            newBase = String(newBase.dropLast(suffix.count))
        }
        guard !newBase.isEmpty, newBase != oldBase else { return [] }
        return (namedSubtitles(of: video) + [video]).filter { $0 != url }.map {
            (url: $0, name: newBase + $0.lastPathComponent.dropFirst(oldBase.count))
        }
    }

    private func move(_ source: URL, to destination: URL) throws {
        let manager = FileManager.default
        let isSameFile = destination.lastPathComponent
            .compare(source.lastPathComponent, options: .caseInsensitive) == .orderedSame
        guard isSameFile else { return try manager.moveItem(at: source, to: destination) }
        // 대소문자나 정규화만 다른 이름은 임시 이름을 거쳐 바꾼다
        let temporary = folderURL.appending(path: ".wes-tmp-\(UUID().uuidString)")
        try manager.moveItem(at: source, to: temporary)
        do {
            try manager.moveItem(at: temporary, to: destination)
        } catch {
            try? manager.moveItem(at: temporary, to: source)
            throw error
        }
    }

    /// 열어 둔 탭이 바뀐 이름(폴더면 그 안의 파일까지)을 가리키게 한다. 재생은 그대로 둔다
    private func moveReferences(from old: URL, to new: URL) {
        let trim = { (url: URL) in
            let path = url.path(percentEncoded: false)
            return path.hasSuffix("/") ? String(path.dropLast()) : path
        }
        let oldPath = trim(old), newPath = trim(new)
        let moved = { (url: URL) -> URL in
            let path = url.path(percentEncoded: false)
            if path == oldPath { return new }
            guard path.hasPrefix(oldPath + "/") else { return url }
            return URL(filePath: newPath + path.dropFirst(oldPath.count))
        }
        for url in openVideos.map(\.url) where moved(url) != url { playback.discardWaveform(of: url) }
        if let video, moved(video) != video { playback.renamed(to: moved(video)) }
        openVideos = openVideos.map {
            OpenVideo(url: moved($0.url), subtitles: $0.subtitles.map(moved), subtitle: $0.subtitle.map(moved),
                      isPortrait: $0.isPortrait)
        }
        video = video.map(moved)
        subtitle = subtitle.map(moved)
        let movedChange = { (change: Change) -> Change in
            if case .subtitle(let url) = change { .subtitle(moved(url)) } else { change }
        }
        history = history.map(movedChange)
        redoHistory = redoHistory.map(movedChange)
        documents = Dictionary(documents.map { (moved($0.key), $0.value) }, uniquingKeysWith: { _, new in new })
        // 이름이 바뀐 원본의 변환 상태는 버린다
        for url in conversions.keys where moved(url) != url {
            conversions.removeValue(forKey: url)?.cancel()
        }
    }

    enum CloseChoice { case save, discard, cancel }

    /// 이 탭에만 있는 저장 전 자막이 있으면 묻고 닫는다
    func close(video url: URL,
               confirm: @MainActor ([URL]) -> CloseChoice = AppModel.askSaveBeforeClosing,
               chooseFile: @MainActor (URL) -> URL? = AppModel.askNewSubtitle) {
        guard let tab = openVideos.first(where: { $0.url == url }),
              resolveUnsaved(tab.subtitles, closing: url, confirm: confirm, chooseFile: chooseFile) else { return }
        conversions.removeValue(forKey: url)?.cancel()
        guard let index = openVideos.firstIndex(where: { $0.url == url }) else { return }
        openVideos.remove(at: index)
        // 활성 탭이면 읽기를 먼저 멈추고 버린다
        defer { playback.discardWaveform(of: url) }
        guard url == video else { return }
        // 그 자리의 다음 탭, 없으면 앞 탭
        let next = openVideos.isEmpty ? nil : openVideos[min(index, openVideos.count - 1)].url
        show(video: next)
    }

    private static func askSaveBeforeClosing(_ subtitles: [URL]) -> CloseChoice {
        let alert = NSAlert()
        alert.messageText = "Save the edited subtitles before closing?"
        alert.informativeText = subtitles.map(\.lastPathComponent).joined(separator: "\n")
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        return switch alert.runModal() {
        case .alertFirstButtonReturn: .save
        case .alertThirdButtonReturn: .discard
        default: .cancel
        }
    }

    /// closing 탭 밖에 열려 있지 않은 저장 전 자막을 저장하거나 버린다. 닫아도 되면 true
    private func resolveUnsaved(_ subtitles: [URL], closing: URL, confirm: @MainActor ([URL]) -> CloseChoice,
                                chooseFile: @MainActor (URL) -> URL?) -> Bool {
        let elsewhere = Set(openVideos.filter { $0.url != closing }.flatMap(\.subtitles))
        let unsaved = subtitles.filter { isUnsaved($0) && !elsewhere.contains($0) }
        guard !unsaved.isEmpty else { return true }
        switch confirm(unsaved) {
        case .cancel:
            return false
        case .save:
            // 저장하지 못하거나 이름 정하기를 취소하면 닫지 않는다
            for subtitle in unsaved where !save(subtitle, chooseFile: chooseFile) { return false }
        case .discard:
            for subtitle in unsaved {
                documents[subtitle] = nil
                forgetChanges(of: subtitle)
            }
        }
        return true
    }

    func close(subtitle url: URL,
               confirm: @MainActor ([URL]) -> CloseChoice = AppModel.askSaveBeforeClosing,
               chooseFile: @MainActor (URL) -> URL? = AppModel.askNewSubtitle) {
        var url = url
        guard let video, subtitleTabs.contains(url) else { return }
        // 이름 없는 자막은 저장하면 이름이 바뀐다
        let position = subtitleTabs.firstIndex(of: url)
        guard resolveUnsaved([url], closing: video, confirm: confirm, chooseFile: chooseFile) else { return }
        if let position, subtitleTabs.indices.contains(position) { url = subtitleTabs[position] }
        guard let index = subtitleTabs.firstIndex(of: url),
              let current = openVideos.firstIndex(where: { $0.url == video }) else { return }
        openVideos[current].subtitles.removeAll { $0 == url }
        guard url == subtitle else { return }
        let tabs = subtitleTabs
        select(subtitle: tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)])
    }

    private var selectedItem: FileItem? {
        folder.items.first { $0.url == selection }
    }

    private static func isSamePath(_ url: URL, _ path: String) -> Bool {
        let trim = { (value: String) in value.hasSuffix("/") ? String(value.dropLast()) : value }
        return trim(url.path(percentEncoded: false)) == trim(path)
    }

    private func load(video url: URL?) {
        video = url
        // 마커는 탭을 바꾸면 비워진다
        let isMarkers = { (change: Change) in
            if case .markers = change { true } else { false }
        }
        history.removeAll(where: isMarkers)
        redoHistory.removeAll(where: isMarkers)
        if isVirtual {
            playback.loadVirtual(isPortrait: isPortrait)
            updateVirtualLength()
            return
        }
        let playable = url.flatMap { MediaFolder.needsConversion($0) ? nil : $0 }
        playback.load(playable)
        if let url, playable == nil {
            notify("This format needs conversion: \(url.lastPathComponent)", stays: true)
        }
    }

    /// 가상 영상의 길이는 마지막 자막 끝 + 10초
    private func updateVirtualLength() {
        guard isVirtual else { return }
        let last = cues.map { $0.end ?? $0.start }.max() ?? 0
        playback.setVirtualDuration(Double(last) / 1000 + 10)
    }

    /// 알림은 5초 뒤 지운다. stays(오류 등)는 다음 선택·탭 전환까지 둔다
    private func notify(_ message: String, stays: Bool = false) {
        statusTask?.cancel()
        status = message
        guard !stays, !message.isEmpty else { return }
        statusTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.status = ""
        }
    }

    /// 상태바 왼쪽: 알림, 파일 목록에 포커스가 있으면 잘리지 않은 이름, 아니면 활성 영상 정보
    var statusLine: String {
        if !status.isEmpty { return status }
        if isListFocused, showsSidebar, let selection { return selection.lastPathComponent }
        return videoInfo
    }

    private var videoInfo: String {
        if isVirtual { return "" }
        var parts: [String] = []
        if let size = playback.videoSize { parts.append("\(Int(size.width))×\(Int(size.height))") }
        if let rate = playback.frameRate {
            // 23.976 은 그대로, 25.000 은 25
            parts.append("\(rate.formatted(.number.precision(.fractionLength(0...3)))) fps")
        }
        if let progress = playback.waveformProgress { parts.append("Waveform \(Int(progress * 100))%") }
        return parts.joined(separator: " · ")
    }

    private var document: SubtitleDocument? { subtitle.flatMap { documents[$0] } }
    var subtitleSource: String { document?.source ?? "" }
    /// 코드 보기의 오른쪽
    var comparedSource: String { compareSource.flatMap { documents[$0.url]?.source } ?? "" }

    /// 코드 보기에서 칠할 곳: 선택한 줄이 적힌 부분. other 는 오른쪽(비교 자막)
    func codeSelection(other: Bool) -> NSRange? {
        let url = other ? compareSource?.url : subtitle
        let id = other ? selectedOtherCue : selectedCue
        let source = other ? comparedSource : subtitleSource
        guard let url, let cue = (other ? comparedCues : cues).first(where: { $0.id == id }),
              let range = SubtitleCue.sourceRange(source, extension: url.pathExtension, cue: cue) else { return nil }
        return NSRange(range, in: source)
    }

    /// 상태바에 보여줄 열린 자막의 형식·인코딩·줄바꿈
    var subtitleInfo: (type: String, encoding: String, lineEnding: String)? {
        guard let subtitle, let document else { return nil }
        return (subtitle.pathExtension.uppercased(), document.encoding, document.lineEnding)
    }

    /// 저장할 때 쓸 수 있는 인코딩. 파일의 인코딩이 목록 밖이면 되돌릴 수 있게 같이 보여준다
    var saveEncodings: [String] {
        guard let current = document?.savedEncoding, !SubtitleText.saveEncodings.contains(current)
        else { return SubtitleText.saveEncodings }
        return [current] + SubtitleText.saveEncodings
    }

    /// 표현할 수 없는 글자가 있으면 고를 수 없다
    func canSave(as encoding: String) -> Bool {
        document.map { SubtitleText.encode($0.source, as: encoding) != nil } ?? false
    }

    /// ⌘S 로 저장할 때 바뀐다
    func setEncoding(_ encoding: String) {
        guard let subtitle, canSave(as: encoding) else { return }
        documents[subtitle]?.encoding = encoding
    }

    /// 파일이 섞여 있는(Mixed) 등 목록 밖이면 되돌릴 수 있게 같이 보여준다
    var saveLineEndings: [String] {
        guard let current = document?.savedLineEnding, !SubtitleText.saveLineEndings.contains(current)
        else { return SubtitleText.saveLineEndings }
        return [current] + SubtitleText.saveLineEndings
    }

    /// ⌘S 로 저장할 때 바뀐다
    func setLineEnding(_ lineEnding: String) {
        guard let subtitle else { return }
        documents[subtitle]?.lineEnding = lineEnding
    }

    /// 저장하지 않은 편집이 있으면 버리지 않도록 막는다. 읽지 못한 파일도 다시 열 수 있다
    var canReopen: Bool {
        editingCue == nil && subtitle.map { !Self.isUntitled($0) && !isUnsaved($0) } ?? false
    }

    /// 파일은 그대로 두고 고른 인코딩으로 다시 읽는다
    func reopen(as encoding: String) {
        guard canReopen, let subtitle else { return }
        guard let decoded = (try? Data(contentsOf: subtitle)).flatMap({ SubtitleText.decode($0, as: encoding) }) else {
            notify("Can’t read as \(encoding): \(subtitle.lastPathComponent)", stays: true)
            return
        }
        selectedCue = nil
        forgetChanges(of: subtitle)
        documents[subtitle] = SubtitleDocument(decoded)
        parse()
        notify("")
    }

    /// 상태바에 보여줄 자막 수. 빈 줄도 센다
    var subtitleCount: String? {
        guard document != nil, let type = subtitle?.pathExtension.lowercased(),
              MediaFolder.subtitleExtensions.contains(type) else { return nil }
        let count = visibleCues.count
        return "\(count) subtitle\(count == 1 ? "" : "s")"
    }

    /// 저장하지 않은 변경이 있는 자막
    func isUnsaved(_ url: URL) -> Bool { documents[url]?.isEdited == true }

    /// 드롭다운에 보이는 자막 파일의 상태
    func state(ofSubtitle url: URL) -> CueState {
        if documents[url]?.isNew == true { return .new }
        return isUnsaved(url) ? .modified : .saved
    }

    /// 자막에 든 언어. 둘 이상일 때만 고른다
    var languages: [String] {
        var seen: Set<String> = []
        return cues.map(\.language).filter { !$0.isEmpty && seen.insert($0.uppercased()).inserted }
    }

    /// 고른 언어. 처음에는 한국어, 없으면 첫 번째
    var language: String? {
        get {
            let languages = languages
            if let chosen = document?.language, languages.contains(chosen) { return chosen }
            return languages.first { $0.uppercased().hasPrefix("KR") } ?? languages.first
        }
        set {
            if let subtitle { documents[subtitle]?.language = newValue }
            selectedCue = nil
            reloadCompare()
        }
    }

    /// 표·영상·파형에 보이는 줄
    var visibleCues: [SubtitleCue] {
        guard languages.count > 1, let language else { return cues }
        return cues.filter { $0.language.uppercased() == language.uppercased() }
    }

    var canSave: Bool {
        document?.isEdited == true || (isComparing && compareSource.map { isUnsaved($0.url) } == true)
    }
    var canUndo: Bool { history.contains(where: applies) }
    var canRedo: Bool { redoHistory.contains(where: applies) }
    var hasUnsavedSubtitles: Bool { documents.values.contains { $0.isEdited } }

    /// 시작·종료 시간을 고친다
    func retime(_ cue: SubtitleCue, start: Int, end: Int?) {
        guard let subtitle, let document else { return }
        edit(SubtitleCue.retime(
            document.source, extension: subtitle.pathExtension, cue: cue, start: start, end: end, in: cues))
        parse()
    }

    /// 표에 보이는 줄: 새 줄을 시간 순서에 끼운다
    var tableCues: [SubtitleCue] {
        var result = visibleCues
        if let newCue {
            result.insert(newCue, at: result.firstIndex { $0.start > newCue.start } ?? result.endIndex)
        }
        return result
    }

    /// 새 줄의 시작·종료. endingThere 면 time 에서 끝나고, 아니면 time 에서 시작한다
    private func newTimes(at time: Int, endingThere: Bool) -> (start: Int, end: Int)? {
        let duration = display.newDuration * 1000
        // 넣은 줄을 시작 시간으로 다시 찾으므로 파일에 적히는 값으로 맞춘다
        let time = subtitle.map { SubtitleCue.isASS($0.pathExtension) } == true ? SubtitleCue.assRounded(time) : time
        if endingThere {
            return SubtitleCue.newStart(endingAt: time, duration: duration, in: visibleCues).map { ($0, time) }
        }
        return SubtitleCue.newEnd(at: time, duration: duration, in: visibleCues).map { (time, $0) }
    }

    func canAddCue(at time: Int, endingThere: Bool = false) -> Bool {
        guard editingCue == nil else { return false }
        // 자막이 없으면 새로 만든다
        if let subtitle {
            guard document != nil, MediaFolder.isSubtitle(subtitle) else { return false }
        } else if video.map(MediaFolder.needsConversion) ?? true {
            return false
        }
        return newTimes(at: time, endingThere: endingThere) != nil
    }

    /// 지금 위치에 줄을 넣고 내용 입력을 시작한다. 입력하는 동안 재생은 멈춘다
    func addCue(endingThere: Bool = false) {
        let time = Int((playback.position * 1000).rounded())
        guard canAddCue(at: time, endingThere: endingThere),
              let times = newTimes(at: time, endingThere: endingThere) else { return }
        if playback.isPlaying { playback.togglePlay() }
        if subtitle == nil, !createSubtitle() { return }
        showsCode = false
        newCue = SubtitleCue(id: Self.newCueID, start: times.start, end: times.end, text: "", markup: "",
                             language: language ?? "")
        editingCue = Self.newCueID
        selectedCue = Self.newCueID
    }

    /// 영상 탭은 `영상이름.srt`, 빈 탭은 이름 없는 자막(첫 저장 때 묻는다). 줄을 이어서 넣을 빈 자막이면 true.
    /// 같은 이름의 자막이 이미 있으면 그것을 열기만 한다
    private func createSubtitle() -> Bool {
        guard let video else { return false }
        let url: URL
        if isVirtual {
            // 탭을 닫아 갈 곳이 없어진 이름 없는 자막이 있으면 다시 연다
            let shown = Set(openVideos.flatMap(\.subtitles))
            url = documents.keys.first { Self.isUntitled($0) && !shown.contains($0) }
                ?? URL(string: "wes-new:///\(UUID().uuidString)/Untitled.srt")!
        } else {
            url = video.deletingPathExtension().appendingPathExtension("srt")
        }
        // 이미 있는 파일은 덮어쓰지 않고 연다
        if url.isFileURL, FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            if documents[url]?.isEdited != true { documents[url] = nil }
        } else if documents[url]?.isEdited != true {
            documents[url] = .empty()
            forgetChanges(of: url)
        }
        attach(url, to: video)
        return document?.isNew == true && cues.isEmpty
    }

    private static func isUntitled(_ url: URL) -> Bool { url.scheme == "wes-new" }

    static func askNewSubtitle(in directory: URL) -> URL? {
        let panel = NSSavePanel()
        panel.directoryURL = directory
        panel.nameFieldStringValue = "Untitled.srt"
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 이름 없는 자막을 저장할 곳. 취소하면 nil
    private func chooseDestination(_ chooseFile: @MainActor (URL) -> URL?) -> URL? {
        guard let chosen = chooseFile(folderURL) else { return nil }
        guard chosen.pathExtension.lowercased() != "srt" else { return chosen.standardizedFileURL }
        // 확장자를 붙인 이름은 저장 창이 확인하지 않았으므로 덮어쓸지 묻는다
        let url = chosen.appendingPathExtension("srt").standardizedFileURL
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), !Self.askOverwrite(url) {
            return nil
        }
        return url
    }

    /// 자동 마커는 선택한 자막(끄는 중이면 바뀌는 시작)을 따라다닌다
    private func updateAutoMarker() {
        playback.usesAutoMarker = display.usesAutoMarker
        playback.autoMarker = display.usesAutoMarker ? autoMarkerTime : nil
    }

    /// 선택한 자막의 자동 마커 시간(초). 꺼져 있어도 시간 줄에는 보여준다
    var autoMarkerTime: Double? {
        guard let cue = cues.first(where: { $0.id == selectedCue }) else { return nil }
        let start = draft.flatMap { $0.id == cue.id ? $0.start : nil } ?? cue.start
        return max(Double(start) / 1000 - Double(display.markerLead), 0)
    }

    /// 표에서 방향키나 클릭으로 고른 줄. 그 자막의 시작으로 이동한다
    func selectInTable(_ id: Int?) {
        guard id != selectedCue else { return }
        selectedCue = id
        guard playback.hasItem, let cue = cues.first(where: { $0.id == id }) else { return }
        playback.seek(to: Double(cue.start) / 1000)
    }

    /// time 에 동시에 떠 있는 자막 수. 비교 중이면 많은 쪽. 선택과 같이 시작 직전도 그 자막으로 본다
    func overlapCount(at time: Int) -> Int {
        let time = time + Self.followSlack
        let count = { (cues: [SubtitleCue]) in cues.count { $0.start <= time && time < ($0.end ?? .max) } }
        return max(count(visibleCues), isComparing ? count(comparedCues) : 0)
    }

    /// 겹침 이동의 대상. 비교 중이면 두 자막을 시간순으로 합치고, 같은 시간이면 보는 자막이 앞
    var overlapTargets: [(start: Int, id: SubtitleCue.ID, isOther: Bool)] {
        let targets = { (lanes: SubtitleLanes, isOther: Bool) in
            lanes.overlaps.map { (start: $0.start, id: $0.id, isOther: isOther) }
        }
        guard isComparing else { return targets(barLanes, false) }
        return (targets(barLanes, false) + targets(comparedBarLanes, true))
            .sorted { ($0.start, $0.isOther ? 1 : 0) < ($1.start, $1.isOther ? 1 : 0) }
    }

    /// time 의 앞·뒤에서 가장 가까운 겹침. 재생 중의 앞으로는 방금 지난 곳을 건너뛴다
    func overlap(from time: Int, forward: Bool) -> (start: Int, id: SubtitleCue.ID, isOther: Bool)? {
        guard editingCue == nil else { return nil }
        let targets = overlapTargets
        if forward { return targets.first { $0.start > time + Self.followSlack } }
        let slack = playback.isPlaying ? 1000 : Self.followSlack
        guard let last = targets.last(where: { $0.start < time - slack }) else { return nil }
        return targets.first { $0.start == last.start }
    }

    /// 겹침이 시작하는 곳으로 가서 그 줄을 선택한다
    func jumpToOverlap(forward: Bool) {
        let time = Int((playback.position * 1000).rounded())
        guard let target = overlap(from: time, forward: forward) else { return }
        if target.isOther {
            selectBar(target.id, isOther: true)
            otherTime = target.start
        } else {
            selectedCue = target.id
        }
        // 옮긴 위치를 따라 다른 줄로 넘어가지 않게
        followedTime = target.start
        if playback.hasItem { playback.seek(to: Double(target.start) / 1000) }
        revealCount += 1
    }

    /// 위치를 옮기지 않고 고른다. 비교 자막의 줄은 짝이 있으면 그 행을, 없으면 혼자인 행을 선택한다
    func selectBar(_ id: SubtitleCue.ID?, isOther: Bool) {
        guard isOther else {
            selectedCue = id
            if id == nil { otherSelection = nil }
            return
        }
        let row = id.flatMap { id in
            CompareRow.pair(tableCues, comparedCues).first { $0.other?.id == id }
        }
        selectedCue = row?.cue?.id
        otherSelection = row?.cue == nil ? row?.id : nil
    }

    /// 선택한 줄(없으면 재생 위치)의 시작에서 minutes 분 이상 떨어진 가장 가까운 줄로.
    /// 그만큼 남지 않았으면 첫 줄·마지막 줄
    func jump(minutes: Int, forward: Bool) {
        let rows = visibleCues
        let from = rows.first { $0.id == selectedCue }?.start ?? Int((playback.position * 1000).rounded())
        let step = minutes * 60_000
        let target = forward
            ? rows.first { $0.start >= from + step } ?? rows.last
            : rows.last { $0.start <= from - step } ?? rows.first
        guard let target else { return }
        selectInTable(target.id)
        revealCount += 1
    }

    /// 입력하는 동안 재생은 멈춘다
    func editText(of id: Int) {
        guard editingCue == nil, cues.contains(where: { $0.id == id }) else { return }
        if playback.isPlaying { playback.togglePlay() }
        editingCue = id
    }

    func editOtherText(of id: Int) {
        guard editingCue == nil, comparedCues.contains(where: { $0.id == id }) else { return }
        if playback.isPlaying { playback.togglePlay() }
        editingCue = CompareRow.otherOnlyID + id
    }

    private func finishEditingOther(_ id: Int, _ text: String?) {
        editingCue = nil
        guard let text, let source = compareSource, let document = documents[source.url],
              let cue = comparedCues.first(where: { $0.id == id }) else { return }
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
        guard content != cue.markup else { return }
        edit(SubtitleCue.retext(document.source, extension: source.url.pathExtension, cue: cue, text: content),
             of: source.url)
        parse()
    }

    /// 비교 자막의 시간을 고친다 (파형의 막대)
    func retimeOther(_ cue: SubtitleCue, start: Int, end: Int?) {
        guard let source = compareSource, let document = documents[source.url] else { return }
        edit(SubtitleCue.retime(document.source, extension: source.url.pathExtension, cue: cue,
                                start: start, end: end, in: comparedAll), of: source.url)
        parse()
    }

    func state(ofOther cue: SubtitleCue) -> CueState {
        if comparedNew.contains(cue.id) { return .new }
        return comparedModified.contains(cue.id) ? .modified : .saved
    }

    /// 비교 자막에서 선택된 줄: 혼자인 행을 골랐거나, 선택한 줄의 짝
    var selectedOtherCue: Int? {
        if let otherSelection { return otherSelection - CompareRow.otherOnlyID }
        guard let selectedCue else { return nil }
        return CompareRow.pair(tableCues, comparedCues).first { $0.cue?.id == selectedCue }?.other?.id
    }

    /// nil 이면 취소. 비운 줄도 그대로 남고 저장한다 (지우기는 ⌫)
    /// advances 면(Return 으로 확정) 다음 줄을 선택한다
    func finishEditing(_ text: String?, advances: Bool = false) {
        guard let id = editingCue else { return }
        if id >= CompareRow.otherOnlyID { return finishEditingOther(id - CompareRow.otherOnlyID, text) }
        defer {
            if advances, text != nil { selectNext(after: id == Self.newCueID ? selectedCue : id) }
        }
        let added = newCue
        editingCue = nil
        newCue = nil
        if added != nil { selectedCue = nil }
        guard let subtitle, let document, let text else { return }
        let type = subtitle.pathExtension
        // 공백뿐이면 빈 줄
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
        if id == Self.newCueID, let added, let end = added.end {
            edit(SubtitleCue.insert(
                document.source, extension: type, start: added.start, end: end,
                text: content, language: added.language))
            parse()
            // ASS 는 같은 시간에 시작하는 줄이 있을 수 있다
            let started = visibleCues.filter { $0.start == added.start }
            selectedCue = (started.first { $0.markup == content } ?? started.first)?.id
        } else if let cue = cues.first(where: { $0.id == id }), content != cue.markup {
            edit(SubtitleCue.retext(document.source, extension: type, cue: cue, text: content))
            parse()
        }
    }

    /// 재생 위치가 바뀌면 그 자막을 선택한다 (영상 칸이 주기적으로 부른다).
    /// 위치가 그대로면 손으로 고른 줄을 두고, 자막 사이에서는 직전 선택을 남긴다
    func followPlayback() {
        guard playback.hasItem, editingCue == nil, draft == nil else { return }
        let time = Int((playback.position * 1000).rounded())
        guard time != followedTime else { return }
        followedTime = time
        // 비교 쪽에만 있는 행을 고른 채로, 그 시간에 걸친 다른 줄로 넘어가지 않는다
        if otherSelection != nil, let otherTime, abs(time - otherTime) <= Self.followSlack * 2 { return }
        // 자동 마커에서 선택한 자막 시작까지는 그 자막의 구간이다. 아니면 앞 자막으로 마커가 밀려난다
        if display.usesAutoMarker, let cue = cues.first(where: { $0.id == selectedCue }),
           time >= cue.start - display.markerLead * 1000 - Self.followSlack, time < cue.start { return }
        // 프레임 단위로 시작 직전에 멈출 수 있어 조금 앞당겨 본다. 겹치면 나중에 시작한 줄
        let current = visibleCues
            .filter { $0.start <= time + Self.followSlack && time < ($0.end ?? .max) }
            .max { $0.start < $1.start }
        if let current, current.id != selectedCue { selectedCue = current.id }
    }

    /// 마지막 줄이면 그대로 둔다
    private func selectNext(after id: Int?) {
        guard let index = tableCues.firstIndex(where: { $0.id == id }) else { return }
        selectInTable(tableCues[min(index + 1, tableCues.count - 1)].id)
    }

    /// 선택한 줄과 바로 앞·뒤 줄. 둘 다 끝 시간이 있어야 한다
    private func swapPair(next: Bool) -> (first: SubtitleCue, second: SubtitleCue)? {
        let rows = visibleCues
        guard editingCue == nil, let index = rows.firstIndex(where: { $0.id == selectedCue }) else { return nil }
        let other = next ? index + 1 : index - 1
        guard rows.indices.contains(other) else { return nil }
        let first = rows[min(index, other)], second = rows[max(index, other)]
        return first.end != nil && second.end != nil ? (first, second) : nil
    }

    func canSwap(next: Bool) -> Bool { swapPair(next: next) != nil }

    /// 앞·뒤 줄과 순서를 바꾼다. 옮긴 줄은 선택된 채로 남는다
    func swap(next: Bool) {
        guard let pair = swapPair(next: next), let subtitle, let document else { return }
        edit(SubtitleCue.swap(
            document.source, extension: subtitle.pathExtension, first: pair.first, second: pair.second))
        selectedCue = next ? pair.second.id : pair.first.id
        parse()
    }

    var canDelete: Bool {
        editingCue == nil && !showsCode && visibleCues.contains { $0.id == selectedCue }
    }

    /// 선택한 줄을 지우고 다음 줄(마지막이면 앞 줄)을 선택한다. 재생 위치는 그대로
    func deleteSelected() {
        guard canDelete, let subtitle, let document,
              let index = visibleCues.firstIndex(where: { $0.id == selectedCue }) else { return }
        let cue = visibleCues[index]
        // 줄이 줄면 번호가 밀린다
        selectedCue = nil
        edit(SubtitleCue.delete(document.source, extension: subtitle.pathExtension, cue: cue))
        parse()
        let rows = visibleCues
        selectedCue = rows.isEmpty ? nil : rows[min(index, rows.count - 1)].id
    }

    /// 선택한 줄과 앞·뒤 줄
    private func mergePair(next: Bool) -> (index: Int, first: SubtitleCue, second: SubtitleCue)? {
        let rows = visibleCues
        guard editingCue == nil, let index = rows.firstIndex(where: { $0.id == selectedCue }) else { return nil }
        let other = next ? index + 1 : index - 1
        guard rows.indices.contains(other) else { return nil }
        return (min(index, other), rows[min(index, other)], rows[max(index, other)])
    }

    func canMerge(next: Bool) -> Bool { mergePair(next: next) != nil }

    /// 합친 줄을 선택한 채로 둔다
    func merge(next: Bool) {
        guard let pair = mergePair(next: next), let subtitle, let document else { return }
        selectedCue = nil
        edit(SubtitleCue.merge(
            document.source, extension: subtitle.pathExtension, first: pair.first, second: pair.second))
        parse()
        if visibleCues.indices.contains(pair.index) { selectedCue = visibleCues[pair.index].id }
    }

    var canAdjust: Bool { editingCue == nil && document != nil && !cues.isEmpty }

    var canConvertToSRT: Bool {
        editingCue == nil && subtitle?.pathExtension.lowercased() == "smi" && !visibleCues.isEmpty
    }

    /// 보고 있는 SMI 를 같은 폴더의 UTF-8 SRT 로 만든다. 저장 전의 편집도 담고,
    /// 언어가 여럿이면 고른 언어만 `이름.ko.srt` 로. 만든 파일은 열지 않는다
    func convertToSRT(confirmsOverwrite: @MainActor (URL) -> Bool = AppModel.askOverwrite) {
        guard canConvertToSRT, let subtitle, let document else { return }
        var name = subtitle.deletingPathExtension().lastPathComponent
        if languages.count > 1, let language { name += "." + SubtitleCue.languageCode(ofClass: language) }
        let output = subtitle.deletingLastPathComponent().appending(path: "\(name).srt")
        if FileManager.default.fileExists(atPath: output.path(percentEncoded: false)),
           !confirmsOverwrite(output) { return }
        let text = SubtitleCue.srtSource(visibleCues, duration: display.newDuration * 1000,
                                         newline: document.lineEnding == "CRLF" ? "\r\n" : "\n")
        do {
            try Data(text.utf8).write(to: output, options: .atomic)
        } catch {
            notify("Can’t save \(output.lastPathComponent): \(error.localizedDescription)", stays: true)
            return
        }
        reload()
        notify("Converted: \(output.lastPathComponent)")
    }

    /// 영상을 숨길 수 있는 탭: 재생할 영상과 자막이 있을 때
    var canHideVideo: Bool { subtitle != nil && video.map { !MediaFolder.needsConversion($0) } == true }

    var canDuplicate: Bool { editingCue == nil && document != nil && !visibleCues.isEmpty }

    static func askDuplicate(in directory: URL, name: String) -> URL? {
        let panel = NSSavePanel()
        panel.directoryURL = directory
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 보고 있는 자막을 저장 전의 편집까지 UTF-8 SRT 새 파일로 복사해 같은 탭에 연다. 원본은 그대로.
    /// SMI 는 고른 언어만, ASS 는 태그를 뺀 글자만 담는다
    func duplicate(chooseFile: @MainActor (URL, String) -> URL? = AppModel.askDuplicate) {
        guard canDuplicate, let subtitle, let document else { return }
        // 이름은 영상 이름(빈 탭이면 자막 이름에서 언어 코드를 뗀 것)에 다른 언어 코드를 붙여 제안한다
        let stem = subtitle.deletingPathExtension()
        let named = isVirtual ? nil : video?.deletingPathExtension().lastPathComponent
        let base = named ?? (stem.pathExtension.count == 2 ? stem.deletingPathExtension() : stem).lastPathComponent
        let code = stem.pathExtension.lowercased() == "en" ? "ko" : "en"
        let directory = Self.isUntitled(subtitle) ? folderURL : subtitle.deletingLastPathComponent()
        guard let output = chooseDestination({ _ in chooseFile(directory, "\(base).\(code).srt") }) else { return }
        let path = { (url: URL) in url.standardizedFileURL.path(percentEncoded: false).lowercased() }
        // 열려 있는 자막은 편집 상태와 어긋나므로 덮어쓰지 않는다
        if ([subtitle] + openVideos.flatMap(\.subtitles)).contains(where: { path($0) == path(output) }) {
            notify("Can’t duplicate: “\(output.lastPathComponent)” is open in a tab", stays: true)
            return
        }
        let newline = document.lineEnding == "CRLF" ? "\r\n" : "\n"
        // SRT 는 원문을 그대로, 나머지는 SRT 로 바꿔서
        let text = subtitle.pathExtension.lowercased() == "srt"
            ? SubtitleText.saveLineEndings.contains(document.lineEnding)
                ? SubtitleText.convert(document.source, toLineEnding: document.lineEnding) : document.source
            : SubtitleCue.srtSource(visibleCues, duration: display.newDuration * 1000, newline: newline)
        do {
            try Data(text.utf8).write(to: output, options: .atomic)
        } catch {
            notify("Can’t save \(output.lastPathComponent): \(error.localizedDescription)", stays: true)
            return
        }
        documents[output] = nil
        forgetChanges(of: output)
        reload()
        // 목록에 있는 URL 로 열어야 같은 파일로 알아본다
        let listed = folder.subtitles.first { path($0) == path(output) } ?? output
        attach(listed, to: video)
        notify("Duplicated: \(output.lastPathComponent)")
    }

    private static func askOverwrite(_ url: URL) -> Bool {
        let alert = NSAlert()
        alert.messageText = "“\(url.lastPathComponent)” already exists. Replace it?"
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// 두 마커가 있으면 그 구간(밀리초). 자동 마커를 써도 같다
    var adjustRange: Range<Int>? {
        playback.targetSpan.map {
            let upper = $0.upperBound.isFinite ? Int(($0.upperBound * 1000).rounded()) : .max
            return Int(($0.lowerBound * 1000).rounded())..<upper
        }
    }

    /// Convert with Marker 의 기준: 첫 자막 시작(고정), 선택한 자막, 시작 마커(밀리초).
    /// 선택 자막과 마커가 첫 자막보다 뒤여야 한다. 빈 탭은 대사를 찾을 수 없어 없다
    var markerAnchor: (first: Int, cue: SubtitleCue, marker: Int)? {
        guard canAdjust, !isVirtual, let marker = playback.marker,
              let first = cues.map(\.start).min(),
              let cue = cues.first(where: { $0.id == selectedCue }), cue.start > first else { return nil }
        let time = Int((marker * 1000).rounded())
        return time > first ? (first, cue, time) : nil
    }

    /// 적용할 수 없는 이유
    func failure(of adjust: TimeAdjust) -> TimeAdjust.Failure? {
        guard let subtitle, let document else { return nil }
        do {
            _ = try adjust.apply(to: document.source, extension: subtitle.pathExtension)
            return nil
        } catch {
            return error
        }
    }

    func apply(_ adjust: TimeAdjust) {
        guard canAdjust, let subtitle, let document,
              let source = try? adjust.apply(to: document.source, extension: subtitle.pathExtension),
              source != document.source else { return }
        // SMI 는 SYNC 가 늘 수 있어 번호가 밀린다
        selectedCue = nil
        edit(source)
        parse()
    }

    var markers: Markers { Markers(start: playback.marker, end: playback.endMarker) }

    /// 마커를 찍거나 끌거나 지운 뒤에 부른다. before 는 그 전 위치
    func recordMarkers(since before: Markers) {
        if markers != before { record(.markers(before)) }
    }

    /// 보고 있는 자막의 편집과 이 탭의 마커를 한 순서로 되돌린다
    func undo() {
        guard let index = history.lastIndex(where: applies) else { return }
        switch history.remove(at: index) {
        case .subtitle(let url):
            // 줄이 늘거나 줄면 번호가 밀린다
            let before = visibleCues
            selectedCue = nil
            documents[url]?.undo()
            redoHistory.append(.subtitle(url))
            parse()
            if url == subtitle { selectChange(from: before) }
        case .markers(let before):
            redoHistory.append(.markers(markers))
            restore(before)
        }
    }

    func redo() {
        guard let index = redoHistory.lastIndex(where: applies) else { return }
        switch redoHistory.remove(at: index) {
        case .subtitle(let url):
            let before = visibleCues
            selectedCue = nil
            documents[url]?.redo()
            history.append(.subtitle(url))
            parse()
            if url == subtitle { selectChange(from: before) }
        case .markers(let after):
            history.append(.markers(markers))
            restore(after)
        }
    }

    /// 되돌리거나 다시 한 뒤 달라진 첫 줄을 선택한다. 선택이 없으면 방향키가 표의 끝으로 간다
    private func selectChange(from before: [SubtitleCue]) {
        let rows = visibleCues
        guard !rows.isEmpty else { return }
        let isSame = { (a: SubtitleCue, b: SubtitleCue) in
            a.start == b.start && a.end == b.end && a.markup == b.markup
        }
        let index = zip(before, rows).prefix { isSame($0, $1) }.count
        // 다른 언어만 되돌렸으면 그대로 둔다
        if index == rows.count, before.count == rows.count { return }
        selectedCue = rows[min(index, rows.count - 1)].id
        revealCount += 1
    }

    /// 지금 자막의 편집과 마커만. 자동 마커를 쓰는 동안 직접 마커는 건드리지 않는다
    private func applies(_ change: Change) -> Bool {
        switch change {
        case .subtitle(let url): url == subtitle || (isComparing && url == compareSource?.url)
        case .markers: !display.usesAutoMarker
        }
    }

    private func restore(_ markers: Markers) {
        playback.marker = markers.start
        playback.endMarker = markers.end
    }

    private func record(_ change: Change) {
        redoHistory.removeAll(where: applies)
        history.append(change)
    }

    /// url 이 없으면 보고 있는 자막
    private func edit(_ source: String, of url: URL? = nil) {
        guard let url = url ?? subtitle, let old = documents[url]?.source, old != source else { return }
        documents[url]?.edit(source)
        record(.subtitle(url))
    }

    /// 다시 읽은 자막의 편집 기록은 버린다
    private func forgetChanges(of url: URL) {
        let isOf = { (change: Change) in
            if case .subtitle(let changed) = change { changed == url } else { false }
        }
        history.removeAll(where: isOf)
        redoHistory.removeAll(where: isOf)
    }

    func save(chooseFile: @MainActor (URL) -> URL? = AppModel.askNewSubtitle) {
        let other = isComparing ? compareSource?.url : nil
        if let subtitle, isUnsaved(subtitle) { save(subtitle, chooseFile: chooseFile) }
        if let other, isUnsaved(other) { save(other, chooseFile: chooseFile) }
    }

    /// 전부 저장했으면 true
    func saveAll() -> Bool {
        documents.filter { $0.value.isEdited }.keys.reduce(true) {
            save($1, chooseFile: AppModel.askNewSubtitle) && $0
        }
    }

    @discardableResult
    private func save(_ url: URL, chooseFile: @MainActor (URL) -> URL?) -> Bool {
        guard var document = documents[url] else { return true }
        var destination = url
        if Self.isUntitled(url) {
            guard let chosen = chooseDestination(chooseFile) else { return false }
            destination = chosen
        }
        let isNew = document.isNew
        do {
            try document.save(to: destination)
        } catch {
            notify("Can’t save \(destination.lastPathComponent): \(error.localizedDescription)", stays: true)
            return false
        }
        documents[url] = document
        if destination != url { rename(subtitle: url, to: destination) }
        // 새로 생긴 파일을 목록에 보여준다
        if isNew { reload() }
        if destination == subtitle { parse() }
        notify("Saved: \(destination.lastPathComponent)")
        return true
    }

    /// 이름을 정한 자막을 열린 곳마다 바꾼다. 같은 파일을 열어 둔 것이 있으면 저장한 것이 대신한다
    private func rename(subtitle old: URL, to new: URL) {
        documents[new] = nil
        forgetChanges(of: new)
        moveReferences(from: old, to: new)
        for index in openVideos.indices {
            var seen: Set<URL> = []
            openVideos[index].subtitles.removeAll { !seen.insert($0).inserted }
        }
    }

    func state(of cue: SubtitleCue) -> CueState {
        if newCues.contains(cue.id) { return .new }
        return modifiedCues.contains(cue.id) ? .modified : .saved
    }

    private func parse() {
        draft = nil
        otherSelection = nil
        modifiedCues = []
        newCues = []
        deletions = Deletions()
        defer { reloadCompare() }
        guard let subtitle, let document else {
            cues = []
            return
        }
        cues = SubtitleCue.parse(document.source, extension: subtitle.pathExtension)
        (modifiedCues, newCues, deletions) = changes(in: cues, of: document, extension: subtitle.pathExtension)
    }

    /// 저장한 줄과 하나씩 짝짓는다: 똑같은 것, 내용이 같은 것, 시간이 겹치는 것 순. 짝이 없으면 새 줄
    private func changes(in cues: [SubtitleCue], of document: SubtitleDocument,
                         extension type: String) -> (modified: Set<Int>, new: Set<Int>, deleted: Deletions) {
        guard document.isEdited else { return ([], [], Deletions()) }
        let original = SubtitleCue.parse(document.saved, extension: type)
        var saved = original
        var rest = cues
        /// 저장한 줄 번호 → 지금의 줄 번호
        var pairs: [Int: Int] = [:]
        let match = { (isSame: (SubtitleCue, SubtitleCue) -> Bool) -> [Int] in
            var matched: [Int] = []
            rest.removeAll { cue in
                guard let index = saved.firstIndex(where: { $0.language == cue.language && isSame($0, cue) })
                else { return false }
                pairs[saved.remove(at: index).id] = cue.id
                matched.append(cue.id)
                return true
            }
            return matched
        }
        _ = match { $0.start == $1.start && $0.end == $1.end && $0.markup == $1.markup }
        let modified = Set(match { $0.markup == $1.markup }
            + match { $0.start < $1.end ?? .max && $1.start < $0.end ?? .max })
        return (modified, Set(rest.map(\.id)), Deletions(original, pairs: pairs))
    }

    func select(subtitle url: URL?) {
        if let current = openVideos.firstIndex(where: { $0.url == video }) {
            openVideos[current].subtitle = url
        }
        if url != subtitle {
            selectedCue = nil
            editingCue = nil
            newCue = nil
        }
        subtitle = url
        parse()
        guard let url else { return }
        load(document: url)
        parse()
    }

    /// 파일을 읽어 문서를 만든다. 편집 중이거나 그대로면 있던 것을 둔다
    private func load(document url: URL) {
        let data = try? Data(contentsOf: url)
        let decoded = data.flatMap(SubtitleText.decode)
        // 저장 전이거나 파일이 그대로면 편집·되돌리기 상태를 이어 쓴다.
        // 다른 인코딩으로 다시 연 것은 그 인코딩으로 견준다
        let isSame = { (document: SubtitleDocument) in
            data.flatMap { SubtitleText.decode($0, as: document.savedEncoding) }?.text == document.saved
                || decoded?.text == document.saved
        }
        if let document = documents[url], document.isNew || document.isEdited || isSame(document) {
        } else if let decoded {
            forgetChanges(of: url)
            documents[url] = SubtitleDocument(decoded)
        } else {
            forgetChanges(of: url)
            documents[url] = nil
            notify("Can’t read the subtitle: \(url.lastPathComponent)", stays: true)
        }
    }

    // MARK: - 비교

    private var tab: OpenVideo? { openVideos.first { $0.url == video } }

    private func updateTab(_ change: (inout OpenVideo) -> Void) {
        guard let index = openVideos.firstIndex(where: { $0.url == video }) else { return }
        change(&openVideos[index])
    }

    var isComparing: Bool {
        get { tab?.comparing == true && subtitleChoices.count > 1 }
        set {
            updateTab { $0.comparing = newValue }
            reloadCompare()
        }
    }

    /// 보고 있는 자막의 목록 항목
    var currentSource: CompareSource? {
        subtitle.map { CompareSource(url: $0, language: languages.count > 1 ? language : nil) }
    }

    /// 고른 비교 자막. 처음이거나 없어졌으면 보는 것이 아닌 첫 번째
    var compareSource: CompareSource? {
        get {
            tab?.compared.flatMap { subtitleChoices.contains($0) ? $0 : nil }
                ?? subtitleChoices.first { $0 != currentSource } ?? subtitleChoices.first
        }
        set {
            updateTab { $0.compared = newValue }
            reloadCompare()
        }
    }

    /// 자막 드롭다운에서 고른다
    func choose(_ source: CompareSource) {
        // 처음 고른 비교 자막이 왼쪽 선택을 따라 바뀌지 않게 잡아 둔다
        if isComparing, let other = compareSource { updateTab { $0.compared = other } }
        select(subtitle: source.url)
        if let chosen = source.language { language = chosen }
    }

    private func reloadCompare() {
        let isSMI = { (url: URL) in url.pathExtension.lowercased() == "smi" }
        subtitleChoices = subtitle == nil ? [] : subtitleTabs.flatMap { url -> [CompareSource] in
            var names = url == subtitle ? languages : []
            // SMI 만 언어를 알아보려고 읽는다
            if url != subtitle, isSMI(url) {
                load(document: url)
                var seen: Set<String> = []
                names = documents[url].map { SubtitleCue.parse($0.source, extension: "smi") }?
                    .map(\.language).filter { !$0.isEmpty && seen.insert($0.uppercased()).inserted } ?? []
            }
            return names.count > 1 ? names.map { CompareSource(url: url, language: $0) } : [CompareSource(url: url)]
        }
        comparedCues = []
        comparedAll = []
        comparedModified = []
        comparedNew = []
        comparedDeletions = Deletions()
        // 자막을 읽거나 고치거나 언어를 바꿀 때는 모두 여기를 지난다
        defer {
            barLanes = SubtitleLanes(visibleCues)
            comparedBarLanes = SubtitleLanes(comparedCues)
        }
        guard isComparing, let source = compareSource else { return }
        if source.url != subtitle { load(document: source.url) }
        guard let document = documents[source.url] else { return }
        let type = source.url.pathExtension
        comparedAll = SubtitleCue.parse(document.source, extension: type)
        (comparedModified, comparedNew, comparedDeletions) = changes(in: comparedAll, of: document, extension: type)
        comparedCues = source.language.map { name in
            comparedAll.filter { $0.language.uppercased() == name.uppercased() }
        } ?? comparedAll
    }

    /// 비교 자막에만 있는 행을 고르면 그 시간으로 간다
    func seek(toOther cue: SubtitleCue) {
        selectedCue = nil
        otherTime = cue.start
        if playback.hasItem { playback.seek(to: Double(cue.start) / 1000) }
    }
}
