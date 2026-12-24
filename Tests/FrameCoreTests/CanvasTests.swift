import CoreGraphics
import Foundation
import Testing
import FrameCore

struct CanvasTests {
    @Test func acceptanceExample() throws {
        var style = CanvasStyle()
        style.studio.sizing = .expanded
        style.margins = Margins(top: 20, bottom: 20, left: 30, right: 30)
        style.borderWidth = 4
        let layout = CanvasLayout(pixels: CGSize(width: 1200, height: 800), style: style)
        #expect(layout.size == CGSize(width: 1268, height: 848))
        #expect(layout.image.origin == CGPoint(x: 34, y: 24))
        #expect(layout.outer == CGRect(x: 30, y: 20, width: 1208, height: 808))
        let data = try JSONEncoder().encode(style)
        #expect(try JSONDecoder().decode(CanvasStyle.self, from: data) == style)
    }

    private func bitmap(_ w: Int, _ h: Int) throws -> CGContext {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: 4 * w, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    // 上半红色，下半透明，便于检验图片方向和描边覆盖范围。
    private func render(_ style: CanvasStyle, scale: Int = 1) throws -> CGContext {
        let source = try bitmap(40, 20)
        source.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        source.fill(CGRect(x: 0, y: 10, width: 40, height: 10))
        let image = try #require(source.makeImage())
        let pixels = CGSize(width: 40, height: 20)
        let size = CanvasLayout(pixels: pixels, style: style).size
        let context = try bitmap(Int(size.width) * scale, Int(size.height) * scale)
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        let transform = context.ctm
        CanvasRenderer.draw(image, pixels: pixels, style: style, in: context)
        #expect(context.ctm == transform)
        return context
    }

    private func rgba(_ context: CGContext, _ x: Int, _ y: Int) -> [UInt8] {
        let ptr = context.data!.assumingMemoryBound(to: UInt8.self) + context.bytesPerRow * y + x * 4
        return Array(UnsafeBufferPointer(start: ptr, count: 4))
    }

    @Test func defaultRetainsSizeOrientationAndAlpha() throws {
        let result = try render(CanvasStyle())
        #expect(result.width == 40 && result.height == 20)
        #expect(rgba(result, 0, 0) == [255, 0, 0, 255])
        #expect(rgba(result, 39, 19) == [0, 0, 0, 0])
    }

    @Test func asymmetricRingAndBackground() throws {
        var style = CanvasStyle()
        style.studio.sizing = .expanded
        style.borderWidth = 3
        style.margins = Margins(top: 2, bottom: 8, left: 4, right: 10)
        style.borderColor = RGBA(0, 0, 1)
        let result = try render(style)
        #expect(result.width == 60 && result.height == 36)
        #expect(rgba(result, 3, 2) == [0, 0, 0, 0])
        #expect(rgba(result, 4, 2) == [0, 0, 255, 255])
        #expect(rgba(result, 7, 5) == [255, 0, 0, 255])
        #expect(rgba(result, 10, 22) == [0, 0, 0, 0])
        #expect(rgba(result, 49, 27) == [0, 0, 255, 255])
        #expect(rgba(result, 50, 28) == [0, 0, 0, 0])
        style.background = .white
        let opaque = try render(style, scale: 2)
        #expect(rgba(opaque, 20, 44) == [255, 255, 255, 255])
        #expect(rgba(opaque, 10, 6) == [0, 0, 255, 255])
        #expect(rgba(opaque, 18, 14) == [255, 0, 0, 255])
    }

    @Test func extremeRadiusAndAlpha() throws {
        var style = CanvasStyle()
        style.studio.sizing = .expanded
        style.radius = Int.max
        style.borderWidth = 4
        style.borderColor = RGBA(0, 0, 0, 0.5)
        let result = try render(style)
        #expect(rgba(result, 0, 0) == [0, 0, 0, 0])
        #expect((127...128).contains(rgba(result, 24, 2)[3]))
        #expect(rgba(result, 24, 6) == [255, 0, 0, 255])
        style.borderWidth = 0
        let clipped = try render(style)
        #expect(rgba(clipped, 0, 0)[3] == 0)
        #expect(rgba(clipped, 20, 0)[3] == 255)
    }
}
