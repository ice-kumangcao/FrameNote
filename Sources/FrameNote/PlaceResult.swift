import FrameCore
import CoreLocation
import MapKit

struct NearbySite: Equatable {
    let name: String
    let meters: Int
}

struct PlaceResult {
    var city: String?
    var address: String?
    var site: String?
    var district: String?
    var mapDetails: MapPlaceDetails?
    var nearby: [NearbySite] = []

    var photoPlace: PhotoPlace? {
        guard city != nil || address != nil || site != nil || district != nil || mapDetails != nil else { return nil }
        return PhotoPlace(city:city,address:address,site:site,district:district,mapDetails:mapDetails)
    }

    static func siteName(city: String?, name: String?, areas: [String], street: String?) -> String? {
        let point = name == street ? nil : name
        return LandmarkName.preferred(areas.map(Optional.some) + [point], city:city)
    }

    @MainActor static func resolve(_ coordinate: PhotoCoordinates) async throws -> Self {
        let location = CLLocation(latitude:coordinate.latitude,longitude:coordinate.longitude)
        let locale = Locale(identifier:"zh_Hans_CN")
        let city, address, district: String?
        var names: [String?] = []
        var details: MapPlaceDetails?
        var hotel: String?
        func collect(_ mark: CLPlacemark, name: String?) {
            let areas = mark.areasOfInterest ?? []
            if details == nil { details = MapPlaceDetails(name:name,areas:areas) }
            names.append(siteName(city:city,name:name,areas:areas,street:mark.thoroughfare))
            if mark.name != name, mark.name != mark.thoroughfare {
                names.append(mark.name)
            }
        }
        if #available(macOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location:location) else { throw CLError(.geocodeFoundNoResult) }
            request.preferredLocale = locale
            let items = try await request.mapItems
            let item = items.first
            let placemark = item?.placemark
            city = item?.addressRepresentations?.cityName ?? placemark?.locality ?? placemark?.administrativeArea
            district = placemark?.subLocality
            address = item?.addressRepresentations?.fullAddress(includingRegion:false,singleLine:true)
                ?? item?.address?.fullAddress
            // Only reverse-geocoded items refer to this coordinate. A nearby search is separate.
            for result in items {
                let mark = result.placemark
                if result.pointOfInterestCategory == .hotel, result.name != mark.thoroughfare {
                    hotel = hotel ?? LandmarkName.preferred([result.name], city:city)
                }
                collect(mark,name:result.name)
                names.append(LandmarkName.venue(in: result.address?.shortAddress))
            }
        } else {
            let items = try await CLGeocoder().reverseGeocodeLocation(location,preferredLocale:locale)
            let item = items.first
            city = item?.locality ?? item?.administrativeArea
            district = item?.subLocality
            var parts: [String] = []
            for part in [item?.administrativeArea,item?.locality,item?.subLocality,item?.thoroughfare,item?.subThoroughfare].compactMap({ $0 })
                where !parts.contains(part) { parts.append(part) }
            address = parts.isEmpty ? item?.name : parts.joined(separator:" · ")
            for mark in items {
                collect(mark,name:mark.name)
            }
        }
        names.append(LandmarkName.venue(in:address))
        return Self(city:city,address:address,site:hotel ?? LandmarkName.preferred(names,city:city),
                    district:LandmarkName.areaName(district),mapDetails:details)
    }

    @MainActor static func resolveWithSites(_ coordinate: PhotoCoordinates) async throws -> Self {
        var result = (try? await resolve(coordinate)) ?? Self()
        result.nearby = try await nearbySites(coordinate)
        return result
    }

    // 所有附近地点共用同一份距离排序，同名只保留最近的一项。
    static func suggestions(_ candidates: [NearbySite]) -> [NearbySite] {
        let ordered = candidates.sorted { $0.meters < $1.meters }
        var seen = Set<String>()
        var result: [NearbySite] = []
        for item in ordered where (0...500).contains(item.meters) {
            guard let name = LandmarkName.preferred([item.name],city:nil),
                  seen.insert(name).inserted else { continue }
            result.append(NearbySite(name:name,meters:item.meters))
            if result.count == 20 { break }
        }
        return result
    }

    @MainActor static func nearbySites(_ coordinate: PhotoCoordinates) async throws -> [NearbySite] {
        try Task.checkCancellation()
        let center = CLLocation(latitude:coordinate.latitude,longitude:coordinate.longitude)
        let request = MKLocalPointsOfInterestRequest(center:center.coordinate,radius:500)
        var items = (try? await MKLocalSearch(request:request).start())?.mapItems ?? []
        if items.isEmpty {
            try Task.checkCancellation()
            let nearby = MKLocalSearch.Request()
            nearby.naturalLanguageQuery = "景点"
            nearby.resultTypes = .pointOfInterest
            nearby.region = MKCoordinateRegion(center:center.coordinate,latitudinalMeters:1000,longitudinalMeters:1000)
            if #available(macOS 15.0, *) { nearby.regionPriority = .required }
            items = (try? await MKLocalSearch(request:nearby).start())?.mapItems ?? []
        }
        try Task.checkCancellation()
        var candidates: [NearbySite] = []
        for item in items {
            guard let name = item.name else { continue }
            let position: CLLocation?
            if #available(macOS 26.0, *) { position = item.location }
            else { position = item.placemark.location }
            guard let distance = position?.distance(from:center), (0...500).contains(distance) else { continue }
            candidates.append(NearbySite(name:name,meters:Int(distance.rounded())))
        }
        return suggestions(candidates)
    }
}
