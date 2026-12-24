import CoreGraphics
import Foundation
import ImageIO

// 素材只解码一次，历史记录共享图像。持久化时嵌入源数据，移动模板不依赖原路径。
public struct Artwork: Equatable, Codable, Sendable {
    public let data: Data
    public let image: CGImage
    public var name: String
    private(set) var sourceURL: URL?
    private(set) var sourceStamp: SourceStamp?
    private var sourceSize: CGSize?
    public var size: CGSize { sourceSize ?? CGSize(width: image.width, height: image.height) }

    // 编辑期间仅保留小预览。导出时逐格从已读取的源数据重解码，避免常驻多张大位图。
    public init(collageFile url: URL) throws {
        let stamp = try SourceStamp(url: url)
        guard stamp.length <= 64_000_000 else { throw ExportError.memory }
        let bytes = try Data(contentsOf: url)
        guard try SourceStamp(url: url) == stamp else { throw ExportError.changed }
        let photo = try Photo(.clipboard(bytes), previewLimit: 2048)
        sourceURL = url
        sourceStamp = stamp
        sourceSize = photo.pixels
        data = bytes
        image = photo.preview
        name = url.lastPathComponent
    }

    public init(data: Data, name: String) throws {
        guard data.count <= 64_000_000 else { throw ExportError.memory }
        self.image = try Photo(.clipboard(data)).preview
        self.data = data
        self.name = name
    }
    enum CodingKeys: CodingKey { case data, name }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(data: c.decode(Data.self, forKey: .data), name: c.decode(String.self, forKey: .name))
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sourceURL == rhs.sourceURL && lhs.sourceStamp == rhs.sourceStamp && lhs.name == rhs.name && (lhs.image === rhs.image || lhs.data == rhs.data)
    }

    /// 在低分辨率 alpha 通道上查找最大连通透明区，向外多留两个采样点防止白缝。
    public func opening() -> CGRect? {
        let w = 240, h = 240
        var rgba = [UInt8](repeating: 0, count: w*h*4)
        rgba.withUnsafeMutableBytes { bytes in
            let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w*4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var a = (0..<w*h).map { rgba[$0*4+3] }
        var best = w*h/50
        var result: CGRect?
        for start in 0..<a.count where a[start] < 128 {
            var q = [start], i = 0, l = w, r = 0, t = h, b = 0
            a[start] = 255
            while i < q.count {
                let n = q[i], x = n % w, y = n / w
                l = min(l,x); r = max(r,x); t = min(t,y); b = max(b,y)
                i += 1
                for k in [n-1, n+1, n-w, n+w] where k >= 0 && k < a.count && abs(k % w - x) <= 1 && a[k] < 128 {
                    a[k] = 255
                    q.append(k)
                }
            }
            if q.count > best {
                best = q.count
                result = CGRect(x: CGFloat(l)/CGFloat(w), y: CGFloat(t)/CGFloat(h),
                                width: CGFloat(r-l+1)/CGFloat(w), height: CGFloat(b-t+1)/CGFloat(h))
                    .insetBy(dx: -0.01, dy: -0.01).intersection(CGRect(x: 0,y: 0,width: 1,height: 1))
            }
        }
        return result
    }
}

public enum Fit: String, Codable, Sendable, CaseIterable { case cover = "填充", contain = "完整", free = "自由" }
public enum Shape: String, Codable, Sendable, CaseIterable {
    case rect = "矩形", oval = "椭圆", heart = "爱心", star = "星形", wave = "波浪", softWave = "柔波", stamp = "邮票", torn = "撕纸"
}
public enum Surface: String, Codable, Sendable, CaseIterable {
    case plain = "纯色 / 透明", gradient = "渐变", paper = "纸纹", grid = "方格", dots = "波点", blur = "模糊照片", picture = "图片", tile = "重复图案"
}
public enum Trim: String, Codable, Sendable, CaseIterable {
    case plain = "实线", double = "双线", dashed = "虚线", film = "胶片", tape = "纸胶带", doodle = "手绘", lace = "花边"
    case postage = "邮票齿边", filmEdge = "胶片齿孔", washi = "对角胶带"
}
public struct Placement: Equatable, Codable, Sendable {
    public var tone: PhotoTone?
    public var selection: PhotoCrop?
    // 局部笔迹和人物蒙版只对这张照片有效，不能随模板复制到其他照片。
    public var retouch: PhotoRetouch?
    private enum CodingKeys: String, CodingKey { case tone, selection, fit, zoom, angle, flipX, flipY, offset }
    public var fit = Fit.cover
    public var zoom: CGFloat = 1
    public var angle: CGFloat = 0
    public var flipX = false, flipY = false
    public var offset = CGPoint.zero
    public init() {}
    public func scale(source: CGSize, in box: CGRect) -> CGFloat {
        let c = abs(cos(angle * .pi / 180)), s = abs(sin(angle * .pi / 180))
        let w = source.width, h = source.height
        let fill = max((box.width*c + box.height*s)/w, (box.width*s + box.height*c)/h)
        let fitScale = min(box.width/(w*c+h*s), box.height/(w*s+h*c))
        return (fit == .contain ? fitScale : fill) * (fit == .cover ? max(zoom,1) : zoom)
    }
    public func displacement(source: CGSize, in box: CGRect) -> CGPoint {
        let x = offset.x * box.width, y = offset.y * box.height
        guard fit == .cover else { return CGPoint(x:x,y:y) }
        let angle = angle * .pi / 180, c = cos(angle), s = sin(angle)
        let ratio = scale(source: source, in: box)
        let dx = max(0,(source.width*ratio - abs(c)*box.width - abs(s)*box.height)/2)
        let dy = max(0,(source.height*ratio - abs(s)*box.width - abs(c)*box.height)/2)
        let u = min(dx,max(-dx,x*c + y*s)), v = min(dy,max(-dy,-x*s + y*c))
        return CGPoint(x:u*c-v*s, y:u*s+v*c)
    }
}

public struct Sticker: Identifiable, Equatable, Codable, Sendable {
    public var id = UUID()
    public var art: Artwork
    public var position = CGPoint(x:0.5,y:0.5)
    public var width: CGFloat = 0.25
    public var rotation: CGFloat = 0
    public var opacity: CGFloat = 1
    public var flipX = false, flipY = false, locked = false, shadow = false, outline = false
    public var aboveText = false
    public init(_ art: Artwork) { self.art = art }
    public func rect(_ size: CGSize) -> CGRect {
        let w = width * size.width, h = w * art.size.height / art.size.width
        return CGRect(x: position.x*size.width-w/2, y: position.y*size.height-h/2, width:w,height:h)
    }
    public func hit(_ p: CGPoint, size: CGSize) -> Bool {
        let r = rect(size)
        let q = CGPoint(x:p.x-r.midX,y:p.y-r.midY).applying(CGAffineTransform(rotationAngle: -rotation * .pi / 180))
        return !locked && abs(q.x) <= r.width/2 && abs(q.y) <= r.height/2
    }
}

public struct Studio: Equatable, Codable, Sendable {
    // 缺少此字段表示旧模板。仅手动固定尺寸时记录 canvas。
    public var sizing: CanvasMode? = .original
    public var canvas: CGSize?
    public var ppi = 300
    public var watermark: Watermark?
    public var overlay: Artwork?
    public var preset: FramePreset?
    public var alpha: CGFloat = 1
    public var nineSlice = false
    public var extendEdges: Bool?
    public var surface = Surface.plain
    public var background: Artwork?
    public var accent = RGBA(0.52,0.73,0.88)
    public var shape = Shape.rect
    public var trim = Trim.plain
    public var shadow = false
    public var grid = GridMode.one
    public var arrangement: CollageLayout?
    public var partition: CollagePlan?
    public internal(set) var primaryCell: Int?
    public var gap: CGFloat = 16
    public var placements = Array(repeating: Placement(), count: GridMode.limit)
    public var others = [Artwork?](repeating: nil, count: GridMode.limit - 1)
    public var stickers: [Sticker] = []
    public init() {}
}

public extension CanvasStyle {
    mutating func setFrame(_ art: Artwork, pixels: CGSize) {
        if studio.mode == .expanded { studio.sizing = .original }
        studio.preset = nil
        studio.overlay = art
        studio.alpha = 1
        studio.nineSlice = false
        studio.extendEdges = art.hasEdgeGuides ? true : nil
        studio.shape = .rect
        studio.trim = .plain
        if studio.grid == .one { studio.placements[0].resetCrop() }
        borderWidth = 0
        radius = 0
        if let hole = art.opening() {
            margins = openingMargins(hole, frame: art, canvas: studio.outputSize(for: pixels) ?? pixels)
        } else {
            // 无透明区域的素材放在照片背后，以留白确定开口。
            studio.background = art
            studio.surface = .picture
            studio.overlay = nil
            if studio.canvas == nil && studio.mode != .originalCollage { studio.sizing = .original }
            let target = studio.outputSize(for: pixels) ?? pixels
            margins = Margins(all: Int(min(target.width,target.height)*0.1))
        }
    }
}

public struct FrameTemplate: Codable, Sendable {
    public var version = 1
    public var style: CanvasStyle
    public var layers: [TextLayer]
    public var size: CGSize
    public init(_ doc: EditDocument) {
        style = doc.style
        // 换主图及批量任务仅沿用仍与附图绑定的笔迹。写入模板时 CodingKeys 排除所有局部数据。
        for i in style.studio.placements.indices where style.studio.extra(at: i) == nil {
            style.studio.placements[i].retouch = nil
        }
        layers = doc.layers
        size = doc.layout.size
        style.studio.others = Array(repeating: nil, count: GridMode.limit - 1)
    }
    public func validate() throws {
        let s = style.studio
        guard version == 1, s.watermark?.valid != false, [4, GridMode.limit].contains(s.placements.count),
              s.placements.count == s.others.count + 1, s.grid.count <= s.placements.count,
              s.partition?.valid(for: s.grid.count) != false,
              (0..<s.grid.count).contains(s.primaryIndex), s.others.allSatisfy({ $0 == nil }),
              size.width >= 1, size.height >= 1, size.width <= 65535, size.height <= 65535,
              s.stickers.count <= 500, Set(s.stickers.map(\.id)).count == s.stickers.count,
              layers.count <= 500, Set(layers.map(\.id)).count == layers.count,
              (1...2400).contains(s.ppi), (0...1).contains(s.alpha), (0...65535).contains(s.gap),
              [style.margins.top,style.margins.bottom,style.margins.left,style.margins.right,
               style.borderWidth,style.radius].allSatisfy({ (0...65535).contains($0) }),
              s.placements.allSatisfy({ $0.selection?.valid != false && $0.tone?.valid != false && abs($0.angle) <= 360 && abs($0.offset.x) <= 10000 && abs($0.offset.y) <= 10000 }),
              s.stickers.allSatisfy({ abs($0.rotation) <= 360 && (0...1).contains($0.opacity)
                  && abs($0.position.x) <= 2 && abs($0.position.y) <= 2 }),
              layers.allSatisfy({ abs($0.rotation) <= 360 && abs($0.position.x) <= 65535 && abs($0.position.y) <= 65535 }),
              s.placements.allSatisfy({ (0.01...100).contains($0.zoom) }),
              s.stickers.allSatisfy({ (0.001...10).contains($0.width) }),
              layers.allSatisfy({ (1...8192).contains($0.fontSize) })
        else { throw PhotoError.unreadable }
        if let c = s.canvas, !(1...65535).contains(c.width) || !(1...65535).contains(c.height) { throw ExportError.tooLarge }
    }
}

public extension FrameTemplate {
    func resolved(for photo:Photo,size newSize:CGSize) -> [TextLayer] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy.MM.dd"
        let date = photo.dateTaken ?? formatter.string(from:Date())
        return layers.map { layer in
            var copy = layer.resized(from:size, to:newSize)
            copy.content = layer.content.replacingOccurrences(of:"{日期}",with:date)
                .replacingOccurrences(of:"{文件名}",with:(photo.title as NSString).deletingPathExtension)
            return copy
        }
    }
}

public extension CanvasStyle {
    /// 等比居中与九宫格分别映射透明窗口边缘，避免改画布比例后露出空白条。
    mutating func fitOpening(_ frame:Artwork,canvas:CGSize) {
        guard let open = frame.opening() else { return }
        margins = openingMargins(open, frame:frame, canvas:canvas)
    }

    internal func openingMargins(_ open:CGRect, frame:Artwork, canvas:CGSize) -> Margins {
        let scale = min(canvas.width/frame.size.width,canvas.height/frame.size.height)
        let w = frame.size.width*scale, h = frame.size.height*scale
        func inset(_ ratio:CGFloat,_ span:CGFloat,_ target:CGFloat) -> Int {
            if !studio.fillsCanvas { return Int((target-span)/2 + ratio*span) }
            if ratio <= 0.25 { return Int(ratio*span) }
            if ratio >= 0.75 { return Int(target-(1-ratio)*span) }
            return Int(0.25*span+(ratio-0.25)*2*(target-0.5*span))
        }
        return Margins(top:inset(open.minY,h,canvas.height),bottom:inset(1-open.maxY,h,canvas.height),
                          left:inset(open.minX,w,canvas.width),right:inset(1-open.maxX,w,canvas.width))
    }
}
