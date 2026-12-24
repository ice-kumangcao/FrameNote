import SwiftUI
import FrameCore

struct CanvasPreview: View {
    let document: EditDocument
    let viewport: Viewport

    var selection: UUID?
    var snapX = false
    var snapY = false

    var body: some View {
        let rect = viewport.frame
        let visible = rect.intersection(CGRect(origin: .zero, size: viewport.canvas))
        ZStack {
            if !visible.isEmpty {
                TransparencyGrid()
                    .frame(width: visible.width, height: visible.height)
                    .shadow(color: .black.opacity(0.17), radius: 10, y: 4)
                    .position(x: visible.midX, y: visible.midY)
            }
            // 只创建可视区域大小的画布，放大时不分配整张合成图的位图。
            Canvas(rendersAsynchronously: document.style.studio.placements.contains { $0.tone != nil || $0.retouch != nil }) { graphics, _ in
                graphics.withCGContext { context in
                    context.translateBy(x: rect.minX, y: rect.minY)
                    let scale = viewport.zoom / viewport.density
                    context.scaleBy(x: scale, y: scale)
                    CanvasRenderer.draw(document.photo.preview, pixels: document.photo.pixels,
                                        style: document.style, layers: document.layers, watermark: document.watermarkLines, in: context)
                }
                if let layer = document.layers.first(where: { $0.id == selection }) {
                    let center = viewport.canvasPoint(layer.position)
                    let size = TextLayout(layer).size
                    let box = CGRect(x: -size.width * viewport.scale / 2, y: -size.height * viewport.scale / 2,
                                     width: size.width * viewport.scale, height: size.height * viewport.scale)
                        .insetBy(dx: -5, dy: -4)
                    var outline = graphics
                    outline.translateBy(x: center.x, y: center.y)
                    outline.rotate(by: .degrees(layer.rotation))
                    let path = Path(roundedRect: box, cornerRadius: 3)
                    outline.stroke(path, with: .color(.white.opacity(0.85)), lineWidth: 3)
                    outline.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
                    var guides = Path()
                    if snapX {
                        guides.move(to: CGPoint(x: rect.midX, y: rect.minY))
                        guides.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                    }
                    if snapY {
                        guides.move(to: CGPoint(x: rect.minX, y: rect.midY))
                        guides.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                    }
                    graphics.stroke(guides, with: .color(.pink), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// 参考线、分割把手和换位预览只出现在编辑画布。
struct CollageGuides: View {
    let document: EditDocument
    let viewport: Viewport
    let cell: Int
    let target: Int?
    let dividers: Bool

    var body: some View {
        let frame = document.layout.image
        let studio = document.style.studio
        let geometry = studio.plan(in: frame.size, primary: document.photo.pixels).geometry(in: frame, gap: studio.gap)
        Canvas { graphics, _ in
            for (i, box) in geometry.cells.enumerated() where i == cell || i == target {
                let area = CGRect(origin: viewport.canvasPoint(box.origin),
                                  size: CGSize(width: box.width * viewport.scale, height: box.height * viewport.scale))
                if i == target { graphics.fill(Path(area), with: .color(.accentColor.opacity(0.28))) }
                graphics.stroke(Path(area), with: .color(.accentColor), lineWidth: i == target ? 4 : 2)
            }
            guard dividers else { return }
            for divider in geometry.dividers {
                let point = viewport.canvasPoint(divider.center)
                let length = min(25, divider.length * viewport.scale * 0.65)
                guard length > 7 else { continue }
                let width = divider.vertical ? 8 : length, height = divider.vertical ? length : 8
                let box = CGRect(x: point.x - width/2, y: point.y - height/2, width: width, height: height)
                let handle = Path(roundedRect: box, cornerRadius: 4)
                graphics.fill(handle, with: .color(.white))
                graphics.stroke(handle, with: .color(.black.opacity(0.35)), lineWidth: 1)
                graphics.fill(Path(roundedRect: box.insetBy(dx: 3, dy: 3), cornerRadius: 1), with: .color(.accentColor))
            }
        }.allowsHitTesting(false)
    }
}
