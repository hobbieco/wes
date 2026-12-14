/// 자막 바를 펼쳤을 때의 줄 배치. 먼저 시작한 자막이 아래(0), 겹치는 자막은 그 위 빈 줄에 둔다.
/// 파일 전체로 정해서 시간을 옮겨 다녀도 막대의 줄과 높이가 그대로다
struct SubtitleLanes {
    /// 겹침이 없어도 두는 줄 수. 끌어서 겹칠 때 올라갈 자리
    static let minimumRows = 2
    /// 설정에서 고를 수 있는 최대 줄 수
    static let maximumRowsRange = 2...10

    private var lanes: [SubtitleCue.ID: Int] = [:]
    /// 가장 많이 겹치는 수. 자막이 없어도 1
    private(set) var count = 1
    /// 다른 자막이 떠 있는 중에 새 자막이 시작하는 곳 (시간순, 시간마다 하나)
    private(set) var overlaps: [(start: Int, id: SubtitleCue.ID)] = []

    init(_ cues: [SubtitleCue] = []) {
        /// 줄마다 마지막 자막이 끝나는 시간
        var ends: [Int] = []
        var lastEnd = Int.min
        for cue in cues.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            let end = cue.end.map { max($0, cue.start + 1) } ?? .max
            if cue.start < lastEnd, overlaps.last?.start != cue.start {
                overlaps.append((cue.start, cue.id))
            }
            lastEnd = max(lastEnd, end)
            if let lane = ends.firstIndex(where: { $0 <= cue.start }) {
                ends[lane] = end
                lanes[cue.id] = lane
            } else {
                lanes[cue.id] = ends.count
                ends.append(end)
            }
        }
        count = max(ends.count, 1)
    }

    func lane(of id: SubtitleCue.ID) -> Int { lanes[id] ?? 0 }

    /// 화면에 보이는 줄 수. maximum 을 넘는 줄은 스크롤해서 본다
    func rows(maximum: Int) -> Int { max(Self.minimumRows, min(count, maximum)) }

    /// 끌 때 막는 자막. 겹칠 수 있는 자막은 아랫줄이면 아랫줄의 앞뒤에만 막히고,
    /// 윗줄이거나 위로 끌어 올렸으면(lifted) 막히지 않는다. SMI 는 늘 막힌다
    func blockers(of cue: SubtitleCue, in cues: [SubtitleCue], lifted: Bool) -> [SubtitleCue] {
        guard cue.allowsOverlap else { return cues }
        guard !lifted, lane(of: cue.id) == 0 else { return [] }
        return cues.filter { lane(of: $0.id) == 0 }
    }

    /// 끄는 중인 막대의 줄: 다른 막대는 그대로 두고, start~end 와 겹치지 않는 가장 아래 줄
    func freeLane(for id: SubtitleCue.ID, start: Int, end: Int?, in cues: [SubtitleCue]) -> Int {
        let end = end ?? .max
        let taken = Set(cues.filter { $0.id != id && $0.start < end && start < ($0.end ?? .max) }.map { lane(of: $0.id) })
        return (0...taken.count).first { !taken.contains($0) } ?? 0
    }
}
