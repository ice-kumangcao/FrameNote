import Foundation
import ImageIO
import Testing
@testable import FrameCore

struct WatermarkTests {
    @Test func forwardCoordinateConversion() throws {
        func sample(_ lat: Double, _ lon: Double, datum: String? = nil) -> CaptureInfo {
            var gps: [CFString:Any] = [kCGImagePropertyGPSLatitude:lat,kCGImagePropertyGPSLatitudeRef:"N",
                                       kCGImagePropertyGPSLongitude:lon,kCGImagePropertyGPSLongitudeRef:"E"]
            gps[kCGImagePropertyGPSMapDatum] = datum
            return CaptureInfo(properties:[kCGImagePropertyGPSDictionary:gps])
        }
        let beijing = sample(39.915,116.404,datum:"WGS-84")
        let gcj = try #require(beijing.mapCoordinate(convertToGCJ:true))
        #expect(abs(gcj.latitude - 39.91640428) < 0.000001)
        #expect(abs(gcj.longitude - 116.4102445) < 0.000001)
        #expect(beijing.mapCoordinate(convertToGCJ:false) == beijing.coordinates)
        let island = sample(18.2268,109.3669)
        #expect(island.mapCoordinate(convertToGCJ:true) != island.coordinates)
        for other in [sample(39.915,116.404,datum:"gcj-02"),sample(30.25,120.15,datum:"BD-09"),
                      sample(35.68,139.76),sample(37.57,126.98),sample(13.76,100.5),sample(22.3,114.17),
                      sample(25.03,121.56),sample(22.19,113.55)] {
            #expect(other.mapCoordinate(convertToGCJ:true) == other.coordinates)
        }
    }

    @Test func islandAndTourismArea() {
        let area = "三亚西岛海洋文化旅游区"
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:[
            kCGImagePropertyIPTCCity:"三亚市",kCGImagePropertyIPTCSubLocation:"牛王岛",
            kCGImagePropertyIPTCExtLocationCreated:[[kCGImagePropertyIPTCExtLocationLocationName:area]]
        ] as [CFString:Any]])
        let mark = Watermark()
        let blank = CaptureInfo(properties:[:])
        var edits = CaptionEdits()
        edits.lookupCity = "三亚市"
        edits.lookupDistrict = "天涯区"
        let expected = ["三亚 · 牛王岛 · 三亚西岛海洋文化旅游区"]
        #expect(mark.lines(for:info,edits:edits) == expected)
        edits.mapDetails = MapPlaceDetails(name:"牛王岛",areas:[area])
        #expect(mark.lines(for:info,edits:edits) == expected)
        #expect(mark.lines(for:blank,edits:edits) == ["牛王岛 · 三亚西岛海洋文化旅游区"])
        edits.site = "\u{200e}\u{2068}中国\u{2069} \u{2068}海南省\u{2069} \u{2068}三亚市\u{2069} \u{2068}牛王岛\u{2069} \u{2068}三亚西岛海洋文化旅游区\u{2069}"
        #expect(mark.lines(for:blank,edits:edits) == expected)
        edits.site = "中国 海南省 三亚市 天涯区 牛王岛 三亚西岛海洋文化旅游区"
        #expect(mark.lines(for:blank,edits:edits) == expected)
        #expect(LandmarkName.photoDetail(point:"红塘湾街道",areas:[area],city:"三亚市") == area)
        #expect(LandmarkName.photoDetail(point:"牛王岛",areas:["牛王岛旅游区"],city:"三亚市") == "牛王岛旅游区")
        for raw in ["红塘湾街道","天涯区","中国海南省三亚市天涯区西岛海洋文化旅游区","三亚湾路88号西岛旅游区"] {
            #expect(LandmarkName.photoSite([raw],city:"三亚市") != raw)
        }
    }

    @Test func photoStylePrefersOriginalBeforeMap() throws {
        let iptc: [CFString:Any] = [
            kCGImagePropertyIPTCCity:"杭州市",kCGImagePropertyIPTCSubLocation:"湖畔酒店",
            kCGImagePropertyIPTCExtLocationCreated:[[kCGImagePropertyIPTCExtLocationLocationName:"杭州西湖风景名胜区"]]
        ]
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:iptc])
        let blank = CaptureInfo(properties:[:])
        var mark = Watermark()
        #expect(mark.place == .photo && mark.needsPlaceName && mark.place.usesSite)
        #expect(info.site == "湖畔酒店" && info.photoSite == "杭州西湖风景名胜区")
        var edits = CaptionEdits()
        edits.lookupCity = "杭州市"
        edits.lookupSite = "湖边饭店"
        #expect(mark.lines(for:info,edits:edits) == ["杭州 · 西湖风景名胜区"])
        edits.mapDetails = MapPlaceDetails(name:"湖滨路8号",areas:["青山公园","湖边饭店"])
        #expect(mark.lines(for:info,edits:edits) == ["杭州 · 西湖风景名胜区"])
        #expect(edits.selectedSite(for:info,mode:.photo) == info.photoSite)
        #expect(mark.lines(for:blank,edits:edits) == ["湖滨路8号 · 青山公园 · 湖边饭店"])
        edits.site = "白堤"
        #expect(mark.lines(for:info,edits:edits) == ["杭州 · 白堤"])
        edits.site = ""
        mark.place = .local
        let old = try JSONDecoder().decode(Watermark.self,from:JSONEncoder().encode(mark))
        #expect(old.lines(for:info,edits:edits) == ["杭州市 · 湖畔酒店"])
        #expect(old.lines(for:blank,edits:edits) == ["杭州市 · 湖边饭店"])
    }

    @Test func photoStyleFallbacks() {
        let mark = Watermark()
        let blank = CaptureInfo(properties:[:])
        let city = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:[kCGImagePropertyIPTCCity:"南京市"]])
        var edits = CaptionEdits()
        edits.lookupCity = "上海市"
        edits.lookupDistrict = "黄浦区"
        edits.lookupAddress = "上海市黄浦区南京东路20号"
        #expect(mark.lines(for:city,edits:edits) == ["南京"])
        for raw in ["南京东路","南京东路20号","中山东一路街道","123 Main Street","中山路与解放路交叉口"] {
            edits.mapDetails = MapPlaceDetails(name:raw,areas:[])
            #expect(mark.lines(for:blank,edits:edits) == [raw])
        }
        edits.mapDetails = MapPlaceDetails(name:nil,areas:["天涯区","牛王岛","牛王岛"])
        #expect(mark.lines(for:city,edits:edits) == ["南京"])
        #expect(edits.selectedSite(for:city,mode:.photo) == nil)
        #expect(mark.lines(for:blank,edits:edits) == ["天涯区 · 牛王岛 · 牛王岛"])
        edits.mapDetails = MapPlaceDetails(name:"",areas:[""])
        #expect(mark.lines(for:city,edits:edits) == ["南京"])
        #expect(mark.lines(for:blank,edits:edits).isEmpty)
        edits.mapDetails = MapPlaceDetails(name:nil,areas:[])
        #expect(mark.lines(for:blank,edits:edits).isEmpty)
        #expect(LandmarkName.photoSite(["湖畔酒店","白堤"],city:nil) == "白堤")
        #expect(LandmarkName.photoSite(["湖畔酒店"],city:nil) == "湖畔酒店")
    }

    @Test func embeddedLocationWinsAcrossModes() {
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:[
            kCGImagePropertyIPTCCity:"三亚市", kCGImagePropertyIPTCSubLocation:"牛王岛"]])
        var edits = CaptionEdits()
        edits.lookupCity = "三亚"
        edits.lookupDistrict = "天涯区"
        edits.lookupSite = "海滨酒店"
        edits.mapDetails = MapPlaceDetails(name:"海滨酒店",areas:[])
        var mark = Watermark()
        #expect(mark.lines(for:info,edits:edits) == ["三亚 · 牛王岛"])
        mark.place = .address
        #expect(mark.lines(for:info,edits:edits) == ["三亚市 · 天涯区 · 牛王岛"])
        edits.lookupCity = "上海市"
        edits.lookupDistrict = "黄浦区"
        #expect(mark.lines(for:info,edits:edits) == ["三亚市 · 牛王岛"])
        mark.place = .local
        #expect(mark.lines(for:info,edits:edits) == ["三亚市 · 牛王岛"])
        mark.place = .city
        #expect(mark.lines(for:info,edits:edits) == ["三亚市"])
        edits.place = "手填地点"
        #expect(mark.lines(for:info,edits:edits) == ["手填地点"])
    }

    @Test func cameraClock() {
        let exif: [CFString:Any] = [kCGImagePropertyExifDateTimeOriginal:"2024:02:29 00:05:09",
                                   kCGImagePropertyExifOffsetTimeOriginal:"+09:00",
                                   kCGImagePropertyExifDateTimeDigitized:"2025:02:28 13:00:00"]
        let record = CaptureInfo(properties:[kCGImagePropertyExifDictionary:exif])
        #expect(record.offset == "+09:00" && !record.digitized)
        var mark = Watermark()
        #expect(mark.lines(for:record,edits:CaptionEdits()) == ["2024.02.29  00:05"])
        mark.clock = .chinese
        #expect(mark.lines(for:record,edits:CaptionEdits()) == ["2024年02月29日"])
        mark.clock = .full
        #expect(mark.lines(for:record,edits:CaptionEdits()) == ["2024.02.29  00:05:09"])
        let bad = CaptureInfo(properties:[kCGImagePropertyExifDictionary:[kCGImagePropertyExifDateTimeOriginal:"2025:02:29 08:00:00"]])
        #expect(mark.lines(for:bad,edits:CaptionEdits()).isEmpty)
        let fallback = CaptureInfo(properties:[kCGImagePropertyExifDictionary:[kCGImagePropertyExifDateTimeDigitized:"2024:05:01 99:00:00"]])
        #expect(fallback.date == "2024.05.01" && fallback.digitized && fallback.time == nil)
    }

    @Test func gpsAndIPTC() throws {
        var gps: [CFString:Any] = [kCGImagePropertyGPSLatitude:33.5,kCGImagePropertyGPSLatitudeRef:"S",
                                  kCGImagePropertyGPSLongitude:70.5,kCGImagePropertyGPSLongitudeRef:"W"]
        let record = CaptureInfo(properties:[kCGImagePropertyGPSDictionary:gps])
        let pair = try #require(record.coordinates)
        #expect(pair.latitude == -33.5 && pair.longitude == -70.5)
        var mark = Watermark()
        #expect(mark.lines(for:record,edits:CaptionEdits()).isEmpty)
        mark.place = .gps
        #expect(mark.lines(for:record,edits:CaptionEdits()) == ["33.50000°S  70.50000°W"])
        gps[kCGImagePropertyGPSLatitude] = 190
        #expect(PhotoCoordinates(gps) == nil)
        gps[kCGImagePropertyGPSLatitude] = 0
        gps[kCGImagePropertyGPSLongitudeRef] = nil
        #expect(PhotoCoordinates(gps) == nil)
        let iptc = [kCGImagePropertyIPTCProvinceState:"上海市",kCGImagePropertyIPTCCity:"上海市",kCGImagePropertyIPTCSubLocation:" 外滩 "]
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:iptc])
        #expect(info.address == "上海市 · 外滩")
        #expect(info.city == "上海市")
    }

    @Test func boundedAndPortable() throws {
        let photo = try Photo(.clipboard(PhotoTests().fixture(.png)))
        var doc = EditDocument(photo:photo)
        doc.captionEdits.site = "示例地点"
        doc.captionEdits.time = "自填内容"
        doc.style.studio.watermark = Watermark()
        #expect(doc.watermarkLines == ["自填内容","示例地点"])
        for theme in Watermark.Theme.allCases {
            doc.style.studio.watermark?.theme = theme
            for anchor in Watermark.Anchor.allCases {
                doc.style.studio.watermark?.anchor = anchor
                let mark = try #require(doc.watermarkLayout)
                #expect(doc.layout.image.contains(mark.frame))
                #expect(mark.position(origin:CGPoint(x:-100,y:-100),layout:doc.layout) == .zero)
            }
        }
        let payload = try JSONEncoder().encode(FrameTemplate(doc))
        #expect(!String(decoding:payload,as:UTF8.self).contains("示例地点"))
        let restored = try JSONDecoder().decode(FrameTemplate.self,from:payload)
        try restored.validate()
        #expect(EditDocument(photo:photo,style:restored.style).watermarkLines.isEmpty)
        doc.style.studio.watermark?.scale = 500
        #expect(throws:PhotoError.self) { try FrameTemplate(doc).validate() }
        doc.style.studio.watermark = nil
        let old = try JSONEncoder().encode(FrameTemplate(doc))
        #expect(!String(decoding:old,as:UTF8.self).contains("watermark"))
        try JSONDecoder().decode(FrameTemplate.self,from:old).validate()
    }
}

extension WatermarkTests {
    @Test func cityAndSite() {
        let metadata: [CFString:Any] = [kCGImagePropertyIPTCCountryPrimaryLocationName:"中国",
            kCGImagePropertyIPTCProvinceState:"浙江省",kCGImagePropertyIPTCCity:"杭州市",kCGImagePropertyIPTCSubLocation:"西湖"]
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:metadata])
        var mark = Watermark()
        mark.place = .local
        var edits = CaptionEdits()
        #expect(mark.lines(for:info,edits:edits) == ["杭州市 · 西湖"])
        edits.lookupCity = "杭州市"
        edits.lookupSite = "西湖区"
        #expect(mark.lines(for:info,edits:edits) == ["杭州市 · 西湖"])
        let blank = CaptureInfo(properties:[:])
        #expect(mark.lines(for:blank,edits:edits) == ["杭州市"])
        edits.site = "断桥残雪"
        #expect(mark.lines(for:info,edits:edits) == ["杭州市 · 断桥残雪"])
        edits.site = "杭州市 · 白堤"
        #expect(mark.lines(for:info,edits:edits) == ["杭州市 · 白堤"])
        mark.place = .city
        #expect(mark.lines(for:info,edits:edits) == ["杭州市"])
        mark.place = .address
        #expect(mark.lines(for:info,edits:edits) == ["杭州市 · 白堤"])
    }

    @Test func backgroundDefaultsAndValidation() throws {
        let encoded = try JSONEncoder().encode(Watermark())
        #expect(!String(decoding:encoded,as:UTF8.self).contains("backgroundOpacity"))
        var mark = try JSONDecoder().decode(Watermark.self,from:encoded)
        #expect(mark.fillOpacity == 0.68)
        mark.theme = .simple
        #expect(mark.fillOpacity == 0)
        mark.backgroundOpacity = 1.5
        #expect(!mark.valid)
        mark.backgroundOpacity = 0
        mark.theme = .travel
        #expect(mark.valid && mark.fillOpacity == 0 && mark.opacity == 1)
    }
}

extension WatermarkTests {
    @Test func landmarkInsteadOfRoad() {
        let metadata = [kCGImagePropertyIPTCCity:"上海市",kCGImagePropertyIPTCSubLocation:"南京西路75号"]
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:metadata])
        var mark = Watermark()
        mark.place = .local
        var edits = CaptionEdits()
        #expect(mark.lines(for:info,edits:edits) == ["上海市"])
        edits.lookupSite = "人民公园"
        #expect(mark.lines(for:info,edits:edits) == ["上海市 · 人民公园"])
        edits.site = "南京西路"
        #expect(mark.lines(for:info,edits:edits) == ["上海市 · 南京西路"])
        mark.place = .address
        edits.site = ""
        #expect(mark.lines(for:info,edits:edits) == ["上海市 · 人民公园"])
        #expect(LandmarkName.preferred(["浦东新区","人民路","123 Main Street","Central Park"],city:nil) == "Central Park")
        #expect(LandmarkName.preferred(["东城区","西湖街道","上海市","中山东一路"],city:"上海市") == nil)
        #expect(LandmarkName.preferred(["杭州西湖风景名胜区","白堤"],city:"杭州市") == "杭州西湖风景名胜区")
    }
}

extension WatermarkTests {
    @Test func hotelAndDistrictWithoutStreet() {
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:[
            kCGImagePropertyIPTCCity:"上海市", kCGImagePropertyIPTCSubLocation:"中山东一路20号"]])
        var edits = CaptionEdits()
        edits.lookupCity = "上海市"
        edits.lookupDistrict = "黄浦区"
        edits.lookupAddress = "上海市黄浦区南京东路20号"
        edits.lookupSite = "和平饭店（南京东路店）"
        var mark = Watermark()
        mark.place = .address
        #expect(mark.lines(for:info,edits:edits) == ["上海市 · 黄浦区 · 和平饭店"])
        mark.place = .local
        #expect(mark.lines(for:info,edits:edits) == ["上海市 · 和平饭店"])
        edits.lookupSite = "南京东路23号甲"
        mark.place = .address
        #expect(mark.lines(for:info,edits:edits) == ["上海市 · 黄浦区"])
        edits.lookupDistrict = "南京东路街道"
        #expect(mark.lines(for:info,edits:edits) == ["上海市"])
        edits.lookupAddress = "上海市南京东路１６号海风酒店"
        #expect(mark.lines(for:info,edits:edits) == ["上海市 · 海风酒店"])
        edits.lookupAddress = "123 Market Street, San Francisco"
        #expect(mark.lines(for:CaptureInfo(properties:[:]),edits:edits) == ["上海市"])
    }

    @Test func venueRankingAndIPTC() {
        for name in ["湖畔酒店","旅人客栈","云海酒店（西湖店）","南山民宿","云海度假村","青山宾馆","Hotel Indigo","The St. Regis Hotel"] {
            #expect(LandmarkName.preferred(["西湖风景区",name],city:nil) == name)
        }
        for street in ["中山路口","文三路 88 号","88 Main Street","Museum Rd.","世纪大道100号A座","南京西路附近"] {
            #expect(LandmarkName.preferred([street],city:nil) == nil)
        }
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:[
            kCGImagePropertyIPTCCity:"杭州市", kCGImagePropertyIPTCSubLocation:"西湖路8号山月民宿"]])
        var mark = Watermark()
        mark.place = .address
        #expect(mark.lines(for:info,edits:CaptionEdits()) == ["杭州市 · 山月民宿"])
        var edits = CaptionEdits()
        edits.lookupAddress = "西湖路8号"
        #expect(mark.lines(for:CaptureInfo(properties:[:]),edits:edits).isEmpty)
    }
}

extension WatermarkTests {
    @Test func distinguishPlaceNamesFromPostalAddresses() {
        for name in ["南京路步行街","宽窄巷子","复兴路公园","铁路博物馆","九号美术馆","南京东路亚朵酒店","西溪湿地公园"] {
            #expect(LandmarkName.preferred([name],city:nil) == name)
        }
        for raw in ["中山路","复兴路88号","文三路街道","人民路与解放路交叉口","西湖路22号3栋","1 King Street"] {
            #expect(LandmarkName.preferred([raw],city:nil) == nil)
        }
        let info = CaptureInfo(properties:[kCGImagePropertyIPTCDictionary:[
            kCGImagePropertyIPTCCity:"成都市",kCGImagePropertyIPTCSubLocation:"宽窄巷子"]])
        #expect(Watermark().lines(for:info,edits:CaptionEdits()) == ["成都 · 宽窄巷子"])
        var edits = CaptionEdits()
        edits.lookupCity = "杭州市"
        edits.lookupDistrict = "西湖区"
        edits.lookupSite = "灵隐路"
        let blank = CaptureInfo(properties:[:])
        var mark = Watermark()
        mark.place = .local
        #expect(mark.lines(for:blank,edits:edits) == ["杭州市 · 西湖区"])
        edits.lookupSite = "灵隐寺"
        #expect(mark.lines(for:blank,edits:edits) == ["杭州市 · 灵隐寺"])
    }
}
