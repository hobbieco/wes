import AppKit
import SwiftUI

/// 재생할 수 없는 영상 대신 보여주는 변환·추출 화면
struct ConversionView: View {
    @Bindable var conversion: Conversion
    @Environment(AppModel.self) private var model

    private static let installCommand = "brew install ffmpeg"

    var body: some View {
        // 목록을 다시 읽으면 "Already exists" 표시도 새로 그린다
        let _ = model.folder.items.count
        // 실행 줄과 옵션은 고정하고 자막 목록만 스크롤한다
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("macOS can’t play this format directly")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if conversion.info != nil {
                    scriptButtons
                }
                if isRunning {
                    Button("Cancel") { conversion.cancel() }
                } else if conversion.info != nil {
                    Button("Convert or Extract Subtitle Run") {
                        if let batch = conversion.batch { batch.start() } else { conversion.start() }
                    }
                    .disabled(!(conversion.batch?.canStart ?? conversion.canStart))
                    .fixedSize()
                }
            }
            if let info = conversion.info {
                if let batch = conversion.batch {
                    batchStatus(batch)
                } else {
                    status(conversion)
                    message
                }
                if conversion.folderCount > 1 {
                    Toggle("All mkv in this folder (\(conversion.folderCount))", isOn: Binding {
                        conversion.batch != nil
                    } set: {
                        conversion.setBatch($0)
                    })
                    .disabled(isRunning)
                }
                if let batch = conversion.batch {
                    batchOptions(batch)
                } else {
                    options(info)
                        .disabled(conversion.isRunning)
                    list {
                        section("Subtitles") {
                            if info.subtitles.isEmpty {
                                Text("No embedded subtitles").foregroundStyle(.secondary)
                            }
                            ForEach(info.subtitles.sorted { .init($0) < MediaConverter.SubtitleKind($1) },
                                    id: \.index) { track in
                                subtitleRow(track)
                            }
                        }
                        section("Audio") {
                            Text(MediaConverter.audioSummary(info.audio))
                        }
                    }
                }
            } else {
                if conversion.tools == nil {
                    guide
                } else if conversion.message == nil {
                    ProgressView("Reading file…")
                }
                message
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: conversion.source) { await conversion.load() }
    }

    /// 실행하지 않고 ffmpeg 명령만 내보낸다. 내용은 화면에 보여주지 않는다
    @ViewBuilder
    private var scriptButtons: some View {
        let command = conversion.batch.map(\.command) ?? conversion.command
        Group {
            Button("Copy Command") {
                if let command { model.copyCommand(command) }
            }
            Button("Save Script…") {
                if let command { model.saveScript(command, for: conversion) }
            }
        }
        .disabled(command == nil || isRunning)
        .fixedSize()
    }

    private var isRunning: Bool { conversion.isRunning || conversion.batch?.isRunning == true }

    /// 자막·오디오 목록만 스크롤한다
    private func list(@ViewBuilder _ rows: () -> some View) -> some View {
        let rows = rows()
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) { rows }
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(isRunning)
        }
    }

    @ViewBuilder
    private var message: some View {
        if let message = conversion.message {
            Text(message)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    /// 실행 중의 진행률
    @ViewBuilder
    private func status(_ file: Conversion) -> some View {
        if let progress = file.progress {
            HStack {
                ProgressView(value: progress)
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
            }
            Text(file.detail)
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func batchStatus(_ batch: BatchConversion) -> some View {
        if let index = batch.current, let file = batch.currentFile {
            Text("\(index + 1) / \(batch.urls.count) · \(file.source.lastPathComponent)")
                .lineLimit(1)
                .truncationMode(.middle)
            status(file)
        } else if let message = batch.message {
            Text(message)
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .textSelection(.enabled)
                .help(message)
        }
    }

    @ViewBuilder
    private func batchOptions(_ batch: BatchConversion) -> some View {
        @Bindable var batch = batch
        if let files = batch.files {
            let hasVideo = files.contains { $0.info != nil && !Conversion.exists($0.videoOutput) }
            HStack(spacing: 16) {
                Toggle(isOn: $batch.convertsVideo) {
                    Text("Convert to mp4\(Text(hasVideo ? "" : "  Already exists").foregroundStyle(.secondary))")
                }
                .disabled(!hasVideo)
                .padding(.trailing)
                Text("Extract Subtitles")
                formatToggle("SRT", .srt, in: $batch.formats)
                formatToggle("Original", .original, in: $batch.formats)
                Toggle("Overwrite", isOn: $batch.overwrites)
                    .padding(.leading)
            }
            .disabled(batch.isRunning)
            let slow = files.count { file in
                guard let video = file.info?.video else { return false }
                return !Conversion.exists(file.videoOutput) && !MediaConverter.copiesVideo(video)
            }
            if slow > 0 {
                Text("\(slow) videos must be re-encoded, which takes a while")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            list {
                section("Subtitles") {
                    if batch.kinds.isEmpty {
                        Text("No embedded subtitles").foregroundStyle(.secondary)
                    }
                    ForEach(batch.kinds, id: \.self) { kind in
                        kindRow(kind, batch)
                    }
                }
                audioList(files)
            }
        } else {
            ProgressView("Reading files… \(batch.readCount) / \(batch.urls.count)")
        }
    }

    /// 파일별 오디오. 고르는 것은 없고 모든 트랙이 mp4 에 들어간다
    private func audioList(_ files: [Conversion]) -> some View {
        section("Audio") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(files.filter { $0.info != nil }, id: \.source) { file in
                    HStack(spacing: 12) {
                        Text(MediaConverter.audioSummary(file.info?.audio ?? []))
                            .frame(minWidth: 150, alignment: .leading)
                        Text(file.source.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(file.source.lastPathComponent)
                    }
                }
            }
        }
    }

    /// 제목은 내용이 없어도 두고, 내용은 한 단 들여 쓴다
    private func section(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 10, content: rows)
                .padding(.leading)
        }
    }

    private func kindRow(_ kind: BatchConversion.Kind, _ batch: BatchConversion) -> some View {
        let lines = batch.lines(for: kind)
        let outputs = lines.compactMap(\.output)
        let isSelected = batch.selectedKinds.contains(kind)
        return Toggle(isOn: Binding {
            isSelected
        } set: { isOn in
            if isOn {
                batch.selectedKinds.insert(kind)
            } else {
                batch.selectedKinds.remove(kind)
            }
        }) {
            VStack(alignment: .leading) {
                kindLabel(kind)
                if isSelected {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        fileLine(line.output, source: line.source, overwrites: batch.overwrites)
                    }
                }
            }
        }
        .disabled(outputs.isEmpty)
    }

    /// `ko    Korean (subrip)`
    private func kindLabel(_ kind: MediaConverter.SubtitleKind) -> some View {
        HStack(spacing: 6) {
            Text(kind.code).frame(width: UIMetrics.languageCodeWidth, alignment: .leading)
            Text(kind.label)
        }
    }

    /// `[Extract]    영상.ko.srt`. 표시 칸의 폭을 맞춘다
    private func fileLine(_ output: URL?, source: URL, overwrites: Bool) -> some View {
        let tag = if let output {
            !Conversion.exists(output) ? "[Extract]" : overwrites ? "[Overwrite]" : "[Exists]"
        } else {
            "[No Subtitle]"
        }
        return HStack(spacing: 6) {
            Text(tag).frame(width: UIMetrics.fileTagWidth, alignment: .leading)
            Text((output ?? source).lastPathComponent)
                .lineLimit(1)
                .truncationMode(.middle)
                .help((output ?? source).lastPathComponent)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Converting requires ffmpeg. Install it in Terminal, then check again.")
            HStack {
                Text(Self.installCommand)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.installCommand, forType: .string)
                }
                Button("Check Again") { Task { await conversion.load() } }
            }
        }
    }

    @ViewBuilder
    private func options(_ info: MediaConverter.Info) -> some View {
        Group {
            HStack(spacing: 16) {
                if info.video != nil {
                    let exists = Conversion.exists(conversion.videoOutput)
                    Toggle(isOn: $conversion.convertsVideo) {
                        Text("Convert to mp4\(Text(exists ? "  Already exists" : "").foregroundStyle(.secondary))")
                    }
                    .disabled(exists)
                    .padding(.trailing)
                }
                Text("Extract Subtitles")
                formatToggle("SRT", .srt, in: $conversion.formats)
                formatToggle("Original", .original, in: $conversion.formats)
                Toggle("Overwrite", isOn: $conversion.overwrites)
                    .padding(.leading)
            }
            if let video = info.video, !Conversion.exists(conversion.videoOutput), !MediaConverter.copiesVideo(video) {
                Text("\(video.codec) video must be re-encoded, which takes a while")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func subtitleRow(_ track: MediaConverter.Track) -> some View {
        let outputs = conversion.outputs(for: track)
        let isSelected = conversion.selectedSubtitles.contains(track.index)
        let note: String? = if !MediaConverter.isText(track) {
            "Image subtitle, can’t extract"
        } else if outputs.isEmpty, !conversion.formats.isEmpty {
            "Can’t save in the original format"
        } else {
            nil
        }
        return Toggle(isOn: Binding {
            isSelected
        } set: { isOn in
            if isOn {
                conversion.selectedSubtitles.insert(track.index)
            } else {
                conversion.selectedSubtitles.remove(track.index)
            }
        }) {
            VStack(alignment: .leading) {
                kindLabel(MediaConverter.SubtitleKind(track))
                if let note {
                    Text(note).font(.callout).foregroundStyle(.secondary)
                } else if isSelected {
                    ForEach(outputs, id: \.url) { output in
                        fileLine(output.url, source: conversion.source, overwrites: conversion.overwrites)
                    }
                }
            }
        }
        .disabled(outputs.isEmpty)
    }

    private func formatToggle(_ title: String, _ format: MediaConverter.SubtitleFormat,
                              in formats: Binding<Set<MediaConverter.SubtitleFormat>>) -> some View {
        Toggle(title, isOn: Binding {
            formats.wrappedValue.contains(format)
        } set: { isOn in
            if isOn {
                formats.wrappedValue.insert(format)
            } else {
                formats.wrappedValue.remove(format)
            }
        })
    }
}
