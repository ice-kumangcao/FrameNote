import CoreGraphics
import ImageIO

public enum CanvasRenderer {
    /// 调用方提供向下为正的坐标系，并负责平移和缩放。原图与预览共用这条路径。
    public static func draw(_ image: CGImage, pixels: CGSize, style: CanvasStyle, layers: [TextLayer] = [],
                            watermark: [String] = [], orientation: CGImagePropertyOrientation = .up, in context: CGContext) {
        // 预览分配失败时停止绘制，避免显示未应用马赛克等修饰的照片。
        try? draw(image, pixels: pixels, style: style, layers: layers, watermark: watermark,
             orientation: orientation, in: context) { extra, placement in
            let source = extra?.image ?? image
            let direction: CGImagePropertyOrientation = extra == nil ? orientation : .up
            return try placement.processed(source, orientation: direction, preview: true)
        }
    }

    static func draw(_ image: CGImage, pixels: CGSize, style: CanvasStyle, layers: [TextLayer],
                     watermark: [String], orientation: CGImagePropertyOrientation, in context: CGContext,
                     photoImage: (Artwork?, Placement) throws -> (CGImage, CGImagePropertyOrientation)) rethrows {
        let layout = CanvasLayout(pixels: pixels, style: style)
        let bounds = CGRect(origin: .zero, size: layout.size)
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        if style.background.alpha > 0 {
            context.setFillColor(style.background.cgColor)
            context.fill(bounds)
        }

        let studio = style.studio
        backdrop(studio, bounds, image, orientation, context)
        for (index, cell) in studio.cells(layout.image, primary: pixels).enumerated() {
            let extra = studio.extra(at: index)
            let crop = studio.placements[index]
            let (picture, direction) = try photoImage(extra, crop)
            let source = extra?.size ?? pixels
            let original = crop.croppedSize(source)
            let content = shape(cell, radius: layout.radius, kind: studio.shape)
            let clearance = studio.grid == .one
                ? min(cell.minX, cell.minY, bounds.maxX - cell.maxX, bounds.maxY - cell.maxY)
                : studio.gap / 2
            if studio.trim == .postage {
                stampPaper(cell, clearance, studio.accent, style.borderColor, context)
            }
            if studio.shadow {
                context.saveGState()
                let blur = min(cell.width,cell.height)*0.025
                context.setShadow(offset: CGSize(width:0,height:blur/2), blur: blur,
                                  color: CGColor(gray:0,alpha:0.4))
                context.setFillColor(CGColor(gray:1,alpha:1))
                context.addPath(content)
                context.fillPath()
                context.restoreGState()
            }
            if layout.border > 0 && style.borderColor.alpha > 0 {
                let b = layout.border
                context.saveGState()
                context.setFillColor(style.borderColor.cgColor)
                context.setStrokeColor(style.borderColor.cgColor)
                if studio.trim == .plain && studio.shape == .rect {
                    context.addPath(path(cell.insetBy(dx:-b,dy:-b), radius: layout.radius > 0 ? layout.radius+b : 0))
                    context.addPath(content)
                    context.fillPath(using:.evenOdd)
                } else {
                    context.addRect(bounds)
                    context.addPath(content)
                    context.clip(using:.evenOdd)
                    context.setLineWidth(2*b)
                    if studio.trim == .dashed { context.setLineDash(phase:0,lengths:[4*b,2*b]) }
                    if studio.trim == .lace { context.setLineDash(phase:0,lengths:[0.1,b*2.2]); context.setLineCap(.round) }
                    context.addPath(content)
                    context.strokePath()
                    if studio.trim == .double {
                        context.setLineWidth(b*1.2)
                        context.setStrokeColor(studio.accent.cgColor)
                        context.addPath(content)
                        context.strokePath()
                    }
                }
                context.restoreGState()
            }
            context.saveGState()
            context.addPath(content)
            context.clip()
            let pos = crop.displacement(source: original, in: cell)
            let scale = crop.scale(source: original, in: cell)
            context.translateBy(x: cell.midX+pos.x,y:cell.midY+pos.y)
            context.rotate(by:crop.angle * .pi/180)
            context.scaleBy(x:crop.flipX ? -scale : scale, y:crop.flipY ? -scale : scale)
            context.translateBy(x:-original.width/2,y:-original.height/2)
            if let selection = crop.selection {
                let area = selection.frame(in: source)
                context.clip(to: CGRect(origin: .zero, size: original))
                context.translateBy(x: -area.minX, y: -area.minY)
                selection.straighten(context, size: source)
            }
            oriented(picture, pixels: source, orientation: direction, in: context)
            context.restoreGState()
            switch studio.trim {
            case .filmEdge: filmHoles(cell, clearance, studio.accent, context)
            case .washi: paperTape(cell, clearance, studio.accent, context)
            default: ornaments(studio.trim,cell,style.borderColor,context)
            }
        }
        if let frame = studio.overlay {
            context.saveGState()
            context.setAlpha(studio.alpha)
            if studio.extendsEdges && abs(bounds.width * frame.size.height - bounds.height * frame.size.width) > 0.001 {
                extendedFrame(frame,bounds,context)
            } else if studio.nineSlice { sliced(frame,bounds,context) }
            else { paint(frame.image, in: fitted(frame.size,bounds,cover:false), context) }
            context.restoreGState()
        }
        for item in studio.stickers where !item.aboveText { drawSticker(item,bounds.size,context) }
        for layer in layers { TextLayout(layer).draw(in: context) }
        for item in studio.stickers where item.aboveText { drawSticker(item,bounds.size,context) }
        if let mark = studio.watermark {
            WatermarkLayout(mark,lines:watermark,layout:layout)?.draw(in:context)
        }
    }

    static func oriented(_ image:CGImage, pixels:CGSize, orientation:CGImagePropertyOrientation, in context:CGContext) {
        // 预览已经校正。导出时直接变换原图，避免再分配一张旋转位图。
        let w = pixels.width, h = pixels.height
        let transform: CGAffineTransform
        switch orientation {
        case .upMirrored:    transform = .init(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case .down:          transform = .init(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case .downMirrored:  transform = .init(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case .leftMirrored:  transform = .init(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .right:         transform = .init(a: 0, b: 1, c: -1, d: 0, tx: w, ty: 0)
        case .rightMirrored: transform = .init(a: 0, b: -1, c: -1, d: 0, tx: w, ty: h)
        case .left:          transform = .init(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: h)
        default:             transform = .identity
        }
        context.concatenate(transform)
        let size = orientation.rawValue >= 5 ? CGSize(width: h, height: w) : pixels
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))

    }

    static func path(_ rect: CGRect, radius: CGFloat) -> CGPath {
        if radius == 0 { return CGPath(rect: rect, transform: nil) }
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

extension RGBA {
    var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}
