import AppKit
import FrameCore
import Testing
@testable import FrameNote

@MainActor
struct RestoreOriginalTests {
    @Test func restoreAllInOneUndoStep() async throws {
        let editor = try await StudioTests().session(frame: .seaBreeze)
        let original = try #require(editor.photo)
        let frame = try #require(editor.style.studio.overlay)
        editor.resizeCanvas(Paper.six.size(300))
        editor.studio {
            $0.grid = .horizontal
            $0.others[0] = frame
            $0.placements[0].angle = 90
            $0.placements[1].zoom = 2
            $0.stickers = [Sticker(frame)]
            $0.surface = .grid
            $0.background = frame
            $0.watermark = Watermark()
        }
        editor.editCaption { $0.site = "手选地点"; $0.time = "12:00" }
        editor.activeCell = 1
        editor.addText()
        let selected = try #require(editor.selectedID)
        editor.typeText("旅行日记", in: selected)
        editor.viewport.setZoom(3)
        editor.viewport.move(by: CGPoint(x: 40, y: 20))
        let before = try #require(editor.document)
        let session = editor.sessionID
        editor.hoverFrame(.preset("拍立得"), inside: true)
        editor.restoreOriginal()
        let restored = try #require(editor.document)
        #expect(editor.sessionID == session && restored.photo.preview === original.preview)
        #expect(restored.style == CanvasStyle() && restored.layers.isEmpty)
        #expect(restored.captionEdits == CaptionEdits() && restored.watermarkLines.isEmpty)
        #expect(editor.viewport.image == original.pixels && editor.viewport.manualZoom == nil && editor.viewport.pan == .zero)
        #expect(editor.selectedID == nil && editor.stickerID == nil && editor.focusRequest == nil)
        #expect(!editor.dragPhoto && editor.linked && editor.activeCell == 0)
        #expect(!editor.canRestoreOriginal && !editor.modified && editor.canUndo)
        let clean = try ImageExport(EditDocument(photo: original)).data()
        let output = try ImageExport(restored).data()
        let a = try Photo(.clipboard(clean)).preview
        let b = try Photo(.clipboard(output)).preview
        #expect(a.dataProvider?.data as Data? == b.dataProvider?.data as Data?)
        #expect(editor.framePreview == nil)
        editor.restoreOriginal()
        editor.undo()
        #expect(editor.style == before.style && editor.layers == before.layers)
        #expect(editor.selectedID == selected && editor.document?.captionEdits == before.captionEdits)
        editor.redo()
        #expect(editor.style == CanvasStyle() && editor.layers.isEmpty && !editor.modified)
    }

    @Test func availabilityAndExportedEdits() async throws {
        let editor = Editor(automaticLookup: false)
        #expect(!editor.canRestoreOriginal)
        editor.load(.clipboard(try StudioTests().sample()))
        try await EditorTests().waitForImport(editor)
        #expect(!editor.canRestoreOriginal)
        editor.addText()
        let edited = try #require(editor.document)
        editor.markExported(edited)
        #expect(!editor.modified && editor.canRestoreOriginal)
        editor.busy = "批量导出"
        editor.restoreOriginal()
        #expect(!editor.canRestoreOriginal && editor.layers == edited.layers)
        editor.busy = nil
        editor.restoreOriginal()
        editor.undo()
        #expect(!editor.modified && editor.layers == edited.layers)
    }

    @Test func pendingManualLookupCannotRestoreClearedEdits() async throws {
        let editor = Editor(automaticLookup: false)
        editor.load(.clipboard(try WatermarkSessionTests().fixture()))
        try await EditorTests().waitForImport(editor)
        editor.editCaption { $0.site = "地点" }
        #expect(editor.canRestoreOriginal)
        editor.lookupPlace { _ in
            await Task.yield()
            return PlaceResult(city: "杭州市", site: "西湖")
        }
        let pending = try #require(editor.lookupTask)
        editor.restoreOriginal()
        await pending.value
        #expect(!editor.lookingUp && !editor.modified && editor.document?.captionEdits == CaptionEdits())
        editor.undo()
        #expect(editor.document?.captionEdits.site == "地点")
    }
}
