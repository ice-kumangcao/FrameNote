import CoreGraphics
import CoreText
import Foundation

public enum ParagraphAlignment: String, Codable, Sendable, CaseIterable {
    case left, center, right
}

/// position 为文本块中心，单位为文档像素。rotation 为顺时针角度。
public struct TextLayer: Identifiable, Equatable, Codable, Sendable {
    public private(set) var id: UUID
    public var content: String
    public var position: CGPoint
    public var family = "PingFang SC"
    public var fontSize: CGFloat = 48
    public var bold = false
    public var italic = false
    public var color = RGBA.black
    public var alignment: ParagraphAlignment = .center
    public var rotation: CGFloat = 0

    public init(content: String, position: CGPoint, id: UUID = UUID()) {
        self.id = id
        self.content = content
        self.position = position
    }

    public func duplicate() -> Self {
        var copy = self
        copy.id = UUID()
        return copy
    }

    public var angle: CGFloat { rotation * .pi / 180 }
}

/// 排版、选框和命中共用一份几何信息。各行按实际字体回退后的度量对齐。
public struct TextLayout {
    private struct Row {
        let line: CTLine
        let width, baseline: CGFloat
    }

    public let layer: TextLayer
    public let size: CGSize
    private let rows: [Row]
    private let slant: CGFloat
    private let extraWeight: Bool

    public init(_ layer: TextLayer) {
        self.layer = layer
        let descriptor = CTFontDescriptorCreateWithAttributes(
            [kCTFontFamilyNameAttribute: layer.family] as CFDictionary)
        let fontSize = max(1, layer.fontSize)
        let base = CTFontCreateWithFontDescriptor(descriptor, fontSize, nil)
        let font = layer.bold
            ? CTFontCreateCopyWithSymbolicTraits(base, 0, nil, .boldTrait, .boldTrait) ?? base
            : base
        extraWeight = layer.bold && !CTFontGetSymbolicTraits(font).contains(.boldTrait)
        slant = layer.italic ? 0.2 : 0
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorFromContextAttributeName as String): true
        ]
        let lines = layer.content.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var width: CGFloat = 0
        var height: CGFloat = 0
        var measured: [Row] = []
        for part in lines {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: part, attributes: attributes))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let length = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            if part.isEmpty {
                ascent = CTFontGetAscent(font)
                descent = CTFontGetDescent(font)
            }
            if !measured.isEmpty { height += max(leading, fontSize * 0.14) }
            measured.append(Row(line: line, width: length, baseline: height + ascent))
            width = max(width, length)
            height += ascent + descent
        }
        rows = measured
        size = CGSize(width: max(width, fontSize * 0.5) + slant * fontSize,
                      height: max(height, fontSize))
    }

    public func contains(_ point: CGPoint, tolerance: CGFloat = 0) -> Bool {
        let local = CGPoint(x: point.x - layer.position.x, y: point.y - layer.position.y)
            .applying(CGAffineTransform(rotationAngle: -layer.angle))
        return abs(local.x) <= size.width / 2 + tolerance && abs(local.y) <= size.height / 2 + tolerance
    }

    public func draw(in context: CGContext) {
        let oldMatrix = context.textMatrix
        let oldPosition = context.textPosition
        context.saveGState()
        defer {
            context.restoreGState()
            context.textMatrix = oldMatrix
            context.textPosition = oldPosition
        }
        context.translateBy(x: layer.position.x, y: layer.position.y)
        context.rotate(by: layer.angle)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: 0, ty: 0)
        context.setFillColor(layer.color.cgColor)
        if extraWeight {
            context.setStrokeColor(layer.color.cgColor)
            context.setLineWidth(layer.fontSize * 0.035)
            context.setTextDrawingMode(.fillStroke)
        }
        for row in rows {
            let x: CGFloat
            switch layer.alignment {
            case .left: x = -size.width / 2
            case .center: x = -(row.width + slant * layer.fontSize) / 2
            case .right: x = size.width / 2 - row.width - slant * layer.fontSize
            }
            context.textPosition = CGPoint(x: x, y: size.height / 2 - row.baseline)
            CTLineDraw(row.line, context)
        }
    }
}

public extension EditDocument {
    func hit(at point: CGPoint, tolerance: CGFloat = 0) -> TextLayer? {
        guard CGRect(origin: .zero, size: layout.size).contains(point) else { return nil }
        return layers.reversed().first { TextLayout($0).contains(point, tolerance: tolerance) }
    }
}

public extension Viewport {
    var scale: CGFloat { zoom / density }
    func documentPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - frame.minX) / scale, y: (point.y - frame.minY) / scale)
    }
    func canvasPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * scale + frame.minX, y: point.y * scale + frame.minY)
    }
}
