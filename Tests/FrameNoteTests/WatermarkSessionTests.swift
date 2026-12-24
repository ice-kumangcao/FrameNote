import AppKit
import FrameCore
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import FrameNote

@MainActor
struct WatermarkSessionTests {
    func fixture(day: String = "2025:12:24", city: String? = "杭州市", type:UTType = .jpeg, latitude:Double = 30.25, longitude:Double = 120.15, datum:String? = nil) throws -> Data {
        let source = try #require(CGImageSourceCreateWithData(StudioTests().sample() as CFData,nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source,0,nil))
        let data = NSMutableData()
        let sink = try #require(CGImageDestinationCreateWithData(data,type.identifier as CFString,1,nil))
        var gps: [CFString:Any] = [
            kCGImagePropertyGPSLatitude:latitude,kCGImagePropertyGPSLatitudeRef:"N",
            kCGImagePropertyGPSLongitude:longitude,kCGImagePropertyGPSLongitudeRef:"E"
        ]
        gps[kCGImagePropertyGPSMapDatum] = datum
        var properties: [CFString:Any] = [
            kCGImagePropertyExifDictionary:[kCGImagePropertyExifDateTimeOriginal:day + " 16:08:27",
                                            kCGImagePropertyExifOffsetTimeOriginal:"+08:00"],
            kCGImagePropertyGPSDictionary:gps
        ]
        if let city { properties[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCCity:city,kCGImagePropertyIPTCSubLocation:"西湖"] }
        CGImageDestinationAddImage(sink,image,properties as CFDictionary)
        try #require(CGImageDestinationFinalize(sink))
        return data as Data
    }

    @Test func heicMetadata() throws {
        let data = try fixture(type:.heic)
        let info = try Photo(.clipboard(data)).capture
        #expect(info.date == "2025.12.24" && info.time == "16:08:27")
        #expect(info.coordinates?.latitude == 30.25)
    }

    @Test func jpegAndWatermark() async throws {
        let editor = Editor(automaticLookup:false)
        editor.resize(CGSize(width:670,height:720),density:2)
        try await loadTestPhoto(editor, .clipboard(try fixture()), frame: .parade)
        for _ in 0..<300 {
            if editor.busy == nil { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        let plain = try #require(editor.document)
        #expect(plain.photo.capture.coordinates?.longitude == 120.15)
        #expect(plain.photo.capture.city == "杭州市")
        #expect(plain.watermarkLines.isEmpty)
        var mark = Watermark()
        mark.place = .address
        editor.studio { $0.watermark = mark }
        editor.inspector = .watermark
        let doc = try #require(editor.document)
        #expect(doc.watermarkLines == ["2025.12.24  16:08","杭州市 · 西湖"])
        let photo = try ImageExport(doc).data()
        let original = try ImageExport(plain).data()
        #expect(photo != original)
        let rect = try #require(doc.watermarkLayout?.frame)
        let x = Int(rect.midX), y = Int(rect.minY+6)
        let before = try #require(NSBitmapImageRep(data:original)?.colorAt(x:x,y:y)?.usingColorSpace(.sRGB))
        let after = try #require(NSBitmapImageRep(data:photo)?.colorAt(x:x,y:y)?.usingColorSpace(.sRGB))
        #expect(after.blueComponent < before.blueComponent)
        let jpeg = try ImageExport(doc,options:ExportOptions(format:.jpeg)).data()
        for data in [photo,jpeg] {
            let capture = try Photo(.clipboard(data)).capture
            #expect(capture.coordinates == nil && capture.address == nil && capture.date == nil)
        }
        if let location = ProcessInfo.processInfo.environment["FRAMENOTE_WATERMARK"] {
            let dir = URL(fileURLWithPath:location)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try photo.write(to:dir.appendingPathComponent("Watermark.png"))
            for theme in [Watermark.Theme.simple,.film] {
                var variant = doc
                variant.style.studio.watermark?.theme = theme
                try ImageExport(variant).data().write(to:dir.appendingPathComponent(theme == .film ? "Film.png" : "Simple.png"))
            }
            var template = FrameTemplate(doc)
            template.style.studio.watermark?.place = .city
            try JSONEncoder().encode(template).write(to:dir.appendingPathComponent("SnowParade-Watermark.framenote"))
            editor.library.items = try BuiltinFrame.available.map { frame in
                LibraryItem(url:frame.url,name:frame.title,kind:.frame,category:frame.category,thumbnail:try Photo(.file(frame.url),previewLimit:240).preview)
            }
            try await StudioTests().capture(editor,to:dir.appendingPathComponent("Inspector.png"))
        }
        editor.undo()
        #expect(editor.document?.watermarkLines.isEmpty == true)
        editor.redo()
        #expect(editor.document?.watermarkLines == doc.watermarkLines)
        editor.editCaption(typing:true) { $0.site = "自填地名" }
        editor.endTyping()
        editor.preset("拍立得")
        #expect(editor.document?.watermarkLines.last == "杭州市 · 自填地名")
        editor.load(.clipboard(try fixture(day:"2026:01:02",city:nil)),keep:true)
        try await EditorTests().waitForImport(editor)
        #expect(editor.document?.watermarkLines == ["2026.01.02  16:08"])
    }

    @Test func lookupIsPhotoSpecific() async throws {
        let editor = Editor(automaticLookup:false)
        editor.load(.clipboard(try fixture(city:nil)))
        try await EditorTests().waitForImport(editor)
        editor.studio { $0.watermark = Watermark() }
        editor.lookupPlace { _ in PlaceResult(city:"深圳市",address:"测试地址",mapDetails:MapPlaceDetails(name:"深圳市",areas:[])) }
        await editor.lookupTask?.value
        #expect(editor.document?.watermarkLines.last == "深圳市")
        editor.undo()
        #expect(editor.document?.captionEdits.lookupCity == nil)
        editor.lookupPlace { _ in
            try? await Task.sleep(for:.milliseconds(500))
            return PlaceResult(city:"旧图",address:"旧地点")
        }
        let task = editor.lookupTask
        editor.load(.clipboard(try StudioTests().sample()),keep:true)
        try await EditorTests().waitForImport(editor)
        await task?.value
        #expect(editor.document?.watermarkLines.isEmpty == true)
        #expect(!editor.lookingUp)
    }

    @Test func perFileBatch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        var doc = EditDocument(photo:try Photo(.clipboard(fixture())))
        doc.style.studio.watermark = Watermark()
        doc.captionEdits.place = "不应出现在批量成品"
        let template = FrameTemplate(doc)
        for (name,data) in [("a",try fixture()),("b",try fixture(day:"2026:02:03",city:"南京市")),("c",try StudioTests().sample())] {
            let file = dir.appendingPathComponent(name+(name == "c" ? ".png" : ".jpg"))
            try data.write(to:file)
            try Batch.write(template,source:file,folder:dir,options:ExportOptions())
            let saved = try Data(contentsOf:dir.appendingPathComponent(name+"-FrameNote.png"))
            let expected = EditDocument(photo:try Photo(.file(file)),style:template.style)
            let result = try ImageExport(expected).data()
            #expect(saved == result)
        }
    }
}

extension WatermarkSessionTests {
    /// Explicit opt-in only. Uses generated landmark fixtures, never a user image.
    @Test(.enabled(if:ProcessInfo.processInfo.environment["FRAMENOTE_TEST_MAPS"] == "1"))
    func mapService() async throws {
        let gps = try #require(Photo(.clipboard(fixture(city:nil))).capture.coordinates)
        let result = try await PlaceResult.resolveWithSites(gps)
        #expect(result.city?.isEmpty == false)
        #expect(result.address?.isEmpty == false)
        print("Map fixture",result.city ?? "-",result.address ?? "-",result.site ?? "-",result.nearby)
        #expect(result.site?.isEmpty == false || !result.nearby.isEmpty)
        #expect(result.nearby.allSatisfy { (0...500).contains($0.meters) })
        let bund = try #require(Photo(.clipboard(fixture(city:nil,latitude:31.2400,longitude:121.4900))).capture.coordinates)
        let places = try await PlaceResult.resolveWithSites(bund)
        print("Bund fixture",places.city ?? "-",places.site ?? "-",places.nearby)
        #expect(!places.nearby.isEmpty)
        #expect(places.nearby.map(\.meters) == places.nearby.map(\.meters).sorted())
    }
}

extension WatermarkSessionTests {
    @Test func dragAndCopy() async throws {
        let editor = Editor(automaticLookup:false)
        editor.load(.clipboard(try fixture()))
        try await EditorTests().waitForImport(editor)
        editor.resize(CGSize(width:700,height:560),density:2)
        editor.studio { $0.watermark = Watermark() }
        let rect = try #require(editor.document?.watermarkLayout?.frame)
        let surface = CanvasInput(editor:editor)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:700,height:560),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = surface
        let center = editor.viewport.canvasPoint(CGPoint(x:rect.midX,y:rect.midY))
        let target = CGPoint(x:center.x-100,y:center.y-150)
        func event(_ type: NSEvent.EventType,_ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with:type,location:surface.convert(point,to:nil),modifierFlags:[],
                    timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1))
        }
        surface.mouseDown(with:try event(.leftMouseDown,center))
        surface.mouseDragged(with:try event(.leftMouseDragged,target))
        surface.mouseUp(with:try event(.leftMouseUp,target))
        let moved = try #require(editor.document?.watermarkLayout?.frame)
        #expect(moved.minX < rect.minX && moved.minY < rect.minY)
        #expect(editor.inspector == .watermark)
        editor.undo()
        #expect(editor.document?.watermarkLayout?.frame == rect)
        editor.redo()
        #expect(editor.document?.watermarkLayout?.frame == moved)
        let doc = try #require(editor.document)
        let expected = try ImageExport(doc).data()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        editor.copyImage(to:board)
        for _ in 0..<400 {
            if editor.exportStage == nil { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        let copied = try #require(board.data(forType:.png))
        #expect(copied == expected)
    }
}

extension WatermarkSessionTests {
    @Test func nearbyChoice() async throws {
        #expect(PlaceResult.siteName(city:"杭州市",name:"西湖街道",areas:["杭州西湖风景名胜区"],street:nil) == "杭州西湖风景名胜区")
        #expect(PlaceResult.siteName(city:"上海市",name:"黄浦公园",areas:["外滩"],street:"中山东一路") == "黄浦公园")
        #expect(PlaceResult.siteName(city:"上海市",name:"人民公园-相亲角",areas:["人民公园"],street:"南京西路") == "人民公园")
        #expect(PlaceResult.siteName(city:"上海市",name:"中山东一路29号",areas:["淮海路"],street:"中山东一路") == nil)
        #expect(PlaceResult.siteName(city:"上海市",name:"外滩",areas:[],street:"中山东一路") == "外滩")
        let editor = Editor(automaticLookup:false)
        editor.load(.clipboard(try fixture(city:nil)))
        try await EditorTests().waitForImport(editor)
        var mark = Watermark()
        mark.place = .local
        editor.studio { $0.watermark = mark }
        editor.lookupPlace { _ in
            PlaceResult(city:"杭州市",address:"中国浙江省杭州市西湖区",site:"西湖区",
                        nearby:[NearbySite(name:"断桥残雪",meters:85)])
        }
        await editor.lookupTask?.value
        #expect(editor.document?.watermarkLines.last == "杭州市")
        let choice = try #require(editor.nearbySites.first)
        editor.editCaption { $0.site = choice.name }
        #expect(editor.document?.watermarkLines.last == "杭州市 · 断桥残雪")
        let doc = try #require(editor.document)
        let payload = String(decoding:try JSONEncoder().encode(FrameTemplate(doc)),as:UTF8.self)
        #expect(!payload.contains("断桥残雪") && !payload.contains("杭州市"))
        editor.undo()
        #expect(editor.document?.watermarkLines.last == "杭州市")
        editor.load(.clipboard(try StudioTests().sample()),keep:true)
        try await EditorTests().waitForImport(editor)
        #expect(editor.nearbySites.isEmpty && editor.document?.watermarkLines.isEmpty == true)
    }

    @Test func transparentWatermark() async throws {
        let editor = try await StudioTests().session(frame:.parade)
        editor.load(.clipboard(try fixture()),keep:true)
        try await EditorTests().waitForImport(editor)
        var mark = Watermark()
        mark.place = .local
        mark.backgroundOpacity = 0
        editor.studio { $0.watermark = mark }
        editor.inspector = .watermark
        let doc = try #require(editor.document)
        let result = try ImageExport(doc).data()
        let rect = try #require(doc.watermarkLayout?.frame)
        var plain = doc
        plain.style.studio.watermark = nil
        let original = try ImageExport(plain).data()
        let x = Int(rect.midX), y = Int(rect.minY + 2)
        let marked = try #require(NSBitmapImageRep(data:result))
        let clean = try #require(NSBitmapImageRep(data:original))
        #expect(marked.colorAt(x:x,y:y) == clean.colorAt(x:x,y:y))
        let visible = (Int(rect.minY)..<Int(rect.maxY)).contains { row in
            (Int(rect.minX+30)..<Int(rect.maxX)).contains { col in
                (marked.colorAt(x:col,y:row)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.95
            }
        }
        #expect(visible)
        let payload = try JSONEncoder().encode(FrameTemplate(doc))
        let restored = try JSONDecoder().decode(FrameTemplate.self,from:payload)
        try restored.validate()
        #expect(restored.style.studio.watermark?.fillOpacity == 0)
        if let location = ProcessInfo.processInfo.environment["FRAMENOTE_WATERMARK"] {
            let dir = URL(fileURLWithPath:location)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try result.write(to:dir.appendingPathComponent("SnowParade-Local.png"))
            try payload.write(to:dir.appendingPathComponent("SnowParade-Local.framenote"))
            editor.library.items = try BuiltinFrame.available.map { frame in
                LibraryItem(url:frame.url,name:frame.title,kind:.frame,category:frame.category,thumbnail:try Photo(.file(frame.url),previewLimit:240).preview)
            }
            try await StudioTests().capture(editor,to:dir.appendingPathComponent("LocalInspector.png"))
        }
    }
}
