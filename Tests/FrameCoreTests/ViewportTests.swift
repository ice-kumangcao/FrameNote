import CoreGraphics
import Testing
import FrameCore

struct ViewportTests {
    var view = Viewport(image: CGSize(width: 4000, height: 2000),
                        canvas: CGSize(width: 1080, height: 800), density: 2)

    @Test mutating func fitAndActualPixels() {
        #expect(view.frame == CGRect(x: 40, y: 150, width: 1000, height: 500))
        view.setZoom(1)
        #expect(view.frame.width == 2000)
        view.density = 1
        #expect(view.frame.width == 4000)
        view.setZoom(nil)
        view.canvas.width = 880
        #expect(view.frame.width == 800)
    }

    @Test mutating func anchorAndPan() {
        view.setZoom(1)
        view.setZoom(2, anchor: CGPoint(x: 600, y: 450))
        #expect(view.pan == CGPoint(x: -60, y: -50))
        view.move(by: CGPoint(x: -1e6, y: 1e6))
        #expect(view.frame.maxX == view.canvas.width)
        #expect(view.frame.minY == 0)
        view.setZoom(nil)
        #expect(view.pan == .zero)
    }

    @Test mutating func zoomLimits() {
        view.setZoom(200)
        #expect(view.zoom == 16)
        view.setZoom(-1)
        #expect(view.zoom == 0.05)
        view.move(by: CGPoint(x: 100, y: 200))
        #expect(view.pan == .zero)
    }
}
