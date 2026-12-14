import Foundation

/// 영상 위 자막 모양. 기본값은 IINA
struct SubtitleAppearance: Equatable {
    var family = ""
    var size = 55.0
    var color = "#FFFFFF"
    var borderStyle = SubtitleStyle.BorderStyle.outline
    var border = 3.0
    var borderColor = "#000000"
    var shadow = 0.0
    var shadowColor = "#00000000"
    /// 영상 밖의 여백까지 쓴다. 끄면 보이는 영상 안에 둔다
    var usesMargins = true
}

/// 영상·자막 설정. 설정 창의 값이 기본값이고, 오른쪽 패널은 그 사본을 잠깐 바꾼다
struct DisplaySettings: Equatable {
    var videoSize = VideoSize.fit
    var speed = 1.0
    var showsWaveform = true
    /// 파형에 보이는 길이(초)
    var waveformSeconds = 10
    static let waveformRanges = [10, 20, 30, 45, 60, 90, 120]
    /// 겹치는 자막 막대를 쌓아 보여주는 최대 줄 수
    var barRows = 5
    /// 선택한 자막의 시작보다 markerLead 초 앞에 마커를 둔다
    var usesAutoMarker = false
    var markerLead = 1
    /// 새로 넣는 자막의 길이(초)
    var newDuration = 2
    var subtitle = SubtitleAppearance()

    init() {}

    init(_ defaults: UserDefaults) {
        videoSize = defaults.object(forKey: "videoSize") as? Int ?? videoSize
        speed = defaults.object(forKey: "videoSpeed") as? Double ?? speed
        showsWaveform = defaults.object(forKey: "showsWaveform") as? Bool ?? showsWaveform
        waveformSeconds = defaults.object(forKey: "waveformSeconds") as? Int ?? waveformSeconds
        barRows = defaults.object(forKey: "subtitleBarRows") as? Int ?? barRows
        usesAutoMarker = defaults.object(forKey: "autoMarker") as? Bool ?? usesAutoMarker
        markerLead = defaults.object(forKey: "markerLead") as? Int ?? markerLead
        newDuration = defaults.object(forKey: "newDuration") as? Int ?? newDuration
        let text = { (key: String, fallback: String) in defaults.string(forKey: key) ?? fallback }
        let number = { (key: String, fallback: Double) in defaults.object(forKey: key) as? Double ?? fallback }
        subtitle.family = text("subtitleFont", subtitle.family)
        subtitle.size = number("subtitleSize", subtitle.size)
        subtitle.color = text("subtitleColor", subtitle.color)
        subtitle.borderStyle = SubtitleStyle.BorderStyle(rawValue: text("subtitleBorderStyle", "")) ?? .outline
        subtitle.border = number("subtitleBorder", subtitle.border)
        subtitle.borderColor = text("subtitleBorderColor", subtitle.borderColor)
        subtitle.shadow = number("subtitleShadow", subtitle.shadow)
        subtitle.shadowColor = text("subtitleShadowColor", subtitle.shadowColor)
        subtitle.usesMargins = defaults.object(forKey: "subtitleInMargins") as? Bool ?? subtitle.usesMargins
    }

    func save(to defaults: UserDefaults) {
        let values: [String: Any] = [
            "videoSize": videoSize, "videoSpeed": speed, "showsWaveform": showsWaveform, "waveformSeconds": waveformSeconds, "subtitleBarRows": barRows, "autoMarker": usesAutoMarker, "markerLead": markerLead, "newDuration": newDuration,
            "subtitleFont": subtitle.family, "subtitleSize": subtitle.size, "subtitleColor": subtitle.color,
            "subtitleBorderStyle": subtitle.borderStyle.rawValue, "subtitleBorder": subtitle.border,
            "subtitleBorderColor": subtitle.borderColor, "subtitleShadow": subtitle.shadow,
            "subtitleShadowColor": subtitle.shadowColor, "subtitleInMargins": subtitle.usesMargins,
        ]
        for (key, value) in values { defaults.set(value, forKey: key) }
    }
}
