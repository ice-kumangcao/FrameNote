import CoreGraphics
import Foundation

/// Zoom is measured in screen pixels per source pixel. Pan is in window points.
public struct Viewport {
    public var image: CGSize
    public var canvas: CGSize
    public var density: CGFloat
    public var manualZoom: CGFloat?
    public var pan: CGPoint

    public init(image: CGSize, canvas: CGSize, density: CGFloat,
                manualZoom: CGFloat? = nil, pan: CGPoint = .zero) {
        self.image = image
        self.canvas = canvas
        self.density = density
        self.manualZoom = manualZoom
        self.pan = pan
    }

    public var fit: CGFloat {
        let padding = min(40, min(canvas.width, canvas.height) / 10)
        return max(0.0001, min((canvas.width - padding * 2) / image.width,
                               (canvas.height - padding * 2) / image.height) * density)
    }

    public var zoom: CGFloat { manualZoom ?? fit }
    public var minimum: CGFloat { min(0.05, fit) }
    public var maximum: CGFloat { max(16, fit) }

    public var frame: CGRect {
        let w = image.width * zoom / density
        let h = image.height * zoom / density
        return CGRect(x: (canvas.width - w) / 2 + pan.x,
                      y: (canvas.height - h) / 2 + pan.y, width: w, height: h)
    }

    public mutating func move(by delta: CGPoint) {
        let size = frame.size
        let x = max(0, (size.width - canvas.width) / 2)
        let y = max(0, (size.height - canvas.height) / 2)
        pan.x = min(x, max(-x, pan.x + delta.x))
        pan.y = min(y, max(-y, pan.y + delta.y))
    }

    /// Anchor is a point in the canvas. A nil value restores fit-on-resize.
    public mutating func setZoom(_ value: CGFloat?, anchor: CGPoint? = nil) {
        let previous = zoom
        manualZoom = value.map { min(maximum, max(minimum, $0)) }
        guard value != nil else { pan = .zero; return }
        let scale = zoom / previous
        let dx = (anchor?.x ?? canvas.width / 2) - canvas.width / 2
        let dy = (anchor?.y ?? canvas.height / 2) - canvas.height / 2
        pan = CGPoint(x: dx + (pan.x - dx) * scale, y: dy + (pan.y - dy) * scale)
        move(by: .zero)
    }
}
