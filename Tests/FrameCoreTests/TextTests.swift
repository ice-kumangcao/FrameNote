import Testing
import Foundation
import CoreGraphics
import FrameCore

struct TextTests {
    @Test func layoutAndRotation() throws {
        var layer = TextLayer(content: "海边日记   SUNSET", position: CGPoint(x: 320, y: 240))
        layer.fontSize = 32
        let single = TextLayout(layer)
        #expect(single.size.width > 150 && single.size.height >= 32)
        let right = CGPoint(x: 390, y: 240)
        #expect(single.contains(right))
        layer.rotation = 90
        let rotated = TextLayout(layer)
        #expect(!rotated.contains(right))
        #expect(rotated.contains(CGPoint(x: 320, y: 310)))
        layer.content += "\r\n\n20:30"
        layer.italic = true
        layer.bold = true
        layer.alignment = .right
        layer.color = RGBA(0.4, 0.6, 0.8, 0.7)
        #expect(TextLayout(layer).size.height >= single.size.height * 2.5)
        let bytes = try JSONEncoder().encode(layer)
        #expect(try JSONDecoder().decode(TextLayer.self, from: bytes) == layer)
        #expect(layer.duplicate().id != layer.id)
    }

    @Test func transformsRoundTrip() {
        let point = CGPoint(x: 427.5, y: 133)
        for scale: CGFloat in [1, 2] {
            for zoom: CGFloat in [0.25, 1, 3] {
                let view = Viewport(image: CGSize(width: 800, height: 500),
                                    canvas: CGSize(width: 500, height: 300), density: scale,
                                    manualZoom: zoom, pan: CGPoint(x: -15, y: 70))
                let result = view.documentPoint(view.canvasPoint(point))
                #expect(abs(result.x - point.x) < 0.0001)
                #expect(abs(result.y - point.y) < 0.0001)
            }
        }
    }

    private func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
        try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    @Test func drawCaptionAndAlpha() throws {
        let source = try bitmap(300, 100)
        let image = try #require(source.makeImage())
        var style = CanvasStyle()
        style.studio.sizing = .expanded
        style.margins.bottom = 120
        style.radius = 50
        var layer = TextLayer(content: "山海 Mountain\n2026", position: CGPoint(x: 150, y: 160))
        layer.fontSize = 24
        layer.color = RGBA(1, 0, 0, 0.5)
        layer.rotation = 12
        for scale in [1, 2] {
            let output = try bitmap(300 * scale, 220 * scale)
            output.translateBy(x: 0, y: CGFloat(output.height))
            output.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            CanvasRenderer.draw(image, pixels: CGSize(width: 300, height: 100), style: style,
                                layers: [layer], in: output)
            let ptr = try #require(output.data?.assumingMemoryBound(to: UInt8.self))
            var count = 0, alpha = 0, minX = output.width, maxX = 0, minY = output.height, maxY = 0
            for y in 0..<output.height {
                for x in 0..<output.width {
                    let a = Int(ptr[y * output.bytesPerRow + 4 * x + 3])
                    if a > 0 {
                        count += 1
                        alpha = max(a, alpha)
                        minX = min(minX, x); maxX = max(maxX, x)
                        minY = min(minY, y); maxY = max(maxY, y)
                    }
                }
            }
            #expect(count > 300 * scale * scale)
            #expect((126...130).contains(alpha))
            #expect(minY > 100 * scale && maxY < 220 * scale)
            #expect(abs((minX + maxX) / (2 * scale) - 150) < 10)
            #expect(abs((minY + maxY) / (2 * scale) - 160) < 10)
        }
    }
}
