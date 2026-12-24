import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PhotoInput: Sendable {
    case file(URL)
    case clipboard(Data)
}

public enum PhotoError: LocalizedError {
    case unreadable, empty
    public var errorDescription: String? {
        switch self {
        case .unreadable: return "无法读取图片。请检查文件是否完整，或尝试 PNG、JPEG、HEIC 等格式。"
        case .empty: return "剪贴板中没有图片。请先复制一张图片或在访达中复制图片文件。"
        }
    }
}

/// 用设备与文件编号识别别名，用大小和修改时间检查导入后是否发生变化。
struct SourceStamp: Equatable, Sendable {
    let device, inode, length: UInt64
    let modified: Date

    init(url: URL) throws {
        let values = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        guard let device = values[.systemNumber] as? NSNumber,
              let inode = values[.systemFileNumber] as? NSNumber,
              let length = values[.size] as? NSNumber,
              let modified = values[.modificationDate] as? Date else { throw PhotoError.unreadable }
        self.device = device.uint64Value
        self.inode = inode.uint64Value
        self.length = length.uint64Value
        self.modified = modified
    }
}

public struct Photo {
    public let input: PhotoInput
    public let title: String
    public let format: String
    public let pixels: CGSize
    public let preview: CGImage
    public let capture: CaptureInfo
    public var dateTaken: String? { capture.date }
    let stamp: SourceStamp?

    // 系统类型服务不可用时仍能识别 ImageIO 已确认的常用格式。
    public static let supportedTypes: [UTType] = [.png, .jpeg, .heic, .heif, .tiff, .gif, .webP, .bmp]

    public init(_ input: PhotoInput, previewLimit: Int = 8192) throws {
        self.input = input
        let source: CGImageSource?
        switch input {
        case let .file(url):
            stamp = try SourceStamp(url: url)
            title = url.lastPathComponent
            source = CGImageSourceCreateWithURL(url as CFURL, nil)
        case let .clipboard(data):
            stamp = nil
            title = "剪贴板图片"
            source = CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let source, CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source),
              let uti = UTType(type as String), Self.supportedTypes.contains(uti) || uti.conforms(to: .image),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw PhotoError.unreadable }
        capture = CaptureInfo(properties:props)
        format = uti.preferredFilenameExtension?.uppercased() ?? "图片"
        let rotated = (5...8).contains(props[kCGImagePropertyOrientation] as? Int ?? 1)
        pixels = rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(previewLimit, max(width, height))
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw PhotoError.unreadable }
        preview = cg
    }
}
