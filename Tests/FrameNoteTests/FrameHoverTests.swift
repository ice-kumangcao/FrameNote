import AppKit
import FrameCore
import Testing
@testable import FrameNote

@MainActor
struct FrameHoverTests {
    private func session() async throws -> Editor {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let editor = Editor(library: StudioLibrary(root: root), automaticLookup: false)
        editor.resize(CGSize(width: 670, height: 720), density: 2)
        editor.load(.clipboard(try StudioTests().sample()))
        try await EditorTests().waitForImport(editor)
        return editor
    }

    private func waitForPreview(_ editor: Editor) async throws -> EditDocument {
        for _ in 0..<400 where editor.framePreview == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        _ = try #require(editor.framePreview)
        return try #require(editor.canvasDocument)
    }

    @Test func previewLeavesSessionAndHistoryIntact() async throws {
        let editor = try await session()
        let original = try #require(editor.document)
        editor.viewport.setZoom(3)
        editor.viewport.move(by: CGPoint(x: 80, y: 90))
        let before = editor.viewport
        let fixture = try FrameFixture(.seaBreeze)
        defer { fixture.cleanUp() }
        let choice = FrameChoice.artwork(fixture.url)
        editor.hoverFrame(choice, inside: true)
        let preview = try await waitForPreview(editor)
        #expect(preview.style.studio.overlay?.name == BuiltinFrame.seaBreeze.rawValue)
        #expect(editor.canvasViewport.manualZoom == nil && editor.canvasViewport.pan == .zero)
        #expect(!editor.modified && !editor.canUndo && editor.library.meta.recent.isEmpty)
        #expect(editor.style == original.style && editor.busy == nil)
        if let destination = ProcessInfo.processInfo.environment["FRAMENOTE_HOVER"] {
            editor.library.items = try BuiltinFrame.available.map { frame in
                LibraryItem(url: frame.url, name: frame.title, kind: .frame, category: frame.category,
                            thumbnail: try Photo(.file(frame.url), previewLimit: 240).preview)
            }
            try await StudioTests().capture(editor, to: URL(fileURLWithPath: destination))
        }
        editor.hoverFrame(choice, inside: false)
        #expect(editor.framePreview == nil && editor.canvasDocument?.style == original.style)
        #expect(editor.canvasViewport.pan == before.pan && editor.canvasViewport.manualZoom == before.manualZoom)
        #expect(!editor.canUndo && !editor.modified)
    }

    @Test func lastHoverWinsAndClickCommitsOnce() async throws {
        let editor = try await session()
        editor.setCanvasMode(.expanded)
        editor.change { $0.margins = Margins(all: 60) }
        editor.addText()
        let original = try #require(editor.document)
        let selected = editor.selectedID
        let first = FrameChoice.preset("拍立得")
        let fixture = try FrameFixture(.islandPost)
        defer { fixture.cleanUp() }
        let url = fixture.url
        let second = FrameChoice.artwork(url)
        editor.hoverFrame(first, inside: true)
        editor.hoverFrame(second, inside: true)
        editor.hoverFrame(first, inside: false)
        let preview = try await waitForPreview(editor)
        #expect(preview.style.studio.overlay?.name == BuiltinFrame.islandPost.rawValue)
        #expect(preview.layout.size == original.photo.pixels && preview.layers != original.layers)
        #expect(editor.layers == original.layers && editor.selectedID == selected)
        editor.useArtwork(url, as: .frame)
        editor.hoverFrame(second, inside: false)
        #expect(editor.framePreview == nil && editor.busy == nil)
        #expect(editor.style == preview.style && editor.layers == preview.layers)
        editor.undo()
        #expect(editor.style == original.style && editor.layers == original.layers)
        editor.hoverFrame(first, inside: true)
        let quick = try await waitForPreview(editor)
        #expect(editor.canRedo)
        editor.preset("拍立得")
        #expect(editor.framePreview == nil && editor.style == quick.style && editor.layers == quick.layers)
        editor.undo()
        #expect(editor.style == original.style && editor.layers == original.layers)
    }

    @Test func cancellationAndReplacement() async throws {
        let editor = try await session()
        let fixture = try FrameFixture(.parade)
        defer { fixture.cleanUp() }
        let choice = FrameChoice.artwork(fixture.url)
        editor.hoverFrame(choice, inside: true)
        editor.hoverFrame(choice, inside: false)
        try await Task.sleep(for: .milliseconds(220))
        #expect(editor.framePreview == nil)
        editor.hoverFrame(choice, inside: true)
        editor.load(.clipboard(try StudioTests().sample()))
        try await EditorTests().waitForImport(editor)
        try await Task.sleep(for: .milliseconds(220))
        #expect(editor.framePreview == nil && editor.style == CanvasStyle())
        editor.hoverFrame(.artwork(URL(fileURLWithPath: "/missing/FrameNote-test.png")), inside: true)
        try await Task.sleep(for: .milliseconds(220))
        #expect(editor.framePreview == nil && editor.library.problem == nil && !editor.modified)
    }

    @Test func importedFrameAndCopyUseSeparateStyles() async throws {
        let editor = try await session()
        editor.resizeCanvas(Paper.four.size(300))
        let original = try #require(editor.document)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let fixture = try FrameFixture(.christmas)
        defer { fixture.cleanUp() }
        try FileManager.default.copyItem(at: fixture.url, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        editor.hoverFrame(.artwork(file), inside: true)
        let preview = try await waitForPreview(editor)
        #expect(preview.style.studio.overlay?.name == file.deletingPathExtension().lastPathComponent)
        #expect(preview.layout.size == original.layout.size)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        editor.copyImage(to: board)
        for _ in 0..<400 where editor.exportStage != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let bytes = try #require(board.data(forType: .png))
        let image = try Photo(.clipboard(bytes)).preview
        let expected = try Photo(.clipboard(ImageExport(original).data())).preview
        #expect(image.dataProvider?.data as Data? == expected.dataProvider?.data as Data?)
        #expect(editor.framePreview == nil && editor.style == original.style)
    }
}
