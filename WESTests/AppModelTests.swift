import Foundation
import Testing
@testable import WES

@MainActor
struct AppModelTests {
    @Test func doesNotReadSubtitlesForMKV() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.mkv", "a.srt"] {
            try "00:00:01,000 --> 00:00:02,000\n가\n".write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.open(folder)
        let movie = try #require(model.folder.videos.first)
        let subtitle = try #require(model.folder.subtitles.first)
        model.select(movie)
        model.openSelection()
        #expect(model.video == movie && model.subtitleTabs.isEmpty)
        // 자막을 열면 mkv 가 아니라 빈 탭에. 다시 열어도 빈 탭은 하나
        model.select(subtitle)
        model.openSelection()
        #expect(model.isVirtual && model.subtitleTabs == [subtitle])
        model.show(video: movie)
        model.openSelection()
        #expect(model.openVideos.count == 2)
        // 다른 영상을 보는 중이어도 짝이 mkv 뿐이면 빈 탭에 연다
        model.close(video: try #require(model.video))
        try Data().write(to: folder.appending(path: "b.mp4"))
        model.open(folder)
        model.select(model.folder.videos.first { $0.lastPathComponent == "b.mp4" })
        model.openSelection()
        model.select(subtitle)
        model.openSelection()
        #expect(model.isVirtual && model.subtitleTabs == [subtitle])
    }

    @Test func marksFilesThatOpenTogether() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.mp4", "a.srt", "a.ko.srt", "b.mkv", "b.srt", "c.srt"] {
            try "00:00:01,000 --> 00:00:02,000\n가\n".write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.open(folder)
        func select(_ name: String) throws {
            model.select(try #require(model.folder.items.first { $0.name == name }).url)
        }
        func marked() -> [String] { model.companions.map(\.lastPathComponent).sorted() }

        try select("a.mp4")
        #expect(marked() == ["a.ko.srt", "a.srt"])
        try select("a.srt")
        #expect(marked() == ["a.ko.srt", "a.mp4"])
        for name in ["b.mkv", "b.srt", "c.srt"] {
            try select(name)
            #expect(marked().isEmpty)
        }
        // mkv 짝은 이름만. 같은 이름의 mp4 가 있으면 mp4 가 짝
        func pairs() -> [String] { model.namePairs.map(\.lastPathComponent).sorted() }
        try select("b.mkv")
        #expect(pairs() == ["b.srt"])
        try select("b.srt")
        #expect(pairs() == ["b.mkv"])
        try Data().write(to: folder.appending(path: "a.mkv"))
        model.open(folder)
        try select("a.mkv")
        #expect(pairs().isEmpty && marked().isEmpty)
        try select("a.srt")
        #expect(pairs().isEmpty && marked() == ["a.ko.srt", "a.mp4"])
        // 열린 영상은 폴더의 짝이 아니라 탭의 자막
        try select("a.mp4")
        model.openSelection()
        model.drop([try #require(model.folder.subtitles.first { $0.lastPathComponent == "c.srt" })])
        #expect(marked() == ["a.ko.srt", "a.srt", "c.srt"])
    }

    @Test func renamesPairedFilesTogether() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.mp4", "a.srt", "a.ko.srt"] {
            try "00:00:01,000 --> 00:00:02,000\n가\n".write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.open(folder)
        func rename(_ name: String, to newName: String) throws {
            model.rename(try #require(model.folder.items.first { $0.name == name }).url, to: newName)
        }
        func names() -> [String] { model.folder.items.map(\.name).sorted() }

        try rename("a.mp4", to: "b.mp4")
        #expect(names() == ["b.ko.srt", "b.mp4", "b.srt"])
        try rename("b.ko.srt", to: "c.ko.srt")
        #expect(names() == ["c.ko.srt", "c.mp4", "c.srt"])
        // 코드만 바꾸거나 지우거나 붙이면 그 파일만
        try rename("c.ko.srt", to: "c.kr.srt")
        #expect(names() == ["c.kr.srt", "c.mp4", "c.srt"])
        try rename("c.kr.srt", to: "d.srt")
        #expect(names() == ["c.mp4", "c.srt", "d.srt"])
        try rename("c.srt", to: "e.en.srt")
        #expect(names() == ["c.mp4", "d.srt", "e.en.srt"])
        // mkv 도 짝 자막과 함께 바뀐다
        try Data().write(to: folder.appending(path: "m.mkv"))
        try Data().write(to: folder.appending(path: "m.ko.srt"))
        model.reload()
        try rename("m.ko.srt", to: "n.ko.srt")
        #expect(names().contains("n.mkv") && names().contains("n.ko.srt"))
        try FileManager.default.removeItem(at: folder.appending(path: "n.mkv"))
        try FileManager.default.removeItem(at: folder.appending(path: "n.ko.srt"))
        model.reload()
        // 열린 파일은 바꾸지 않는다
        model.select(model.folder.videos.first)
        model.openSelection()
        try rename("c.mp4", to: "c.mp4")
        #expect(!model.status.contains("open in a tab"))
        try rename("c.mp4", to: "f.mp4")
        #expect(model.status.contains("open in a tab") && model.renameError == nil)
        #expect(names() == ["c.mp4", "d.srt", "e.en.srt"])
    }

    @Test func startsAtLastFolderOrHome() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let home = root.appending(path: "home"), last = root.appending(path: "last")
        for url in [home, last] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let suite = "wes.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let savedRecent = UserDefaults.standard.stringArray(forKey: "places.recentFolders")
        defer {
            UserDefaults.standard.set(savedRecent, forKey: "places.recentFolders")
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        #expect(AppModel(defaults: defaults, home: home).folderURL.lastPathComponent == "home")
        AppModel(defaults: defaults, home: home).open(last)
        #expect(AppModel(defaults: defaults, home: home).folderURL.lastPathComponent == "last")
        try FileManager.default.removeItem(at: last)
        #expect(AppModel(defaults: defaults, home: home).folderURL.lastPathComponent == "home")
    }

    @Test func changesVolumeInSteps() throws {
        let suite = "wes.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let playback = Playback(defaults: defaults)
        playback.isMuted = true
        playback.changeVolume(up: true)
        #expect(playback.volume == 1 && !playback.isMuted)
        playback.changeVolume(up: false)
        #expect(Playback(defaults: defaults).volume == 0.9)
        playback.togglePlay()
        #expect(!playback.isPlaying)
    }

    @Test func reloadsKeepingRemainingSelection() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appending(path: "a.mp4"))
        let suite = "wes.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        let model = AppModel(defaults: defaults, home: root)
        model.select(model.folder.items.first?.url)
        try Data("x".utf8).write(to: root.appending(path: "b.mp4"))
        model.reload()
        #expect(model.folder.items.map(\.name) == ["a.mp4", "b.mp4"])
        #expect(model.selection?.lastPathComponent == "a.mp4")
        try FileManager.default.removeItem(at: root.appending(path: "a.mp4"))
        model.reload()
        #expect(model.selection == nil)
    }

    @Test func movesBetweenFoldersLikeWER() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let sub = root.appending(path: "sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: sub.appending(path: "a.mp4"))
        let suite = "wes.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let savedRecent = UserDefaults.standard.stringArray(forKey: "places.recentFolders")
        defer {
            UserDefaults.standard.set(savedRecent, forKey: "places.recentFolders")
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        let model = AppModel(defaults: defaults, home: root)
        model.select(model.folder.items.first?.url)
        #expect(model.enterSelectedFolder())
        #expect(model.video == nil)
        model.openSelection()
        #expect(model.video?.lastPathComponent == "a.mp4")
        #expect(model.folder.items.first?.size == 1)
        #expect(!model.enterSelectedFolder())
        model.openParent()
        #expect(model.selection == model.folder.items.first?.url)
        // 다른 폴더로 가도 열어 둔 영상은 남는다
        #expect(model.video?.lastPathComponent == "a.mp4")
        model.isListFocused = true
        #expect(model.statusLine == "sub")

        // 자막 열기: 짝 영상이 있으면 함께, 없으면 영상은 비운다
        try Data("1".utf8).write(to: sub.appending(path: "a.srt"))
        try Data("1".utf8).write(to: sub.appending(path: "b.smi"))
        model.openSelection()
        func openItem(_ name: String) {
            model.select(model.folder.items.first { $0.name == name }?.url)
            model.openSelection()
        }
        openItem("a.srt")
        #expect(model.video?.lastPathComponent == "a.mp4")
        #expect(model.subtitle?.lastPathComponent == "a.srt")
        // 탭이 없을 때 짝 없는 자막은 빈 탭으로 연다
        model.close(video: try #require(model.video))
        openItem("b.smi")
        #expect(model.isVirtual && model.playback.hasItem)
        #expect(model.subtitleTabs.map(\.lastPathComponent) == ["b.smi"])
        #expect(model.subtitleInfo.map { [$0.type, $0.encoding, $0.lineEnding] } == ["SMI", "UTF-8", "No line breaks"])

        // 닫기: 마지막 자막을 닫으면 빈 탭만 남는다
        model.close(subtitle: try #require(model.subtitle))
        #expect(model.subtitle == nil && model.subtitleTabs.isEmpty)
        model.close(video: try #require(model.video))
        openItem("a.mp4")

        // 다른 폴더(Subs)의 자막은 보는 영상의 탭에 붙는다
        let subs = sub.appending(path: "Subs")
        try FileManager.default.createDirectory(at: subs, withIntermediateDirectories: true)
        try Data("1".utf8).write(to: subs.appending(path: "2_English.srt"))
        model.openParent()
        openItem("sub")
        openItem("Subs")
        openItem("2_English.srt")
        #expect(model.video?.lastPathComponent == "a.mp4")
        #expect(model.subtitleTabs.map(\.lastPathComponent) == ["a.srt", "2_English.srt"])
        #expect(model.subtitle?.lastPathComponent == "2_English.srt")

        model.close(video: try #require(model.video))
        #expect(model.openVideos.isEmpty && model.video == nil && model.subtitle == nil)
    }
}

@MainActor
struct NewSubtitleTests {
    @Test func createsSubtitleByAddingCue() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(path: "movie.mp4"))
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.open(folder)
        let movie = try #require(model.folder.videos.first)
        model.select(movie)
        model.openSelection()

        model.addCue()
        let video = movie.deletingPathExtension().appendingPathExtension("srt")
        #expect(model.subtitle == video && model.editingCue != nil)
        model.finishEditing("가")
        #expect(!FileManager.default.fileExists(atPath: video.path(percentEncoded: false)))
        model.save()
        #expect(try String(contentsOf: video, encoding: .utf8) == "1\n00:00:00,000 --> 00:00:02,000\n가\n")
        #expect(model.folder.subtitles.count == 1)

        model.newTab()
        model.addCue()
        let untitled = try #require(model.subtitle)
        #expect(untitled.lastPathComponent == "Untitled.srt" && !untitled.isFileURL)
        model.finishEditing("나")
        model.save { _ in nil }
        #expect(model.subtitle == untitled && model.isUnsaved(untitled))
        let chosen = folder.appending(path: "empty.srt").standardizedFileURL
        model.save { _ in chosen }
        #expect(model.subtitle == chosen && model.subtitleTabs == [chosen] && !model.isUnsaved(chosen))
        #expect(model.folder.subtitles.count == 2)

        // 저장 전 자막이 있는 탭은 묻는다
        model.editText(of: try #require(model.visibleCues.first).id)
        model.finishEditing("다")
        let tab = try #require(model.video)
        model.close(subtitle: chosen, confirm: { _ in .cancel })
        #expect(model.subtitleTabs == [chosen] && model.isUnsaved(chosen))
        model.close(video: tab, confirm: { _ in .cancel })
        #expect(model.video == tab && model.isUnsaved(chosen))
        model.close(video: tab, confirm: { _ in .discard })
        #expect(!model.openVideos.contains { $0.url == tab } && !model.isUnsaved(chosen))
    }
}

@MainActor
struct UndoSelectionTests {
    @Test func selectsRestoredLine() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = (1...5).map { "\($0)\n00:00:0\($0),000 --> 00:00:0\($0),500\n\($0)\n" }.joined(separator: "\n")
        try source.write(to: folder.appending(path: "a.srt"), atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.open(folder)
        model.select(try #require(model.folder.subtitles.first as URL?))
        model.openSelection()
        model.selectedCue = model.visibleCues[1].id
        model.deleteSelected()
        model.undo()
        #expect(model.visibleCues.first { $0.id == model.selectedCue }?.text == "2")
        model.redo()
        #expect(model.visibleCues.first { $0.id == model.selectedCue }?.text == "3")
    }
}

@MainActor
struct JumpTests {
    @Test func jumpsByMinutes() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // 00:00, 00:30, 01:10, 07:00
        let source = ["00:00:00", "00:00:30", "00:01:10", "00:07:00"].enumerated()
            .map { "\($0.offset + 1)\n\($0.element),000 --> \($0.element),500\n\($0.offset)\n" }
            .joined(separator: "\n")
        try source.write(to: folder.appending(path: "a.srt"), atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.open(folder)
        model.select(try #require(model.folder.subtitles.first as URL?))
        model.openSelection()
        let selected = { model.visibleCues.first { $0.id == model.selectedCue }?.text }
        model.selectedCue = model.visibleCues[0].id
        model.jump(minutes: 1, forward: true)
        #expect(selected() == "2")
        model.jump(minutes: 5, forward: true)
        #expect(selected() == "3")
        model.jump(minutes: 5, forward: false)
        #expect(selected() == "2")
        model.jump(minutes: 5, forward: false)
        #expect(selected() == "0")
    }
}
