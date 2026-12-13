import SwiftUI

/// 영상 아래 컨트롤바: 재생, 위치, 음량. 영상을 가리지 않는다
struct PlaybackBar: View {
    @Bindable var playback: Playback
    @State private var sliderWidth: CGFloat = 0
    /// 손잡이 반폭. 이만큼 안쪽이 막대의 양 끝
    private static let inset: CGFloat = 8

    var body: some View {
        Bar {
            Button(playback.isPlaying ? "Pause" : "Play",
                   systemImage: playback.isPlaying ? "pause.fill" : "play.fill") { playback.togglePlay() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(width: 16)
                .help("Play/Pause (Space)")
            Text(Self.format(playback.currentTime))
                .monospacedDigit()
            Slider(value: position, in: 0...max(playback.duration, 0.1)) { editing in
                if editing { playback.beginScrub() } else { playback.endScrub() }
            }
            .controlSize(.small)
            .disabled(playback.duration <= 0)
            .overlay { markerFlag }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sliderWidth = $0 }
            Text(Self.format(playback.duration))
                .monospacedDigit()
            Button(playback.isMuted ? "Unmute" : "Mute", systemImage: volumeSymbol) { playback.isMuted.toggle() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(width: 18, alignment: .leading)
                .disabled(playback.isVirtual)
            Slider(value: $playback.volume, in: 0...1) { _ in playback.isMuted = false }
                .controlSize(.small)
                .frame(width: 80)
                .disabled(playback.isVirtual)
                .help("Volume")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    /// 끄는 위치가 마커에서 8pt 안이면 마커에 붙는다
    private var position: Binding<Double> {
        Binding(get: { playback.currentTime }, set: {
            let tolerance = 8 / max(sliderWidth - Self.inset * 2, 1) * playback.duration
            playback.scrub(to: playback.snapped($0, within: tolerance))
        })
    }

    /// 파형의 마커를 위치 막대에도 표시한다. 지금 쓰이는 마커는 누르면 그 위치로 간다
    private var markerFlag: some View {
        GeometryReader { geometry in
            if playback.duration > 0 {
                let place = { (time: Double) in
                    Self.inset + (geometry.size.width - Self.inset * 2) * min(time / playback.duration, 1)
                }
                let manual = [(playback.marker, "arrowtriangle.right.fill"),
                              (playback.endMarker, "arrowtriangle.left.fill")]
                ForEach(manual, id: \.1) { time, symbol in
                    if let time {
                        flag(symbol, color: playback.usesAutoMarker ? .green.opacity(0.3) : .green,
                             time: time, isActive: !playback.usesAutoMarker)
                            .position(x: place(time), y: -2)
                    }
                }
                if playback.usesAutoMarker, let time = playback.autoMarker {
                    flag("arrowtriangle.down.fill", color: .purple, time: time, isActive: true)
                        .position(x: place(time), y: -2)
                }
            }
        }
    }

    /// 쓰는 마커는 누르면 그 위치로 간다
    private func flag(_ symbol: String, color: Color, time: Double, isActive: Bool) -> some View {
        Button("Go to Marker", systemImage: symbol) { playback.seek(to: time) }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(color)
            .help("Go to Marker")
            .allowsHitTesting(isActive)
    }

    private var volumeSymbol: String {
        let volume = playback.volume
        if playback.isMuted || volume == 0 { return "speaker.slash.fill" }
        return volume < 0.34 ? "speaker.wave.1.fill" : volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? seconds : 0)
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
