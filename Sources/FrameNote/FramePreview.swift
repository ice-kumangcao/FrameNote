import SwiftUI
import FrameCore

enum FrameChoice: Equatable, Sendable {
    case preset(String)
    case artwork(URL)

    // 读取相框和分析透明窗口都在后台完成。悬停与正式套用使用相同的布局规则。
    func preview(on base: CanvasStyle, pixels: CGSize) async throws -> CanvasStyle {
        switch self {
        case .preset(let name):
            guard let preset = FramePreset(rawValue: name) else { throw PhotoError.unreadable }
            return preset.applied(to: base, pixels: pixels)
        case .artwork(let url):
            let art = try Artwork(data: Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
            try Task.checkCancellation()
            var style = base
            style.setFrame(art, pixels: pixels)
            return style
        }
    }
}

extension FramePreset {
    func applied(to base: CanvasStyle, pixels: CGSize) -> CanvasStyle {
        let studio = base.studio
        var result = style(for: studio.mode == .originalCollage ? studio.collageSize(for: pixels) : (studio.canvas ?? studio.placements[studio.primaryIndex].croppedSize(pixels)))
        result.studio.canvas = studio.canvas
        result.studio.sizing = [.expanded, .fixed, .originalCollage].contains(studio.mode) ? studio.mode : .original
        result.studio.watermark = studio.watermark
        result.studio.stickers = studio.stickers
        result.studio.ppi = studio.ppi
        result.studio.placements[0].tone = studio.placements[0].tone
        result.studio.placements[0].selection = studio.placements[0].selection
        result.studio.placements[0].retouch = studio.placements[0].retouch
        if studio.grid != .one {
            result.studio.preserveCollage(from: studio)
        }
        return result
    }
}

extension EditDocument {
    func layers(for style: CanvasStyle) -> [TextLayer] {
        let old = layout.size
        let size = CanvasLayout(pixels: photo.pixels, style: style).size
        return old == size ? layers : layers.map { $0.resized(from: old, to: size) }
    }
}

extension Editor {
    // 只在绘制时替换样式，仍从当前照片读取最新的地点与水印。
    var canvasDocument: EditDocument? {
        guard var doc = document else { return nil }
        if comparing && inspector == .tone {
            doc.style.studio.placements[cell].tone = nil
            doc.style.studio.placements[cell].retouch = nil
            return doc
        }
        guard let framePreview else { return doc }
        doc.layers = doc.layers(for: framePreview)
        doc.style = framePreview
        return doc
    }

    var canvasViewport: Viewport {
        guard let framePreview, let photo else { return viewport }
        let size = CanvasLayout(pixels: photo.pixels, style: framePreview).size
        return Viewport(image: size, canvas: viewport.canvas, density: viewport.density)
    }
}

extension View {
    @MainActor
    func previewFrame(_ choice: FrameChoice?, in editor: Editor) -> some View {
        onHover { inside in
            if let choice { editor.hoverFrame(choice, inside: inside) }
        }
        .onDisappear {
            if let choice { editor.hoverFrame(choice, inside: false) }
        }
    }
}
