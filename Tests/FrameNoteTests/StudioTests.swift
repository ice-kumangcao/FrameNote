import SwiftUI
import AppKit
import FrameCore
import Testing
import ImageIO

@testable import FrameNote

@MainActor
struct StudioTests {
    func sample() throws -> Data {
        let renderer = ImageRenderer(content: Landscape().frame(width:1370,height:1050))
        let image = try #require(renderer.cgImage)
        return try #require(NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]))
    }

    func session(frame: BuiltinFrame = .christmas) async throws -> Editor {
        let editor = Editor(automaticLookup:false)
        editor.resize(CGSize(width:670,height:720),density:2)
        try await loadTestPhoto(editor, .clipboard(try sample()), frame: frame)
        for _ in 0..<300 {
            if editor.busy == nil { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(editor.library.problem == nil)
        _ = try #require(editor.style.studio.overlay)
        return editor
    }

    func capture(_ editor:Editor,to url:URL, appearance: NSAppearance.Name? = nil) async throws {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1180,height:800),styleMask:.borderless,backing:.buffered,defer:false)
        if let appearance { window.appearance = NSAppearance(named: appearance) }
        let host = NSHostingView(rootView:EditorView(editor:editor).frame(width:1180,height:800))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(500))
        host.displayIfNeeded()
        let raster = try #require(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:raster)
        try raster.representation(using:.png,properties:[:])?.write(to:url)
    }

    @Test func christmas() async throws {
        let editor = try await session()
        #expect(editor.viewport.image == editor.photo?.pixels)
        editor.setCanvasMode(.artwork)
        let doc = try #require(editor.document)
        #expect(doc.layout.size == CGSize(width:1024,height:1536))
        #expect((60...100).contains(doc.style.margins.left))
        #expect((90...140).contains(doc.style.margins.top))
        #expect((160...230).contains(doc.style.margins.bottom))
        let result = try ImageExport(doc).data()
        let bitmap = try #require(NSBitmapImageRep(data:result))
        #expect(bitmap.pixelsWide == 1024 && bitmap.pixelsHigh == 1536)
        let middle = try #require(bitmap.colorAt(x:512,y:700)?.usingColorSpace(.sRGB))
        #expect(middle.alphaComponent > 0.99 && middle.blueComponent > 0.5)
        let template = FrameTemplate(doc)
        let encoded = try JSONEncoder().encode(template)
        let restored = try JSONDecoder().decode(FrameTemplate.self,from:encoded)
        try restored.validate()
        #expect(template.style == restored.style)
        #expect(template.thumbnail() != nil)
        if let location = ProcessInfo.processInfo.environment["FRAMENOTE_STUDIO"] {
            let dir = URL(fileURLWithPath:location)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try encoded.write(to:dir.appendingPathComponent("Christmas.framenote"))
            try result.write(to:dir.appendingPathComponent("Example.png"))
            editor.library.items = try BuiltinFrame.available.map { frame in
                LibraryItem(url:frame.url,name:frame.title,kind:.frame,category:frame.category,thumbnail:try Photo(.file(frame.url),previewLimit:240).preview)
            }
            try await capture(editor,to:dir.appendingPathComponent("Studio.png"), appearance: .aqua)
            editor.library.presetsExpanded = false
            try await capture(editor,to:dir.appendingPathComponent("StudioCollapsed.png"), appearance: .darkAqua)
        }
        editor.undo()
        #expect(editor.style.studio.mode == .original)
        editor.undo()
        #expect(editor.style.studio.overlay == nil)
        editor.redo()
        #expect(editor.style.studio.overlay != nil)
    }

    @Test func stickerAndReplacement() async throws {
        let editor = try await session()
        let art = try Artwork(data:sample(),name:"图案")
        let sticker = Sticker(art)
        editor.studio { $0.stickers.append(sticker) }
        editor.pickSticker(sticker.id)
        editor.updateSticker { $0.rotation = 30; $0.flipX = true; $0.shadow = true; $0.outline = true }
        editor.copySticker()
        #expect(editor.stickerID != sticker.id && editor.style.studio.stickers.count == 2)
        editor.shiftSticker(-1)
        editor.shiftSticker(0)
        #expect(editor.style.studio.stickers.first?.id == sticker.id)
        editor.load(.clipboard(try sample()),keep:true)
        try await EditorTests().waitForImport(editor)
        #expect(editor.style.studio.stickers.first?.rotation == 30)
        #expect(editor.style.studio.overlay != nil && editor.pendingPhoto == nil)
        let doc = try #require(editor.document)
        let result = try ImageExport(doc).data()
        #expect(!result.isEmpty)
    }

    @Test func fixedAndMetadata() async throws {
        let editor = try await session()
        let paper = try #require(Paper.presets.first { $0.name.contains("6 寸 · 2:3") })
        editor.resizeCanvas(paper.size(300))
        #expect(editor.viewport.image == CGSize(width:1200,height:1800))
        let doc = try #require(editor.document)
        let bytes = try ImageExport(doc).data()
        let src = try #require(CGImageSourceCreateWithData(bytes as CFData,nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any])
        let dpi = try #require(props[kCGImagePropertyDPIWidth] as? NSNumber)
        #expect(abs(dpi.doubleValue-300) < 0.5)
        #expect(editor.effectivePPI != nil)
    }

    @Test func quickPhotoSizes() async throws {
        let editor = try await session(frame: .seaBreeze)
        #expect(editor.style.studio.mode == .original)
        #expect(Paper.four.size(300) == CGSize(width:900, height:1200))
        #expect(Paper.six.size(300) == CGSize(width:1200, height:1800))
        editor.applyPaper(.four)
        #expect(editor.viewport.image == CGSize(width:1200, height:900))
        let four = editor.style
        editor.applyPaper(.six)
        #expect(editor.viewport.image == CGSize(width:1800, height:1200))
        editor.undo()
        #expect(editor.style == four)
        editor.resizeCanvas(Paper.four.size(200), ppi:200)
        editor.applyPaper(.six)
        #expect(editor.viewport.image == CGSize(width:800, height:1200))
        editor.applyPaper(.four)
        #expect(editor.viewport.image == CGSize(width:600, height:800))
        let fixture = try FrameFixture(.islandPost)
        defer { fixture.cleanUp() }
        editor.useArtwork(fixture.url, as:.frame)
        for _ in 0..<300 where editor.busy != nil { try await Task.sleep(for:.milliseconds(10)) }
        #expect(editor.style.studio.overlay?.name == BuiltinFrame.islandPost.rawValue)
        #expect(editor.viewport.image == CGSize(width:600, height:800))
        #expect(editor.style.studio.ppi == 200)
    }

    @Test(.enabled(if: BuiltinFrame.available.count == BuiltinFrame.allCases.count, "需要本机相框插画"))
    func islandPhotoFrames() async throws {
        let folder = ProcessInfo.processInfo.environment["FRAMENOTE_STUDIO"].map { URL(fileURLWithPath:$0) }
        if let folder { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        var previews = [CGImage]()
        for frame in [BuiltinFrame.seaBreeze, .islandPost] {
            let editor = try await session(frame:frame)
            let art = try #require(editor.style.studio.overlay)
            let hole = try #require(art.opening())
            #expect(hole.contains(CGRect(x:0.10, y:0.10, width:0.80, height:0.77)))
            #expect(NSBitmapImageRep(cgImage:art.image).colorAt(x:512,y:768)?.alphaComponent == 0)
            for paper in Paper.quickSizes {
                for landscape in [false, true] {
                    let size = paper.size(300)
                    let target = landscape ? CGSize(width:size.height, height:size.width) : size
                    editor.resizeCanvas(target)
                    let doc = try #require(editor.document)
                    #expect(doc.style.studio.extendsEdges)
                    var fitted = doc.style
                    fitted.fitOpening(art,canvas:target)
                    #expect(doc.style.margins == fitted.margins)
                    let bytes = try ImageExport(doc).data()
                    let photo = try Photo(.clipboard(bytes),previewLimit:432)
                    #expect(photo.pixels == target)
                    if let folder {
                        let name = frame.rawValue + "-\(Int(target.width))x\(Int(target.height)).png"
                        try bytes.write(to:folder.appendingPathComponent(name))
                        if landscape == (frame == .islandPost) { previews.append(photo.preview) }
                    }
                }
            }
            let template = FrameTemplate(try #require(editor.document))
            let restored = try JSONDecoder().decode(FrameTemplate.self,from:JSONEncoder().encode(template))
            try restored.validate()
            #expect(restored.resolvedStyle(for:CGSize(width:3000,height:4000)) == template.style)
        }
        if let folder {
            let sheet = HStack(alignment:.top,spacing:20) {
                ForEach(0..<2) { index in
                    VStack(spacing:12) {
                        Text(index == 0 ? "4 寸" : "6 寸").font(.headline)
                        ForEach([index,index+2],id:\.self) { i in
                            Image(decorative:previews[i],scale:1).resizable().scaledToFit().frame(width:288)
                        }
                    }
                }
            }.foregroundStyle(.black).padding(20).background(Color(white:0.96))
            let image = try #require(ImageRenderer(content:sheet).cgImage)
            try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?
                .write(to:folder.appendingPathComponent("IslandFrames.png"))
        }
    }

    @Test func batchNoOverwrite() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:temp) }
        let original = temp.appendingPathComponent("test.png")
        let data = try sample()
        try data.write(to:original)
        let doc = try EditDocument(photo:Photo(.file(original)))
        let template = FrameTemplate(doc)
        for _ in 0...1 { try Batch.write(template,source:original,folder:temp,options:ExportOptions(format:.jpeg)) }
        #expect(fm.fileExists(atPath:temp.appendingPathComponent("test-FrameNote-2.jpg").path))
        #expect(try Data(contentsOf:original) == data)
    }

    @Test func libraryImport() async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:temp) }
        let library = StudioLibrary(root:temp.appendingPathComponent("library"))
        let url = temp.appendingPathComponent("小熊.png")
        try sample().write(to:url)
        library.add([url],as:.sticker)
        for _ in 0..<200 {
            if !library.importing && !library.displayed.isEmpty { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        let item = try #require(library.displayed.first { $0.name == "小熊" })
        #expect(item.category == "我的素材" && item.url != url)
        library.used(item)
        library.meta.favorites.insert(item.id)
        library.save()
        let reloaded = StudioLibrary(root:library.root)
        #expect(reloaded.meta.favorites.contains(item.id) && reloaded.meta.recent.first == item.id)
    }

    @Test(.enabled(if: BuiltinSticker.allCases.allSatisfy { FileManager.default.isReadableFile(atPath: $0.url.path) }, "需要本机贴纸"))
    func builtinStickers() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = StudioLibrary(root:root)
        library.shelf = .sticker
        library.refresh()
        for _ in 0..<300 {
            if !library.items.isEmpty { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        library.query = "自嘲熊"
        let items = library.displayed
        #expect(items.map(\.url) == BuiltinSticker.allCases.map(\.url))
        library.category = BuiltinSticker.islandCategory
        #expect(library.displayed.count == 6)
        library.category = "自嘲熊 · 圣诞"
        #expect(library.displayed.map(\.url) == [BuiltinSticker.christmas.url])
        library.category = "全部"
        library.query = "蛋糕"
        #expect(library.displayed.map(\.name) == ["圣诞蛋糕熊"])
        library.query = ""
        let editor = Editor(library:library,automaticLookup:false)
        editor.resize(CGSize(width:670,height:720),density:2)
        editor.load(.clipboard(try sample()))
        try await EditorTests().waitForImport(editor)
        let original = try ImageExport(#require(editor.document)).data()
        for (index,item) in items.enumerated() {
            #expect(item.thumbnail != nil && item.kind == .sticker)
            let p = index < 4 ? CGPoint(x: CGFloat(2 * index + 1) / 8, y: 0.26)
                              : CGPoint(x: CGFloat(index - 3) / 4, y: 0.74)
            let canvas = editor.viewport.image
            editor.useArtwork(item.url,as:.sticker,at:CGPoint(x:p.x*canvas.width,y:p.y*canvas.height))
            for _ in 0..<300 {
                if editor.busy == nil { break }
                try await Task.sleep(for:.milliseconds(10))
            }
            let sticker = try #require(editor.sticker)
            #expect(sticker.art.name == item.name && sticker.position == p)
            let bitmap = NSBitmapImageRep(cgImage:sticker.art.image)
            #expect(bitmap.hasAlpha)
            for x in [0,bitmap.pixelsWide-1] {
                for y in [0,bitmap.pixelsHigh-1] {
                    #expect((bitmap.colorAt(x:x,y:y)?.alphaComponent ?? 1) < 0.01, "\(item.name) 边角应透明")
                }
            }
            for x in [0.35,0.45,0.55] {
                for y in [0.30,0.36,0.50] {
                    let color = bitmap.colorAt(x:Int(x*Double(bitmap.pixelsWide)),y:Int(y*Double(bitmap.pixelsHigh)))
                    #expect((color?.alphaComponent ?? 0) > 0.95, "\(item.name) 主体不应透出底图")
                }
            }
        }
        #expect(editor.inspector == .sticker && editor.style.studio.stickers.count == 7)
        #expect(editor.sticker?.art.name == "圣诞蛋糕熊")
        editor.undo()
        #expect(editor.style.studio.stickers.count == 6)
        editor.redo()
        let doc = try #require(editor.document)
        let result = try ImageExport(doc).data()
        #expect(result != original)
        let restored = try JSONDecoder().decode(FrameTemplate.self,from:JSONEncoder().encode(FrameTemplate(doc)))
        try restored.validate()
        #expect(restored.style.studio.stickers == doc.style.studio.stickers)
        if let path = ProcessInfo.processInfo.environment["FRAMENOTE_STUDIO"] {
            let dir = URL(fileURLWithPath:path)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try result.write(to:dir.appendingPathComponent("BuiltinStickers.png"))
            try await capture(editor,to:dir.appendingPathComponent("StickerShelf.png"))
        }
    }
}

extension StudioTests {
    @Test func landscapeAndStretch() async throws {
        let editor = try await session()
        let frame = try #require(editor.style.studio.overlay)
        editor.change { $0.studio.extendEdges = false; $0.fitOpening(frame,canvas:editor.viewport.image) }
        editor.resizeCanvas(CGSize(width:1800,height:1200))
        let art = try #require(editor.style.studio.overlay)
        let fitted = try #require(editor.document?.layout.image)
        #expect(fitted.minX > 500 && fitted.maxX < 1300)
        editor.change { $0.studio.nineSlice = true; $0.fitOpening(art,canvas:editor.viewport.image) }
        let stretched = try #require(editor.document)
        #expect(stretched.layout.image.minX < 100 && stretched.layout.image.maxX > 1700)
        let data = try ImageExport(stretched).data()
        let rep = try #require(NSBitmapImageRep(data:data))
        #expect(try #require(rep.colorAt(x:900,y:580)).alphaComponent > 0.99)
        #expect(try #require(rep.colorAt(x:240,y:350)).alphaComponent > 0.99)
    }

    @Test func frameShelf() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = StudioLibrary(root: root)
        #expect(library.showsPresets && library.presetsExpanded)
        for category in ["收藏", "最近", "圣诞"] {
            library.category = category
            #expect(!library.showsPresets)
        }
        library.category = "全部"
        library.query = "海岛"
        #expect(!library.showsPresets)
        library.query = ""
        library.shelf = .sticker
        #expect(!library.showsPresets)

        let frame = BuiltinFrame.seaBreeze
        var item = LibraryItem(url: frame.url, name: frame.title, kind: .frame, category: frame.category)
        #expect(item.builtinFrame == frame && item.caption == frame.shortTitle)
        item.url = root.appendingPathComponent(frame.url.lastPathComponent)
        #expect(item.builtinFrame == nil && item.caption == item.name)
    }

    @Test func presetsAndTemplateTokens() async throws {
        let editor = try await session()
        #expect(ShelfView.presets.map(\.name) == ["拍立得","复古邮票","薄荷波浪","胶片日记","手账胶带","粉色花边"])
        for preset in ShelfView.presets {
            #expect(NSImage(systemSymbolName: preset.symbol, accessibilityDescription: nil) != nil)
            editor.preset(preset.name)
            let doc = try #require(editor.document)
            let result = try ImageExport(doc).data()
            #expect(!result.isEmpty)
        }
        editor.addText()
        editor.updateText { $0.content = "{文件名} · {日期}" }
        let doc = try #require(editor.document)
        let template = FrameTemplate(doc)
        let text = try #require(template.resolved(for:doc.photo,size:doc.layout.size).first?.content)
        #expect(text.hasPrefix("剪贴板图片 · ") && !text.contains("{日期}"))
    }
}

extension StudioTests {
    @Test func reuseTemplateAfterRestart() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:dir) }
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        let root = dir.appendingPathComponent("Shelf")
        let library = StudioLibrary(root:root)
        let editor = try await session()
        let doc = try #require(editor.document)
        let recipe = FrameTemplate(doc)
        let url = dir.appendingPathComponent("圣诞.framenote")
        try JSONEncoder().encode(recipe).write(to:url)
        library.add([url],as:.template)
        for _ in 0..<400 {
            if !library.importing && !library.displayed.isEmpty { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(library.displayed.first?.thumbnail != nil)
        library.meta.reuse = true
        library.save()
        try fm.removeItem(at:url)
        let restored = Editor(library:StudioLibrary(root:root))
        restored.load(.clipboard(try sample()))
        try await EditorTests().waitForImport(restored)
        for _ in 0..<300 {
            if restored.busy == nil { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(restored.style.studio.overlay != nil && restored.viewport.image == restored.photo?.pixels)
    }
}

extension StudioTests {
    @Test(.enabled(if: BuiltinFrame.available.count == BuiltinFrame.allCases.count, "需要本机相框插画"))
    func snowParade() async throws {
        let editor = try await session(frame:.parade)
        let doc = try #require(editor.document)
        let art = try #require(doc.style.studio.overlay)
        #expect(art.name == BuiltinFrame.parade.rawValue)
        #expect(doc.layout.size == doc.photo.pixels)
        let opening = try #require(art.opening())
        #expect(opening.contains(CGRect(x:0.10,y:0.10,width:0.80,height:0.68)))
        let raw = NSBitmapImageRep(cgImage:art.image)
        #expect(raw.colorAt(x:512,y:700)?.alphaComponent == 0)
        let result = try ImageExport(doc).data()
        let bitmap = try #require(NSBitmapImageRep(data:result))
        #expect(bitmap.pixelsWide == 1370 && bitmap.pixelsHigh == 1050)
        let middle = try #require(bitmap.colorAt(x:512,y:700)?.usingColorSpace(.sRGB))
        #expect(middle.alphaComponent > 0.99 && middle.blueComponent > 0.5)
        let encoded = try JSONEncoder().encode(FrameTemplate(doc))
        let restored = try JSONDecoder().decode(FrameTemplate.self,from:encoded)
        try restored.validate()
        #expect(restored.style == doc.style)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = StudioLibrary(root:root)
        library.refresh()
        for _ in 0..<300 {
            if !library.items.isEmpty { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(library.displayed.map(\.url) == BuiltinFrame.allCases.map(\.url))
        library.category = BuiltinSticker.islandCategory
        #expect(library.displayed.map(\.url) == [BuiltinFrame.seaBreeze.url, BuiltinFrame.islandPost.url])
        library.category = "圣诞"
        #expect(library.displayed.map(\.url) == [BuiltinFrame.parade.url, BuiltinFrame.christmas.url])
        library.query = "巡游"
        #expect(library.displayed.first?.thumbnail != nil)
        #expect(library.displayed.count == 1)
        if let location = ProcessInfo.processInfo.environment["FRAMENOTE_STUDIO"] {
            let dir = URL(fileURLWithPath:location)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try encoded.write(to:dir.appendingPathComponent("SnowParade.framenote"))
            try result.write(to:dir.appendingPathComponent("SnowParade-example.png"))
            editor.library.items = library.items
            try await capture(editor,to:dir.appendingPathComponent("SnowParade-studio.png"))
        }
    }
}
