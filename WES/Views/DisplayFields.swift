import SwiftUI

/// 영상 크기·배속. 패널과 설정 창이 같이 쓴다
struct VideoFields: View {
    @Binding var size: Int
    @Binding var speed: Double
    /// 패널에만 있다
    var ratio: Ratio?

    /// fixed 가 있으면(실제 영상) 그 비율을 보여주기만 한다
    struct Ratio {
        var fixed: String?
        var isPortrait: Binding<Bool>
    }

    var body: some View {
        // 이름 칸을 맞춰 드롭다운의 앞이 나란하게
        Grid(alignment: .leading) {
            GridRow {
                Text("Size")
                Picker("Size", selection: $size) {
                    ForEach(VideoSize.percents, id: \.self) { Text("\($0)%").tag($0) }
                    Text("Fit").tag(VideoSize.fit)
                }
            }
            GridRow {
                Text("Speed")
                Picker("Speed", selection: $speed) {
                    ForEach(Playback.speeds, id: \.self) { Text("\($0.formatted())×").tag($0) }
                }
            }
            if let ratio {
                GridRow {
                    Text("Ratio")
                    if let fixed = ratio.fixed {
                        Picker("Ratio", selection: .constant(0)) { Text(fixed).tag(0) }
                            .disabled(true)
                    } else {
                        Picker("Ratio", selection: ratio.isPortrait) {
                            Text("16:9").tag(false)
                            Text("9:16").tag(true)
                        }
                    }
                }
            }
        }
        .labelsHidden()
        .buttonSizing(.flexible)
    }
}

/// IINA 의 자막 설정 순서: 글꼴(크기·색), 테두리 모양, 테두리, 그림자
struct SubtitleFields: View {
    @Binding var subtitle: SubtitleAppearance
    private static let families = NSFontManager.shared.availableFontFamilies

    var body: some View {
        Picker("Font", selection: $subtitle.family) {
            Text("System").tag("")
            ForEach(Self.families, id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden()
        .buttonSizing(.flexible)
        row("Font") {
            NumberField(title: "Font Size", value: $subtitle.size, range: 10...150)
            well($subtitle.color, or: .white).help("Text Color")
        }
        Picker("Border Style", selection: $subtitle.borderStyle) {
            ForEach(SubtitleStyle.BorderStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
        .buttonSizing(.flexible)
        .help("Border Style")
        row("Border") {
            NumberField(title: "Border Size", value: $subtitle.border, range: 0...20)
            well($subtitle.borderColor, or: .black)
        }
        row("Shadow") {
            NumberField(title: "Shadow Offset", value: $subtitle.shadow, range: 0...20)
            well($subtitle.shadowColor, or: .clear)
        }
        Toggle("Subtitle in Margins", isOn: $subtitle.usesMargins)
            .help("Place subtitles in the area outside the video. Off keeps them inside the picture")
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            content()
        }
    }

    /// `#RRGGBB(AA)` 로 저장하는 색
    private func well(_ hex: Binding<String>, or fallback: Color) -> some View {
        ColorPicker("Color", selection: Binding(
            get: { SubtitleStyle.color(hex.wrappedValue) ?? fallback },
            set: { hex.wrappedValue = SubtitleStyle.hex($0) }))
            .labelsHidden()
    }
}

/// 자동 마커를 켜고, 자막 시작보다 몇 초 앞에 둘지
struct AutoMarkerField: View {
    @Binding var isOn: Bool
    @Binding var lead: Int

    var body: some View {
        HStack {
            Toggle("Auto Marker", isOn: $isOn)
                .fixedSize()
            Spacer()
            NumberField(title: "Seconds before the subtitle", value: Binding(get: { Double(lead) },
                                                                            set: { lead = Int($0.rounded()) }),
                        range: 0...60)
            Text("sec").foregroundStyle(.secondary)
        }
        .help("Puts a marker before the selected subtitle. Your own marker is kept but inactive")
    }
}

/// 파형 표시와 보이는 길이
struct WaveformField: View {
    @Binding var isOn: Bool
    @Binding var seconds: Int

    var body: some View {
        HStack {
            Toggle("Show Waveform", isOn: $isOn)
                .fixedSize()
            Spacer()
            // 파형을 꺼도 자막 막대·마커의 범위라 늘 고를 수 있다
            Picker("Waveform range", selection: $seconds) {
                ForEach(DisplaySettings.waveformRanges, id: \.self) { Text("\($0) sec").tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .help("Time span shown in the waveform")
        }
    }
}

/// 새로 넣는 자막의 길이
struct DurationField: View {
    @Binding var seconds: Int

    var body: some View {
        HStack {
            Text("Duration")
            Spacer()
            NumberField(title: "Length of a new subtitle", value: Binding(get: { Double(seconds) },
                                                                         set: { seconds = Int($0.rounded()) }),
                        range: 1...600)
            Text("sec").foregroundStyle(.secondary)
        }
        .help("Length of a new subtitle")
    }
}

/// 겹치는 자막 막대의 최대 줄 수
struct BarRowsField: View {
    @Binding var rows: Int

    var body: some View {
        let range = SubtitleLanes.maximumRowsRange
        HStack {
            Text("Subtitle Bar Rows")
            Spacer()
            NumberField(title: "Maximum rows of overlapping subtitle bars",
                        value: Binding(get: { Double(rows) }, set: { rows = Int($0.rounded()) }),
                        range: Double(range.lowerBound)...Double(range.upperBound))
        }
        .help("Maximum rows of overlapping subtitle bars")
    }
}

/// 범위를 벗어난 값은 끝값으로. Return 을 누르면 커서를 빼서 Space 가 다시 재생에 쓰이게 한다
private struct NumberField: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        TextField(title, value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                  format: .number)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .frame(width: 44)
            .help(title)
            .onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }
    }
}

/// 설정 창 (⌘,): 앱을 켤 때 쓰는 기본값. 바꾸면 지금 화면에도 적용한다
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 10) {
            Text("Video").font(.headline)
            VideoFields(size: $model.defaultSettings.videoSize, speed: $model.defaultSettings.speed)
            Divider()
            Text("Subtitle").font(.headline)
            SubtitleFields(subtitle: $model.defaultSettings.subtitle)
            Divider()
            WaveformField(isOn: $model.defaultSettings.showsWaveform, seconds: $model.defaultSettings.waveformSeconds)
            BarRowsField(rows: $model.defaultSettings.barRows)
            AutoMarkerField(isOn: $model.defaultSettings.usesAutoMarker, lead: $model.defaultSettings.markerLead)
            DurationField(seconds: $model.defaultSettings.newDuration)
        }
        .padding(20)
        .frame(width: 280)
    }
}
