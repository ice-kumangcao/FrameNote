import Foundation

/// Only names associated with the photograph or its coordinate are ranked here.
/// Nearby businesses are separate suggestions, never inferred visits.
public enum LandmarkName {
    private static let lodging = [
        "酒店","宾馆","賓館","饭店","飯店","旅馆","旅館","旅舍","旅社","旅店","青旅",
        "民宿","客栈","客棧","度假村","山庄","山莊","公寓","度假屋","招待所","旅宿"
    ]
    private static let venues = [
        "餐厅","餐廳","餐馆","酒楼","茶馆","咖啡馆","咖啡店","咖啡厅","酒吧","书店",
        "商场","购物中心","百货","剧院","影城","电影院","会展中心","展览馆","大厦","机场","车站","码头"
    ]
    private static let places = [
        "公园","公園","植物园","动物园","森林公园","湿地公园","花园","风景名胜区","风景区",
        "景区","旅游区","度假区","自然保护区","游乐园","乐园","园林","滨江绿地","国家森林公园",
        "校区","馆区","园区","街区","历史文化街区","步行街","巷子","老街","古镇","博物馆","美术馆",
        "纪念馆","海洋馆","广场","古迹","寺","故宫","大学","体育场","体育馆","观景台"
    ]
    private static let addresses = [
        "街道","社区","行政区","开发区","省","市","区","县","镇","乡","路","街","道","弄",
        "巷","胡同","大街","公路","路口","交叉口","交叉路口","号","號","幢","栋","单元","室","楼","层","附近","路段"
    ]

    public static func isLodging(_ name: String) -> Bool {
        let base = name.prefix { $0 != "(" && $0 != "（" }.trimmingCharacters(in:.whitespaces)
        return lodging.contains(where:base.hasSuffix) ||
            name.range(of:#"(?i)\b(hotels?|resorts?|inn|suites|hostel|motel|lodge|guest\s*house|ryokan|homestay)\b"#,
                       options:.regularExpression) != nil
    }

    private static func isLandmark(_ name: String) -> Bool {
        places.contains(where:name.hasSuffix)
            || name.range(of:#"(?i)\b(park|gardens?|museum|zoo|aquarium|palace|castle|beach)$"#,
                          options:.regularExpression) != nil
    }

    private static func isBusiness(_ name: String) -> Bool {
        isLodging(name) || venues.contains(where:name.hasSuffix)
            || name.range(of:#"(?i)\b(restaurant|cafe|mall|airport)$"#,
                          options:.regularExpression) != nil
    }

    private static func isVenue(_ name: String) -> Bool {
        isLandmark(name) || isBusiness(name)
    }

    private static func hasStreet(_ text: String) -> Bool {
        text.range(of:#"[路街巷弄號号]|大道|胡同|交叉口|[0-9０-９]+[栋幢室层楼]|(?i:\b(street|road|avenue|boulevard|lane|drive|highway|rd|ave|blvd)\b|\bst\.?$)"#,
                   options:.regularExpression) != nil
    }

    /// Only a named venue may be recovered from a postal address, never arbitrary residual text.
    public static func venue(in address: String?) -> String? {
        guard let address else { return nil }
        let parts = address.components(separatedBy:CharacterSet(charactersIn:"·,，;；\n"))
        for part in parts.reversed() {
            let text = part.replacingOccurrences(of:#"^.*[0-9０-９]+(?:之[0-9０-９]+)?[号號]\s*"#,
                                                  with:"",options:.regularExpression)
            if let name = clean(text), isVenue(name) { return name }
        }
        return nil
    }

    private static func clean(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        // 拼接的邮寄地址也可能以“旅游区”结尾。
        if name.hasSuffix("旅游区"),
           name.range(of:#"[省市].+[市区县].+旅游区|[区县].+街道|[路街巷弄].+旅游区"#,options:.regularExpression) != nil { return nil }
        // Remove branch/address qualifiers without discarding the hotel itself.
        let base = name.replacingOccurrences(of:#"\s*[（(][^()（）]*[）)]\s*$"#,with:"",options:.regularExpression)
        if base != name, hasStreet(name) { name = base }
        if hasStreet(name), let separator = name.range(of:#"[,，·;；\n]|\s*[-–—]\s*"#,options:.regularExpression) {
            let first = String(name[..<separator.lowerBound]).trimmingCharacters(in:.whitespaces)
            if isVenue(first) { name = first }
        }
        guard !name.isEmpty,
              name.range(of:#"^\d+\s+|^[0-9０-９\-]+$"#,options:.regularExpression) == nil else { return nil }
        // 地名也可能含“路、街、巷”等字。优先排除门牌和交叉口，再判断场所全名。
        if name.range(of:#"[0-9０-９]+(?:之[0-9０-９]+)?[号號栋幢室层楼]|交叉路?口|街道办事处"#,
                      options:.regularExpression) != nil { return nil }
        if isVenue(name) {
            // 地址与地名拼在一起时只取地名，不能整段放行。
            if hasStreet(name) && name.range(of:#"[,，;；\n]|[路街巷弄道]\s+"#,options:.regularExpression) != nil { return nil }
            return name
        }
        guard !hasStreet(name), !addresses.contains(where:name.hasSuffix) else { return nil }
        return name
    }

    public static func preferred(_ candidates: [String?], city: String?) -> String? {
        var best: String?
        var rank = -1
        for case let raw? in candidates {
            guard let name = clean(raw) ?? venue(in:raw), name != city else { continue }
            let score = isLodging(name) ? 3 : (venues.contains(where:name.hasSuffix) ? 2 : (isVenue(name) ? 1 : 0))
            if score > rank { best = name; rank = score }
        }
        return best
    }

    static func shortCity(_ value: String?) -> String? {
        guard let city = photoArea(value) else { return nil }
        return city.count > 2 && city.hasSuffix("市") ? String(city.dropLast()) : city
    }

    static func photoArea(_ value: String?) -> String? {
        guard let area = areaName(value),
              area.range(of:#"[,，;；\n]|^\d+\s|[0-9０-９]+\s*[号號栋幢室层楼]"#,options:.regularExpression) == nil else { return nil }
        return area
    }

    static func photoLabel(city: String?, detail: String?) -> String? {
        // “照片”拷贝的各段可能带有不可见的双向文字控制符。
        if let detail, detail.contains("中国"), let pasted = pastedPhotoLabel(detail) { return pasted }
        guard let city else { return detail }
        guard let detail, detail != city, detail != city + "市" else { return city }
        guard detail.hasPrefix(city) else { return city + " · " + detail }
        // 分开“杭州西湖风景名胜区”，保留“北京大学”“上海博物馆”等完整专名。
        var tail = detail.dropFirst(city.count)
        if tail.first == "市" { tail = tail.dropFirst() }
        let text = tail.trimmingCharacters(in:CharacterSet(charactersIn:" ·"))
        guard !text.isEmpty else { return city }
        if text != tail || (isLandmark(text) && !places.contains(text)) {
            return city + " · " + text
        }
        return detail
    }

    private static func pastedPhotoLabel(_ text: String) -> String? {
        let plain = text.replacingOccurrences(of:#"[\x{200E}\x{200F}\x{2066}-\x{2069}]"#,with:"",options:.regularExpression)
        let parts = plain.split(whereSeparator:\.isWhitespace).map(String.init)
        guard parts.first == "中国", let index = parts.firstIndex(where:{ $0.hasSuffix("市") }),
              let city = shortCity(parts[index]), index + 1 < parts.count else { return nil }
        let sites = parts.dropFirst(index + 1).compactMap { photoSite([$0],city:city) }
        guard !sites.isEmpty else { return nil }
        return ([city] + sites).joined(separator:" · ")
    }

    /// 仅合并同一条地点记录里的岛名和所属景区，不能从附近搜索推断。
    public static func photoDetail(point: String?, areas: [String], city: String?) -> String? {
        let area = photoSite(areas.map(Optional.some),city:city)
        let point = photoSite([point],city:city)
        guard let area else { return point }
        guard let point else { return area }
        if point.hasSuffix("岛"), !area.contains(point),
           ["旅游区","景区","风景区","风景名胜区","度假区"].contains(where:area.hasSuffix) {
            return point + " · " + area
        }
        return photoSite([area,point],city:city)
    }

    /// 地图可能同时给出景区、区内商户和地址。保留地标，同级沿用来源顺序。
    public static func photoSite(_ candidates: [String?], city: String?) -> String? {
        let short = shortCity(city)
        var other: String?
        var business: String?
        for case let raw? in candidates {
            guard let name = clean(raw) ?? venue(in:raw), name != city, name != short,
                  name.range(of:#"[,，;；\n]|[0-9０-９]+\s*[号號栋幢室层楼]"#,options:.regularExpression) == nil else { continue }
            if isLandmark(name) { return name }
            if isBusiness(name) { business = business ?? name }
            else { other = other ?? name }
        }
        return other ?? business
    }

    public static func areaName(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in:.whitespacesAndNewlines), !text.isEmpty,
              !text.hasSuffix("街道"), !text.hasSuffix("社区") else { return nil }
        if hasStreet(text) {
            guard ["市","县","区","镇","乡"].contains(where:text.hasSuffix),
                  text.range(of:#"[0-9０-９号號]|街道|交叉口"#,options:.regularExpression) == nil else { return nil }
        }
        return text
    }
}
