import Foundation

public enum CanvasMode: String, Codable, Sendable {
    case original, originalCollage, expanded, highResolution, fixed, artwork

    public var title: String {
        switch self {
        case .original: return "原图分辨率"
        case .originalCollage: return "原图拼接"
        case .expanded: return "原图外扩"
        case .highResolution: return "高清相框"
        case .fixed: return "固定尺寸"
        case .artwork: return "相框原始尺寸"
        }
    }
}

public extension Studio {
    var mode: CanvasMode {
        if canvas != nil { return .fixed }
        switch sizing {
        case nil, .expanded: return .expanded
        case .originalCollage: return grid == .one ? .original : .originalCollage
        case .highResolution: return overlay == nil ? .original : .highResolution
        case .artwork: return overlay == nil ? .original : .artwork
        default: return .original
        }
    }

    var modeTitle: String {
        grid != .one && mode == .original ? "普通拼接" : mode.title
    }

    /// nil 仅代表在原照片四周追加留白，其他模式在画布内部安排照片。
    func outputSize(for pixels: CGSize) -> CGSize? {
        switch mode {
        case .original: return placements[primaryIndex].croppedSize(pixels)
        case .originalCollage: return collageSize(for: pixels)
        case .expanded: return nil
        case .fixed: return canvas
        case .artwork: return overlay?.size
        case .highResolution:
            let pixels = placements[primaryIndex].croppedSize(pixels)
            guard let art = overlay?.size else { return pixels }
            // 以较大的比例为准，画布两边均不小于原图，保持相框宽高比。
            let scale = max(pixels.width / art.width, pixels.height / art.height)
            return CGSize(width: (art.width * scale).rounded(), height: (art.height * scale).rounded())
        }
    }
}

public extension CanvasStyle {
    /// 在切换模式、换图及批量套用模板时重算一次。渲染时直接使用计算好的留白。
    mutating func resizeLayout(from old: CGSize, pixels: CGSize, previous: CanvasStyle? = nil) {
        let reference = previous ?? self
        guard let target = studio.outputSize(for: pixels),
              target != old || reference.studio.fillsCanvas != studio.fillsCanvas else { return }
        let sx = target.width / old.width, sy = target.height / old.height
        let factor = min(sx, sy)
        func scaled(_ v: Int, _ scale: CGFloat) -> Int {
            Int(min(65535, max(0, (CGFloat(v) * scale).rounded())))
        }
        borderWidth = scaled(borderWidth, factor)
        radius = scaled(radius, factor)
        // 原图拼接在格子外额外计入间距，不随画布再次缩放。
        if studio.mode != .originalCollage && reference.studio.mode != .originalCollage {
            studio.gap = min(65535, studio.gap * factor)
        }
        if let frame = studio.overlay, let hole = frame.opening() {
            // 原有手动修正相对自动开口的偏移量也随画布缩放。
            let before = reference.openingMargins(hole, frame: frame, canvas: old)
            let after = openingMargins(hole, frame: frame, canvas: target)
            func adjusted(_ value: Int, _ before: Int, _ after: Int, _ ratio: CGFloat) -> Int {
                max(0, min(65535, after + Int((CGFloat(value - before) * ratio).rounded())))
            }
            margins = Margins(top: adjusted(margins.top, before.top, after.top, sy),
                              bottom: adjusted(margins.bottom, before.bottom, after.bottom, sy),
                              left: adjusted(margins.left, before.left, after.left, sx),
                              right: adjusted(margins.right, before.right, after.right, sx))
        } else {
            margins = Margins(top: scaled(margins.top, sy), bottom: scaled(margins.bottom, sy),
                              left: scaled(margins.left, sx), right: scaled(margins.right, sx))
            // 默认留白按短边重算，横竖互换时保持等宽。手动改过的参数仍按原规则缩放。
            if let preset = studio.preset, reference.studio.mode != .expanded {
                let before = preset.style(for: old)
                let after = preset.style(for: target)
                if reference.margins == before.margins { margins = after.margins }
                if reference.borderWidth == before.borderWidth { borderWidth = after.borderWidth }
                if reference.radius == before.radius { radius = after.radius }
            }
        }
    }
}

public extension TextLayer {
    func resized(from old: CGSize, to target: CGSize) -> TextLayer {
        let sx = target.width / old.width, sy = target.height / old.height
        var copy = self
        copy.position.x *= sx
        copy.position.y *= sy
        copy.fontSize = min(8192, max(1, fontSize * min(sx, sy)))
        return copy
    }
}

public extension FrameTemplate {
    func resolvedStyle(for pixels: CGSize, others: [Artwork?]? = nil) -> CanvasStyle {
        var result = style
        // 早期模板只存四个构图参数和三个附图占位。
        if result.studio.placements.count == 4 {
            result.studio.placements += Array(repeating: Placement(), count: GridMode.limit - 4)
            result.studio.others += Array(repeating: nil, count: GridMode.limit - 4)
        }
        // 旧模板用素材尺寸作为隐式画布。保留不同于素材尺寸的自定义画布。
        if result.studio.sizing == nil {
            if let art = result.studio.overlay, result.studio.canvas == art.size {
                result.studio.canvas = nil
                result.studio.sizing = .original
            } else {
                result.studio.sizing = result.studio.canvas == nil ? .expanded : .fixed
            }
        }
        if let others { result.studio.others = others }
        result.resizeLayout(from: size, pixels: pixels, previous: style)
        return result
    }
}

public extension EditDocument {
    static func reducesResolution(source: CGSize, output: CGSize) -> Bool {
        output.width * output.height < source.width * source.height * 0.8
    }

    var resolutionWarning: String? {
        if style.studio.grid != .one {
            let original = style.studio.collageSize(for: photo.pixels)
            guard Self.reducesResolution(source: original, output: layout.size) else { return nil }
            let ratio = layout.size.width * layout.size.height / (original.width * original.height)
            return ratio < 0.01 ? "成品像素数不足原图拼接的 1%" : "成品像素数约为原图拼接的 \(Int(ratio * 100))%"
        }
        let source = style.studio.placements[0].croppedSize(photo.pixels)
        guard Self.reducesResolution(source: source, output: layout.size) else { return nil }
        let ratio = (layout.size.width * layout.size.height) / (source.width * source.height)
        return ratio < 0.01 ? "成品像素数不足原图的 1%" : "成品像素数仅为原图的 \(Int(ratio * 100))%"
    }
}
