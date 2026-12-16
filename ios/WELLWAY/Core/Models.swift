import Foundation
import CoreLocation
import MapKit

// MARK: - 车型库

struct Brand: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let nameEn: String?
    let isHot: Bool
    let sort: Int

    enum CodingKeys: String, CodingKey {
        case id, name, sort
        case nameEn = "name_en"
        case isHot = "is_hot"
    }
}

struct VehicleModel: Codable, Identifiable, Hashable {
    let id: Int
    let brandId: Int
    let name: String
    let series: String?
    let modelType: String
    let displacementCc: Int?
    let priceMin: Int?
    let priceMax: Int?
    let rating: Double?
    let isNew: Bool
    let sort: Int
    /// 云端车型真图(Storage `catalog-images` / 后台可上传)。为空时 App 回落到分类插画
    let imageUrl: String?

    enum CodingKeys: String, CodingKey {
        case id, name, series, rating, sort
        case brandId = "brand_id"
        case modelType = "model_type"
        case displacementCc = "displacement_cc"
        case priceMin = "price_min"
        case priceMax = "price_max"
        case isNew = "is_new"
        case imageUrl = "image_url"
    }
}

extension VehicleModel {
    /// 车型名统一出口：后台个别车型名带结尾冒号（「Dax e:」），直接展示像没录完。
    var cleanedName: String {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = value.last, last == ":" || last == "：" {
            value.removeLast()
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value.isEmpty ? name : value
    }

    /// 车型名当品牌标题已经出现时，去掉重复的品牌前缀。
    func displayName(removingBrand brand: Brand?) -> String {
        rawDisplayName(removingBrand: brand)
    }

    private func rawDisplayName(removingBrand brand: Brand?) -> String {
        let full = cleanedName
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_·"))

        var prefixCandidates: [String] = []
        for raw in [brand?.name, brand?.nameEn].compactMap({ $0 }) {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            prefixCandidates.append(clean)
            prefixCandidates.append(contentsOf: clean.components(separatedBy: separators))
            // 品牌名常写成「凯威MBP」这种中英连写，车型却以 MBP 开头；
            // 把其中的英文片段也作为可去除前缀。
            if let regex = try? NSRegularExpression(pattern: "[A-Za-z][A-Za-z0-9]*") {
                let range = NSRange(clean.startIndex..<clean.endIndex, in: clean)
                for match in regex.matches(in: clean, range: range) {
                    if let tokenRange = Range(match.range, in: clean) {
                        prefixCandidates.append(String(clean[tokenRange]))
                    }
                }
            }
        }

        var seen = Set<String>()
        let exactPrefixes = prefixCandidates
            .map { $0.trimmingCharacters(in: separators) }
            .filter { $0.count >= 2 && seen.insert($0.lowercased()).inserted }
            .sorted { $0.count > $1.count }
        // 少数后台数据把品牌写了两遍（「雷虎 雷虎 150」），单次剥离后仍会重复显示，
        // 因此循环剥离，直到名字不再以品牌开头。
        var current = full
        for _ in 0..<3 {
            var didStrip = false
            for prefix in exactPrefixes {
                guard let range = current.range(of: prefix, options: [.anchored, .caseInsensitive]) else { continue }
                let rest = String(current[range.upperBound...]).trimmingCharacters(in: separators)
                if !rest.isEmpty {
                    current = rest
                    didStrip = true
                    break
                }
            }
            if !didStrip { break }
        }
        if current != full { return current }

        if let localName = brand?.name.trimmingCharacters(in: .whitespacesAndNewlines),
           !localName.isEmpty {
            let lhs = Array(full)
            let rhs = Array(localName)
            var common = 0
            while common < min(lhs.count, rhs.count), lhs[common] == rhs[common] {
                common += 1
            }
            if common >= 2, common < lhs.count {
                let rest = String(lhs[common...]).trimmingCharacters(in: separators)
                if !rest.isEmpty { return rest }
            }
        }
        return full
    }
}

// MARK: - 用户数据

struct Profile: Codable, Identifiable {
    let id: UUID
    let nickname: String
    let avatarUrl: String?
    var emailBound: Bool

    enum CodingKeys: String, CodingKey {
        case id, nickname
        case avatarUrl = "avatar_url"
        case emailBound = "email_bound"
    }
}

struct Vehicle: Codable, Identifiable {
    let id: UUID
    let userId: UUID
    let brandId: Int
    let modelId: Int
    let nickname: String?
    let color: String?
    let photoUrl: String?
    let isDefault: Bool

    enum CodingKeys: String, CodingKey {
        case id, nickname, color
        case userId = "user_id"
        case brandId = "brand_id"
        case modelId = "model_id"
        case photoUrl = "photo_url"
        case isDefault = "is_default"
    }
}

/// 车辆展示名：全站统一「品牌(英文优先) + 车型」。
/// 车型库名称本身通常带品牌前缀(如「本田 CB400F」)，拼接前先去掉，避免出现
/// 「HONDA 本田 CB400F」；只有拿不到品牌/车型时才回退到昵称。
enum VehicleDisplayName {
    static func make(brandName: String?,
                     brandNameEn: String?,
                     rawModelName: String?,
                     nickname: String?) -> String {
        func clean(_ value: String?) -> String {
            (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let brandZh = clean(brandName)
        let brandEn = clean(brandNameEn)
        let brand = brandZh.isEmpty ? brandEn : brandZh
        let rawModel = clean(rawModelName)

        var model = rawModel
        if let head = rawModel.split(separator: " ").first.map(String.init), !head.isEmpty {
            let known = [brandZh, brandEn, "春风动力", "春风"].filter { !$0.isEmpty }
            if known.contains(where: { $0 == head || head.hasPrefix($0) || $0.hasPrefix(head) }) {
                model = rawModel.split(separator: " ").dropFirst().joined(separator: " ")
            }
        }

        let composed = [brand, model].filter { !$0.isEmpty }.joined(separator: " ")
        if !composed.isEmpty { return composed }
        let nick = clean(nickname)
        return nick.isEmpty ? "我的爱车" : nick
    }
}

struct VehicleInsert: Encodable {
    let userId: UUID
    let brandId: Int
    let modelId: Int
    let nickname: String?
    let color: String?
    let photoUrl: String?

    enum CodingKeys: String, CodingKey {
        case nickname, color
        case userId = "user_id"
        case brandId = "brand_id"
        case modelId = "model_id"
        case photoUrl = "photo_url"
    }
}

// MARK: - 路线

struct Route: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let startName: String?
    let endName: String?
    let distanceM: Int
    let elevationM: Int
    let durationMin: Int?
    let mapUrl: String?
    /// 列表卡片封面(后台 route-images 上传),为空时用 mapUrl 或内置线稿兜底
    let coverImageUrl: String?
    /// 所在省市(后台维护),用于卡片副标题与地区筛选
    let province: String?
    let city: String?

    enum CodingKeys: String, CodingKey {
        case id, name, province, city
        case startName = "start_name"
        case endName = "end_name"
        case distanceM = "distance_m"
        case elevationM = "elevation_m"
        case durationMin = "duration_min"
        case mapUrl = "map_url"
        case coverImageUrl = "cover_image_url"
    }
}

extension Route {
    /// 自由骑行：不绑定后台路线，`ride_records.route_id` 写 nil。
    /// 用一个固定的负数 id 只在本地串联骑行页/总结页，避免与真实路线主键冲突。
    static let freeRide = Route(
        id: -1,
        name: "自由骑行",
        startName: nil,
        endName: nil,
        distanceM: 0,
        elevationM: 0,
        durationMin: nil,
        mapUrl: nil,
        coverImageUrl: nil,
        province: nil,
        city: nil
    )

    var isFreeRide: Bool { id < 0 }

    /// 后台可上传封面图，旧数据可能只有 map_url；同时兼容绝对 URL 与 Storage 对象路径。
    var displayImageURL: URL? {
        for raw in [coverImageUrl, mapUrl] {
            guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { continue }
            if let url = URL(string: raw),
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                return url
            }
            // 兼容后台只存 Storage 对象路径的情况，例如 "<uid>/cover.jpg"
            let key = raw.hasPrefix("route-images/") ? raw : "route-images/\(raw)"
            let cleaned = key.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let base = AppConfig.supabaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if let url = URL(string: "\(base)/storage/v1/object/public/\(cleaned)") {
                return url
            }
        }
        return nil
    }
}

struct Checkpoint: Codable, Identifiable, Hashable {
    let id: Int
    let routeId: Int
    let name: String
    let seq: Int
    let lat: Double?
    let lng: Double?
    let radiusM: Int

    enum CodingKeys: String, CodingKey {
        case id, name, seq, lat, lng
        case routeId = "route_id"
        case radiusM = "radius_m"
    }
}

/// 国内地图数据统一口径：
/// - 后台 checkpoints.lat/lng、真实骑行轨迹、CoreLocation、距离计算与第三方导航 URL 使用 WGS-84
/// - 国内 MapKit 展示、MKDirections、MKMapSnapshotter 与 Apple 地理编码使用 GCJ-02
enum GeoCoordinate {
    static func isInChina(lat: Double, lng: Double) -> Bool {
        lat.isFinite && lng.isFinite
            && lat >= 0.8293 && lat <= 55.8271
            && lng >= 72.004 && lng <= 137.8347
    }

    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var value = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        value += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        value += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        value += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return value
    }

    private static func transformLng(_ x: Double, _ y: Double) -> Double {
        var value = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        value += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        value += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        value += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return value
    }

    private static func gcjDelta(lat: Double, lng: Double) -> (lat: Double, lng: Double) {
        let a = 6_378_245.0
        let ee = 0.00669342162296594323
        var dLat = transformLat(lng - 105.0, lat - 35.0)
        var dLng = transformLng(lng - 105.0, lat - 35.0)
        let radLat = lat / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1.0 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1.0 - ee)) / (magic * sqrtMagic) * .pi)
        dLng = (dLng * 180.0) / (a / sqrtMagic * cos(radLat) * .pi)
        return (dLat, dLng)
    }

    static func wgs84ToGCJ02(lat: Double, lng: Double) -> (lat: Double, lng: Double) {
        guard isInChina(lat: lat, lng: lng) else { return (lat, lng) }
        let delta = gcjDelta(lat: lat, lng: lng)
        return (lat + delta.lat, lng + delta.lng)
    }

    static func wgs84ToGCJ02(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let converted = wgs84ToGCJ02(lat: coordinate.latitude, lng: coordinate.longitude)
        return CLLocationCoordinate2D(latitude: converted.lat, longitude: converted.lng)
    }

    /// 迭代反算 GCJ-02 → WGS-84，米级精度，避免直接做一次加减造成残余偏移。
    static func gcj02ToWGS84(lat: Double, lng: Double) -> (lat: Double, lng: Double) {
        guard isInChina(lat: lat, lng: lng) else { return (lat, lng) }
        var wgsLat = lat
        var wgsLng = lng
        for _ in 0..<8 {
            let gcj = wgs84ToGCJ02(lat: wgsLat, lng: wgsLng)
            wgsLat -= gcj.lat - lat
            wgsLng -= gcj.lng - lng
        }
        return (wgsLat, wgsLng)
    }

    static func gcj02ToWGS84(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let converted = gcj02ToWGS84(lat: coordinate.latitude, lng: coordinate.longitude)
        return CLLocationCoordinate2D(latitude: converted.lat, longitude: converted.lng)
    }

    static func mapCoordinates(forWGS84 coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        coordinates.map { wgs84ToGCJ02($0) }
    }

    static func wgs84Coordinates(forMap coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        coordinates.map { gcj02ToWGS84($0) }
    }
}

extension Checkpoint {
    /// 后台原始 WGS-84 坐标：用于距离计算、骑行打卡、外部导航与业务上报。
    var wgsLatLng: (lat: Double, lng: Double)? {
        guard let lat, let lng,
              lat.isFinite, lng.isFinite,
              abs(lat) <= 90, abs(lng) <= 180,
              lat != 0, lng != 0 else { return nil }
        return (lat, lng)
    }

    var wgsCoordinate: CLLocationCoordinate2D? {
        guard let coordinate = wgsLatLng else { return nil }
        return CLLocationCoordinate2D(latitude: coordinate.lat, longitude: coordinate.lng)
    }

    /// 国内 MapKit / MKMapSnapshotter 展示使用的 GCJ-02 坐标。
    var mapLatLng: (lat: Double, lng: Double)? {
        guard let coordinate = wgsLatLng else { return nil }
        return GeoCoordinate.wgs84ToGCJ02(lat: coordinate.lat, lng: coordinate.lng)
    }

    var mapCoordinate: CLLocationCoordinate2D? {
        guard let coordinate = mapLatLng else { return nil }
        return CLLocationCoordinate2D(latitude: coordinate.lat, longitude: coordinate.lng)
    }
}

/// 把有序打卡点之间的每一段都交给 MKDirections，拼成贴真实道路的完整路线。
/// 输入坐标必须是 WGS-84；返回的折线与 MKDirections 一致，均为可直接绘制的 GCJ-02。
/// 某一段失败时回退该段 GCJ-02 直连，保证地图展示不空白。
enum RoadRouteService {
    private final class CachedRoute {
        let coordinates: [CLLocationCoordinate2D]

        init(_ coordinates: [CLLocationCoordinate2D]) {
            self.coordinates = coordinates
        }
    }

    private static let cache: NSCache<NSString, CachedRoute> = {
        let cache = NSCache<NSString, CachedRoute>()
        cache.countLimit = 80
        return cache
    }()

    static func cachedRoute(through coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D]? {
        guard coordinates.count >= 2 else { return nil }
        return cache.object(forKey: cacheKey(for: coordinates))?.coordinates
    }

    static func route(through coordinates: [CLLocationCoordinate2D]) async -> [CLLocationCoordinate2D] {
        guard coordinates.count >= 2 else { return coordinates }
        let key = cacheKey(for: coordinates)
        if let hit = cache.object(forKey: key)?.coordinates { return hit }

        let merged = await computeRoute(through: coordinates)
        cache.setObject(CachedRoute(merged), forKey: key)
        return merged
    }

    private static func computeRoute(through coordinates: [CLLocationCoordinate2D]) async -> [CLLocationCoordinate2D] {
        var merged: [CLLocationCoordinate2D] = []

        for index in 0..<(coordinates.count - 1) {
            let start = GeoCoordinate.wgs84ToGCJ02(coordinates[index])
            let end = GeoCoordinate.wgs84ToGCJ02(coordinates[index + 1])
            var segment: [CLLocationCoordinate2D] = []

            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: end))
            request.transportType = .automobile
            request.requestsAlternateRoutes = false

            if let response = try? await MKDirections(request: request).calculate(),
               let route = response.routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }) {
                segment = polylineCoordinates(route.polyline)
            }

            if segment.count < 2 {
                segment = [start, end]
            }

            if let last = merged.last, let first = segment.first, isSamePoint(last, first) {
                segment.removeFirst()
            }
            merged.append(contentsOf: segment)
        }

        return sampleRoute(merged, limit: 260)
    }

    private static func polylineCoordinates(_ polyline: MKPolyline) -> [CLLocationCoordinate2D] {
        let count = polyline.pointCount
        guard count > 0 else { return [] }
        var coordinates = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(latitude: 0, longitude: 0), count: count)
        polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: count))
        return coordinates
    }

    private static func isSamePoint(_ lhs: CLLocationCoordinate2D, _ rhs: CLLocationCoordinate2D) -> Bool {
        CLLocation(latitude: lhs.latitude, longitude: lhs.longitude)
            .distance(from: CLLocation(latitude: rhs.latitude, longitude: rhs.longitude)) < 1.5
    }

    private static func sampleRoute(_ coordinates: [CLLocationCoordinate2D], limit: Int) -> [CLLocationCoordinate2D] {
        guard coordinates.count > limit, limit > 1 else { return coordinates }
        let step = Double(coordinates.count - 1) / Double(limit - 1)
        return (0..<limit).map { index in
            coordinates[min(Int(round(Double(index) * step)), coordinates.count - 1)]
        }
    }

    private static func cacheKey(for coordinates: [CLLocationCoordinate2D]) -> NSString {
        var hasher = Hasher()
        hasher.combine(coordinates.count)
        for point in coordinates {
            hasher.combine(Int64((point.latitude * 1_000_000).rounded()))
            hasher.combine(Int64((point.longitude * 1_000_000).rounded()))
        }
        return "road-\(coordinates.count)-\(hasher.finalize())" as NSString
    }
}

/// 后台安全聚合：今天(北京时间)每条路线的真实骑行人数(去重用户)
struct RouteRiderCount: Codable, Hashable {
    let routeId: Int
    let riderCount: Int

    enum CodingKeys: String, CodingKey {
        case routeId = "route_id"
        case riderCount = "rider_count"
    }
}

/// 骑行中位置上报(同路骑士实时列表)
struct RidePresence: Codable, Identifiable, Hashable {
    let userId: UUID
    let routeId: Int
    let lat: Double
    let lng: Double
    let vehicleName: String?
    let nickname: String?
    let updatedAt: String

    var id: UUID { userId }

    enum CodingKeys: String, CodingKey {
        case lat, lng, nickname
        case userId = "user_id"
        case routeId = "route_id"
        case vehicleName = "vehicle_name"
        case updatedAt = "updated_at"
    }
}

struct RidePresenceInsert: Encodable {
    let userId: UUID
    let routeId: Int
    let lat: Double
    let lng: Double
    let vehicleName: String?
    let nickname: String?
    /// 航向角(迁移 0019 新增):用于「后方同向 / 对向驶来」分类；为空则不发送该键
    var bearing: Double? = nil
    /// 当前行程 id(迁移 0019 新增);为空则不发送该键
    var tripId: UUID? = nil

    enum CodingKeys: String, CodingKey {
        case lat, lng, nickname, bearing
        case userId = "user_id"
        case routeId = "route_id"
        case vehicleName = "vehicle_name"
        case tripId = "trip_id"
    }

    /// 可选键用 encodeIfPresent:迁移没执行(列不存在)时也能正常写入
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(userId, forKey: .userId)
        try c.encode(routeId, forKey: .routeId)
        try c.encode(lat, forKey: .lat)
        try c.encode(lng, forKey: .lng)
        try c.encodeIfPresent(vehicleName, forKey: .vehicleName)
        try c.encodeIfPresent(nickname, forKey: .nickname)
        try c.encodeIfPresent(bearing, forKey: .bearing)
        try c.encodeIfPresent(tripId, forKey: .tripId)
    }
}

/// 意见反馈(App 内提交)
struct FeedbackInsert: Encodable {
    let content: String
    let contact: String?
    let appVersion: String?

    enum CodingKeys: String, CodingKey {
        case content, contact
        case appVersion = "app_version"
    }
}

/// 事故现场记录(App 内提交)。只做留存，不触发报警或救援调度。
struct IncidentReportInsert: Encodable {
    let userId: UUID
    let routeName: String?
    let latitude: Double?
    let longitude: Double?
    let incidentType: String
    let note: String
    let occurredAt: String
    let appVersion: String?

    enum CodingKeys: String, CodingKey {
        case latitude, longitude, note
        case userId = "user_id"
        case routeName = "route_name"
        case incidentType = "incident_type"
        case occurredAt = "occurred_at"
        case appVersion = "app_version"
    }
}

/// 插入成功后的回执，只取后台生成的编号与时间。
struct IncidentReportReceipt: Decodable {
    let id: Int
    let occurredAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case occurredAt = "occurred_at"
    }
}

// MARK: - 徽章

struct Badge: Codable, Identifiable, Hashable {
    let id: Int
    let routeId: Int?
    let name: String
    let imageUrl: String?
    let conditionDesc: String?
    let seq: Int

    enum CodingKeys: String, CodingKey {
        case id, name, seq
        case routeId = "route_id"
        case imageUrl = "image_url"
        case conditionDesc = "condition_desc"
    }
}

// MARK: - 骑行记录 / 轨迹

struct RideRecord: Codable, Identifiable, Hashable {
    let id: UUID
    let userId: UUID
    let routeId: Int?
    let vehicleId: UUID?
    let name: String?
    let startedAt: String
    let endedAt: String?
    let distanceM: Int
    let durationS: Int
    let avgSpeedKmh: Double?
    let maxSpeedKmh: Double?
    let elevationGainM: Int
    let status: String
    /// 以下为 0027 新增的细分统计；旧记录缺失时全部为 nil，展示层按「暂无」处理。
    var movingS: Int? = nil
    var stoppedS: Int? = nil
    var restS: Int? = nil
    var congestionS: Int? = nil
    var stopCount: Int? = nil
    var descentM: Int? = nil
    var maxAltitudeM: Int? = nil
    var minAltitudeM: Int? = nil
    var maxSlopePct: Double? = nil
    var nightDistanceM: Int? = nil
    var curveCount: Int? = nil
    var uTurnCount: Int? = nil
    var hardAccelCount: Int? = nil
    var hardBrakeCount: Int? = nil
    var overspeedS: Int? = nil
    var overspeedCount: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, status
        case userId = "user_id"
        case routeId = "route_id"
        case vehicleId = "vehicle_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case distanceM = "distance_m"
        case durationS = "duration_s"
        case avgSpeedKmh = "avg_speed_kmh"
        case maxSpeedKmh = "max_speed_kmh"
        case elevationGainM = "elevation_gain_m"
        case movingS = "moving_s"
        case stoppedS = "stopped_s"
        case restS = "rest_s"
        case congestionS = "congestion_s"
        case stopCount = "stop_count"
        case descentM = "descent_m"
        case maxAltitudeM = "max_altitude_m"
        case minAltitudeM = "min_altitude_m"
        case maxSlopePct = "max_slope_pct"
        case nightDistanceM = "night_distance_m"
        case curveCount = "curve_count"
        case uTurnCount = "u_turn_count"
        case hardAccelCount = "hard_accel_count"
        case hardBrakeCount = "hard_brake_count"
        case overspeedS = "overspeed_s"
        case overspeedCount = "overspeed_count"
    }
}

extension RideRecord {
    /// 少于 50 米通常意味着没有拿到有效 GPS 点，而不是骑了 0 公里。
    /// 展示层应明确写「轨迹未记录」，避免把定位失败伪装成正常骑行数据。
    var hasRecordedTrack: Bool { distanceM >= 50 }

    /// App 被系统终止或网络中断时，记录可能永久停留在 riding。
    /// 超过 24 小时仍未结束的记录不再显示成「进行中」，避免误导用户。
    var isStaleRiding: Bool {
        guard status == "riding",
              let started = ISO8601DateFormatter.wellwayDate(from: startedAt) else { return false }
        return Date().timeIntervalSince(started) > 24 * 60 * 60
    }

    var isCompleted: Bool { status == "completed" }

    /// 列表与详情共用同一个状态文案，避免两处对同一条记录给出不同结论。
    var displayStatus: String {
        if isCompleted { return "已完成" }
        if status == "riding", !isStaleRiding { return "进行中" }
        return "未完成"
    }
}

struct RideRecordInsert: Encodable {
    let userId: UUID
    let routeId: Int?
    let vehicleId: UUID?
    let startedAt: String
    let endedAt: String
    let status: String

    enum CodingKeys: String, CodingKey {
        case status
        case userId = "user_id"
        case routeId = "route_id"
        case vehicleId = "vehicle_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
    }
}

struct RidePointInsert: Encodable {
    let rideId: UUID
    let lat: Double
    let lng: Double
    let speedKmh: Double
    let recordedAt: String
    /// 航向角(迁移 0019 新增列):为空则不发送该键，避免列不存在时整批插入失败
    var bearing: Double? = nil
    /// 海拔(迁移 0027 新增列):同上，未迁移时整批插入不能带这个键
    var altitude: Double? = nil

    enum CodingKeys: String, CodingKey {
        case lat, lng, bearing, altitude
        case rideId = "ride_id"
        case speedKmh = "speed_kmh"
        case recordedAt = "recorded_at"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(rideId, forKey: .rideId)
        try c.encode(lat, forKey: .lat)
        try c.encode(lng, forKey: .lng)
        try c.encode(speedKmh, forKey: .speedKmh)
        try c.encode(recordedAt, forKey: .recordedAt)
        try c.encodeIfPresent(bearing, forKey: .bearing)
        try c.encodeIfPresent(altitude, forKey: .altitude)
    }
}

/// 已保存的骑行轨迹点（只读回放）
struct RidePoint: Decodable, Hashable {
    let lat: Double
    let lng: Double
    let speedKmh: Double?
    let recordedAt: String
    var altitude: Double? = nil

    enum CodingKeys: String, CodingKey {
        case lat, lng, altitude
        case speedKmh = "speed_kmh"
        case recordedAt = "recorded_at"
    }
}

struct RideCheckinInsert: Encodable {
    let rideId: UUID
    let checkpointId: Int
    let userId: UUID

    enum CodingKeys: String, CodingKey {
        case rideId = "ride_id"
        case checkpointId = "checkpoint_id"
        case userId = "user_id"
    }
}

struct RideCheckin: Codable, Identifiable, Hashable {
    let id: Int
    let rideId: UUID
    let checkpointId: Int
    let checkedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case rideId = "ride_id"
        case checkpointId = "checkpoint_id"
        case checkedAt = "checked_at"
    }
}

// MARK: - 徽章

struct UserBadge: Codable, Identifiable, Hashable {
    let id: Int
    let badgeId: Int
    let rideId: UUID?
    let earnedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case badgeId = "badge_id"
        case rideId = "ride_id"
        case earnedAt = "earned_at"
    }
}
