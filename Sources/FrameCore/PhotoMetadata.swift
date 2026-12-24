import Foundation
import ImageIO

public struct PhotoCoordinates: Hashable, Sendable {
    public let latitude, longitude: Double
    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var label: String {
        String(format: "%.5f°%@  %.5f°%@", locale: Locale(identifier:"en_US_POSIX"),
               abs(latitude), latitude < 0 ? "S" : "N", abs(longitude), longitude < 0 ? "W" : "E")
    }

    init?(_ gps: [CFString: Any]) {
        func axis(_ key: CFString, _ ref: CFString, _ positive: String, _ negative: String, limit: Double) -> Double? {
            guard let number = gps[key] as? NSNumber, number.doubleValue.isFinite,
                  abs(number.doubleValue) <= limit,
                  let direction = (gps[ref] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines).uppercased(),
                  direction == positive || direction == negative else { return nil }
            return abs(number.doubleValue) * (direction == negative ? -1 : 1)
        }
        guard let lat = axis(kCGImagePropertyGPSLatitude,kCGImagePropertyGPSLatitudeRef,"N","S",limit:90),
              let lon = axis(kCGImagePropertyGPSLongitude,kCGImagePropertyGPSLongitudeRef,"E","W",limit:180)
        else { return nil }
        latitude = lat
        longitude = lon
    }
}

/// Preserve the camera's wall clock even if the Mac is in a different time zone.
public struct CaptureInfo: Sendable {
    public let date, time, offset: String?
    public let digitized: Bool
    public let city, site, address: String?
    public let photoSite: String?
    let town: String?
    public let coordinates: PhotoCoordinates?
    public let gpsDatum: String?

    init(properties: [CFString:Any]) {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString:Any] ?? [:]
        func clean(_ value: Any?) -> String? {
            guard let raw = value as? String else { return nil }
            let text = raw.prefix(160).split(whereSeparator: \.isWhitespace).joined(separator:" ")
            return text.isEmpty ? nil : text
        }
        func parse(_ key: CFString) -> (String, String?)? {
            guard let value = clean(exif[key]) else { return nil }
            let parts = value.split(separator:" ")
            guard let day = parts.first, day.count == 10 else { return nil }
            let fields = day.split(separator:":")
            guard fields.count == 3, fields.allSatisfy({ $0.allSatisfy(\.isNumber) }), fields[0].count == 4, fields[1].count == 2, fields[2].count == 2,
                  let y = Int(fields[0]), y > 0, let m = Int(fields[1]), let d = Int(fields[2]),
                  DateComponents(year:y,month:m,day:d).isValidDate(in:Calendar(identifier:.gregorian)) else { return nil }
            let date = fields.joined(separator:".")
            guard parts.count > 1 else { return (date,nil) }
            let clock = parts[1].split(separator:":")
            guard clock.count == 3, clock.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) }),
                  let h = Int(clock[0]), h < 24, let min = Int(clock[1]), min < 60,
                  let sec = Int(clock[2]), sec < 60 else { return (date,nil) }
            return (date,String(parts[1]))
        }
        let original = parse(kCGImagePropertyExifDateTimeOriginal)
        let stamp = original ?? parse(kCGImagePropertyExifDateTimeDigitized)
        date = stamp?.0
        time = stamp?.1
        digitized = original == nil && stamp != nil
        let zone = clean(exif[digitized ? kCGImagePropertyExifOffsetTimeDigitized : kCGImagePropertyExifOffsetTimeOriginal])
        offset = zone?.range(of: #"^[+-](0[0-9]|1[0-4]):[0-5][0-9]$"#, options:.regularExpression) == nil ? nil : zone
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString:Any]
        coordinates = gps.flatMap(PhotoCoordinates.init)
        gpsDatum = clean(gps?[kCGImagePropertyGPSMapDatum])

        let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString:Any] ?? [:]
        let locations = iptc[kCGImagePropertyIPTCExtLocationCreated] as? [[CFString:Any]] ?? []
        let created = locations.first ?? [:]
        let country = clean(iptc[kCGImagePropertyIPTCCountryPrimaryLocationName]) ?? clean(created[kCGImagePropertyIPTCExtLocationCountryName])
        let region = clean(iptc[kCGImagePropertyIPTCProvinceState]) ?? clean(created[kCGImagePropertyIPTCExtLocationProvinceState])
        town = clean(iptc[kCGImagePropertyIPTCCity]) ?? clean(created[kCGImagePropertyIPTCExtLocationCity])
        let sublocation = clean(iptc[kCGImagePropertyIPTCSubLocation]) ?? clean(created[kCGImagePropertyIPTCExtLocationSublocation])
        let namedLocation = clean(created[kCGImagePropertyIPTCExtLocationLocationName])
        city = town ?? region ?? country
        var candidates = [namedLocation, sublocation]
        for location in locations {
            candidates.append(clean(location[kCGImagePropertyIPTCExtLocationLocationName]))
            candidates.append(clean(location[kCGImagePropertyIPTCExtLocationSublocation]))
        }
        site = LandmarkName.preferred(candidates,city:city)
        let detail = LandmarkName.photoDetail(point:sublocation,areas:[namedLocation].compactMap { $0 },city:city)
        photoSite = LandmarkName.photoSite([detail] + candidates,city:city)
        var parts: [String] = []
        for item in [country,region,town,sublocation,namedLocation].compactMap({ $0 }) where !parts.contains(item) { parts.append(item) }
        address = parts.isEmpty ? nil : parts.joined(separator:" · ")
    }
}
