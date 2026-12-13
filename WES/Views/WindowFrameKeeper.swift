//
//  WindowFrameKeeper.swift
//  WES (WER 의 QuitGuard 에서 창 위치 복원 부분을 가져옴)
//

import AppKit
import SwiftUI

/// SwiftUI가 창 위치를 안정적으로 복원하지 못해(다중 모니터에서 모니터·크기가 매번 달라짐) 직접 저장·복원한다
struct WindowFrameKeeper: NSViewRepresentable {
    private static let frameKey = "mainWindowFrame"

    func makeNSView(context: Context) -> NSView { FrameView() }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class FrameView: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            // SwiftUI가 창을 놓은 뒤에 복원한다
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                WindowFrameKeeper.restore(window)
                self.observers = [NSWindow.didMoveNotification, NSWindow.didResizeNotification].map { name in
                    NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { note in
                        guard let window = note.object as? NSWindow else { return }
                        MainActor.assumeIsolated {
                            UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: WindowFrameKeeper.frameKey)
                        }
                    }
                }
            }
        }
    }

    /// 저장한 위치가 지금 연결된 모니터 안이 아니면 그대로 둔다
    private static func restore(_ window: NSWindow) {
        guard let saved = UserDefaults.standard.string(forKey: frameKey) else { return }
        let frame = NSRectFromString(saved)
        guard !frame.isEmpty else { return }
        // 가장 많이 겹치는 모니터를 고르고, 그 화면 안에 들어오게 크기·위치를 맞춘다 (모니터·해상도가 바뀐 경우 대비)
        func overlap(_ screen: NSScreen) -> CGFloat {
            let r = screen.visibleFrame.intersection(frame)
            return r.isNull ? 0 : r.width * r.height
        }
        guard let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }), overlap(screen) > 0 else { return }
        let visible = screen.visibleFrame
        var fitted = frame
        fitted.size.width = min(fitted.width, visible.width)
        fitted.size.height = min(fitted.height, visible.height)
        fitted.origin.x = min(max(fitted.minX, visible.minX), visible.maxX - fitted.width)
        fitted.origin.y = min(max(fitted.minY, visible.minY), visible.maxY - fitted.height)
        window.setFrame(fitted, display: true)
    }
}
