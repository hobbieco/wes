import Foundation

/// 저장한 뒤 지운 줄이 있던 자리. 저장한 순서에서 뒤에 오는 남은 줄 앞이고, 없으면 끝이다
struct Deletions: Equatable {
    /// 이 줄 앞에서 지웠다
    private(set) var before: Set<Int> = []
    /// 끝에서 지운 언어 (대문자)
    private(set) var atEnd: Set<String> = []

    init() {}

    /// pairs 는 저장한 줄 번호 → 지금의 줄 번호
    init(_ saved: [SubtitleCue], pairs: [Int: Int]) {
        var next: [String: Int] = [:]
        for cue in saved.reversed() {
            let language = cue.language.uppercased()
            if let id = pairs[cue.id] {
                next[language] = id
            } else if let id = next[language] {
                before.insert(id)
            } else {
                atEnd.insert(language)
            }
        }
    }
}

/// 자막 한 줄. 시간은 밀리초. SMI 마지막 줄처럼 끝나는 시점이 없으면 end 는 nil
struct SubtitleCue: Equatable, Identifiable {
    var id = 0
    let start: Int
    let end: Int?
    /// 태그를 뺀 내용 (표)
    let text: String
    /// 기울임·색 태그를 남긴 내용 (영상 위 표시)
    let markup: String
    /// SMI 의 Class. SRT 는 빈 문자열
    var language = ""
    /// 원문에서 시작 시간이 적힌 곳. SRT 는 시간 줄, SMI 는 SYNC 의 순번
    var startMark = 0
    /// SMI 에서 종료가 되는 SYNC. endsAtBlank 면 지우는 SYNC, 아니면 다음 자막
    var endMark: Int?
    var endsAtBlank = false
    var isASS = false
    /// 막대를 끌어 겹칠 수 있는 줄 (SRT·ASS). SMI 는 다음 자막이 앞 자막을 끝내는 형식이라 겹칠 수 없다
    var allowsOverlap = false

    /// 영상 위와 SRT 에 쓰는 내용. ASS 는 태그를 옮길 수 없어 글자만
    var display: String { isASS ? text : markup }

    /// 내용 없는 줄. SRT 는 시간만 있는 블록, SMI 는 `<br>` 만 있는 SYNC 로 저장한다 (`&nbsp;` 는 지우는 표시)
    var isBlank: Bool { markup.isEmpty }

    /// 이보다 짧게 줄이지 않는다
    static let minimumDuration = 100

    /// SRT, SMI, ASS, SSA 를 읽는다
    static func parse(_ source: String, extension type: String) -> [SubtitleCue] {
        let source = source.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var cues = switch type.lowercased() {
        // 겹치게 옮기면 파일 순서가 시간순이 아닐 수 있다
        case "srt": srt(source).sorted { ($0.start, $0.startMark) < ($1.start, $1.startMark) }
        case "smi": smi(source)
        case "ass", "ssa": ass(source)
        default: [SubtitleCue]()
        }
        for index in cues.indices { cues[index].id = index }
        return cues
    }

    func contains(_ milliseconds: Int) -> Bool {
        start <= milliseconds && milliseconds < (end ?? .max)
    }

    /// 시작·종료를 옮길 수 있는 범위. cues 의 같은 언어 앞뒤 자막을 넘지 못한다 (막는 자막은 SubtitleLanes 가 고른다).
    /// 원래부터 겹쳐 있으면 지금 위치까지는 허용한다
    func limits(in cues: [SubtitleCue]) -> (start: ClosedRange<Int>, end: ClosedRange<Int>?) {
        let others = cues.filter { $0.id != id && $0.language.uppercased() == language.uppercased() }
        let previous = others.filter { $0.start <= start }.compactMap(\.end).max() ?? 0
        let next = others.filter { $0.start > start }.map(\.start).min() ?? .max
        let lower = min(previous, start)
        let startRange = lower...max((end ?? next) - Self.minimumDuration, lower)
        guard let end else { return (startRange, nil) }
        let first = min(start + Self.minimumDuration, end)
        return (startRange, first...max(next, end))
    }

    /// 길이를 둔 채 옮길 수 있는 이동량. 이웃에 닿는 데까지. 끝이 없으면 시작만 움직인다
    func moveRange(in cues: [SubtitleCue]) -> ClosedRange<Int> {
        let limits = limits(in: cues)
        guard let end, let ends = limits.end else {
            return (limits.start.lowerBound - start)...(limits.start.upperBound - start)
        }
        // 뒤 자막이 없으면 끝없이 뒤로
        let room = ends.upperBound == .max ? Int.max / 2 : ends.upperBound - end
        return min(limits.start.lowerBound - start, 0)...max(room, 0)
    }

    /// 앞뒤 두 자막의 순서를 바꾼다. 두 길이와 사이 간격, 전체 구간은 그대로.
    /// 파일의 줄 순서는 두고 내용과 가운데 경계만 바꾼다
    static func swap(_ source: String, extension type: String, first: SubtitleCue, second: SubtitleCue) -> String {
        guard let firstEnd = first.end, let secondEnd = second.end else { return source }
        let newEnd = first.start + (secondEnd - second.start)
        let newStart = newEnd + (second.start - firstEnd)
        var result = retext(source, extension: type, cue: second, text: first.markup)
        result = retext(result, extension: type, cue: first, text: second.markup)
        let cues = parse(result, extension: type)
        guard let a = cues.first(where: { $0.startMark == first.startMark }),
              let b = cues.first(where: { $0.startMark == second.startMark }) else { return source }
        switch type.lowercased() {
        case "srt", "ass", "ssa":
            // 겹쳐 있는 줄은 시간을 둔다. 한 줄이 다른 줄 안에 있으면 끝이 시작보다 앞설 수 있다
            if first.allowsOverlap, second.start < firstEnd { return result }
            result = retime(result, extension: type, cue: a, start: a.start, end: newEnd, in: cues)
            let moved = parse(result, extension: type)
            guard let b = moved.first(where: { $0.startMark == second.startMark }) else { return source }
            return retime(result, extension: type, cue: b, start: newStart, end: secondEnd, in: moved)
        case "smi":
            let syncs = syncMatches(in: result)
            var edits = [(syncs[b.startMark].digits, String(newStart))]
            // 앞 자막을 지우는 SYNC 가 따로 있으면 같이 옮긴다
            if a.endsAtBlank, let mark = a.endMark { edits.append((syncs[mark].digits, String(newEnd))) }
            for edit in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
                result.replaceSubrange(edit.0, with: edit.1)
            }
            return result
        default:
            return source
        }
    }

    /// `00:01:23.456`
    static func clock(_ milliseconds: Int, separator: String = ".") -> String {
        let seconds = milliseconds / 1000
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            + separator + String(format: "%03d", milliseconds % 1000)
    }

    // MARK: - 시간 고치기

    /// 원문에서 시간만 고친다. 다른 언어·태그·줄바꿈은 그대로 둔다
    static func retime(_ source: String, extension type: String, cue: SubtitleCue,
                       start: Int, end: Int?, in cues: [SubtitleCue]) -> String {
        var edits: [(range: Range<String.Index>, text: String)] = []
        switch type.lowercased() {
        case "srt":
            let timing = /(\d+:\d+:\d+([,.])\d+)[ \t]*-->[ \t]*(\d+:\d+:\d+[,.]\d+)/
            let matches = source.matches(of: timing)
            guard matches.indices.contains(cue.startMark) else { return source }
            let match = matches[cue.startMark]
            let separator = String(match.output.2)
            if start != cue.start {
                edits.append((match.output.1.startIndex..<match.output.1.endIndex, clock(start, separator: separator)))
            }
            if let end, end != cue.end {
                edits.append((match.output.3.startIndex..<match.output.3.endIndex, clock(end, separator: separator)))
            }
        case "ass", "ssa":
            return retimeASS(source, cues: [cue]) { $0 == cue.start ? start : end ?? $0 }
        case "smi":
            let syncs = syncMatches(in: source)
            guard syncs.indices.contains(cue.startMark) else { return source }
            let newline = source.contains("\r\n") ? "\r\n" : "\n"
            let blank = { (time: Int) in
                let language = cue.language.isEmpty ? "" : " Class=\(cue.language)"
                return "<SYNC Start=\(time)><P\(language)>&nbsp;\(newline)"
            }
            if start != cue.start {
                let digits = syncs[cue.startMark].digits
                edits.append((digits, String(start)))
                // 이 SYNC 가 앞 자막의 종료이기도 하면, 앞 자막은 그대로 끝나게 한다
                if start > cue.start, cues.contains(where: { $0.endMark == cue.startMark && !$0.endsAtBlank }) {
                    let position = syncs[cue.startMark].tag
                    edits.append((position..<position, blank(cue.start)))
                }
            }
            if let end, end != cue.end {
                if let mark = cue.endMark, syncs.indices.contains(mark), cue.endsAtBlank {
                    edits.append((syncs[mark].digits, String(end)))
                } else {
                    let position = cue.endMark.flatMap { syncs.indices.contains($0) ? syncs[$0].tag : nil }
                        ?? source.range(of: "</body>", options: .caseInsensitive)?.lowerBound
                        ?? source.endIndex
                    edits.append((position..<position, blank(end)))
                }
            }
        default:
            return source
        }
        var result = source
        // 뒤에서부터 바꿔야 앞의 위치가 그대로다
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            result.replaceSubrange(edit.range, with: edit.text)
        }
        return result
    }

    /// SRT 의 여러 줄 시간을 한 번에 고친다. 줄마다 retime 하면 파일을 매번 다시 훑어 느리다
    static func retimeSRT(_ source: String, cues: [SubtitleCue], moved: (Int) -> Int) -> String {
        let timing = /(\d+:\d+:\d+([,.])\d+)[ \t]*-->[ \t]*(\d+:\d+:\d+[,.]\d+)/
        let selected = Dictionary(cues.map { ($0.startMark, $0) }, uniquingKeysWith: { first, _ in first })
        var result = ""
        var copied = source.startIndex
        let replace = { (part: Substring, time: Int, separator: Substring) in
            result += source[copied..<part.startIndex]
            result += clock(time, separator: String(separator))
            copied = part.endIndex
        }
        for (mark, match) in source.matches(of: timing).enumerated() {
            guard let cue = selected[mark] else { continue }
            let start = moved(cue.start)
            if start != cue.start { replace(match.output.1, start, match.output.2) }
            if let end = cue.end, moved(end) != end { replace(match.output.3, moved(end), match.output.2) }
        }
        return result + source[copied...]
    }

    /// 주석 밖의 SYNC 태그 위치와 시작 시간 숫자
    static func syncMatches(in source: String) -> [(tag: String.Index, end: String.Index, digits: Range<String.Index>)] {
        let sync = /<sync\s+start\s*=\s*["']?(\d+)[^>]*>/.ignoresCase()
        let comments = source.ranges(of: /<!--.*?-->/.dotMatchesNewlines())
        return source.matches(of: sync)
            .filter { match in !comments.contains { $0.contains(match.range.lowerBound) } }
            .map { ($0.range.lowerBound, $0.range.upperBound, $0.output.1.startIndex..<$0.output.1.endIndex) }
    }

    // MARK: - 읽기

    private static func srt(_ source: String) -> [SubtitleCue] {
        let timing = /(\d+):(\d+):(\d+)[,.](\d+)[ \t]*-->[ \t]*(\d+):(\d+):(\d+)[,.](\d+)/
        let milliseconds = { (h: Substring, m: Substring, s: Substring, ms: Substring) in
            ((Int(h) ?? 0) * 3600 + (Int(m) ?? 0) * 60 + (Int(s) ?? 0)) * 1000 + (Int(ms) ?? 0)
        }
        var times: [(start: Int, end: Int)] = []
        var texts: [String] = []
        var lines: [Substring] = []
        // 다음 시간 줄을 만나면 그 앞의 번호 줄은 내용이 아니다
        let finish = { (hasNext: Bool) in
            while lines.last?.allSatisfy(\.isWhitespace) == true { lines.removeLast() }
            if hasNext, let last = lines.last, Int(last.trimmingCharacters(in: .whitespaces)) != nil {
                lines.removeLast()
            }
            if !times.isEmpty { texts.append(lines.joined(separator: "\n")) }
            lines = []
        }
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let match = line.firstMatch(of: timing) else {
                lines.append(line)
                continue
            }
            finish(true)
            let (_, h1, m1, s1, ms1, h2, m2, s2, ms2) = match.output
            times.append((milliseconds(h1, m1, s1, ms1), milliseconds(h2, m2, s2, ms2)))
        }
        finish(false)
        return zip(times, texts).enumerated().map { index, pair in
            SubtitleCue(start: pair.0.start, end: pair.0.end, text: plain(pair.1),
                        markup: pair.1.trimmingCharacters(in: .whitespacesAndNewlines), startMark: index,
                        allowsOverlap: true)
        }
    }

    /// 종료는 같은 언어(Class)의 다음 SYNC 시작. 내용이 빈 SYNC(`&nbsp;`)는 지우는 표시라 줄이 되지 않고, `<br>` 만 있으면 빈 줄이다
    private static func smi(_ source: String) -> [SubtitleCue] {
        let language = /<p\s+class\s*=\s*["']?([\w-]+)/.ignoresCase()
        let matches = syncMatches(in: source)
        var next: [String: (mark: Int, start: Int, isBlank: Bool)] = [:]
        var cues: [SubtitleCue] = []
        for (index, match) in matches.enumerated().reversed() {
            let upper = index + 1 < matches.count ? matches[index + 1].tag : source.endIndex
            let content = String(source[match.end..<upper]).replacing(/<!--.*?-->/.dotMatchesNewlines(), with: "")
            // 파일의 줄바꿈은 공백이고, 화면의 줄바꿈은 <br> 이다
            let markup = content.replacingOccurrences(of: "\n", with: " ")
                .replacing(/<br\s*\/?>/.ignoresCase(), with: "\n")
                .replacing(/<\/?(p|body|sami)\b[^>]*>/.ignoresCase(), with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = content.firstMatch(of: language).map { String($0.output.1) } ?? ""
            let start = Int(source[match.digits]) ?? 0
            let text = plain(markup)
            let isCue = !text.isEmpty || (markup.isEmpty && content.contains(/<br\s*\/?>/.ignoresCase()))
            if isCue {
                let following = next[name.uppercased()]
                cues.append(SubtitleCue(start: start, end: following?.start, text: text, markup: markup,
                                        language: name, startMark: index, endMark: following?.mark,
                                        endsAtBlank: following?.isBlank ?? false))
            }
            next[name.uppercased()] = (index, start, !isCue)
        }
        return cues.reversed()
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&nbsp;", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func plain(_ text: String) -> String {
        unescape(text.replacing(/<\/?[A-Za-z][^>]*>/, with: ""))
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
