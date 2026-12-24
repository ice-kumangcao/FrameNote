import CoreGraphics
import Foundation

/// Specific to one photograph. Intentionally excluded from Codable templates.
public struct CaptionEdits: Equatable, Sendable {
    public var time = ""
    public var place = ""
    public var site = ""
    public var lookupSite: String?
    public var lookupCity: String?
    public var lookupAddress: String?
    public var lookupDistrict: String?
    public var mapDetails: MapPlaceDetails?
    public private(set) var lookupCoordinate: PhotoCoordinates?
    public init() {}

    public mutating func useLookup(_ place: PhotoPlace?, at coordinate: PhotoCoordinates?) {
        lookupCoordinate = coordinate
        lookupCity = place?.city
        lookupAddress = place?.address
        lookupDistrict = place?.district
        lookupSite = place?.site
        mapDetails = place?.mapDetails
    }
}

private extension CaptureInfo {
    var originalPhotoLabel: String? {
        LandmarkName.photoLabel(city:LandmarkName.shortCity(city),detail:photoSite)
    }
}

public extension CaptionEdits {
    private var typedSite: String? {
        let typed = site.prefix(100).split(whereSeparator: \.isWhitespace).joined(separator:" ")
        return typed.isEmpty ? nil : typed
    }

    // 不把另一座城市的区县或场所拼到照片记录的城市后面。
    private func matchesCity(_ info: CaptureInfo) -> Bool {
        guard let original = LandmarkName.shortCity(info.town),
              let mapped = LandmarkName.shortCity(lookupCity) else { return true }
        return original == mapped
    }

    func selectedSite(for info: CaptureInfo, mode: Watermark.Place) -> String? {
        if let typedSite { return typedSite }
        if mode == .photo {
            return info.originalPhotoLabel == nil ? mapDetails?.label : info.photoSite
        }
        if let site = info.site { return site }
        guard matchesCity(info) else { return nil }
        return LandmarkName.preferred([lookupSite, LandmarkName.venue(in: lookupAddress)],
                                      city:lookupCity ?? info.city)
    }

    func location(for info: CaptureInfo, mode: Watermark.Place) -> String? {
        if mode == .photo {
            if let typedSite {
                let city = LandmarkName.shortCity(info.town) ?? LandmarkName.shortCity(lookupCity) ?? LandmarkName.shortCity(info.city)
                return LandmarkName.photoLabel(city:city,detail:typedSite)
            }
            return info.originalPhotoLabel ?? mapDetails?.label
        }
        let city = LandmarkName.areaName(info.town) ?? LandmarkName.areaName(lookupCity) ?? LandmarkName.areaName(info.city)
        if mode == .city { return city }
        var name = selectedSite(for:info,mode:mode)
        let district = (mode == .address || name == nil) && matchesCity(info) ? LandmarkName.areaName(lookupDistrict) : nil
        var parts: [String] = []
        for part in [city, district].compactMap({ $0 }) where !parts.contains(part) {
            if let current = name, current.hasPrefix(part) {
                if district == nil { return current }
                name = String(current.dropFirst(part.count)).trimmingCharacters(in:CharacterSet(charactersIn:" ·"))
            }
            parts.append(part)
        }
        if let name, !name.isEmpty { parts.append(name) }
        return parts.isEmpty ? nil : parts.joined(separator:" · ")
    }
}

/// 面板与照片风格共用首条地图结果，保留地名顺序和重复项。
public struct MapPlaceDetails: Equatable, Sendable {
    public let name: String?
    public let areas: [String]
    public init(name: String?, areas: [String]) {
        self.name = name
        self.areas = areas
    }
    public var label: String? {
        let fields = ([name].compactMap { $0 } + areas).filter { !$0.isEmpty }
        return fields.isEmpty ? nil : fields.joined(separator:" · ")
    }
}

/// A transient reverse-geocode result. It never enters a template or edit history.
public struct PhotoPlace: Equatable, Sendable {
    public let city, address, site, district: String?
    public let mapDetails: MapPlaceDetails?
    public init(city: String?, address: String?, site: String?, district: String? = nil,
                mapDetails: MapPlaceDetails? = nil) {
        self.city = city
        self.address = address
        self.district = district
        self.site = site
        self.mapDetails = mapDetails
    }
}

public struct Watermark: Codable, Equatable, Sendable {
    public enum Clock: String, CaseIterable, Codable, Sendable {
        case short = "日期和时间", full = "精确到秒", date = "仅日期", time = "仅时间", chinese = "中文日期", hidden = "不显示"
    }
    public enum Place: String, CaseIterable, Codable, Sendable {
        case photo = "照片风格", city = "城市", local = "城市＋具体地点", address = "详细地点", gps = "经纬度", hidden = "不显示"
        public var usesSite: Bool { self == .photo || self == .local || self == .address }
    }
    public enum Theme: String, CaseIterable, Codable, Sendable {
        case travel = "旅行卡片", simple = "简约白字", film = "胶片印记"
    }
    public enum Anchor: String, CaseIterable, Codable, Sendable {
        case tl = "左上", tc = "上中", tr = "右上", bl = "左下", bc = "下中", br = "右下"
        var point: CGPoint {
            let x: CGFloat = self == .tl || self == .bl ? 0 : self == .tc || self == .bc ? 0.5 : 1
            return CGPoint(x:x,y:self == .tl || self == .tc || self == .tr ? 0 : 1)
        }
    }

    public var enabled = true
    public var clock = Clock.short
    public var place = Place.photo
    public var theme = Theme.travel
    public var showDivider: Bool?
    public var drawsDivider: Bool { theme == .travel && showDivider != false }
    public var needsPlaceName: Bool { enabled && place != .hidden && place != .gps }
    public var anchor = Anchor.br
    public var onCanvas = false
    public var scale: CGFloat = 1
    public var opacity: CGFloat = 1
    // nil preserves each theme's original background in older templates.
    public var backgroundOpacity: CGFloat?
    public var fillOpacity: CGFloat { backgroundOpacity ?? (theme == .travel ? 0.68 : 0) }
    public var inset: CGFloat = 0.07
    public var custom: CGPoint?
    public init() {}

    var valid: Bool {
        (0.5...2).contains(scale) && (0...1).contains(opacity) && (0...1).contains(fillOpacity) && (0...0.2).contains(inset)
            && (custom.map { (0...1).contains($0.x) && (0...1).contains($0.y) } ?? true)
    }

    public func lines(for info: CaptureInfo, edits: CaptionEdits) -> [String] {
        func trimmed(_ text: String) -> String? {
            let result = text.prefix(100).split(whereSeparator:\.isWhitespace).joined(separator:" ")
            return result.isEmpty ? nil : result
        }
        var stamp: String?
        switch clock {
        case .hidden: break
        case .date: stamp = info.date
        case .time: stamp = info.time.map { String($0.prefix(5)) }
        case .chinese:
            if let fields = info.date?.split(separator:"."), fields.count == 3 {
                stamp = "\(fields[0])年\(fields[1])月\(fields[2])日"
            }
        case .short, .full:
            let time = clock == .full ? info.time : info.time.map { String($0.prefix(5)) }
            stamp = [info.date,time].compactMap { $0 }.joined(separator:"  ")
        }
        var location: String?
        switch place {
        case .hidden: break
        case .gps: location = info.coordinates?.label
        case .city, .photo, .local, .address:
            location = edits.location(for:info,mode:place)
        }
        if clock != .hidden, let text = trimmed(edits.time) { stamp = text }
        if place == .city, let text = trimmed(edits.place) { location = text }
        return [stamp,location].compactMap { $0 }.filter { !$0.isEmpty }
    }

    public func area(_ layout: CanvasLayout) -> CGRect {
        onCanvas ? CGRect(origin:.zero,size:layout.size) : layout.image
    }
}

public extension EditDocument {
    var resolvedCaption: CaptionEdits {
        var edits = captionEdits
        edits.lookupCity = edits.lookupCity ?? automaticPlace?.city
        edits.lookupAddress = edits.lookupAddress ?? automaticPlace?.address
        edits.lookupDistrict = edits.lookupDistrict ?? automaticPlace?.district
        edits.mapDetails = edits.mapDetails ?? automaticPlace?.mapDetails
        edits.lookupSite = edits.lookupSite ?? automaticPlace?.site
        return edits
    }

    var watermarkLines: [String] {
        guard let mark = style.studio.watermark, mark.enabled else { return [] }
        return mark.lines(for:photo.capture,edits:resolvedCaption)
    }
    var watermarkLayout: WatermarkLayout? {
        guard let mark = style.studio.watermark else { return nil }
        return WatermarkLayout(mark,lines:watermarkLines,layout:layout)
    }
}

/// Measure and draw in document coordinates so the preview, drag target and export agree.
public struct WatermarkLayout {
    public let frame: CGRect
    private let mark: Watermark
    private let rows: [TextLayout]
    private let unit: CGFloat
    private let factor: CGFloat

    init?(_ mark: Watermark, lines: [String], layout: CanvasLayout) {
        guard mark.enabled, !lines.isEmpty else { return nil }
        self.mark = mark
        let area = mark.area(layout)
        let side = min(area.width,area.height)
        let edge = side * mark.inset
        let box = area.insetBy(dx:edge,dy:edge)
        let u = max(1,side * 0.037 * mark.scale)
        unit = u
        let card = mark.theme == .travel || mark.fillOpacity > 0
        let padX = card ? u * 0.6 : 0
        let padY = card ? u * 0.38 : 0
        let gap = u * 0.14
        var parts: [TextLayout] = []
        var height = padY
        var width: CGFloat = 0
        for (index,text) in lines.enumerated() {
            var row = TextLayer(content:text,position:.zero)
            row.fontSize = index == 0 ? u : u * 0.78
            row.bold = index == 0
            row.color = mark.theme == .film ? RGBA(1,0.70,0.32) : .white
            if mark.theme == .film { row.family = "Menlo" }
            let size = TextLayout(row).size
            row.position = CGPoint(x:padX + size.width/2, y:height + size.height/2)
            width = max(width,size.width)
            height += size.height + gap
            parts.append(TextLayout(row))
        }
        width += 2 * padX
        height += padY - gap
        rows = parts
        let k = min(1,box.width/width,box.height/height)
        factor = k
        let p = mark.custom ?? mark.anchor.point
        frame = CGRect(x:box.minX+(box.width-width*k)*p.x,y:box.minY+(box.height-height*k)*p.y,
                       width:width*k,height:height*k)
    }

    public func position(origin: CGPoint, layout: CanvasLayout) -> CGPoint {
        let area = mark.area(layout)
        let edge = min(area.width,area.height)*mark.inset
        let box = area.insetBy(dx:edge,dy:edge)
        return CGPoint(x:min(1,max(0,(origin.x-box.minX)/max(1,box.width-frame.width))),
                       y:min(1,max(0,(origin.y-box.minY)/max(1,box.height-frame.height))))
    }

    func draw(in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x:frame.minX,y:frame.minY)
        ctx.scaleBy(x:factor,y:factor)
        ctx.setAlpha(mark.opacity)
        ctx.beginTransparencyLayer(auxiliaryInfo:nil)
        let bounds = CGRect(x:0,y:0,width:frame.width/factor,height:frame.height/factor)
        if mark.fillOpacity > 0 {
            ctx.setFillColor(CGColor(red:0.04,green:0.07,blue:0.13,alpha:mark.fillOpacity))
            ctx.addPath(CGPath(roundedRect:bounds,cornerWidth:unit*0.35,cornerHeight:unit*0.35,transform:nil))
            ctx.fillPath()
        }
        if mark.drawsDivider {
            ctx.setFillColor(CGColor(red:1,green:0.74,blue:0.37,alpha:1))
            ctx.fill(CGRect(x:unit*0.28,y:unit*0.48,width:unit*0.08,height:bounds.height-unit*0.96))
        }
        if mark.theme != .travel || mark.fillOpacity < 0.45 {
            let screenUnit = unit * hypot(ctx.ctm.a,ctx.ctm.b)
            ctx.setShadow(offset:CGSize(width:0,height:screenUnit*0.04),blur:screenUnit*0.12,color:CGColor(gray:0,alpha:0.85))
        }
        for row in rows { row.draw(in:ctx) }
        ctx.endTransparencyLayer()
    }
}
