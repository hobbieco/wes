import SwiftUI

/// Subtitle > Shift Times… / Convert Frame Rate… / Convert with Marker…: 대상(구간)과 미리보기, 적용은 같다
struct AdjustTimesView: View {
    enum Kind: String, Identifiable {
        case shift = "Shift Times"
        case frameRate = "Convert Frame Rate"
        case marker = "Convert with Marker"
        var id: String { rawValue }
    }

    let kind: Kind
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var shift = "0"
    /// customTag 면 customRate 에 입력한 값
    @State private var subtitleRate = Self.defaultRate
    @State private var videoRate = Self.defaultRate
    @State private var customRate = ""
    /// fps 변환에서 제자리에 둘 줄
    @State private var origin = TimeAdjust.Origin.zero
    /// 마커 창에서 고른 값. nil 이면 추정에 따른 기본값
    @State private var picksStandard: Bool?
    private static let defaultRate = TimeAdjust.frameRates[0].value
    private static let customTag = 0.0
    /// 10분(밀리초)
    private static let nearInterval = 600_000
    private static let width: CGFloat = 500
    /// 부호가 붙거나 빠져도 표의 열이 움직이지 않는 폭
    private static let changeWidth: CGFloat = 105

    /// 자막 fps. 직접 입력이 잘못되면 nil
    private var sourceRate: Double? {
        subtitleRate == Self.customTag ? TimeAdjust.frameRate(from: customRate) : subtitleRate
    }

    /// 입력이 없거나 잘못돼 적용할 수 없을 때의 안내
    private var inputError: String? {
        if seconds == nil { return "Enter the shift in seconds." }
        if sourceRate == nil { return "Enter the subtitle frame rate." }
        return nil
    }

    private var seconds: Double? { Double(shift.trimmingCharacters(in: .whitespaces)) }

    /// 영상의 fps. 목록의 값과 거의 같으면 정확한 비율로
    private var openedRate: Double {
        guard let rate = model.playback.frameRate else { return Self.defaultRate }
        return TimeAdjust.frameRates.map(\.value).first { abs($0 - rate) < 0.01 } ?? rate
    }

    private var estimate: TimeAdjust.RateEstimate? {
        model.markerAnchor.map {
            .init(cueStart: $0.cue.start - $0.first, marker: $0.marker - $0.first, videoRate: openedRate)
        }
    }

    private var adjust: TimeAdjust {
        // 마커 창은 마커를 구간이 아닌 기준점으로 보고, 첫 자막을 둔 채 전체에 곱한다
        if kind == .marker {
            let rate = estimate.map { (picksStandard ?? $0.isClose) ? $0.standard : $0.measured }
            return TimeAdjust(factor: rate.map { $0 / openedRate } ?? 1, origin: .first, limit: videoEnd)
        }
        return TimeAdjust(shift: Int(((seconds ?? 0) * 1000).rounded()),
                   // 시간 밀기 창에서는 둘이 같아 1
                   factor: sourceRate.map { $0 / videoRate } ?? 1,
                   range: model.adjustRange,
                   origin: kind == .frameRate ? origin : nil,
                   // 빈 탭의 가상 영상은 길이가 자막을 따라가므로 제한하지 않는다
                   limit: model.isVirtual ? nil : videoEnd)
    }

    var body: some View {
        let adjust = adjust
        let targets = adjust.targets(in: model.cues)
        let isChanged = adjust.shift != 0 || adjust.factor != 1
        // 바뀌는 것이 없으면(창을 처음 열 때 등) 검사하지 않는다
        let failure = isChanged ? model.failure(of: adjust) : nil
        VStack(alignment: .leading, spacing: 12) {
            Text(kind.rawValue).font(.headline)
            Grid(alignment: .leading, verticalSpacing: 8) {
                GridRow {
                    Text("Apply to")
                    Text("\(rangeText) · \(targets.count) subtitle\(targets.count == 1 ? "" : "s")")
                        .monospacedDigit()
                }
                switch kind {
                case .marker:
                    if let anchor = model.markerAnchor, let estimate {
                        markerRows(anchor, estimate)
                    }
                case .shift:
                    GridRow {
                        Text("Shift")
                        HStack {
                            TextField("Seconds", text: $shift)
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                            Text("sec  (− earlier, + later)").foregroundStyle(.secondary)
                        }
                    }
                case .frameRate:
                    GridRow {
                        Text("Frame rate")
                        HStack {
                            ratePicker("Video", selection: $videoRate)
                            ratePicker("Subtitle", selection: $subtitleRate, allowsCustom: true)
                                .padding(.leading, 8)
                            // 창 폭이 흔들리지 않게 항상 두고, Custom 일 때만 입력한다
                            TextField("fps", text: $customRate)
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                                .disabled(subtitleRate != Self.customTag)
                        }
                    }
                }
            }
            // 첫 자막과 마지막 자막의 시작이 어떻게 바뀌는지. fps 는 뒤로 갈수록 크게 바뀐다
            // 적용할 수 없어도 보여준다. 기준을 바꿀 수 있고 창 폭이 흔들리지 않는다
            if let first = targets.first, let last = targets.last {
                Divider()
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow {
                        Text("")
                        Text("Before")
                        Text("After")
                        Text("Change")
                    }
                    .foregroundStyle(.secondary)
                    // 처음과 끝 줄은 전체면 영상 시작·끝, 구간이면 두 마커
                    if kind == .frameRate {
                        if let range = model.adjustRange, model.playback.marker != nil {
                            row("Start marker", range.lowerBound, adjust, origin: .at(range.lowerBound))
                        } else {
                            row("Video start", 0, adjust, origin: .zero)
                        }
                    }
                    row("First subtitle", first.start, adjust, origin: .first)
                    if targets.count > 1 {
                        row("Last subtitle", last.start, adjust, origin: .last)
                    }
                    if kind == .frameRate {
                        if let range = model.adjustRange, model.playback.endMarker != nil {
                            row("End marker", range.upperBound, adjust, origin: .at(range.upperBound))
                        } else if let end = videoEnd {
                            row("Video end", end, adjust, origin: .at(end))
                        }
                    }
                }
                .monospacedDigit()
            }
            if kind == .marker {
                Text("The first subtitle stays. Align it first with Shift Times.")
                    .foregroundStyle(.secondary)
                // 첫 자막과 가까우면 틀린 표준값이 나올 수 있다
                let isNear = model.markerAnchor.map { $0.cue.start - $0.first < Self.nearInterval } ?? false
                Text("The farther from the first subtitle, the more accurate.")
                    .foregroundStyle(isNear ? .orange : .secondary)
                if estimate?.isClose == false {
                    Text("Not a standard rate. Check the first subtitle and the marker.")
                        .foregroundStyle(.orange)
                }
            }
            if model.isVirtual {
                Label("No video: times aren’t checked against a video length.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text(inputError ?? failure?.message ?? " ")
                .foregroundStyle(.red)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    model.apply(adjust)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(inputError != nil || failure != nil || !isChanged || targets.isEmpty)
            }
        }
        .padding(20)
        // 값이나 안내가 바뀌어도 창 폭은 그대로
        .frame(width: Self.width)
        // 두 칸 모두 열린 영상의 fps 에서 시작한다
        // 직접 입력 칸은 고른 값을 따라 보이고, Custom 으로 바꾸면 그 값에서 시작한다
        .onChange(of: subtitleRate, initial: true) { _, rate in
            if rate != Self.customTag { customRate = String(format: "%g", (rate * 1000).rounded() / 1000) }
        }
        .onAppear {
            guard let rate = model.playback.frameRate,
                  let near = TimeAdjust.frameRates.map(\.value).min(by: { abs($0 - rate) < abs($1 - rate) }),
                  abs(near - rate) < 0.01 else { return }
            subtitleRate = near
            videoRate = near
        }
        // 시작 마커가 있으면 첫 자막, 없으면 0초가 기본 기준
        .onAppear { origin = model.adjustRange != nil && model.playback.marker != nil ? .first : .zero }
    }

    /// 영상 길이. 영상이 없는 빈 탭은 마지막 자막의 끝(시작 + duration)
    private var videoEnd: Int? {
        if model.isVirtual {
            // 끝이 없는 줄(SMI 마지막 줄)은 새 줄의 길이를 쓴다
            return model.cues.map { $0.end ?? $0.start + model.display.newDuration * 1000 }.max()
        }
        return model.playback.duration > 0 ? Int((model.playback.duration * 1000).rounded()) : nil
    }

    /// 바뀌기 전, 바뀐 뒤, 차이. 모두 같은 시간 표기
    /// fps 창에서는 줄 앞의 라디오 버튼으로 기준을 고른다
    private func row(_ title: String, _ old: Int, _ adjust: TimeAdjust, origin: TimeAdjust.Origin) -> some View {
        let new = adjust.time(old, in: model.cues)
        return GridRow {
            Group {
                if kind == .frameRate {
                    Button {
                        self.origin = origin
                    } label: {
                        Label(title, systemImage: self.origin == origin ? "largecircle.fill.circle" : "circle")
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityAddTraits(self.origin == origin ? .isSelected : [])
                    .help("Keep this time unchanged")
                } else {
                    Text(title)
                }
            }
            // 라디오 버튼과 이름이 잘리지 않게
            .fixedSize()
            .gridColumnAlignment(.leading)
            Text(SubtitleCue.clock(old))
            // 0초 앞이면 − 를 붙여 그대로 보여준다
            Text((new < 0 ? "−" : "") + SubtitleCue.clock(abs(new)))
            Text((new > old ? "+" : new < old ? "−" : "") + SubtitleCue.clock(abs(new - old)))
                .foregroundStyle(new == old ? .secondary : .primary)
                .frame(width: Self.changeWidth, alignment: .trailing)
        }
    }

    private var rangeText: String {
        guard kind != .marker, let range = model.adjustRange else { return "All" }
        let start = model.playback.marker == nil ? "Start" : SubtitleCue.clock(range.lowerBound)
        let end = model.playback.endMarker == nil ? "End" : SubtitleCue.clock(range.upperBound)
        return "\(start) – \(end)"
    }

    /// 기준(선택 자막 → 마커), 자막 fps 후보 둘, 영상 fps
    @ViewBuilder
    private func markerRows(_ anchor: (first: Int, cue: SubtitleCue, marker: Int),
                            _ estimate: TimeAdjust.RateEstimate) -> some View {
        let (first, cue, marker) = anchor
        let picked = picksStandard ?? estimate.isClose
        GridRow {
            Text("Start marker")
            VStack(alignment: .leading, spacing: 2) {
                Text("\(SubtitleCue.clock(cue.start)) → \(SubtitleCue.clock(marker))")
                    .monospacedDigit()
                Text(cue.text.replacingOccurrences(of: "\n", with: " "))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 280, alignment: .leading)
            }
        }
        GridRow {
            Text("Video fps")
            Text(String(format: "%g", (openedRate * 1000).rounded() / 1000))
        }
        GridRow(alignment: .top) {
            Text("Subtitle fps")
            VStack(alignment: .leading, spacing: 4) {
                let name = TimeAdjust.frameRates.first { $0.value == estimate.standard }?.name ?? ""
                let moved = first + Int((Double(cue.start - first) * estimate.standard / openedRate).rounded())
                let off = Double(moved - marker) / 1000
                rateChoice("\(name)  standard, selected line \(String(format: "%+.3f", off)) s",
                           isOn: picked) { picksStandard = true }
                rateChoice("\(String(format: "%.3f", estimate.measured))  measured, matches the marker",
                           isOn: !picked) { picksStandard = false }
            }
            .monospacedDigit()
        }
    }

    private func rateChoice(_ title: String, isOn: Bool, select: @escaping () -> Void) -> some View {
        Button(action: select) {
            Label(title, systemImage: isOn ? "largecircle.fill.circle" : "circle")
        }
        .buttonStyle(.plain)
        // 눌러도 포커스가 옮겨가지 않아, 첫 줄의 표시가 남는다
        .focusEffectDisabled()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func ratePicker(_ title: String, selection: Binding<Double>,
                            allowsCustom: Bool = false) -> some View {
        Picker(title, selection: selection) {
            ForEach(TimeAdjust.frameRates, id: \.value) { Text($0.name).tag($0.value) }
            if allowsCustom {
                Divider()
                Text("Custom").tag(Self.customTag)
            }
        }
        .fixedSize()
        // macOS 는 눌러도 포커스가 옮겨가지 않아, 첫 드롭다운의 표시가 남는다
        .focusEffectDisabled()
    }
}
