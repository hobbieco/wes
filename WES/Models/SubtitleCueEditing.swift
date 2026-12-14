import Foundation

/// 줄 추가와 내용 고치기. 시간 고치기처럼 원문의 필요한 곳만 바꾼다
extension SubtitleCue {
    /// time 에서 시작하는 새 줄의 종료. 그 시간에 자막이 있거나 다음 자막이 너무 가까우면 nil.
    /// 끝이 없는 SMI 마지막 줄은 새 줄이 끝내므로 막지 않는다
    static func newEnd(at time: Int, duration: Int, in cues: [SubtitleCue]) -> Int? {
        if cues.first?.isASS == true { return time + duration }
        guard !cues.contains(where: { $0.end != nil && $0.contains(time) }) else { return nil }
        let next = cues.map(\.start).filter { $0 >= time }.min() ?? .max
        let end = min(time + duration, next)
        return end - time >= minimumDuration ? end : nil
    }

    /// time 에서 끝나는 새 줄의 시작. 앞 자막 끝까지만 앞으로 간다
    static func newStart(endingAt time: Int, duration: Int, in cues: [SubtitleCue]) -> Int? {
        if cues.first?.isASS == true {
            let start = max(time - duration, 0)
            return time - start >= minimumDuration ? start : nil
        }
        guard !cues.contains(where: { cue in cue.start < time && (cue.end.map { time < $0 } ?? false) })
        else { return nil }
        // 끝이 없는 줄은 최소 길이만 남긴다
        let previous = cues.filter { $0.start < time }.map { $0.end ?? $0.start + minimumDuration }.max() ?? 0
        let start = max(time - duration, previous, 0)
        return time - start >= minimumDuration ? start : nil
    }

    static func insert(_ source: String, extension type: String,
                       start: Int, end: Int, text: String, language: String) -> String {
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        switch type.lowercased() {
        case "srt": return insertSRT(source, start: start, end: end, text: text, newline: newline)
        case "smi":
            return insertSMI(source, start: start, end: end, text: text, language: language, newline: newline)
        case "ass", "ssa": return insertASS(source, start: start, end: end, text: text)
        default: return source
        }
    }

    /// 원문에서 이 줄이 적힌 곳. SRT 는 번호 줄부터 내용 끝까지, SMI 는 그 SYNC
    static func sourceRange(_ source: String, extension type: String, cue: SubtitleCue) -> Range<String.Index>? {
        switch type.lowercased() {
        case "srt":
            let blocks = srtBlocks(source)
            guard blocks.indices.contains(cue.startMark) else { return nil }
            return blocks[cue.startMark].head..<blocks[cue.startMark].text.upperBound
        case "smi":
            let syncs = syncMatches(in: source)
            guard syncs.indices.contains(cue.startMark) else { return nil }
            var range = syncRange(source, syncs: syncs, at: cue.startMark)
            while !range.isEmpty, source[source.index(before: range.upperBound)].isWhitespace {
                range = range.lowerBound..<source.index(before: range.upperBound)
            }
            return range
        case "ass", "ssa":
            return assSourceRange(source, cue: cue)
        default:
            return nil
        }
    }

    static func retext(_ source: String, extension type: String, cue: SubtitleCue, text: String) -> String {
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        var result = source
        switch type.lowercased() {
        case "srt":
            let blocks = srtBlocks(source)
            guard blocks.indices.contains(cue.startMark) else { return source }
            let range = blocks[cue.startMark].text
            var content = lines(text).joined(separator: newline)
            // 빈 블록에 내용을 넣을 때 시간 줄에 붙거나 다음 블록과 이어지지 않게 줄바꿈을 채운다
            if range.isEmpty, !content.isEmpty {
                if source[..<range.lowerBound].last?.isNewline != true { content = newline + content }
                let hasNext = blocks.indices.contains(cue.startMark + 1)
                let after = hasNext ? source[range.upperBound..<blocks[cue.startMark + 1].head] : source[range.upperBound...]
                let missing = (hasNext ? 2 : 1) - after.count(where: \.isNewline)
                content += String(repeating: newline, count: max(missing, 0))
            }
            result.replaceSubrange(range, with: content)
        case "smi":
            let syncs = syncMatches(in: source)
            guard syncs.indices.contains(cue.startMark) else { return source }
            let from = syncs[cue.startMark].end
            var to = cue.startMark + 1 < syncs.count ? syncs[cue.startMark + 1].tag : source.endIndex
            // 닫는 태그와 줄바꿈은 남긴다
            if let closing = source[from..<to].firstMatch(of: /(\s*<\/(p|body|sami)>)*\s*$/.ignoresCase()) {
                to = closing.range.lowerBound
            }
            let content = source[from..<to]
            let start = content.firstMatch(of: /<p\b[^>]*>/.ignoresCase())?.range.upperBound ?? from
            result.replaceSubrange(start..<to, with: smiText(text))
        case "ass", "ssa":
            return retextASS(source, cue: cue, text: text)
        default: break
        }
        return result
    }

    /// 한 언어의 줄들을 SRT 원문으로. 끝이 없거나 시작보다 이른 줄은 duration 만큼 보여준다
    static func srtSource(_ cues: [SubtitleCue], duration: Int, newline: String = "\n") -> String {
        // 그리기만 하는 ASS 줄은 글자가 없어 뺀다
        cues.filter { !($0.isASS && $0.text.isEmpty) }.sorted { $0.start < $1.start }.enumerated().map { index, cue in
            let end = cue.end.flatMap { $0 > cue.start ? $0 : nil } ?? cue.start + duration
            let timing = "\(clock(cue.start, separator: ",")) --> \(clock(end, separator: ","))"
            return ([String(index + 1), timing] + lines(srtText(cue.display))).joined(separator: newline) + newline
        }.joined(separator: newline)
    }

    /// SRT 에 남기는 태그는 <i> <b> <u> <font color> 뿐이다
    private static func srtText(_ markup: String) -> String {
        var result = ""
        var rest = markup[...]
        /// 열린 `<font>` 마다 닫는 태그를 남길지
        var fonts: [Bool] = []
        while let match = rest.firstMatch(of: /<(\/?)([A-Za-z][\w:-]*)([^>]*)>/) {
            result += rest[..<match.range.lowerBound]
            rest = rest[match.range.upperBound...]
            let (_, slash, name, attributes) = match.output
            switch name.lowercased() {
            case "i", "b", "u":
                result += "<\(slash)\(name.lowercased())>"
            case "font" where slash.isEmpty:
                let color = attributes.firstMatch(of: /color\s*=\s*["']?(#?\w+)/.ignoresCase()).map { String($0.output.1) }
                // SMI 는 `#` 없이 적기도 한다
                if let color {
                    let isHex = color.count == 6 && color.allSatisfy(\.isHexDigit)
                    result += "<font color=\"\(isHex ? "#" : "")\(color)\">"
                }
                fonts.append(color != nil)
            case "font":
                if fonts.popLast() == true { result += "</font>" }
            default:
                break
            }
        }
        return unescape(result + rest)
    }

    /// SMI 의 Class 를 파일명의 언어 코드로. 모르는 것은 소문자 그대로
    static func languageCode(ofClass name: String) -> String {
        ["KRCC": "ko", "KOCC": "ko", "ENCC": "en", "EGCC": "en", "JPCC": "ja", "CNCC": "zh"][name.uppercased()]
            ?? name.lowercased()
    }

    /// 줄 하나를 지운다. SMI 는 앞 자막이 끝나는 시간이 바뀌지 않게 지우는 SYNC 를 남긴다
    static func delete(_ source: String, extension type: String, cue: SubtitleCue) -> String {
        switch type.lowercased() {
        case "srt":
            return removingBlock(source, at: cue.startMark)
        case "smi":
            // 잠시 빈 줄(`<br>`)로 만들어 두고 지운다
            let marked = retext(source, extension: type, cue: cue, text: "")
            guard let blank = parse(marked, extension: type).first(where: { $0.startMark == cue.startMark })
            else { return source }
            return removingBlankSync(marked, cue: blank, keepsLastEnd: true)
        case "ass", "ssa":
            return deleteASS(source, cue: cue)
        default:
            return source
        }
    }

    /// 앞 줄에 뒤 줄을 합친다. 앞 줄의 시작부터 뒤 줄의 끝까지, 내용은 줄바꿈으로 잇는다
    static func merge(_ source: String, extension type: String, first: SubtitleCue, second: SubtitleCue) -> String {
        let texts = [first, second].filter { !$0.isBlank }.map(\.markup)
        let text = texts.joined(separator: "\n")
        switch type.lowercased() {
        case "srt":
            let end = [first.end, second.end].compactMap { $0 }.max()
            var result = retime(source, extension: type, cue: first, start: first.start, end: end, in: [first, second])
            result = retext(result, extension: type, cue: first, text: text)
            return removingBlock(result, at: second.startMark)
        case "ass", "ssa":
            let end = [first.end, second.end].compactMap { $0 }.max()
            var result = retime(source, extension: type, cue: first, start: first.start, end: end, in: [first, second])
            result = retextASS(result, cue: first, text: text)
            return deleteASS(result, cue: second)
        case "smi":
            // 두 줄 사이의 지우는 SYNC 와 뒤 줄의 SYNC 를 없앤다. 뒤 줄을 지우던 SYNC 가 합친 줄의 끝이 된다
            let syncs = syncMatches(in: source)
            guard syncs.indices.contains(second.startMark), first.startMark < second.startMark else { return source }
            var result = source
            for mark in (first.startMark + 1...second.startMark).reversed() {
                let range = syncRange(source, syncs: syncs, at: mark)
                let name = source[range].firstMatch(of: /<p\s+class\s*=\s*["']?([\w-]+)/.ignoresCase())
                    .map { String($0.output.1) } ?? ""
                if name.uppercased() == first.language.uppercased() { result.removeSubrange(range) }
            }
            return retext(result, extension: type, cue: first, text: text)
        default:
            return source
        }
    }

    private static func removingBlock(_ source: String, at index: Int) -> String {
        let blocks = srtBlocks(source)
        guard blocks.indices.contains(index) else { return source }
        var result = source
        let head = blocks[index].head
        if index + 1 < blocks.count {
            result.removeSubrange(head..<blocks[index + 1].head)
        } else {
            result.removeSubrange(head...)
            while result.last?.isWhitespace == true { result.removeLast() }
            if !result.isEmpty { result += source.contains("\r\n") ? "\r\n" : "\n" }
        }
        return renumbered(result)
    }

    /// SYNC 태그부터 다음 SYNC(마지막이면 </body>) 앞까지
    private static func syncRange(_ source: String,
                                  syncs: [(tag: String.Index, end: String.Index, digits: Range<String.Index>)],
                                  at mark: Int) -> Range<String.Index> {
        syncs[mark].tag..<(mark + 1 < syncs.count ? syncs[mark + 1].tag
            : source.range(of: "</body>", options: .caseInsensitive)?.lowerBound ?? source.endIndex)
    }

    /// 앞 자막이 이 SYNC 에서 끝나고 뒤에 자막이 더 있으면 지우는 SYNC 로 남기고, 아니면 없앤다
    /// keepsLastEnd 면 뒤에 자막이 없어도 앞 자막의 끝을 남긴다
    private static func removingBlankSync(_ source: String, cue: SubtitleCue, keepsLastEnd: Bool) -> String {
        let cues = parse(source, extension: "smi")
        let syncs = syncMatches(in: source)
        guard syncs.indices.contains(cue.startMark) else { return source }
        let endsPrevious = cues.contains { $0.endMark == cue.startMark && !$0.endsAtBlank }
        let hasLater = cues.contains {
            $0.startMark > cue.startMark && $0.language.uppercased() == cue.language.uppercased()
        }
        let range = { (mark: Int) in syncRange(source, syncs: syncs, at: mark) }
        var result = source
        // 이 줄을 끝내던 지우는 SYNC 도 필요 없다 (뒤쪽부터 지운다)
        if cue.endsAtBlank, let mark = cue.endMark, syncs.indices.contains(mark) {
            result.removeSubrange(range(mark))
        }
        if endsPrevious && (hasLater || keepsLastEnd) {
            if let placeholder = result.range(of: smiText(""), range: syncs[cue.startMark].end..<result.endIndex) {
                result.replaceSubrange(placeholder, with: "&nbsp;")
            }
        } else {
            result.removeSubrange(range(cue.startMark))
        }
        return result
    }

    /// 번호를 순서대로 다시 매긴다
    private static func renumbered(_ source: String) -> String {
        var result = source
        for (index, range) in srtBlocks(source).map(\.number).enumerated().reversed() {
            if let range { result.replaceSubrange(range, with: String(index + 1)) }
        }
        return result
    }

    private static func smiText(_ text: String) -> String {
        let lines = lines(text)
        return lines.isEmpty ? "<br>" : lines.joined(separator: "<br>")
    }

    /// 빈 줄은 SRT 의 자막 구분이 되므로 뺀다
    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map(String.init)
            .filter { !$0.allSatisfy(\.isWhitespace) }
    }

    /// 시간 줄마다 번호 줄의 시작과 내용의 범위
    private static func srtBlocks(_ source: String) -> [(head: String.Index, number: Range<String.Index>?,
                                                         start: Int, text: Range<String.Index>)] {
        let timing = /(\d+):(\d+):(\d+)[,.](\d+)[ \t]*-->[ \t]*\d+:\d+:\d+[,.]\d+/
        let matches = source.matches(of: timing)
        let lineStart = { (index: String.Index) in
            source[..<index].lastIndex(where: \.isNewline).map(source.index(after:)) ?? source.startIndex
        }
        /// 번호 줄. 시간 줄 바로 앞이 숫자뿐이면 그 범위
        let number = { (line: String.Index) -> Range<String.Index>? in
            guard line > source.startIndex else { return nil }
            let end = source.index(before: line)
            let start = lineStart(end)
            let digits = source[start..<end]
            return !digits.isEmpty && digits.allSatisfy(\.isNumber) ? start..<end : nil
        }
        return matches.enumerated().map { index, match in
            let line = lineStart(match.range.lowerBound)
            let own = number(line)
            let rest = source[match.range.upperBound...]
            let textStart = rest.firstIndex(where: \.isNewline).map(source.index(after:)) ?? source.endIndex
            var textEnd = source.endIndex
            if index + 1 < matches.count {
                let next = lineStart(matches[index + 1].range.lowerBound)
                textEnd = number(next)?.lowerBound ?? next
            }
            textEnd = max(textEnd, textStart)
            while textEnd > textStart, source[source.index(before: textEnd)].isWhitespace {
                textEnd = source.index(before: textEnd)
            }
            let (_, h, m, s, ms) = match.output
            let time = ((Int(h) ?? 0) * 3600 + (Int(m) ?? 0) * 60 + (Int(s) ?? 0)) * 1000 + (Int(ms) ?? 0)
            return (own?.lowerBound ?? line, own, time, textStart..<textEnd)
        }
    }

    private static func insertSRT(_ source: String, start: Int, end: Int, text: String, newline: String) -> String {
        let blocks = srtBlocks(source)
        let separator = source.contains(/\d\.\d{3}[ \t]*-->/) ? "." : ","
        let block = ["0", "\(clock(start, separator: separator)) --> \(clock(end, separator: separator))"]
            + lines(text)
        var result = source
        if let next = blocks.first(where: { $0.start > start }) {
            result.insert(contentsOf: block.joined(separator: newline) + newline + newline, at: next.head)
        } else {
            while result.last?.isWhitespace == true { result.removeLast() }
            if !result.isEmpty { result += newline + newline }
            result += block.joined(separator: newline) + newline
        }
        return renumbered(result)
    }

    private static func insertSMI(_ source: String, start: Int, end: Int, text: String,
                                  language: String, newline: String) -> String {
        let attribute = language.isEmpty ? "" : " Class=\(language)"
        let sync = { (time: Int, content: String) in "<SYNC Start=\(time)><P\(attribute)>\(content)\(newline)" }
        let syncs = syncMatches(in: source)
        let position = { (isAfter: (Int) -> Bool) in
            syncs.first { isAfter(Int(source[$0.digits]) ?? 0) }?.tag
                ?? source.range(of: "</body>", options: .caseInsensitive)?.lowerBound
                ?? source.endIndex
        }
        // 같은 언어의 다음 자막이 바로 이어지면 지우는 SYNC 가 필요 없다
        let meetsNext = parse(source, extension: "smi")
            .contains { $0.language.uppercased() == language.uppercased() && $0.start == end }
        let first = position { $0 > start }
        var edits = [(first, sync(start, smiText(text)))]
        if !meetsNext {
            let second = position { $0 >= end }
            if second == first {
                edits[0].1 += sync(end, "&nbsp;")
            } else {
                edits.append((second, sync(end, "&nbsp;")))
            }
        }
        var result = source
        for edit in edits.sorted(by: { $0.0 > $1.0 }) {
            let needsNewline = edit.0 > result.startIndex && !result[result.index(before: edit.0)].isNewline
            result.insert(contentsOf: (needsNewline ? newline : "") + edit.1, at: edit.0)
        }
        return result
    }
}
