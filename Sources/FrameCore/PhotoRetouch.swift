import Accelerate
import Foundation
import ImageIO
import Vision

public struct PhotoCrop: Equatable, Codable, Sendable {
    public static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    public var rect = full
    public var angle: CGFloat = 0
    public init() {}

    var valid: Bool {
        (-45...45).contains(angle) && rect.size.width > 0 && rect.size.height > 0 && Self.full.contains(rect)
    }

    public func frame(in size: CGSize) -> CGRect {
        let x = min(size.width - 1, (rect.minX * size.width).rounded())
        let y = min(size.height - 1, (rect.minY * size.height).rounded())
        return CGRect(x: x, y: y, width: max(1, (rect.maxX * size.width).rounded() - x),
                      height: max(1, (rect.maxY * size.height).rounded() - y))
    }

    // 旋转同时放大到恰好覆盖四角，避免引入透明三角。
    public func straighten(_ ctx: CGContext, size: CGSize) {
        guard angle != 0 else { return }
        let a = angle * .pi / 180
        let k = abs(cos(a)) + abs(sin(a)) * max(size.width / size.height, size.height / size.width)
        ctx.translateBy(x: size.width / 2, y: size.height / 2)
        ctx.rotate(by: a)
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -size.width / 2, y: -size.height / 2)
    }
}

public struct BrushStroke: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case mosaic = "马赛克", blur = "模糊", ink = "涂鸦", erase = "橡皮擦"
    }
    public var kind: Kind
    public var width: CGFloat
    public var color: RGBA
    public var points: [CGPoint]
    public init(kind: Kind, width: CGFloat, color: RGBA, points: [CGPoint]) {
        self.kind = kind
        self.width = width
        self.color = color
        self.points = points
    }
}

public enum RetouchError: LocalizedError {
    case noPerson, unavailable
    public var errorDescription: String? {
        switch self {
        case .noPerson: return "未识别到人物，可以用局部模糊画笔涂抹背景。"
        case .unavailable: return "当前无法完成人像识别。请重试或使用局部模糊画笔。"
        }
    }
}

public struct PersonMask: Equatable, Sendable {
    let width: Int
    let height: Int
    let bytes: Data

    public static func detect(_ source: CGImage) throws -> Self {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        do { try VNImageRequestHandler(cgImage: source, options: [:]).perform([request]) }
        catch { throw RetouchError.unavailable }
        guard let buffer = request.results?.first?.pixelBuffer else { throw RetouchError.noPerson }
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw RetouchError.unavailable }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard let data = CVPixelBufferGetBaseAddress(buffer) else { throw RetouchError.unavailable }
        var bytes = Data(capacity: w*h)
        for y in 0..<h {
            let row = data.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer))
            bytes.append(row.assumingMemoryBound(to: UInt8.self), count: w)
        }
        guard bytes.contains(where: { $0 > 128 }) else { throw RetouchError.noPerson }
        return Self(width: w, height: h, bytes: bytes)
    }

    var image: CGImage? {
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

public struct PhotoRetouch: Equatable, Sendable {
    public var strokes: [BrushStroke] = []
    public var person: PersonMask?
    public var blur: CGFloat = 0.55
    public init() {}
    public var empty: Bool { strokes.isEmpty && (person == nil || blur == 0) }
}

public struct RetouchPalette: Sendable {
    public let base: CGImage
    private let soft: CGImage?
    private let mosaic: CGImage?

    static func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ExportError.memory }
        return ctx
    }

    private static func blurred(_ image: CGImage, amount: CGFloat) throws -> CGImage {
        let w = image.width, h = image.height
        let radius = min((min(w,h)-1)/2, max(1, Int(CGFloat(min(w,h)) * 0.019 * amount)))
        guard radius > 0 else { return image }
        let ctx = try bitmap(w,h)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var pixels = vImage_Buffer(data: ctx.data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: ctx.bytesPerRow)
        var temp = vImage_Buffer()
        guard vImageBuffer_Init(&temp, pixels.height, pixels.width, 32, 0) == kvImageNoError else { throw ExportError.memory }
        defer { free(temp.data) }
        let k = UInt32(2 * radius + 1), flags = vImage_Flags(kvImageEdgeExtend)
        guard vImageBoxConvolve_ARGB8888(&pixels, &temp, nil, 0, 0, k, k, nil, flags) == kvImageNoError,
              vImageBoxConvolve_ARGB8888(&temp, &pixels, nil, 0, 0, k, k, nil, flags) == kvImageNoError,
              let result = ctx.makeImage() else { throw ExportError.memory }
        return result
    }

    public init(_ source: CGImage, edits: PhotoRetouch, interactive: Bool = false) throws {
        let w = source.width, h = source.height
        if let mask = edits.person?.image, edits.blur > 0 {
            let ctx = try Self.bitmap(w, h)
            let box = CGRect(x: 0, y: 0, width: w, height: h)
            ctx.draw(try Self.blurred(source, amount: edits.blur), in: box)
            ctx.clip(to: box, mask: mask)
            ctx.setBlendMode(.copy)
            ctx.draw(source, in: box)
            guard let result = ctx.makeImage() else { throw ExportError.memory }
            base = result
        } else { base = source }
        soft = interactive || edits.strokes.contains(where: { $0.kind == .blur })
            ? try Self.blurred(base, amount: 0.65) : nil
        if interactive || edits.strokes.contains(where: { $0.kind == .mosaic }) {
            let k = min(0.5, 44 / CGFloat(min(w,h)))
            let ctx = try Self.bitmap(max(1, Int(CGFloat(w)*k)), max(1, Int(CGFloat(h)*k)))
            ctx.interpolationQuality = .high
            ctx.draw(base, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
            guard let result = ctx.makeImage() else { throw ExportError.memory }
            mosaic = result
        } else { mosaic = nil }
    }

    // 在左上角为原点的照片坐标中绘制。擦除只恢复局部修饰之前的画面。
    public func draw(in ctx: CGContext, size: CGSize, strokes: [BrushStroke]) {
        let box = CGRect(origin: .zero, size: size)
        func paint(_ image: CGImage, pixelated: Bool = false) {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = pixelated ? .none : .high
            ctx.draw(image, in: box)
            ctx.restoreGState()
        }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: box)
        paint(base)
        for stroke in strokes where !stroke.points.isEmpty {
            let diameter = stroke.width * min(size.width, size.height)
            let points = stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            ctx.saveGState()
            if points.count == 1 {
                ctx.addEllipse(in: CGRect(x: points[0].x-diameter/2, y: points[0].y-diameter/2,
                                          width: diameter, height: diameter))
            } else {
                ctx.setLineWidth(diameter)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.addLines(between: points)
                ctx.replacePathWithStrokedPath()
            }
            ctx.clip()
            ctx.setBlendMode(.copy)
            switch stroke.kind {
            case .ink:
                ctx.setFillColor(stroke.color.cgColor)
                ctx.fill(box)
            case .blur: if let soft { paint(soft) }
            case .mosaic: if let mosaic { paint(mosaic, pixelated: true) }
            case .erase: paint(base)
            }
            ctx.restoreGState()
        }
    }
}

extension Placement {
    public func croppedSize(_ size: CGSize) -> CGSize { selection?.frame(in: size).size ?? size }

    // 每张原图只缓存最近一次调色和修饰的缩略图，拖动分割线或调整其他格时可以直接复用。
    private final class Preview {
        weak var source: CGImage?
        let tone: PhotoTone?
        let retouch: PhotoRetouch?
        let image: CGImage

        init(_ source: CGImage, _ placement: Placement, _ image: CGImage) {
            self.source = source
            tone = placement.tone
            retouch = placement.retouch
            self.image = image
        }
    }

    private static let previews: NSCache<NSNumber, Preview> = {
        let cache = NSCache<NSNumber, Preview>()
        cache.totalCostLimit = 160 * 1024 * 1024
        cache.countLimit = GridMode.limit
        return cache
    }()

    func processed(_ source: CGImage, orientation: CGImagePropertyOrientation = .up,
                          preview: Bool) throws -> (CGImage, CGImagePropertyOrientation) {
        guard preview, orientation == .up, tone != nil || retouch != nil else {
            return try renderPhoto(source, orientation: orientation, preview: preview)
        }
        let key = NSNumber(value: UInt(bitPattern: ObjectIdentifier(source)))
        if let cached = Self.previews.object(forKey: key), cached.source === source,
           cached.tone == tone, cached.retouch == retouch {
            return (cached.image, .up)
        }
        let result = try renderPhoto(source, orientation: .up, preview: true)
        let image = result.0
        Self.previews.setObject(Preview(source, self, image), forKey: key, cost: image.bytesPerRow * image.height)
        return result
    }

    private func renderPhoto(_ source: CGImage, orientation: CGImagePropertyOrientation,
                             preview: Bool) throws -> (CGImage, CGImagePropertyOrientation) {
        var image = source
        if let tone {
            guard let result = tone.render(source, preview: preview) else { throw ExportError.memory }
            image = result
        }
        guard let retouch, !retouch.empty else { return (image, orientation) }
        let rotated = orientation.rawValue >= 5
        let scale = preview ? min(1, 2048 / CGFloat(max(image.width,image.height))) : 1
        let w = max(1, Int(CGFloat(rotated ? image.height : image.width)*scale))
        let h = max(1, Int(CGFloat(rotated ? image.width : image.height)*scale))
        let size = CGSize(width: w, height: h)
        let ctx = try RetouchPalette.bitmap(w,h)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        if orientation != .up || scale < 1 {
            ctx.saveGState()
            CanvasRenderer.oriented(image, pixels: size, orientation: orientation, in: ctx)
            ctx.restoreGState()
            guard let upright = ctx.makeImage() else { throw ExportError.memory }
            image = upright
        }
        let palette = try RetouchPalette(image, edits: retouch)
        ctx.clear(CGRect(origin: .zero, size: size))
        palette.draw(in: ctx, size: size, strokes: retouch.strokes)
        guard let output = ctx.makeImage() else { throw ExportError.memory }
        return (output, .up)
    }
}
