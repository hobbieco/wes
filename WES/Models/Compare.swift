import Foundation

/// 비교할 자막: 탭에 열린 파일. 언어가 여럿인 SMI 는 언어까지
struct CompareSource: Hashable {
    let url: URL
    var language: String?

    var title: String { url.lastPathComponent + (language.map { " · \($0)" } ?? "") }
}

/// 비교 표의 한 행. 보고 있는 줄(cue)과 비교 자막의 줄(other). 짝이 없으면 한쪽만 있다
struct CompareRow: Identifiable {
    var cue: SubtitleCue?
    var other: SubtitleCue?

    /// 보는 줄은 자막 번호 그대로라 표의 선택과 맞는다
    var id: Int { cue?.id ?? Self.otherOnlyID + (other?.id ?? 0) }
    static let otherOnlyID = 1_000_000

    /// 이보다 적게 다르면 같은 시간으로 본다 (밀리초)
    static let tolerance = 100

    static func differs(_ a: Int?, _ b: Int?) -> Bool {
        guard let a, let b else { return (a == nil) != (b == nil) }
        return abs(a - b) >= tolerance
    }

    /// 시간 순서를 지키며 겹치는 줄끼리 한 번씩 짝짓는다. 다음 줄도 겹치고 시작이 더 가까우면 지금 줄은 혼자 둔다
    static func pair(_ cues: [SubtitleCue], _ others: [SubtitleCue]) -> [CompareRow] {
        var rows: [CompareRow] = []
        var i = 0, j = 0
        while i < cues.count, j < others.count {
            let cue = cues[i], other = others[j]
            let gap = abs(cue.start - other.start)
            if overlap(cue, other) <= 0 {
                if cue.start <= other.start {
                    rows.append(CompareRow(cue: cue))
                    i += 1
                } else {
                    rows.append(CompareRow(other: other))
                    j += 1
                }
            } else if j + 1 < others.count, overlap(cue, others[j + 1]) > 0,
                      abs(cue.start - others[j + 1].start) < gap {
                rows.append(CompareRow(other: other))
                j += 1
            } else if i + 1 < cues.count, overlap(cues[i + 1], other) > 0,
                      abs(cues[i + 1].start - other.start) < gap {
                rows.append(CompareRow(cue: cue))
                i += 1
            } else {
                rows.append(CompareRow(cue: cue, other: other))
                i += 1
                j += 1
            }
        }
        rows += cues[i...].map { CompareRow(cue: $0) }
        rows += others[j...].map { CompareRow(other: $0) }
        return rows
    }

    /// 함께 보이는 시간. 끝이 없는 줄은 뒤가 계속 이어진다
    private static func overlap(_ a: SubtitleCue, _ b: SubtitleCue) -> Int {
        let start = max(a.start, b.start)
        let end = min(a.end ?? .max, b.end ?? .max)
        // 둘 다 끝이 없으면 시작이 같을 때만
        if end == .max { return a.start == b.start ? 1 : 0 }
        return end - start
    }
}
