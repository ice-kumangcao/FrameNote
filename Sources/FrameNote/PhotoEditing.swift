import SwiftUI
import FrameCore

// 使用泛型属性包装器，兼容未附带 SwiftUIMacros 的命令行工具链。
typealias ViewState<Value> = SwiftUI.State<Value>

enum PhotoTool: String, Identifiable, CaseIterable {
    case crop = "裁剪", brush = "局部修饰", portrait = "人像虚化"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .crop: return "crop"
        case .brush: return "paintbrush"
        case .portrait: return "person.crop.rectangle"
        }
    }
}

extension Editor {
    var editingImage: CGImage? { style.studio.extra(at: cell)?.image ?? photo?.preview }

    func applyPhotoEdit(_ selection: PhotoCrop, retouch: PhotoRetouch, at index: Int) {
        guard let doc = document, index == cell, canExport else { return }
        let next = selection == PhotoCrop() ? nil : selection
        let changed = doc.style.studio.placements[index].selection != next
        let update: (inout CanvasStyle) -> Void = { style in
            style.studio.placements[index].retouch = retouch.empty ? nil : retouch
            if changed {
                style.studio.placements[index].selection = next
                style.studio.placements[index].resetCrop()
                style.resizeLayout(from: doc.layout.size, pixels: doc.photo.pixels, previous: doc.style)
            }
        }
        finishAction()
        if changed { changeLayout(update) } else { change(update) }
    }
}

struct FilterStrip: View {
    @ObservedObject var editor: Editor
    let source: CGImage
    @ViewState private var previews: [PhotoFilter: CGImage] = [:]
    private var tone: PhotoTone { editor.style.studio.placements[editor.cell].tone ?? PhotoTone() }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 8) {
            ForEach(PhotoFilter.allCases, id: \.self) { filter in
                let selected = tone == filter.tone
                Button {
                    editor.finishAction()
                    editor.setTone(filter.tone)
                } label: {
                    VStack(spacing: 3) {
                        Color.secondary.opacity(0.12).frame(height: 46)
                            .overlay {
                                if let image = previews[filter] {
                                    Image(decorative: image, scale: 1).resizable().scaledToFill().allowsHitTesting(false)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2) }
                        Text(filter.rawValue).font(.caption).foregroundStyle(selected ? Color.accentColor : .primary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.task(id: ObjectIdentifier(source)) {
            previews = [:]
            let images = await Task.detached(priority: .userInitiated) { [source] in
                var result: [PhotoFilter: CGImage] = [:]
                for filter in PhotoFilter.allCases { result[filter] = filter.thumbnail(source) }
                return result
            }.value
            if !Task.isCancelled { previews = images }
        }
    }
}

struct CompareControl: View {
    @Binding var pressed: Bool
    var body: some View {
        Label(pressed ? "原图" : "按住对比", systemImage: "rectangle.split.2x1")
            .padding(.horizontal, 8).frame(height: 24)
            .background(pressed ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in pressed = true }.onEnded { _ in pressed = false })
            .onDisappear { pressed = false }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in pressed = false }
    }
}
