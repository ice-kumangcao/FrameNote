import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ExportOptions: Sendable {
    public enum Format: String, Sendable { case png = "PNG", jpeg = "JPEG" }
    public var format: Format
    public var quality: Int
    public var matte: RGBA

    public init(format: Format = .png, quality: Int = 90, matte: RGBA = .white) {
        self.format = format
        self.quality = quality
        self.matte = matte
    }
}

public enum ExportError: LocalizedError, Equatable {
    case original, unavailable, changed, tooLarge, memory, encode, clipboard
    public var errorDescription: String? {
        switch self {
        case .original: return "不能覆盖正在编辑的原图。请更换文件名或保存位置。"
        case .unavailable: return "无法读取原图。请确认文件仍在原位置且可访问。"
        case .changed: return "原图自打开后已发生变化。请重新打开图片核对内容。"
        case .tooLarge: return "画布尺寸超出可导出范围。请减小画布尺寸或切换到普通拼接。"
        case .memory: return "合成这张图片需要的内存过多。请减小画布或使用较小的原图。"
        case .encode: return "无法编码图片。请检查画布大小或尝试另一种格式。"
        case .clipboard: return "无法写入剪贴板，请重试或导出到文件。"
        }
    }
}

/// 导出只接收文档快照，与预览分辨率、窗口、缩放、选择状态无关。
public struct ImageExport: Sendable {
    public enum Stage: Int, Sendable { case reading, drawing, encoding, writing }
    public let size: CGSize
    public let options: ExportOptions
    private let input: PhotoInput
    private let stamp: SourceStamp?
    private let pixels: CGSize
    private let style: CanvasStyle
    private let layers: [TextLayer]
    private let watermark: [String]

    public init(_ document: EditDocument, options: ExportOptions = ExportOptions()) {
        size = document.layout.size
        input = document.photo.input
        stamp = document.photo.stamp
        pixels = document.photo.pixels
        style = document.style
        layers = document.layers
        watermark = document.watermarkLines
        self.options = options
    }

    public func validate() throws {
        let maxSide: CGFloat = options.format == .jpeg ? 65500 : 65535
        guard size.width >= 1, size.height >= 1, size.width <= maxSide, size.height <= maxSide else {
            throw ExportError.tooLarge
        }
        // 预估源解码、合成位图及编码临时缓存的峰值。先用浮点面积判断再分配。
        let budget = min(ProcessInfo.processInfo.physicalMemory / 3, 3 * 1024 * 1024 * 1024)
        // 附图逐格解码，取其中峰值。调色有一张 RGBA 位图，锐化另需一张临时位图。
        let mainArea = pixels.width * pixels.height
        var peak = mainArea * 8
        for index in 0..<style.studio.grid.count {
            let extra = style.studio.extra(at: index)
            let tone = style.studio.placements[index].tone
            let editing = style.studio.placements[index].retouch != nil
            let buffers: CGFloat = editing ? 24 : (tone == nil ? 0 : ((tone?.sharpness ?? 0) > 0 ? 8 : 4))
            if let extra {
                let area = extra.size.width * extra.size.height
                peak = max(peak, mainArea * 4 + area * (4 + buffers))
            } else {
                peak = max(peak, mainArea * (4 + buffers))
            }
        }
        let estimate = peak + size.width * size.height * 12
        guard estimate <= CGFloat(budget) else { throw ExportError.memory }
    }

    private func checkFile() throws {
        guard case let .file(url) = input else { return }
        guard let actual = try? SourceStamp(url: url) else { throw ExportError.unavailable }
        guard stamp == actual else { throw ExportError.changed }
    }

    public func checkDestination(_ url: URL) throws {
        let destination = url.resolvingSymlinksInPath().standardizedFileURL
        let other = try? SourceStamp(url: url)
        for case let art? in style.studio.others {
            if art.sourceURL?.resolvingSymlinksInPath().standardizedFileURL == destination {
                throw ExportError.original
            }
            if let stamp = art.sourceStamp, let other,
               stamp.device == other.device && stamp.inode == other.inode { throw ExportError.original }
        }
        guard case let .file(original) = input else { return }
        if original.resolvingSymlinksInPath().standardizedFileURL == destination {
            throw ExportError.original
        }
        if let stamp, let other,
           stamp.device == other.device && stamp.inode == other.inode { throw ExportError.original }
    }

    private func decode() throws -> (CGImage, CGImagePropertyOrientation) {
        try checkFile()
        let source: CGImageSource?
        switch input {
        case .file(let file): source = CGImageSourceCreateWithURL(file as CFURL, nil)
        case .clipboard(let data): source = CGImageSourceCreateWithData(data as CFData, nil)
        }
        let result = try Self.decodeFrame(source, pixels: pixels)
        try checkFile()
        return result
    }

    private static func decodeFrame(_ source: CGImageSource?, pixels: CGSize) throws -> (CGImage, CGImagePropertyOrientation) {
        guard let source, let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { throw ExportError.unavailable }
        let orientation = CGImagePropertyOrientation(rawValue: props[kCGImagePropertyOrientation] as? UInt32 ?? 1) ?? .up
        let expected = orientation.rawValue >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        guard pixels == expected else { throw ExportError.changed }
        let flags = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, flags),
              image.width == width, image.height == height,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw ExportError.unavailable }
        return (image, orientation)
    }

    private func draw(_ image: CGImage, orientation: CGImagePropertyOrientation) throws -> CGImage {
        let alpha: CGImageAlphaInfo = options.format == .png ? .premultipliedLast : .noneSkipLast
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                 bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)
        else { throw ExportError.memory }
        let bounds = CGRect(origin: .zero, size: size)
        if options.format == .jpeg {
            var color = options.matte
            color.alpha = 1
            context.setFillColor(color.cgColor)
            context.fill(bounds)
        } else {
            context.clear(bounds)
        }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        try CanvasRenderer.draw(image, pixels: pixels, style: style, layers: layers,
                            watermark: watermark, orientation: orientation, in: context) { art, placement in
            try Task.checkCancellation()
            // 拼图附图和主图走同一条原始帧解码路径，保留 EXIF 方向，避免预览图尺寸限制。
            return try autoreleasepool {
                let frame: (CGImage, CGImagePropertyOrientation)
                if let art {
                    frame = try Self.decodeFrame(CGImageSourceCreateWithData(art.data as CFData, nil), pixels: art.size)
                } else {
                    frame = (image, orientation)
                }
                return try placement.processed(frame.0, orientation: frame.1, preview: false)
            }
        }
        guard let result = context.makeImage() else { throw ExportError.memory }
        return result
    }

    public func data(progress: (Stage) -> Void = { _ in }) throws -> Data {
        try validate()
        let output = try autoreleasepool {
            progress(.reading)
            try Task.checkCancellation()
            let (image, orientation) = try decode()
            progress(.drawing)
            try Task.checkCancellation()
            return try draw(image, orientation: orientation)
        }
        progress(.encoding)
        try Task.checkCancellation()
        let bytes = NSMutableData()
        let type: UTType = options.format == .png ? .png : .jpeg
        guard let dest = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil)
        else { throw ExportError.encode }
        var props: [CFString: Any] = [kCGImagePropertyDPIWidth: style.studio.ppi, kCGImagePropertyDPIHeight: style.studio.ppi]
        if options.format == .jpeg {
            props[kCGImageDestinationLossyCompressionQuality] = Double(max(1, min(100, options.quality))) / 100
        }
        CGImageDestinationAddImage(dest, output, props as CFDictionary)
        guard CGImageDestinationFinalize(dest), bytes.length > 0 else { throw ExportError.encode }
        try Task.checkCancellation()
        return bytes as Data
    }

    public func write(_ data: Data, to url: URL) throws {
        try checkDestination(url)
        try checkFile()
        try data.write(to: url, options: .atomic)
    }
}
