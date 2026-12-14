import Foundation

/// ASS·SSA. 자막은 `[Events]` 의 `Dialogue:` 줄이고, 고칠 때는 그 줄의 필요한 칸만 바꾼다.
/// 줄바꿈 `\N` 만 바꿔 읽고 `{\…}` 태그는 내용에 그대로 둔다
extension SubtitleCue {
    static func isASS(_ type: String) -> Bool { ["ass", "ssa"].contains(type.lowercased()) }

    /// `Dialogue:` 한 줄. whole 은 줄바꿈까지
    private struct Dialogue {
        let line: Range<String.Index>
        let whole: Range<String.Index>
        let start, end, style, text: Substring
    }

    /// `[Events]` 의 `Format:` 에 적힌 칸 이름과 Format 줄. 없으면 ASS 표준
    private static func format(of source: String) -> (fields: [String], line: Substring?) {
        var inEvents = false
        for line in source.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") {
                inEvents = line.lowercased().hasPrefix("[events]")
            } else if inEvents, line.hasPrefix("Format:") {
                let fields = line.dropFirst("Format:".count).split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                return (fields, line)
            }
        }
        return (["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"], nil)
    }

    private static func dialogues(_ source: String) -> [Dialogue] {
        let fields = format(of: source).fields
        guard let start = fields.firstIndex(of: "start"), let end = fields.firstIndex(of: "end"),
              let text = fields.firstIndex(of: "text") else { return [] }
        let style = fields.firstIndex(of: "style")
        return source.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("Dialogue:") else { return nil }
            let values = line.dropFirst("Dialogue:".count)
                .split(separator: ",", maxSplits: fields.count - 1, omittingEmptySubsequences: false)
            guard values.count == fields.count else { return nil }
            let next = line.endIndex < source.endIndex ? source.index(after: line.endIndex) : line.endIndex
            return Dialogue(line: line.startIndex..<line.endIndex, whole: line.startIndex..<next,
                            start: values[start], end: values[end],
                            style: style.map { values[$0] } ?? "", text: values[text])
        }
    }

    /// `0:01:23.45`
    private static func assClock(_ milliseconds: Int) -> String {
        let hundredths = (milliseconds + 5) / 10
        let seconds = hundredths / 100
        return String(format: "%d:%02d:%02d.%02d", seconds / 3600, seconds / 60 % 60, seconds % 60, hundredths % 100)
    }

    /// ASS 에 적을 수 있는 1/100초 단위로
    static func assRounded(_ milliseconds: Int) -> Int { (milliseconds + 5) / 10 * 10 }

    private static func assTime(_ text: Substring) -> Int {
        guard let match = text.firstMatch(of: /(\d+):(\d+):(\d+)\.(\d+)/) else { return 0 }
        let (_, h, m, s, fraction) = match.output
        let milliseconds = Int(String((fraction + "00").prefix(3))) ?? 0
        return ((Int(h) ?? 0) * 3600 + (Int(m) ?? 0) * 60 + (Int(s) ?? 0)) * 1000 + milliseconds
    }

    /// 태그와 그리기(`\p1`) 좌표를 뺀 글자
    private static func assPlain(_ markup: String) -> String {
        markup.replacing(/\{[^}]*\\p[1-9][^}]*\}[^{]*/, with: "")
            .replacing(/\{[^}]*\}/, with: "")
            .replacingOccurrences(of: "\\h", with: " ")
            .replacingOccurrences(of: "\\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 파일 순서는 시간순이 아닐 수 있어 시작 시간으로 줄 세운다. startMark 는 파일에서의 순번
    static func ass(_ source: String) -> [SubtitleCue] {
        dialogues(source).enumerated().map { index, dialogue in
            let markup = dialogue.text.replacingOccurrences(of: "\\N", with: "\n")
            return SubtitleCue(start: assTime(dialogue.start), end: assTime(dialogue.end), text: assPlain(markup),
                               markup: markup, startMark: index, isASS: true, allowsOverlap: true)
        }
        .sorted { ($0.start, $0.startMark) < ($1.start, $1.startMark) }
    }

    static func assSourceRange(_ source: String, cue: SubtitleCue) -> Range<String.Index>? {
        let lines = dialogues(source)
        return lines.indices.contains(cue.startMark) ? lines[cue.startMark].line : nil
    }

    /// 여러 줄의 시간을 한 번에 고친다
    static func retimeASS(_ source: String, cues: [SubtitleCue], moved: (Int) -> Int) -> String {
        let selected = Dictionary(cues.map { ($0.startMark, $0) }, uniquingKeysWith: { first, _ in first })
        var result = ""
        var copied = source.startIndex
        let replace = { (part: Substring, time: Int) in
            result += source[copied..<part.startIndex]
            result += assClock(time)
            copied = part.endIndex
        }
        for (mark, dialogue) in dialogues(source).enumerated() {
            guard let cue = selected[mark] else { continue }
            // Format 에서 Start 가 End 보다 앞이다
            let start = moved(cue.start)
            if start != cue.start { replace(dialogue.start, start) }
            if let end = cue.end, moved(end) != end { replace(dialogue.end, moved(end)) }
        }
        return result + source[copied...]
    }

    static func retextASS(_ source: String, cue: SubtitleCue, text: String) -> String {
        let lines = dialogues(source)
        guard lines.indices.contains(cue.startMark) else { return source }
        let field = lines[cue.startMark].text
        var result = source
        result.replaceSubrange(field.startIndex..<field.endIndex, with: assText(text))
        return result
    }

    static func deleteASS(_ source: String, cue: SubtitleCue) -> String {
        let lines = dialogues(source)
        guard lines.indices.contains(cue.startMark) else { return source }
        var result = source
        result.removeSubrange(lines[cue.startMark].whole)
        return result
    }

    /// 시작이 더 늦은 첫 줄 앞(없으면 마지막 줄 뒤)에 넣는다. 스타일은 가장 많이 쓴 것
    static func insertASS(_ source: String, start: Int, end: Int, text: String) -> String {
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        let lines = dialogues(source)
        let style = Dictionary(grouping: lines, by: \.style).max {
            ($0.value.count, $1.key) < ($1.value.count, $0.key)
        }?.key ?? "Default"
        let format = format(of: source)
        let values = format.fields.map { field in
            switch field {
            case "layer": "0"
            case "marked": "Marked=0"
            case "start": assClock(start)
            case "end": assClock(end)
            case "style": String(style)
            case "marginl", "marginr", "marginv": "0"
            case "text": assText(text)
            default: ""
            }
        }
        let added = "Dialogue: " + values.joined(separator: ",")
        var result = source
        if let next = lines.first(where: { assTime($0.start) > start }) {
            result.insert(contentsOf: added + newline, at: next.line.lowerBound)
        } else if let after = lines.last?.line.upperBound ?? format.line?.endIndex {
            result.insert(contentsOf: newline + added, at: after)
        } else {
            return source
        }
        return result
    }

    private static func assText(_ text: String) -> String {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\\N")
    }
}
