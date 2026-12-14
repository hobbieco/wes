import Foundation

/// 시간 일괄 조정: 비율(fps 변환)을 곱하고 밀거나 당긴다. 구간이 있으면 구간에 걸치거나 든 자막만
struct TimeAdjust {
    /// 밀리초. 음수면 당긴다
    var shift = 0
    /// 자막 fps ÷ 영상 fps
    var factor = 1.0
    /// nil 이면 전체. 밀리초
    var range: Range<Int>?
    /// 비율을 곱할 때 제자리에 남는 곳. nil 이면 전체는 0초, 구간은 첫 자막
    var origin: Origin?
    /// 영상 길이(밀리초). 옮긴 자막이 넘으면 적용할 수 없다. nil 이면 제한 없음
    var limit: Int?

    enum Origin: Equatable {
        case zero, first, last
        /// 영상 끝이나 마커 위치(밀리초)
        case at(Int)
    }

    static let frameRates: [(name: String, value: Double)] = [
        ("23.976", 24000.0 / 1001), ("24", 24), ("25", 25), ("29.97", 30000.0 / 1001), ("30", 30),
    ]

    /// 직접 입력한 fps. 0 이하나 숫자가 아니면 nil. 목록의 값(23.976 등)은 정확한 비율로 바꾼다
    static func frameRate(from text: String) -> Double? {
        guard let rate = Double(text.trimmingCharacters(in: .whitespaces)),
              rate > 0, rate.isFinite else { return nil }
        return frameRates.first { abs($0.value - rate) < 0.001 }?.value ?? rate
    }

    /// 첫 자막은 그대로 두고 선택 자막의 시작이 마커에 오도록 추정한 자막 fps
    struct RateEstimate {
        /// 마커에 정확히 맞는 값
        let measured: Double
        /// 측정값에 가장 가까운 표준 fps
        let standard: Double
        /// 표준과 0.05% 안이면 기본으로 표준을 쓴다 (23.976 과 24 의 차이는 0.1%)
        let isClose: Bool

        /// cueStart, marker 는 첫 자막 시작부터 잰, 0 보다 큰 밀리초
        init(cueStart: Int, marker: Int, videoRate: Double) {
            let measured = videoRate * Double(marker) / Double(cueStart)
            let standard = frameRates.map(\.value).min { abs($0 - measured) < abs($1 - measured) } ?? videoRate
            self.measured = measured
            self.standard = standard
            isClose = abs(measured / standard - 1) < 0.0005
        }
    }

    enum Failure: Error {
        case beforeZero, afterEnd, overlap

        var message: String {
            switch self {
            case .beforeZero: "A subtitle would start before 00:00."
            case .afterEnd: "A subtitle would end after the video ends."
            case .overlap: "Subtitles would overlap ones outside the range."
            }
        }
    }

    func targets(in cues: [SubtitleCue]) -> [SubtitleCue] {
        guard let range else { return cues }
        return cues.filter { $0.start < range.upperBound && ($0.end ?? .max) > range.lowerBound }
    }

    func time(_ old: Int, in cues: [SubtitleCue]) -> Int {
        mapping(in: cues)(old)
    }

    /// 옛 시간 → 새 시간. 여러 번 옮길 때는 이것을 한 번만 만든다
    private func mapping(in cues: [SubtitleCue]) -> (Int) -> Int {
        let origin = switch self.origin ?? (range == nil ? .zero : .first) {
        case .zero: 0
        case .first: targets(in: cues).map(\.start).min() ?? 0
        case .last: targets(in: cues).map(\.start).max() ?? 0
        case .at(let time): time
        }
        return { Int((Double(origin) + Double($0 - origin) * factor).rounded()) + shift }
    }

    /// 시간만 고친 원문
    func apply(to source: String, extension type: String) throws(Failure) -> String {
        let cues = SubtitleCue.parse(source, extension: type)
        let selected = targets(in: cues)
        guard !selected.isEmpty else { return source }
        let moved = mapping(in: cues)
        guard selected.allSatisfy({ moved($0.start) >= 0 }) else { throw .beforeZero }
        if let limit, selected.contains(where: { moved($0.end ?? $0.start) > limit }) { throw .afterEnd }
        let ids = Set(selected.map(\.id))
        // 범위 밖 자막을 넘지 못한다 (원래 겹쳐 있던 만큼은 둔다)
        // ASS 는 겹침을 막지 않는다
        for (language, group) in Dictionary(grouping: selected.filter { !$0.isASS }, by: { $0.language.uppercased() }) {
            let others = cues.filter { !ids.contains($0.id) && $0.language.uppercased() == language }
            let first = group.map(\.start).min() ?? 0
            let last = group.map { $0.end ?? $0.start }.max() ?? 0
            let lower = others.filter { $0.start < first }.compactMap(\.end).max() ?? 0
            let upper = others.filter { $0.start > first }.map(\.start).min() ?? .max
            guard moved(first) >= min(lower, first), moved(last) <= max(upper, last) else { throw .overlap }
        }
        switch type.lowercased() {
        case "srt":
            return SubtitleCue.retimeSRT(source, cues: selected, moved: moved)
        case "smi":
            return applySMI(to: source, cues: cues, ids: ids, moved: moved)
        case "ass", "ssa":
            return SubtitleCue.retimeASS(source, cues: selected, moved: moved)
        default:
            return source
        }
    }

    /// SYNC 의 숫자를 고친다. 범위 안팎이 맞닿은 곳에는 지우는 SYNC 를 넣어 밖의 자막을 그대로 둔다
    private func applySMI(to source: String, cues: [SubtitleCue], ids: Set<Int>, moved: (Int) -> Int) -> String {
        let syncs = SubtitleCue.syncMatches(in: source)
        let newline = source.contains("\r\n") ? "\r\n" : "\n"
        var edits: [(range: Range<String.Index>, text: String)] = []
        let starting = Dictionary(cues.map { ($0.startMark, $0) }, uniquingKeysWith: { first, _ in first })
        let ending = Dictionary(cues.filter(\.endsAtBlank).compactMap { cue in cue.endMark.map { ($0, cue) } },
                                uniquingKeysWith: { first, _ in first })
        for (mark, sync) in syncs.enumerated() {
            let old = Int(source[sync.digits]) ?? 0
            // 자막이거나 자막을 지우는 SYNC 는 그 자막을 따르고, 나머지는 시간으로 본다
            let owner = starting[mark] ?? ending[mark]
            guard owner.map({ ids.contains($0.id) }) ?? (range?.contains(old) ?? true) else { continue }
            edits.append((sync.digits, String(max(moved(old), 0))))
        }
        for previous in cues where !previous.endsAtBlank {
            guard let mark = previous.endMark, let next = starting[mark],
                  ids.contains(previous.id) != ids.contains(next.id), moved(next.start) != next.start
            else { continue }
            let time = ids.contains(previous.id) ? moved(next.start) : next.start
            let language = previous.language.isEmpty ? "" : " Class=\(previous.language)"
            let position = syncs[mark].tag
            edits.append((position..<position, "<SYNC Start=\(time)><P\(language)>&nbsp;\(newline)"))
        }
        var result = source
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            result.replaceSubrange(edit.range, with: edit.text)
        }
        return result
    }
}
