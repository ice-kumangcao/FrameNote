import AppKit
import Testing
import FrameCore
import SwiftUI
@testable import FrameNote

@MainActor
struct ExportSessionTests {
    private func session() async throws -> Editor {
        let editor = Editor()
        let drawing = ImageRenderer(content: Landscape().frame(width: 800, height: 500))
        let source = try #require(drawing.cgImage)
        let data = try #require(NSBitmapImageRep(cgImage: source).representation(using: .png, properties: [:]))
        editor.load(.clipboard(data))
        try await EditorTests().waitForImport(editor)
        _ = try #require(editor.document)
        editor.resize(CGSize(width: 600, height: 450), density: 1)
        editor.change {
            $0.studio.sizing = .expanded
            $0.margins = Margins(top: 36, bottom: 92, left: 36, right: 36)
            $0.radius = 27
            $0.borderWidth = 5
            $0.borderColor = RGBA(0.13, 0.22, 0.34)
        }
        editor.addText()
        editor.updateText {
            $0.content = "山海之间    ·    2026"
            $0.fontSize = 30
            $0.color = RGBA(0.13, 0.22, 0.34)
        }
        editor.addText()
        editor.updateText {
            $0.content = "Blue Hour"
            $0.family = "Georgia"
            $0.italic = true
            $0.position = CGPoint(x: 228, y: 178)
            $0.fontSize = 55
            $0.rotation = -8
            $0.color = RGBA(0.08, 0.19, 0.38)
        }
        return editor
    }

    private func wait(_ editor: Editor) async throws {
        for _ in 0..<400 {
            if editor.exportStage == nil { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("等待导出完成超时")
    }

    @Test func copyAndSaveSamePixels() async throws {
        let editor = try await session()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        editor.copyImage(to: board)
        try await wait(editor)
        let clipboard = try #require(board.data(forType: .png))
        #expect(editor.exportError == nil && editor.modified)
        let pasted = try Photo(.clipboard(clipboard))
        #expect(pasted.pixels == CGSize(width: 882, height: 638))
        editor.viewport.setZoom(3.5)
        editor.resize(CGSize(width: 320, height: 240), density: 2)
        editor.viewport.move(by: CGPoint(x: 50, y: 20))
        editor.select(nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        editor.startExport(.file(file), options: ExportOptions())
        try await wait(editor)
        let saved = try Data(contentsOf: file)
        let output = try Photo(.clipboard(saved))
        #expect(output.pixels == pasted.pixels)
        let a = try #require(output.preview.dataProvider?.data) as Data
        let b = try #require(pasted.preview.dataProvider?.data) as Data
        #expect(a == b)
        #expect(!editor.modified && editor.canUndo && editor.exportError == nil)
        editor.change { $0.radius = 1 }
        #expect(editor.modified)
        editor.undo()
        #expect(!editor.modified)
    }

    @Test func cancelBeforeCommit() async throws {
        let editor = try await session()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.setString("未复制", forType: .string))
        editor.copyImage(to: board)
        editor.cancelExport()
        try await wait(editor)
        #expect(board.string(forType: .string) == "未复制")
        #expect(editor.exportError == nil && editor.canExport && editor.modified)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        editor.startExport(.file(url), options: ExportOptions(format: .jpeg))
        editor.cancelExport()
        try await wait(editor)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(editor.modified && editor.canExport)
    }

    @Test func failedWritePreservesSession() async throws {
        let editor = try await session()
        let original = editor.layers
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/no.png")
        editor.startExport(.file(url), options: ExportOptions())
        try await wait(editor)
        #expect(editor.exportError != nil && editor.canExport && editor.modified)
        #expect(editor.layers == original)
    }

    @Test func panelUpdatesFileExtension() {
        let settings = ExportSettings(ExportOptions())
        let panel = NSSavePanel()
        settings.panel = panel
        panel.nameFieldStringValue = "山海.2026.png"
        settings.setFormat(.jpeg)
        #expect(panel.allowedContentTypes == [.jpeg])
        #expect(panel.nameFieldStringValue == "山海.2026.jpg")
        settings.setFormat(.png)
        #expect(panel.allowedContentTypes == [.png])
        #expect(panel.nameFieldStringValue == "山海.2026.png")
    }

    @Test func sampleFiles() async throws {
        let editor = try await session()
        let doc = try #require(editor.document)
        let settings = ExportSettings(ExportOptions())
        settings.setFormat(.jpeg)
        #expect(settings.options.format == .jpeg)
        guard let dir = ProcessInfo.processInfo.environment["FRAMENOTE_EXPORT_SAMPLES"] else { return }
        let url = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for type: ExportOptions.Format in [.png, .jpeg] {
            settings.setFormat(type)
            let export = ImageExport(doc, options: settings.options)
            let file = url.appendingPathComponent(type == .jpeg ? "sample.jpg" : "sample.png")
            try export.write(export.data(), to: file)
        }
        let view = ExportAccessory(settings: settings, document: doc)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 158),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        host.displayIfNeeded()
        let raster = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: raster)
        try raster.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("accessory.png"))
    }
}
