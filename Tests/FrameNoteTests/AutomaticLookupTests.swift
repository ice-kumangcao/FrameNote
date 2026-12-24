import AppKit
import Testing
import FrameCore
@testable import FrameNote

@MainActor
struct AutomaticLookupTests {
    private let samples = WatermarkSessionTests()

    private func temporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir
    }

    private func load(_ data: Data, _ editor: Editor, keep: Bool = false) async throws {
        editor.load(.clipboard(data),keep:keep)
        try await EditorTests().waitForImport(editor)
        await editor.lookupTask?.value
    }

    @Test func automaticOnImportAndPreference() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        var calls = 0
        let service = PlaceLookup { _ in
            calls += 1
            return PlaceResult(city:"杭州市",address:"杭州市西湖区",site:"西湖区",
                               mapDetails:MapPlaceDetails(name:"湖滨路8号",areas:[]))
        }
        let editor = Editor(library:StudioLibrary(root:dir),placeLookup:service)
        #expect(editor.automaticLookup)
        let data = try samples.fixture(city:nil)
        try await load(data,editor)
        #expect(calls == 1 && !editor.modified && !editor.canUndo)
        #expect(editor.document?.automaticPlace?.city == "杭州市")
        var mark = Watermark()
        mark.place = .local
        editor.studio { $0.watermark = mark }
        #expect(editor.document?.watermarkLines.last == "杭州市")
        editor.editCaption { $0.site = "白堤" }
        #expect(editor.document?.watermarkLines.last == "杭州市 · 白堤")
        editor.undo()
        #expect(editor.document?.watermarkLines.last == "杭州市")
        let doc = try #require(editor.document)
        let json = String(decoding:try JSONEncoder().encode(FrameTemplate(doc)),as:UTF8.self)
        #expect(doc.resolvedCaption.mapDetails?.name == "湖滨路8号")
        #expect(!json.contains("杭州市") && !json.contains("西湖区") && !json.contains("湖滨路"))
        try await load(data,editor,keep:true)
        #expect(calls == 1)
        editor.setAutomaticLookup(false)
        let next = Editor(library:StudioLibrary(root:dir),placeLookup:service)
        #expect(!next.automaticLookup)
        try await load(data,next)
        #expect(next.document?.automaticPlace == nil)
        next.setAutomaticLookup(true)
        await next.lookupTask?.value
        #expect(next.document?.automaticPlace?.city == "杭州市")
        try await load(StudioTests().sample(),next)
        #expect(next.document?.automaticPlace == nil && calls == 1)
    }

    @Test func defaultGCJForEveryLookup() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        let raw = try samples.fixture(city:nil,latitude:39.915,longitude:116.404,datum:"WGS-84")
        let info = try Photo(.clipboard(raw)).capture
        let original = try #require(info.coordinates)
        let corrected = try #require(info.mapCoordinate(convertToGCJ:true))
        #expect(abs(corrected.latitude - 39.91640428) < 0.00001)
        #expect(abs(corrected.longitude - 116.4102445) < 0.00001)
        let lookup = PlaceLookup { point in
            #expect(point == corrected)
            return PlaceResult(mapDetails:MapPlaceDetails(name:"校正地点",areas:[]))
        }
        let editor = Editor(library:StudioLibrary(root:dir),automaticLookup:true,placeLookup:lookup)
        #expect(editor.convertToGCJ)
        try await load(raw,editor)
        editor.studio { $0.watermark = Watermark() }
        #expect(editor.document?.watermarkLines.last == "校正地点")
        editor.inspector = .watermark
        editor.loadNearbyIfNeeded { point in
            #expect(point == corrected)
            return [NearbySite(name:"附近公园",meters:80)]
        }
        await editor.nearbyTask?.value
        #expect(editor.nearbySites.count == 1)
        editor.lookupPlace { point in
            #expect(point == corrected)
            return PlaceResult(city:"北京市")
        }
        await editor.lookupTask?.value
        let file = dir.appendingPathComponent("datum.jpg")
        try raw.write(to:file)
        let doc = try #require(editor.document)
        let missed = try await Batch.export(FrameTemplate(doc),source:file,folder:dir,options:ExportOptions(),lookup:lookup)
        #expect(!missed)
        editor.studio { $0.watermark?.place = .gps }
        #expect(editor.document?.watermarkLines.last == original.label)
    }

    @Test func conversionPreferenceAndManualLookup() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        let data = try samples.fixture(city:nil)
        let source = try #require(Photo(.clipboard(data)).capture.coordinates)
        let lookup = PlaceLookup { _ in
            Issue.record("关闭自动查询时不应联网")
            return PlaceResult()
        }
        let editor = Editor(library:StudioLibrary(root:dir),automaticLookup:false,placeLookup:lookup)
        try await load(data,editor)
        editor.studio { $0.watermark = Watermark() }
        #expect(editor.queryCoordinate != source)
        editor.lookupPlace { point in
            #expect(point != source)
            return PlaceResult(mapDetails:MapPlaceDetails(name:"岛屿",areas:[]),
                               nearby:[NearbySite(name:"旧地点",meters:25)])
        }
        await editor.lookupTask?.value
        #expect(editor.document?.watermarkLines.last == "岛屿")
        editor.editCaption { $0.site = "手填" }
        editor.setConvertToGCJ(false)
        #expect(editor.queryCoordinate == source && editor.nearbySites.isEmpty)
        #expect(editor.document?.watermarkLines.last == "手填")
        editor.undo()
        #expect(editor.document?.watermarkLines.count == 1)
        #expect(editor.document?.resolvedCaption.mapDetails == nil)
        #expect(!Editor(library:StudioLibrary(root:dir)).convertToGCJ)
        editor.lookupPlace { point in
            #expect(point == source)
            return PlaceResult(mapDetails:MapPlaceDetails(name:"原始地点",areas:[]))
        }
        await editor.lookupTask?.value
        #expect(editor.document?.watermarkLines.last == "原始地点")
        let file = dir.appendingPathComponent("original.jpg")
        try data.write(to:file)
        let service = PlaceLookup { point in
            #expect(point == source)
            return PlaceResult(mapDetails:MapPlaceDetails(name:"原始地点",areas:[]))
        }
        let doc = try #require(editor.document)
        let missed = try await Batch.export(FrameTemplate(doc),source:file,folder:dir,options:ExportOptions(),
                                            lookup:service,convertToGCJ:editor.convertToGCJ)
        #expect(!missed)
        editor.setConvertToGCJ(true)
        #expect(editor.lookupTask == nil && editor.document?.watermarkLines.count == 1)
        #expect(Editor(library:StudioLibrary(root:dir)).convertToGCJ)
    }

    @Test func conversionSwitchCancelsPreviousLookup() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        let data = try samples.fixture(city:nil)
        let source = try #require(Photo(.clipboard(data)).capture.coordinates)
        let lookup = PlaceLookup { point in
            if point != source { try? await Task.sleep(for:.milliseconds(150)) }
            return PlaceResult(mapDetails:MapPlaceDetails(name:point == source ? "原坐标" : "已转换",areas:[]))
        }
        let editor = Editor(library:StudioLibrary(root:dir),automaticLookup:true,placeLookup:lookup)
        editor.load(.clipboard(data))
        try await EditorTests().waitForImport(editor)
        let previous = editor.lookupTask
        editor.setConvertToGCJ(false)
        await editor.lookupTask?.value
        await previous?.value
        #expect(editor.document?.automaticPlace?.mapDetails?.label == "原坐标")
        editor.setConvertToGCJ(true)
        await editor.lookupTask?.value
        #expect(editor.document?.automaticPlace?.mapDetails?.label == "已转换")
        #expect(!editor.modified && !editor.canUndo)
    }

    @Test func ignoreLateResponseAndRespectManualText() async throws {
        let service = PlaceLookup { _ in
            try? await Task.sleep(for:.milliseconds(220))
            return PlaceResult(city:"旧城市")
        }
        let editor = Editor(automaticLookup:true,placeLookup:service)
        let data = try samples.fixture(city:nil)
        let plain = try StudioTests().sample()
        editor.load(.clipboard(data))
        try await EditorTests().waitForImport(editor)
        editor.studio { $0.watermark = Watermark() }
        #expect(!editor.canRender && editor.lookingUp)
        let old = editor.lookupTask
        try await load(plain,editor,keep:true)
        await old?.value
        #expect(editor.canRender && editor.document?.watermarkLines.isEmpty == true)
        editor.load(.clipboard(data),keep:true)
        try await EditorTests().waitForImport(editor)
        editor.studio { $0.watermark?.place = .city }
        editor.editCaption { $0.place = "手填地点" }
        await editor.lookupTask?.value
        #expect(editor.document?.watermarkLines.last == "手填地点")
        #expect(editor.canRender)
    }

    @Test func batchResolvesEachPhoto() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        var calls = 0
        let lookup = PlaceLookup { coordinate in
            calls += 1
            if coordinate.latitude > 32 { throw URLError(.notConnectedToInternet) }
            return coordinate.latitude < 31
                ? PlaceResult(mapDetails:MapPlaceDetails(name:"白堤",areas:["西湖风景区"]))
                : PlaceResult(mapDetails:MapPlaceDetails(name:nil,areas:["黄浦公园"]))
        }
        let first = try samples.fixture(city:nil)
        var doc = EditDocument(photo:try Photo(.clipboard(first)))
        var mark = Watermark()
        #expect(mark.place == .photo)
        mark.showDivider = false
        mark.backgroundOpacity = 0
        doc.style.studio.watermark = mark
        doc.captionEdits.site = "不会带入"
        let template = FrameTemplate(doc)
        let cases: [(String,Data,PhotoPlace?,Bool)] = [
            ("a",first,PhotoPlace(city:nil,address:nil,site:nil,mapDetails:MapPlaceDetails(name:"白堤",areas:["西湖风景区"])),false),
            ("b",try samples.fixture(city:nil,latitude:31.24),PhotoPlace(city:nil,address:nil,site:nil,mapDetails:MapPlaceDetails(name:nil,areas:["黄浦公园"])),false),
            ("c",first,PhotoPlace(city:nil,address:nil,site:nil,mapDetails:MapPlaceDetails(name:"白堤",areas:["西湖风景区"])),false),
            ("d",try samples.fixture(latitude:33),nil,true),
            ("e",try StudioTests().sample(),nil,false)
        ]
        for (id,data,place,failed) in cases {
            let url = dir.appendingPathComponent(id+(id == "e" ? ".png" : ".jpg"))
            try data.write(to:url)
            let fallback = try await Batch.export(template,source:url,folder:dir,options:ExportOptions(),lookup:lookup)
            #expect(fallback == failed)
            var expected = EditDocument(photo:try Photo(.file(url)),style:template.style)
            expected.automaticPlace = place
            let output = try Data(contentsOf:dir.appendingPathComponent(id+"-FrameNote.png"))
            let reference = try ImageExport(expected).data()
            #expect(output == reference)
        }
        #expect(calls == 3)
        for mode in [Watermark.Place.hidden,.gps] {
            var skipped = template
            skipped.style.studio.watermark?.place = mode
            _ = try await Batch.export(skipped,source:dir.appendingPathComponent("d.jpg"),folder:dir,options:ExportOptions(),lookup:lookup)
        }
        #expect(calls == 3)
    }

    @Test func timeoutAndCancellation() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        let data = try samples.fixture(city:nil)
        let source = dir.appendingPathComponent("test.jpg")
        try data.write(to:source)
        var doc = EditDocument(photo:try Photo(.file(source)))
        doc.style.studio.watermark = Watermark()
        let template = FrameTemplate(doc)
        let service = PlaceLookup(timeout:.milliseconds(15)) { _ in
            try await Task.sleep(for:.seconds(10))
            return PlaceResult(city:"过期")
        }
        let missed = try await Batch.export(template,source:source,folder:dir,options:ExportOptions(),lookup:service)
        #expect(missed)
        var started = false
        let slow = PlaceLookup { _ in
            started = true
            try await Task.sleep(for:.seconds(10))
            return PlaceResult(city:"已取消")
        }
        let task = Task { try await Batch.export(template,source:source,folder:dir,options:ExportOptions(),lookup:slow) }
        for _ in 0..<100 {
            if started { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(started)
        task.cancel()
        do { _ = try await task.value; Issue.record("取消后不应写入") }
        catch is CancellationError {}
        #expect(!FileManager.default.fileExists(atPath:dir.appendingPathComponent("test-FrameNote-2.png").path))
    }

    @Test func dividerAndTemplate() async throws {
        let editor = try await StudioTests().session(frame:.parade)
        try await load(samples.fixture(),editor,keep:true)
        var mark = Watermark()
        mark.place = .local
        mark.backgroundOpacity = 0
        editor.studio { $0.watermark = mark }
        let legacy = try JSONDecoder().decode(Watermark.self,from:JSONEncoder().encode(mark))
        #expect(legacy.drawsDivider)
        let before = try #require(editor.document)
        editor.studio { $0.watermark?.showDivider = false }
        let doc = try #require(editor.document)
        let data = try ImageExport(doc).data()
        let original = try ImageExport(before).data()
        let rect = try #require(doc.watermarkLayout?.frame)
        #expect(rect == before.watermarkLayout?.frame)
        let a = try #require(NSBitmapImageRep(data:original))
        let b = try #require(NSBitmapImageRep(data:data))
        let y = Int(rect.midY)
        #expect((Int(rect.minX)..<Int(rect.minX)+16).contains { a.colorAt(x:$0,y:y) != b.colorAt(x:$0,y:y) })
        #expect(doc.watermarkLines == before.watermarkLines)
        let encoded = try JSONEncoder().encode(FrameTemplate(doc))
        let decoded = try JSONDecoder().decode(FrameTemplate.self,from:encoded)
        try decoded.validate()
        #expect(decoded.style.studio.watermark?.drawsDivider == false)
        editor.undo()
        #expect(editor.style.studio.watermark?.drawsDivider == true)
        editor.redo()
        #expect(editor.style.studio.watermark?.drawsDivider == false)
        if let location = ProcessInfo.processInfo.environment["FRAMENOTE_WATERMARK"] {
            let dir = URL(fileURLWithPath:location)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try data.write(to:dir.appendingPathComponent("NoDivider.png"))
            try encoded.write(to:dir.appendingPathComponent("NoDivider.framenote"))
        }
    }
}

extension AutomaticLookupTests {
    @Test(.enabled(if:ProcessInfo.processInfo.environment["FRAMENOTE_TEST_MAPS"] == "1"))
    func automaticMapService() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:root) }
        let editor = Editor(library:StudioLibrary(root:root))
        editor.resize(CGSize(width:670,height:720),density:2)
        // 公开样例为已核实的原始查询点，验证关闭转换后仍可复现。
        editor.setConvertToGCJ(false)
        let first = try samples.fixture(city:nil)
        let second = try samples.fixture(city:nil,latitude:31.24,longitude:121.49)
        let park = try samples.fixture(city:nil,latitude:31.2417,longitude:121.4911)
        let island = try samples.fixture(city:nil,latitude:18.2268,longitude:109.3669)
        let file = root.appendingPathComponent("Hangzhou.jpg")
        try first.write(to:file)
        try await loadTestPhoto(editor, .file(file), frame: .parade)
        await editor.lookupTask?.value
        for _ in 0..<300 {
            if editor.busy == nil { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        var mark = Watermark()
        #expect(mark.place == .photo)
        mark.showDivider = false
        mark.backgroundOpacity = 0
        editor.studio { $0.watermark = mark }
        let doc = try #require(editor.document)
        let hz = try #require(doc.automaticPlace)
        #expect(hz.city?.contains("杭州") == true && hz.site != nil)
        print("Opened photo",doc.watermarkLines)
        let url = root.appendingPathComponent("Shanghai.jpg")
        try second.write(to:url)
        let template = FrameTemplate(doc)
        let parkURL = root.appendingPathComponent("Park.jpg")
        try park.write(to:parkURL)
        let islandURL = root.appendingPathComponent("Island.jpg")
        try island.write(to:islandURL)
        for source in [file,url,parkURL,islandURL] {
            let fallback = try await Batch.export(template,source:source,folder:root,options:ExportOptions(),lookup:editor.placeLookup,convertToGCJ:editor.convertToGCJ)
            #expect(!fallback)
            var expected = EditDocument(photo:try Photo(.file(source)),style:template.style)
            let gps = try #require(expected.photo.capture.coordinates)
            let resolved = await editor.placeLookup.place(for:gps)
            expected.automaticPlace = resolved
            let city = source == file ? "杭州" : (source == islandURL ? "三亚" : "上海")
            #expect(resolved?.city?.contains(city) == true)
            let label = try #require(expected.watermarkLines.last)
            let details = try #require(expected.resolvedCaption.mapDetails)
            #expect(label == ([details.name].compactMap { $0 } + details.areas).joined(separator:" · "))
            if source == islandURL {
                print("Island",details.name ?? "-",details.areas,resolved?.address ?? "-")
                #expect(label.contains("牛王岛") && label.contains("西岛海洋文化旅游区"))
            }
            if source == parkURL {
                #expect(label.contains("公园"))
                var detailed = expected
                detailed.style.studio.watermark?.place = .address
                #expect(detailed.watermarkLines.last?.contains("公园") == true)
                #expect(detailed.watermarkLines.last?.contains("中山东一路") == false)
            }
            let filename = source.deletingPathExtension().lastPathComponent+"-FrameNote.png"
            let bytes = try Data(contentsOf:root.appendingPathComponent(filename))
            let expectedData = try ImageExport(expected).data()
            #expect(bytes == expectedData)
            print("Batch",filename,expected.watermarkLines)
            if let location = ProcessInfo.processInfo.environment["FRAMENOTE_WATERMARK"] {
                let dir = URL(fileURLWithPath:location)
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                try bytes.write(to:dir.appendingPathComponent(filename))
            }
        }
        try await load(park,editor,keep:true)
        #expect(editor.document?.watermarkLines.last?.contains("公园") == true)
        let parkLines = editor.document?.watermarkLines
        editor.inspector = .watermark
        editor.loadNearbyIfNeeded()
        await editor.nearbyTask?.value
        #expect(editor.document?.watermarkLines == parkLines)
        if let location = ProcessInfo.processInfo.environment["FRAMENOTE_WATERMARK"] {
            let dir = URL(fileURLWithPath:location)
            editor.library.items = try BuiltinFrame.available.map { frame in
                LibraryItem(url:frame.url,name:frame.title,kind:.frame,category:frame.category,thumbnail:try Photo(.file(frame.url),previewLimit:240).preview)
            }
            try await StudioTests().capture(editor,to:dir.appendingPathComponent("AutoInspector.png"))
        }
    }
}

extension AutomaticLookupTests {
    @Test func nearbyPlacesShareOneDistanceOrder() async throws {
        let shops = (1...16).map { NearbySite(name:"商店\($0)",meters:$0) }
        let candidates = PlaceResult.suggestions(shops + [
            NearbySite(name:"湖畔酒店（湖滨路店）",meters:120),
            NearbySite(name:"湖畔酒店",meters:99),NearbySite(name:"灵隐路99号",meters:1),
            NearbySite(name:"远山客栈",meters:501)])
        #expect(candidates == shops + [NearbySite(name:"湖畔酒店",meters:99)])
        let inns = (1...10).map { NearbySite(name:"山月\($0)民宿",meters:$0 * 2) }
        let mixed = PlaceResult.suggestions(inns + shops)
        #expect(mixed.count == 20)
        #expect(mixed.map(\.meters) == Array((inns + shops).map(\.meters).sorted().prefix(20)))
        #expect(PlaceResult.suggestions(inns) == inns)
        #expect(PlaceResult.siteName(city:"杭州市",name:"湖畔酒店",areas:["西湖景区"],street:"湖滨路") == "湖畔酒店")
        let editor = Editor(automaticLookup:false)
        try await load(samples.fixture(city:nil),editor)
        editor.studio { $0.watermark = Watermark(); $0.watermark?.place = .address }
        editor.lookupPlace { _ in
            PlaceResult(city:"杭州市",address:"湖滨路8号",district:"上城区",nearby:candidates)
        }
        await editor.lookupTask?.value
        #expect(editor.document?.watermarkLines.last == "杭州市 · 上城区")
        let name = try #require(editor.nearbySites.last?.name)
        editor.editCaption { $0.site = name }
        #expect(editor.document?.watermarkLines.last == "杭州市 · 上城区 · 湖畔酒店")
        editor.undo()
        #expect(editor.document?.watermarkLines.last == "杭州市 · 上城区")
    }

    @Test func detailedBatchOmitsStreets() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        let lookup = PlaceLookup { point in
            PlaceResult(city:"杭州市",address:"杭州市西湖区灵隐路12号",
                        site:point.latitude < 31 ? "山居酒店" : "灵隐路", district:"西湖区")
        }
        var doc = EditDocument(photo:try Photo(.clipboard(samples.fixture(city:nil))))
        doc.captionEdits.site = "仅当前照片的酒店"
        doc.style.studio.watermark = Watermark()
        doc.style.studio.watermark?.place = .address
        let recipe = FrameTemplate(doc)
        for (id,lat,expected) in [("a",30.0,"杭州市 · 西湖区 · 山居酒店"),("b",31.1,"杭州市 · 西湖区")] {
            let file = dir.appendingPathComponent(id+".jpg")
            try samples.fixture(city:nil,latitude:lat).write(to:file)
            let missed = try await Batch.export(recipe,source:file,folder:dir,options:ExportOptions(),lookup:lookup)
            #expect(!missed)
            var reference = EditDocument(photo:try Photo(.file(file)),style:recipe.style)
            reference.captionEdits.site = expected
            #expect(reference.watermarkLines.last == expected)
            let bytes = try Data(contentsOf:dir.appendingPathComponent(id+"-FrameNote.png"))
            #expect(try ImageExport(reference).data() == bytes)
        }
    }
}

extension AutomaticLookupTests {
    @Test func embeddedAddressSurvivesLookupAndBatch() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        let lookup = PlaceLookup { _ in
            PlaceResult(city:"杭州市",site:"湖边酒店",mapDetails:MapPlaceDetails(name:"湖滨路8号",areas:["湖边酒店"]))
        }
        let editor = Editor(library:StudioLibrary(root:dir),automaticLookup:true,placeLookup:lookup)
        let data = try samples.fixture()
        try await load(data,editor)
        editor.studio { $0.watermark = Watermark() }
        let doc = try #require(editor.document)
        #expect(doc.automaticPlace?.mapDetails?.name == "湖滨路8号")
        #expect(doc.watermarkLines.last == "杭州 · 西湖")
        editor.editCaption { $0.site = "断桥残雪" }
        #expect(editor.document?.watermarkLines.last == "杭州 · 断桥残雪")
        editor.undo()
        editor.lookupPlace { _ in PlaceResult(mapDetails:MapPlaceDetails(name:"白堤",areas:[])) }
        await editor.lookupTask?.value
        #expect(editor.document?.watermarkLines.last == "杭州 · 西湖")
        let file = dir.appendingPathComponent("original.jpg")
        try data.write(to:file)
        _ = try await Batch.export(FrameTemplate(doc),source:file,folder:dir,options:ExportOptions(),lookup:lookup)
        let bytes = try Data(contentsOf:dir.appendingPathComponent("original-FrameNote.png"))
        var expected = doc
        expected.automaticPlace = nil
        #expect(try ImageExport(expected).data() == bytes)
        try await load(samples.fixture(city:nil),editor,keep:true)
        #expect(editor.document?.watermarkLines.last == "湖滨路8号 · 湖边酒店")
    }

    @Test func defaultWatermarkShowsResolvedSiteOnOpenAndBatch() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        let lookup = PlaceLookup { _ in
            PlaceResult(city:"上海市", address:"上海市黄浦区南京东路20号",
                        site:"和平饭店", district:"黄浦区", mapDetails:MapPlaceDetails(name:"南京东路20号",areas:["南京路步行街","外滩"]))
        }
        let editor = Editor(automaticLookup:true,placeLookup:lookup)
        let data = try samples.fixture(city:nil)
        try await load(data,editor)
        editor.studio { $0.watermark = Watermark() }
        let doc = try #require(editor.document)
        #expect(doc.watermarkLines.last == "南京东路20号 · 南京路步行街 · 外滩")
        let file = dir.appendingPathComponent("walk.jpg")
        try data.write(to:file)
        let template = FrameTemplate(doc)
        let encoded = try JSONEncoder().encode(template)
        #expect(!String(decoding:encoded,as:UTF8.self).contains("南京路步行街"))
        let restored = try JSONDecoder().decode(FrameTemplate.self,from:encoded)
        try restored.validate()
        #expect(restored.style.studio.watermark?.place == .photo)
        _ = try await Batch.export(restored,source:file,folder:dir,options:ExportOptions(),lookup:lookup)
        var expected = doc
        expected.style.studio.watermark?.place = .city
        expected.captionEdits.place = "南京东路20号 · 南京路步行街 · 外滩"
        let bytes = try Data(contentsOf:dir.appendingPathComponent("walk-FrameNote.png"))
        #expect(try ImageExport(expected).data() == bytes)
        editor.studio { $0.watermark?.place = .local }
        #expect(editor.document?.watermarkLines.last == "上海市 · 和平饭店")
        editor.undo()
        editor.lookupPlace { _ in PlaceResult(city:"上海市",site:"和平饭店",mapDetails:MapPlaceDetails(name:"外滩",areas:[])) }
        await editor.lookupTask?.value
        #expect(editor.document?.watermarkLines.last == "外滩")
        editor.undo()
        #expect(editor.document?.watermarkLines.last == "南京东路20号 · 南京路步行街 · 外滩")
        editor.studio { $0.watermark?.place = .city }
        let cityOnly = FrameTemplate(try #require(editor.document))
        editor.applyTemplate(try JSONDecoder().decode(FrameTemplate.self,from:JSONEncoder().encode(cityOnly)))
        #expect(editor.document?.watermarkLines.last == "上海市")
    }
}

extension AutomaticLookupTests {
    @Test func nearbySuggestionsBeforeEnablingWatermark() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at:dir) }
        let lookup = PlaceLookup { _ in
            PlaceResult(city:"杭州市",address:"灵隐路20号",district:"西湖区",mapDetails:MapPlaceDetails(name:nil,areas:[]))
        }
        let editor = Editor(library:StudioLibrary(root:dir),automaticLookup:true,placeLookup:lookup)
        let data = try samples.fixture(city:nil)
        try await load(data,editor)
        editor.inspector = .watermark
        editor.resize(CGSize(width:670,height:720),density:2)
        let choices = [NearbySite(name:"山月酒店",meters:45),
                       NearbySite(name:"青山公园",meters:71),NearbySite(name:"湖畔咖啡馆",meters:82)]
        editor.loadNearbyIfNeeded { _ in choices }
        await editor.nearbyTask?.value
        #expect(editor.nearbySites == choices && !editor.modified)
        editor.studio { $0.watermark = Watermark() }
        #expect(editor.document?.watermarkLines == ["2025.12.24  16:08"])
        if let path = ProcessInfo.processInfo.environment["FRAMENOTE_WATERMARK"] {
            let folder = URL(fileURLWithPath:path)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try await StudioTests().capture(editor,to:folder.appendingPathComponent("NearbyInspector.png"))
        }
        editor.editCaption { $0.site = choices[1].name }
        #expect(editor.document?.watermarkLines.last == "杭州 · 青山公园")
        editor.undo()
        #expect(editor.document?.watermarkLines == ["2025.12.24  16:08"])
        editor.setAutomaticLookup(false)
        try await load(data,editor,keep:true)
        editor.inspector = .watermark
        editor.loadNearbyIfNeeded { _ in Issue.record("自动查询关闭后仍在查附近地点"); return choices }
        await editor.nearbyTask?.value
        #expect(editor.nearbySites.isEmpty)
    }
}
