import AppKit
import FrameCore
import Testing
@testable import FrameNote

struct FrameFixture {
    let url: URL
    private let temporaryDirectory: URL?

    func cleanUp() {
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
    }

    // 公开源码不随附个人插画。通用布局测试用带透明开口的色框。
    init(_ frame: BuiltinFrame) throws {
        if BuiltinFrame.available.contains(frame) {
            url = frame.url
            temporaryDirectory = nil
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        temporaryDirectory = dir
        url = dir.appendingPathComponent(frame.rawValue + ".png")
        let context = try #require(CGContext(data: nil, width: 1024, height: 1536, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 0.95, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1536))
        context.clear(CGRect(x: 80, y: 200, width: 864, height: 1216))
        let image = try #require(context.makeImage())
        let bytes = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try bytes.write(to: url)
    }
}

@MainActor
func loadTestPhoto(_ editor: Editor, _ input: PhotoInput, frame: BuiltinFrame) async throws {
    let installed = BuiltinFrame.available.contains(frame)
    editor.load(input, frame: installed ? frame : nil)
    try await EditorTests().waitForImport(editor)
    if !installed {
        let pixels = try #require(editor.photo?.pixels)
        let fixture = try FrameFixture(frame)
        defer { fixture.cleanUp() }
        let choice = FrameChoice.artwork(fixture.url)
        editor.applyFrame(try await choice.preview(on: editor.style, pixels: pixels))
    }
}
