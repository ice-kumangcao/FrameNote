import AppKit
import SwiftUI
import FrameCore
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import FrameNote

@MainActor
struct CollageSessionTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func samples(_ count: Int, height: Int = 400) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try (0..<count).map { index in
            let url = folder.appendingPathComponent("样图\(index).png")
            let ctx = try #require(CGContext(data: nil, width: 600, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(red: CGFloat(index + 1) / 10, green: 0.55, blue: 0.8, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: height))
            let image = try #require(ctx.makeImage())
            let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(output, image, nil)
            try #require(CGImageDestinationFinalize(output))
            return url
        }
    }

    private func session() -> Editor {
        let editor = Editor(library: StudioLibrary(root: folder.appendingPathComponent("library")), automaticLookup: false)
        editor.resize(CGSize(width: 670, height: 720), density: 2)
        return editor
    }

    @Test func ninePhotosAndExport() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(9)
        let editor = session()
        editor.openFiles(urls, mode: .collage)
        try await EditorTests().waitForImport(editor)
        let doc = try #require(editor.document)
        #expect(editor.inspector == .collage && editor.dragPhoto && editor.modified)
        #expect(doc.style.studio.grid == .nine && editor.availableCells.isEmpty)
        #expect(doc.style.studio.mode == .originalCollage)
        #expect(doc.layout.size == CGSize(width: 1832, height: 1232))
        let width = Int(doc.layout.size.width), height = Int(doc.layout.size.height)
        let stride = width * 4
        let cells = doc.style.studio.cells(doc.layout.image)
        for format in [ExportOptions.Format.png, .jpeg] {
            let job = ImageExport(doc, options: ExportOptions(format: format))
            let result = try Photo(.clipboard(job.data()))
            try #require(result.pixels == doc.layout.size)
            let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(result.preview, in: CGRect(origin: .zero, size: result.pixels))
            let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
            for (index, rect) in cells.enumerated() {
                try #require(rect.size == doc.photo.pixels && doc.layout.image.contains(rect))
                let red = Int(bytes[stride * Int(rect.midY) + 4 * Int(rect.midX)])
                #expect(abs(red - (index + 1) * 255 / 10) <= 5)
            }
            let alpha = bytes[stride * 10 + 4 * (Int(cells[0].maxX) + 2) + 3]
            #expect(alpha == (format == .png ? 0 : 255))
        }
        let hardLink = folder.appendingPathComponent("link.png")
        try FileManager.default.linkItem(at: urls[6], to: hardLink)
        let job = ImageExport(doc)
        for url in urls + [hardLink] {
            #expect(throws: ExportError.original) { try job.checkDestination(url) }
        }
        let encoded = try JSONEncoder().encode(FrameTemplate(doc))
        #expect(!String(decoding: encoded, as: UTF8.self).contains("样图"))
        let recipe = try JSONDecoder().decode(FrameTemplate.self, from: encoded)
        try recipe.validate()
        #expect(recipe.style.studio.others.allSatisfy { $0 == nil })
        if let path = ProcessInfo.processInfo.environment["FRAMENOTE_COLLAGE"] {
            try await StudioTests().capture(editor, to: URL(fileURLWithPath: path), appearance: .aqua)
        }
        editor.undo()
        #expect(editor.style == CanvasStyle())
        editor.redo()
        #expect(editor.style == doc.style)
    }

    @Test func collageOutputModes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(4)
        let editor = session()
        editor.openFiles(Array(urls.prefix(2)))
        try await EditorTests().waitForImport(editor)
        #expect(editor.viewport.image == CGSize(width: 1216, height: 400))
        editor.studio { $0.gap = 0 }
        editor.chooseGrid(.vertical)
        #expect(editor.viewport.image == CGSize(width: 600, height: 800))
        editor.addPhotos(Array(urls.suffix(2)))
        try await EditorTests().waitForImport(editor)
        #expect(editor.viewport.image == CGSize(width: 1200, height: 800))
        #expect(editor.document?.resolutionWarning == nil)
        let recipe = FrameTemplate(try #require(editor.document))
        editor.setCanvasMode(.original)
        #expect(editor.viewport.image == CGSize(width: 600, height: 400))
        #expect(editor.document?.resolutionWarning != nil)
        editor.undo()
        #expect(editor.style.studio.mode == .originalCollage)
        editor.resizeCanvas(CGSize(width: 900, height: 650))
        editor.removeCell()
        #expect(editor.style.studio.mode == .fixed && editor.viewport.image == CGSize(width: 900, height: 650))
        editor.applyTemplate(recipe)
        #expect(editor.viewport.image == CGSize(width: 1200, height: 800))
        editor.studio { $0.arrangement = .row }
        #expect(editor.viewport.image == CGSize(width: 2400, height: 400))
        editor.chooseGrid(.one)
        #expect(editor.style.studio.mode == .original && editor.viewport.image == CGSize(width: 600, height: 400))
    }

    @Test func mixedHeightOriginals() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(2)
        let replacement = folder.appendingPathComponent("替换.png")
        _ = try samples(1, height: 700)
        try FileManager.default.moveItem(at: urls[0], to: replacement)
        _ = try samples(1, height: 900)
        let editor = session()
        editor.openFiles(urls)
        try await EditorTests().waitForImport(editor)
        editor.studio { $0.gap = 0 }
        let doc = try #require(editor.document)
        #expect(doc.layout.size == CGSize(width: 600, height: 1300))
        let cells = doc.style.studio.cells(doc.layout.image, primary: doc.photo.pixels)
        #expect(cells.map(\.height) == [900, 400])
        #expect(Batch.reductionCount([urls[0]], output: doc.photo.pixels, studio: doc.style.studio) == 1)
        let output = try Photo(.clipboard(ImageExport(doc).data()))
        #expect(output.pixels == doc.layout.size)
        editor.setCanvasMode(.fixed)
        #expect(editor.style.studio.cells(doc.layout.image) == cells)
        editor.undo()
        editor.swapPhotos(0, 1)
        let swapped = try #require(editor.document)
        #expect(swapped.style.studio.cells(swapped.layout.image, primary: swapped.photo.pixels).map(\.height) == [400, 900])
        editor.addPhotos([replacement], replacing: 0)
        try await EditorTests().waitForImport(editor)
        #expect(editor.viewport.image == CGSize(width: 600, height: 1600))
    }

    @Test func doublePhotoDirection() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(2, height: 900)
        let editor = session()
        editor.load(.file(urls[0]))
        try await EditorTests().waitForImport(editor)
        editor.chooseGrid(.vertical)
        editor.addPhotos([urls[1]])
        try await EditorTests().waitForImport(editor)
        try #require(editor.style.studio.grid == .vertical && editor.cell == 1)

        editor.studio { $0.placements[1].zoom = 1.5 }
        let original = editor.style.studio
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 280),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: VStack(spacing: 12) {
            CollageControls(editor: editor)
        }.controlSize(.small).frame(width: 272).frame(width: 300, height: 280))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        host.displayIfNeeded()
        func findPicker(_ view: NSView) -> NSSegmentedControl? {
            if let control = view as? NSSegmentedControl { return control }
            for child in view.subviews {
                if let control = findPicker(child) { return control }
            }
            return nil
        }
        // 竖图填充横向缩略图时，上方两个分段仍须收到点击。
        for (index, mode) in [GridMode.horizontal, .vertical].enumerated() {
            let control = try #require(findPicker(host))
            let fraction: CGFloat = index == 0 ? 0.25 : 0.75
            let point = CGPoint(x: control.bounds.width * fraction, y: control.bounds.midY)
            let hit = try #require(host.hitTest(control.convert(point, to: host.superview)))
            #expect(hit === control || hit.isDescendant(of: control))
            control.selectedSegment = index
            try #require(control.sendAction(control.action, to: control.target))
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            #expect(editor.style.studio.grid == mode)
            #expect(editor.style.studio.others == original.others)
            #expect(editor.style.studio.placements == original.placements)
            #expect(editor.cell == 1)
        }
        editor.undo()
        #expect(editor.style.studio.grid == .horizontal)
        editor.redo()
        #expect(editor.style.studio == original)
    }

    @Test func appendSwapReplaceRemove() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(5)
        let editor = session()
        editor.load(.file(urls[0]))
        try await EditorTests().waitForImport(editor)
        editor.addText()
        editor.resizeCanvas(CGSize(width: 400, height: 800))
        let layers = editor.layers
        editor.addPhotos([urls[1]])
        try await EditorTests().waitForImport(editor)
        #expect(editor.style.studio.grid == .vertical && editor.layers == layers)
        editor.studio { $0.placements[1].zoom = 2 }
        editor.shiftCell(-1)
        #expect(editor.style.studio.primaryIndex == 1)
        #expect(editor.style.studio.extra(at: 0)?.name == urls[1].lastPathComponent)
        #expect(editor.style.studio.placements[0].zoom == 2)
        editor.addPhotos([urls[2], urls[3]])
        try await EditorTests().waitForImport(editor)
        #expect(editor.style.studio.grid == .four)
        editor.addPhotos([urls[4]], replacing: 0)
        try await EditorTests().waitForImport(editor)
        let before = editor.style
        #expect(before.studio.extra(at: 0)?.name == urls[4].lastPathComponent)
        #expect(before.studio.placements[0].zoom == 1)
        editor.removeCell()
        #expect(editor.style.studio.grid == .three && editor.style.studio.primaryIndex == 0)
        #expect(editor.style.studio.extra(at: 1)?.name == urls[2].lastPathComponent)
        editor.undo()
        #expect(editor.style == before)
        let preset = FramePreset.instant.applied(to: before, pixels: editor.viewport.image)
        #expect(preset.studio.others == before.studio.others && preset.studio.primaryIndex == 1)
        let art = try Artwork(data: Data(contentsOf: urls[3]), name: "测试")
        var style = before
        style.setFrame(art, pixels: editor.viewport.image)
        #expect(style.studio.grid == .four && style.studio.primaryIndex == 1)
        editor.chooseGrid(.one)
        #expect(editor.style.studio.primaryIndex == 0)
    }

    @Test func atomicImportAndSupersededRequests() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(3)
        let bad = folder.appendingPathComponent("损坏.png")
        try Data([1, 2, 3]).write(to: bad)
        let editor = session()
        editor.load(.file(urls[0]))
        try await EditorTests().waitForImport(editor)
        editor.addText()
        let session = editor.sessionID
        editor.load(.file(urls[1]), additional: [urls[2], bad])
        try await EditorTests().waitForImport(editor)
        #expect(editor.error != nil && editor.pendingPhoto == nil && editor.sessionID == session)
        editor.addPhotos([urls[1], bad])
        try await EditorTests().waitForImport(editor)
        #expect(editor.error != nil && editor.style.studio.grid == .one)
        editor.load(.file(urls[1]), additional: Array(repeating: urls[2], count: 9))
        #expect(editor.error != nil && !editor.loading)
        editor.load(.file(urls[1]), additional: [urls[2]])
        try await EditorTests().waitForImport(editor)
        #expect(editor.pendingPhoto != nil)
        editor.resolveReplacement(discard: false)
        #expect(editor.sessionID == session && editor.layers.count == 1)
        editor.addPhotos([urls[2]])
        editor.load(.file(urls[2]), additional: [urls[0], urls[1]])
        try await EditorTests().waitForImport(editor)
        editor.resolveReplacement(discard: true)
        #expect(editor.photo?.title == urls[2].lastPathComponent && editor.style.studio.grid == .three)
        #expect(editor.layers.isEmpty && editor.sessionID != session)
    }

    @Test func finderOpensOneOrderedCollage() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(4)
        let editor = session()
        let delegate = FrameNoteDelegate(editor: editor)
        let selection = [urls[2], urls[1], urls[3], urls[0]]
        delegate.application(NSApplication.shared, open: selection)
        try await EditorTests().waitForImport(editor)
        #expect(editor.photo?.title == selection[0].lastPathComponent)
        #expect(editor.style.studio.grid == .four && editor.inspector == .collage)
        for i in 1..<selection.count {
            #expect(editor.style.studio.extra(at: i)?.name == selection[i].lastPathComponent)
        }
        let original = editor.style
        delegate.application(NSApplication.shared, open: [urls[1], urls[0]])
        try await EditorTests().waitForImport(editor)
        #expect(editor.pendingPhoto?.title == urls[1].lastPathComponent)
        editor.resolveReplacement(discard: false)
        #expect(editor.style == original && editor.photo?.title == selection[0].lastPathComponent)
        editor.undo()
        #expect(editor.style.studio.grid == .one && !editor.modified)
        delegate.application(NSApplication.shared, open: [urls[3]])
        try await EditorTests().waitForImport(editor)
        #expect(editor.photo?.title == urls[3].lastPathComponent && editor.style.studio.grid == .one)
    }

    @Test(.enabled(if: BuiltinFrame.available.count == BuiltinFrame.allCases.count, "需要本机相框插画"))
    func welcomeCollageAndFrame() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(3)
        let editor = session()
        if let path = ProcessInfo.processInfo.environment["FRAMENOTE_WELCOME"] {
            try await StudioTests().capture(editor, to: URL(fileURLWithPath: path), appearance: .aqua)
        }
        editor.openFiles([urls[0]], mode: .collage)
        #expect(editor.error != nil && editor.document == nil)
        editor.openFiles(urls, mode: .frame(.seaBreeze))
        try await EditorTests().waitForImport(editor)
        #expect(editor.error == nil && editor.inspector == .collage)
        #expect(editor.style.studio.grid == .three)
        #expect(editor.style.studio.overlay?.name == BuiltinFrame.seaBreeze.rawValue)
        #expect(editor.style.studio.extra(at: 2)?.name == urls[2].lastPathComponent)
        let doc = try #require(editor.document)
        #expect(doc.layout.size == CGSize(width: 1216, height: 816))
        #expect(try Photo(.clipboard(ImageExport(doc).data())).pixels == doc.layout.size)
        editor.openFiles([urls[1], urls[2]], mode: .frame(.islandPost))
        try await EditorTests().waitForImport(editor)
        #expect(editor.pendingPhoto != nil && editor.style == doc.style)
        editor.resolveReplacement(discard: true)
        #expect(editor.style.studio.overlay?.name == BuiltinFrame.islandPost.rawValue)
        #expect(editor.style.studio.grid == .horizontal)
        #expect(editor.style.studio.extra(at: 1)?.name == urls[2].lastPathComponent)
    }

    @Test func multipleFilePaste() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(3)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(board.writeObjects(urls.map { $0 as NSURL }))
        let editor = session()
        editor.paste(from: board)
        try await EditorTests().waitForImport(editor)
        #expect(editor.style.studio.grid == .three)
        #expect(editor.style.studio.extra(at: 2)?.name == urls[2].lastPathComponent)
    }
}

extension CollageSessionTests {
    @Test func switchDirectionAndReuseLayout() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(3)
        let editor = session()
        editor.load(.file(urls[0]), additional: [urls[1]])
        try await EditorTests().waitForImport(editor)
        editor.chooseGrid(.vertical)
        editor.choosePreset(.trailing)
        let template = FrameTemplate(try #require(editor.document))
        editor.chooseGrid(.horizontal)
        #expect(editor.style.studio.partition == CollagePreset.trailing.plan(for: .horizontal))
        editor.choosePreset(.leading)
        editor.addPhotos([urls[2]], replacing: 1)
        try await EditorTests().waitForImport(editor)
        editor.applyTemplate(template)
        #expect(editor.style.studio.partition == CollagePreset.trailing.plan(for: .vertical))
        #expect(editor.style.studio.extra(at: 1)?.name == urls[2].lastPathComponent)
        editor.undo()
        #expect(editor.style.studio.partition == CollagePreset.leading.plan(for: .horizontal))
    }

    @Test func confirmPrimaryReplacement() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(3)
        let editor = session()
        editor.load(.file(urls[0]), additional: [urls[1]])
        try await EditorTests().waitForImport(editor)
        editor.choosePreset(.leading)
        editor.swapPhotos(0, 1)
        var tone = PhotoTone()
        tone.warmth = 0.4
        editor.setTone(tone)
        let before = editor.style
        for accept in [false, true] {
            editor.addPhotos([urls[2]], replacing: 1)
            try await EditorTests().waitForImport(editor)
            #expect(editor.replacingPrimary && editor.style == before)
            editor.resolveReplacement(discard: accept)
            #expect(editor.photo?.title == urls[accept ? 2 : 0].lastPathComponent)
            #expect(editor.style.studio.partition == before.studio.partition)
            #expect(editor.style.studio.placements[1].tone == tone)
            #expect(editor.style.studio.extra(at: 0)?.name == urls[1].lastPathComponent)
        }
    }

    @Test func dividerAndSwapGestures() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try samples(3)
        let editor = session()
        editor.openFiles(urls)
        try await EditorTests().waitForImport(editor)
        editor.choosePreset(.left)
        let doc = try #require(editor.document)
        let plan = try #require(doc.style.studio.partition)
        let layout = plan.geometry(in: doc.layout.image, gap: doc.style.studio.gap)
        let surface = CanvasInput(editor: editor)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: editor.viewport.canvas),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = surface
        func drag(_ from: CGPoint, _ to: CGPoint, option: Bool = false) throws {
            func event(_ type: NSEvent.EventType, _ p: CGPoint) throws -> NSEvent {
                let point = editor.viewport.canvasPoint(p)
                return try #require(NSEvent.mouseEvent(with: type, location: surface.convert(point, to: nil),
                    modifierFlags: option ? [.option] : [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            surface.mouseDown(with: try event(.leftMouseDown, from))
            surface.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: from.x+8, y: from.y+3)))
            surface.mouseDragged(with: try event(.leftMouseDragged, to))
            surface.mouseUp(with: try event(.leftMouseUp, to))
        }
        let line = try #require(layout.dividers.first)
        try drag(line.center, CGPoint(x: line.center.x - 40, y: line.center.y))
        let boxes = editor.style.studio.cells(doc.layout.image)
        #expect(boxes[0].width == layout.cells[0].width - 40)
        editor.undo()
        #expect(editor.style == doc.style)
        editor.redo()
        editor.studio { $0.placements[0].zoom = 1.6 }
        var tone = PhotoTone()
        tone.exposure = 0.3
        editor.activeCell = 0
        editor.setTone(tone)
        let before = editor.style
        let start = CGPoint(x: boxes[0].midX, y: boxes[0].midY)
        let end = CGPoint(x: boxes[2].midX, y: boxes[2].midY)
        try drag(start, end)
        #expect(editor.style.studio.primaryIndex == 2 && editor.cell == 2 && editor.swapTarget == nil)
        #expect(editor.style.studio.placements[2] == before.studio.placements[0])
        #expect(editor.style.studio.extra(at: 0)?.name == urls[2].lastPathComponent)
        editor.undo()
        #expect(editor.style == before)
        try drag(start, end, option: true)
        #expect(editor.style.studio.primaryIndex == 0 && editor.style.studio.placements[0].offset != .zero)
        editor.undo()
        #expect(editor.style == before)
        editor.applyToneToAll()
        #expect(editor.style.studio.placements.prefix(3).allSatisfy { $0.tone == tone })
        editor.undo()
        #expect(editor.style == before)
        if let path = ProcessInfo.processInfo.environment["FRAMENOTE_DESIGN"] {
            let root = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try await StudioTests().capture(editor, to: root.appendingPathComponent("collage.png"), appearance: .aqua)
            editor.inspector = .tone
            try await StudioTests().capture(editor, to: root.appendingPathComponent("tone.png"), appearance: .darkAqua)
        }
    }
}
