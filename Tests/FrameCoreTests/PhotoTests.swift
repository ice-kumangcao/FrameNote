import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import FrameCore

struct PhotoTests {
    func fixture(_ type: UTType, orientation: Int = 1) throws -> Data {
        let ctx = try #require(CGContext(data: nil, width: 240, height: 120, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 0.1, green: 0.6, blue: 0.8, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        let image = try #require(ctx.makeImage())
        let data = NSMutableData()
        let out = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(out))
        return data as Data
    }

    @Test func clipboardAndPreviewLimit() throws {
        let image = try Photo(.clipboard(fixture(.png)), previewLimit: 60)
        #expect(image.pixels == CGSize(width: 240, height: 120))
        #expect(image.preview.width == 60)
        #expect(image.preview.height == 30)
        #expect(image.format == "PNG")
    }

    @Test func rotatedJPEGFromDisk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        defer { try? FileManager.default.removeItem(at: file) }
        try fixture(.jpeg, orientation: 6).write(to: file)
        let image = try Photo(.file(file))
        #expect(image.pixels == CGSize(width: 120, height: 240))
        #expect(image.preview.width == 120)
        #expect(image.preview.height == 240)
        #expect(image.title == file.lastPathComponent)
    }

    @Test func rejectsInvalidData() {
        #expect(throws: PhotoError.unreadable) { try Photo(.clipboard(Data("broken".utf8))) }
    }
}
