import Foundation

/// 파일 목록의 한 줄
struct FileItem: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    /// 파일 용량(바이트). 폴더·패키지는 없다
    var size: Int64?

    var id: URL { url }
    var name: String { url.lastPathComponent }
}

/// 한 폴더의 목록(폴더 먼저, 이름순)과 그중 영상·자막
struct MediaFolder {
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    static let convertibleExtensions: Set<String> = ["mkv"]
    static let subtitleExtensions: Set<String> = ["srt", "smi", "ass", "ssa"]

    var items: [FileItem] = []
    var videos: [URL] = []
    var subtitles: [URL] = []

    init() {}

    init(files: [URL], folders: [URL] = [], sizes: [URL: Int64] = [:]) {
        let byName: (URL, URL) -> Bool = {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        let sorted = files.sorted(by: byName)
        items = folders.sorted(by: byName).map { FileItem(url: $0, isDirectory: true) }
            + sorted.map { FileItem(url: $0, isDirectory: false, size: sizes[$0]) }
        videos = sorted.filter { Self.isVideo($0) }
        subtitles = sorted.filter { Self.isSubtitle($0) }
    }

    init(contentsOf url: URL) throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .fileSizeKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        var files: [URL] = []
        var folders: [URL] = []
        var sizes: [URL: Int64] = [:]
        for item in urls.map(\.standardizedFileURL) {
            let values = try item.resourceValues(forKeys: keys)
            // .app 같은 패키지는 Finder처럼 파일로 취급
            if values.isDirectory == true, values.isPackage != true {
                folders.append(item)
            } else {
                files.append(item)
                if values.isDirectory != true { sizes[item] = values.fileSize.map(Int64.init) }
            }
        }
        self.init(files: files, folders: folders, sizes: sizes)
    }

    static func isVideo(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return videoExtensions.contains(ext) || convertibleExtensions.contains(ext)
    }

    static func isSubtitle(_ url: URL) -> Bool {
        subtitleExtensions.contains(url.pathExtension.lowercased())
    }

    static func needsConversion(_ url: URL) -> Bool {
        convertibleExtensions.contains(url.pathExtension.lowercased())
    }

    /// `영상.srt`, `영상.ko.srt` 처럼 영상 이름으로 시작하는 자막
    func subtitles(for video: URL) -> [URL] {
        let name = video.deletingPathExtension().lastPathComponent
        return subtitles.filter {
            let base = $0.deletingPathExtension().lastPathComponent
            return base == name || base.hasPrefix(name + ".")
        }
    }
}
