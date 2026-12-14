import AVFoundation
import Foundation
import Testing
@testable import WES

@MainActor
struct WaveformTests {
    /// mono 는 위만, stereo 는 둘, 5.1 은 L·R 로 합친다
    @Test(.enabled(if: MediaConverter.findTools() != nil), arguments: [(1, false), (2, true), (6, true)])
    func readsPeaks(channels: Int, isStereo: Bool) async throws {
        let tools = try #require(MediaConverter.findTools())
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let layout = ["", "mono", "stereo", "", "", "", "5.1"][channels]
        let tones = Array(repeating: "0.5*sin(440*2*PI*t)", count: channels).joined(separator: "|")
        try await MediaConverter.run(tools.ffmpeg, [
            "-f", "lavfi", "-i", "aevalsrc=\(tones):c=\(layout):s=48000:d=2",
            "-c:a", "aac", url.path(percentEncoded: false),
        ])
        let chunk = await Waveform.read(url, chunk: 0)
        #expect((195...210).contains(chunk.left.count))
        #expect(chunk.right.count == (isStereo ? chunk.left.count : 0))
        #expect(chunk.left[100] > 0.2)
        #expect(await Waveform.read(url, chunk: 1).left.isEmpty)
        var waveform = Waveform()
        #expect(waveform.peak(from: 100, to: 101, isRight: false) == nil)
        waveform.chunks[0] = chunk
        #expect(waveform.peak(from: 100, to: 101, isRight: false) == chunk.left[100])
    }

    /// 중간 조각도 그 시각부터 채운다
    @Test(.enabled(if: MediaConverter.findTools() != nil))
    func readsLaterChunk() async throws {
        let tools = try #require(MediaConverter.findTools())
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        // 20초부터 소리가 난다
        try await MediaConverter.run(tools.ffmpeg, [
            "-f", "lavfi", "-i", "aevalsrc=0.5*sin(440*2*PI*t)*gte(t\\,20):s=48000:d=30",
            "-c:a", "aac", url.path(percentEncoded: false),
        ])
        let chunk = await Waveform.read(url, chunk: 1)
        #expect((1490...1500).contains(chunk.left.count))
        #expect(chunk.left[400] < 0.05 && chunk.left[600] > 0.2)
    }

    /// 활성 영상은 끝까지 읽고, 다른 영상으로 가도 남기며, 탭을 닫으면 버린다
    @Test(.enabled(if: MediaConverter.findTools() != nil))
    func keepsWaveformUntilDiscarded() async throws {
        let tools = try #require(MediaConverter.findTools())
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try await MediaConverter.run(tools.ffmpeg, [
            "-f", "lavfi", "-i", "aevalsrc=0.5*sin(440*2*PI*t):s=48000:d=70",
            "-c:a", "aac", url.path(percentEncoded: false),
        ])
        let playback = Playback(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        playback.load(url)
        // 길이를 알게 되면 refresh 가 이어서 읽는다
        for _ in 0..<200 where playback.waveform.chunks.count < 5 {
            try await Task.sleep(for: .milliseconds(50))
            playback.refresh()
        }
        #expect(playback.waveform.chunks.keys.sorted() == [0, 1, 2, 3, 4])
        playback.load(nil)
        #expect(playback.waveform.chunks.isEmpty)
        playback.readsWaveform = false
        playback.load(url)
        #expect(playback.waveform.chunks.count == 5)
        playback.discardWaveform(of: url)
        #expect(playback.waveform.chunks.isEmpty)
    }

    /// 배속은 영상을 바꾸면 1 로. Fit 이 아니면 원본 기준 크기
    @Test func resetsSpeedAndScalesVideo() throws {
        let playback = Playback(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        playback.speed = 1.5
        #expect(playback.player.defaultRate == 1.5)
        playback.load(nil)
        #expect(playback.speed == 1 && playback.player.defaultRate == 1)
        let original = CGSize(width: 1920, height: 1080)
        #expect(VideoSize.scaled(original, percent: VideoSize.fit) == nil)
        #expect(VideoSize.scaled(original, percent: 25) == CGSize(width: 480, height: 270))
    }

    @Test func snapsToMarker() throws {
        let playback = Playback(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        #expect(playback.snapped(10, within: 1) == 10)
        playback.marker = 10.5
        #expect(playback.snapped(10, within: 1) == 10.5)
        #expect(playback.snapped(12, within: 1) == 12)
    }
}

@MainActor
struct SubtitleLanesTests {
    /// 먼저 시작한 자막이 아래, 겹치는 자막은 비어 있는 가장 아래 줄
    @Test func stacksOverlappingCues() {
        let cue = { (id: Int, start: Int, end: Int?) in
            SubtitleCue(id: id, start: start, end: end, text: "", markup: "")
        }
        let lanes = SubtitleLanes([cue(0, 0, 9000), cue(1, 1000, 2000), cue(2, 1500, 3000), cue(3, 2000, nil)])
        #expect((0..<4).map(lanes.lane(of:)) == [0, 1, 2, 1])
        #expect(lanes.count == 3 && lanes.rows(maximum: 5) == 3)
        #expect(lanes.overlaps.map(\.start) == [1000, 1500, 2000])
        #expect(SubtitleLanes([cue(0, 0, 1000), cue(1, 1000, 2000)]).count == 1)
        let eight = SubtitleLanes((0..<8).map { cue($0, 0, 1000) })
        #expect(eight.rows(maximum: 5) == 5 && eight.rows(maximum: 10) == 8)
        #expect(SubtitleLanes().rows(maximum: 5) == 2)
        // 끄는 막대는 겹치면 위로, 풀리면 아래로
        let pair = [cue(0, 0, 1000), cue(1, 2000, 3000)]
        #expect(SubtitleLanes(pair).freeLane(for: 1, start: 500, end: 1500, in: pair) == 1)
        #expect(SubtitleLanes(pair).freeLane(for: 1, start: 1000, end: 2000, in: pair) == 0)
    }
}
