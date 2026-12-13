import SwiftUI

/// 자막 줄의 저장 상태 색. 파형 막대·표·드롭다운이 같은 뜻으로 쓴다 (선택은 색이 아니라 진하기와 테두리)
extension CueState {
    var color: Color {
        switch self {
        case .saved: .gray
        case .modified: .orange
        case .new: .cyan
        }
    }
}
