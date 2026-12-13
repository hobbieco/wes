import Foundation
import Testing
@testable import WES

@MainActor
struct MediaFolderTests {
    private func url(_ name: String) -> URL { URL(filePath: "/tmp/\(name)") }

    @Test func matchesSubtitlesByVideoName() {
        let folder = MediaFolder(files: ["a.mp4", "a.srt", "a.ko.smi", "ab.srt", "b.mkv", "note.txt"].map(url))
        #expect(folder.videos.map(\.lastPathComponent) == ["a.mp4", "b.mkv"])
        #expect(folder.subtitles(for: url("a.mp4")).map(\.lastPathComponent) == ["a.ko.smi", "a.srt"])
        #expect(folder.subtitles(for: url("b.mkv")).isEmpty)
    }

    @Test func decodesUTF8AndCP949() {
        let utf8 = SubtitleText.decode(Data("\u{FEFF}안녕\r\n".utf8))
        #expect(utf8?.text == "안녕\r\n")
        #expect(utf8?.encoding == "UTF-8 BOM")
        #expect(utf8?.lineEnding == "CRLF")
        let korean = SubtitleText.decode(Data([0xBE, 0xC8, 0xB3, 0xE7]))
        #expect(korean?.text == "안녕")
        #expect(korean?.encoding == "CP949")
        #expect(SubtitleText.decode(Data("a\nb\r\n".utf8))?.lineEnding == "Mixed")
    }

    @Test func reopensAndConvertsEncoding() throws {
        let japanese = try #require("こんにちは".data(using: .shiftJIS))
        let decoded = try #require(SubtitleText.decode(japanese, as: "Shift_JIS"))
        #expect(decoded.text == "こんにちは")
        #expect(SubtitleText.encode(decoded.text, as: "Shift_JIS") == japanese)
        var document = SubtitleDocument(decoded)
        #expect(!document.isEdited)
        document.encoding = "UTF-8"
        #expect(document.isEdited)
        document.encoding = "Shift_JIS"
        #expect(!document.isEdited)
        #expect(SubtitleText.convert("a\r\nb\nc", toLineEnding: "CRLF") == "a\r\nb\r\nc")
        #expect(SubtitleText.convert("a\r\nb\rc", toLineEnding: "LF") == "a\nb\nc")
    }
}
