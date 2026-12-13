import Foundation

enum SubtitleText {
    struct Decoded {
        let text: String
        let encoding: String
        let lineEnding: String
    }

    /// Reopen with Encoding 에서 고르는 것
    static let reopenEncodings = ["UTF-8", "CP949", "Shift_JIS", "GB18030", "Big5", "Windows-1252"]
    /// 저장할 때 바꿀 수 있는 것
    static let saveEncodings = ["UTF-8", "CP949"]

    /// 고른 인코딩으로 읽는다. 그 인코딩으로 읽히지 않으면 nil
    static func decode(_ data: Data, as encoding: String) -> Decoded? {
        // BOM 이 있는 UTF 는 자동 판별과 같다
        if encoding.hasPrefix("UTF") {
            guard let decoded = decode(data), decoded.encoding.hasPrefix("UTF") else { return nil }
            return decoded
        }
        guard let text = String(data: data, encoding: stringEncoding(encoding)) else { return nil }
        return Decoded(text: text, encoding: encoding, lineEnding: lineEnding(of: text))
    }

    /// UTF 가 아닌 인코딩 이름
    private static func stringEncoding(_ name: String) -> String.Encoding {
        let encoding: CFStringEncodings
        switch name {
        case "Shift_JIS": return .shiftJIS
        case "Windows-1252": return .windowsCP1252
        case "GB18030": encoding = .GB_18030_2000
        case "Big5": encoding = .big5
        default: encoding = .dosKorean
        }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    /// UTF-8, UTF-16(BOM), CP949 순으로 읽는다
    static func decode(_ data: Data) -> Decoded? {
        guard let (text, encoding) = text(from: data) else { return nil }
        return Decoded(text: text, encoding: encoding, lineEnding: lineEnding(of: text))
    }

    private static func text(from data: Data) -> (String, String)? {
        let isLittle = data.starts(with: [0xFF, 0xFE])
        if isLittle || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16).map { ($0, isLittle ? "UTF-16 LE" : "UTF-16 BE") }
        }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(data: data.dropFirst(3), encoding: .utf8).map { ($0, "UTF-8 BOM") }
        }
        if let text = String(data: data, encoding: .utf8) {
            return (text, "UTF-8")
        }
        return String(data: data, encoding: stringEncoding("CP949")).map { ($0, "CP949") }
    }

    /// 읽을 때의 인코딩 그대로. BOM 도 다시 붙인다
    static func encode(_ text: String, as encoding: String) -> Data? {
        switch encoding {
        case "UTF-8": text.data(using: .utf8)
        case "UTF-8 BOM": text.data(using: .utf8).map { Data([0xEF, 0xBB, 0xBF]) + $0 }
        case "UTF-16 LE": text.data(using: .utf16LittleEndian).map { Data([0xFF, 0xFE]) + $0 }
        case "UTF-16 BE": text.data(using: .utf16BigEndian).map { Data([0xFE, 0xFF]) + $0 }
        default: text.data(using: stringEncoding(encoding))
        }
    }

    /// 저장할 때 바꿀 수 있는 것
    static let saveLineEndings = ["CRLF", "LF"]

    /// 섞여 있어도 모두 CRLF 또는 LF 로
    static func convert(_ text: String, toLineEnding lineEnding: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return lineEnding == "CRLF" ? unified.replacingOccurrences(of: "\n", with: "\r\n") : unified
    }

    /// CRLF·LF·CR. 섞여 있으면 "Mixed", 줄바꿈이 없으면 "No line breaks"
    private static func lineEnding(of text: String) -> String {
        var found: Set<String> = []
        var afterCR = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" {
                found.insert(afterCR ? "CRLF" : "LF")
            } else if afterCR {
                found.insert("CR")
            }
            afterCR = scalar == "\r"
        }
        if afterCR { found.insert("CR") }
        return found.count > 1 ? "Mixed" : found.first ?? "No line breaks"
    }
}
