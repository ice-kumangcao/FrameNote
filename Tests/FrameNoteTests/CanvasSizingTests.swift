import AppKit
import FrameCore
import ImageIO
import Testing
@testable import FrameNote

@MainActor
struct CanvasSizingTests {
    private func sample(_ width: Int, _ height: Int, orientation: Int = 1) throws -> Data {
        let ctx = try #require(CGContext(data:nil, width:width, height:height, bitsPerComponent:8,
            bytesPerRow:0, space:CGColorSpaceCreateDeviceRGB(),
            bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(red:0.2, green:0.7, blue:0.3, alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:width,height:height))
        let bytes = NSMutableData()
        let sink = try #require(CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(sink, try #require(ctx.makeImage()),
                                   [kCGImagePropertyOrientation:orientation] as CFDictionary)
        try #require(CGImageDestinationFinalize(sink))
        return bytes as Data
    }

    @Test func fullSizeEvenWithSmallPreviewAndArt() throws {
        let photo = try Photo(.clipboard(sample(3000,4000)),previewLimit:160)
        let fixture = try FrameFixture(.parade)
        defer { fixture.cleanUp() }
        let art = try Artwork(data: Data(contentsOf:fixture.url), name:"SnowParade")
        var doc = EditDocument(photo:photo)
        doc.style.setFrame(art,pixels:photo.pixels)
        #expect(doc.style.studio.mode == .original && doc.style.studio.canvas == nil)
        #expect(photo.preview.height == 160 && doc.layout.size == CGSize(width:3000,height:4000))
        #expect(doc.resolutionWarning == nil)
        let output = try ImageExport(doc,options:ExportOptions(format:.jpeg)).data()
        #expect(try Photo(.clipboard(output),previewLimit:32).pixels == photo.pixels)
        doc.style.studio.sizing = .highResolution
        doc.style.resizeLayout(from:photo.pixels,pixels:photo.pixels)
        #expect(doc.layout.size == CGSize(width:3000,height:4500))
        let template = FrameTemplate(doc)
        let horizontal = CGSize(width:1600,height:900)
        let stretched = template.resolvedStyle(for:horizontal)
        #expect(CanvasLayout(pixels:horizontal,style:stretched).size == CGSize(width:1600,height:2400))
        doc.style.studio.sizing = .artwork
        #expect(doc.layout.size == art.size)
        #expect(doc.resolutionWarning != nil)
    }

    @Test func mixedBatchMatchesEditor() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:dir) }
        let editor = try await StudioTests().session(frame:.parade)
        editor.studio { $0.watermark = Watermark() }
        editor.addText()
        editor.updateText { $0.content = "地点 · {文件名}"; $0.position = CGPoint(x:685,y:525); $0.fontSize = 40 }
        let doc = try #require(editor.document)
        let recipe = FrameTemplate(doc)
        let sizes = [CGSize(width:3000,height:4000),CGSize(width:960,height:540),
                     CGSize(width:420,height:680),CGSize(width:300,height:300)]
        var sources = [URL]()
        for (n,pixels) in sizes.enumerated() {
            let input = dir.appendingPathComponent("sample-\(n).jpg")
            let data = n == 2 ? try sample(680,420,orientation:6) : try sample(Int(pixels.width),Int(pixels.height))
            try data.write(to:input)
            sources.append(input)
            _ = try await Batch.export(recipe, source:input, folder:dir,
                                       options:ExportOptions(format:.jpeg), lookup:nil)
            let file = dir.appendingPathComponent("sample-\(n)-FrameNote.jpg")
            let saved = try Photo(.file(file),previewLimit:64)
            #expect(saved.pixels == pixels)
            var expected = doc.style
            expected.setFrame(try #require(doc.style.studio.overlay),pixels:pixels)
            #expect(recipe.resolvedStyle(for:pixels).margins == expected.margins)
            if n == 2 {
                editor.load(.file(input),keep:true)
                try await EditorTests().waitForImport(editor)
                let changed = try #require(editor.document)
                #expect(changed.layout.size == pixels)
                #expect(changed.layers.first?.position == CGPoint(x:210,y:340))
                #expect(changed.layers.first?.content == "地点 · sample-2")
                #expect(changed.style.studio.watermark == doc.style.studio.watermark)
                let bytes = try ImageExport(changed,options:ExportOptions(format:.jpeg)).data()
                #expect(try Data(contentsOf:file) == bytes)
            }
        }
        #expect(Batch.reductionCount(sources,output:CGSize(width:1000,height:1500)) == 1)
        try Batch.write(recipe,source:sources[1],folder:dir,options:ExportOptions())
        #expect(try Photo(.file(dir.appendingPathComponent("sample-1-FrameNote.png"))).pixels == sizes[1])
    }

    @Test func legacyTemplatesAndExplicitSizes() async throws {
        let editor = try await StudioTests().session()
        let art = try #require(editor.style.studio.overlay)
        editor.resizeCanvas(art.size)
        let fixed = FrameTemplate(try #require(editor.document))
        let pixels = CGSize(width:3000,height:4000)
        let saved = try JSONDecoder().decode(FrameTemplate.self,from:JSONEncoder().encode(fixed))
        #expect(saved.resolvedStyle(for:pixels).studio.canvas == art.size)
        var old = saved
        old.style.studio.sizing = nil
        let legacy = try JSONDecoder().decode(FrameTemplate.self,from:JSONEncoder().encode(old))
        try legacy.validate()
        #expect(legacy.resolvedStyle(for:pixels).studio.mode == .original)
        editor.applyTemplate(legacy)
        #expect(editor.viewport.image == editor.photo?.pixels)
        old.style.studio.canvas = CGSize(width:1200,height:1800)
        old.size = try #require(old.style.studio.canvas)
        #expect(old.resolvedStyle(for:pixels).studio.canvas == old.size)
        old.style.studio.canvas = nil
        old.style.studio.overlay = nil
        #expect(old.resolvedStyle(for:pixels).studio.mode == .expanded)
    }

    @Test func originalBorderAndExpansion() async throws {
        let editor = Editor(automaticLookup:false)
        editor.load(.clipboard(try sample(800,600)))
        try await EditorTests().waitForImport(editor)
        editor.change { $0.margins = Margins(all:40); $0.borderWidth = 5 }
        let doc = try #require(editor.document)
        #expect(doc.layout.size == doc.photo.pixels)
        #expect(doc.layout.image.size == CGSize(width:710,height:510))
        editor.setCanvasMode(.expanded)
        #expect(editor.viewport.image == CGSize(width:890,height:690))
        #expect(editor.document?.layout.image.size == doc.photo.pixels)
        editor.undo()
        #expect(editor.viewport.image == doc.photo.pixels)
        editor.redo()
        #expect(editor.style.studio.mode == .expanded)
    }

    @Test func switchModesAndRemoveFrame() async throws {
        let editor = try await StudioTests().session(frame:.parade)
        let art = try #require(editor.style.studio.overlay)
        editor.studio { $0.stickers = [Sticker(art)]; $0.watermark = Watermark() }
        editor.editCaption { $0.time = "12:00" }
        editor.addText()
        editor.updateText { $0.position = CGPoint(x:685,y:525); $0.fontSize = 40 }
        let first = try #require(editor.document)
        let mark = try #require(first.watermarkLayout?.frame)
        editor.resizeCanvas(CGSize(width:2740,height:2100))
        let resized = try #require(editor.document)
        #expect(resized.layers.first?.position == CGPoint(x:1370,y:1050))
        #expect(resized.layers.first?.fontSize == 80)
        let second = try #require(resized.watermarkLayout?.frame)
        #expect(abs(second.width - mark.width * 2) < 6)
        #expect(resized.style.studio.stickers[0].rect(resized.layout.size).width ==
                first.style.studio.stickers[0].rect(first.layout.size).width * 2)
        editor.setCanvasMode(.artwork)
        #expect(editor.viewport.image == art.size)
        editor.removeFrame()
        #expect(editor.viewport.image == first.photo.pixels)
        #expect(editor.style.studio.mode == .original && editor.style.margins == Margins())
        editor.undo()
        #expect(editor.viewport.image == art.size && editor.style.studio.overlay != nil)
    }

    @Test func batchHonorsSelectedMode() async throws {
        let editor = try await StudioTests().session()
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:dir) }
        let cases: [(CanvasMode, CGSize)] = [
            (.highResolution, CGSize(width:600,height:900)),
            (.artwork, CGSize(width:1024,height:1536)),
            (.fixed, CGSize(width:340,height:450)),
            (.expanded, CGSize(width:640,height:840))
        ]
        for (mode, size) in cases {
            if mode == .expanded {
                editor.removeFrame()
                editor.change { $0.margins = Margins(all:20) }
            }
            editor.setCanvasMode(mode,fixed:size)
            let input = dir.appendingPathComponent(mode.rawValue + ".jpg")
            try sample(600,800).write(to:input)
            let recipe = FrameTemplate(try #require(editor.document))
            try Batch.write(recipe,source:input,folder:dir,options:ExportOptions())
            let result = dir.appendingPathComponent(mode.rawValue + "-FrameNote.png")
            #expect(try Photo(.file(result),previewLimit:40).pixels == size)
        }
    }

    @Test(.enabled(if: BuiltinFrame.available.count == BuiltinFrame.allCases.count, "需要本机相框插画"))
    func builtInEdgesPreserveCornersAndFillCanvas() async throws {
        let editor = try await StudioTests().session()
        for frame in BuiltinFrame.allCases {
            let art = try Artwork(data:Data(contentsOf:frame.url), name:frame.rawValue)
            for size in [CGSize(width:1200,height:800),CGSize(width:600,height:1000),CGSize(width:750,height:1000)] {
                let photo = try Photo(.clipboard(sample(Int(size.width),Int(size.height))))
                var doc = EditDocument(photo:photo)
                doc.style.setFrame(art,pixels:size)
                #expect(doc.style.studio.extendsEdges)
                let output = try ImageExport(doc).data()
                let bitmap = try #require(NSBitmapImageRep(data:output))
                // 雪夜巡游顶部的原始蓝色背景局部半透明，检查没有未覆盖的空带。
                for x in stride(from:2, to:bitmap.pixelsWide-1, by:11) {
                    for y in [2,bitmap.pixelsHigh/2,bitmap.pixelsHigh-3] {
                        #expect(try #require(bitmap.colorAt(x:x,y:y)).alphaComponent > 0.90)
                    }
                }
                if let path = ProcessInfo.processInfo.environment["FRAMENOTE_STUDIO"] {
                    try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
                    try output.write(to:URL(fileURLWithPath:path).appendingPathComponent(frame.rawValue+"-\(Int(size.width)).png"))
                }
            }
        }
        let before = editor.style.margins
        editor.setCanvasMode(.fixed)
        #expect(editor.style.margins == before)
        editor.setCanvasMode(.original)
        #expect(editor.style.margins == before)
    }
}
