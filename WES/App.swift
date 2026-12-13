import SwiftUI

@main
struct WESApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @AppStorage(SubtitleListPosition.key) private var listPosition = SubtitleListPosition.bottom
    @AppStorage(EditorLayout.showsVideoKey) private var showsVideo = true
    @AppStorage("showsVideoPanel") private var showsPanel = true

    /// 영상이 없는 탭은 늘 보인다. 숨긴 영상은, 비교 중에 다시 넣으면 화면을 넘을 때 켤 수 없다
    private var canToggleVideo: Bool {
        guard model.canHideVideo else { return false }
        if showsVideo || !model.isComparing { return true }
        return EditorLayout(model, position: listPosition, showsVideo: true, showsPanel: showsPanel).fitsScreen
    }

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        appDelegate.model = model
        PlaybackKeyRouter.install(model)
        // 화면을 채운 창을 다른 모니터로 옮기면 그 화면에 맞게 다시 채운다
        WindowFillKeeper.install()
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// 비교 중에는 자막 전체의 시간을 바꾸지 않는다
    private var isComparing: Bool {
        EditorLayout(model, position: listPosition, showsVideo: showsVideo, showsPanel: showsPanel).isComparing
    }

    var body: some Scene {
        Window("WES", id: "main") {
            ContentView()
                .environment(model)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open") { model.openSelection() }
                    .keyboardShortcut("o")
                    .disabled(!model.canOpenSelection)
                Button("Open Folder…") { model.chooseFolder() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Enclosing Folder") { model.openParent() }
                    .keyboardShortcut(.upArrow)
                    .disabled(!model.isListFocused || model.renamingURL != nil)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.save() }
                    .keyboardShortcut("s")
                    .disabled(!model.canSave)
            }
            // 이름 입력 중에는 글자를, 아니면 자막 편집을 되돌린다
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    if NSApp.keyWindow?.firstResponder is NSText {
                        NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                    } else {
                        model.undo()
                    }
                }
                .keyboardShortcut("z")
                Button("Redo") {
                    if NSApp.keyWindow?.firstResponder is NSText {
                        NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                    } else {
                        model.redo()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Subtitle") {
                SwapButtons(model: model)
                Divider()
                Group {
                    Button("Shift Times…") { model.adjusting = .shift }
                    Button("Convert Frame Rate…") { model.adjusting = .frameRate }
                }
                .disabled(!model.canAdjust || isComparing)
                Button("Convert with Marker…") { model.adjusting = .marker }
                    .disabled(model.markerAnchor == nil || isComparing)
                Divider()
                Menu("Reopen with Encoding") {
                    ForEach(SubtitleText.reopenEncodings, id: \.self) { encoding in
                        Button(encoding) { model.reopen(as: encoding) }
                    }
                }
                .disabled(!model.canReopen)
                Button("Duplicate…") { model.duplicate() }
                    .disabled(!model.canDuplicate)
                Button("Convert SMI to SRT") { model.convertToSRT() }
                    .disabled(!model.canConvertToSRT)
            }
            CommandGroup(before: .toolbar) {
                Button("Refresh") { model.reload() }
                    .keyboardShortcut("r")
            }
            CommandGroup(after: .toolbar) {
                Picker("Subtitle List", selection: $listPosition) {
                    ForEach(SubtitleListPosition.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                Toggle("Show Video", isOn: $showsVideo)
                    .disabled(!canToggleVideo)
                Toggle("Show Tags", isOn: $model.showsTags)
                Toggle("Show Code", isOn: $model.showsCode)
                    .keyboardShortcut("u", modifiers: [.command, .option])
            }
        }
        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    /// 저장하지 않은 자막이 있으면 묻는다
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasUnsavedSubtitles else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Save the edited subtitles before quitting?"
        alert.addButton(withTitle: "Save All")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return model.saveAll() ? .terminateNow : .terminateCancel
        case .alertThirdButtonReturn: return .terminateNow
        default: return .terminateCancel
        }
    }

    /// 창을 닫아도 앱은 남고, Dock 아이콘을 누르면 다시 열린다
    /// 변환 중에 끝내면 ffmpeg 도 멈춘다
    func applicationWillTerminate(_ notification: Notification) {
        MediaConverter.running.terminateAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
