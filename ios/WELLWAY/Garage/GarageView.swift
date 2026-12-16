import SwiftUI
import UIKit
import CoreLocation

/// 车库：我的车辆 + 选择目的地(Figma「首页PitHouse」135:475,1:1 设计还原)
struct GarageView: View {
    @Environment(AuthManager.self) private var auth
    @State private var garage: GarageService?
    @State private var showAddVehicle = false
    @State private var showDestinations = false
    @State private var nearbyRoutesDestination: NearbyRoutesDestination?
    /// 首页缩略轨迹用的 checkpoint 缓存(与热力轨迹 tab 同源)
    @State private var routeCheckpoints: [Int: [Checkpoint]] = [:]
    /// 每辆车的骑行统计(该车已完成记录聚合)
    @State private var rideStatsByVehicle: [UUID: RideStats] = [:]
    /// 统计是否至少成功加载过一次；首次失败时首页显示未知态，而不是伪造 0
    @State private var rideStatsLoaded = false
    /// 每辆车最近一次已完成骑行(车库首页展示)
    @State private var recentRidesByVehicle: [UUID: RecentRide] = [:]
    /// 「上次骑行」是否已完成首轮加载，用于区分「加载中」与「真的没有记录」
    @State private var recentRidesLoaded = false
    /// 历史行程推断出的常去目的地：按时段、目的地聚类和最近活跃度加权。
    @State private var frequentDestination: FrequentDestination?
    /// 首次拉取车辆完成前显示加载态，避免「还没有车辆」假空态闪现
    @State private var isInitialLoading = true
    var showsBackButton: Bool = false

    var body: some View {
        Group {
            if let garage, !isInitialLoading {
                if garage.vehicles.isEmpty, let message = garage.errorMessage {
                    NetworkErrorView(message: message) {
                        Task { await loadVehicles(garage) }
                    }
                } else {
                    DesignHomeView(
                        garage: garage,
                        onAddVehicle: { showAddVehicle = true },
                        onPickDestination: { showDestinations = true },
                        onOpenNearbyRegion: { province, city in
                            nearbyRoutesDestination = NearbyRoutesDestination(
                                province: province,
                                city: city
                            )
                        },
                        onRefresh: { await refreshAll() },
                        showsBackButton: showsBackButton,
                        checkpointsByRoute: routeCheckpoints,
                        rideStatsByVehicle: rideStatsByVehicle,
                        rideStatsLoaded: rideStatsLoaded,
                        recentRidesByVehicle: recentRidesByVehicle,
                        recentRidesLoaded: recentRidesLoaded,
                        frequentDestination: frequentDestination
                    )
                }
            } else {
                GarageSkeletonView()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(NotificationCenter.default.publisher(for: .destinationPickerDone)) { _ in
            showDestinations = false
        }
        .fullScreenCover(isPresented: $showAddVehicle, onDismiss: {
            // 覆盖层完全收起后再通知首页跳到新车，避免切换被 TabView 布局覆盖
            NotificationCenter.default.post(name: .addVehicleFlowDismissed, object: nil)
        }) {
            if let garage {
                AddVehicleFlowView(garage: garage)
            }
        }
        .fullScreenCover(isPresented: $showDestinations) {
            NavigationStack {
                RoutesView(
                    onClose: { showDestinations = false },
                    picksDestination: true
                )
            }
        }
        .fullScreenCover(item: $nearbyRoutesDestination, onDismiss: {
            NotificationCenter.default.post(name: .nearbyActivityRefreshRequested, object: nil)
        }) { destination in
            NavigationStack {
                RoutesView(
                    onClose: { nearbyRoutesDestination = nil },
                    initialProvince: destination.province,
                    initialCity: destination.city,
                    pageTitle: "路线",
                    picksDestination: false
                )
                .id(destination.id)
            }
        }
        .task {
            let service = garage ?? GarageService(client: auth.client)
            garage = service
            // 目录用于加车，不影响首屏车辆展示：与车辆、路线、统计并行加载，
            // 避免首次安装时等待上千条车型目录而长时间停留在骨架屏。
            async let catalog: Void = service.loadCatalog()
            await loadVehicles(service)
            async let routes: Void = loadRecommendedRoutes()
            async let stats: Void = loadRideStats()
            async let recent: Void = loadRecentRides()
            _ = await (catalog, routes, stats, recent)
            // 目录请求和车辆请求是并行的，网络抖动时目录可能单独失败。
            // 车辆已经出来、目录却为空时标题会退回昵称；这里延时补一次，
            // 避免首屏在整个会话里一直拿不到品牌/车型。
            if service.brands.isEmpty {
                try? await Task.sleep(for: .seconds(2))
                await service.loadCatalog()
            }
        }
        .onAppear {
            // 每次回到首页刷新统计与最近骑行(骑完一次后返回即可见)
            Task { await loadRideStats() }
            Task { await loadRecentRides() }
        }
    }

    /// 首次/重试拉取车辆；完成后结束加载态
    private func loadVehicles(_ service: GarageService) async {
        if let uid = auth.user?.id {
            await service.loadVehicles(userId: uid)
        }
        // 调试入口：-garageskeleton 停在骨架屏，便于比对加载前后是否跳动
        if LaunchArguments.all.contains("-garageskeleton") {
            try? await Task.sleep(for: .seconds(25))
        }
        isInitialLoading = false
    }

    /// 首页下拉刷新：所有入口并行重载，避免旧车辆/旧骑行记录停留在首屏
    private func refreshAll() async {
        guard let garage else { return }
        async let catalog: Void = garage.loadCatalog(force: true)
        async let vehicles: Void = loadVehicles(garage)
        async let routes: Void = loadRecommendedRoutes()
        async let stats: Void = loadRideStats()
        async let recent: Void = loadRecentRides()
        _ = await (catalog, vehicles, routes, stats, recent)
        // 下拉刷新失败时列表仍是旧数据：给一次轻提示，否则用户会以为「刷新成功但没变化」
        if garage.vehicleRefreshFailed {
            NotificationCenter.default.post(
                name: .showToast,
                object: ToastMessage(text: "网络异常，车辆信息未更新", icon: "exclamationmark.triangle.fill")
            )
        }
    }

    /// 拉取全部已完成骑行记录，按车辆聚合(失败不影响车库主流程)
    private func loadRideStats() async {
        guard let uid = auth.user?.id, let garage else { return }
        if let stats = await garage.loadRideStats(userId: uid) {
            rideStatsByVehicle = stats
            rideStatsLoaded = true
        }
    }

    /// 每辆车各取最近一次已完成骑行(含路线名),填充车库首页。
    /// 首页切换到哪辆车，就显示哪辆车自己的上次骑行。
    private func loadRecentRides() async {
        guard let uid = auth.user?.id, let garage else { return }
        // 下拉刷新时车辆与记录并行加载，这里先确保车辆列表就绪，
        // 否则会在车辆还没回来时静默返回，导致「有骑行次数、上次骑行为空」。
        if garage.vehicles.isEmpty {
            await garage.loadVehicles(userId: uid)
        }
        guard !garage.vehicles.isEmpty else { recentRidesLoaded = true; return }
        do {
            // 一次取回所有车辆的已完成记录，按开始时间倒序后每辆车取第一条。
            // 逐车查询时，任意一条记录解码失败都会让整块「上次骑行」静默变空，
            // 出现「骑行次数 1、上次骑行却为空」的自相矛盾。
            let rows = try await loadRecentRideRows(uid: uid, vehicleIds: garage.vehicles.map(\.id))

            var latestByVehicle: [UUID: RecentRideRow] = [:]
            for row in rows {
                guard let vehicleId = row.vehicleId, latestByVehicle[vehicleId] == nil else { continue }
                latestByVehicle[vehicleId] = row
            }

            var routeMeta: [Int: RouteMetaRow] = [:]
            let historyRouteIds = Set(rows.compactMap(\.routeId))
            if !historyRouteIds.isEmpty {
                // 常去目的地按路线终点聚类，因此这里一起取 end_name；
                // 用轻量行解码，避免完整 Route 字段缺失时整块数据解码失败。
                if let routes: [RouteMetaRow] = try? await auth.client
                    .from("routes")
                    .select("id, name, end_name, distance_m, duration_min")
                    .in("id", values: Array(historyRouteIds))
                    .execute()
                    .value {
                    routeMeta = Dictionary(uniqueKeysWithValues: routes.map { ($0.id, $0) })
                }

                // 「上次骑行」的缩略轨迹要用这条路线自己的 checkpoint。之前只缓存了
                // 首页前 6 条路线的点，骑到第 7 条以后就退化成一张地图图标。
                // 常去目的地的坐标聚类也要用同一批数据，因此一次取回历史里出现过的路线。
                let missing = historyRouteIds.subtracting(routeCheckpoints.keys)
                if !missing.isEmpty,
                   let checkpoints: [Checkpoint] = try? await auth.client
                       .from("checkpoints")
                       .select("id, route_id, name, seq, lat, lng, radius_m")
                       .in("route_id", values: Array(missing))
                       .order("seq")
                       .execute()
                       .value {
                    var grouped = routeCheckpoints
                    for cp in checkpoints {
                        grouped[cp.routeId, default: []].append(cp)
                    }
                    routeCheckpoints = grouped
                }
            }
            // 每条历史路线的最后一个打卡点就是本次骑行的实际终点附近；
            // 名称不同但在 700m 内的终点归为同一目的地习惯。
            var routeEndCoordinates: [Int: CLLocationCoordinate2D] = [:]
            for routeId in historyRouteIds {
                guard let points = routeCheckpoints[routeId],
                      let last = points.max(by: { $0.seq < $1.seq }),
                      let coordinate = last.wgsCoordinate else { continue }
                routeEndCoordinates[routeId] = coordinate
            }
            recentRidesLoaded = true
            recentRidesByVehicle = latestByVehicle.mapValues { row in
                RecentRide(
                    id: row.id,
                    routeName: row.routeId.flatMap { routeMeta[$0]?.name },
                    recordName: row.name ?? UserDefaults.standard.string(forKey: "rideName-\(row.id.uuidString)"),
                    startedAt: row.startedAt.flatMap { ISO8601DateFormatter.wellwayDate(from: $0) },
                    distanceM: Int(row.distanceM.rounded()),
                    durationS: row.durationS,
                    avgSpeed: row.avgSpeed,
                    maxSpeed: row.maxSpeed,
                    routeId: row.routeId
                )
            }
            frequentDestination = inferFrequentDestination(
                rows: rows,
                routeMeta: routeMeta,
                routeEndCoordinates: routeEndCoordinates
            )
        } catch {
            // 静默失败，保持上一次数据；仍结束加载态，避免一直停在占位
            if recentRidesByVehicle.isEmpty { recentRidesLoaded = true }
        }
    }

    /// 与记录列表保持同一命名口径；0006 迁移未执行时退回不带 name 的查询。
    private func loadRecentRideRows(uid: UUID, vehicleIds: [UUID]) async throws -> [RecentRideRow] {
        do {
            return try await queryRecentRideRows(uid: uid, vehicleIds: vehicleIds, includeName: true)
        } catch {
            return try await queryRecentRideRows(uid: uid, vehicleIds: vehicleIds, includeName: false)
        }
    }

    private func queryRecentRideRows(uid: UUID, vehicleIds: [UUID], includeName: Bool) async throws -> [RecentRideRow] {
        let columns = includeName
            ? "id, name, vehicle_id, route_id, started_at, distance_m, duration_s, avg_speed_kmh, max_speed_kmh"
            : "id, vehicle_id, route_id, started_at, distance_m, duration_s, avg_speed_kmh, max_speed_kmh"
        return try await auth.client
            .from("ride_records")
            .select(columns)
            .eq("user_id", value: uid)
            .eq("status", value: "completed")
            .in("vehicle_id", values: vehicleIds.map { $0.uuidString })
            .order("started_at", ascending: false)
            .limit(200)
            .execute()
            .value
    }

    /// 从最近 200 次真实行程里推断「这个时间通常去哪里」。
    ///
    /// 只看已完成、且绑定路线的行程：路线终点名就是目的地的稳定语义名称。
    /// 评分同时考虑出发时段接近度、工作日/周末习惯、目的地重复次数和最近活跃度；
    /// 同类目的地按终点坐标（700m 内）和名称做轻量归一化聚类，
    /// 至少重复到访 2 次才输出，避免把偶然一次行程说成「常去」。
    private func inferFrequentDestination(rows: [RecentRideRow],
                                          routeMeta: [Int: RouteMetaRow],
                                          routeEndCoordinates: [Int: CLLocationCoordinate2D],
                                          now: Date = Date()) -> FrequentDestination? {
        struct Candidate {
            let normalizedName: String
            var displayName: String
            var visits: Int
            var timeMatchedVisits: Int
            var weightedScore: Double
            var endpoint: CLLocationCoordinate2D?
            var nameCounts: [String: Int]
            var routeIds: Set<Int>
            var historyRides: [DestinationHistoryRide]
        }

        let calendar = Calendar.current
        let nowHour = Double(calendar.component(.hour, from: now))
            + Double(calendar.component(.minute, from: now)) / 60
        let nowIsWeekend = calendar.isDateInWeekend(now)
        var candidates: [Candidate] = []

        for row in rows {
            guard let routeId = row.routeId,
                  let endName = routeMeta[routeId]?.endName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !endName.isEmpty,
                  let startedAt = row.startedAt.flatMap({ ISO8601DateFormatter.wellwayDate(from: $0) }) else {
                continue
            }

            let ageDays = now.timeIntervalSince(startedAt) / 86_400
            guard ageDays >= 0, ageDays <= 180 else { continue }

            let rideHour = Double(calendar.component(.hour, from: startedAt))
                + Double(calendar.component(.minute, from: startedAt)) / 60
            let hourGap = min(abs(rideHour - nowHour), 24 - abs(rideHour - nowHour))
            let timeFit: Double
            switch hourGap {
            case ...1.5: timeFit = 1.0
            case ...3: timeFit = 0.75
            case ...5: timeFit = 0.40
            default: timeFit = 0.12
            }

            let sameDayType = calendar.isDateInWeekend(startedAt) == nowIsWeekend
            let dayFit = sameDayType ? 1.0 : 0.80
            // 三个月内权重最高，半年外不再参与；不把很早以前的偶发目的地当成当前习惯。
            let recency = 0.40 + 0.60 * exp(-ageDays / 80)
            let weight = timeFit * dayFit * recency

            let normalizedName = normalizeDestinationName(endName)
            guard !normalizedName.isEmpty else { continue }

            let historyRide = DestinationHistoryRide(
                id: row.id,
                routeId: routeId,
                routeName: routeMeta[routeId]?.name,
                startedAt: startedAt,
                distanceM: Int(max(0, row.distanceM).rounded()),
                durationS: row.durationS,
                routeDistanceM: routeMeta[routeId]?.distanceM.map { Int(max(0, $0).rounded()) },
                routeDurationMin: routeMeta[routeId]?.durationMin
            )

            let endpoint = routeEndCoordinates[routeId]
            if let index = candidates.firstIndex(where: { candidate in
                if let lhs = candidate.endpoint, let rhs = endpoint {
                    let distance = distanceMeters(lhs, rhs)
                    // 坐标足够近就直接视为同一片区；同名地点允许 3km 的终点误差，
                    // 但不会把异地同名地点并成一个。
                    return distance <= 700
                        || (isSameDestination(candidate.normalizedName, normalizedName) && distance <= 3_000)
                }
                return isSameDestination(candidate.normalizedName, normalizedName)
            }) {
                candidates[index].visits += 1
                candidates[index].weightedScore += weight
                if timeFit >= 0.75 { candidates[index].timeMatchedVisits += 1 }
                candidates[index].nameCounts[endName, default: 0] += 1
                if candidates[index].endpoint == nil { candidates[index].endpoint = endpoint }
                candidates[index].routeIds.insert(routeId)
                candidates[index].historyRides.append(historyRide)
            } else {
                candidates.append(Candidate(
                    normalizedName: normalizedName,
                    displayName: endName,
                    visits: 1,
                    timeMatchedVisits: timeFit >= 0.75 ? 1 : 0,
                    weightedScore: weight,
                    endpoint: endpoint,
                    nameCounts: [endName: 1],
                    routeIds: [routeId],
                    historyRides: [historyRide]
                ))
            }
        }

        let best = candidates
            .filter { $0.visits >= 2 }
            .max { lhs, rhs in
                let left = lhs.weightedScore + Double(lhs.timeMatchedVisits) * 0.35
                let right = rhs.weightedScore + Double(rhs.timeMatchedVisits) * 0.35
                if left == right { return lhs.visits < rhs.visits }
                return left < right
            }

        guard let best, best.visits >= 2 else { return nil }
        // 同一片区可能有多个相近但不同名的上车点；展示到访次数最多的那个名称。
        let displayName = best.nameCounts.max { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key.count < rhs.key.count }
            return lhs.value < rhs.value
        }?.key ?? best.displayName
        return FrequentDestination(
            name: displayName,
            visitCount: best.visits,
            latitude: best.endpoint?.latitude,
            longitude: best.endpoint?.longitude,
            routeIds: Array(best.routeIds).sorted(),
            historyRides: best.historyRides.sorted { $0.startedAt > $1.startedAt }
        )
    }

    private func normalizeDestinationName(_ raw: String) -> String {
        let folded = raw.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "zh_CN")
        )
        return folded
            .filter { !$0.isWhitespace && !$0.isPunctuation && !$0.isSymbol }
            .replacingOccurrences(of: "附近", with: "")
    }

    /// 只合并高度相似的名称：完全相等，或至少 3 个字符的包含关系。
    /// 不用编辑距离，避免把相邻但不同的地点误并成一个。
    private func isSameDestination(_ lhs: String, _ rhs: String) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        let shorter = min(lhs.count, rhs.count)
        guard shorter >= 3 else { return false }
        return lhs.contains(rhs) || rhs.contains(lhs)
    }

    private func distanceMeters(_ lhs: CLLocationCoordinate2D,
                                _ rhs: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: lhs.latitude, longitude: lhs.longitude)
            .distance(from: CLLocation(latitude: rhs.latitude, longitude: rhs.longitude))
    }

    /// 拉取首页推荐路线(与热力轨迹 tab 相同查询，取前 6 条便于横向滑动)
    private func loadRecommendedRoutes() async {
        do {
            let client = auth.client
            let loaded: [Route] = try await client
                .from("routes")
                .select("id, name, start_name, end_name, distance_m, elevation_m, duration_min, map_url, cover_image_url, province, city")
                .eq("is_active", value: true)
                .order("id")
                .limit(6)
                .execute()
                .value
            let checkpoints: [Checkpoint] = try await client
                .from("checkpoints")
                .select("id, route_id, name, seq, lat, lng, radius_m")
                .order("seq")
                .execute()
                .value
            var grouped: [Int: [Checkpoint]] = [:]
            let ids = Set(loaded.map(\.id))
            for cp in checkpoints where ids.contains(cp.routeId) {
                grouped[cp.routeId, default: []].append(cp)
            }
            routeCheckpoints = grouped
        } catch {
            // 推荐路线仅作首页增强，失败不影响车库主流程
        }
    }
}

/// 最近骑行行(车库首页)
private struct RecentRideRow: Decodable {
    let id: UUID
    let name: String?
    let vehicleId: UUID?
    let routeId: Int?
    let startedAt: String?
    let distanceM: Double
    let durationS: Int?
    let avgSpeed: Double?
    let maxSpeed: Double?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case vehicleId = "vehicle_id"
        case routeId = "route_id"
        case startedAt = "started_at"
        case distanceM = "distance_m"
        case durationS = "duration_s"
        case avgSpeed = "avg_speed_kmh"
        case maxSpeed = "max_speed_kmh"
    }

    var hasRecordedTrack: Bool { distanceM >= 50 }
}

/// 路线查询用最小行(id + name + 终点名)
private struct RouteMetaRow: Decodable {
    let id: Int
    let name: String
    let endName: String?
    let distanceM: Double?
    let durationMin: Int?

    enum CodingKeys: String, CodingKey {
        case id, name
        case endName = "end_name"
        case distanceM = "distance_m"
        case durationMin = "duration_min"
    }
}


/// 车库首屏骨架：和真实首页同构(车辆图 / 名称 / 统计 / 本次出发 / 上次骑行)，
/// 冷启动时不至于只有一片白底加一个转圈
private struct GarageSkeletonView: View {
    private let block = Theme.cardStroke
    /// 与真实首页一致的 20pt 内容边距：骨架屏用 16pt 会在数据到达时左右各跳 4pt
    private let horizontal: CGFloat = 20

    /// 车库首页 ignoresSafeArea 后按真实安全区算标题中心；
    /// 骨架屏沿用同一基线，否则加载中「车库」会压到状态栏上。
    private var headerCenterY: CGFloat {
        let safeTop = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .keyWindow?.safeAreaInsets.top ?? 20
        return max(48, safeTop + 9)
    }

    /// 与真实首页完全共用同一组纵向落位常量：骨架和数据同坐标，
    /// 加载完成时任何一块都不会横跳（Pro 与 SE 各有一套紧凑值）。
    private var isCompactHeight: Bool {
        let height = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .screen.bounds.height ?? 800
        return height < 700
    }

    private var bikeCenterY: CGFloat { isCompactHeight ? 150 : 186 }
    private var bikeLayerHeight: CGFloat { isCompactHeight ? 148 : 164 }
    private var metaCenterY: CGFloat { isCompactHeight ? 242 : 285 }
    private var statsCenterY: CGFloat { isCompactHeight ? 288 : 332 }
    private var departHeaderY: CGFloat { isCompactHeight ? 328 : 372 }
    private var bandCenterY: CGFloat { isCompactHeight ? 396 : 450 }
    private var bandHeight: CGFloat { isCompactHeight ? 104 : 116 }
    private var lastHeaderY: CGFloat { isCompactHeight ? 466 : 540 }
    private var lastRowY: CGFloat { isCompactHeight ? 526 : 600 }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                Color.white

                Text("车库")
                    .font(.system(size: 18, weight: .bold))
                    .kerning(0.2)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 160, height: 26, alignment: .leading)
                    .position(x: horizontal + 80, y: headerCenterY)

                Image(systemName: "plus")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.textPrimary.opacity(0.35))
                    .frame(width: 44, height: 44)
                    .position(x: width - 28, y: headerCenterY)

                vehiclePlaceholder
                    .frame(width: width - horizontal * 2, height: bikeLayerHeight)
                    .position(x: width / 2, y: bikeCenterY)

                bar(width: 190, height: 24)
                    .position(x: horizontal + 95, y: metaCenterY)

                HStack(spacing: 0) {
                    statPlaceholder
                    Rectangle()
                        .fill(block)
                        .frame(width: 1, height: 34)
                    statPlaceholder
                }
                .frame(width: width - 40, height: 52)
                .position(x: width / 2, y: statsCenterY)

                bar(width: 96, height: 18)
                    .position(x: horizontal + 48, y: departHeaderY)

                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { _ in
                        VStack(spacing: 8) {
                            Circle()
                                .fill(block)
                                .frame(width: 26, height: 26)
                            bar(width: 54, height: 10)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: width, height: bandHeight)
                .background(Theme.lightField)
                .position(x: width / 2, y: bandCenterY)

                bar(width: 84, height: 18)
                    .position(x: horizontal + 42, y: lastHeaderY)

                lastRidePlaceholder
                    .frame(width: width - horizontal * 2, height: 76, alignment: .top)
                    .position(x: width / 2, y: lastRowY)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Color.white)
        // 底部主行动在真实首页是 safeAreaInset 常驻按钮：骨架缺了这一块，
        // 数据到达时页面底部会突然「长」出一个黑色按钮，落差比内容块更明显。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(block)
                .frame(height: 52)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 20)
                .wellwayBottomBar(showsSeparator: false)
        }
    }

    /// 车辆图是透明底的产品照，骨架不能整块铺灰：那会读成一张灰色图片卡，
    /// 数据到达时「卡片→车」的跳变很明显。用淡车辆图形加地影暗示正在加载照片。
    private var vehiclePlaceholder: some View {
        ZStack {
            Ellipse()
                .fill(block.opacity(0.8))
                .frame(width: 150, height: 7)
                .offset(y: 46)
            Image(systemName: Theme.vehicleSymbol)
                .font(.system(size: 74, weight: .light))
                .foregroundStyle(Theme.textSecondary.opacity(0.20))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 164)
    }

    /// 与真实首页「上次骑行」加载占位同构：64pt 缩略图 + 两行文字块
    private var lastRidePlaceholder: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(Theme.lightField)
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 7) {
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .fill(block)
                    .frame(width: 120, height: 12)
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .fill(block.opacity(0.6))
                    .frame(width: 74, height: 10)
            }
            Spacer(minLength: 8)
        }
    }

    private var statPlaceholder: some View {
        VStack(spacing: 3) {
            bar(width: 44, height: 17)
            bar(width: 60, height: 12)
        }
        .frame(maxWidth: .infinity)
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        block
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }
}
