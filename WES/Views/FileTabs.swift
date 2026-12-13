import SwiftUI

/// 영상 탭. 파일명을 줄이지 않고, 칸보다 길면 옆으로 밀어서 본다.
/// 고른 탭은 보이는 위치로 옮긴다 (분할 버튼은 칸 하나로 스크롤할 수 없어 버튼을 늘어놓는다)
struct FileTabs: View {
    let urls: [URL]
    var title: (URL) -> String = { $0.lastPathComponent }
    @Binding var selection: URL?
    let onClose: (URL) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(urls, id: \.self) { url in
                        tab(url).id(url)
                    }
                }
            }
            .scrollIndicators(.never)
            .onChange(of: selection, initial: true) {
                guard let selection else { return }
                // 가운데로 옮긴다. 양 끝 탭은 끝까지만 밀린다
                withAnimation { proxy.scrollTo(selection, anchor: .center) }
            }
        }
    }

    private func tab(_ url: URL) -> some View {
        let isSelected = url == selection
        return HStack(spacing: 0) {
            Button { selection = url } label: {
                Text(title(url))
                    .fixedSize()
                    .padding(.leading, 8)
                    .padding(.vertical, 2)
                    .contentShape(.rect)
            }
            Button { onClose(url) } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .help("Close")
            .accessibilityLabel("Close")
        }
        .fixedSize()
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.white : .primary)
        .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.15), in: .rect(cornerRadius: 5))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 탭 앞의 좌·우 이동과 전체 목록. 숫자는 탭 개수
struct TabNavigator: View {
    let urls: [URL]
    var title: (URL) -> String = { $0.lastPathComponent }
    @Binding var selection: URL?

    var body: some View {
        let index = urls.firstIndex { $0 == selection }
        HStack(spacing: 6) {
            Button("Previous Tab", systemImage: "chevron.left") {
                if let index { selection = urls[index - 1] }
            }
            .help("Previous Tab")
            .disabled((index ?? 0) == 0)
            Button("Next Tab", systemImage: "chevron.right") {
                if let index { selection = urls[index + 1] }
            }
            .help("Next Tab")
            .disabled((index ?? urls.count - 1) >= urls.count - 1)
            Menu {
                Picker("Tabs", selection: $selection) {
                    ForEach(urls, id: \.self) { Text(title($0)).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label("\(urls.count)", systemImage: "chevron.down")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
            }
            .menuIndicator(.hidden)
            // 두 자리 폭으로 고정해 개수가 바뀌어도 탭이 밀리지 않는다
            .frame(width: 40, alignment: .leading)
            .help("All Tabs")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
    }
}
