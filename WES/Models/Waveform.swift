import AVFoundation

/// 소리의 크기를 1초에 100칸으로 줄인 것. 긴 영상을 다 읽지 않고 보는 곳 주변만 조각으로 읽는다
nonisolated struct Waveform: Sendable {
    static let peaksPerSecond = 100
    static let chunkSeconds = 15

    /// mono 는 right 가 비어 있다
    struct Chunk: Sendable {
        var left: [Float] = []
        var right: [Float] = []
        /// 읽어 넣은 때 (서서히 나타나게). CACurrentMediaTime
        var readAt: Double = 0
    }

    var chunks: [Int: Chunk] = [:]

    /// from 번째 칸부터 to 번째 칸 앞까지에서 가장 큰 값. 아직 읽지 않았으면 nil
    func peak(from: Int, to: Int, isRight: Bool) -> Float? {
        let size = Self.chunkSeconds * Self.peaksPerSecond
        var result: Float?
        for index in from..<max(to, from + 1) where index >= 0 {
            guard let chunk = chunks[index / size] else { continue }
            let peaks = isRight ? chunk.right : chunk.left
            if index % size < peaks.count { result = max(result ?? 0, peaks[index % size]) }
        }
        return result
    }

    /// 고른 소리 트랙(없으면 첫 트랙)의 index 번째 조각. 3채널 이상은 L·R 로 합친다. 소리가 없거나 끝을 넘으면 빈 조각
    @concurrent static func read(_ url: URL, chunk index: Int, track id: Int? = nil) async -> Chunk {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = tracks.first(where: { Int($0.trackID) == id }) ?? tracks.first,
              let formats = try? await track.load(.formatDescriptions),
              let description = formats.first?.audioStreamBasicDescription,
              let reader = try? AVAssetReader(asset: asset) else { return Chunk() }
        let channels = min(Int(description.mChannelsPerFrame), 2)
        guard channels > 0 else { return Chunk() }
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = channels == 2 ? kAudioChannelLayoutTag_Stereo : kAudioChannelLayoutTag_Mono
        let rate = 8000
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        let start = Double(index * chunkSeconds)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       duration: CMTime(seconds: Double(chunkSeconds), preferredTimescale: 600))
        let provider = reader.outputProvider(for: output)
        guard (try? reader.start()) != nil else { return Chunk() }
        let bucket = rate / peaksPerSecond
        var left = [Float](repeating: 0, count: chunkSeconds * peaksPerSecond)
        var right = channels == 2 ? left : []
        var frame: Int?
        var end = 0
        while let ready = try? await provider.next() {
            if Task.isCancelled { reader.cancelReading(); break }
            // 버퍼는 밖으로 내보낼 수 없어 안에서 복사한다
            let (copied, time) = ready.withUnsafeSampleBuffer {
                (try? $0.dataBuffer?.dataBytes(), $0.presentationTimeStamp)
            }
            guard let data = copied else { continue }
            // 첫 조각의 시각에 맞춰 넣는다
            var position = frame ?? Int(((time.seconds - start) * Double(rate)).rounded())
            data.withUnsafeBytes { bytes in
                let samples = bytes.bindMemory(to: Float.self)
                var offset = 0
                while offset + channels <= samples.count {
                    let column = position / bucket
                    if position >= 0, column < left.count {
                        left[column] = max(left[column], abs(samples[offset]))
                        if channels == 2 { right[column] = max(right[column], abs(samples[offset + 1])) }
                        end = column + 1
                    }
                    offset += channels
                    position += 1
                }
            }
            frame = position
        }
        return Chunk(left: Array(left.prefix(end)), right: Array(right.prefix(end)))
    }
}
