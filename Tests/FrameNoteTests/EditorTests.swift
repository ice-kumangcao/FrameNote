import AppKit
import Testing
@testable import FrameNote

@MainActor
struct EditorTests {
    func waitForImport(_ editor: Editor) async throws {
        for _ in 0..<200 {
            if !editor.loading { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Import timed out")
    }

    @Test func pasteAndRecover() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let editor = Editor()
        editor.paste(from: board)
        #expect(editor.error != nil)
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40,
            pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        board.clearContents()
        #expect(board.setData(png, forType: .png))
        editor.resize(CGSize(width: 800, height: 600), density: 2)
        editor.paste(from: board)
        try await waitForImport(editor)
        #expect(editor.error == nil)
        #expect(editor.photo?.pixels == CGSize(width: 40, height: 32))
        editor.viewport.setZoom(1)
        editor.load(.clipboard(Data([0])))
        try await waitForImport(editor)
        #expect(editor.error != nil)
        #expect(editor.photo?.pixels == CGSize(width: 40, height: 32))
        #expect(editor.viewport.manualZoom == 1)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try png.write(to: file)
        board.clearContents()
        #expect(board.writeObjects([file as NSURL]))
        editor.load(.clipboard(Data([0])))
        editor.paste(from: board)
        try await waitForImport(editor)
        #expect(editor.photo?.title == file.lastPathComponent)
        #expect(editor.error == nil)
        #expect(editor.viewport.manualZoom == nil)
    }
}

extension EditorTests {
    private func makeEditor() async throws -> Editor {
        let editor = Editor()
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200,
            pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        editor.resize(CGSize(width: 800, height: 600), density: 2)
        editor.load(.clipboard(png))
        try await waitForImport(editor)
        _ = try #require(editor.document)
        return editor
    }

    @Test func sliderUndoAndReset() async throws {
        let editor = try await makeEditor()
        editor.setLinked(false)
        editor.change { $0.studio.sizing = .expanded; $0.margins = .init(top: 20, bottom: 20, left: 30, right: 30) }
        editor.beginSlider()
        for n in 1...4 { editor.change { $0.borderWidth = n } }
        editor.endSlider()
        #expect(editor.viewport.image == CGSize(width: 1268, height: 848))
        #expect(editor.viewport.manualZoom == nil)
        editor.undo()
        #expect(editor.style.borderWidth == 0)
        #expect(editor.style.margins.left == 30)
        editor.undo()
        #expect(!editor.canUndo && editor.canRedo)
        editor.redo()
        editor.redo()
        #expect(editor.style.borderWidth == 4 && !editor.canRedo)
        editor.resetStyle()
        #expect(editor.viewport.image == CGSize(width: 1200, height: 800))
        editor.undo()
        #expect(!editor.linked && editor.style.borderWidth == 4)
        editor.setLinked(true)
        #expect(editor.style.margins.uniform && editor.style.margins.left == 20)
        #expect(!editor.canRedo)
    }

    @Test func editAndReplace() async throws {
        let editor = try await makeEditor()
        editor.viewport.setZoom(2)
        editor.change { $0.margins = .init(all: 80) }
        editor.viewport.move(by: CGPoint(x: 999, y: 999))
        editor.resetStyle()
        #expect(editor.viewport.pan == CGPoint(x: 200, y: 100))
        #expect(editor.viewport.manualZoom == 2)
        editor.undo()
        editor.load(.clipboard(Data()))
        try await waitForImport(editor)
        #expect(editor.style.margins.top == 80 && editor.canUndo)
        let original = try #require(editor.photo)
        editor.load(original.input)
        try await waitForImport(editor)
        #expect(editor.pendingPhoto != nil)
        editor.resolveReplacement(discard: true)
        #expect(editor.style.margins.top == 0)
        #expect(!editor.canUndo && !editor.canRedo && editor.linked)
        #expect(editor.viewport.manualZoom == nil)
    }
}

extension EditorTests {
    @Test func layerOrderAndHistory() async throws {
        let editor = try await makeEditor()
        editor.addText()
        let id = try #require(editor.selectedID)
        editor.typeText("中", in: id)
        editor.typeText("中文\nEnglish", in: id)
        editor.endTyping()
        editor.undo()
        #expect(editor.selected?.content == "添加文字")
        editor.redo()
        #expect(editor.selected?.content == "中文\nEnglish")
        let center = try #require(editor.selected?.position)
        editor.duplicateText()
        let copy = try #require(editor.selectedID)
        #expect(id != copy)
        editor.updateText { $0.position = center }
        #expect(editor.document?.hit(at: center)?.id == copy)
        editor.reorder(-1)
        #expect(editor.document?.hit(at: center)?.id == id)
        editor.deleteText()
        #expect(editor.layers.map(\.id) == [id])
        editor.change { $0.borderWidth = 10 }
        editor.undo()
        #expect(editor.style.borderWidth == 0 && editor.layers.count == 1)
        editor.undo()
        #expect(editor.layers.map(\.id) == [copy, id] && editor.selectedID == copy)
        editor.undo()
        #expect(editor.layers.map(\.id) == [id, copy])
        editor.redo()
        editor.redo()
        editor.redo()
        #expect(editor.style.borderWidth == 10 && editor.layers.map(\.id) == [id])
    }

    @Test func dragAndSnapHistory() async throws {
        let editor = try await makeEditor()
        editor.addText()
        let center = try #require(editor.selected?.position)
        for density: CGFloat in [1, 2] {
            editor.resize(CGSize(width: 800, height: 600), density: density)
            editor.viewport.setZoom(1.5)
            let grab = CGPoint(x: center.x + 3, y: center.y - 2)
            let start = editor.viewport.canvasPoint(grab)
            editor.beginMove(at: start)
            editor.moveText(to: CGPoint(x: start.x + 2, y: start.y + 1), snap: true)
            #expect(editor.snapX && editor.snapY && editor.selected?.position == center)
            editor.moveText(to: CGPoint(x: start.x + 2, y: start.y + 1), snap: false)
            #expect(!editor.snapX && !editor.snapY && editor.selected?.position != center)
            let end = editor.viewport.canvasPoint(CGPoint(x: grab.x + 100, y: grab.y + 25))
            editor.moveText(to: end, snap: true)
            editor.finishAction()
            #expect(editor.selected?.position == CGPoint(x: center.x + 100, y: center.y + 25))
            editor.undo()
            #expect(editor.selected?.position == center)
        }
    }

    @Test func replacementCancellation() async throws {
        let editor = try await makeEditor()
        let photo = try #require(editor.photo)
        editor.addText()
        let id = editor.selectedID
        editor.load(photo.input)
        try await waitForImport(editor)
        #expect(editor.pendingPhoto != nil)
        editor.resolveReplacement(discard: false)
        #expect(editor.pendingPhoto == nil && editor.selectedID == id && editor.canUndo)
        editor.load(photo.input)
        try await waitForImport(editor)
        editor.resolveReplacement(discard: true)
        #expect(editor.layers.isEmpty && editor.selected == nil && !editor.canUndo)
    }
}

extension EditorTests {
    @Test func inputCommandsStayInTextView() async throws {
        let editor = try await makeEditor()
        editor.addText()
        let id = try #require(editor.selectedID)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.setString("海边\nXYZ", forType: .string))
        let field = NSTextView()
        field.isRichText = false
        let coordinator = LayerInput.Coordinator(editor: editor, id: id)
        field.delegate = coordinator
        field.string = "替换"
        field.selectAll(nil)
        editor.pasteCommand(responder: field, board: board)
        #expect(field.string == "海边\nXYZ")
        #expect(editor.selected?.content == field.string)
        field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
        field.deleteBackward(nil)
        #expect(field.string == "海边\nXY")
        #expect(editor.selected?.content == field.string && editor.layers.count == 1)
        #expect(editor.error == nil && !editor.loading && editor.pendingPhoto == nil)
        editor.undo()
        #expect(editor.selected?.content == "海边\nXYZ")
        editor.undo()
        #expect(editor.selected?.content == "添加文字")
    }

    @Test func shrinkingFrameKeepsCaptionReachable() async throws {
        let editor = try await makeEditor()
        editor.change { $0.studio.sizing = .expanded; $0.margins.bottom = 200 }
        editor.addText()
        let original = try #require(editor.selected?.position)
        #expect(original.y == 900)
        editor.beginSlider()
        editor.change { $0.margins.bottom = 0 }
        #expect(try #require(editor.selected?.position.y) < 800)
        editor.change { $0.margins.bottom = 200 }
        editor.endSlider()
        #expect(editor.selected?.position == original)
    }
}
