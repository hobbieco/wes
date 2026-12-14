import SwiftUI

/// 영상 오른쪽: 영상 설정과 자막 모양. 여기서 바꾼 값은 앱을 끄면 설정 창의 기본값으로 돌아간다
struct VideoPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var playback = model.playback
        // 영상 칸이 낮으면 스크롤한다
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header("Video", isDefault: model.display.videoSize == model.defaultSettings.videoSize
                       && playback.speed == model.defaultSettings.speed) {
                    model.display.videoSize = model.defaultSettings.videoSize
                    playback.speed = model.defaultSettings.speed
                }
                VideoFields(size: $model.display.videoSize, speed: $playback.speed, ratio: .init(
                    fixed: model.isVirtual ? nil : playback.videoSize.map(VideoSize.ratioLabel) ?? "",
                    isPortrait: $model.isPortrait))
                Divider()
                header("Subtitle", isDefault: model.display.subtitle == model.defaultSettings.subtitle) {
                    model.display.subtitle = model.defaultSettings.subtitle
                }
                SubtitleFields(subtitle: $model.display.subtitle)
                Divider()
                WaveformField(isOn: $model.display.showsWaveform, seconds: $model.display.waveformSeconds)
                AutoMarkerField(isOn: $model.display.usesAutoMarker, lead: $model.display.markerLead)
                DurationField(seconds: $model.display.newDuration)
            }
            .padding(UIMetrics.barPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // 스크롤 막대가 늘 보이는 설정이면 그 폭만큼 넓힌다. 안 그러면 막대가 반쯤 잘린다
        .frame(width: UIMetrics.videoPanelWidth + Self.scrollerWidth)
    }

    private static var scrollerWidth: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    /// 제목과, 오른쪽 끝의 기본값 복원
    private func header(_ title: String, isDefault: Bool, restore: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Button("Restore Defaults", systemImage: "arrow.counterclockwise", action: restore)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Restore \(title) defaults")
                .disabled(isDefault)
        }
    }
}

/// 파형 위: 왼쪽 직접 마커, 가운데(재생선 위) 현재 시간과 자막 추가, 오른쪽 자동 마커
struct TimeBar: View {
    @Environment(AppModel.self) private var model
    /// 끌기 시작할 때의 시간
    @State private var dragStart: Double?
    /// 끌고 있는 마커가 지금 끝 마커인지. 다른 마커를 지나면 바뀐다
    @State private var draggedIsEnd: Bool?
    /// 끌기 전의 마커 (되돌리기)
    @State private var markersBeforeDrag: Markers?
    /// 1pt 에 10ms
    private static let secondsPerPoint = 0.01

    var body: some View {
        // 현재 시간 양옆의 내용 폭이 비슷해, 늘어나는 간격을 고르게 두면 가운데에 남는다
        HStack(spacing: 0) {
            gap
            manualMarkers
            gap
            transport
            gap
            autoMarker
            gap
            overlapNavigator
            gap
            audioMenu
        }
        .frame(height: UIMetrics.timeBarHeight)
        .padding(.trailing, UIMetrics.barPadding)
        .frame(maxWidth: .infinity)
    }

    private var gap: some View { Spacer(minLength: 4) }

    /// 시작(▶), 끝(◀) 마커
    private var manualMarkers: some View {
        HStack(spacing: 12) {
            manualMarker(isEnd: false)
            manualMarker(isEnd: true)
        }
    }

    private func manualMarker(isEnd: Bool) -> some View {
        markerLabel(isEnd ? model.playback.endMarker : model.playback.marker,
                    symbol: isEnd ? "arrowtriangle.left.fill" : "arrowtriangle.right.fill",
                    color: .green, isActive: !model.playback.usesAutoMarker)
            .help("\(isEnd ? "End" : "Start") marker. Click to go there. While paused, drag left or right to adjust")
            .contentShape(Rectangle())
            .pointerStyle(canDragMarker(isEnd: isEnd) ? .columnResize : nil)
            .gesture(markerDrag(isEnd: isEnd))
            .onTapGesture {
                if !model.playback.usesAutoMarker { go(to: isEnd ? model.playback.endMarker : model.playback.marker) }
            }
    }

    private var autoMarker: some View {
        markerLabel(model.autoMarkerTime, symbol: "arrowtriangle.down.fill", color: .purple, isActive: model.playback.usesAutoMarker)
            .help("Auto marker. Click to go there")
            .contentShape(Rectangle())
            .onTapGesture {
                if model.playback.usesAutoMarker { go(to: model.autoMarkerTime) }
            }
    }

    private func go(to marker: Double?) {
        if let marker { model.playback.seek(to: marker) }
    }

    /// 겹치는 곳으로 이동. 가운데는 지금 동시에 떠 있는 자막 수. 겹침이 없는 자막이면 비활성
    private var overlapNavigator: some View {
        TimelineView(.animation(paused: !model.playback.isPlaying)) { _ in
            let time = Int((model.playback.position * 1000).rounded())
            HStack(spacing: 4) {
                overlapButton("Previous Overlap", "chevron.left", forward: false, time: time)
                Text("\(model.overlapCount(at: time))")
                    .font(.callout.monospacedDigit())
                    .frame(minWidth: 18)
                    .help("Subtitles shown at the current time")
                overlapButton("Next Overlap", "chevron.right", forward: true, time: time)
            }
        }
        .fixedSize()
        .disabled(model.overlapTargets.isEmpty)
    }

    private func overlapButton(_ title: String, _ symbol: String, forward: Bool, time: Int) -> some View {
        Button(title, systemImage: symbol) { model.jumpToOverlap(forward: forward) }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(model.overlap(from: time, forward: forward) == nil)
            .help(title)
    }

    /// 오디오 트랙. 고를 것이 없으면 비활성
    private var audioMenu: some View {
        let playback = model.playback
        let tracks = Array(playback.audioTracks.enumerated())
        let selected = tracks.first { $0.element.id == playback.audioTrack } ?? tracks.first
        return Menu(selected.map { $0.element.shortLabel(number: $0.offset + 1) } ?? "No audio") {
            ForEach(tracks, id: \.element.id) { index, track in
                Toggle(track.label(number: index + 1), isOn: Binding(
                    get: { track.id == playback.audioTrack },
                    set: { _ in playback.selectAudio(track.id) }))
                    .disabled(!track.isPlayable)
            }
        }
        .fixedSize()
        .disabled(tracks.count < 2)
        .help("Audio track")
    }

    private var transport: some View {
        HStack {
            addButton(endingThere: true)
            skip("Back 10 Seconds", "backward.fill", forward: false)
            TimelineView(.animation(paused: !model.playback.isPlaying)) { _ in
                Text(Self.clock(model.playback.position))
                    .font(.title3.monospacedDigit())
            }
            .help("Current time. While paused, drag left or right to adjust")
            .contentShape(Rectangle())
            .pointerStyle(model.playback.isPlaying ? nil : .columnResize)
            .gesture(timeDrag)
            skip("Forward 10 Seconds", "forward.fill", forward: true)
            addButton(endingThere: false)
        }
    }

    private func addButton(endingThere: Bool) -> some View {
        TimelineView(.animation(paused: !model.playback.isPlaying)) { _ in
            Button("Add Sub") { model.addCue(endingThere: endingThere) }
                .disabled(!model.canAddCue(at: Int((model.playback.position * 1000).rounded()),
                                           endingThere: endingThere))
        }
        .fixedSize()
        .help(endingThere ? "Add a subtitle ending here" : "Add a subtitle starting here")
    }

    private func skip(_ title: String, _ symbol: String, forward: Bool) -> some View {
        Button(title, systemImage: symbol) { model.playback.seek(forward: forward) }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(title)
    }

    /// 아이콘은 늘 마커 색. 시간은 없거나 쓰지 않는 마커면 회색
    private func markerLabel(_ time: Double?, symbol: String, color: Color, isActive: Bool) -> some View {
        Label {
            Text(time.map(Self.clock) ?? "--:--:--.---")
                .foregroundStyle(time != nil && isActive ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.callout.monospacedDigit())
        .fixedSize()
    }

    private func canDragMarker(isEnd: Bool) -> Bool {
        let playback = model.playback
        let marker = isEnd ? playback.endMarker : playback.marker
        return marker != nil && !playback.usesAutoMarker && !playback.isPlaying
    }

    /// 시간 끌기는 멈춰 있을 때만
    private var timeDrag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let playback = model.playback
                guard !playback.isPlaying else { return }
                if dragStart == nil {
                    // 끄는 동안 플레이어의 늦은 위치를 따라가지 않는다
                    playback.isScrubbing = true
                    dragStart = playback.currentTime
                }
                playback.seek(to: playback.clamped((dragStart ?? 0) + value.translation.width * Self.secondsPerPoint))
            }
            .onEnded { _ in
                dragStart = nil
                model.playback.isScrubbing = false
            }
    }

    private func markerDrag(isEnd: Bool) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let playback = model.playback
                if dragStart == nil {
                    guard canDragMarker(isEnd: isEnd) else { return }
                    dragStart = isEnd ? playback.endMarker : playback.marker
                    draggedIsEnd = isEnd
                    markersBeforeDrag = model.markers
                }
                guard let start = dragStart, let role = draggedIsEnd else { return }
                let moved = playback.clamped(start + value.translation.width * Self.secondsPerPoint)
                draggedIsEnd = playback.placeMarker(moved, isEnd: role)
            }
            .onEnded { _ in
                if let markersBeforeDrag { model.recordMarkers(since: markersBeforeDrag) }
                dragStart = nil
                draggedIsEnd = nil
                markersBeforeDrag = nil
            }
    }

    private static func clock(_ seconds: Double) -> String {
        SubtitleCue.clock(Int((seconds * 1000).rounded()))
    }
}
