import AppKit
import FrameCore
import UniformTypeIdentifiers
import CoreImage
import Vision

enum Shelf: String, CaseIterable {
    case frame = "相框", sticker = "贴纸", background = "背景", template = "模板"
}

private func artworkURL(_ filename: String) -> URL {
    if let file = Bundle.main.url(forResource:filename, withExtension:"png", subdirectory:"Art") { return file }
    #if DEBUG
    return URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/Art/\(filename).png")
    #else
    // 发布包只查找随应用分发的素材，避免把构建机路径写入可执行文件。
    return Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Art/\(filename).png")
    #endif
}

enum BuiltinFrame: String, CaseIterable, Sendable {
    case seaBreeze = "SeaBreeze"
    case islandPost = "IslandPost"
    case parade = "SnowParade"
    case christmas = "Christmas"

    static let available = allCases.filter { FileManager.default.isReadableFile(atPath: $0.url.path) }

    var title: String { "自嘲熊 · " + shortTitle }

    var shortTitle: String {
        switch self {
        case .seaBreeze: return "椰风海岸"
        case .islandPost: return "海岛来信"
        case .parade: return "雪夜巡游"
        case .christmas: return "圣诞"
        }
    }

    var category: String {
        switch self {
        case .seaBreeze, .islandPost: return BuiltinSticker.islandCategory
        case .parade, .christmas: return "圣诞"
        }
    }

    var symbol: String {
        switch self {
        case .seaBreeze: return "beach.umbrella.fill"
        case .islandPost: return "envelope.fill"
        case .parade: return "snowflake"
        case .christmas: return "gift.fill"
        }
    }

    var url: URL { artworkURL(rawValue) }
}

enum BuiltinSticker: String, CaseIterable, Sendable {
    case camera = "KumaCamera", coconut = "KumaCoconut", float = "KumaFloat"
    case heart = "KumaHeart", suitcase = "KumaSuitcase", nap = "KumaNap"
    case christmas = "KumaChristmas"

    static let islandCategory = "自嘲熊 · 海岛假日"
    var category: String { self == .christmas ? "自嘲熊 · 圣诞" : Self.islandCategory }
    var url: URL { artworkURL(rawValue) }
    var title: String {
        switch self {
        case .camera: return "看镜头"
        case .coconut: return "椰子冰冰"
        case .float: return "去漂流"
        case .heart: return "抱个心"
        case .suitcase: return "出发啦"
        case .nap: return "枕星入梦"
        case .christmas: return "圣诞蛋糕熊"
        }
    }
}

struct LibraryItem: Identifiable {
    var id: String { url.path }
    var builtinFrame: BuiltinFrame? {
        guard kind == .frame else { return nil }
        return BuiltinFrame.allCases.first { $0.url == url }
    }
    var caption: String { builtinFrame?.shortTitle ?? name }
    var url: URL
    var name: String
    var kind: Shelf
    var category: String
    var thumbnail: CGImage?
}

@MainActor
final class StudioLibrary: ObservableObject {
    struct Metadata: Codable {
        var reuse: Bool?
        var automaticLookup: Bool?
        var convertToGCJ: Bool?
        var lastTemplate: String?
        var favorites = Set<String>()
        var recent: [String] = []
        var groups: [String:String] = [:]
    }
    @Published var shelf = Shelf.frame
    @Published var presetsExpanded = true
    @Published var query = ""
    @Published var category = "全部"
    @Published var items: [LibraryItem] = []
    @Published var meta = Metadata()
    @Published var importing = false
    @Published var problem: String?
    let root: URL

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("FrameNote/Library")
        if let data = try? Data(contentsOf:self.root.appendingPathComponent("library.json")),
           let stored = try? JSONDecoder().decode(Metadata.self,from:data) { meta = stored }
    }

    var showsPresets: Bool { shelf == .frame && category == "全部" && query.isEmpty }

    var displayed: [LibraryItem] {
        let filtered = items.filter {
            $0.kind == shelf && (query.isEmpty || ($0.name + (meta.groups[$0.id] ?? $0.category)).localizedCaseInsensitiveContains(query))
        }
        switch category {
        case "全部": return filtered
        case "收藏": return filtered.filter { meta.favorites.contains($0.id) }
        case "最近": return meta.recent.compactMap { id in filtered.first { $0.id == id } }
        default: return filtered.filter { (meta.groups[$0.id] ?? $0.category) == category }
        }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            try JSONEncoder().encode(meta).write(to:root.appendingPathComponent("library.json"),options:.atomic)
        } catch { problem = error.localizedDescription }
    }

    func used(_ item:LibraryItem) {
        if item.kind == .template { meta.lastTemplate = item.url.lastPathComponent }
        meta.recent.removeAll { $0 == item.id }
        meta.recent.insert(item.id,at:0)
        meta.recent = Array(meta.recent.prefix(60))
        save()
    }

    func refresh() {
        let base = root
        Task {
            let list = await Task.detached(priority:.userInitiated) {
                var result: [LibraryItem] = []
                for kind in Shelf.allCases {
                    let folder = base.appendingPathComponent(kind.rawValue)
                    var urls = (try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,
                                  options:.skipsHiddenFiles)) ?? []
                    urls.sort { $0.lastPathComponent < $1.lastPathComponent }
                    let builtins: [(url:URL, name:String, category:String)]
                    switch kind {
                    case .frame: builtins = BuiltinFrame.available.map { ($0.url, $0.title, $0.category) }
                    case .sticker: builtins = BuiltinSticker.allCases.map { ($0.url, $0.title, $0.category) }
                    case .background, .template: builtins = []
                    }
                    urls.insert(contentsOf:builtins.map(\.url),at:0)
                    for url in urls {
                        let builtin = builtins.first { $0.url == url }
                        let name = builtin?.name ?? url.deletingPathExtension().lastPathComponent
                        let thumb = kind == .template ? base.appendingPathComponent(".thumbs/"+name+".png") : url
                        let image = try? Photo(.file(thumb),previewLimit:240).preview
                        if image != nil || kind == .template {
                            result.append(LibraryItem(url:url,name:name,kind:kind,category:builtin?.category ?? "我的素材",thumbnail:image))
                        }
                    }
                }
                return result
            }.value
            items = list
        }
    }

    func importPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "导入" + shelf.rawValue
        if shelf != .template { panel.allowedContentTypes = [.image] }
        panel.begin { [weak self] response in
            if response == .OK, let self { self.add(panel.urls,as:self.shelf) }
        }
    }

    func add(_ urls:[URL],as kind:Shelf,preview:Data? = nil) {
        let folder = root.appendingPathComponent(kind.rawValue)
        let thumbs = root.appendingPathComponent(".thumbs")
        importing = true
        Task {
            defer { importing = false }
            do {
                let imported = try await Task.detached(priority:.userInitiated) {
                    let fm = FileManager.default
                    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
                    try fm.createDirectory(at:thumbs,withIntermediateDirectories:true)
                    var files: [URL] = []
                    for url in urls {
                        if url.hasDirectoryPath, let e = fm.enumerator(at:url,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles,.skipsPackageDescendants]) {
                            for case let child as URL in e.allObjects where !child.hasDirectoryPath { files.append(child) }
                        } else { files.append(url) }
                    }
                    var imported: [URL] = []
                    for url in files {
                        if kind == .template {
                            guard url.pathExtension.lowercased() == "framenote",
                                  (try? FrameTemplate.read(from:url)) != nil else { continue }
                        } else if (try? Photo(.file(url),previewLimit:64)) == nil { continue }
                        let name = url.deletingPathExtension().lastPathComponent
                        var n = 1, dest = folder.appendingPathComponent(url.lastPathComponent)
                        while fm.fileExists(atPath:dest.path) {
                            n += 1
                            dest = folder.appendingPathComponent(name+" (\(n))."+url.pathExtension)
                        }
                        try fm.copyItem(at:url,to:dest)
                        if kind == .template {
                            let pic = preview ?? (try? FrameTemplate.read(from:url).thumbnail())
                            try pic?.write(to:thumbs.appendingPathComponent(dest.deletingPathExtension().lastPathComponent+".png"))
                        }
                        imported.append(dest)
                    }
                    return imported
                }.value
                if imported.isEmpty { problem = "所选项目中没有可用的" + kind.rawValue }
                category = "全部"
                query = ""
                shelf = kind
                if kind == .template, let last = imported.last {
                    meta.lastTemplate = last.lastPathComponent
                    save()
                }
                refresh()
            } catch { problem = error.localizedDescription }
        }
    }

    func assign(_ item:LibraryItem) {
        let alert = NSAlert()
        alert.messageText = "设置分类"
        let text = NSTextField(string:meta.groups[item.id] ?? item.category)
        text.frame.size = NSSize(width:220,height:24)
        alert.accessoryView = text
        alert.addButton(withTitle:"保存")
        alert.addButton(withTitle:"取消")
        if alert.runModal() == .alertFirstButtonReturn, !text.stringValue.isEmpty {
            meta.groups[item.id] = text.stringValue
            category = "全部"
            save()
        }
    }
}

extension FrameTemplate {
    static func read(from url:URL) throws -> Self {
        guard try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0 < 200_000_000 else { throw ExportError.memory }
        let recipe = try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))
        try recipe.validate()
        return recipe
    }
}

enum Cutout {
    static func extract(_ art:Artwork) throws -> Artwork {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage:art.image,options:[:])
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw PhotoError.unreadable }
        let buffer = try result.generateMaskedImage(ofInstances:result.allInstances,from:handler,croppedToInstancesExtent:true)
        guard let bytes = CIContext().pngRepresentation(of:CIImage(cvPixelBuffer:buffer),format:.RGBA8,
              colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!) else { throw PhotoError.unreadable }
        return try Artwork(data:bytes,name:art.name + " · 抠图")
    }
}
