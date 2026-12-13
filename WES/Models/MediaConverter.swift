import Foundation

/// ffprobe·ffmpeg 로 mkv 를 읽고, mp4 변환과 SRT 추출 명령을 만든다
nonisolated enum MediaConverter {
    struct Tools: Equatable {
        let ffmpeg: URL
        let ffprobe: URL
    }

    struct Track: Equatable {
        let index: Int
        let codec: String
        var language: String?
        var title: String?
        var channels = 2
        /// 컨테이너의 트랙 번호 (mp4·mov)
        var trackID: Int?
        var isSDH = false
        var isForced = false
    }

    struct SubtitleOutput {
        let track: Int
        let format: SubtitleFormat
        let url: URL
    }

    struct Info {
        var duration: Double = 0
        var video: Track?
        var audio: [Track] = []
        var subtitles: [Track] = []
    }

    /// 앱은 셸의 PATH 를 모르므로 Homebrew 설치 위치를 직접 본다
    static func findTools() -> Tools? {
        for directory in ["/opt/homebrew/bin", "/usr/local/bin"] {
            let ffmpeg = URL(filePath: "\(directory)/ffmpeg"), ffprobe = URL(filePath: "\(directory)/ffprobe")
            if FileManager.default.isExecutableFile(atPath: ffmpeg.path(percentEncoded: false)),
               FileManager.default.isExecutableFile(atPath: ffprobe.path(percentEncoded: false)) {
                return Tools(ffmpeg: ffmpeg, ffprobe: ffprobe)
            }
        }
        return nil
    }

    static func probe(_ url: URL, tools: Tools) async throws -> Info {
        let output = try await run(tools.ffprobe, [
            "-v", "error", "-show_streams", "-show_format", "-of", "json", url.path(percentEncoded: false),
        ])
        return try parse(output)
    }

    static func parse(_ data: Data) throws -> Info {
        struct Probe: Decodable {
            struct Stream: Decodable {
                let index: Int
                let id: String?
                let codec_type: String?
                let codec_name: String?
                let channels: Int?
                let tags: [String: String]?
                let disposition: [String: Int]?
            }
            struct Format: Decodable { let duration: String? }
            let streams: [Stream]
            let format: Format
        }
        let probe = try JSONDecoder().decode(Probe.self, from: data)
        var info = Info(duration: probe.format.duration.flatMap(Double.init) ?? 0)
        for stream in probe.streams {
            // 표시(disposition)가 없는 파일은 제목으로 알아본다
            let title = stream.tags?["title"]?.lowercased() ?? ""
            let track = Track(index: stream.index, codec: stream.codec_name ?? "unknown",
                              language: stream.tags?["language"], title: stream.tags?["title"],
                              channels: stream.channels ?? 2,
                              trackID: stream.id.flatMap { Int($0.trimmingPrefix("0x"), radix: 16) },
                              isSDH: stream.disposition?["hearing_impaired"] == 1 || title.contains(/\bsdh\b/),
                              isForced: stream.disposition?["forced"] == 1 || title.contains(/\bforced\b/))
            switch stream.codec_type {
            // 표지 그림은 영상이 아니다
            case "video" where stream.disposition?["attached_pic"] != 1: info.video = info.video ?? track
            case "audio": info.audio.append(track)
            case "subtitle": info.subtitles.append(track)
            default: break
            }
        }
        return info
    }

    // MARK: - 자막

    static func isText(_ track: Track) -> Bool {
        ["subrip", "ass", "ssa", "mov_text", "webvtt", "text"].contains(track.codec)
    }

    /// `kor` → `ko`. 알 수 없으면 nil
    static func languageCode(_ tag: String?) -> String? {
        guard let tag = tag?.lowercased(), !tag.isEmpty, tag != "und" else { return nil }
        // Matroska 가 쓰는 옛 ISO 639-2/B 코드
        let bibliographic = ["chi": "zh", "fre": "fr", "ger": "de", "dut": "nl", "cze": "cs", "gre": "el",
                             "may": "ms", "per": "fa", "rum": "ro", "slo": "sk", "ice": "is"]
        return bibliographic[tag] ?? Locale.LanguageCode(tag).identifier(.alpha2) ?? tag
    }

    static func languageName(_ code: String?) -> String {
        code.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0) } ?? "Unknown language"
    }

    /// 목록의 항목. 언어 코드 → 형식 → 종류(일반·forced·SDH) → 제목 순으로 정렬하고, 언어를 모르면 맨 뒤
    struct SubtitleKind: Hashable, Comparable {
        let code: String
        var codec: String
        var isSDH = false
        var isForced = false
        var title: String?

        init(_ track: Track) {
            code = MediaConverter.languageCode(track.language) ?? ""
            codec = track.codec
            isSDH = track.isSDH
            isForced = track.isForced
            title = track.title
        }

        static func < (a: Self, b: Self) -> Bool {
            let key = { (kind: Self) in
                (kind.code.isEmpty ? 1 : 0, kind.code, kind.codec,
                 (kind.isForced ? 1 : 0) + (kind.isSDH ? 2 : 0), kind.title ?? "")
            }
            return key(a) < key(b)
        }

        /// `Portuguese · Brazil (subrip)`. 코드는 화면에서 폭이 같은 칸에 따로 보여준다
        var label: String {
            let flags = [isSDH ? "SDH" : nil, isForced ? "Forced" : nil].compactMap { $0 }
                .filter { title?.localizedCaseInsensitiveContains($0) != true }
            let language = [languageName(code.isEmpty ? nil : code)]
            return (language + flags + [title].compactMap { $0 }).joined(separator: " · ") + " (\(codec))"
        }
    }

    /// `2 tracks · ko, en`. 언어를 모르는 트랙은 `??`
    static func audioSummary(_ tracks: [Track]) -> String {
        guard !tracks.isEmpty else { return "No audio" }
        let languages = tracks.map { languageCode($0.language) ?? "??" }.joined(separator: ", ")
        return "\(tracks.count) \(tracks.count == 1 ? "track" : "tracks") · \(languages)"
    }

    enum SubtitleFormat: CaseIterable {
        case srt, original
    }

    /// 원본 그대로 저장할 때의 확장자. 따로 저장할 형식이 없으면 nil
    static func originalExtension(_ track: Track) -> String? {
        ["subrip": "srt", "ass": "ass", "ssa": "ssa", "webvtt": "vtt"][track.codec]
    }

    /// 글자 자막 트랙의 확장자 뺀 파일명: `영상.ko`, `영상.ko.sdh`, `영상.ko.forced`. 겹치면 번호(`영상.ko.2`), 언어를 모르면 뺀다
    static func subtitleNames(for video: URL, tracks: [Track]) -> [Int: String] {
        let stem = video.deletingPathExtension().lastPathComponent
        var counts: [String: Int] = [:]
        var names: [Int: String] = [:]
        // 번호 없는 이름은 subrip 에 먼저 준다
        let ordered = tracks.filter { $0.codec == "subrip" } + tracks.filter { $0.codec != "subrip" }
        for track in ordered where isText(track) {
            let language = languageCode(track.language) ?? ""
            let base = [stem, language, track.isSDH ? "sdh" : "", track.isForced ? "forced" : ""]
                .filter { !$0.isEmpty }.joined(separator: ".")
            let count = counts[base, default: 0] + 1
            counts[base] = count
            names[track.index] = count > 1 ? "\(base).\(count)" : base
        }
        return names
    }

    /// ASS 에서 바꾼 SRT 의 `<font>` 에서 크기·글꼴을 지우고 색만 남긴다. 남는 것이 없으면 태그를 뺀다
    static func cleanFontTags(_ text: String) -> String {
        var result = ""
        var rest = text[...]
        /// 열린 `<font>` 마다 닫는 태그를 남길지
        var kept: [Bool] = []
        while let match = rest.firstMatch(of: /<font\b[^>]*>|<\/font>/) {
            result += rest[..<match.range.lowerBound]
            if match.output.hasPrefix("</") {
                if kept.popLast() ?? false { result += "</font>" }
            } else {
                let color = match.output.firstMatch(of: /color="[^"]*"/)
                if let color { result += "<font \(color.output)>" }
                kept.append(color != nil)
            }
            rest = rest[match.range.upperBound...]
        }
        return result + rest
    }

    // MARK: - 변환

    /// AVFoundation 이 그대로 재생하는 영상은 복사한다
    static func copiesVideo(_ track: Track) -> Bool {
        track.codec == "hevc" || track.codec == "h264"
    }

    static func arguments(input: URL, info: Info, video: URL?, subtitles: [SubtitleOutput]) -> [String] {
        ["-nostdin", "-v", "error", "-nostats", "-progress", "pipe:1", "-n"]
            + mediaArguments(input: input, info: info, video: video, subtitles: subtitles)
    }

    /// 화면에 보여줄, 터미널에서 그대로 실행할 수 있는 한 줄. 파일은 절대 경로, ffmpeg 는 이름만.
    /// 여러 줄을 붙여 넣을 때 ffmpeg 가 다음 줄을 입력으로 읽지 않게 -nostdin 을 둔다
    static func command(input: URL, info: Info, video: URL?, subtitles: [SubtitleOutput],
                        overwrites: Bool) -> String {
        (["ffmpeg", "-nostdin"] + (overwrites ? ["-y"] : [])
            + mediaArguments(input: input, info: info, video: video, subtitles: subtitles))
            .map(shellQuoted)
            .joined(separator: " ")
    }

    private static func shellQuoted(_ value: String) -> String {
        let safe = value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./:=".contains($0)) }
        return safe ? value : "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func mediaArguments(input: URL, info: Info, video: URL?,
                                       subtitles: [SubtitleOutput]) -> [String] {
        var result = ["-i", input.path(percentEncoded: false)]
        if let video, let track = info.video {
            result += ["-map", "0:\(track.index)"]
            for audio in info.audio { result += ["-map", "0:\(audio.index)"] }
            result += copiesVideo(track) ? ["-c:v", "copy"] : ["-c:v", "hevc_videotoolbox", "-q:v", "65"]
            if track.codec == "hevc" || !copiesVideo(track) { result += ["-tag:v", "hvc1"] }
            for (order, audio) in info.audio.enumerated() {
                if ["aac", "ac3", "eac3", "mp3", "alac"].contains(audio.codec) {
                    result += ["-c:a:\(order)", "copy"]
                } else {
                    result += ["-c:a:\(order)", "aac", "-b:a:\(order)", "\(audio.channels * 96)k"]
                }
            }
            result.append(video.path(percentEncoded: false))
        }
        for subtitle in subtitles {
            // SRT 는 변환하고, 원본 형식은 그대로 복사한다
            result += ["-map", "0:\(subtitle.track)", "-c:s", subtitle.format == .srt ? "srt" : "copy",
                       subtitle.url.path(percentEncoded: false)]
        }
        return result
    }

    // MARK: - 실행

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    /// 표준 출력을 돌려준다. line 을 주면 줄마다 넘긴다. Task 를 취소하면 프로세스를 끝낸다
    @discardableResult @concurrent
    static func run(_ tool: URL, _ arguments: [String], partials: [URL] = [],
                    line: (@Sendable (String) -> Void)? = nil) async throws -> Data {
        let process = Process()
        let output = Pipe()
        // 오류 출력은 파일로 받아 파이프가 차서 멈추는 일이 없게 한다
        let log = FileManager.default.temporaryDirectory.appending(path: "wes-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path(percentEncoded: false), contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        process.executableURL = tool
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = try FileHandle(forWritingTo: log)
        process.standardInput = FileHandle.nullDevice
        // waitUntilExit() 는 여러 프로세스를 함께 돌리면 돌아오지 않을 때가 있어 종료 알림을 기다린다
        let (exited, exit) = AsyncStream<Never>.makeStream()
        process.terminationHandler = { _ in exit.finish() }
        try Task.checkCancellation()
        try process.run()
        running.add(process, partials: partials)
        defer { running.remove(process) }

        var data = Data()
        try await withTaskCancellationHandler {
            if let line {
                for try await text in output.fileHandleForReading.bytes.lines { line(text) }
            } else {
                data = try output.fileHandleForReading.readToEnd() ?? Data()
            }
        } onCancel: {
            process.terminate()
        }
        // 취소해도 프로세스가 끝난 뒤에 넘어가도록 취소를 물려받지 않는 Task 에서 기다린다
        await Task { for await _ in exited {} }.value
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            let message = (try? String(contentsOf: log, encoding: .utf8))?
                .split(separator: "\n").last.map(String.init)
            throw Failure(errorDescription: message ?? "Exit code \(process.terminationStatus)")
        }
        return data
    }

    /// 앱을 끝낼 때 남은 ffmpeg 를 멈추고 만들다 만 파일을 지우기 위한 목록
    static let running = Running()

    final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var processes: [(process: Process, partials: [URL])] = []

        func add(_ process: Process, partials: [URL]) { lock.withLock { processes.append((process, partials)) } }
        func remove(_ process: Process) { lock.withLock { processes.removeAll { $0.process === process } } }
        func terminateAll() {
            lock.withLock {
                for (process, partials) in processes {
                    process.terminate()
                    for url in partials { try? FileManager.default.removeItem(at: url) }
                }
            }
        }
    }
}
