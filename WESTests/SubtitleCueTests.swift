import Foundation
import Testing
@testable import WES

@MainActor
struct SubtitleCueTests {
    /// 설정 색은 불투명도까지 저장한다
    @Test func keepsColorOpacity() throws {
        #expect(SubtitleStyle.hex(try #require(SubtitleStyle.color("#FF8000"))) == "#FF8000")
        #expect(SubtitleStyle.hex(try #require(SubtitleStyle.color("#00000080"))) == "#00000080")
        #expect(SubtitleStyle.color("nope") == nil)
    }

    /// 패널의 변경은 저장하지 않고, 설정 창의 값은 저장하며 바로 적용한다
    @Test func keepsDefaultsApartFromPanel() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let model = AppModel(defaults: defaults)
        model.display.subtitle.size = 80
        #expect(AppModel(defaults: defaults).display.subtitle.size == 55)
        model.defaultSettings.speed = 1.5
        model.defaultSettings.videoSize = 50
        #expect(model.display.showsWaveform)
        model.defaultSettings.showsWaveform = false
        #expect(!model.display.showsWaveform && !AppModel(defaults: defaults).display.showsWaveform)
        #expect(model.playback.speed == 1.5 && model.display.videoSize == 50)
        #expect(model.display.subtitle.size == 80)
        model.playback.speed = 2
        model.playback.load(nil)
        #expect(model.playback.speed == 1.5)
        let next = AppModel(defaults: defaults)
        #expect(next.display.videoSize == 50 && next.playback.speed == 1.5)
    }

    /// 표에서 고르면 시작으로 이동. 자동 마커를 쓰는 동안 직접 마커는 남지만 쓰지 않는다
    @Test func syncsSelectionAndPlacesAutoMarker() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).srt")
        defer { try? FileManager.default.removeItem(at: url) }
        try "00:00:05,000 --> 00:00:06,000\n가\n".write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        #expect(!model.display.usesAutoMarker && model.display.markerLead == 1)
        // 재생 위치만 보는 것이라 없는 영상으로 충분하다
        model.playback.load(url.deletingPathExtension().appendingPathExtension("mp4"))
        model.select(subtitle: url)
        model.selectInTable(0)
        #expect(model.playback.currentTime == 5)

        model.playback.marker = 2
        model.display.usesAutoMarker = true
        #expect(model.playback.activeMarker == 4 && model.playback.marker == 2)
        model.draft = CueDraft(id: 0, start: 5500, end: 6000)
        #expect(model.playback.activeMarker == 4.5)
        model.draft = nil
        model.playback.togglePlay()
        #expect(model.playback.currentTime == 4)
        model.playback.togglePlay()
        model.selectedCue = nil
        #expect(model.playback.activeMarker == nil)
        model.display.usesAutoMarker = false
        #expect(model.playback.activeMarker == 2 && model.playback.autoMarker == nil)
    }

    /// 재생 위치를 따라 선택한다. 빈 구간은 직전 선택, 자동 마커 앞 구간은 그 자막의 것
    @Test func followsPlayback() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).srt")
        defer { try? FileManager.default.removeItem(at: url) }
        try "00:00:01,000 --> 00:00:04,800\n가\n\n00:00:05,000 --> 00:00:06,000\n나\n"
            .write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.playback.load(url.deletingPathExtension().appendingPathExtension("mp4"))
        model.select(subtitle: url)
        let at = { (seconds: Double) -> Int? in
            model.playback.currentTime = seconds
            model.followPlayback()
            return model.selectedCue
        }
        #expect(at(2) == 0)
        #expect(at(4.9) == 0)
        #expect(at(5) == 1)
        // 위치가 그대로면 손으로 고른 줄을 둔다
        model.selectedCue = 0
        #expect(at(5) == 0)
        // 자동 마커(4초)로 돌아가도 고른 자막이 그대로다
        model.display.usesAutoMarker = true
        model.selectedCue = 1
        #expect(at(4) == 1 && model.playback.activeMarker == 4)
    }

    @Test func addsCueEndingAtCurrentTime() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).smi")
        defer { try? FileManager.default.removeItem(at: url) }
        try "<SAMI><BODY>\n<SYNC Start=1000><P Class=KRCC>가\n</BODY></SAMI>\n"
            .write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.playback.load(url.deletingPathExtension().appendingPathExtension("mp4"))
        model.select(subtitle: url)
        model.display.newDuration = 3
        model.playback.currentTime = 10
        model.addCue(endingThere: true)
        model.finishEditing("나")
        #expect(model.cues.map(\.start) == [1000, 7000])
        #expect(model.cues.map(\.end) == [7000, 10000])
    }

    /// 빈 탭: 길이는 마지막 자막 + 10초, 영상을 열거나 놓으면 자막이 옮겨 간다
    @Test func playsSubtitleWithoutVideo() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "a.srt").standardizedFileURL
        try "00:00:01,000 --> 00:00:04,000\n가\n".write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.newTab()
        model.newTab()
        #expect(model.openVideos.count == 1 && model.playback.duration == 10)
        #expect(model.tabTitle(try #require(model.video)) == "New Tab")
        #expect(model.drop([url]))
        #expect(model.isVirtual && model.playback.duration == 14)
        #expect(model.tabTitle(try #require(model.video)) == "a.srt")
        model.selectInTable(0)
        #expect(model.playback.currentTime == 1)
        model.retime(model.cues[0], start: 1000, end: 20000)
        #expect(model.playback.duration == 30)
        model.isPortrait = true
        #expect(model.playback.videoSize == CGSize(width: 1080, height: 1920))
        let movie = folder.appending(path: "b.mp4").standardizedFileURL
        try Data("x".utf8).write(to: movie)
        #expect(model.drop([movie]))
        #expect(!model.isVirtual && model.openVideos.map(\.url) == [movie])
        #expect(model.subtitleTabs == [url])
    }

    @Test func playsVirtualTime() async throws {
        let playback = Playback(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        playback.loadVirtual(isPortrait: false)
        playback.setVirtualDuration(100)
        playback.speed = 2
        playback.marker = 10
        playback.togglePlay()
        try await Task.sleep(for: .milliseconds(300))
        #expect((10.5..<12).contains(playback.position))
        playback.togglePlay()
        let stopped = playback.position
        try await Task.sleep(for: .milliseconds(100))
        #expect(playback.position == stopped && !playback.isPlaying)
        playback.marker = nil
        playback.seek(to: 200)
        #expect(playback.currentTime == 100)
        #expect(VideoSize.ratioLabel(CGSize(width: 1920, height: 1080)) == "16:9")
        #expect(VideoSize.ratioLabel(CGSize(width: 1920, height: 804)) == "2.39:1")
    }

    @Test func deletesAndMergesSRT() {
        let source = "1\n00:00:01,000 --> 00:00:02,000\n가\n\n2\n00:00:03,000 --> 00:00:04,000\n나\n\n3\n00:00:05,000 --> 00:00:06,000\n다\n"
        let cues = SubtitleCue.parse(source, extension: "srt")
        #expect(SubtitleCue.delete(source, extension: "srt", cue: cues[1])
            == "1\n00:00:01,000 --> 00:00:02,000\n가\n\n2\n00:00:05,000 --> 00:00:06,000\n다\n")
        let merged = SubtitleCue.merge(source, extension: "srt", first: cues[0], second: cues[1])
        #expect(merged == "1\n00:00:01,000 --> 00:00:04,000\n가\n나\n\n2\n00:00:05,000 --> 00:00:06,000\n다\n")
    }

    /// 앞 자막의 끝은 그대로 두고 지운다. 합치면 뒤 줄의 지우는 SYNC 가 끝이 된다
    @Test func deletesAndMergesSMI() {
        let source = """
        <SAMI><BODY>
        <SYNC Start=1000><P Class=KRCC>가
        <SYNC Start=2000><P Class=KRCC>나
        <SYNC Start=3000><P Class=KRCC>&nbsp;
        <SYNC Start=5000><P Class=KRCC>다
        <SYNC Start=6000><P Class=KRCC>&nbsp;
        </BODY></SAMI>
        """
        let cues = SubtitleCue.parse(source, extension: "smi")
        let times = { (text: String) in
            SubtitleCue.parse(text, extension: "smi").map { "\($0.text):\($0.start)-\($0.end ?? -1)" }
        }
        #expect(times(SubtitleCue.delete(source, extension: "smi", cue: cues[1])) == ["가:1000-2000", "다:5000-6000"])
        #expect(times(SubtitleCue.delete(source, extension: "smi", cue: cues[2])) == ["가:1000-2000", "나:2000-3000"])
        #expect(times(SubtitleCue.merge(source, extension: "smi", first: cues[0], second: cues[1]))
            == ["가\n나:1000-3000", "다:5000-6000"])
        #expect(times(SubtitleCue.merge(source, extension: "smi", first: cues[1], second: cues[2]))
            == ["가:1000-2000", "나\n다:2000-6000"])
    }

    /// 새 줄, 고친 줄, 그대로인 줄
    @Test func classifiesCueState() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).smi")
        defer { try? FileManager.default.removeItem(at: url) }
        // 끝이 없는 마지막 줄 뒤에 넣어도 앞 줄은 고친 줄, 넣은 줄은 새 줄
        try "<SAMI><BODY>\n<SYNC Start=1000><P Class=KRCC>가\n<SYNC Start=3000><P Class=KRCC>나\n</BODY></SAMI>\n"
            .write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.newTab()
        model.drop([url])
        let states = { model.cues.map { model.state(of: $0) } }
        #expect(states() == [.saved, .saved])
        model.playback.seek(to: 8)
        model.addCue()
        model.finishEditing("다")
        #expect(states() == [.saved, .modified, .new])
        model.undo()
        model.retime(model.cues[0], start: 500, end: 2000)
        #expect(states() == [.modified, .saved])
    }

    @Test func rateEstimateFromMarker() {
        let video = 24000.0 / 1001
        let close = TimeAdjust.RateEstimate(cueStart: 3_000_000, marker: 3_128_200, videoRate: video)
        #expect(close.standard == 25 && close.isClose)
        let far = TimeAdjust.RateEstimate(cueStart: 100_000, marker: 102_000, videoRate: video)
        #expect(!far.isClose)
    }

    @Test func customFrameRate() {
        #expect(TimeAdjust.frameRate(from: " 59.94 ") == 59.94)
        #expect(TimeAdjust.frameRate(from: "23.976") == 24000.0 / 1001)
        #expect(TimeAdjust.frameRate(from: "0") == nil)
        #expect(TimeAdjust.frameRate(from: "abc") == nil)
    }

    @Test func adjustsTimes() throws {
        let source = "1\n00:00:10,000 --> 00:00:11,000\n가\n\n2\n00:00:20,000 --> 00:00:21,000\n나\n\n3\n00:00:40,000 --> 00:00:41,000\n다\n"
        let times = { (text: String, type: String) in
            SubtitleCue.parse(text, extension: type).map { "\($0.start)-\($0.end ?? -1)" }
        }
        #expect(try times(TimeAdjust(shift: -500).apply(to: source, extension: "srt"), "srt")
            == ["9500-10500", "19500-20500", "39500-40500"])
        // 전체는 0초 기준, 구간은 첫 자막 기준
        #expect(try times(TimeAdjust(factor: 2).apply(to: source, extension: "srt"), "srt")
            == ["20000-22000", "40000-42000", "80000-82000"])
        #expect(try times(TimeAdjust(factor: 1.5, range: 9000..<25000).apply(to: source, extension: "srt"), "srt")
            == ["10000-11500", "25000-26500", "40000-41000"])
        // 마커에 걸친 자막도 대상. 맞닿기만 한 것은 아니다
        let parsed = SubtitleCue.parse(source, extension: "srt")
        #expect(TimeAdjust(range: 10500..<20500).targets(in: parsed).map(\.start) == [10000, 20000])
        #expect(TimeAdjust(range: 11000..<20000).targets(in: parsed).isEmpty)
        #expect(throws: TimeAdjust.Failure.beforeZero) { try TimeAdjust(shift: -11000).apply(to: source, extension: "srt") }
        #expect(throws: TimeAdjust.Failure.overlap) {
            try TimeAdjust(shift: 25000, range: 15000..<25000).apply(to: source, extension: "srt")
        }

        // 범위 밖과 맞닿은 SMI 는 지우는 SYNC 를 넣어 밖의 자막을 그대로 둔다
        let smi = """
        <SAMI><BODY>
        <SYNC Start=1000><P Class=KRCC>가
        <SYNC Start=2000><P Class=KRCC>나
        <SYNC Start=3000><P Class=KRCC>다
        <SYNC Start=4000><P Class=KRCC>&nbsp;
        <SYNC Start=9000><P Class=KRCC>라
        </BODY></SAMI>
        """
        let later = try TimeAdjust(shift: 500, range: 2000..<3500).apply(to: smi, extension: "smi")
        #expect(times(later, "smi") == ["1000-2000", "2500-3500", "3500-4500", "9000--1"])
        let earlier = try TimeAdjust(factor: 0.5, range: 2000..<3500).apply(to: smi, extension: "smi")
        #expect(times(earlier, "smi") == ["1000-2000", "2000-2500", "2500-3000", "9000--1"])
    }

    /// 끝 마커에서 멈추고, 지난 곳에 놓아도 멈춘다. 뒤집으면 서로 바꾼다
    @Test func stopsAtEndMarker() async throws {
        let playback = Playback(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        playback.loadVirtual(isPortrait: false)
        playback.setVirtualDuration(100)
        playback.placeMarker(10, isEnd: false)
        playback.placeMarker(10.3, isEnd: true)
        playback.togglePlay()
        try await Task.sleep(for: .milliseconds(600))
        #expect(!playback.isPlaying && playback.currentTime == 10.3)
        playback.togglePlay()
        #expect(playback.position < 10.2)
        // 끝 마커 뒤로 건너뛰면 계속 재생
        playback.seek(to: 20)
        try await Task.sleep(for: .milliseconds(200))
        #expect(playback.isPlaying)
        // 지난 곳에 놓으면 그 자리에서 멈춘다
        playback.placeMarker(15, isEnd: true)
        #expect(!playback.isPlaying && playback.currentTime >= 20)
        // 다른 마커를 지나면 서로 바꾼다
        #expect(playback.placeMarker(16, isEnd: false))
        #expect(playback.marker == 15 && playback.endMarker == 16)
        #expect(!playback.placeMarker(12, isEnd: true))
        #expect(playback.marker == 12 && playback.endMarker == 15)
    }

    /// 마커와 자막 편집은 한 순서로 되돌린다
    @Test func undoesMarkersWithEdits() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).srt")
        defer { try? FileManager.default.removeItem(at: url) }
        try "00:00:01,000 --> 00:00:02,000\n가\n".write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.newTab()
        model.drop([url])
        #expect(!model.canUndo)
        let place = { (time: Double) in
            let before = model.markers
            model.playback.placeMarker(time, isEnd: false)
            model.recordMarkers(since: before)
        }
        place(3)
        model.retime(model.cues[0], start: 1500, end: 2000)
        place(5)
        model.undo()
        #expect(model.playback.marker == 3 && model.cues[0].start == 1500)
        model.undo()
        #expect(model.cues[0].start == 1000 && model.playback.marker == 3)
        model.undo()
        #expect(model.playback.marker == nil && !model.canUndo)
        model.redo()
        model.redo()
        #expect(model.playback.marker == 3 && model.cues[0].start == 1500)
        // 새로 하면 다시 실행은 사라진다
        place(7)
        #expect(!model.canRedo)
        // 자동 마커를 쓰는 동안 직접 마커는 그대로
        model.display.usesAutoMarker = true
        model.undo()
        #expect(model.playback.marker == 7 && model.cues[0].start == 1000)
    }

    @Test func parsesSRT() {
        let source = "1\r\n00:00:01,000 --> 00:00:03,500\r\n<i>안녕</i>\r\n2024\r\n\r\n2\r\n01:02:03,004 --> 01:02:04,000\r\n잘 가\r\n"
        let cues = SubtitleCue.parse(source, extension: "srt")
        #expect(cues.map(\.start) == [1000, 3_723_004])
        #expect(cues.map(\.end) == [3500, 3_724_000])
        #expect(cues.map(\.text) == ["안녕\n2024", "잘 가"])
        #expect(SubtitleCue.clock(3_723_004) == "01:02:03.004")
    }

    @Test func parsesSMIWithBlankSyncAsEnd() {
        let source = """
        <SAMI><BODY>
        <SYNC Start=1000><P Class=KRCC>안녕<br>
        하세요
        <SYNC Start=3000><P Class=KRCC>&nbsp;
        <SYNC Start=5000><P Class=KRCC>반가워
        <SYNC Start=6000><P Class=ENCC>Hi
        <SYNC Start=8000><P Class=KRCC>잘 가
        </BODY></SAMI>
        """
        let cues = SubtitleCue.parse(source, extension: "SMI")
        #expect(cues.map(\.text) == ["안녕\n하세요", "반가워", "Hi", "잘 가"])
        #expect(cues.map(\.start) == [1000, 5000, 6000, 8000])
        #expect(cues.map(\.end) == [3000, 8000, nil, nil])
    }

    private func retimed(_ source: String, _ type: String, line: Int, start: Int? = nil, end: Int? = nil) -> String {
        let cues = SubtitleCue.parse(source, extension: type)
        let cue = cues[line]
        return SubtitleCue.retime(source, extension: type, cue: cue,
                                  start: start ?? cue.start, end: end ?? cue.end, in: cues)
    }

    @Test func retimesSRTKeepingEverythingElse() {
        let source = "1\r\n00:00:01,000 --> 00:00:03,000\r\n<i>가</i>\r\n"
        #expect(retimed(source, "srt", line: 0, start: 1500, end: 2500)
            == "1\r\n00:00:01,500 --> 00:00:02,500\r\n<i>가</i>\r\n")
    }

    /// 한 자막을 고쳐도 다른 자막의 시간은 그대로다
    @Test func retimesSMIWithoutMovingNeighbors() {
        let source = """
        <SAMI><BODY>
        <!-- <SYNC Start=1> -->
        <SYNC Start=1000><P Class=KRCC>가
        <SYNC Start=3000><P Class=KRCC>나
        <SYNC Start=5000><P Class=KRCC>&nbsp;
        <SYNC Start=7000><P Class=KRCC>다
        </BODY></SAMI>
        """
        let times = { (text: String) in
            SubtitleCue.parse(text, extension: "smi").map { [$0.start, $0.end ?? -1] }
        }
        // 붙어 있는 뒤 자막의 시작을 늦춰도 앞 자막은 그대로 끝난다
        #expect(times(retimed(source, "smi", line: 1, start: 3500)) == [[1000, 3000], [3500, 5000], [7000, -1]])
        // 앞 자막의 종료를 당기면 지우는 SYNC 를 넣는다
        #expect(times(retimed(source, "smi", line: 0, end: 2000)) == [[1000, 2000], [3000, 5000], [7000, -1]])
        // 있던 지우는 SYNC 는 숫자만 고친다
        let moved = retimed(source, "smi", line: 1, end: 6000)
        #expect(moved == source.replacingOccurrences(of: "Start=5000", with: "Start=6000"))
        // 마지막 자막에 종료를 넣는다
        let cues = SubtitleCue.parse(source, extension: "smi")
        let ended = SubtitleCue.retime(source, extension: "smi", cue: cues[2], start: 7000, end: 9000, in: cues)
        #expect(times(ended) == [[1000, 3000], [3000, 5000], [7000, 9000]])
    }

    /// 이웃에서 멈춘다
    @Test func limitsStopAtNeighbors() {
        let smi = SubtitleCue.parse(
            "<SYNC Start=1000><P>a\n<SYNC Start=2000><P>&nbsp;\n<SYNC Start=3000><P>b\n<SYNC Start=4000><P>&nbsp;\n"
                + "<SYNC Start=5000><P>c\n<SYNC Start=6000><P>&nbsp;",
            extension: "smi")
        #expect(smi[1].limits(in: smi).start == 2000...3900)
        #expect(smi[1].limits(in: smi).end == 3100...5000)
        let srt = SubtitleCue.parse(
            "00:00:03,000 --> 00:00:04,000\nb\n\n00:00:01,000 --> 00:00:02,000\na", extension: "srt")
        // 파일 순서가 달라도 시간순
        #expect(srt.map(\.text) == ["a", "b"])
        // SRT 는 아랫줄이면 막히고, 올리면 풀린다. SMI 는 올려도 막힌다
        let lanes = SubtitleLanes(srt)
        #expect(srt[1].limits(in: lanes.blockers(of: srt[1], in: srt, lifted: false)).start.lowerBound == 2000)
        #expect(srt[1].limits(in: lanes.blockers(of: srt[1], in: srt, lifted: true)).start.lowerBound == 0)
        #expect(SubtitleLanes(smi).blockers(of: smi[1], in: smi, lifted: true) == smi)
    }

    /// 편집 → 저장 → 되돌리기
    @Test func editsSavesAndUndoes() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).srt")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("00:00:01,000 --> 00:00:02,000\r\n가\r\n".utf8)
        try data.write(to: url)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.select(subtitle: url)
        model.retime(model.cues[0], start: 1000, end: 2500)
        #expect(model.canSave && model.canUndo && model.cues[0].end == 2500)
        #expect(model.modifiedCues == [0])
        model.select(subtitle: nil)
        model.select(subtitle: url)
        #expect(model.cues[0].end == 2500)
        model.save()
        #expect(!model.canSave && model.modifiedCues.isEmpty)
        #expect(try Data(contentsOf: url).starts(with: [0xEF, 0xBB, 0xBF]))
        model.undo()
        model.save()
        #expect(try Data(contentsOf: url) == data)
    }

    @Test func insertsAndRetextsSRT() {
        let source = "1\r\n00:00:01,000 --> 00:00:02,000\r\n가\r\n\r\n2\r\n00:00:09,000 --> 00:00:10,000\r\n다\r\n"
        let added = SubtitleCue.insert(source, extension: "srt", start: 3000, end: 5000, text: "나\n둘", language: "")
        #expect(added == "1\r\n00:00:01,000 --> 00:00:02,000\r\n가\r\n\r\n2\r\n00:00:03,000 --> 00:00:05,000\r\n나\r\n둘\r\n\r\n3\r\n00:00:09,000 --> 00:00:10,000\r\n다\r\n")
        let cues = SubtitleCue.parse(source, extension: "srt")
        #expect(SubtitleCue.retext(source, extension: "srt", cue: cues[0], text: "<i>새</i>")
            == source.replacingOccurrences(of: "\r\n가\r\n", with: "\r\n<i>새</i>\r\n"))
        let last = SubtitleCue.insert(source, extension: "srt", start: 20000, end: 21000, text: "끝", language: "")
        #expect(SubtitleCue.parse(last, extension: "srt").map(\.text) == ["가", "다", "끝"])
    }

    @Test func insertsAndRetextsSMI() {
        let source = """
        <SAMI><BODY>
        <SYNC Start=1000><P Class=KRCC>가
        <SYNC Start=2000><P Class=KRCC>&nbsp;
        <SYNC Start=9000><P Class=KRCC>다
        </BODY></SAMI>
        """
        let rows = { (text: String) in
            SubtitleCue.parse(text, extension: "smi").map { "\($0.start) \($0.end ?? -1) \($0.text)" }
        }
        let middle = SubtitleCue.insert(source, extension: "smi", start: 3000, end: 5000, text: "나", language: "KRCC")
        #expect(rows(middle) == ["1000 2000 가", "3000 5000 나", "9000 -1 다"])
        // 다음 자막에 붙으면 지우는 SYNC 를 넣지 않는다
        let joined = SubtitleCue.insert(source, extension: "smi", start: 8000, end: 9000, text: "나", language: "KRCC")
        #expect(rows(joined) == ["1000 2000 가", "8000 9000 나", "9000 -1 다"])
        // 끝이 없는 마지막 줄 뒤
        let after = SubtitleCue.insert(source, extension: "smi", start: 12000, end: 14000, text: "라", language: "KRCC")
        #expect(rows(after) == ["1000 2000 가", "9000 12000 다", "12000 14000 라"])
        let cues = SubtitleCue.parse(source, extension: "smi")
        let changed = SubtitleCue.retext(source, extension: "smi", cue: cues[1], text: "새\n줄")
        #expect(changed == source.replacingOccurrences(of: ">다\n", with: ">새<br>줄\n"))
        #expect(SubtitleCue.newEnd(at: 1500, duration: 2000, in: cues) == nil)
        #expect(SubtitleCue.newEnd(at: 8000, duration: 2000, in: cues) == 9000)
        #expect(SubtitleCue.newEnd(at: 8950, duration: 2000, in: cues) == nil)
        // 여기서 끝나는 줄: 앞 자막 끝까지만, 다음 자막 시작에는 붙일 수 있다
        #expect(SubtitleCue.newStart(endingAt: 8000, duration: 2000, in: cues) == 6000)
        #expect(SubtitleCue.newStart(endingAt: 9000, duration: 10000, in: cues) == 2000)
        #expect(SubtitleCue.newStart(endingAt: 1500, duration: 2000, in: cues) == nil)
        #expect(SubtitleCue.newStart(endingAt: 2050, duration: 2000, in: cues) == nil)
    }

    /// 비운 줄도 저장하고, 다시 열어도 줄로 남는다
    @Test(arguments: [("srt", "1\n00:00:05,000 --> 00:00:06,000\n가\n"),
                      ("smi", "<SAMI><BODY>\n<SYNC Start=5000><P Class=KRCC>가\n<SYNC Start=6000><P Class=KRCC>&nbsp;\n</BODY></SAMI>\n")])
    func savesBlankCue(type: String, source: String) throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(type)")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.select(subtitle: url)
        model.addCue()
        model.finishEditing("")
        #expect(model.cues.count == 2 && model.cues[0].isBlank && model.canSave)
        // 있던 줄도 비울 수 있다
        model.editText(of: 1)
        model.finishEditing(" ")
        #expect(model.cues.map(\.isBlank) == [true, true])
        model.save()
        let saved = try String(contentsOf: url, encoding: .utf8)
        #expect(rows(saved, type) == ["0 2000 ", "5000 6000 "])
        // 빈 블록에 다시 내용을 넣어도 형식이 깨지지 않는다
        model.editText(of: 0)
        model.finishEditing("다")
        model.editText(of: 1)
        model.finishEditing("라")
        model.save()
        let filled = try String(contentsOf: url, encoding: .utf8)
        #expect(rows(filled, type) == ["0 2000 다", "5000 6000 라"])
        if type == "srt" {
            #expect(filled == "1\n00:00:00,000 --> 00:00:02,000\n다\n\n2\n00:00:05,000 --> 00:00:06,000\n라\n")
        }
    }

    /// 저장 전 편집까지 새 SRT 로 복사해 열고, 원본과 열린 파일은 건드리지 않는다
    @Test func duplicatesSubtitle() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "a.ko.srt")
        let source = "1\n00:00:05,000 --> 00:00:06,000\n가\n"
        try source.write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.select(subtitle: url)
        model.editText(of: 0)
        model.finishEditing("나")
        model.duplicate { _, _ in url }
        #expect(model.subtitle == url)
        let copy = folder.appending(path: "a.en.srt")
        model.duplicate { _, name in
            #expect(name == "a.en.srt")
            return copy
        }
        #expect(try String(contentsOf: copy, encoding: .utf8) == source.replacingOccurrences(of: "가", with: "나"))
        #expect(try String(contentsOf: url, encoding: .utf8) == source)
        #expect(model.subtitle?.lastPathComponent == "a.en.srt" && !model.canSave)
        #expect(model.cues.map(\.text) == ["나"])
    }

    private func rows(_ source: String, _ type: String) -> [String] {
        SubtitleCue.parse(source, extension: type).map { "\($0.start) \($0.end ?? -1) \($0.text)" }
    }

    /// 길이·간격·전체 구간은 그대로, 순서만 바뀐다
    @Test(arguments: [0, 1000]) func swapsNeighbors(gap: Int) {
        let next = 4000 + gap
        let srt = "1\n\(SubtitleCue.clock(1000, separator: ",")) --> 00:00:04,000\nA\n\n2\n"
            + "\(SubtitleCue.clock(next, separator: ",")) --> \(SubtitleCue.clock(next + 1000, separator: ","))\nB\n"
        let eraser = gap > 0 ? "<SYNC Start=4000><P Class=KRCC>&nbsp;\n" : ""
        let smi = "<SAMI><BODY>\n<SYNC Start=1000><P Class=KRCC>A\n\(eraser)<SYNC Start=\(next)><P Class=KRCC>B\n"
            + "<SYNC Start=\(next + 1000)><P Class=KRCC>&nbsp;\n</BODY></SAMI>\n"
        for (source, type) in [(srt, "srt"), (smi, "smi")] {
            let cues = SubtitleCue.parse(source, extension: type)
            let result = SubtitleCue.swap(source, extension: type, first: cues[0], second: cues[1])
            #expect(rows(result, type) == ["1000 2000 B", "\(2000 + gap) \(next + 1000) A"], "\(type)")
        }
    }

    @Test func movesBarOnlyBetweenNeighbors() {
        let source = """
        <SAMI><BODY>
        <SYNC Start=1000><P Class=KRCC>가
        <SYNC Start=3000><P Class=KRCC>나
        <SYNC Start=5000><P Class=KRCC>&nbsp;
        <SYNC Start=8000><P Class=KRCC>다
        <SYNC Start=9000><P Class=KRCC>&nbsp;
        </BODY></SAMI>
        """
        let cues = SubtitleCue.parse(source, extension: "smi")
        #expect(cues[1].moveRange(in: cues) == 0...3000)
        let moved = SubtitleCue.retime(source, extension: "smi", cue: cues[1], start: 4000, end: 6000, in: cues)
        #expect(rows(moved, "smi") == ["1000 3000 가", "4000 6000 나", "8000 9000 다"])
        #expect(cues[0].moveRange(in: cues) == -1000...0)
    }
}

@MainActor
struct CompareTests {
    private func cues(_ times: [(Int, Int)]) -> [SubtitleCue] {
        let clock = { SubtitleCue.clock($0, separator: ",") }
        let source = times.enumerated().map { "\($0.offset + 1)\n\(clock($0.element.0)) --> \(clock($0.element.1))\nx\n" }
        return SubtitleCue.parse(source.joined(separator: "\n"), extension: "srt")
    }

    /// 겹치는 줄끼리 한 번씩, 짝이 없으면 혼자. 양쪽 순서는 그대로
    /// 코드 보기에서 칠할 원문 부분
    @Test func findsCueInSource() throws {
        let srt = "1\r\n00:00:01,000 --> 00:00:02,000\r\n가\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,000\r\n나\r\n"
        let second = SubtitleCue.parse(srt, extension: "srt")[1]
        let block = try #require(SubtitleCue.sourceRange(srt, extension: "srt", cue: second))
        #expect(srt[block] == "2\r\n00:00:03,000 --> 00:00:04,000\r\n나")
        let smi = "<SAMI><BODY>\n<SYNC Start=1000><P Class=KRCC>가\n<SYNC Start=2000><P Class=KRCC>&nbsp;\n</BODY></SAMI>\n"
        let first = SubtitleCue.parse(smi, extension: "smi")[0]
        let sync = try #require(SubtitleCue.sourceRange(smi, extension: "smi", cue: first))
        #expect(smi[sync] == "<SYNC Start=1000><P Class=KRCC>가")
    }

    @Test func pairsByOverlap() {
        let left = cues([(1000, 3000), (4000, 6000), (9000, 10000)])
        let right = cues([(1000, 3000), (4400, 6000), (7000, 8000)])
        let rows = CompareRow.pair(left, right)
        #expect(rows.map { $0.cue?.start } == [1000, 4000, nil, 9000])
        #expect(rows.map { $0.other?.start } == [1000, 4400, 7000, nil])
        #expect(Set(rows.map(\.id)).count == rows.count)
        // 한 줄이 두 줄에 걸치면 더 적게 겹쳐도 시작이 가까운 쪽과 짝짓는다
        let split = CompareRow.pair(cues([(8542, 13542)]), cues([(8708, 11041), (11042, 13750)]))
        #expect(split.map { $0.cue?.start } == [8542, nil])
        #expect(split.map { $0.other?.start } == [8708, 11042])
        // 앞줄의 꼬리에 걸친 것은 건너뛰고 시작이 가까운 줄과 짝짓는다
        let tail = CompareRow.pair(cues([(10000, 15000)]), cues([(5000, 10200), (10100, 15000)]))
        #expect(tail.map { $0.cue?.start } == [nil, 10000])
        #expect(!CompareRow.differs(1000, 1099) && CompareRow.differs(1000, 1100))
    }

    /// 양쪽을 자유롭게 고르고 고치며, 저장은 보이는 두 자막
    @Test func choosesComparedSubtitle() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appending(path: "a.ko.srt")
        try "1\n00:00:01,000 --> 00:00:02,000\n가\n".write(to: first, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.drop([first])
        #expect(model.subtitleChoices.count == 1 && !model.isComparing)
        let second = folder.appending(path: "a.en.srt")
        model.duplicate { _, _ in second }
        model.editText(of: 0)
        model.finishEditing("A")
        model.isComparing = true
        #expect(model.compareSource?.url.lastPathComponent == "a.ko.srt")
        #expect(model.comparedCues.map(\.text) == ["가"])
        // 왼쪽에서 비교 중인 것을 골라도 오른쪽은 그대로
        model.choose(try #require(model.compareSource))
        #expect(model.subtitle?.lastPathComponent == "a.ko.srt")
        #expect(model.compareSource?.url.lastPathComponent == "a.ko.srt")
        model.compareSource = CompareSource(url: second)
        // 저장 전의 편집도 비교에 보인다
        let other = try #require(model.subtitleChoices.first { $0.url.lastPathComponent == "a.en.srt" })
        model.compareSource = other
        #expect(model.comparedCues.map(\.text) == ["A"])
        // 오른쪽에서 글자와 시간을 고치고, 한 번에 저장한다
        model.editOtherText(of: 0)
        model.finishEditing("B")
        model.retimeOther(model.comparedCues[0], start: 1500, end: 2000)
        #expect(model.comparedCues.map(\.text) == ["B"] && model.comparedCues[0].start == 1500)
        #expect(model.state(ofOther: model.comparedCues[0]) != .saved && model.canSave)
        model.undo()
        #expect(model.comparedCues[0].start == 1000)
        model.editText(of: 0)
        model.finishEditing("나")
        model.save()
        #expect(!model.canSave)
        #expect(try String(contentsOf: first, encoding: .utf8).contains("나"))
        #expect(try String(contentsOf: other.url, encoding: .utf8).contains("B"))
    }

    /// 비교 쪽에만 있는 행으로 옮기면, 그 시간에 걸친 아래 줄로 넘어가지 않는다
    @Test func keepsOtherOnlyRowSelected() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appending(path: "a.ko.srt"), second = folder.appending(path: "a.en.srt")
        try "1\n00:00:02,000 --> 00:00:05,000\n가\n".write(to: first, atomically: true, encoding: .utf8)
        try "1\n00:00:01,980 --> 00:00:02,100\nA\n\n2\n00:00:02,100 --> 00:00:05,000\nB\n"
            .write(to: second, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.drop([first])
        model.drop([second])
        model.choose(CompareSource(url: try #require(model.subtitleChoices.first?.url)))
        model.isComparing = true
        let rows = CompareRow.pair(model.tableCues, model.comparedCues)
        let alone = try #require(rows.first { $0.cue == nil })
        model.seek(toOther: try #require(alone.other))
        model.otherSelection = alone.id
        model.followPlayback()
        #expect(model.selectedCue == nil && model.otherSelection == alone.id)
    }

    /// 자막 파일이 하나여도 SMI 에 언어가 여럿이면 비교할 수 있다
    @Test func comparesLanguagesInOneSMI() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).smi")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = "<SAMI><BODY>\r\n<SYNC Start=1000><P Class=KRCC>가\r\n<SYNC Start=1000><P Class=ENCC>A\r\n"
            + "<SYNC Start=2000><P Class=KRCC>&nbsp;\r\n<SYNC Start=2000><P Class=ENCC>&nbsp;\r\n</BODY></SAMI>\r\n"
        try source.write(to: url, atomically: true, encoding: .utf8)
        let model = AppModel(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        model.drop([url])
        #expect(model.subtitleChoices.map(\.language) == ["KRCC", "ENCC"])
        model.isComparing = true
        #expect(model.isComparing && model.comparedCues.map(\.text) == ["A"])
        // 왼쪽을 다른 언어로 골라도 오른쪽은 그대로
        model.choose(model.subtitleChoices[1])
        #expect(model.language == "ENCC" && model.comparedCues.map(\.text) == ["A"])
    }
}

@MainActor
struct SRTConversionTests {
    @Test func convertsSMI() {
        let source = """
        <SAMI><BODY>
        <SYNC Start=1000><P Class=KRCC><span><font color=ffff00>가&amp;나</font></span><br><I>다</I>
        <SYNC Start=2500><P Class=KRCC>&nbsp;
        <SYNC Start=4000><P Class=KRCC>끝
        </BODY></SAMI>
        """
        let cues = SubtitleCue.parse(source, extension: "smi")
        #expect(SubtitleCue.srtSource(cues, duration: 2000) == """
        1
        00:00:01,000 --> 00:00:02,500
        <font color="#ffff00">가&나</font>
        <i>다</i>

        2
        00:00:04,000 --> 00:00:06,000
        끝

        """)
    }
}

@MainActor
struct FrameRateOriginTests {
    @Test func keepsChosenStart() throws {
        let source = "1\n00:00:10,000 --> 00:00:11,000\n가\n\n2\n00:00:20,000 --> 00:00:21,000\n나\n"
        let cues = SubtitleCue.parse(source, extension: "srt")
        let adjust = { (origin: TimeAdjust.Origin?) in TimeAdjust(factor: 1.1, origin: origin) }
        #expect(adjust(nil).time(10_000, in: cues) == 11_000)
        #expect(adjust(.first).time(10_000, in: cues) == 10_000)
        #expect(adjust(.last).time(20_000, in: cues) == 20_000)
        #expect(adjust(.last).time(10_000, in: cues) == 9_000)
        #expect(adjust(.at(60_000)).time(60_000, in: cues) == 60_000)
        // 마지막 자막이 영상 끝을 넘으면 적용하지 못한다
        #expect(throws: TimeAdjust.Failure.afterEnd) {
            try TimeAdjust(shift: 1000, limit: 21_500).apply(to: source, extension: "srt")
        }
        _ = try TimeAdjust(shift: 500, limit: 21_500).apply(to: source, extension: "srt")
    }
}

@MainActor
struct AdjustSpeedTests {
    @Test func checksLargeFileQuickly() throws {
        let source = (0..<2000).map { index in
            "\(index + 1)\n\(SubtitleCue.clock(index * 3000, separator: ",")) --> \(SubtitleCue.clock(index * 3000 + 2000, separator: ","))\n자막 \(index)\n"
        }.joined(separator: "\n")
        let started = Date()
        _ = try TimeAdjust(shift: 500).apply(to: source, extension: "srt")
        let seconds = Date().timeIntervalSince(started)
        // 줄마다 파일을 다시 훑으면 10초가 넘는다. 느린 기기에서도 흔들리지 않게 넉넉히 둔다
        #expect(seconds < 2, "\(seconds)")
    }
}

@MainActor
struct ASSTests {
    private let source = """
    [Script Info]
    ScriptType: v4.00+

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:05.00,0:00:06.00,Default,,0,0,0,,둘째, 쉼표
    Comment: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,메모
    Dialogue: 0,0:00:01.00,0:00:09.00,Sign,,0,0,0,,{\\pos(1,2)}간판
    Dialogue: 0,0:00:02.00,0:00:03.00,Default,,0,0,0,,{\\i1}첫째{\\i0}\\N다음

    """.replacingOccurrences(of: "\n", with: "\r\n")

    private func cues(_ source: String) -> [SubtitleCue] { SubtitleCue.parse(source, extension: "ass") }

    @Test func readsDialogueByStartTime() {
        let cues = cues(source)
        #expect(cues.map(\.start) == [1000, 2000, 5000])
        #expect(cues.map(\.text) == ["간판", "첫째\n다음", "둘째, 쉼표"])
        #expect(cues[1].markup == "{\\i1}첫째{\\i0}\n다음")
    }

    /// 고친 칸만 바꾼다
    @Test func editsOnlyTheField() {
        let cue = cues(source)[1]
        let retimed = SubtitleCue.retime(source, extension: "ass", cue: cue, start: 2004, end: 4126, in: cues(source))
        #expect(retimed == source.replacingOccurrences(of: "0:00:02.00,0:00:03.00", with: "0:00:02.00,0:00:04.13"))
        let retexted = SubtitleCue.retext(source, extension: "ass", cue: cue, text: "가\n\n나")
        #expect(retexted == source.replacingOccurrences(of: "{\\i1}첫째{\\i0}\\N다음", with: "가\\N\\N나"))
    }

    /// 윗줄은 겹쳐 옮길 수 있고, 겹쳐 넣을 수 있다
    @Test func allowsOverlap() {
        let cues = cues(source)
        let lanes = SubtitleLanes(cues)
        #expect(lanes.lane(of: cues[1].id) == 1 && lanes.blockers(of: cues[1], in: cues, lifted: false).isEmpty)
        #expect(SubtitleCue.newEnd(at: 2500, duration: 2000, in: cues) == 4500)
    }

    @Test func insertsDeletesAndMerges() {
        let added = SubtitleCue.insert(source, extension: "ass", start: 3000, end: 4000, text: "새 줄", language: "")
        #expect(added.contains("Dialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,새 줄\r\n"))
        #expect(cues(added).count == 4)
        let new = cues(added).first { $0.start == 3000 }!
        #expect(SubtitleCue.delete(added, extension: "ass", cue: new) == source)
        let merged = SubtitleCue.merge(source, extension: "ass", first: cues(source)[1], second: cues(source)[2])
        #expect(cues(merged).map(\.end) == [9000, 6000])
        #expect(cues(merged)[1].markup == "{\\i1}첫째{\\i0}\n다음\n둘째, 쉼표")
    }

    /// 겹친 줄은 글자만 바꾼다
    @Test func swapsOnlyTextWhenOverlapping() {
        let cues = cues(source)
        let swapped = self.cues(SubtitleCue.swap(source, extension: "ass", first: cues[0], second: cues[1]))
        #expect(swapped.map(\.start) == [1000, 2000, 5000])
        #expect(swapped[0].markup == cues[1].markup && swapped[1].markup == cues[0].markup)
    }
}

@MainActor
struct DeletionsTests {
    /// 지운 자리는 뒤에 남은 줄 앞, 없으면 끝
    @Test func marksWhereLinesWereDeleted() {
        let cues = SubtitleCue.parse(
            "00:00:01,000 --> 00:00:02,000\na\n\n00:00:03,000 --> 00:00:04,000\nb\n\n00:00:05,000 --> 00:00:06,000\nc",
            extension: "srt")
        #expect(Deletions(cues, pairs: [0: 0, 2: 1]).before == [1])
        #expect(Deletions(cues, pairs: [2: 0]).before == [0])
        #expect(Deletions(cues, pairs: [0: 0]).atEnd == [""])
        #expect(Deletions(cues, pairs: [0: 0, 1: 1, 2: 2]) == Deletions())
    }
}
