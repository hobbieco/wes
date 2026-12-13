import Foundation
import Testing
@testable import WES

@MainActor
struct ConversionTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString) it's 폴더")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func summarizesAudio() {
        let tracks = ["kor", "eng", nil].map { MediaConverter.Track(index: 1, codec: "aac", language: $0) }
        #expect(MediaConverter.audioSummary(tracks) == "3 tracks · ko, en, ??")
        #expect(MediaConverter.audioSummary([tracks[0]]) == "1 track · ko")
        #expect(MediaConverter.audioSummary([]) == "No audio")
    }

    @Test func prefersSystemLanguageAudio() {
        let track = { AudioTrack(id: $0, language: $1, codec: "aac", channels: 2, isPlayable: $2) }
        let tracks = [track(1, "jpn", true), track(2, "kor", true), track(3, "eng", false)]
        #expect(AudioTrack.preferred(tracks, language: "ko-KR") == 2)
        // 맞는 언어가 없거나 그 트랙이 재생되지 않으면 첫 트랙
        #expect(AudioTrack.preferred(tracks, language: "fr-FR") == 1)
        #expect(AudioTrack.preferred(tracks, language: "en-US") == 1)
    }

    @Test func listsUnsupportedAudioTracks() {
        let found = [AudioTrack(id: 2, language: "kor", codec: "aac", channels: 2, isPlayable: true)]
        let probed = [MediaConverter.Track(index: 1, codec: "aac", language: "kor", trackID: 2),
                      MediaConverter.Track(index: 2, codec: "dts", language: "eng", channels: 6, trackID: 3)]
        let tracks = AudioTrack.merged(found, probed: probed)
        #expect(tracks.map(\.isPlayable) == [true, false])
        #expect(tracks[0].shortLabel(number: 1) == "ko 2ch")
        #expect(tracks[1].label(number: 2) == "2 · English · DTS · 6ch (not supported)")
        // 번호를 모르는 형식은 아는 것만
        #expect(AudioTrack.merged(found, probed: [MediaConverter.Track(index: 1, codec: "aac")]) == found)
    }

    @Test func namesSubtitlesByLanguage() {
        let tracks = [(2, "subrip", "kor"), (3, "ass", "kor"), (4, "hdmv_pgs_subtitle", "jpn"), (5, "subrip", "und")]
            .map { MediaConverter.Track(index: $0.0, codec: $0.1, language: $0.2) }
        let names = MediaConverter.subtitleNames(for: URL(filePath: "/tmp/영상.mkv"), tracks: tracks)
        #expect(names == [2: "영상.ko", 3: "영상.ko.2", 5: "영상"])
        #expect(MediaConverter.languageCode("chi") == "zh")
    }

    @Test func namesSDHAndForced() throws {
        let json = """
        {"format": {}, "streams": [
          {"index": 0, "codec_type": "subtitle", "codec_name": "subrip", "tags": {"language": "eng"}, "disposition": {"forced": 1}},
          {"index": 1, "codec_type": "subtitle", "codec_name": "subrip", "tags": {"language": "eng"}},
          {"index": 2, "codec_type": "subtitle", "codec_name": "subrip", "tags": {"language": "eng", "title": "English (SDH)"}},
          {"index": 3, "codec_type": "subtitle", "codec_name": "subrip", "tags": {"language": "eng"}, "disposition": {"hearing_impaired": 1}}
        ]}
        """
        let info = try MediaConverter.parse(Data(json.utf8))
        let names = MediaConverter.subtitleNames(for: URL(filePath: "/tmp/a.mkv"), tracks: info.subtitles)
        #expect(names == [0: "a.en.forced", 1: "a.en", 2: "a.en.sdh", 3: "a.en.sdh.2"])
    }

    /// 파일마다 자막 언어가 달라도 가진 것만 뽑는다
    @Test(.enabled(if: MediaConverter.findTools() != nil))
    func convertsWholeFolder() async throws {
        let tools = try #require(MediaConverter.findTools())
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let srt = root.appending(path: "in.txt")
        try Data("1\n00:00:00,000 --> 00:00:00,500\nhi\n".utf8).write(to: srt)
        for (name, language) in [("a", "kor"), ("b", "eng")] {
            try await MediaConverter.run(tools.ffmpeg, [
                "-v", "error", "-f", "lavfi", "-i", "testsrc=size=128x128:rate=10:duration=1",
                "-f", "srt", "-i", srt.path(percentEncoded: false),
                "-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p", "-c:s", "srt",
                "-metadata:s:s:0", "language=\(language)",
                root.appending(path: "\(name).mkv").path(percentEncoded: false),
            ])
        }

        let batch = BatchConversion(directory: root, formats: [.srt])
        await batch.load()
        #expect(batch.kinds.map(\.label) == ["English (subrip)", "Korean (subrip)"])
        let korean = try #require(batch.kinds.last)
        #expect(batch.lines(for: korean).map { $0.output?.lastPathComponent } == ["a.ko.srt", nil])
        batch.selectedKinds = [korean]
        // 일괄 처리를 켜고 꺼도 선택이 이어진다
        let single = Conversion(source: root.appending(path: "a.mkv"))
        await single.load()
        single.formats = [.srt]
        single.selectedSubtitles = Set(single.info?.subtitles.map(\.index) ?? [])
        let selected = single.selectedSubtitles
        single.setBatch(true)
        #expect(single.batch?.selectedKinds == [korean])
        single.setBatch(false)
        #expect(single.selectedSubtitles == selected && single.formats == [.srt])
        single.setBatch(true)
        #expect(single.batch?.selectedKinds == [korean])
        single.setBatch(false)

        var summary: String?
        batch.onFinish = { summary = $0 }
        batch.start()
        for _ in 0..<300 where batch.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        #expect(summary == "Done 2")
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
        #expect(left.sorted() == ["a.ko.srt", "a.mkv", "a.mp4", "b.mkv", "b.mp4", "in.txt"])
        #expect(!batch.canStart)
    }

    @Test func keepsOnlyFontColor() {
        let text = ##"<font size="60" color="#ffff00"><i>가</i><font face="Arial">나</font></font>"##
        #expect(MediaConverter.cleanFontTags(text) == ##"<font color="#ffff00"><i>가</i>나</font>"##)
    }

    /// 실제 ffmpeg 로 작은 mkv 를 만들어 변환·추출한다
    @Test(.enabled(if: MediaConverter.findTools() != nil))
    func convertsAndExtracts() async throws {
        let tools = try #require(MediaConverter.findTools())
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let srt = root.appending(path: "in.txt"), source = root.appending(path: "a.mkv")
        try Data("1\n00:00:00,000 --> 00:00:00,500\n안녕\n".utf8).write(to: srt)
        try await MediaConverter.run(tools.ffmpeg, [
            "-v", "error", "-f", "lavfi", "-i", "testsrc=size=128x128:rate=10:duration=1",
            "-f", "lavfi", "-i", "sine=duration=1", "-f", "srt", "-i", srt.path(percentEncoded: false),
            "-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p", "-c:a", "flac", "-c:s", "ass",
            "-metadata:s:s:0", "language=kor", source.path(percentEncoded: false),
        ])

        let conversion = Conversion(source: source)
        await conversion.load()
        #expect(conversion.convertsVideo && conversion.selectedSubtitles.isEmpty)
        // 자막만 골라도 실행할 수 있다
        conversion.convertsVideo = false
        #expect(!conversion.canStart)
        conversion.formats = [.srt]
        #expect(!conversion.canStart)
        conversion.selectedSubtitles = Set(conversion.info?.subtitles.map(\.index) ?? [])
        #expect(conversion.canStart)
        conversion.convertsVideo = true
        conversion.formats = [.srt, .original]
        // 보여주는 명령은 셸에서 그대로 실행된다
        let command = try #require(conversion.command)
        try await MediaConverter.run(URL(filePath: "/bin/sh"), ["-c", "PATH='\(tools.ffmpeg.deletingLastPathComponent().path(percentEncoded: false))':$PATH; \(command)"])
        for name in ["a.mp4", "a.ko.srt", "a.ko.ass"] {
            try FileManager.default.removeItem(at: root.appending(path: name))
        }
        var isFinished = false
        conversion.onFinish = { isFinished = true }
        conversion.start()
        for _ in 0..<300 where conversion.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        #expect(conversion.message == "Done")
        #expect(isFinished)
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
        #expect(left.sorted() == ["a.ko.ass", "a.ko.srt", "a.mkv", "a.mp4", "in.txt"])
        let converted = try String(contentsOf: root.appending(path: "a.ko.srt"), encoding: .utf8)
        #expect(converted.contains("안녕") && !converted.contains("size="))
        #expect(!conversion.canStart)

        // 덮어쓰기를 켜야 있는 파일을 다시 만든다
        let output = root.appending(path: "a.ko.srt")
        try Data("old".utf8).write(to: output)
        conversion.formats = [.srt]
        conversion.selectedSubtitles = Set(conversion.info?.subtitles.map(\.index) ?? [])
        #expect(!conversion.canStart)
        conversion.overwrites = true
        #expect(await conversion.run())
        #expect(try String(contentsOf: output, encoding: .utf8).contains("안녕"))
        #expect(!conversion.overwrites)
    }

    /// 언어 코드 → 형식 → 일반·forced·SDH 순. 번호 없는 이름은 subrip 이 갖는다
    @Test func ordersSubtitleKinds() {
        var tracks = [(0, "subrip", "zho"), (1, "subrip", "und"), (2, "subrip", "kor"), (3, "ass", "kor"),
                      (4, "subrip", "kor"), (5, "subrip", "ger")]
            .map { MediaConverter.Track(index: $0.0, codec: $0.1, language: $0.2) }
        tracks[2].isSDH = true
        tracks[4].isForced = true
        #expect(tracks.sorted { .init($0) < MediaConverter.SubtitleKind($1) }.map(\.index) == [5, 3, 4, 2, 0, 1])
        let pair = [(0, "ass"), (1, "subrip")].map { MediaConverter.Track(index: $0.0, codec: $0.1, language: "chi") }
        let names = MediaConverter.subtitleNames(for: URL(filePath: "/tmp/a.mkv"), tracks: pair)
        #expect(names == [1: "a.zh", 0: "a.zh.2"])
    }

    @Test func renamesKeepingOpenTabs() throws {
        let root = try folder()
        let sub = root.appending(path: "d")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        for name in ["d/a.mp4", "d/a.srt", "b.txt"] { try Data("x".utf8).write(to: root.appending(path: name)) }
        let suite = "wes.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let savedRecent = UserDefaults.standard.stringArray(forKey: "places.recentFolders")
        defer {
            UserDefaults.standard.set(savedRecent, forKey: "places.recentFolders")
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = AppModel(defaults: defaults, home: root)
        func item(_ name: String) throws -> URL {
            try #require(model.folder.items.first { $0.name == name }?.url)
        }
        model.open(try item("d"))
        model.select(try item("a.mp4"))
        model.openSelection()

        // 열린 파일은 못 바꾸지만 담고 있는 폴더는 바꾸고, 탭이 따라간다
        model.openParent()
        model.rename(try item("d"), to: "e")
        #expect(model.video?.path.hasSuffix("/e/a.mp4") == true)
        #expect(model.subtitle?.path.hasSuffix("/e/a.srt") == true)
        model.rename(try item("e"), to: "b.txt")
        #expect(model.renameError != nil)
    }
}
