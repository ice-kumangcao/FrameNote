import Foundation

public extension CaptureInfo {
    /// 每次从原图计算，只影响地名和附近地点查询，避免重复偏移。
    func mapCoordinate(convertToGCJ: Bool) -> PhotoCoordinates? {
        guard let source = coordinates, convertToGCJ, source.inGCJRegion else { return coordinates }
        let datum = gpsDatum?.uppercased().filter { $0.isLetter || $0.isNumber } ?? ""
        guard datum.isEmpty || datum == "WGS84" || datum == "WGS1984" else { return source }
        return source.applyingGCJOffset()
    }
}

extension PhotoCoordinates {
    // 离线粗略判断适用地区，避免将整个经纬度矩形内的境外照片一起偏移。
    // 沿海和边界附近可能有误差，水印面板可关闭转换。
    var inGCJRegion: Bool {
        let x = longitude, y = latitude
        guard (17.8...54).contains(y), (73...135.2).contains(x) else { return false }
        if (108.4...111.2).contains(x), (17.8...20.2).contains(y) { return true } // 海南
        if (113.82...114.45).contains(x), (22.14...22.51).contains(y) { return false } // 香港
        if (113.52...113.61).contains(x), (22.10...22.21).contains(y) { return false } // 澳门
        let outline: [(Double, Double)] = [
            (73.4,39.5),(75,36.5),(78,35.5),(79,31),(82,30),(88,27.6),(92,27.8),
            (97,28),(98,24),(101,21),(106,22.6),(109,21.4),(110,20),(113,21.7),
            (117,23),(120.6,26),(122.9,30),(121.5,34),(119.5,35),(123,37.5),
            (121,39),(124.5,39.7),(128,42),(131,42.4),(131,45),(135.2,48.5),
            (130,48.8),(127.5,50.3),(124,53.6),(120,53),(117,49.5),(119,46.5),
            (116,46.7),(111,43.5),(109,42.4),(104,41.7),(98,42.8),(96,44),
            (91,45),(88,49.3),(85,47),(82,46.5),(80,44),(80,42),(76,40.7)
        ]
        var inside = false
        var (a,b) = outline[outline.count - 1]
        for (c,d) in outline {
            if (b > y) != (d > y), x < a + (c-a) * (y-b) / (d-b) { inside.toggle() }
            (a,b) = (c,d)
        }
        return inside
    }

    // 常用 GCJ-02 近似模型。参考 https://github.com/googollee/eviltransform
    fileprivate func applyingGCJOffset() -> PhotoCoordinates {
        let x = longitude - 105, y = latitude - 35
        let root = sqrt(abs(x))
        let common = 20 * (sin(6 * .pi * x) + sin(2 * .pi * x))
        func waves(_ t: Double, _ medium: Double, _ long: Double) -> Double {
            let a = t * Double.pi
            let short = 20 * sin(a) + 40 * sin(a / 3)
            return (common + short + medium * sin(a / 12) + long * sin(a / 30)) * 2 / 3
        }
        let north = -100 + 2*x + 3*y + 0.2*y*y + 0.1*x*y + 0.2*root + waves(y,160,320)
        let east = 300 + x + 2*y + 0.1*x*x + 0.1*x*y + 0.1*root + waves(x,150,300)
        let radians = Double.pi / 180, phi = latitude * radians
        let e2 = 0.006693421622965943
        let factor = 1 - e2 * sin(phi) * sin(phi)
        let radius = 6_378_245 / sqrt(factor)
        let meridian = radius * (1 - e2) / factor
        return PhotoCoordinates(latitude: latitude + north / (radians * meridian),
                                longitude: longitude + east / (radians * radius * cos(phi)))
    }
}
