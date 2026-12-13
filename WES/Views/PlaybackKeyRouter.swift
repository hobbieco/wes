import AppKit
import Carbon.HIToolbox

/// 재생 키. ⇧↑↓·⌘↑↓ 1분·5분 떨어진 줄, Space 재생/일시정지, ←→ 10초 앞뒤로(재생 중이거나 목록에 포커스가 없을 때), 재생 중 ↑↓ 음량.
/// 멈춘 채 목록에 포커스가 있으면 방향키는 목록 이동으로 흘려보낸다. Esc 는 자막 줄 선택 해제, ⌫ 는 줄 삭제, Return 은 줄 편집. 입력칸에 커서가 있거나 시트·다른 창이 앞에 있으면 건드리지 않는다
enum PlaybackKeyRouter {
    static func install(_ model: AppModel) {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event, model) ? nil : event
        }
        // 영상·파형은 포커스를 가져가지 않아, 입력칸 밖을 누르면 직접 커서를 뺀다
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            endEditing(on: event)
            return event
        }
    }

    private static func endEditing(on event: NSEvent) {
        guard let window = event.window,
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSView,
              !field.bounds.contains(field.convert(event.locationInWindow, from: nil))
        else { return }
        window.makeFirstResponder(nil)
    }

    private static func handle(_ event: NSEvent, _ model: AppModel) -> Bool {
        let playback = model.playback
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard let window = event.window, window.isKeyWindow, window.attachedSheet == nil, window.sheetParent == nil,
              !(window is NSPanel),
              window.identifier?.rawValue.contains("Settings") != true,
              (window.firstResponder as? NSText)?.isEditable != true
        else { return false }
        // ⇧↑↓ 1분, ⌘↑↓ 5분 떨어진 줄로. 파일 목록의 ⌘↑ 는 상위 폴더
        if [.shift, .command].contains(modifiers),
           [kVK_UpArrow, kVK_DownArrow].contains(Int(event.keyCode)) {
            guard !model.showsCode, model.editingCue == nil, !model.visibleCues.isEmpty,
                  !(model.isListFocused && model.showsSidebar) else { return false }
            model.jump(minutes: modifiers == .shift ? 1 : 5, forward: Int(event.keyCode) == kVK_DownArrow)
            return true
        }
        guard modifiers.isEmpty else { return false }
        // 선택한 줄 편집. 파일 목록의 Return 은 이름 바꾸기
        if [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
            guard let id = model.selectedCue, model.editingCue == nil, !model.showsCode,
                  !(model.isListFocused && model.showsSidebar) else { return false }
            if !event.isARepeat { model.editText(of: id) }
            return true
        }
        // 자막 줄 삭제. 목록이 키를 받는 중이면 두고, 누르고 있어도 하나만 지운다
        if [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)) {
            guard model.canDelete, !(model.isListFocused && model.showsSidebar) else { return false }
            if !event.isARepeat { model.deleteSelected() }
            return true
        }
        guard playback.hasItem else { return false }
        // 목록이 키를 받는 중이 아니면 멈춰 있어도 ←→ 로 옮긴다
        let seeks = playback.isPlaying || !(model.isListFocused && model.showsSidebar)
        switch Int(event.keyCode) {
        case kVK_Space: playback.togglePlay()
        case kVK_Escape where model.selectedCue != nil: model.selectedCue = nil
        case kVK_LeftArrow where seeks: playback.seek(forward: false)
        case kVK_RightArrow where seeks: playback.seek(forward: true)
        case kVK_UpArrow where playback.isPlaying: playback.changeVolume(up: true)
        case kVK_DownArrow where playback.isPlaying: playback.changeVolume(up: false)
        default: return false
        }
        return true
    }
}
