import Foundation
import Observation

/// 폴더의 mkv 전체를 같은 옵션으로 하나씩 변환·추출한다. 자막은 트랙이 아니라 저장 이름의 종류로 고른다
@Observable
final class BatchConversion {
    typealias Kind = MediaConverter.SubtitleKind

    /// 항목 아래 한 줄. 이 종류의 자막이 없는 파일은 output 이 nil
    struct Line {
        let source: URL
        let output: URL?
    }

    let directory: URL
    private(set) var urls: [URL] = []
    /// 읽은 파일. 읽는 중에는 nil
    private(set) var files: [Conversion]?
    private(set) var readCount = 0
    var convertsVideo = true { didSet { apply() } }
    var overwrites = false { didSet { apply() } }
    var formats: Set<MediaConverter.SubtitleFormat> { didSet { apply() } }
    var selectedKinds: Set<Kind> = [] { didSet { apply() } }
    /// 처리 중인 파일의 위치
    private(set) var current: Int?
    private(set) var message: String?
    private var unreadable: [String] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var onFinish: ((_ summary: String) -> Void)?

    init(directory: URL, formats: Set<MediaConverter.SubtitleFormat>) {
        self.directory = directory
        self.formats = formats
    }

    static func targets(in directory: URL) -> [URL] {
        (try? MediaFolder(contentsOf: directory))?.videos.filter(MediaFolder.needsConversion) ?? []
    }

    var isRunning: Bool { current != nil }
    var currentFile: Conversion? { current.flatMap { files?[$0] } }
    var canStart: Bool { !isRunning && files?.contains { $0.canStart } == true }

    func load() async {
        urls = Self.targets(in: directory)
        var read: [Conversion] = []
        for url in urls {
            let file = Conversion(source: url)
            await file.load()
            if Task.isCancelled { return }
            if file.info == nil { unreadable.append(url.lastPathComponent) }
            read.append(file)
            readCount = read.count
        }
        files = read
        apply()
        if !unreadable.isEmpty { message = "Can’t read: \(unreadable.joined(separator: ", "))" }
    }

    /// 폴더에 있는 글자 자막의 종류
    var kinds: [Kind] {
        Set((files ?? []).flatMap { $0.info?.subtitles ?? [] }.filter(MediaConverter.isText).map(Kind.init)).sorted()
    }

    /// 파일 순서대로 만들 파일. 자막이 없는 파일도 한 줄
    func lines(for kind: Kind) -> [Line] {
        (files ?? []).filter { $0.info != nil }.flatMap { file in
            let tracks = (file.info?.subtitles ?? []).filter { Kind($0) == kind }
            if tracks.isEmpty { return [Line(source: file.source, output: nil)] }
            return tracks.flatMap(file.outputs(for:)).map { Line(source: file.source, output: $0.url) }
        }
    }

    /// 파일마다 한 줄. 만들 것이 없으면 nil
    var command: String? {
        let lines = (files ?? []).compactMap(\.command)
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private func apply() {
        guard !isRunning else { return }
        for file in files ?? [] {
            file.formats = formats
            file.convertsVideo = convertsVideo
            file.overwrites = overwrites
            file.selectedSubtitles = Set((file.info?.subtitles ?? [])
                .filter { MediaConverter.isText($0) && selectedKinds.contains(Kind($0)) }
                .map(\.index))
        }
    }

    func start() {
        guard canStart, let files else { return }
        message = nil
        current = 0
        task = Task {
            var done = 0, skipped = 0
            var failures: [String] = []
            for (index, file) in files.enumerated() {
                if Task.isCancelled { break }
                current = index
                guard file.info != nil else { continue }
                guard file.canStart else { skipped += 1; continue }
                if await file.run() {
                    done += 1
                } else if !Task.isCancelled {
                    failures.append("\(file.source.lastPathComponent): \(file.message ?? "")")
                }
            }
            let isCancelled = Task.isCancelled
            current = nil
            let failed = failures.count + unreadable.count
            let summary = [isCancelled ? "Canceled" : nil, "Done \(done)",
                           skipped > 0 ? "Skipped \(skipped)" : nil, failed > 0 ? "Failed \(failed)" : nil]
                .compactMap { $0 }.joined(separator: " · ")
            message = ([summary] + failures + unreadable.map { "\($0): Can’t read the file" })
                .joined(separator: "\n")
            if isCancelled {
                apply()
            } else {
                convertsVideo = false
                selectedKinds = []
                overwrites = false
            }
            onFinish?(summary)
        }
    }

    func cancel() {
        task?.cancel()
    }
}
