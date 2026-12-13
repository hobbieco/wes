import SwiftUI

/// 영상 아래 파형(기본 10초). 재생선은 가운데 고정. 위 자막 막대(비교 중이면 두 줄), 마커 줄, L, R
struct WaveformView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SubtitleListPosition.key) private var listPosition = SubtitleListPosition.bottom
    @AppStorage(EditorLayout.showsVideoKey) private var showsVideo = true
    @AppStorage("showsVideoPanel") private var showsPanel = true
    /// 끌고 있는 자막과 바뀐 시간
    @State private var drag: Drag?
    /// 표시줄에서 잡은 마커. 움직였으면 놓을 때 지우지 않는다
    @State private var markerGrip: (isEnd: Bool, moved: Bool, before: Markers)?

    /// 파형을 끌어 이동하기 시작한 시간
    @State private var panStart: Double?
    /// 마커 줄의 초록 구간을 잡았을 때의 마커
    @State private var rangeGrip: Markers?
    /// 잡은 구간을 움직였는지. 움직이지 않고 놓으면 해제
    @State private var rangeMoved = false

    private enum Grip {
        case start, end, body
    }

    private struct Drag {
        let cue: SubtitleCue
        let grip: Grip
        /// 비교 자막의 막대인지
        let isOther: Bool
        /// start·end 는 시간, body 는 이동량의 범위
        let range: ClosedRange<Int>
        var start: Int
        var end: Int?
    }

    /// 방금 읽은 파형이 나타나는 중. 멈춰 있어도 그동안은 다시 그린다
    @State private var isFading = false
    private static let fadeSeconds = 0.3

    private var seconds: Double { Double(model.display.waveformSeconds) }
    private static let markerHeight: CGFloat = 14
    private static let waveHeight: CGFloat = 34
    private static let barHeight: CGFloat = 14
    private static let grip: CGFloat = 6
    private static let flagWidth: CGFloat = 9
    /// 마커가 재생선에 붙는 거리
    private static let snapDistance: CGFloat = 8
    /// 이보다 적게 움직이면 클릭
    private static let dragThreshold: CGFloat = 4

    private var isComparing: Bool {
        EditorLayout(model, position: listPosition, showsVideo: showsVideo, showsPanel: showsPanel).isComparing
    }
    /// 위에서부터 막대 줄마다 비교 자막인지. 위는 표의 왼쪽, 아래는 오른쪽(비교)
    private var lanes: [Bool] { isComparing ? [false, true] : [false] }
    private var barsHeight: CGFloat { Self.barHeight * CGFloat(lanes.count) }
    /// 마커 줄은 자막 막대 아래, 파형 바로 위
    private var markerTop: CGFloat { barsHeight }
    private func isMarkerRow(_ point: CGPoint) -> Bool {
        (markerTop..<(markerTop + Self.markerHeight)).contains(point.y)
    }
    /// L 과 R 이 만나는 가운데선
    private var center: CGFloat { Self.markerHeight + barsHeight + Self.waveHeight }

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(paused: !model.playback.isPlaying && !isFading)) { _ in
                canvas(position: model.playback.position)
            }
            .task(id: model.playback.shownChunkReadAt) {
                guard CACurrentMediaTime() - model.playback.shownChunkReadAt < Self.fadeSeconds else { return }
                isFading = true
                try? await Task.sleep(for: .seconds(Self.fadeSeconds + 0.05))
                if !Task.isCancelled { isFading = false }
            }
            // 재생 중에 매 프레임 다시 만들지 않도록 TimelineView 밖에 붙인다
            .contentShape(Rectangle())
            .gesture(gesture(width: geometry.size.width))
            .overlay { RightClickArea { placeMarker(at: $0, isEnd: true, width: geometry.size.width) } }
            .onContinuousHover { phase in
                if case .active(let point) = phase,
                   flag(at: point, position: model.playback.position, width: geometry.size.width) != nil {
                    NSCursor.openHand.set()
                    return
                }
                if case .active(let point) = phase,
                   isInRange(point, position: model.playback.position, width: geometry.size.width) {
                    NSCursor.openHand.set()
                    return
                }
                guard case .active(let point) = phase,
                      let hit = grip(at: point, position: model.playback.position, width: geometry.size.width) else {
                    NSCursor.arrow.set()
                    return
                }
                (hit.grip == .body ? NSCursor.openHand : .resizeLeftRight).set()
            }
        }
        .frame(height: center + Self.waveHeight)
        .help("Click the waveform for the start marker, right-click for the end marker. Drag a flag to move it, click it to remove. Drag the waveform to scroll. While paused, drag the green range to move it or click it to clear it, drag a subtitle bar or its ends.")
    }

    private var canPan: Bool { model.playback.hasItem }

    /// 파형이 손에 붙어 움직인다: 왼쪽으로 끌면 뒤 시간
    private func pan(by translation: CGFloat, width: CGFloat) {
        let playback = model.playback
        if panStart == nil {
            guard canPan, abs(translation) > Self.dragThreshold else { return }
            NSCursor.closedHand.set()
            // 재생 막대처럼 끄는 동안은 멈추고, 놓으면 이어서 재생한다
            let start = playback.position
            playback.beginScrub()
            panStart = start
        }
        playback.seek(to: playback.clamped((panStart ?? 0) - translation / width * seconds))
    }

    /// 두 마커가 다 있으면 마커 줄의 초록 구간을 잡아 통째로 옮길 수 있다
    private func isInRange(_ point: CGPoint, position: Double, width: CGFloat) -> Bool {
        guard !model.playback.usesAutoMarker, isMarkerRow(point), let range = model.playback.markerRange,
              flag(at: point, position: position, width: width) == nil else { return false }
        return range.contains(time(point.x, position: position, width: width))
    }

    /// 길이를 유지하고 영상 처음과 끝 안에서 옮긴다. 자막은 그대로
    private func moveRange(from before: Markers, by delta: Double, width: CGFloat) {
        guard let start = before.start, let end = before.end else { return }
        // 시작과 끝 중 재생선에 가까운 쪽을 붙인다
        let position = model.playback.position
        let near = [start + delta, end + delta].min { abs($0 - position) < abs($1 - position) } ?? position
        let delta = delta + snapped(near, width: width) - near
        let duration = model.playback.duration > 0 ? model.playback.duration : .infinity
        let moved = min(max(delta, -start), max(duration - end, 0))
        // 순서가 뒤바뀌지 않게 가는 쪽의 마커부터 옮긴다
        if start + moved > (model.playback.marker ?? 0) {
            model.playback.endMarker = end + moved
            model.playback.marker = start + moved
        } else {
            model.playback.marker = start + moved
            model.playback.endMarker = end + moved
        }
    }

    /// 멈춰 있을 때 재생선 가까이의 마커는 그 시간에 붙인다 (자막 막대는 붙이지 않는다)
    private func snapped(_ time: Double, width: CGFloat) -> Double {
        let playback = model.playback
        guard !playback.isPlaying, abs(time - playback.position) <= Self.snapDistance / width * seconds
        else { return time }
        return playback.position
    }

    private func x(_ time: Double, position: Double, width: CGFloat) -> CGFloat {
        width / 2 + (time - position) / seconds * width
    }

    private func time(_ x: CGFloat, position: Double, width: CGFloat) -> Double {
        position + (x - width / 2) / width * seconds
    }

    private func canvas(position: Double) -> some View {
        // 파형을 꺼도 자리와 자막 막대·마커는 그대로
        let waveform = model.display.showsWaveform ? model.playback.waveform : Waveform()
        let usesAuto = model.playback.usesAutoMarker
        // 직접 마커는 자동 마커를 쓰는 동안 흐리게
        let manual = Color.green.opacity(usesAuto ? 0.3 : 1)
        // 깃발은 시작이 오른쪽(▶), 끝이 왼쪽(◀), 자동은 아래(▼)를 가리킨다
        let markers: [(time: Double?, color: Color, side: CGFloat)] = [
            (model.playback.marker, manual, 1),
            (model.playback.endMarker, manual, -1),
            (usesAuto ? model.playback.autoMarker : nil, .purple, 0),
        ]
        let span = model.playback.targetSpan
        let duration = model.playback.duration
        let lanes = lanes.map { isOther in
            (isOther: isOther, cues: isOther ? model.comparedCues : model.visibleCues,
             selected: isOther ? model.selectedOtherCue : model.selectedCue)
        }
        let markerTop = markerTop
        let barsHeight = barsHeight
        // 영상 밖의 막대 줄에 쓰는 이름. 드롭다운의 표기와 같다
        let names = lanes.map { (($0.isOther ? model.compareSource : model.currentSource)?.title) ?? "" }
        let middle = center
        let unread = model.display.showsWaveform ? model.playback.unreadWaveform(at: position) : []
        let now = CACurrentMediaTime()
        // 읽은 지 얼마 안 된 조각은 그라데이션에서 서서히 바뀐다 (0~1)
        let shownness = { (chunk: Int) -> Double in
            guard let readAt = waveform.chunks[chunk]?.readAt else { return 0 }
            return min(max((now - readAt) / Self.fadeSeconds, 0), 1)
        }
        let fading = waveform.chunks.keys.filter { shownness($0) < 1 }
        let length = Double(Waveform.chunkSeconds)
        return Canvas { context, size in
            let top = Self.markerHeight
            context.fill(Path(CGRect(x: 0, y: markerTop, width: size.width, height: top)),
                         with: .color(.secondary.opacity(0.1)))
            // 위쪽은 아래에서 위로, 아래쪽은 위에서 아래로 자란다
            for (isRight, base, direction) in [(false, middle, -1.0), (true, middle, 1.0)] {
                // 아직 읽지 않았거나 나타나는 중인 곳의 그라데이션. 가운데 막대 쪽이 진하고, 바깥 절반은 비운다
                let placeholders = unread.map { ($0, 1.0) } + fading.map {
                    (Double($0) * length...Double($0 + 1) * length, 1 - shownness($0))
                }
                for (span, opacity) in placeholders {
                    let left = x(span.lowerBound, position: position, width: size.width)
                    let right = x(span.upperBound, position: position, width: size.width)
                    let rect = CGRect(x: left, y: direction < 0 ? base - Self.waveHeight : base,
                                      width: right - left, height: Self.waveHeight)
                    context.fill(Path(rect), with: .linearGradient(
                        Gradient(colors: [.accentColor.opacity(0.35 * opacity), .clear]),
                        startPoint: CGPoint(x: 0, y: base),
                        endPoint: CGPoint(x: 0, y: base + direction * Self.waveHeight / 2)))
                }
                var path = Path()
                var appearing: [Int: Path] = [:]
                for column in 0..<Int(size.width) {
                    let from = time(CGFloat(column), position: position, width: size.width)
                    let to = time(CGFloat(column + 1), position: position, width: size.width)
                    guard to > 0, let peak = waveform.peak(
                        from: Int(from * Double(Waveform.peaksPerSecond)),
                        to: Int(to * Double(Waveform.peaksPerSecond)), isRight: isRight) else { continue }
                    let length = CGFloat(min(peak, 1).squareRoot()) * Self.waveHeight
                    let bar = CGRect(x: CGFloat(column), y: direction < 0 ? base - length : base,
                                     width: 1, height: length)
                    let chunk = Int(max(from, 0)) / Waveform.chunkSeconds
                    if fading.contains(chunk) {
                        appearing[chunk, default: Path()].addRect(bar)
                    } else {
                        path.addRect(bar)
                    }
                }
                context.fill(path, with: .color(.accentColor.opacity(0.7)))
                for (chunk, path) in appearing {
                    context.fill(path, with: .color(.accentColor.opacity(0.7 * shownness(chunk))))
                }
            }
            // 영상 밖(0초 앞, 끝 뒤)은 마커 줄 위아래를 마커 줄과 같은 색으로 칠하고 자막 막대 줄을 두지 않는다. 길이를 모르면 앞만
            let begin = model.playback.hasItem ? max(x(0, position: position, width: size.width), 0) : 0
            let finish = model.playback.hasItem && duration > 0
                ? min(x(duration, position: position, width: size.width), size.width) : size.width
            context.fill(Path(CGRect(x: begin, y: 0, width: max(finish - begin, 0), height: barsHeight)),
                         with: .color(.secondary.opacity(0.1)))
            for (left, right) in [(0, begin), (finish, size.width)] where right > left {
                for (from, to) in [(0, markerTop), (markerTop + top, size.height)] {
                    context.fill(Path(CGRect(x: left, y: from, width: right - left, height: to - from)),
                                 with: .color(.secondary.opacity(0.1)))
                }
            }
            if model.playback.hasItem {
                for (lane, name) in names.enumerated() where !name.isEmpty {
                    let text = context.resolve(Text(name).font(.callout).foregroundStyle(.secondary))
                    let y = Self.barHeight * (CGFloat(lane) + 0.5)
                    context.draw(text, at: CGPoint(x: x(0, position: position, width: size.width) - 6, y: y),
                                 anchor: .trailing)
                    if duration > 0 {
                        context.draw(text, at: CGPoint(x: x(duration, position: position, width: size.width) + 6, y: y),
                                     anchor: .leading)
                    }
                }
            }
            // 마커 줄과의 경계
            context.fill(Path(CGRect(x: begin, y: markerTop - 1, width: max(finish - begin, 0), height: 1)),
                         with: .color(.secondary.opacity(0.3)))
            for (lane, (isOther, cues, selected)) in lanes.enumerated() {
                let laneTop = Self.barHeight * CGFloat(lane)
                for cue in cues {
                    let (start, end) = shown(cue, isOther: isOther)
                    let left = x(Double(start) / 1000, position: position, width: size.width)
                    let right = end.map { x(Double($0) / 1000, position: position, width: size.width) } ?? size.width
                    guard right > 0, left < size.width else { continue }
                    let bar = CGRect(x: left, y: laneTop + 1, width: max(right - left - 1, 1), height: Self.barHeight - 2)
                    let shape = Path(roundedRect: bar, cornerRadius: 3)
                    let color = (isOther ? model.state(ofOther: cue) : model.state(of: cue)).color
                    if cue.id == selected {
                        context.fill(shape, with: .color(color))
                        context.stroke(shape, with: .color(.primary), lineWidth: 2)
                    } else {
                        context.fill(shape, with: .color(color.opacity(0.5)))
                    }
                }
            }
            // 재생선은 전체 높이. 마커 줄에서는 깃발 밑에 깔리게 먼저 긋는다
            context.fill(Path(CGRect(x: size.width / 2, y: markerTop, width: 1, height: top)), with: .color(.primary))
            // 마커가 없으면 영상 전체가 적용 범위라 옅게 칠한다
            let unmarked = model.playback.marker == nil && model.playback.endMarker == nil
            if unmarked, duration > 0 {
                let left = x(0, position: position, width: size.width)
                let right = x(duration, position: position, width: size.width)
                context.fill(Path(CGRect(x: left, y: markerTop, width: max(right - left, 0), height: top)),
                             with: .color(.green.opacity(usesAuto ? 0.06 : 0.15)))
            }
            if let span {
                let left = x(span.lowerBound, position: position, width: size.width)
                let right = x(min(span.upperBound, duration), position: position, width: size.width)
                context.fill(Path(CGRect(x: left, y: markerTop, width: max(right - left, 0), height: top)),
                             with: .color(.green.opacity(usesAuto ? 0.12 : 0.35)))
            }
            for (time, color, side) in markers {
                guard let marker = time else { continue }
                let at = x(marker, position: position, width: size.width)
                context.fill(Path(CGRect(x: at, y: 0, width: 1, height: size.height)), with: .color(color))
                var flag = Path()
                if side == 0 {
                    flag.move(to: CGPoint(x: at - 5, y: markerTop + 2))
                    flag.addLine(to: CGPoint(x: at + 5, y: markerTop + 2))
                    flag.addLine(to: CGPoint(x: at, y: markerTop + top - 1))
                } else {
                    flag.move(to: CGPoint(x: at, y: markerTop + 1))
                    flag.addLine(to: CGPoint(x: at + side * Self.flagWidth, y: markerTop + top / 2))
                    flag.addLine(to: CGPoint(x: at, y: markerTop + top - 1))
                }
                flag.closeSubpath()
                context.fill(flag, with: .color(color))
            }
            for (from, to) in [(0, markerTop), (markerTop + top, size.height)] {
                context.fill(Path(CGRect(x: size.width / 2, y: from, width: 1, height: to - from)),
                             with: .color(.primary))
            }
            // 끄는 끝의 가이드 선과 시간. 통째로 옮길 때는 양 끝에 선, 시간은 시작
            if let drag {
                let lines = [drag.grip == .end ? nil : drag.start, drag.grip == .start ? nil : drag.end]
                    .compactMap { $0 }
                for (index, time) in lines.enumerated() {
                    let at = x(Double(time) / 1000, position: position, width: size.width)
                    context.fill(Path(CGRect(x: at, y: 0, width: 1, height: size.height)), with: .color(.red))
                    guard index == 0 else { continue }
                    // 오른쪽 끝에서는 선의 왼쪽에 쓴다
                    let fits = at + 90 < size.width
                    context.draw(Text(SubtitleCue.clock(time)).font(.callout.monospacedDigit()).foregroundStyle(.red),
                                 at: CGPoint(x: fits ? at + 4 : at - 4, y: markerTop + top / 2),
                                 anchor: fits ? .leading : .trailing)
                }
            }
        }
    }

    private func shown(_ cue: SubtitleCue, isOther: Bool) -> (Int, Int?) {
        guard let drag, drag.cue.id == cue.id, drag.isOther == isOther else { return (cue.start, cue.end) }
        return (drag.start, drag.end)
    }

    /// 멈춰 있을 때 막대를 잡는 곳. 막대를 셋으로 나눠 왼쪽은 시작, 가운데는 통째 이동, 오른쪽은 종료.
    /// 막대 밖의 빈 곳은 끝에서 6pt 까지 그 끝을 잡는다
    private func grip(at point: CGPoint, position: Double, width: CGFloat) -> (cue: SubtitleCue, grip: Grip)? {
        guard !model.playback.isPlaying, isBarArea(point) else { return nil }
        let at = { (time: Int) in x(Double(time) / 1000, position: position, width: width) }
        let cues = isOtherLane(point) ? model.comparedCues : model.visibleCues
        if let cue = cues.last(where: { point.x >= at($0.start) && point.x < ($0.end.map(at) ?? width) }) {
            let left = at(cue.start)
            let third = ((cue.end.map(at) ?? width) - left) / 3
            if point.x < left + third { return (cue, .start) }
            // 끝이 없는 막대는 오른쪽도 이동
            return (cue, point.x >= left + third * 2 && cue.end != nil ? .end : .body)
        }
        let edges = cues.flatMap { cue -> [(cue: SubtitleCue, grip: Grip, distance: CGFloat)] in
            var result = [(cue, Grip.start, abs(point.x - at(cue.start)))]
            if let end = cue.end { result.append((cue, .end, abs(point.x - at(end)))) }
            return result
        }
        return edges.filter { $0.distance <= Self.grip }.min { $0.distance < $1.distance }.map { ($0.cue, $0.grip) }
    }

    /// 표시줄에서 누른 곳의 마커 깃발. 자동 마커를 쓰는 동안은 잡지 않는다
    private func flag(at point: CGPoint, position: Double, width: CGFloat) -> Bool? {
        guard !model.playback.usesAutoMarker, isMarkerRow(point) else { return nil }
        let flags: [(isEnd: Bool, time: Double?, side: CGFloat)] = [
            (false, model.playback.marker, 1), (true, model.playback.endMarker, -1),
        ]
        return flags.compactMap { flag -> (isEnd: Bool, distance: CGFloat)? in
            guard let time = flag.time else { return nil }
            let center = x(time, position: position, width: width) + flag.side * Self.flagWidth / 2
            let distance = abs(point.x - center)
            return distance <= Self.flagWidth ? (flag.isEnd, distance) : nil
        }
        .min { $0.distance < $1.distance }?.isEnd
    }

    private func gesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let position = model.playback.position
                // 끝나지 못한 이전 끌기가 남아 있으면 버린다 (누른 직후에는 이동량이 0)
                if value.translation == .zero {
                    drag = nil
                    if panStart != nil { model.playback.endScrub() }
                    panStart = nil
                    rangeGrip = isInRange(value.startLocation, position: position, width: width) ? model.markers : nil
                    rangeMoved = false
                    model.draft = nil
                    markerGrip = flag(at: value.startLocation, position: position, width: width)
                        .map { ($0, false, model.markers) }
                }
                // 표시줄의 깃발을 끌면 그 마커가 따라온다
                if let grip = markerGrip {
                    guard grip.moved || isDragging(value) else { return }
                    let moved = max(snapped(time(value.location.x, position: position, width: width), width: width), 0)
                    // 다른 마커를 지나면 역할이 바뀐 채로 계속 끈다
                    markerGrip = (model.playback.placeMarker(moved, isEnd: grip.isEnd), true, grip.before)
                    return
                }
                if let before = rangeGrip {
                    if rangeMoved || isDragging(value) {
                        rangeMoved = true
                        NSCursor.closedHand.set()
                        moveRange(from: before, by: value.translation.width / width * seconds, width: width)
                    }
                    return
                }
                // 마커 줄 아래(파형)를 끌면 이동
                if value.startLocation.y >= markerTop + Self.markerHeight {
                    pan(by: value.translation.width, width: width)
                    return
                }
                guard isBarArea(value.startLocation) else { return }
                let hit = grip(at: value.startLocation, position: position, width: width)
                let isOther = isOtherLane(value.startLocation)
                // 막대를 누르면 선택, 빈 곳을 누르면 해제
                if value.translation == .zero {
                    let at = Int((time(value.startLocation.x, position: position, width: width) * 1000).rounded())
                    let cues = isOther ? model.comparedCues : model.visibleCues
                    select((hit?.cue ?? cues.last { $0.contains(at) })?.id, isOther: isOther)
                }
                if drag == nil, let hit {
                    let all = isOther ? model.comparedAll : model.cues
                    let limits = hit.cue.limits(in: all)
                    let range: ClosedRange<Int>? = switch hit.grip {
                    case .start: limits.start
                    case .end: limits.end
                    case .body: hit.cue.moveRange(in: all)
                    }
                    if let range {
                        drag = Drag(cue: hit.cue, grip: hit.grip, isOther: isOther, range: range,
                                    start: hit.cue.start, end: hit.cue.end)
                        // 누르는 순간부터 표가 그 줄을 보여준다
                        model.draft = CueDraft(id: draftID(hit.cue, isOther), start: hit.cue.start, end: hit.cue.end)
                    }
                }
                guard var changed = drag, abs(value.translation.width) > 0 else { return }
                let moved = Int((value.translation.width / width * seconds * 1000).rounded())
                let clamp = { (value: Int) in min(max(value, changed.range.lowerBound), changed.range.upperBound) }
                switch changed.grip {
                case .start: changed.start = clamp(changed.cue.start + moved)
                case .end: changed.end = changed.cue.end.map { clamp($0 + moved) }
                case .body:
                    let delta = clamp(moved)
                    changed.start = changed.cue.start + delta
                    changed.end = changed.cue.end.map { $0 + delta }
                }
                drag = changed
                model.draft = CueDraft(id: draftID(changed.cue, changed.isOther), start: changed.start, end: changed.end)
            }
            .onEnded { value in
                if let grip = markerGrip {
                    // 끌지 않고 누르기만 했으면 없앤다
                    if !grip.moved {
                        if grip.isEnd { model.playback.endMarker = nil } else { model.playback.marker = nil }
                    }
                    model.recordMarkers(since: grip.before)
                } else if let before = rangeGrip {
                    // 끌지 않고 누르기만 했으면 두 마커를 지운다
                    if !rangeMoved {
                        model.playback.marker = nil
                        model.playback.endMarker = nil
                    }
                    model.recordMarkers(since: before)
                } else if let drag {
                    if drag.isOther {
                        model.retimeOther(drag.cue, start: drag.start, end: drag.end)
                    } else {
                        model.retime(drag.cue, start: drag.start, end: drag.end)
                    }
                } else if panStart == nil, !isDragging(value) {
                    placeMarker(at: value.startLocation, isEnd: false, width: width)
                }
                if panStart != nil {
                    model.playback.endScrub()
                    NSCursor.arrow.set()
                }
                panStart = nil
                rangeGrip = nil
                drag = nil
                model.draft = nil
                markerGrip = nil
            }
    }

    /// 파형을 왼쪽 클릭하면 시작, 오른쪽 클릭하면 끝 마커
    private func placeMarker(at point: CGPoint, isEnd: Bool, width: CGFloat) {
        guard point.y >= markerTop + Self.markerHeight, model.playback.hasItem,
              !model.playback.usesAutoMarker else { return }
        let at = snapped(time(point.x, position: model.playback.position, width: width), width: width)
        let before = model.markers
        model.playback.placeMarker(max(at, 0), isEnd: isEnd)
        model.recordMarkers(since: before)
    }

    private func isBarArea(_ point: CGPoint) -> Bool {
        (0..<barsHeight).contains(point.y)
    }

    private func isOtherLane(_ point: CGPoint) -> Bool {
        let lane = Int(point.y / Self.barHeight)
        return lanes.indices.contains(lane) && lanes[lane]
    }

    /// 표가 끄는 중인 줄을 알아보는 번호
    private func draftID(_ cue: SubtitleCue, _ isOther: Bool) -> Int {
        isOther ? CompareRow.otherOnlyID + cue.id : cue.id
    }

    /// 비교 자막의 줄은 짝이 있으면 그 행을, 없으면 혼자인 행을 선택한다
    private func select(_ id: Int?, isOther: Bool) {
        guard isOther else {
            model.selectedCue = id
            if id == nil { model.otherSelection = nil }
            return
        }
        let row = id.flatMap { id in
            CompareRow.pair(model.tableCues, model.comparedCues).first { $0.other?.id == id }
        }
        model.selectedCue = row?.cue?.id
        model.otherSelection = row?.cue == nil ? row?.id : nil
    }

    private func isDragging(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) > Self.dragThreshold
    }
}

/// SwiftUI 에는 오른쪽 클릭한 위치를 알려주는 것이 없다. 오른쪽 클릭만 받고 나머지는 아래로 넘긴다
private struct RightClickArea: NSViewRepresentable {
    let click: (CGPoint) -> Void

    func makeNSView(context: Context) -> Area { Area() }

    func updateNSView(_ view: Area, context: Context) {
        view.click = click
    }

    final class Area: NSView {
        var click: (CGPoint) -> Void = { _ in }

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .rightMouseDown ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) {
            click(convert(event.locationInWindow, from: nil))
        }
    }
}
