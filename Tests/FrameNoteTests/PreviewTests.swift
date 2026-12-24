import AppKit
import SwiftUI
import Testing
@testable import FrameNote

@MainActor
struct PreviewTests {
    @Test func previewLayout() async throws {
        let editor = Editor()
        let renderer = ImageRenderer(content: Landscape().frame(width: 1200, height: 800))
        let image = try #require(renderer.cgImage)
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        editor.load(.clipboard(data))
        try await EditorTests().waitForImport(editor)
        editor.resize(CGSize(width: 757, height: 665), density: 2)
        editor.setLinked(false)
        editor.change {
            $0.studio.sizing = .expanded
            $0.margins = .init(top: 56, bottom: 132, left: 56, right: 56)
            $0.background = .white
            $0.radius = 48
            $0.borderWidth = 8
            $0.borderColor = .init(0.19, 0.21, 0.25)
        }
        let document = try #require(editor.document)
        let preview = CanvasPreview(document: document, viewport: editor.viewport)
            .frame(width: 757, height: 665)
        let result = try #require(ImageRenderer(content: preview).cgImage)
        let rep = NSBitmapImageRep(cgImage: result)
        let paper = try #require(rep.colorAt(x: 60, y: 330)?.usingColorSpace(.sRGB))
        #expect(paper.redComponent > 0.9 && paper.greenComponent > 0.9)
        let sky = try #require(rep.colorAt(x: 300, y: 165)?.usingColorSpace(.sRGB))
        #expect(sky.blueComponent > sky.redComponent)
        let shore = try #require(rep.colorAt(x: 540, y: 475)?.usingColorSpace(.sRGB))
        #expect(shore.redComponent < 0.3)
        editor.addText()
        editor.updateText {
            $0.content = "Blue Hour"
            $0.family = "Georgia"
            $0.fontSize = 76
            $0.italic = true
            $0.position = CGPoint(x: 320, y: 260)
            $0.rotation = -8
            $0.color = .init(0.08, 0.19, 0.38)
        }
        editor.addText()
        editor.updateText {
            $0.content = "山海之间   ·   2026"
            $0.fontSize = 42
            $0.color = .init(0.1, 0.19, 0.32)
        }
        editor.focusRequest = nil
        #expect(editor.selected?.position.y == 938)
        if let destination = ProcessInfo.processInfo.environment["FRAMENOTE_SNAPSHOT"] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            let host = NSHostingView(rootView: EditorView(editor: editor).frame(width: 1040, height: 700))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            host.displayIfNeeded()
            let raster = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: raster)
            try raster.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: destination))
        }
    }
}
