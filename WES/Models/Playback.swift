import AVFoundation
import Observation

/// 영상 재생 상태와 조작. 재생은 늘 사용자가 시작한다
@Observable
final class Playback {
    static let seekStep: Double = 10
    static let volumeStep: Double = 0.1
    static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]
    private static let volumeKey = "playback.volume"
    private static let mutedKey = "playback.muted"

    @ObservationIgnored let player = AVPlayer()
    /// 영상 없이 시간만 흐른다 (빈 탭)
    private(set) var isVirtual = false
    /// 가상 재생에서 currentTime 을 마지막으로 맞춘 시각
    @ObservationIgnored private var virtualAnchor = (time: 0.0, at: CACurrentMediaTime())
    private(set) var isPlaying = false
    var currentTime: Double = 0
    private(set) var duration: Double = 0
    /// 위치 막대를 끄는 중에는 재생 위치를 따라가지 않는다
    var isScrubbing = false
    /// 끌기 전에 재생 중이었으면 놓을 때 이어서 재생한다
    @ObservationIgnored private var resumesAfterScrub = false
    @ObservationIgnored private var isPreviewing = false
    var volume: Double {
        didSet {
            player.volume = Float(volume)
            defaults.set(volume, forKey: Self.volumeKey)
        }
    }
    var isMuted: Bool {
        didSet {
            player.isMuted = isMuted
            defaults.set(isMuted, forKey: Self.mutedKey)
        }
    }
    /// 설정 창에서 정한 배속
    @ObservationIgnored var defaultSpeed: Double = 1
    /// 배속. 다른 영상을 열면 기본값으로 돌아간다. 음높이는 유지
    var speed: Double = 1 {
        didSet {
            // 지금까지는 앞 배속으로 셈한다
            if isVirtual, isPlaying { anchor(at: elapsed(speed: oldValue)) }
            player.defaultRate = Float(speed)
            if player.rate != 0 { player.rate = Float(speed) }
        }
    }
    /// 영상 원본 크기 (화면에 보이는 방향)
    private(set) var videoSize: CGSize?
    private(set) var frameRate: Double?
    /// 직접 찍은 시작 마커. 자동 마커를 쓰는 동안은 남겨 두고 쓰지 않는다
    var marker: Double? {
        didSet { if marker != oldValue { markersChanged() } }
    }
    /// 직접 찍은 끝 마커. 시작 마커 뒤에 있으면 구간이 된다
    var endMarker: Double? {
        didSet { if endMarker != oldValue { markersChanged() } }
    }
    /// 선택한 자막 앞의 자동 마커
    var autoMarker: Double?
    var usesAutoMarker = false {
        didSet { if usesAutoMarker != oldValue { watchEnd() } }
    }
    /// 있으면 재생은 늘 여기서 시작한다
    var activeMarker: Double? { usesAutoMarker ? autoMarker : marker }
    /// 두 마커가 다 있고 순서가 맞을 때
    var markerRange: ClosedRange<Double>? {
        guard let marker, let endMarker, marker < endMarker else { return nil }
        return marker...endMarker
    }
    /// 시간 조정 대상. 마커가 하나면 그쪽만 막는다(끝 마커가 없으면 upperBound 는 무한대)
    var targetSpan: ClosedRange<Double>? {
        guard marker != nil || endMarker != nil else { return nil }
        let lower = marker ?? 0, upper = endMarker ?? .infinity
        return lower < upper ? lower...upper : nil
    }
    /// 끝 마커에서 멈추려고 지켜보는 중
    @ObservationIgnored private var endTask: Task<Void, Never>?
    /// 읽은 파형. 영상 탭을 닫을 때까지 둔다
    private var waveforms: [URL: Waveform] = [:]
    /// 지금 영상의 파형
    var waveform: Waveform { url.flatMap { waveforms[$0] } ?? Waveform() }
    /// 파형 보기를 끄면 읽지 않는다
    var readsWaveform = true {
        didSet {
            if readsWaveform { loadWaveform() } else { stopWaveform() }
        }
    }
    /// 파형에 보이는 길이(초). 이만큼의 조각을 읽는다
    @ObservationIgnored var waveformSeconds = 10
    @ObservationIgnored private var waveformTask: Task<Void, Never>?
    private var url: URL?
    /// 그림을 보여줄 수 없는 영상의 코덱. 재생되면 nil
    private(set) var unplayableCodec: String?
    /// 소리를 낼 수 없는 이유 (없음·지원 안 함). 소리가 나면 nil
    private(set) var audioProblem: String?
    private(set) var audioTracks: [AudioTrack] = []
    private(set) var audioTrack: Int?
    /// 보이는 곳의 파형을 마지막으로 읽은 때
    private(set) var shownChunkReadAt: Double = 0
    /// 영상마다 고른 트랙. 탭을 닫으면 버린다
    @ObservationIgnored private var audioSelections: [URL: Int] = [:]
    /// 옮기는 중에는 플레이어가 이전 위치를 알려줄 수 있다
    @ObservationIgnored private var pendingSeeks = 0
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        volume = defaults.object(forKey: Self.volumeKey) as? Double ?? 1
        isMuted = defaults.bool(forKey: Self.mutedKey)
        player.volume = Float(volume)
        player.isMuted = isMuted
        // 오디오 트랙은 시스템 언어가 아니라 여기서 고른다
        player.appliesMediaSelectionCriteriaAutomatically = false
    }

    var hasItem: Bool { isVirtual || player.currentItem != nil }

    /// 지금 위치. 재생 중에는 플레이어에서 바로 읽어 자막과 파형이 밀리지 않게 한다
    var position: Double {
        guard isPlaying, !isScrubbing, pendingSeeks == 0 else { return currentTime }
        if isVirtual { return elapsed(speed: speed) }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : currentTime
    }

    /// nil 이면 비운다. 앞 영상이 재생 중이어도 새 영상은 멈춘 채 연다
    func load(_ url: URL?) {
        player.pause()
        isVirtual = false
        player.replaceCurrentItem(with: url.map {
            let item = AVPlayerItem(url: $0)
            item.audioTimePitchAlgorithm = .timeDomain
            return item
        })
        speed = defaultSpeed
        videoSize = nil
        frameRate = nil
        unplayableCodec = nil
        audioProblem = nil
        audioTracks = []
        audioTrack = nil
        isPlaying = false
        isScrubbing = false
        currentTime = 0
        duration = 0
        marker = nil
        endMarker = nil
        stopWaveform()
        self.url = url
        loadWaveform()
        guard let item = player.currentItem else { return }
        Task { await checkSupport(of: item) }
        Task {
            guard let track = try? await item.asset.loadTracks(withMediaType: .video).first,
                  let (natural, transform, rate) = try? await track.load(
                    .naturalSize, .preferredTransform, .nominalFrameRate),
                  player.currentItem === item else { return }
            let turned = natural.applying(transform)
            videoSize = CGSize(width: abs(turned.width), height: abs(turned.height))
            if rate > 0 { frameRate = Double(rate) }
        }
        Task {
            guard let time = try? await item.asset.load(.duration), time.isNumeric,
                  player.currentItem === item else { return }
            duration = time.seconds
        }
    }

    /// 상태 표시줄에 알릴 문제. 없으면 nil
    var mediaWarning: String? {
        let warnings = [unplayableCodec.map { "Video not supported (\($0))" }, audioProblem].compactMap { $0 }
        return warnings.isEmpty ? nil : warnings.joined(separator: " · ")
    }

    /// 그림·소리를 AVFoundation 이 낼 수 있는지 보고 오디오 트랙을 고른다
    private func checkSupport(of item: AVPlayerItem) async {
        guard let url = (item.asset as? AVURLAsset)?.url else { return }
        let video = await Self.support(of: item.asset, .video)
        let found = await AudioTrack.load(item.asset)
        guard player.currentItem === item else { return }
        // 파형과 소리가 같은 트랙이 되게 바로 고른다. 탭에서 고른 것, 없으면 시스템 언어의 트랙
        let playable = found.filter(\.isPlayable).map(\.id)
        let saved = audioSelections[url].flatMap { playable.contains($0) ? $0 : nil }
        if let choice = saved ?? AudioTrack.preferred(found) {
            await use(audio: choice, of: item, reading: audioSelections[url] ?? found.first?.id)
        }
        // AVFoundation 이 모르는 코덱(DTS 등)의 트랙은 ffprobe 에 묻는다
        var probed: MediaConverter.Info?
        if let tools = MediaConverter.findTools() {
            probed = try? await MediaConverter.probe(url, tools: tools)
        }
        guard player.currentItem === item else { return }
        switch video {
        case .playable: break
        case .unsupported(let codec): unplayableCodec = codec
        case .missing: unplayableCodec = probed?.video?.codec
        }
        audioTracks = AudioTrack.merged(found, probed: probed?.audio ?? [])
        if playable.isEmpty {
            audioProblem = audioTracks.first.map { "Audio not supported (\($0.codec))" } ?? "No audio"
        }
    }

    func selectAudio(_ id: Int) {
        guard let item = player.currentItem, id != audioTrack,
              audioTracks.contains(where: { $0.id == id && $0.isPlayable }) else { return }
        Task { await use(audio: id, of: item, reading: audioTrack) }
    }

    /// 고른 트랙만 들리게 하고, reading 과 다르면 파형을 다시 읽는다
    private func use(audio id: Int, of item: AVPlayerItem, reading: Int?) async {
        let group = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        let tracks = (try? await item.asset.loadTracks(withMediaType: .audio)) ?? []
        guard player.currentItem === item, let url else { return }
        let option = group?.options.first {
            ($0.propertyList() as? [String: Any])?["MediaSelectionOptionsPersistentID"] as? Int == id
        }
        if let group, let option {
            item.select(option, in: group)
        } else {
            // 묶여 있지 않은 트랙은 모두 함께 들리므로 나머지를 끈다
            let mix = AVMutableAudioMix()
            mix.inputParameters = tracks.map {
                let parameters = AVMutableAudioMixInputParameters(track: $0)
                parameters.setVolume(Int($0.trackID) == id ? 1 : 0, at: .zero)
                return parameters
            }
            item.audioMix = mix
        }
        audioTrack = id
        audioSelections[url] = id
        if reading != id {
            stopWaveform()
            waveforms[url] = nil
            loadWaveform()
        }
    }

    private enum Support: Equatable {
        case playable
        case unsupported(codec: String)
        case missing
    }

    private static func support(of asset: AVAsset, _ type: AVMediaType) async -> Support {
        let tracks = (try? await asset.loadTracks(withMediaType: type)) ?? []
        guard let first = tracks.first else { return .missing }
        for track in tracks where (try? await track.load(.isDecodable)) == true {
            return .playable
        }
        let format = try? await first.load(.formatDescriptions).first
        return .unsupported(codec: format.map { AudioTrack.fourCharacters($0.mediaSubType.rawValue) } ?? "unknown")
    }

    /// 영상 없이 시간만 흐르는 상태. 길이는 setVirtualDuration 으로 정한다
    func loadVirtual(isPortrait: Bool) {
        load(nil)
        isVirtual = true
        setPortrait(isPortrait)
    }

    func setPortrait(_ isPortrait: Bool) {
        guard isVirtual else { return }
        videoSize = isPortrait ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080)
    }

    func setVirtualDuration(_ seconds: Double) {
        guard isVirtual else { return }
        duration = seconds
        if currentTime > seconds { seek(to: seconds) }
    }

    private func elapsed(speed: Double) -> Double {
        min(virtualAnchor.time + (CACurrentMediaTime() - virtualAnchor.at) * speed, duration)
    }

    private func anchor(at time: Double) {
        currentTime = time
        virtualAnchor = (time, CACurrentMediaTime())
    }

    /// position 이 가운데일 때 파형에 보이는 조각들
    private func visibleChunks(at position: Double) -> ClosedRange<Int> {
        let half = Double(waveformSeconds) / 2
        let length = Double(Waveform.chunkSeconds)
        return Int(max(position - half, 0) / length)...Int((position + half) / length)
    }

    /// position 이 가운데일 때 보이는 구간 중 아직 읽지 않은 곳(초). 빈 영상 탭은 읽을 것이 없다
    func unreadWaveform(at position: Double) -> [ClosedRange<Double>] {
        guard url != nil else { return [] }
        let length = Double(Waveform.chunkSeconds)
        let end = duration > 0 ? duration : .infinity
        return visibleChunks(at: position).compactMap { index in
            let start = Double(index) * length
            return waveform.chunks[index] == nil && start < end ? start...min(start + length, end) : nil
        }
    }

    /// 파일 전체에서 읽은 비율. 읽는 중이 아니면 nil
    var waveformProgress: Double? {
        guard readsWaveform, url != nil, duration > 0 else { return nil }
        let count = Int((duration / Double(Waveform.chunkSeconds)).rounded(.up))
        let read = waveform.chunks.keys.count { $0 < count }
        return read < count ? Double(read) / Double(count) : nil
    }

    /// 다음에 읽을 조각. 보이는 구간(지금 위치부터), 그 뒤로 끝까지, 남은 앞부분 순
    private var nextChunk: Int? {
        let now = Int(currentTime / Double(Waveform.chunkSeconds))
        let visible = visibleChunks(at: currentTime)
        // 길이를 아직 모르면 보이는 구간 다음 하나까지만
        let count = duration > 0
            ? Int((duration / Double(Waveform.chunkSeconds)).rounded(.up)) : visible.upperBound + 2
        let first = [now] + visible.sorted { abs($0 - now) < abs($1 - now) }
        let after = Array(stride(from: visible.upperBound + 1, to: count, by: 1))
        let before = Array(stride(from: visible.lowerBound - 1, through: 0, by: -1))
        let read = waveform.chunks
        return (first + after + before).first { read[$0] == nil }
    }

    /// 지금 영상의 파형을 한 조각씩 끝까지 읽는다
    private func loadWaveform() {
        guard readsWaveform, waveformTask == nil, let url, let index = nextChunk else { return }
        let track = audioSelections[url]
        waveformTask = Task { [weak self] in
            var chunk = await Waveform.read(url, chunk: index, track: track)
            // 그사이 영상을 바꿨으면 버린다
            guard let self, !Task.isCancelled else { return }
            chunk.readAt = CACurrentMediaTime()
            waveforms[url, default: Waveform()].chunks[index] = chunk
            // 안 보이는 곳을 읽을 때는 화면을 다시 그리지 않는다
            if visibleChunks(at: currentTime).contains(index) { shownChunkReadAt = chunk.readAt }
            waveformTask = nil
            loadWaveform()
        }
    }

    private func stopWaveform() {
        waveformTask?.cancel()
        waveformTask = nil
    }

    /// 닫은 영상의 파형을 버린다
    func discardWaveform(of url: URL) {
        waveforms[url] = nil
        audioSelections[url] = nil
    }

    /// 재생 중인 파일의 이름이 바뀌면 새 이름으로 다시 읽는다. 재생은 그대로 둔다
    func renamed(to url: URL) {
        guard let old = self.url else { return }
        audioSelections[url] = audioSelections[old]
        stopWaveform()
        self.url = url
        loadWaveform()
    }

    /// 위치 막대를 끌 때 마커 가까이면 마커에 붙는다
    func snapped(_ seconds: Double, within tolerance: Double) -> Double {
        let markers = (usesAutoMarker ? [autoMarker] : [marker, endMarker]).compactMap { $0 }
        let near = markers.filter { abs(seconds - $0) <= tolerance }
        return near.min { abs(seconds - $0) < abs(seconds - $1) } ?? seconds
    }

    /// 마커를 찍거나 옮긴다. 다른 마커를 지나면 시작과 끝을 서로 바꾼다. 놓은 것이 끝 마커가 됐으면 true
    @discardableResult
    func placeMarker(_ time: Double, isEnd: Bool) -> Bool {
        if isEnd {
            if let other = marker, other > time {
                marker = time
                endMarker = other
                return false
            }
            endMarker = time
        } else {
            if let other = endMarker, other < time {
                endMarker = time
                marker = other
                return true
            }
            marker = time
        }
        return isEnd
    }

    /// 재생 중에 마커를 지난 곳에 놓으면 그 자리에서 멈춘다
    private func markersChanged() {
        if isPlaying, !usesAutoMarker, let range = markerRange, position >= range.upperBound {
            pause()
        } else {
            watchEnd()
        }
    }

    private func pause() {
        if isVirtual {
            currentTime = position
        } else {
            player.pause()
            // 바로 읽는다. 마지막 갱신(0.2초 간격) 위치로 그리면 파형이 뒤로 갔다가 돌아온다
            let seconds = player.currentTime().seconds
            if pendingSeeks == 0, seconds.isFinite { currentTime = seconds }
        }
        isPlaying = false
        watchEnd()
    }

    /// 끝 마커에 닿으면 멈춘다. 이미 지난 뒤(건너뛴 경우)면 그대로 재생한다
    private func watchEnd() {
        endTask?.cancel()
        endTask = nil
        guard isPlaying, !usesAutoMarker, let end = markerRange?.upperBound, position < end else { return }
        endTask = Task { [weak self] in
            while !Task.isCancelled, let self, isPlaying {
                let left = end - position
                guard left > 0 else {
                    pause()
                    seek(to: end)
                    return
                }
                try? await Task.sleep(for: .seconds(min(max(left / speed, 0.005), 0.1)))
            }
        }
    }

    func togglePlay() {
        guard hasItem else { return }
        if isPlaying {
            pause()
        } else {
            // 마커가 있으면 마커부터, 끝까지 재생했으면 처음부터
            if let marker = activeMarker {
                seek(to: marker)
            } else if duration > 0, currentTime >= duration - 0.1 {
                seek(to: 0)
            }
            resume()
        }
    }

    private func resume() {
        if isVirtual { anchor(at: currentTime) } else { player.play() }
        isPlaying = true
        watchEnd()
    }

    /// 재생 막대 끌기 시작. 끄는 동안은 멈추고 화면만 따라온다
    func beginScrub() {
        let target = currentTime
        isScrubbing = true
        resumesAfterScrub = isPlaying
        if isPlaying { pause() }
        currentTime = target
    }

    func scrub(to seconds: Double) {
        currentTime = seconds
        loadWaveform()
        // 앞의 이동이 끝난 뒤에 가장 최근 위치로 간다. 끄는 대로 모두 요청하면 화면이 멈춰 보인다
        guard isScrubbing, !isVirtual, !isPreviewing else { return }
        isPreviewing = true
        Task {
            var shown: Double?
            while isScrubbing, shown != currentTime {
                shown = currentTime
                // 가까운 키프레임이라 빠르다. 놓을 때 정확히 맞춘다
                await player.seek(to: CMTime(seconds: currentTime, preferredTimescale: 60000))
            }
            isPreviewing = false
        }
    }

    /// 놓은 곳으로 정확히 옮긴다. 마커가 있어도 놓은 곳부터 이어서 재생한다
    func endScrub() {
        isScrubbing = false
        seek(to: currentTime)
        if resumesAfterScrub { resume() }
        resumesAfterScrub = false
    }

    func seek(to seconds: Double) {
        if isVirtual {
            anchor(at: min(max(seconds, 0), duration))
            watchEnd()
            return
        }
        currentTime = seconds
        loadWaveform()
        let time = CMTime(seconds: seconds, preferredTimescale: 60000)
        pendingSeeks += 1
        watchEnd()
        Task {
            await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            pendingSeeks -= 1
        }
    }

    func seek(forward: Bool) {
        let step = forward ? Self.seekStep : -Self.seekStep
        seek(to: min(max(currentTime + step, 0), max(duration - 0.1, 0)))
    }

    /// 음소거 상태에서 올리면 음소거를 푼다
    func changeVolume(up: Bool) {
        let next = ((volume + (up ? Self.volumeStep : -Self.volumeStep)) * 10).rounded() / 10
        volume = min(max(next, 0), 1)
        if up, isMuted { isMuted = false }
    }

    /// 영상 길이 안으로
    func clamped(_ seconds: Double) -> Double {
        min(max(seconds, 0), duration > 0 ? duration : .greatestFiniteMagnitude)
    }

    /// 재생 위치와 상태를 플레이어에서 읽어 온다 (영상 칸이 주기적으로 부른다)
    func refresh() {
        guard hasItem, !isScrubbing else { return }
        if isVirtual {
            guard isPlaying else { return }
            currentTime = position
            if currentTime >= duration { isPlaying = false }
            return
        }
        let seconds = player.currentTime().seconds
        if pendingSeeks == 0 { currentTime = seconds.isFinite ? seconds : 0 }
        isPlaying = player.timeControlStatus != .paused
        loadWaveform()
    }
}
