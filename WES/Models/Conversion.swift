import Foundation
import Observation

/// mkv 하나의 변환·추출 선택과 진행 상태
@Observable
final class Conversion {
    let source: URL
    /// 이미 있는 자막 파일을 다시 만든다. mp4 는 덮어쓰지 않는다
    var overwrites = false
    private(set) var tools: MediaConverter.Tools?
    private(set) var info: MediaConverter.Info?
    private(set) var subtitleNames: [Int: String] = [:]
    var convertsVideo = false
    var selectedSubtitles: Set<Int> = []
    /// 고른 자막을 어떤 형식으로 뽑을지
    var formats: Set<MediaConverter.SubtitleFormat> = []
    /// 진행 중인 위치·속도·만든 크기
    private(set) var time: Double = 0
    private(set) var speed: String?
    private(set) var size: Int64 = 0
    private(set) var progress: Double?
    private(set) var message: String?
    /// 폴더 전체를 처리할 때. 끄면 nil
    private(set) var batch: BatchConversion?
    /// 끈 일괄 처리. 다시 켜면 고른 것을 이어 쓴다
    @ObservationIgnored private var savedBatch: BatchConversion?
    /// 같은 폴더의 mkv 수
    private(set) var folderCount = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var batchLoad: Task<Void, Never>?
    @ObservationIgnored var onBatchFinish: ((_ summary: String) -> Void)?
    @ObservationIgnored var onFinish: (() -> Void)?

    init(source: URL) {
        self.source = source
    }

    var isRunning: Bool { progress != nil }
    var videoOutput: URL { source.deletingPathExtension().appendingPathExtension("mp4") }

    /// 고른 형식으로 만들 파일. SubRip 은 원본이 SRT 라 하나만
    func outputs(for track: MediaConverter.Track) -> [MediaConverter.SubtitleOutput] {
        guard let name = subtitleNames[track.index] else { return [] }
        let directory = source.deletingLastPathComponent()
        var result: [MediaConverter.SubtitleOutput] = []
        for format in MediaConverter.SubtitleFormat.allCases where formats.contains(format) {
            guard let type = format == .srt ? "srt" : MediaConverter.originalExtension(track) else { continue }
            let url = directory.appending(path: "\(name).\(type)")
            if !result.contains(where: { $0.url == url }) {
                result.append(.init(track: track.index, format: format, url: url))
            }
        }
        return result
    }

    /// 파일명이 같으면 이미 있는 것으로 본다
    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private var pendingSubtitles: [MediaConverter.SubtitleOutput] {
        (info?.subtitles ?? []).filter { selectedSubtitles.contains($0.index) }
            .flatMap(outputs(for:))
            .filter { overwrites || !Self.exists($0.url) }
    }

    private var isVideoPending: Bool {
        convertsVideo && info?.video != nil && !Self.exists(videoOutput)
    }

    var canStart: Bool { !isRunning && (isVideoPending || !pendingSubtitles.isEmpty) }

    /// 지금 고른 것을 만드는 ffmpeg 명령. 만들 것이 없으면 nil
    var command: String? {
        guard let info else { return nil }
        let video = isVideoPending ? videoOutput : nil
        let subtitles = pendingSubtitles
        guard video != nil || !subtitles.isEmpty else { return nil }
        // 덮어쓸 파일이 있을 때만 -y
        return MediaConverter.command(input: source, info: info, video: video,
                                      subtitles: subtitles,
                                      overwrites: subtitles.contains { Self.exists($0.url) })
    }

    /// ffmpeg 를 찾고 파일을 읽는다. 기본 선택은 mp4 변환만
    func load() async {
        guard info == nil else { return }
        tools = MediaConverter.findTools()
        guard let tools else { return }
        message = nil
        do {
            let info = try await MediaConverter.probe(source, tools: tools)
            subtitleNames = MediaConverter.subtitleNames(for: source, tracks: info.subtitles)
            self.info = info
            folderCount = BatchConversion.targets(in: source.deletingLastPathComponent()).count
            convertsVideo = !Self.exists(videoOutput)
            selectedSubtitles = []
        } catch is CancellationError {
        } catch {
            message = "Can’t read the file: \(error.localizedDescription)"
        }
    }

    /// 켜고 꺼도 고른 형식·덮어쓰기·자막이 그대로 이어진다
    func setBatch(_ isOn: Bool) {
        guard isOn != (batch != nil) else { return }
        let tracks = (info?.subtitles ?? []).filter(MediaConverter.isText)
        guard isOn else {
            if let batch {
                batchLoad?.cancel()
                formats = batch.formats
                overwrites = batch.overwrites
                selectedSubtitles = Set(tracks.filter { batch.selectedKinds.contains(.init($0)) }.map(\.index))
                savedBatch = batch
            }
            batch = nil
            return
        }
        let directory = source.deletingLastPathComponent()
        let selected = tracks.filter { selectedSubtitles.contains($0.index) }.map(MediaConverter.SubtitleKind.init)
        // 이 파일에 없는 종류의 선택은 남기고, 있는 종류는 지금 화면의 선택을 따른다
        let kinds = (savedBatch?.selectedKinds ?? [])
            .subtracting(tracks.map(MediaConverter.SubtitleKind.init))
            .union(selected)
        let batch: BatchConversion
        if let savedBatch, savedBatch.files != nil, savedBatch.urls == BatchConversion.targets(in: directory) {
            batch = savedBatch
        } else {
            batch = BatchConversion(directory: directory, formats: formats)
            batch.convertsVideo = savedBatch?.convertsVideo ?? true
            batch.onFinish = { [weak self] in self?.onBatchFinish?($0) }
            batchLoad = Task { await batch.load() }
        }
        batch.formats = formats
        batch.overwrites = overwrites
        batch.selectedKinds = kinds
        self.batch = batch
    }

    func start() {
        guard canStart else { return }
        progress = 0
        task = Task { await run() }
    }

    /// 지금 고른 것을 만든다. 끝까지 만들면 true
    @discardableResult
    func run() async -> Bool {
        guard let tools, let info else { return false }
        let video = isVideoPending ? videoOutput : nil
        let subtitles = pendingSubtitles
        progress = 0
        time = 0
        speed = nil
        size = 0
        message = nil
        return await perform(tools: tools, info: info, video: video, subtitles: subtitles)
    }

    func cancel() {
        task?.cancel()
        batchLoad?.cancel()
        batch?.cancel()
    }

    /// ffmpeg `-progress` 의 `key=value` 한 줄
    private func read(progress line: String, duration: Double) {
        guard progress != nil else { return }
        let pair = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard pair.count == 2 else { return }
        switch pair[0] {
        case "out_time_us":
            guard let microseconds = Double(pair[1]), duration > 0 else { return }
            time = max(microseconds / 1_000_000, 0)
            progress = min(time / duration, 1)
        case "speed": speed = Double(pair[1].dropLast()).map { String(format: "%.1f×", $0) }
        case "total_size": size = Int64(pair[1]) ?? size
        default: break
        }
    }

    /// `00:12:30 / 01:45:00 · 38.0배속 · 512MB`
    var detail: String {
        let clock = { (seconds: Double) in
            let total = Int(seconds)
            return String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return ["\(clock(time)) / \(clock(info?.duration ?? 0))", speed,
                size > 0 ? size.formatted(.byteCount(style: .file)) : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// `이름.wes-tmp.확장자` 로 만든 뒤 바꿔서, 취소·실패한 파일이 "이미 있음"으로 남지 않게 한다
    private func perform(tools: MediaConverter.Tools, info: MediaConverter.Info,
                         video: URL?, subtitles: [MediaConverter.SubtitleOutput]) async -> Bool {
        let temporary = { (output: URL) in
            output.deletingPathExtension().appendingPathExtension("wes-tmp.\(output.pathExtension)")
        }
        let videoPart = video.map { (temporary($0), $0) }
        let subtitleParts = subtitles.map {
            MediaConverter.SubtitleOutput(track: $0.track, format: $0.format, url: temporary($0.url))
        }
        let parts = [videoPart?.0].compactMap { $0 } + subtitleParts.map(\.url)
        // 강제 종료로 남은 임시 파일이 있으면 ffmpeg 가 멈춘다
        for part in parts { try? FileManager.default.removeItem(at: part) }
        defer {
            for part in parts { try? FileManager.default.removeItem(at: part) }
            progress = nil
        }
        do {
            let arguments = MediaConverter.arguments(
                input: source, info: info, video: videoPart?.0, subtitles: subtitleParts)
            let duration = info.duration
            try await MediaConverter.run(tools.ffmpeg, arguments, partials: parts) { [weak self] line in
                Task { @MainActor in self?.read(progress: line, duration: duration) }
            }
            // ASS 에서 바꾼 SRT 는 글자 크기·글꼴 태그를 지운다
            for part in subtitleParts where part.format == .srt
                && info.subtitles.contains(where: { $0.index == part.track && ["ass", "ssa"].contains($0.codec) }) {
                let text = try String(contentsOf: part.url, encoding: .utf8)
                try MediaConverter.cleanFontTags(text).write(to: part.url, atomically: false, encoding: .utf8)
            }
            if let (part, output) = videoPart {
                try FileManager.default.moveItem(at: part, to: output)
            }
            for (part, output) in zip(subtitleParts, subtitles) {
                // 덮어쓸 때는 다 만든 파일로 바꿔치기해서, 실패하면 원래 파일이 남는다
                if overwrites, Self.exists(output.url) {
                    _ = try FileManager.default.replaceItemAt(output.url, withItemAt: part.url)
                } else {
                    try FileManager.default.moveItem(at: part.url, to: output.url)
                }
            }
            selectedSubtitles = []
            convertsVideo = false
            overwrites = false
            message = "Done"
            onFinish?()
            return true
        } catch is CancellationError {
            message = "Canceled"
        } catch {
            message = "Failed: \(error.localizedDescription)"
        }
        return false
    }
}
