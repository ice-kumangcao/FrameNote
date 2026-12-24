import AppKit
import FrameCore
import SwiftUI
import Testing
@testable import FrameNote

@MainActor
struct PhotoWorkshopTests {
    @Test func cropGeometryAndFreeze() {
        let display = CGSize(width: 600, height: 400)
        for ratio in CropRatio.allCases {
            let rect = ratio.centered(in: display)
            #expect(PhotoCrop.full.contains(rect))
            let drag = CropDrag(CGPoint(x: rect.minX, y: rect.minY), rect: rect, display: display)
            let aspect = ratio.normalized(in: display)
            let next = drag.moved(to: CGPoint(x: 0.35, y: 0.36), aspect: aspect)
            #expect(PhotoCrop.full.contains(next))
            if let aspect { #expect(abs(next.width / next.height - aspect) < 0.00001) }
        }
        let start = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.5)
        let move = CropDrag(CGPoint(x: 0.3, y: 0.3), rect: start, display: display)
        let next = move.moved(to: CGPoint(x: 1,y: 0), aspect: nil)
        #expect(next.origin == CGPoint(x: 0.5, y: 0) && next.size == start.size)
    }

    @Test func nonDestructiveEdits() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = Editor(library: StudioLibrary(root: folder), automaticLookup: false)
        editor.resize(CGSize(width: 670, height: 720),density: 2)
        editor.load(.clipboard(try StudioTests().sample()))
        try await EditorTests().waitForImport(editor)
        editor.inspector = .tone
        let tone = PhotoFilter.film.tone
        editor.setTone(tone)
        let original = editor.viewport.image
        var crop = PhotoCrop()
        crop.rect = CropRatio.square.centered(in: original)
        var edits = PhotoRetouch()
        edits.strokes = [BrushStroke(kind: .mosaic, width: 0.15, color: .white,
                                    points: [CGPoint(x: 0.32,y: 0.35), CGPoint(x: 0.6,y: 0.35)])]
        editor.applyPhotoEdit(crop, retouch: edits, at: 0)
        #expect(editor.viewport.image == CGSize(width: 1050,height: 1050))
        let edited = editor.style
        editor.comparing = true
        let before = try #require(editor.canvasDocument)
        #expect(before.style.studio.placements[0].tone == nil)
        #expect(before.style.studio.placements[0].retouch == nil)
        #expect(before.layout.size == editor.viewport.image)
        #expect(editor.style == edited)
        editor.comparing = false
        editor.undo()
        #expect(editor.viewport.image == original && editor.style.studio.placements[0].tone == tone)
        editor.redo()
        #expect(editor.style == edited)
        if let path = ProcessInfo.processInfo.environment["FRAMENOTE_TOOLS"] {
            let dir = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: dir,withIntermediateDirectories: true)
            try await StudioTests().capture(editor, to: dir.appendingPathComponent("tone.png"),appearance: .aqua)
            let source = try #require(editor.editingImage)
            let doc = try #require(editor.document)
            for tool in PhotoTool.allCases {
                let view = PhotoWorkshop(editor: editor, source: source, doc: doc, tool: tool)
                let host = NSHostingView(rootView: view.frame(width: 880, height: 560))
                let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 880,height: 560),
                                      styleMask: .borderless,backing: .buffered,defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(850))
                host.displayIfNeeded()
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds,to: bitmap)
                try bitmap.representation(using: .png,properties: [:])?.write(to: dir.appendingPathComponent(tool.rawValue+".png"))
            }
        }
        editor.chooseGrid(.horizontal)
        editor.swapPhotos(0,1)
        let after = editor.style.studio
        #expect(after.placements[1].retouch == edits && after.placements[1].selection == crop)
        #expect(after.placements[0].retouch == nil)
        editor.applyToneToAll()
        #expect(editor.style.studio.placements[0].tone == tone && editor.style.studio.placements[0].retouch == nil)

        editor.activeCell = 0
        editor.applyPhotoEdit(PhotoCrop(), retouch: edits, at: 0)
        #expect(editor.style.studio.placements[0].retouch == edits)
        let second = try Artwork(data: StudioTests().sample(), name: "附图")
        editor.insertPhotos([second])
        #expect(editor.style.studio.placements[0].retouch == nil)
        var extraEdits = PhotoRetouch()
        extraEdits.strokes = [BrushStroke(kind: .ink, width: 0.1, color: .white, points: [.zero])]
        editor.applyPhotoEdit(PhotoCrop(), retouch: extraEdits, at: 0)
        var template = FrameTemplate(try #require(editor.document))
        template.style.studio.swapCells(0,1)
        let saved = try JSONEncoder().encode(template)
        editor.applyTemplate(try JSONDecoder().decode(FrameTemplate.self, from: saved))
        #expect(editor.style.studio.primaryIndex == 0)
        #expect(editor.style.studio.placements[0].retouch == edits)
        #expect(editor.style.studio.placements[1].retouch == extraEdits)
    }
}
