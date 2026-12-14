import SwiftUI

/// 영상 위 자막 그리기에 쓰는 것
enum SubtitleStyle {
    /// IINA(mpv)의 Border Style
    enum BorderStyle: String, CaseIterable {
        /// 글자 외곽선과 그림자
        case outline = "Outline and Shadow"
        /// 줄마다 외곽선 색 상자
        case opaqueBox = "Opaque Box"
        /// 전체 뒤에 그림자 색 상자 하나. 여백은 Offset
        case backgroundBox = "Background Box"
    }

    /// 높이 720 기준의 여백 (IINA)
    static let marginX: CGFloat = 25
    static let marginY: CGFloat = 22

    /// 이름, `#RRGGBB`, 불투명도를 붙인 `#RRGGBBAA`
    static func color(_ value: String) -> Color? {
        let named = ["white": "FFFFFF", "yellow": "FFFF00", "red": "FF0000", "green": "008000", "lime": "00FF00",
                     "blue": "0000FF", "cyan": "00FFFF", "aqua": "00FFFF", "magenta": "FF00FF", "black": "000000"]
        var hex = named[value.lowercased()] ?? value.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if hex.count == 6 { hex += "FF" }
        guard hex.count == 8, let number = UInt32(hex, radix: 16) else { return nil }
        let part = { (shift: UInt32) in Double(number >> shift & 0xFF) / 255 }
        return Color(.sRGB, red: part(24), green: part(16), blue: part(8), opacity: part(0))
    }

    static func hex(_ color: Color) -> String {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        let byte = { (value: CGFloat) in Int((min(max(value, 0), 1) * 255).rounded()) }
        let opaque = String(format: "#%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent),
                            byte(rgb.blueComponent))
        return byte(rgb.alphaComponent) == 255 ? opaque : opaque + String(format: "%02X", byte(rgb.alphaComponent))
    }

    /// 한글처럼 기울임꼴이 없는 글꼴에서도 보이게 글자를 직접 기울인다
    private static func slanted(_ font: NSFont) -> Font {
        var matrix = CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0)
        return Font(CTFontCreateCopyWithAttributes(font as CTFont, font.pointSize, &matrix, nil))
    }

    /// 굵은 글꼴이 없어 `<b>` 를 겹쳐 그려야 하는지 (IINA 처럼)
    static func needsFakeBold(_ markup: String, font: NSFont) -> Bool {
        markup.contains(/<b\b/.ignoresCase()) && !NSFontManager.shared
            .convert(font, toHaveTrait: .boldFontMask).fontDescriptor.symbolicTraits.contains(.bold)
    }

    /// 파일의 <i> <b> <u> <font color> 를 적용한다. 테두리는 tagColors 를 꺼서 한 색으로
    static func styled(_ markup: String, font: NSFont, color: Color, tagColors: Bool = true,
                       onlyBold: Bool = false) -> AttributedString {
        var result = AttributedString()
        var italic = 0, bold = 0, underline = 0
        var colors: [Color?] = []
        var rest = Substring(markup)
        let append = { (text: Substring) in
            guard !text.isEmpty else { return }
            var run = AttributedString(SubtitleCue.unescape(String(text)))
            let face = italic > 0 ? slanted(font) : Font(font as CTFont)
            run.font = bold > 0 ? face.bold() : face
            run.foregroundColor = (tagColors ? colors.last.flatMap { $0 } : nil) ?? color
            if underline > 0 { run.underlineStyle = .single }
            if onlyBold && bold == 0 {
                run.foregroundColor = .clear
                run.underlineStyle = nil
            }
            result += run
        }
        while let tag = rest.firstMatch(of: /<(\/?)([A-Za-z]+)([^>]*)>/) {
            append(rest[..<tag.range.lowerBound])
            let step = tag.output.1.isEmpty ? 1 : -1
            switch tag.output.2.lowercased() {
            case "i": italic += step
            case "b": bold += step
            case "u": underline += step
            case "font" where step < 0: _ = colors.popLast()
            case "font":
                let value = tag.output.3.firstMatch(of: /color\s*=\s*["']?([#\w]+)/.ignoresCase())
                colors.append(value.flatMap { Self.color(String($0.output.1)) })
            default: break
            }
            rest = rest[tag.range.upperBound...]
        }
        append(rest)
        return result
    }
}

/// 고른 자막을 영상 칸에 겹쳐 그린다. 크기는 칸에 맞춘 영상의 높이에 비례하고,
/// 자리는 설정에 따라 영상 밖 여백까지 쓰거나 보이는 영상 안
struct SubtitleOverlay: View {
    /// 보는 자막 대신 비교 자막을 그린다
    var compared = false
    /// 고른 영상 크기. nil 이면 칸에 맞춘다
    var scaled: CGSize?
    @Environment(AppModel.self) private var model
    private var style: SubtitleAppearance { model.display.subtitle }

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(paused: !model.playback.isPlaying)) { _ in
                let time = Int((model.playback.position * 1000).rounded())
                let cues = compared ? model.comparedCues : model.visibleCues
                let markup = cues.filter { $0.contains(time) && !$0.display.isEmpty }.map(\.display)
                    .joined(separator: "\n")
                let cell = geometry.size
                let picture = scaled
                    ?? model.playback.videoSize.map { VideoSize.fitted($0, in: cell) } ?? cell
                let area = style.usesMargins ? cell
                    : CGSize(width: min(picture.width, cell.width), height: min(picture.height, cell.height))
                let scale = scale(in: scaled ?? cell)
                if !markup.isEmpty {
                    subtitle(markup, scale: scale)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, SubtitleStyle.marginX * scale)
                        .padding(.bottom, SubtitleStyle.marginY * scale)
                        .frame(width: area.width, height: area.height, alignment: .bottom)
                        // 영상은 칸 가운데에 있다
                        .frame(width: cell.width, height: cell.height)
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// 높이 720 을 1 로 본 크기. 칸이 좁으면 폭을 따라 줄어든다.
    /// 영상 비율은 가로(16:9)·세로(9:16)만 가려, 화면 비율이 다른 영상도 같은 크기로 보인다
    private func scale(in size: CGSize) -> CGFloat {
        let isPortrait = model.playback.videoSize.map { $0.height > $0.width } ?? false
        let ratio: CGFloat = isPortrait ? 9.0 / 16 : 16.0 / 9
        return min(size.height, size.width / ratio) / 720
    }

    private func font(scale: CGFloat) -> NSFont {
        // IINA(libass)의 글자 크기는 줄 높이라서, 글꼴 크기로 바꾼다
        let family = style.family
        let sample = (family.isEmpty ? nil : NSFont(name: family, size: 100)) ?? .systemFont(ofSize: 100)
        let points = style.size * scale * 100 / max(sample.ascender - sample.descender, 1)
        return (family.isEmpty ? nil : NSFont(name: family, size: points)) ?? .systemFont(ofSize: points)
    }

    @ViewBuilder
    private func subtitle(_ markup: String, scale: CGFloat) -> some View {
        let font = font(scale: scale)
        let base = SubtitleStyle.color(style.color) ?? .white
        let edgeColor = SubtitleStyle.color(style.borderColor) ?? .black
        let shade = SubtitleStyle.color(style.shadowColor) ?? .clear
        let width = style.border * scale
        let offset = style.shadow * scale
        switch style.borderStyle {
        case .outline:
            outlined(markup, font: font, color: base, edge: edgeColor, width: width)
                .compositingGroup()
                .shadow(color: offset > 0 ? shade : .clear, radius: 0, x: offset, y: offset)
        case .opaqueBox:
            let text = lines(of: SubtitleStyle.styled(markup, font: font, color: base))
            let thick = SubtitleStyle.needsFakeBold(markup, font: font)
                ? lines(of: SubtitleStyle.styled(markup, font: font, color: base, onlyBold: true)) : []
            VStack(spacing: 0) {
                ForEach(Array(text.enumerated()), id: \.offset) { index, line in
                    Text(line)
                        .overlay {
                            if thick.indices.contains(index) { Text(thick[index]).offset(x: boldOffset(font)) }
                        }
                        .padding(width)
                        .background(edgeColor)
                        .background(shade.offset(x: offset, y: offset))
                }
            }
        case .backgroundBox:
            outlined(markup, font: font, color: base, edge: edgeColor, width: width)
                .padding(offset)
                .background(shade)
        }
    }

    private func boldOffset(_ font: NSFont) -> CGFloat { font.pointSize / 30 }

    /// 태그를 적용한 글자. 굵은 글꼴이 없으면 굵은 부분만 살짝 옮겨 한 번 더 그린다
    private func glyphs(_ markup: String, font: NSFont, color: Color, tagColors: Bool = true) -> some View {
        ZStack {
            Text(SubtitleStyle.styled(markup, font: font, color: color, tagColors: tagColors))
            if SubtitleStyle.needsFakeBold(markup, font: font) {
                Text(SubtitleStyle.styled(markup, font: font, color: color, tagColors: tagColors, onlyBold: true))
                    .offset(x: boldOffset(font))
            }
        }
    }

    private func outlined(_ markup: String, font: NSFont, color: Color,
                          edge: Color, width: CGFloat) -> some View {
        // 두꺼우면 사이가 비지 않게 더 여러 번 겹친다
        let steps = width > 0 ? max(12, Int(width * 4)) : 0
        return ZStack {
            ForEach(0..<steps, id: \.self) { step in
                let angle = Double(step) / Double(steps) * 2 * .pi
                glyphs(markup, font: font, color: edge, tagColors: false)
                    .offset(x: cos(angle) * width, y: sin(angle) * width)
            }
            glyphs(markup, font: font, color: color)
        }
    }

    private func lines(of text: AttributedString) -> [AttributedString] {
        text.characters.split(separator: "\n").map { AttributedString(text[$0.startIndex..<$0.endIndex]) }
    }
}
