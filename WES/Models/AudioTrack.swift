import AVFoundation

/// 영상의 오디오 트랙 하나. 지원하지 않는 것도 목록에는 보인다
nonisolated struct AudioTrack: Identifiable, Equatable {
    /// 파일 안의 트랙 번호
    let id: Int
    var language: String?
    var codec: String
    var channels: Int
    var isPlayable: Bool

    /// 닫힌 드롭다운: `ko 2ch`
    func shortLabel(number: Int) -> String {
        "\(MediaConverter.languageCode(language) ?? "Track \(number)") \(channels)ch"
    }

    /// 목록: `1 · Korean · AAC · 2ch`
    func label(number: Int) -> String {
        let text = ["\(number)", MediaConverter.languageName(MediaConverter.languageCode(language)),
                    codec.uppercased(), "\(channels)ch"].joined(separator: " · ")
        return isPlayable ? text : "\(text) (not supported)"
    }

    /// 처음 고를 트랙: 재생되는 것 중 시스템 언어, 없으면 첫 트랙
    static func preferred(_ tracks: [AudioTrack], language: String? = Locale.preferredLanguages.first) -> Int? {
        let playable = tracks.filter(\.isPlayable)
        let code = language.flatMap { Locale.Language(identifier: $0).languageCode?.identifier }
        let match = playable.first { code != nil && MediaConverter.languageCode($0.language) == code }
        return (match ?? playable.first)?.id
    }

    /// AVFoundation 이 아는 트랙
    static func load(_ asset: AVAsset) async -> [AudioTrack] {
        var result: [AudioTrack] = []
        for track in (try? await asset.loadTracks(withMediaType: .audio)) ?? [] {
            let format = try? await track.load(.formatDescriptions).first
            let code = format.map { fourCharacters($0.mediaSubType.rawValue) } ?? "unknown"
            result.append(AudioTrack(
                id: Int(track.trackID),
                language: try? await track.load(.languageCode),
                codec: ["mp4a": "aac", "ac-3": "ac3", "ec-3": "eac3"][code] ?? code,
                channels: Int(format?.audioStreamBasicDescription?.mChannelsPerFrame ?? 0),
                isPlayable: (try? await track.load(.isDecodable)) == true))
        }
        return result
    }

    /// AVFoundation 은 모르는 코덱(DTS 등)의 트랙을 알려주지 않는다. ffprobe 의 목록에 맞춰 채운다.
    /// 번호가 맞지 않는 형식이면 아는 것만
    static func merged(_ found: [AudioTrack], probed: [MediaConverter.Track]) -> [AudioTrack] {
        let ids = probed.compactMap(\.trackID)
        guard !probed.isEmpty, ids.count == probed.count,
              Set(found.map(\.id)).isSubset(of: Set(ids)) else { return found }
        return probed.map { stream in
            let match = found.first { $0.id == stream.trackID }
            return AudioTrack(id: stream.trackID ?? 0, language: stream.language ?? match?.language,
                              codec: stream.codec, channels: stream.channels,
                              isPlayable: match?.isPlayable ?? false)
        }
    }

    static func fourCharacters(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "unknown"
    }
}
