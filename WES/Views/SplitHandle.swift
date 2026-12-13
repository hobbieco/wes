import AppKit
import SwiftUI

/// 칸 사이 경계선. 좌우로 끌어 너비를 조절한다
struct SplitHandle: View {
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    var body: some View {
        Divider()
            .overlay {
                // 1pt 선은 잡기 어려워 좌우로 넓은 영역에서 끌 수 있게 한다
                Color.clear
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { onChanged($0.translation.width) }
                            .onEnded { _ in onEnded() }
                    )
            }
            // 옆 칸이 겹쳐 그려져 끌 영역이 가려지지 않게 위에 둔다
            .zIndex(1)
    }
}
