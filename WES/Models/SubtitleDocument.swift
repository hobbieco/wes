import Foundation

/// 열어 본 자막 하나의 원문과 편집 상태. 저장하기 전에는 다른 자막을 봤다 와도 남는다
struct SubtitleDocument {
    private(set) var source: String
    private(set) var saved: String
    /// 저장할 때 쓸 인코딩. 읽은 것과 다르면 저장 전 상태
    var encoding: String
    /// 파일의 인코딩
    private(set) var savedEncoding: String
    /// 저장할 때 쓸 줄바꿈. 파일과 다르면 저장 전 상태
    var lineEnding: String
    private(set) var savedLineEnding: String
    private var undoStack: [String] = []
    private var redoStack: [String] = []
    /// SMI 에서 고른 언어
    var language: String?
    /// 새로 만들어 아직 파일이 없는 자막
    private(set) var isNew = false

    init(_ decoded: SubtitleText.Decoded) {
        source = decoded.text
        saved = decoded.text
        encoding = decoded.encoding
        savedEncoding = decoded.encoding
        lineEnding = decoded.lineEnding
        savedLineEnding = decoded.lineEnding
    }

    /// 빈 SRT. 저장해야 파일이 생긴다
    static func empty() -> SubtitleDocument {
        var document = SubtitleDocument(.init(text: "", encoding: "UTF-8", lineEnding: "LF"))
        document.isNew = true
        return document
    }

    var isEdited: Bool {
        let trim = { (text: String) in String(text.reversed().drop(while: \.isWhitespace).reversed()) }
        if !isNew && (encoding != savedEncoding || lineEnding != savedLineEnding) { return true }
        return source != saved && trim(source) != trim(saved)
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    mutating func edit(_ text: String) {
        guard text != source else { return }
        undoStack.append(source)
        redoStack = []
        source = text
    }

    mutating func undo() {
        guard let text = undoStack.popLast() else { return }
        redoStack.append(source)
        source = text
    }

    mutating func redo() {
        guard let text = redoStack.popLast() else { return }
        undoStack.append(source)
        source = text
    }

    /// 고른 인코딩(바꾸지 않았으면 읽을 때의 것)으로 저장한다
    mutating func save(to url: URL) throws {
        // 줄바꿈은 저장할 때 바꾼다. 되돌리기 기록도 같이 바꿔 이후 편집이 섞이지 않게 한다
        if lineEnding != savedLineEnding, SubtitleText.saveLineEndings.contains(lineEnding) {
            let convert = { [lineEnding] in SubtitleText.convert($0, toLineEnding: lineEnding) }
            source = convert(source)
            undoStack = undoStack.map(convert)
            redoStack = redoStack.map(convert)
        }
        guard let data = SubtitleText.encode(source, as: encoding) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        try data.write(to: url, options: .atomic)
        saved = source
        savedEncoding = encoding
        savedLineEnding = lineEnding
        isNew = false
    }
}
