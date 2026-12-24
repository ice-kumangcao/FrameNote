import SwiftUI
import AppKit
import ImageIO
import FrameCore
import UniformTypeIdentifiers

extension Editor {
    func studio(_ changeStudio:(inout Studio)->Void) {
        change { style in changeStudio(&style.studio) }
    }

    func updateSticker(_ modify:(inout Sticker)->Void) {
        guard let i = style.studio.stickers.firstIndex(where: { $0.id == stickerID }) else { return }
        studio { modify(&$0.stickers[i]) }
    }

    func pickSticker(_ id:UUID?) {
        select(nil)
        stickerID = id
        if id != nil { inspector = .sticker; showInspector = true }
    }

    func copySticker() {
        guard var copy = sticker else { return }
        copy.id = UUID()
        copy.position.x = min(0.95,copy.position.x+0.04)
        copy.position.y = min(0.95,copy.position.y+0.04)
        copy.locked = false
        studio { $0.stickers.append(copy) }
        pickSticker(copy.id)
    }

    func shiftSticker(_ step:Int) {
        guard let i = style.studio.stickers.firstIndex(where: { $0.id == stickerID }) else { return }
        if step == 0 {
            studio { $0.stickers.remove(at:i) }
            pickSticker(nil)
        } else if style.studio.stickers.indices.contains(i+step) {
            studio { $0.stickers.swapAt(i,i+step) }
        }
    }

    func positionSticker(_ p:CGPoint,snap:Bool) {
        guard let sticker, !sticker.locked else { return }
        let s = viewport.image, box = sticker.rect(s)
        func position(_ x:CGFloat,_ width:CGFloat,_ total:CGFloat) -> CGFloat {
            let anchors = [width/2,total/2,total-width/2]
            let v = snap ? anchors.first(where:{ abs(x-$0)*viewport.scale < 6 }) ?? x : x
            return min(1,max(0,v/total))
        }
        updateSticker { $0.position = CGPoint(x:position(p.x,box.width,s.width),y:position(p.y,box.height,s.height)) }
    }

    func applyFrame(_ frame: CanvasStyle) {
        select(nil)
        changeLayout { $0 = frame }
        activeCell = 0
        inspector = .studio
        showInspector = true
    }

    func useArtwork(_ url:URL,as kind:Shelf, at drop:CGPoint? = nil) {
        guard document != nil, busy == nil else { return }
        if kind == .frame, let preview = takeFramePreview(for: .artwork(url)) {
            applyFrame(preview)
            return
        }
        cancelFramePreview()
        busy = "读取素材…"
        Task {
            defer { self.busy = nil }
            do {
                if kind == .template {
                    let recipe = try await Task.detached { try FrameTemplate.read(from:url) }.value
                    applyTemplate(recipe)
                    return
                }
                if kind == .frame, let pixels = photo?.pixels {
                    let session = sessionID
                    let frame = try await FrameChoice.artwork(url).preview(on: style, pixels: pixels)
                    guard session == sessionID, !Task.isCancelled else { return }
                    applyFrame(frame)
                    return
                }
                let stickerName = kind == .sticker ? BuiltinSticker.allCases.first { $0.url == url }?.title : nil
                let art = try await Task.detached {
                    try Artwork(data:Data(contentsOf:url),name:stickerName ?? url.deletingPathExtension().lastPathComponent)
                }.value
                finishAction()
                select(nil)
                switch kind {
                case .background:
                    studio { $0.background = art; $0.surface = .picture }
                    inspector = .studio
                case .sticker:
                    var item = Sticker(art)
                    if let drop {
                        item.position = CGPoint(x:min(1,max(0,drop.x/viewport.image.width)),y:min(1,max(0,drop.y/viewport.image.height)))
                    }
                    studio { $0.stickers.append(item) }
                    pickSticker(item.id)
                case .frame, .template: break
                }
                showInspector = true
            } catch { self.library.problem = error.localizedDescription }
        }
    }

    func pickImage(_ kind: Shelf) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url { self?.useArtwork(url, as: kind) }
        }
    }

    func removeBackground() {
        guard let item = sticker else { return }
        busy = "正在本地提取主体…"
        Task {
            defer { self.busy = nil }
            do {
                let art = try await Task.detached { try Cutout.extract(item.art) }.value
                if stickerID == item.id { updateSticker { $0.art = art } }
            } catch { self.library.problem = "未能提取主体。请尝试轮廓更清楚的图片，或使用透明 PNG。\n" + error.localizedDescription }
        }
    }

    func loadTemplate() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension:"framenote") ?? .data]
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url { self?.useArtwork(url,as:.template) }
        }
    }

    func saveTemplate() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "我的相框.framenote"
        panel.allowedContentTypes = [UTType(filenameExtension:"framenote") ?? .data]
        panel.title = "保存模板（不含主照片及拼图照片）"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            busy = "保存模板…"
            let recipe = FrameTemplate(document)
            let protection = ImageExport(document)
            Task { [self] in
                defer { self.busy = nil }
                do {
                    let thumb = try await Task.detached {
                        try protection.checkDestination(url)
                        try recipe.validate()
                        try JSONEncoder().encode(recipe).write(to:url,options:.atomic)
                        return recipe.thumbnail()
                    }.value
                    self.showShelf = true
                    self.library.add([url],as:.template,preview:thumb)
                } catch { self.library.problem = error.localizedDescription }
            }
        }
    }

    func startBatch() {
        guard let doc = document, canRender else { return }
        cancelFramePreview()
        let settingsView = ExportSettings(exportOptions)
        let files = NSOpenPanel()
        files.accessoryView = NSHostingView(rootView:ExportAccessory(settings:settingsView,document:doc,batch:true))
        files.isAccessoryViewDisclosed = true
        files.allowedContentTypes = [.image]
        files.allowsMultipleSelection = true
        if let mark = doc.style.studio.watermark, mark.enabled {
            let lookup = automaticLookup && mark.needsPlaceName
            files.message = "水印逐张读取，优先使用原图地名，不沿用手填内容。"
                + (lookup ? "将使用每张照片的 GPS 坐标向 Apple 地图查询地名。" : "本次批量不联网查询地点。")
                + (mark.place == .gps ? "成品将显示照片中的精确坐标。" : "")
                + (lookup && mark.place == .photo ? "原图没有地名时，地图返回的名称和关联区域将原样显示，可能包含街道或门牌。" : "")
        }
        files.prompt = "选择批量照片"
        guard files.runModal() == .OK else { return }
        let dest = NSOpenPanel()
        dest.canChooseDirectories = true
        dest.canChooseFiles = false
        dest.canCreateDirectories = true
        dest.prompt = "选择输出目录"
        guard dest.runModal() == .OK, let folder = dest.url else { return }
        var template = FrameTemplate(doc)
        template.style.studio.others = doc.style.studio.others
        let inputs = files.urls, settings = settingsView.options
        let convert = convertToGCJ
        let lookup = automaticLookup && template.style.studio.watermark?.needsPlaceName == true ? placeLookup : nil
        busy = "准备批量导出…"
        batchTask = Task {
            defer { self.busy = nil; batchTask = nil }
            let mode = template.style.studio.mode
            if mode == .fixed || mode == .artwork {
                busy = "正在检查输出分辨率…"
                let size = doc.layout.size
                let studio = template.style.studio
                let check = Task.detached { Batch.reductionCount(inputs, output: size, studio: studio) }
                let count = await withTaskCancellationHandler(operation: { await check.value },
                                                              onCancel: { check.cancel() })
                guard !Task.isCancelled else { return }
                if count > 0 {
                    let warning = NSAlert()
                    warning.alertStyle = .warning
                    warning.messageText = "有 \(count) 张照片的像素数将减少超过 20%"
                    let modeName = studio.grid == .one ? "原图分辨率" : "原图拼接"
                    warning.informativeText = "当前统一输出 \(Int(size.width)) × \(Int(size.height)) px。若要按照片像素计算，请返回编辑器，在「画布」中选择「\(modeName)」。"
                    warning.addButton(withTitle: "返回编辑")
                    warning.addButton(withTitle: "按当前尺寸导出")
                    guard warning.runModal() == .alertSecondButtonReturn else { return }
                }
            }
            var failures: [String] = []
            var missed = 0
            for (i,url) in inputs.enumerated() {
                if Task.isCancelled { break }
                busy = "批量导出 \(i+1) / \(inputs.count) · \(settings.format.rawValue)"
                do {
                    let fallback = try await Batch.export(template,source:url,folder:folder,options:settings,lookup:lookup,convertToGCJ:convert) { querying in
                        self.busy = (querying ? "查询地点" : "批量导出") + " \(i+1) / \(inputs.count) · \(settings.format.rawValue)"
                    }
                    if fallback { missed += 1 }
                } catch is CancellationError { break }
                catch { failures.append(url.lastPathComponent + " · " + error.localizedDescription) }
            }
            if !failures.isEmpty { library.problem = "有 \(failures.count) 张未导出\n" + failures.prefix(5).joined(separator:"\n") }
            else if !Task.isCancelled {
                NSWorkspace.shared.open(folder)
                if missed > 0 {
                    let message = "已导出 \(inputs.count) 张，其中 \(missed) 张地点查询失败，已使用原图信息或留空。"
                    exportMessage = message
                    Task { [weak self = self] in
                        try? await Task.sleep(for:.seconds(6))
                        if self?.exportMessage == message { self?.exportMessage = nil }
                    }
                }
            }
        }
    }
}

enum Batch {
    /// 固定输出时仅读取文件头，整批最多提示一次。损坏文件交给逐张导出报告。
    static func reductionCount(_ urls: [URL], output: CGSize, studio: Studio = Studio()) -> Int {
        var count = 0
        for url in urls {
            if Task.isCancelled { break }
            let smaller = autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = props[kCGImagePropertyPixelWidth] as? Int,
                      let height = props[kCGImagePropertyPixelHeight] as? Int else { return false }
                let rotated = (5...8).contains(props[kCGImagePropertyOrientation] as? Int ?? 1)
                let pixels = rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
                let original = studio.grid == .one ? studio.placements[0].croppedSize(pixels) : studio.collageSize(for: pixels)
                return EditDocument.reducesResolution(source: original, output: output)
            }
            if smaller { count += 1 }
        }
        return count
    }

    /// Returns true if an attempted lookup failed. Each job retains its own
    /// source stamp from metadata read through final export.
    @MainActor static func export(_ template:FrameTemplate,source:URL,folder:URL,options:ExportOptions,
                                  lookup:PlaceLookup?, convertToGCJ:Bool = true, progress:(Bool)->Void = { _ in }) async throws -> Bool {
        try Task.checkCancellation()
        let photo = try await Task.detached { try Photo(.file(source),previewLimit:160) }.value
        try Task.checkCancellation()
        var place: PhotoPlace?
        var missed = false
        if let lookup, template.style.studio.watermark?.needsPlaceName == true,
           let coordinate = photo.capture.mapCoordinate(convertToGCJ:convertToGCJ) {
            progress(true)
            place = await lookup.place(for:coordinate)
            missed = place == nil
            try Task.checkCancellation()
            progress(false)
        }
        let resolved = place
        try await Task.detached {
            try write(template,source:source,folder:folder,options:options,prepared:photo,place:resolved)
        }.value
        return missed
    }

    static func write(_ template:FrameTemplate,source:URL,folder:URL,options:ExportOptions,
                      prepared:Photo? = nil,place:PhotoPlace? = nil) throws {
        try autoreleasepool {
            let photo = try prepared ?? Photo(.file(source),previewLimit:160)
            var doc = EditDocument(photo:photo,style:template.resolvedStyle(for: photo.pixels))
            doc.automaticPlace = place
            doc.layers = template.resolved(for:photo,size:doc.layout.size)
            let job = ImageExport(doc,options:options)
            let data = try job.data()
            let base = source.deletingPathExtension().lastPathComponent+"-FrameNote"
            let ext = options.format == .png ? "png" : "jpg"
            for i in 1...10000 {
                let url = folder.appendingPathComponent(base+(i == 1 ? "" : "-\(i)")+"."+ext)
                if FileManager.default.fileExists(atPath:url.path) { continue }
                try job.checkDestination(url)
                try data.write(to:url,options:.withoutOverwriting)
                return
            }
            throw CocoaError(.fileWriteFileExists)
        }
    }
}

extension FrameTemplate {
    func thumbnail() -> Data? {
        let ratio = 240 / max(size.width,size.height)
        let w = max(1,Int(size.width*ratio)), h = max(1,Int(size.height*ratio))
        func bitmap(_ w:Int,_ h:Int) -> CGContext? {
            CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let ctx = bitmap(w,h), let source = bitmap(2,2) else { return nil }
        source.setFillColor(CGColor(gray:0.7,alpha:1))
        source.fill(CGRect(x:0,y:0,width:2,height:2))
        guard let blank = source.makeImage() else { return nil }
        ctx.translateBy(x:0,y:CGFloat(h))
        ctx.scaleBy(x:ratio,y:-ratio)
        var preview = style
        if preview.studio.mode != .original { preview.studio.canvas = size }
        CanvasRenderer.draw(blank,pixels:size,style:preview,layers:layers,in:ctx)
        guard let result = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage:result).representation(using:.png,properties:[:])
    }
}
