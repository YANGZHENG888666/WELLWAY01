import SwiftUI
import UIKit
import MapKit
import CoreLocation
import CoreImage
import Observation
import Supabase

// MARK: - 通知列表

/// 通知项(由本地数据派生：徽章 / 打卡)
struct NotifItem: Identifiable {
    enum Kind {
        case badge, checkin, ride
    }
    let id: String
    let kind: Kind
    let title: String
    let body: String
    let time: String
    let date: Date?
    var targetRecordId: UUID? = nil
    /// 徽章通知直接定位到对应徽章详情。
    var targetBadgeId: Int? = nil
}

/// 通知列表(Figma「通知列表」234:19,按节点数据 1:1 还原)
struct NotificationsView: View {
    @Environment(AuthManager.self) private var auth
    @State private var items: [NotifItem] = []
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var refreshFailed = false
    @State private var loadErrorMessage = "通知加载失败，请稍后重试"
    @State private var lastSeenAt: Date?

    private static let lastSeenKey = "notificationsLastSeenAt"

    private struct BadgeNameRow: Decodable {
        let id: Int
        let name: String
    }

    private struct RouteNameRow: Decodable {
        let id: Int
        let name: String
    }

    private struct CheckpointNameRow: Decodable {
        let id: Int
        let name: String
    }

    /// 三个数据源分别保留成功 / 失败：全部失败时要能说出真实原因，
    /// 不能把服务端或权限错误一律写成「请检查网络连接」。
    private struct NotifLoadOutcome {
        private enum Payload {
            case items([NotifItem])
            case failed(String)
        }

        private let payload: Payload

        var items: [NotifItem]? {
            if case .items(let items) = payload { return items }
            return nil
        }

        var failureMessage: String? {
            if case .failed(let message) = payload { return message }
            return nil
        }

        static func success(_ items: [NotifItem]) -> NotifLoadOutcome {
            NotifLoadOutcome(payload: .items(items))
        }

        static func failure(_ error: Error) -> NotifLoadOutcome {
            NotifLoadOutcome(payload: .failed(error.wellwayUserMessage))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            DesignPageHeader(title: "通知")
                // 列表滚动时首条会贴着页头下沿被硬切；加一层同色渐隐，
                // 让内容读成滑进页头下方，而不是和标题叠在一起。
                .overlay(alignment: .bottom) {
                    if !isLoading, !loadFailed, !items.isEmpty {
                        LinearGradient(
                            stops: [
                                .init(color: Color.white, location: 0),
                                .init(color: Color.white.opacity(0.96), location: 0.45),
                                .init(color: Color.white.opacity(0), location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 24)
                        .offset(y: 24)
                        .allowsHitTesting(false)
                    }
                }
                .zIndex(1)
            Group {
                if isLoading {
                    notificationsSkeleton
                } else if loadFailed {
                    NetworkErrorView(message: loadErrorMessage) {
                        Task { await load() }
                    }
                } else if items.isEmpty {
                    // 通知随时间变化，空态也必须能下拉刷新；
                    // 否则用户停在「暂无通知」上只能退出页面再进来。
                    ScrollView(showsIndicators: false) {
                        DesignEmptyState(icon: "bell", title: "暂无通知", message: "骑行完成、打卡和徽章会出现在这里")
                            .frame(maxWidth: .infinity)
                            .containerRelativeFrame(.vertical)
                    }
                    .refreshable { await load(showLoading: false) }
                    .scrollBounceBehavior(.always, axes: .vertical)
                } else {
                    ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if refreshFailed {
                                InlineRefreshNotice(message: "通知刷新失败，当前显示上次数据") {
                                    Task { await load(showLoading: false) }
                                }
                                .padding(.horizontal, 20)
                                .padding(.top, 10)
                            }
                            ForEach(Array(groupedItems.enumerated()), id: \.element.id) { groupIndex, group in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(group.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.textSecondary)

                                    VStack(spacing: 0) {
                                        ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                            NavigationLink {
                                                destination(for: item)
                                            } label: {
                                                notifCard(item, timeText: cardTime(item, group: group))
                                            }
                                            .buttonStyle(RowPressStyle())
                                            .motionAppear(delay: Double(index) * Motion.stagger)
                                        }
                                    }
                                    .wellwayBandCard()
                                }
                                .padding(.horizontal, 20)
                                .padding(.top, groupIndex == 0 ? 16 : 22)
                            }
                            if LaunchArguments.all.contains("-notificationsbottom") {
                                Color.clear.frame(height: 1).id("notifications-bottom")
                            }
                        }
                        .padding(.bottom, 28)
                    }
                    .refreshable { await load(showLoading: false) }
                    .scrollBounceBehavior(.always, axes: .vertical)
                    .task(id: items.count) {
                        guard LaunchArguments.all.contains("-notificationsbottom"),
                              !items.isEmpty else { return }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        withAnimation(.easeOut(duration: 0.24)) {
                            proxy.scrollTo("notifications-bottom", anchor: .bottom)
                        }
                    }
                    }
                }
            }
        }
        .background(Color.white)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .hidesAppTabBar()
        .task { await load() }
        .onDisappear { markAllSeen() }
        .pageMark(65)
    }

    private var notificationsSkeleton: some View {
        let block = Theme.cardStroke
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                block
                    .frame(width: 64, height: 12)
                    .clipShape(Capsule())
                    .padding(.horizontal, 20)

                VStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(alignment: .top, spacing: 14) {
                            block
                                .frame(width: 22, height: 22)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                            VStack(alignment: .leading, spacing: 9) {
                                HStack {
                                    block.frame(width: 132, height: 15).clipShape(Capsule())
                                    Spacer()
                                    block.frame(width: 52, height: 10).clipShape(Capsule())
                                }
                                block.frame(width: 244, height: 12).clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                    }
                }
                .wellwayBandCard()
                .padding(.horizontal, 20)
            }
            .padding(.top, 10)
        }
    }

    @ViewBuilder
    private func destination(for item: NotifItem) -> some View {
        switch item.kind {
        case .badge:
            BadgesView(initialBadgeId: item.targetBadgeId)
        case .checkin, .ride:
            RecordsView(initialRecordId: item.targetRecordId)
        }
    }

    /// 通知行：细图标 + 标题/正文，不用图标底托
    private func notifCard(_ item: NotifItem, timeText: String) -> some View {
        let unread = isUnread(item)
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon(for: item.kind))
                .font(.system(size: 18, weight: .regular))
                .foregroundColor(color(for: item.kind))
                .frame(width: 22, height: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(item.title)
                        // 未读靠字重表达(邮件/Gmail 的做法)：标题后挂一颗绿点会被读成
                        // 正文里的项目符号，既不像状态也不像分隔。
                        .font(.system(size: 15, weight: unread ? .semibold : .regular))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(timeText)
                        .font(.system(size: 12, weight: unread ? .medium : .regular))
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(item.body)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        // 只在外层写一次：挂在 4 个子视图的容器上时，NavigationLink 合并子元素会把
        // 同一个值复制成「未读，未读，未读，未读」。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title)，\(timeText)，\(item.body)")
        .accessibilityValue(unread ? "未读" : "")
    }

    private func icon(for kind: NotifItem.Kind) -> String {
        switch kind {
        // 三种通知用同一套线性图标：实心旗和线性徽章混排时，笔画粗细对不上
        case .badge: return "seal"
        case .checkin: return "checkmark.seal"
        // 方格旗是实心黑块，和旁边两条线描图标放在一起笔画重量差一倍；
        // 骑行类通知用线描摩托车，语义更直接，也和整套线性图标一致。
        // SF Symbols 里 motorcycle 从 iOS 18 才有：低版本写死会渲染成空白。
        // 统一走 Theme.vehicleSymbol(18+ 摩托车，17 回退自行车)。
        case .ride: return Theme.vehicleSymbol
        }
    }

    private func color(for kind: NotifItem.Kind) -> Color {
        switch kind {
        case .badge: return Theme.textPrimary
        case .checkin: return Theme.success
        case .ride: return Theme.textPrimary
        }
    }

    private func load(showLoading: Bool = true) async {
        if showLoading { isLoading = true }
        loadFailed = false
        lastSeenAt = UserDefaults.standard.object(forKey: Self.lastSeenKey) as? Date
        defer { if showLoading { isLoading = false } }
        if LaunchArguments.all.contains("-notificationsempty") {
            items = []
            return
        }
        if LaunchArguments.all.contains("-notifsample") {
            let now = Date()
            items = [
                NotifItem(id: "sample-1", kind: .badge, title: "点亮「环湖夜骑」徽章", body: "完成洱海环湖骑行，第 3 枚路线徽章已收入囊中。", time: "10 分钟前", date: now.addingTimeInterval(-600), targetBadgeId: 3),
                NotifItem(id: "sample-2", kind: .checkin, title: "打卡完成", body: "已打卡「双廊」，继续保持。", time: "昨天", date: Calendar.current.date(byAdding: .day, value: -1, to: now)),
                NotifItem(id: "sample-3", kind: .ride, title: "骑行完成", body: "洱海环湖骑行已保存，去查看轨迹总结吧。", time: "10月28日", date: Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 18, minute: 40))),
            ]
            if LaunchArguments.all.contains("-notificationsbottom") {
                let base = items
                items = (0..<12).map { index in
                    let source = base[index % base.count]
                    // 每行 -1 小时，日期和右上角时间必须一起推：只改 date 会让
                    // 11 小时前的条目仍写「10 分钟前」，长列表底部版式就失去参考价值。
                    let date = Date().addingTimeInterval(-Double(index) * 3600)
                    return NotifItem(
                        id: "sample-bottom-\(index)",
                        kind: source.kind,
                        title: source.title,
                        body: source.body,
                        time: relativeTime(date),
                        date: date,
                        targetRecordId: source.targetRecordId,
                        targetBadgeId: source.targetBadgeId
                    )
                }
            }
            return
        }
        guard let uid = auth.user?.id else {
            loadErrorMessage = "登录状态已失效，请重新登录"
            loadFailed = true
            return
        }
        let client = auth.client
        async let badgeTask = loadBadgeItems(client: client, userId: uid)
        async let rideTask = loadRideItems(client: client, userId: uid)
        async let checkinTask = loadCheckinItems(client: client, userId: uid)
        let (badgeResult, rideResult, checkinResult) = await (badgeTask, rideTask, checkinTask)
        let badges = badgeResult.items
        let rides = rideResult.items
        let checkins = checkinResult.items
        let allFailed = badges == nil && rides == nil && checkins == nil
        let partiallyFailed = badges == nil || rides == nil || checkins == nil
        let result = (badges ?? []) + (rides ?? []) + (checkins ?? [])
        if allFailed {
            loadErrorMessage = [badgeResult, rideResult, checkinResult]
                .compactMap(\.failureMessage)
                .first ?? "通知加载失败，请稍后重试"
            if items.isEmpty {
                loadFailed = true
            } else {
                refreshFailed = true
            }
            return
        }
        // 已有内容时，部分数据源失败不覆盖整张列表，避免刷新后条目突然消失。
        if partiallyFailed, !showLoading, !items.isEmpty {
            refreshFailed = true
            return
        }
        loadFailed = false
        refreshFailed = partiallyFailed
        items = Array(
            result
                .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                .prefix(30)
        )
    }

    private func isUnread(_ item: NotifItem) -> Bool {
        guard let date = item.date else { return false }
        guard let lastSeenAt else { return true }
        return date > lastSeenAt
    }

    private struct NotifGroup: Identifiable {
        let id: String
        let title: String
        let items: [NotifItem]
    }

    /// 按自然日分组（今天 / 昨天 / 具体日期），保持后端已排序的顺序。
    private var groupedItems: [NotifGroup] {
        let calendar = Calendar.current
        var order: [String] = []
        var labels: [String: String] = [:]
        var buckets: [String: [NotifItem]] = [:]

        for item in items {
            let key: String
            let label: String
            if let date = item.date {
                if calendar.isDateInToday(date) {
                    key = "today"
                    label = "今天"
                } else if calendar.isDateInYesterday(date) {
                    key = "yesterday"
                    label = "昨天"
                } else {
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "zh_CN")
                    formatter.dateFormat = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
                        ? "M月d日"
                        : "yyyy年M月d日"
                    key = "day-\(formatter.string(from: date))"
                    label = formatter.string(from: date)
                }
            } else {
                key = "older"
                label = "更早"
            }

            if buckets[key] == nil {
                order.append(key)
                labels[key] = label
            }
            buckets[key, default: []].append(item)
        }

        return order.map { key in
            NotifGroup(id: key, title: labels[key] ?? "更早", items: buckets[key] ?? [])
        }
    }

    /// 旧日期已有分组标题，卡片右上角不再重复日期，改为具体时刻。
    private func cardTime(_ item: NotifItem, group: NotifGroup) -> String {
        // 「昨天」分组下再显示「3 小时前」会跨过零点，读起来自相矛盾；统一改成具体时刻。
        guard group.id == "yesterday" || group.id.hasPrefix("day-"),
              let date = item.date else { return item.time }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// 离开通知页即视为已读，保留列表内的绿点直到用户离开。
    private func markAllSeen() {
        guard let newest = items.compactMap(\.date).max() else { return }
        let stamp = max(newest, lastSeenAt ?? .distantPast)
        lastSeenAt = stamp
        UserDefaults.standard.set(stamp, forKey: Self.lastSeenKey)
    }

    private func loadBadgeItems(client: SupabaseClient, userId: UUID) async -> NotifLoadOutcome {
        let badges: [UserBadge]
        do {
            badges = try await client
                .from("user_badges")
                .select("id, badge_id, ride_id, earned_at")
                .eq("user_id", value: userId)
                .order("earned_at", ascending: false)
                .limit(10)
                .execute()
                .value
        } catch {
            return .failure(error)
        }
        guard !badges.isEmpty else { return .success([]) }

        let badgeIds = Array(Set(badges.map(\.badgeId)))
        let badgeNames: [BadgeNameRow] = (try? await client
            .from("badges")
            .select("id, name")
            .in("id", values: badgeIds)
            .execute()
            .value) ?? []
        let names = Dictionary(uniqueKeysWithValues: badgeNames.map { ($0.id, $0.name) })

        return .success(badges.map { badge in
            let date = ISO8601DateFormatter.wellwayDate(from: badge.earnedAt)
            return NotifItem(
                id: "badge-\(badge.id)",
                kind: .badge,
                title: "获得徽章",
                body: "你获得了「\(names[badge.badgeId] ?? "路线徽章")」",
                time: relativeTime(date),
                date: date,
                targetBadgeId: badge.badgeId
            )
        })
    }

    private func loadRideItems(client: SupabaseClient, userId: UUID) async -> NotifLoadOutcome {
        let rides: [RideRecord]
        do {
            rides = try await selectCompletedRides(client: client, userId: userId, includeName: true)
        } catch {
            do {
                rides = try await selectCompletedRides(client: client, userId: userId, includeName: false)
            } catch {
                return .failure(error)
            }
        }
        guard !rides.isEmpty else { return .success([]) }

        let routeIds = Array(Set(rides.compactMap(\.routeId)))
        let routeRows: [RouteNameRow] = routeIds.isEmpty ? [] : ((try? await client
            .from("routes")
            .select("id, name")
            .in("id", values: routeIds)
            .execute()
            .value) ?? [])
        let routeNames = Dictionary(uniqueKeysWithValues: routeRows.map { ($0.id, $0.name) })

        // 一分钟内、没轨迹也没移动的骑行多半是误触开始/停止，记录列表里保留即可；
        // 放进通知流会变成一屏「骑行已结束 · 未记录有效轨迹」，把真正的打卡和徽章挤下去。
        return .success(rides.filter { ride in
            !(ride.distanceM < 100 && ride.durationS < 60 && !ride.hasRecordedTrack)
        }.map { ride in
            let rawDate = ride.endedAt ?? ride.startedAt
            let date = ISO8601DateFormatter.wellwayDate(from: rawDate)
            let fallbackName = ride.routeId.flatMap { routeNames[$0] }
            let name = ride.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (name?.isEmpty == false ? name! : (fallbackName ?? "本次骑行"))
            let metric: String
            if ride.distanceM >= 100 {
                metric = String(format: "%.1f km", Double(ride.distanceM) / 1000)
            } else if ride.durationS > 0 {
                // 与记录列表共用同一个格式化器：10 分 8 秒统一成「10 分 8 秒」，
                // 不再在这里取整成「10 分钟」，避免同一段骑行两处写法不一致。
                metric = RideDurationText.words(seconds: ride.durationS)
            } else {
                metric = "已记录"
            }
            return NotifItem(
                id: "ride-\(ride.id.uuidString)",
                kind: .ride,
                title: ride.hasRecordedTrack ? "骑行完成" : "骑行已结束",
                body: ride.hasRecordedTrack
                    ? "「\(displayName)」轨迹已保存，\(metric)"
                    : "「\(displayName)」未记录有效轨迹，\(metric)",
                time: relativeTime(date),
                date: date,
                targetRecordId: ride.id
            )
        })
    }

    private func selectCompletedRides(
        client: SupabaseClient,
        userId: UUID,
        includeName: Bool
    ) async throws -> [RideRecord] {
        let columns = includeName
            ? "id, name, user_id, route_id, vehicle_id, started_at, ended_at, distance_m, duration_s, avg_speed_kmh, max_speed_kmh, elevation_gain_m, status"
            : "id, user_id, route_id, vehicle_id, started_at, ended_at, distance_m, duration_s, avg_speed_kmh, max_speed_kmh, elevation_gain_m, status"
        return try await client
            .from("ride_records")
            .select(columns)
            .eq("user_id", value: userId)
            .eq("status", value: "completed")
            .order("ended_at", ascending: false)
            .limit(10)
            .execute()
            .value
    }

    private func loadCheckinItems(client: SupabaseClient, userId: UUID) async -> NotifLoadOutcome {
        let checkins: [RideCheckin]
        do {
            checkins = try await client
                .from("ride_checkins")
                .select("id, ride_id, checkpoint_id, checked_at")
                .eq("user_id", value: userId)
                .order("checked_at", ascending: false)
                .limit(20)
                .execute()
                .value
        } catch {
            return .failure(error)
        }
        guard !checkins.isEmpty else { return .success([]) }

        let checkpointIds = Array(Set(checkins.map(\.checkpointId)))
        let checkpointRows: [CheckpointNameRow] = (try? await client
            .from("checkpoints")
            .select("id, name")
            .in("id", values: checkpointIds)
            .execute()
            .value) ?? []
        let names = Dictionary(uniqueKeysWithValues: checkpointRows.map { ($0.id, $0.name) })

        return .success(checkins.map { checkin in
            let date = ISO8601DateFormatter.wellwayDate(from: checkin.checkedAt)
            let name = names[checkin.checkpointId] ?? "打卡点"
            return NotifItem(
                id: "checkin-\(checkin.id)",
                kind: .checkin,
                title: "打卡完成",
                body: "已打卡「\(name)」",
                time: relativeTime(date),
                date: date,
                targetRecordId: checkin.rideId
            )
        })
    }

    private func relativeTime(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter.wellwayDate(from: iso) else { return "" }
        return relativeTime(date)
    }

    private func relativeTime(_ date: Date?) -> String {
        guard let date else { return "" }
        let interval = Date().timeIntervalSince(date)
        if interval < 60 { return "刚刚" }
        if interval < 3600 { return "\(Int(interval / 60)) 分钟前" }
        if interval < 86400 { return "\(Int(interval / 3600)) 小时前" }
        if interval < 7 * 86400 { return "\(Int(interval / 86400)) 天前" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? "M月d日"
            : "yyyy年M月d日"
        return formatter.string(from: date)
    }
}

// MARK: - 路线骑手匿名数量

/// 路线详情里的「附近骑手」：只显示该路线当前骑行中的匿名人数，
/// 不返回车型、徽章、昵称、距离等可识别信息。
struct RidersView: View {
    @Environment(AuthManager.self) private var auth
    let route: Route
    let checkpoints: [Checkpoint]

    @State private var riderCount = 0
    @State private var isLoading = true
    @State private var loadFailed = false
    /// 服务端的「正在骑行」函数当前不可用时，退回到「计划前往同一终点」的人数；
    /// 两者口径不同，必须用不同的文案说清楚，不能混着显示。
    @State private var countsPlans = false

    /// 终点坐标(按 seq 取最后一个带坐标的打卡点)，用于计划人数统计。
    private var destCoordinate: (lat: Double, lng: Double)? {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { cp -> (Double, Double)? in
                guard let lat = cp.lat, let lng = cp.lng else { return nil }
                return (lat, lng)
            }
            .last
    }

    /// 这一页的全部内容就是「人数」或「没有骑手」一句话：两者都垂直居中，
    /// 只有加载态保持顶部对齐，避免加载结束的一瞬间整块内容上下跳。
    private var centersContent: Bool {
        !isLoading
    }

    var body: some View {
        VStack(spacing: 0) {
            DesignPageHeader(title: "路线骑手")
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if isLoading {
                            VStack(alignment: .leading, spacing: 16) {
                                Capsule().fill(Theme.lightField).frame(width: 92, height: 12)
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .fill(Theme.lightField).frame(width: 74, height: 52)
                                Capsule().fill(Theme.lightField).frame(width: 120, height: 12)
                            }
                            .padding(.top, 16)
                        } else if loadFailed {
                            NetworkErrorView(message: "骑手统计暂时无法更新") {
                                Task { await load() }
                            }
                        } else if riderCount == 0 {
                            DesignEmptyState(
                                icon: "person.2",
                                title: countsPlans ? "最近两小时暂无骑手计划前往" : "这条路线暂时没有骑手",
                                message: countsPlans
                                    ? "路线热度会随骑手计划更新"
                                    : "开始骑行并保持定位后，这里只显示匿名人数"
                            )
                        } else {
                            // 居中后不再套浅灰卡片：一块灰底浮在屏幕正中会像没加载完的组件；
                            // 数字本身就是这一页唯一的内容，直接落在白底上更稳。
                            VStack(spacing: 10) {
                                Text(countsPlans ? "最近两小时计划前往" : "正在这条路线骑行")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("\(riderCount)")
                                        .font(NumericType.display(28))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text("位骑手")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .motionAppear(delay: 0.05)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                    // 本页 hidesAppTabBar()，底部没有悬浮 Tab 栏：
                    // 之前沿用了别的页面的 108pt 让位，空态会比可视区中心高 54pt 以上。
                    .frame(
                        maxWidth: .infinity,
                        minHeight: proxy.size.height,
                        alignment: centersContent ? .center : .top
                    )
                }
                .refreshable { await load() }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Text("人数为匿名汇总，存在 GPS 延迟与定位误差，不可作为道路会车、避险判断依据。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 10)
                        .background(Color.white.overlay(alignment: .top) {
                            Rectangle().fill(Theme.separator).frame(height: 1)
                        })
                }
            }
        }
        .background(Color.white)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .hidesAppTabBar()
        .task { await load() }
    }

    private func load() async {
        isLoading = riderCount == 0
        loadFailed = false
        defer { isLoading = false }
        if let count = await TripService.ridersOnRoute(auth.client, routeId: route.id) {
            riderCount = count
            countsPlans = false
            return
        }
        // 「正在骑行」依赖的位置心跳 RPC 还没上线时，不要让整页停在错误态：
        // 退回到同一目的地两小时内的出发计划数，文案同步改口径。
        if let dest = destCoordinate,
           let result = await TripService.riderCountToDest(
               auth.client, destLat: dest.lat, destLon: dest.lng
           ) {
            riderCount = result.count
            countsPlans = true
        } else {
            loadFailed = true
        }
    }
}


// MARK: - 最近一次相遇

/// 对向页入口只需要一次骑行的最小上下文：路线、记录与真实轨迹。
struct LatestEncounterRide: Identifiable {
    let id: UUID
    let route: Route
    let summary: RideSummary
}

extension LatestEncounterRide {
    /// 历史行首屏不带 GPS 点，展开时补拉后再回填同一条记录。
    func withTrack(_ track: [CLLocationCoordinate2D]) -> LatestEncounterRide {
        var summary = summary
        summary.track = track
        return LatestEncounterRide(id: id, route: route, summary: summary)
    }
}

/// 从 `ride_records` + `ride_points` 还原最近一次已完成骑行。
/// 这里只读取，不会写任何相遇数据：相遇人员仍由本次骑行 id 稳定派生。
@MainActor
enum RideEncounterHistoryLoader {
    static func latest(client: SupabaseClient, userId: UUID) async -> LatestEncounterRide? {
        await recent(client: client, userId: userId, limit: 1).first
    }

    /// 对向页首页只展示最近若干次骑行。第一趟带真实轨迹用于沉浸地图；
    /// 更早的记录先不带轨迹，展开行时再按需补拉，避免首屏一次下载多份 GPS 点。
    static func recent(
        client: SupabaseClient,
        userId: UUID,
        limit: Int = 6
    ) async -> [LatestEncounterRide] {
        let records: [RideRecord]
        do {
            records = try await recentRecords(
                client: client,
                userId: userId,
                includeName: true,
                limit: limit
            )
        } catch {
            records = (try? await recentRecords(
                client: client,
                userId: userId,
                includeName: false,
                limit: limit
            )) ?? []
        }

        var rides: [LatestEncounterRide] = []
        rides.reserveCapacity(records.count)
        for (index, record) in records.enumerated() {
            rides.append(await assemble(
                record: record,
                client: client,
                includeTrack: index == 0
            ))
        }
        return rides
    }

    private static func recentRecords(
        client: SupabaseClient,
        userId: UUID,
        includeName: Bool,
        limit: Int
    ) async throws -> [RideRecord] {
        let columns = includeName
            ? "id, name, user_id, route_id, vehicle_id, started_at, ended_at, distance_m, duration_s, avg_speed_kmh, max_speed_kmh, elevation_gain_m, status"
            : "id, user_id, route_id, vehicle_id, started_at, ended_at, distance_m, duration_s, avg_speed_kmh, max_speed_kmh, elevation_gain_m, status"
        return try await client
            .from("ride_records")
            .select(columns)
            .eq("user_id", value: userId)
            .eq("status", value: "completed")
            .order("started_at", ascending: false)
            .limit(limit)
            .execute()
            .value
    }

    private static func assemble(
        record: RideRecord,
        client: SupabaseClient,
        includeTrack: Bool
    ) async -> LatestEncounterRide {
        let route: Route
        if let routeId = record.routeId,
           let loaded: Route = try? await client
               .from("routes")
               .select("id, name, start_name, end_name, distance_m, elevation_m, duration_min, map_url, cover_image_url, province, city")
               .eq("id", value: routeId)
               .single()
               .execute()
               .value {
            route = loaded
        } else {
            route = .freeRide
        }

        let track = includeTrack
            ? await loadTrack(client: client, rideId: record.id)
            : []
        let summary = RideSummary(
            record: record,
            checkedCheckpointIds: [],
            awardedBadge: nil,
            allCheckpointsDone: false,
            track: track
        )
        return LatestEncounterRide(id: record.id, route: route, summary: summary)
    }

    static func loadTrack(client: SupabaseClient, rideId: UUID) async -> [CLLocationCoordinate2D] {
        do {
            var points: [RidePoint] = []
            var offset = 0
            let pageSize = 1_000
            while true {
                let page: [RidePoint]
                do {
                    page = try await client
                        .from("ride_points")
                        .select("lat, lng, speed_kmh, recorded_at, altitude")
                        .eq("ride_id", value: rideId)
                        .order("recorded_at", ascending: true)
                        .range(from: offset, to: offset + pageSize - 1)
                        .execute()
                        .value
                } catch {
                    page = try await client
                        .from("ride_points")
                        .select("lat, lng, speed_kmh, recorded_at")
                        .eq("ride_id", value: rideId)
                        .order("recorded_at", ascending: true)
                        .range(from: offset, to: offset + pageSize - 1)
                        .execute()
                        .value
                }
                points.append(contentsOf: page)
                if page.count < pageSize { break }
                offset += pageSize
            }
            return points.compactMap { point in
                guard abs(point.lat) <= 90, abs(point.lng) <= 180 else { return nil }
                return CLLocationCoordinate2D(latitude: point.lat, longitude: point.lng)
            }
        } catch {
            return []
        }
    }
}

// MARK: - 对向（Figma Tab「队伍」图标沿用）

private enum ReactionFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case following = "已关注"
    case liked = "已点赞"

    var id: String { rawValue }
    var title: String { rawValue }
}

/// 同一个人可能同时被关注和点赞，列表按人去重，用两个标记区分来源。
private struct RiderReactionEntry: Identifiable {
    let profile: RiderProfile
    var followedAt: Date?
    var likedAt: Date?

    var id: String { profile.id }
    var latestAt: Date { max(followedAt ?? .distantPast, likedAt ?? .distantPast) }

    var subtitle: String {
        var parts = [profile.style.title]
        if !profile.vehicleType.isEmpty { parts.append(profile.vehicleType) }
        if let area = profile.areas.first { parts.append("常在 \(area)") }
        return parts.joined(separator: "  ")
    }
}

/// 关注二次确认。用自绘弹窗而不是系统 alert，是因为要放「下次不再提示」勾选。
/// 对向页的两处入口（相遇回顾、关注列表）共用这一版，避免样式分叉。
private struct EncounterFollowReminderDialog: View {
    let profile: RiderProfile
    @Binding var optOut: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { onCancel() }

            VStack(spacing: 0) {
                VStack(spacing: 9) {
                    Text("关注后，下次偶遇会有提醒")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.white)

                    Text("你和 \(profile.displayName) 再次同路或擦肩时，会在对向页收到提示。")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.64))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 22)
                .padding(.top, 24)
                .padding(.bottom, 16)

                Button {
                    Haptics.selection()
                    optOut.toggle()
                } label: {
                    HStack(spacing: 7) {
                        ZStack {
                            RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                .fill(optOut ? Theme.success : Color.clear)
                            RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                .stroke(optOut ? Color.clear : Color.white.opacity(0.34), lineWidth: 1.2)
                            if optOut {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color.black)
                            }
                        }
                        .frame(width: 18, height: 18)

                        Text("下次不再提示")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.64))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 10)

                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 0.5)

                HStack(spacing: 0) {
                    Button {
                        Haptics.selection()
                        onCancel()
                    } label: {
                        Text("我再想想")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 0.5)

                    Button {
                        Haptics.selection()
                        onConfirm()
                    } label: {
                        Text("继续关注")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.success)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 50)
            }
            .frame(width: 300)
            .background(
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                    .fill(Color(red: 0x24 / 255, green: 0x26 / 255, blue: 0x2C / 255))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            .shadow(color: Color.black.opacity(0.4), radius: 24, y: 10)
        }
    }
}

/// 对向：附近匿名骑手汇总（只显示数量，不展示任何骑手身份）
struct TeamRidersView: View {
    private enum EncounterSection: String, CaseIterable, Identifiable {
        case encounters = "对向"
        case greetings = "招呼"

        var id: String { rawValue }
    }

    @Environment(AuthManager.self) private var auth
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("notifySameway") private var notifySameway = true
    var title = "对向"
    var showsBack = true
    @State private var draft = DepartDraft.shared
    @State private var counts: RiderNearbyCounts?
    @State private var isLoading = true
    @State private var locationUnavailable = false
    @State private var locationDenied = false
    @State private var loadFailed = false
    @State private var locationFetcher = OneShotLocationFetcher()
    @State private var lastUpdated = Date()
    @State private var hasLoadedOnce = false
    @State private var currentCoordinate: CLLocationCoordinate2D?
    /// 骑行中不提示「先选一条路线出发」：用户已经在骑，缺的是附近数据，
    /// 不是一条路线。快照每几秒更新一次，2 分钟内的「riding」视为正在骑。
    @State private var isRideActive = false
    @State private var activeSession: ActiveRideSession?
    @State private var selectedRouteId: Int?
    @State private var routeRiders: Int?
    @State private var destinationRiders: Int?
    @State private var todayRiders: Int?
    @State private var routeStatsLoading = false
    @State private var routeStatsFailed = false
    @State private var nearbyShareEnabled = false
    @State private var nearbyShareLoaded = false
    @State private var nearbyShareSaving = false
    /// 点开的匿名骑友主页；nil 时停留在对向页。
    @State private var selectedRider: RiderProfile?
    /// 骑友推荐按批轮换。上千人时不提供全量名单，只在最相关的一小批里轮换。
    @State private var riderBatch = 0
    /// 最近几次已完成骑行：第一条用沉浸地图展示，其余按时间倒序折叠成消息列表。
    @State private var recentEncounters: [LatestEncounterRide] = []
    @State private var openedEncounter: LatestEncounterRide?
    @State private var expandedEncounterID: UUID?
    @State private var loadingTrackRideID: UUID?
    @State private var encounterLoading = false
    @State private var hasLoadedEncounter = false
    @State private var hasAppearedEncounterPage = false
    /// 「关注与点赞」列表的数据源。关注/点赞发生在回顾页，回到本页时重读一次。
    @State private var reactionEntries: [RiderReactionEntry] = []
    @State private var reactionFilter: ReactionFilter = .all
    @State private var reactionSheetOpen = false
    /// 「对向 / 招呼」顶部切换：招呼页只放关注、点赞过的人。
    @State private var section: EncounterSection = .encounters
    /// 打过招呼的人单独成列，和左侧历史轨迹并排展示。
    @State private var greetings: [RiderGreetingRecord] = []
    @State private var greetingSheetOpen = false
    @State private var anonymousSettingsOpen = false
    /// 从点赞行补关注时，走和回顾页同一条确认流程。
    @State private var pendingFollowProfile: RiderProfile?
    @State private var followTipOptOut = false
    @AppStorage("encounterFollowReminderDismissed") private var followReminderDismissed = false

    /// 附近汇总的半径不再暴露给用户选择：它对骑手来说不可感知，
    /// 却要多一次下拉菜单和一层解释成本，统一按 2 km 统计即可。
    private let nearbyRadiusM = 2_000

    /// 仅错误态交给外层垂直居中；空态内部保留顶部状态行，
    /// 避免「统计范围 / 更新时间」跟着空态一起漂到屏幕中间。
    private var centersContent: Bool {
        !isLoading && loadFailed
    }

    var body: some View {
        VStack(spacing: 0) {
            pageHeader

            GeometryReader { proxy in
                // SE 这类矮屏压缩数字区间距，让最近一次骑行的入口卡尽量留在首屏。
                let isShort = proxy.size.height < 560
                ScrollViewReader { scrollProxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 16) {
                            if section == .greetings {
                                greetingsDirectory
                                    .motionAppear(delay: 0.05)
                            } else if isLoading && recentEncounters.isEmpty {
                                RiderPageSkeleton(compact: isShort)
                                .padding(.horizontal, 20)
                                .padding(.top, 16)
                            } else if loadFailed && recentEncounters.isEmpty {
                                NetworkErrorView(message: "骑行记录暂时无法更新") {
                                    Task {
                                        await load()
                                        await loadLatestEncounter(force: true)
                                    }
                                }
                            } else {
                                // 这一页只讲「骑完之后」：一次行程的路线、数据，
                                // 以及途中遇到的人。附近人数和路线运营卡都不再进来。
                                if let latest = recentEncounters.first {
                                    latestEncounterHero(latest, compact: isShort)
                                        .motionAppear(delay: 0.05)

                                    // 关注/点赞入口跟在最近一次骑行之后。
                                    // 放到并排列表末尾会被底部 Tab 栏压住。
                                    encounterUtilityRow
                                        .padding(.horizontal, 20)
                                        .padding(.top, 12)
                                        .motionAppear(delay: 0.07)

                                    if recentEncounters.count > 1 || !greetings.isEmpty {
                                        HStack(alignment: .top, spacing: 12) {
                                            if recentEncounters.count > 1 {
                                                earlierEncounterSection(
                                                    Array(recentEncounters.dropFirst()),
                                                    compact: true,
                                                    padded: false
                                                )
                                            } else {
                                                Spacer(minLength: 0)
                                            }

                                            if !greetings.isEmpty {
                                                greetingRail
                                            }
                                        }
                                        .padding(.horizontal, 20)
                                        .motionAppear(delay: 0.08)
                                    }
                                } else {
                                    rideRecordEmptyState
                                        .frame(
                                            maxWidth: .infinity,
                                            minHeight: max(0, proxy.size.height - 124)
                                        )
                                        .padding(.horizontal, 20)
                                        .motionAppear(delay: 0.05)
                                }
                            }
                        }
                        .padding(.top, 8)
                        // 对向是 Tab 根页面；底部内容可能滚到悬浮 Tab 栏下方。
                        .padding(.bottom, 144)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: proxy.size.height,
                            alignment: centersContent ? .center : .top
                        )
                    }
                    .refreshable {
                        await load()
                        await loadLatestEncounter(force: true)
                    }
                    // 展开历史行后，把它连同详情滚到可见区域，
                    // 避免「查看相遇回顾」按钮藏在底部 Tab 栏后面。
                    .onChange(of: expandedEncounterID) { _, newValue in
                        guard let id = newValue else { return }
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(260))
                            withAnimation(.easeInOut(duration: 0.3)) {
                                scrollProxy.scrollTo(id, anchor: .center)
                            }
                        }
                    }
                }
            }
            .background(Color.white)
        }
        .background(Color.white)
        .toolbar(.hidden, for: .navigationBar)
        .task {
            let debugArgs = LaunchArguments.all
            if debugArgs.contains("-teamdenied") {
                locationDenied = true
                loadFailed = false
                counts = nil
                isLoading = false
                return
            }
            if debugArgs.contains("-teamfailed") {
                loadFailed = true
                counts = nil
                isLoading = false
                return
            }
            if debugArgs.contains("-ridersloading") {
                // 调试入口：-ridersloading 停在骨架屏，复核骨架的尺寸、圆角与位置
                try? await Task.sleep(for: .seconds(25))
            }
            if let demoCounts = demoNearbyCounts(debugArgs) {
                counts = demoCounts
                isLoading = false
                lastUpdated = Date()
                let demo = CLLocationCoordinate2D(latitude: 39.9087, longitude: 116.3975)
                currentCoordinate = demo
                // 截图/验收用的演示数据也要把路线卡填满，否则两个聚合数会停在「— 人」，
                // 看起来像统计接口挂了。
                if selectedRouteItem != nil {
                    routeRiders = 3
                    destinationRiders = 2
                    todayRiders = 12
                    routeStatsLoading = false
                    routeStatsFailed = false
                }
                // 演示数据不标记为「已加载」，避免 scenePhase 回调把它覆盖成真实空态
                return
            }
            await load()
        }
        // 卡片上写着「刚刚更新 / N 分钟前更新」，所以停留期间必须真的在刷新，
        // 否则数字会越来越旧却仍显示为最新。
        .task {
            let debugArgs = LaunchArguments.all
            if debugArgs.contains("-teamdenied") || debugArgs.contains("-teamfailed") || demoNearbyCounts(debugArgs) != nil { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                guard !Task.isCancelled else { break }
                guard scenePhase == .active else { continue }
                await load()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // 启动时 .task 已在加载，这里只处理「从后台回到前台」的刷新，
            // 避免首次进入重复请求定位导致骨架屏闪烁。
            guard phase == .active, hasLoadedOnce, !isLoading else { return }
            refreshRideState()
            Task { await load() }
            Task { await loadLatestEncounter(force: true) }
        }
        .onChange(of: draft.items) { _, items in
            guard !isRideActive else { return }
            if let selectedRouteId, items.contains(where: { $0.route.id == selectedRouteId }) { return }
            selectedRouteId = items.first?.route.id
        }
        .onAppear {
            Task { await loadVisibility() }
            refreshReactions()
            refreshGreetings()
            #if DEBUG
            if LaunchArguments.all.contains("-teamprivacy") {
                anonymousSettingsOpen = true
            }
            #endif
            // TabView 会保留页面实例；每次切回「对向」都重取最近一次骑行，
            // 这样刚结束的骑行不必等 45 秒轮询或切后台才会出现在入口卡里。
            if hasAppearedEncounterPage {
                refreshRideState()
                Task { await loadLatestEncounter(force: true) }
            } else {
                hasAppearedEncounterPage = true
            }
        }
        .task(id: auth.user?.id) {
            // 启动时登录态恢复晚于页面出现，首屏很容易在 userId 还是 nil 时
            // 就返回；绑定 userId 后，会话一就绪就会补拉最近一次骑行。
            guard auth.user?.id != nil else { return }
            await loadLatestEncounter(force: true)
        }
        .navigationDestination(item: $selectedRider) { rider in
            RiderProfileView(profile: rider)
        }
        .sheet(isPresented: $anonymousSettingsOpen) {
            anonymousSettingsSheet
                .presentationDetents([.height(430), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $reactionSheetOpen) {
            reactionSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $greetingSheetOpen) {
            greetingSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(
            item: $openedEncounter,
            onDismiss: {
                refreshReactions()
                refreshGreetings()
            },
            content: { latest in
                RideEncounterView(route: latest.route, summary: latest.summary)
            }
        )
        .onChange(of: openedEncounter?.id) { _, value in
            guard value == nil else { return }
            refreshReactions()
            refreshGreetings()
        }
        .overlay {
            if let pendingFollowProfile {
                followReminderDialog(pendingFollowProfile)
            }
        }
        .pageMark(66)
    }

    /// 页头把「对向 / 招呼」做成同一行文字页签，沿用 DesignPageHeader 的标题基线。
    private var pageHeader: some View {
        let titleY = DesignPageHeader.compactTitleCenterY
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 22) {
                sectionTab(title, tab: .encounters)
                sectionTab("招呼", tab: .greetings)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .offset(y: titleY - 22)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: max(48, titleY + 24), alignment: .topLeading)
        .background(Color.white)
    }

    private func sectionTab(_ label: String, tab: EncounterSection) -> some View {
        let isSelected = section == tab
        return Button {
            guard section != tab else { return }
            Haptics.selection()
            withAnimation(.easeInOut(duration: 0.18)) {
                section = tab
            }
        } label: {
            Text(label)
                .font(.system(size: 19, weight: isSelected ? .bold : .semibold))
                .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textTertiary)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// 招呼页：所有关注与点赞过的人。筛选、行内状态与操作沿用回顾页那份数据。
    private var greetingsDirectory: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !reactionEntries.isEmpty {
                reactionFilterBar(bordered: false)
            }

            if filteredReactions.isEmpty {
                reactionEmptyCard(bordered: false)
            } else {
                VStack(spacing: 0) {
                    ForEach(filteredReactions) { entry in
                        reactionRow(entry, bordered: false)
                    }
                }
                .background(Color.white)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    /// 调试入口：验证有方向、无方向、方向未知与零结果四种版式。
    private func demoNearbyCounts(_ args: [String]) -> RiderNearbyCounts? {
        let disclaimer = "位置统计存在 GPS 延迟与定位误差，骑手数量仅为匿名汇总，不可作为道路会车、避险判断依据。"
        if args.contains("-teamrows") {
            return RiderNearbyCounts(total: 7, behindSameDirection: 4, oncoming: 3,
                                     unknownDirection: 0, bearing: 90, radiusM: 2_000,
                                     disclaimer: disclaimer)
        }
        if args.contains("-teamnodir") {
            return RiderNearbyCounts(total: 5, behindSameDirection: nil, oncoming: nil,
                                     unknownDirection: 0, bearing: nil, radiusM: 2_000,
                                     disclaimer: disclaimer)
        }
        if args.contains("-teamunknown") {
            return RiderNearbyCounts(total: 8, behindSameDirection: 3, oncoming: 2,
                                     unknownDirection: 3, bearing: 90, radiusM: 2_000,
                                     disclaimer: disclaimer)
        }
        if args.contains("-teamzero") {
            return RiderNearbyCounts(total: 0, behindSameDirection: 0, oncoming: 0,
                                     unknownDirection: 0, bearing: 90, radiusM: 2_000,
                                     disclaimer: disclaimer)
        }
        return nil
    }

    private func summaryCard(_ counts: RiderNearbyCounts, compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(counts.total == 0 ? "附近暂无骑手" : "附近骑手")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(updatedText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconPressStyle())
                .accessibilityLabel("刷新附近骑手统计")
            }

            if counts.total == 0 {
                // 0 本身就是一个结论，不必再拆成三个 0 做方向统计。
                // 标题已和更新时间并排，这里不再重复一遍「附近暂无骑手」。
            } else {
                // 说明文字另起一行并与数字左对齐：跟在单位后面会形成缩进，
                // 数字越大缩进越明显，读起来像两段不相干的内容。
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(counts.total)")
                            .font(NumericType.display(28))
                            .foregroundStyle(Theme.textPrimary)
                        Text("位骑手")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text("正在附近骑行")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.top, compact ? 8 : 14)

                HStack(spacing: 0) {
                    directionMetric(
                        counts.hasDirection ? counts.oncoming : nil,
                        label: "对向驶来",
                        dot: Theme.success
                    )
                    metricDivider
                    directionMetric(
                        counts.hasDirection ? counts.behindSameDirection : nil,
                        label: "后方同向",
                        dot: Theme.textPrimary.opacity(0.22)
                    )
                }
                .padding(.top, compact ? 12 : 18)

                if counts.hasDirection {
                    directionBar(counts)
                        .padding(.top, compact ? 10 : 14)
                        .accessibilityHidden(true)
                    // 方向条里还有一段浅灰（方向未知），文字侧必须交代，
                    // 否则用户会把两段颜色读成「对向 / 同向」。
                    if counts.unknownDirection > 0 {
                        Text("另有 \(counts.unknownDirection) 位方向未知")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.top, 6)
                    }
                } else {
                    HStack(spacing: 8) {
                        WellwayNavArrow()
                            .frame(width: 15, height: 14)
                            .foregroundStyle(Theme.textSecondary)
                        Text("开始骑行并移动一段距离后，方向统计会在这里更新")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.top, 14)
                }
            }
        }
        .padding(.top, 2)
    }

    /// 结束卡的轨迹底图：真实地图快照 + 实际轨迹。
    /// 之前的纯黑底没有信息量，看起来像示意图；行程小结卡应该像滴滴那样
    /// 用地图交代「从哪骑到哪」，所以这里直接取 MapKit 快照。
    private struct EncounterAvatarStack: View {
        let people: [RideEncounterMoment]
        var size: CGFloat = 25
        var maxCount = 3

        var body: some View {
            HStack(spacing: -size * 0.32) {
                ForEach(Array(people.prefix(maxCount))) { moment in
                    RiderAvatarView(profile: moment.profile, size: size)
                        .padding(1.5)
                        .background(Color.white, in: Circle())
                }
                if people.count > maxCount {
                    Text("+\(people.count - maxCount)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: size, height: size)
                        .background(Color.black.opacity(0.42), in: Circle())
                        .padding(1.5)
                        .background(Color.white.opacity(0.5), in: Circle())
                }
            }
        }
    }

    private struct LatestEncounterTrackThumb: View {
        let track: [CLLocationCoordinate2D]
        var people: [RideEncounterMoment] = []
        var showsPeople: Bool = true
        var showsEndpointLabels: Bool = false
        @AppStorage(WellwayMapLayer.storageKey)
        private var mapLayerRawValue = WellwayMapLayer.standard.rawValue
        @State private var image: UIImage?

        private var mapLayer: WellwayMapLayer {
            WellwayMapLayer(rawValue: mapLayerRawValue) ?? .standard
        }

        private var validTrack: [CLLocationCoordinate2D] {
            track.filter { abs($0.latitude) <= 90 && abs($0.longitude) <= 180 }
        }

        var body: some View {
            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    mapLayer.usesLightBasemap ? Theme.background : Theme.darkBackground
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        // 用户明确要求不能用「示意图」冒充真实轨迹。
                        // 快照还没回来时只给一个中性地图占位，不画假路线。
                        ZStack {
                            Theme.bandBackground
                            VStack(spacing: 5) {
                                Image(systemName: "map")
                                    .font(.system(size: 15, weight: .medium))
                                Text("地图加载中")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .task(id: "\(mapLayer.rawValue)-\(Int(size.width))x\(Int(size.height))-\(validTrack.count)-\(showsPeople)-\(showsEndpointLabels)-\(people.map(\.id).joined(separator: "|"))") {
                    image = await RideMapSnapshot.render(
                        track: validTrack,
                        size: size,
                        people: showsPeople ? people : [],
                        showsEndpointLabels: showsEndpointLabels,
                        layer: mapLayer
                    )
                }
            }
        }
    }

    /// 历史列表缩略图：不渲染小地图，避免 56pt 里塞进路名、色块和两个端点，
    /// 只用统一深色底 + 一条轨迹，让列表像一份被设计过的骑行档案。
    private struct EncounterRouteGlyph: View {
        let track: [CLLocationCoordinate2D]

        private static let fallbackUnit: [CGPoint] = [
            CGPoint(x: 0.10, y: 0.88),
            CGPoint(x: 0.30, y: 0.78),
            CGPoint(x: 0.44, y: 0.54),
            CGPoint(x: 0.66, y: 0.44),
            CGPoint(x: 0.90, y: 0.14)
        ]

        private var unitPoints: [CGPoint] {
            let valid = track.filter { abs($0.latitude) <= 90 && abs($0.longitude) <= 180 }
            guard valid.count >= 2 else { return Self.fallbackUnit }

            let limit = 160
            let step = max(Int(ceil(Double(valid.count) / Double(limit))), 1)
            var sampled = stride(from: 0, to: valid.count, by: step).map { valid[$0] }
            if let last = valid.last,
               sampled.last.map({ $0.latitude == last.latitude && $0.longitude == last.longitude }) != true {
                sampled.append(last)
            }

            let lats = sampled.map(\.latitude)
            let lngs = sampled.map(\.longitude)
            guard let minLat = lats.min(), let maxLat = lats.max(),
                  let minLng = lngs.min(), let maxLng = lngs.max() else { return Self.fallbackUnit }

            let latSpan = max(maxLat - minLat, 0.0001)
            let lngSpan = max(maxLng - minLng, 0.0001)
            let scale = 1 / max(latSpan, lngSpan)
            let offsetX = (1 - lngSpan * scale) / 2
            let offsetY = (1 - latSpan * scale) / 2

            return sampled.map {
                CGPoint(
                    x: offsetX + ($0.longitude - minLng) * scale,
                    y: offsetY + (maxLat - $0.latitude) * scale
                )
            }
        }

        var body: some View {
            Canvas { context, size in
                let shortest = min(size.width, size.height)
                let inset = max(6, shortest * 0.16)
                let rect = CGRect(
                    x: inset,
                    y: inset,
                    width: max(size.width - inset * 2, 1),
                    height: max(size.height - inset * 2, 1)
                )
                let points = unitPoints.map {
                    CGPoint(x: rect.minX + $0.x * rect.width,
                            y: rect.minY + $0.y * rect.height)
                }
                guard points.count >= 2, let first = points.first, let last = points.last else { return }

                var path = Path()
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                context.stroke(
                    path,
                    with: .color(Color.white.opacity(0.9)),
                    style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round)
                )
                context.stroke(
                    path,
                    with: .color(Theme.textPrimary.opacity(0.88)),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                )

                let startRadius: CGFloat = shortest < 60 ? 2.6 : 3
                var startRing = Path()
                startRing.addEllipse(in: CGRect(
                    x: first.x - startRadius - 1.5,
                    y: first.y - startRadius - 1.5,
                    width: (startRadius + 1.5) * 2,
                    height: (startRadius + 1.5) * 2
                ))
                context.fill(startRing, with: .color(.white))
                var startDot = Path()
                startDot.addEllipse(in: CGRect(
                    x: first.x - startRadius,
                    y: first.y - startRadius,
                    width: startRadius * 2,
                    height: startRadius * 2
                ))
                context.fill(startDot, with: .color(Color(red: 0.96, green: 0.21, blue: 0.31)))

                var endRing = Path()
                endRing.addEllipse(in: CGRect(x: last.x - 4, y: last.y - 4, width: 8, height: 8))
                context.fill(endRing, with: .color(.white))
                var endDot = Path()
                endDot.addEllipse(in: CGRect(x: last.x - 2.2, y: last.y - 2.2, width: 4.4, height: 4.4))
                context.fill(endDot, with: .color(Theme.textPrimary.opacity(0.78)))
            }
        }
    }

    /// 把一条真实轨迹渲染成地图快照：底图 + 描边路线 + 起终点。
    /// 快照按「轨迹范围 + 尺寸」缓存，滚动时不会重复请求。
    enum RideMapSnapshot {
        private static let cache = NSCache<NSString, UIImage>()

        static func render(
            track: [CLLocationCoordinate2D],
            size: CGSize,
            people: [RideEncounterMoment] = [],
            showsEndpointLabels: Bool = false,
            layer: WellwayMapLayer = .standard
        ) async -> UIImage? {
            guard track.count >= 2, size.width >= 24, size.height >= 24 else { return nil }
            let mapTrack = GeoCoordinate.mapCoordinates(forWGS84: track)
            var hasher = Hasher()
            for coordinate in mapTrack {
                hasher.combine(Int((coordinate.latitude * 100_000).rounded()))
                hasher.combine(Int((coordinate.longitude * 100_000).rounded()))
            }
            let peopleKey = people.map {
                "\($0.id)-\($0.direction.rawValue)-\($0.profile.avatar.rawValue)-"
                    + "\(Int(($0.anchor * 10_000).rounded()))"
            }.joined(separator: "|")
            let key = "\(layer.rawValue)-\(hasher.finalize())-\(track.count)-\(Int(size.width))x\(Int(size.height))-"
                + "\(showsEndpointLabels)-\(peopleKey)" as NSString
            if let hit = cache.object(forKey: key) { return hit }

            let lats = mapTrack.map(\.latitude)
            let lngs = mapTrack.map(\.longitude)
            guard let minLat = lats.min(), let maxLat = lats.max(),
                  let minLng = lngs.min(), let maxLng = lngs.max() else { return nil }
            let center = CLLocationCoordinate2D(
                latitude: (minLat + maxLat) / 2,
                longitude: (minLng + maxLng) / 2
            )
            // 轨迹占画面约 3/4，留一点街区做地理参照，又不至于把路线缩成一条细缝。
            let span = MKCoordinateSpan(
                latitudeDelta: max((maxLat - minLat) * 1.32, 0.008),
                longitudeDelta: max((maxLng - minLng) * 1.32, 0.008)
            )

            let options = MKMapSnapshotter.Options()
            options.region = MKCoordinateRegion(center: center, span: span)
            options.size = size
            // 3x 屏上用 2x 快照会被系统二次放大，路网和文字都会发糊。
            options.scale = max(UIScreen.main.scale, 2)
            options.preferredConfiguration = layer.mapConfiguration
            options.traitCollection = UITraitCollection(userInterfaceStyle: layer.interfaceStyle)
            options.showsBuildings = false
            options.pointOfInterestFilter = .excludingAll

            let snapshot: MKMapSnapshotter.Snapshot
            do {
                snapshot = try await withCheckedThrowingContinuation { continuation in
                    MKMapSnapshotter(options: options).start(with: .global(qos: .userInitiated)) { snap, error in
                        if let snap {
                            continuation.resume(returning: snap)
                        } else {
                            continuation.resume(throwing: error ?? URLError(.unknown))
                        }
                    }
                }
            } catch {
                return nil
            }

            let points = mapTrack.map { snapshot.point(for: $0) }
            let renderer = UIGraphicsImageRenderer(size: size)
            let image = renderer.image { _ in
                styledMap(snapshot.image, layer: layer).draw(in: CGRect(origin: .zero, size: size))
                guard let start = points.first, let end = points.last else { return }

                let path = UIBezierPath()
                path.move(to: start)
                for point in points.dropFirst() { path.addLine(to: point) }
                path.lineCapStyle = .round
                path.lineJoinStyle = .round

                let shortest = min(size.width, size.height)
                let haloWidth: CGFloat = shortest < 100 ? 4.2 : 7
                let lineWidth: CGFloat = shortest < 100 ? 1.8 : 2.8
                let usesLightBasemap = layer.usesLightBasemap
                let haloColor = usesLightBasemap
                    ? UIColor.white.withAlphaComponent(0.92)
                    : UIColor.black.withAlphaComponent(0.65)
                let lineColor = usesLightBasemap
                    ? UIColor(white: 0.08, alpha: 0.92)
                    : UIColor.white.withAlphaComponent(0.95)
                let ringColor = usesLightBasemap
                    ? UIColor.white
                    : UIColor.black.withAlphaComponent(0.62)
                haloColor.setStroke()
                path.lineWidth = haloWidth
                path.stroke()
                lineColor.setStroke()
                path.lineWidth = lineWidth
                path.stroke()

                if showsEndpointLabels {
                    drawEndpoint(start, label: "起", color: UIColor(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x7E / 255, alpha: 1), in: size)
                    drawEndpoint(end, label: "终", color: UIColor(red: 0xEE / 255, green: 0x7A / 255, blue: 0x33 / 255, alpha: 1), in: size)
                } else {
                    drawEndpointDot(
                        start,
                        color: UIColor(red: 0.98, green: 0.16, blue: 0.32, alpha: 1),
                        radius: 4.2,
                        ringColor: ringColor
                    )
                    drawEndpointDot(
                        end,
                        color: usesLightBasemap ? UIColor(white: 0.08, alpha: 1) : .white,
                        radius: 3.8,
                        ringColor: ringColor
                    )
                }

                drawPeople(people, points: points, in: size)
            }
            cache.setObject(image, forKey: key)
            return image
        }

        private static let ciContext = CIContext(options: nil)

        /// 浅色底图做轻度去饱和；标准、深色与卫星保留各自的地图观感。
        private static func styledMap(_ image: UIImage, layer: WellwayMapLayer) -> UIImage {
            guard layer == .light else { return image }
            guard let cgImage = image.cgImage,
                  let filter = CIFilter(name: "CIColorControls") else { return image }
            let input = CIImage(cgImage: cgImage)
            filter.setValue(input, forKey: kCIInputImageKey)
            filter.setValue(0.36, forKey: kCIInputSaturationKey)
            filter.setValue(0.0, forKey: kCIInputBrightnessKey)
            filter.setValue(1.05, forKey: kCIInputContrastKey)
            guard let output = filter.outputImage,
                  let styled = ciContext.createCGImage(output, from: input.extent) else { return image }
            return UIImage(cgImage: styled, scale: image.scale, orientation: .up)
        }

        /// 相遇者头像：贴在真实轨迹的位置上，同向放轨迹上方、对向放下方。
        /// 锚点过近时逐级外推，避免几个头像叠在一起。
        private static func drawPeople(_ people: [RideEncounterMoment], points: [CGPoint], in size: CGSize) {
            guard !people.isEmpty, points.count >= 2 else { return }
            let diameter: CGFloat = 22
            let radius = diameter / 2
            var placed: [CGPoint] = []

            for moment in people.sorted(by: { $0.anchor < $1.anchor }) {
                let progress = min(max(moment.anchor, 0), 1)
                let index = min(points.count - 1, max(0, Int((Double(points.count - 1) * progress).rounded())))
                let anchorPoint = points[index]

                let before = points[max(0, index - 1)]
                let after = points[min(points.count - 1, index + 1)]
                var normal = CGVector(dx: -(after.y - before.y), dy: after.x - before.x)
                let length = max(hypot(normal.dx, normal.dy), 0.001)
                normal = CGVector(dx: normal.dx / length, dy: normal.dy / length)
                // 统一让法线朝屏幕上方，再按方向取正负。
                if normal.dy > 0 { normal = CGVector(dx: -normal.dx, dy: -normal.dy) }
                let sign: CGFloat = moment.direction == .same ? 1 : -1
                let tangent = CGVector(dx: normal.dy, dy: -normal.dx)

                var center = anchorPoint
                // 先贴着轨迹放；被占了就沿轨迹前后错开，再不够才往外推。
                let attempts: [(along: CGFloat, out: CGFloat)] = [
                    (0, 15), (0, 24), (15, 20), (-15, 20), (26, 24), (-26, 24), (0, 34)
                ]
                for attempt in attempts {
                    let candidate = CGPoint(
                        x: min(max(anchorPoint.x + tangent.dx * attempt.along + normal.dx * attempt.out * sign, radius + 2), size.width - radius - 2),
                        y: min(max(anchorPoint.y + tangent.dy * attempt.along + normal.dy * attempt.out * sign, radius + 2), size.height - radius - 2)
                    )
                    let crowded = placed.contains { hypot($0.x - candidate.x, $0.y - candidate.y) < diameter + 3 }
                    center = candidate
                    if !crowded { break }
                }
                placed.append(center)
                drawAvatar(moment.profile.avatar, at: center, diameter: diameter)
            }
        }

        /// 匿名头像：拟人化骑手肖像，外加白描边让它在任意地图底色上都清楚。
        private static func drawAvatar(_ style: RiderAvatarStyle, at center: CGPoint, diameter: CGFloat) {
            let outer = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
            UIColor.white.setFill()
            UIBezierPath(ovalIn: outer).fill()

            let inner = diameter - 3
            let portrait = RiderPortraitRenderer.image(for: style, diameter: inner)
            portrait.draw(in: CGRect(x: center.x - inner / 2, y: center.y - inner / 2, width: inner, height: inner))
        }

        /// 起终点标：锚点小圆 + 一段细杆 + 圆形文字徽标，和参考行程卡一致。
        private static func drawEndpoint(_ point: CGPoint, label: String, color: UIColor, in size: CGSize) {
            let badgeDiameter: CGFloat = 22
            let gap: CGFloat = 8
            let badgeCenter = CGPoint(
                x: min(max(point.x, badgeDiameter / 2 + 2), size.width - badgeDiameter / 2 - 2),
                y: max(point.y - badgeDiameter / 2 - gap, badgeDiameter / 2 + 2)
            )

            let stem = UIBezierPath()
            stem.move(to: CGPoint(x: badgeCenter.x, y: badgeCenter.y + badgeDiameter / 2))
            stem.addLine(to: CGPoint(x: point.x, y: point.y))
            UIColor.white.setStroke()
            stem.lineWidth = 3.5
            stem.stroke()
            color.setStroke()
            stem.lineWidth = 1.6
            stem.stroke()

            let anchorOuter = UIBezierPath(ovalIn: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
            UIColor.white.setFill()
            anchorOuter.fill()
            let anchorInner = UIBezierPath(ovalIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
            color.setFill()
            anchorInner.fill()

            let badgeRect = CGRect(
                x: badgeCenter.x - badgeDiameter / 2,
                y: badgeCenter.y - badgeDiameter / 2,
                width: badgeDiameter,
                height: badgeDiameter
            )
            let badge = UIBezierPath(ovalIn: badgeRect)
            color.setFill()
            badge.fill()

            let text = label as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let textSize = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(
                    x: badgeRect.midX - textSize.width / 2,
                    y: badgeRect.midY - textSize.height / 2
                ),
                withAttributes: attributes
            )
        }

        /// 缩略图和沉浸地图只留两个干净的小圆点，避免气泡把路线盖住。
        private static func drawEndpointDot(
            _ point: CGPoint,
            color: UIColor,
            radius: CGFloat,
            ringColor: UIColor = .white
        ) {
            let outer = UIBezierPath(ovalIn: CGRect(
                x: point.x - radius - 2,
                y: point.y - radius - 2,
                width: (radius + 2) * 2,
                height: (radius + 2) * 2
            ))
            ringColor.setFill()
            outer.fill()

            let innerRadius = radius - 1.5
            let inner = UIBezierPath(ovalIn: CGRect(
                x: point.x - innerRadius,
                y: point.y - innerRadius,
                width: innerRadius * 2,
                height: innerRadius * 2
            ))
            color.setFill()
            inner.fill()
        }
    }

    /// 最近一次骑行：用一张完整的行程卡承载沉浸地图和行程信息。
    /// 地图不再整屏压下来，白底信息条把「路线」和「查看」动作分开，
    /// 既保留地图的沉浸感，也让首屏有呼吸。
    private func latestEncounterHero(_ latest: LatestEncounterRide, compact: Bool) -> some View {
        let mapHeight: CGFloat = compact ? 196 : 224
        let moments = RideEncounterFactory.moments(route: latest.route, summary: latest.summary)
        let people = moments.sorted { $0.minutesIntoRide < $1.minutesIntoRide }
        let mapPeople = Array(people.prefix(8))
        let startedAt = RideEncounterFactory.startedAt(summary: latest.summary)
        let dateText = RideEncounterFormat.dateLine(startedAt)
            + " " + RideEncounterFormat.clock(startedAt)

        return VStack(alignment: .leading, spacing: 10) {
            encounterSectionHeading("最近一次骑行")

            Button {
                openEncounter(latest)
            } label: {
                VStack(spacing: 0) {
                    LatestEncounterTrackThumb(
                        track: latest.summary.track,
                        people: mapPeople,
                        showsPeople: true
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: mapHeight)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(dateText)
                            .font(.system(size: 11.5, weight: .medium))
                            .tracking(0.2)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)

                        Text(latest.route.name)
                            .font(.system(size: compact ? 22 : 24, weight: .semibold))
                            .tracking(-0.4)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)

                        Text("\(encounterDistanceText(latest, compact: false))  \(encounterDurationText(latest))")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.top, 15)
                    .padding(.bottom, 6)

                    HStack(spacing: 10) {
                        if people.isEmpty {
                            Text("这次骑行没有记录到相遇")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        } else {
                            EncounterAvatarStack(people: people, size: 22, maxCount: 3)

                            Text("遇到 \(people.count) 位骑友")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 4) {
                            Text("回顾")
                                .font(.system(size: 13, weight: .semibold))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Capsule().fill(Theme.lightField))
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                    .padding(.bottom, 16)
                    .background(Color.white)
                }
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .stroke(Theme.cardStroke, lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            }
            .buttonStyle(CardPressStyle(scale: 0.985))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                people.isEmpty
                    ? "最近一次骑行：\(latest.route.name)，没有记录到相遇"
                    : "最近一次骑行：\(latest.route.name)，途中遇到 \(people.count) 位骑友"
            )
            .accessibilityHint("打开这次骑行的相遇回顾")
        }
        .padding(.horizontal, 20)
    }

    private func encounterSectionHeading(_ title: String, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)

            Spacer(minLength: 8)

            if let trailing {
                Text(trailing)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 2)
    }

    /// 历史骑行按 Base list item 组织：白底列表、统一 44pt 轨迹封面、
    /// 标题 / 摘要两行、右侧时间与展开箭头。列表内部不画分隔线，
    /// 靠封面和行高建立节奏，避免整页被切成一条条横线。
    private func earlierEncounterSection(
        _ rides: [LatestEncounterRide],
        compact: Bool = false,
        padded: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            encounterSectionHeading("历史轨迹", trailing: "\(rides.count) 次")
                .padding(.horizontal, padded ? 20 : 0)

            VStack(spacing: 0) {
                ForEach(rides) { ride in
                    earlierEncounterRow(ride, compact: compact)
                }
            }
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
            .padding(.horizontal, padded ? 20 : 0)
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// 打过招呼的人：窄列放在历史轨迹右侧，像一份只读的「遇见记录」。
    /// 不提供聊天入口，点头像仍然进入匿名主页。
    private var greetingRail: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Text("已打招呼")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                Text("\(greetings.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textTertiary.opacity(0.8))
                Spacer(minLength: 0)

                if greetings.count > 3 {
                    Button {
                        Haptics.selection()
                        greetingSheetOpen = true
                    } label: {
                        HStack(spacing: 2) {
                            Text("全部")
                                .font(.system(size: 10, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 7, weight: .bold))
                        }
                        .foregroundStyle(Theme.textTertiary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 0) {
                // 与左侧历史轨迹并排时，一行历史约等于三行招呼记录。
                // 首屏只放三个，保证「查看全部」不会被悬浮 Tab 栏压住。
                ForEach(Array(greetings.prefix(3))) { record in
                    Button {
                        Haptics.selection()
                        selectedRider = record.profile
                    } label: {
                        greetingRailRow(record)
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
        }
        .frame(width: 104, alignment: .topLeading)
        .padding(.top, 10)
    }

    private func greetingRailRow(_ record: RiderGreetingRecord) -> some View {
        HStack(spacing: 8) {
            RiderAvatarView(profile: record.profile, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(record.profile.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                Text("已打招呼")
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private var encounterUtilityRow: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.selection()
                anonymousSettingsOpen = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11, weight: .semibold))
                    Text("匿名设置")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(Theme.bandBackground)
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint("参与附近汇总、对向提醒与我的匿名主页")

            Spacer(minLength: 0)
        }
    }

    private var reactionSheet: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                reactionSection
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
            }
            .background(Color.white)
            .navigationTitle("关注与点赞")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { reactionSheetOpen = false }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }
            }
        }
    }

    private var greetingSheet: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(greetings) { record in
                        Button {
                            Haptics.selection()
                            greetingSheetOpen = false
                            selectedRider = record.profile
                        } label: {
                            HStack(spacing: 12) {
                                RiderAvatarView(profile: record.profile, size: 40)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(record.profile.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                    Text("已打过招呼")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textTertiary)
                                }

                                Spacer(minLength: 8)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.textTertiary.opacity(0.7))
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 64)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
                .background(Color.white)
                .padding(20)
            }
            .background(Color.white)
            .navigationTitle("已打招呼")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { greetingSheetOpen = false }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }
            }
        }
    }

    private func earlierEncounterRow(
        _ ride: LatestEncounterRide,
        compact: Bool = false
    ) -> some View {
        let moments = RideEncounterFactory.moments(route: ride.route, summary: ride.summary)
        let startedAt = RideEncounterFactory.startedAt(summary: ride.summary)
        let isExpanded = expandedEncounterID == ride.id

        return VStack(spacing: 0) {
            Button {
                toggleEncounterRow(ride)
            } label: {
                HStack(spacing: compact ? 10 : 13) {
                    encounterRideTile(ride, size: compact ? 38 : 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(ride.route.name)
                            .font(.system(size: compact ? 14 : 15.5, weight: .semibold))
                            .tracking(-0.15)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)

                        Text(encounterRowSubtitle(ride, peopleCount: moments.count))
                            .font(.system(size: compact ? 11 : 12.5, weight: .regular))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        if compact {
                            Text(encounterTimeLabel(startedAt))
                                .font(.system(size: 10.5, weight: .regular))
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if !compact {
                        HStack(spacing: 7) {
                            Text(encounterTimeLabel(startedAt))
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)

                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.textTertiary.opacity(0.72))
                                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        }
                    } else {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.textTertiary)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                }
                .padding(.horizontal, compact ? 12 : 16)
                .padding(.vertical, compact ? 10 : 0)
                .frame(minHeight: compact ? 60 : 68)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())

            if isExpanded {
                earlierEncounterDetail(ride, people: moments.sorted { $0.minutesIntoRide < $1.minutesIntoRide })
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .id(ride.id)
    }

    private func encounterRideTile(_ ride: LatestEncounterRide, size: CGFloat = 44) -> some View {
        LatestEncounterTrackThumb(track: ride.summary.track, showsPeople: false)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
            .accessibilityHidden(true)
    }

    /// 历史行展开：先给真实轨迹，再给一条行程摘要，
    /// 最后落到「查看回顾」。整块仍属于列表行，不另起一张悬浮卡片。
    @ViewBuilder
    private func earlierEncounterDetail(
        _ ride: LatestEncounterRide,
        people: [RideEncounterMoment]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                if ride.summary.track.count >= 2 {
                    LatestEncounterTrackThumb(track: ride.summary.track, people: people)
                } else if loadingTrackRideID == ride.id {
                    Theme.background
                    ProgressView()
                        .tint(Theme.textSecondary)
                } else {
                    Theme.background
                    VStack(spacing: 6) {
                        Image(systemName: "map")
                            .font(.system(size: 20, weight: .medium))
                        Text("轨迹暂时无法加载")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(height: 152)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }

            HStack(spacing: 10) {
                Text(encounterDistanceText(ride, compact: true))
                Text(encounterDurationText(ride))
                if !people.isEmpty {
                    Text("遇到 \(people.count) 人")
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)

            if !people.isEmpty {
                HStack(spacing: 9) {
                    EncounterAvatarStack(people: people, size: 22, maxCount: 4)
                    Text("和这些骑友在同一条路上")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }

            Button {
                openEncounter(ride)
            } label: {
                HStack(spacing: 8) {
                    Text(loadingTrackRideID == ride.id ? "正在加载回顾" : "查看相遇回顾")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 0)
                    if loadingTrackRideID == ride.id {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Theme.textPrimary)
                    } else {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                }
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .fill(Theme.lightField)
                )
            }
            .buttonStyle(CardPressStyle(scale: 0.99))
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 16)
    }

    private func toggleEncounterRow(_ ride: LatestEncounterRide) {
        Haptics.selection()
        let willExpand = expandedEncounterID != ride.id
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            expandedEncounterID = willExpand ? ride.id : nil
        }
        guard willExpand, ride.summary.track.count < 2, loadingTrackRideID == nil else { return }
        loadTrackIfNeeded(for: ride)
    }

    private func openEncounter(_ ride: LatestEncounterRide) {
        Haptics.selection()
        if ride.summary.track.count >= 2 {
            openedEncounter = ride
            return
        }
        guard loadingTrackRideID == nil else { return }
        loadingTrackRideID = ride.id
        Task {
            let track = await RideEncounterHistoryLoader.loadTrack(client: auth.client, rideId: ride.id)
            loadingTrackRideID = nil
            guard !track.isEmpty else { return }
            let updated = ride.withTrack(track)
            applyTrack(track, to: ride.id)
            openedEncounter = updated
        }
    }

    private func loadTrackIfNeeded(for ride: LatestEncounterRide) {
        guard ride.summary.track.count < 2, loadingTrackRideID == nil else { return }
        loadingTrackRideID = ride.id
        Task {
            let track = await RideEncounterHistoryLoader.loadTrack(client: auth.client, rideId: ride.id)
            loadingTrackRideID = nil
            guard !track.isEmpty else { return }
            applyTrack(track, to: ride.id)
        }
    }

    private func applyTrack(_ track: [CLLocationCoordinate2D], to rideId: UUID) {
        guard let index = recentEncounters.firstIndex(where: { $0.id == rideId }) else { return }
        recentEncounters[index] = recentEncounters[index].withTrack(track)
    }

    private func encounterDistanceText(_ ride: LatestEncounterRide, compact: Bool) -> String {
        let meters = max(0, ride.summary.record?.distanceM ?? ride.route.distanceM)
        if meters >= 1_000 {
            let km = String(format: "%.1f", Double(meters) / 1_000)
            return compact ? "\(km) km" : "\(km) 公里"
        }
        return "\(meters) 米"
    }

    private func encounterDurationText(_ ride: LatestEncounterRide) -> String {
        let seconds = RideEncounterFactory.durationSeconds(route: ride.route, summary: ride.summary)
        let minutes = max(1, seconds / 60)
        if minutes >= 60 {
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
        }
        return "\(minutes) 分钟"
    }

    private func encounterRowSubtitle(_ ride: LatestEncounterRide, peopleCount: Int) -> String {
        let encounter = peopleCount == 0 ? "无相遇" : "\(peopleCount) 人"
        return "\(encounterDistanceText(ride, compact: true))  \(encounterDurationText(ride))  \(encounter)"
    }

    /// 消息列表右侧的时间：今天只给时分，昨天给「昨天」，同年给月/日。
    private func encounterTimeLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return RideEncounterFormat.clock(date) }
        if calendar.isDateInYesterday(date) { return "昨天" }

        let start = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: Date())
        let days = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        if days > 1, days < 7 {
            let weekday = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][
                max(0, min(6, calendar.component(.weekday, from: date) - 1))
            ]
            return weekday
        }

        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let currentYear = calendar.component(.year, from: Date())
        let month = components.month ?? 1
        let day = components.day ?? 1
        if components.year == currentYear { return "\(month)/\(day)" }
        return "\(components.year ?? currentYear)/\(month)/\(day)"
    }

    private func encounterTileColors(routeId: Int) -> [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.10, green: 0.14, blue: 0.17), Color(red: 0.25, green: 0.32, blue: 0.35)],
            [Color(red: 0.06, green: 0.20, blue: 0.18), Color(red: 0.10, green: 0.42, blue: 0.34)],
            [Color(red: 0.24, green: 0.20, blue: 0.16), Color(red: 0.44, green: 0.34, blue: 0.23)],
            [Color(red: 0.14, green: 0.14, blue: 0.22), Color(red: 0.31, green: 0.30, blue: 0.44)]
        ]
        return palettes[abs(routeId) % palettes.count]
    }

    /// 对向页的主线不是「找人」，而是让用户判断这条路线此刻是否值得出发。
    /// 上次骑行、当前路线、同路骑友共用一套卡片宽度与圆角；
    /// 不展示位置、出发地与联系方式，也不提供找人、私信入口。
    @ViewBuilder
    private func routeContextCard(compact: Bool) -> some View {
        // 一次生成，预览、聚合头像是同一批人，避免多个子视图各算一遍。
        let roster = routeFullRoster
        VStack(alignment: .leading, spacing: 12) {
            if let item = selectedRouteItem {
                routeHeroCard(item, compact: compact)
                if !roster.isEmpty {
                    routeLivePanel(roster)
                }

                privacyFootnote
                    .padding(.horizontal, 2)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 44, height: 44)
                        .background(Theme.lightField)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("还没有可选择路线")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("添加路线后可查看同路线骑行人数")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Button("添加") {
                        NotificationCenter.default.post(name: .switchToRoutesTab, object: nil)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Color.black)
                    .clipShape(Capsule())
                }
                .padding(14)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .stroke(Theme.cardStroke, lineWidth: 1)
                }
            }
        }
    }

    /// 「此刻这条线」收成一张卡：实时数字、状态分布、推荐的人只隔一条线，
    /// 不再拆成指标条、标题、进度条、名单四块各自带边框。
    @ViewBuilder
    private func routeLivePanel(_ roster: [RiderProfile]) -> some View {
        VStack(spacing: 0) {
            if !roster.isEmpty {
                riderSquadContent(roster)
                    .padding(14)
            }
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
    }

    /// 同路线骑友总数。只用于聚合展示规模，不代表任何人的实时位置。
    private var routeRiderCount: Int {
        max(todayRiders ?? 0, routeRiders ?? 0)
    }

    /// 本地派生画像，最多取 300 人用于算分布和挑推荐。
    /// 这里不渲染全部名单：上千人时由后端只返回聚合数据与少量推荐。
    private var routeFullRoster: [RiderProfile] {
        let roster = RiderDirectory.roster(
            routeId: selectedRouteItem?.route.id,
            count: routeRiderCount,
            limit: 300
        )
        return roster.sorted { lhs, rhs in
            let left = RiderRouteStatus.of(lhs).sortOrder
            let right = RiderRouteStatus.of(rhs).sortOrder
            if left != right { return left < right }
            return lhs.displayName < rhs.displayName
        }
    }

    /// 路线卡沿用参考图的结构：顶部一行「圆形图标 + 标题带里程 + 操作」，
    /// 中间是轨迹，底部是同一条线上的实时数据与出发入口。
    private func routeHeroCard(_ item: DepartDraftItem, compact: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 46, height: 46)
                    .background(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(Theme.background))

                VStack(alignment: .leading, spacing: 4) {
                    NavigationLink {
                        RouteDetailView(route: item.route, checkpoints: item.checkpoints)
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.route.name)
                                .font(.system(size: 16.5, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            if item.route.distanceM > 0 {
                                Text(String(format: "%.1f km", Double(item.route.distanceM) / 1_000))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.chevron)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看\(item.route.name)路线详情")

                    Text(heroCompanionText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 6)
                routeHeroControls
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            RouteThumbnailView(
                route: item.route,
                checkpoints: item.checkpoints,
                reservesTextArea: false,
                reservesBottomArea: false
            )
            .frame(height: compact ? 112 : 148)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            routePulseRow
                .padding(.horizontal, 4)
                .background(Theme.background)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.top, 12)

            if !isRideActive {
                routeJoinButton(item)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 12)
            } else {
                Color.clear.frame(height: 12)
            }
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
    }

    private func routeJoinButton(_ item: DepartDraftItem) -> some View {
        let joined = draft.item(for: item.route.id) != nil
        return Button {
            Haptics.selection()
            if !joined {
                draft.add(route: item.route, checkpoints: item.checkpoints)
            }
            NotificationCenter.default.post(name: .switchToDepartTab, object: nil)
        } label: {
            HStack(spacing: 6) {
                Text(joined ? "已加入出发页，去看看" : "加入出发页")
                Spacer(minLength: 8)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .bold))
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(joined ? Theme.textPrimary : Color.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(joined ? Theme.background : Color.black)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(SolidPressStyle())
        .accessibilityHint("把这条路线带到出发页")
    }

    @ViewBuilder
    private var routeHeroControls: some View {
        if isRideActive {
            Button {
                Haptics.selection()
                NotificationCenter.default.post(name: .switchToDepartTab, object: nil)
            } label: {
                HStack(spacing: 4) {
                    Text(activeSession?.phase == "paused" ? "继续骑行" : "返回骑行")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .bold))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(Theme.background))
                .overlay(Capsule().stroke(Theme.cardStroke, lineWidth: 1))
            }
            .buttonStyle(SolidPressStyle())
            .accessibilityHint("回到出发页的骑行卡片")
        } else if routeChoices.count > 1 {
            Menu {
                ForEach(routeChoices) { choice in
                    Button {
                        selectedRouteId = choice.route.id
                        routeRiders = nil
                        destinationRiders = nil
                        todayRiders = nil
                        routeStatsLoading = true
                        Task { await loadRouteStats() }
                    } label: {
                        if choice.route.id == selectedRouteItem?.route.id {
                            Label(choice.route.name, systemImage: "checkmark")
                        } else {
                            Text(choice.route.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("切换路线")
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(Theme.background))
                .overlay(Capsule().stroke(Theme.cardStroke, lineWidth: 1))
            }
            .tint(.white)
        }
    }

    private func heroRouteMeta(_ route: Route) -> String {
        var parts: [String] = []
        if route.distanceM > 0 {
            parts.append(String(format: "%.1f km", Double(route.distanceM) / 1_000))
        }
        if let minutes = route.durationMin, minutes > 0 {
            parts.append(RideDurationText.inline(minutes: minutes))
        }
        if route.elevationM > 0 {
            parts.append("爬升 \(route.elevationM) m")
        }
        return parts.isEmpty ? "自由骑行" : parts.joined(separator: "  ")
    }

    private var heroCompanionText: String {
        if let todayRiders, todayRiders > 0 {
            return "今天已有 \(todayRiders) 位骑友来过"
        }
        if let routeRiders, routeRiders > 0 {
            return "\(routeRiders) 位骑友正在这条线"
        }
        return "今天还没人骑，做第一个"
    }

    /// 三个聚合数字收在同一条细带里：正在骑、同终点、预计抵达。
    /// 失败时整条带换成可重试的一行，避免三个「—」看起来像页面坏了。
    @ViewBuilder
    private var routePulseRow: some View {
        if routeStatsFailed && routeRiders == nil && destinationRiders == nil {
            Button {
                Task { await loadRouteStats() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                    Text("同路线人数暂时无法更新")
                        .font(.system(size: 12))
                    Spacer(minLength: 8)
                    Text("重试")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
        } else {
            HStack(spacing: 0) {
                pulseMetric(
                    value: routeRiders.map(String.init),
                    title: "正在这条线",
                    loading: routeStatsLoading
                )
                pulseDivider
                pulseMetric(
                    value: destinationRiders.map(String.init),
                    title: "近 2 小时同终点",
                    loading: routeStatsLoading
                )
                pulseDivider
                pulseMetric(
                    value: estimatedArrivalText,
                    title: "预计抵达",
                    loading: false
                )
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 4)
        }
    }

    private var pulseDivider: some View {
        Rectangle()
            .fill(Theme.hairlineStrong)
            .frame(width: 1, height: 26)
    }

    private func pulseMetric(value: String?, title: String, loading: Bool) -> some View {
        VStack(spacing: 3) {
            Group {
                if loading && value == nil {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Text(value ?? "—")
                        .font(NumericType.display(16))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.62)
                }
            }
            .frame(height: 20)

            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }

    /// 这条线上可能有成百上千人，名单本身没有浏览价值。
    /// 只给「规模 + 分布 + 系统挑出来的 3 个人」，需要时换一批；
    /// 既不逼用户翻完，也不提供找人、私信入口。
    private func riderSquadContent(_ roster: [RiderProfile]) -> some View {
        let riding = riderStatusCount(.riding, in: roster)
        let finished = riderStatusCount(.finished, in: roster)
        let planned = max(routeRiderCount - riding - finished, 0)
        let picks = riderPicks(from: roster)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("这条线上的骑友")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("\(routeRiderCount)")
                    .font(NumericType.display(13))
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: 8)
                Button {
                    Haptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        riderBatch += 1
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 9, weight: .semibold))
                        Text("换一批")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("换一组推荐骑友")
            }

            riderStatusBar(riding: riding, finished: finished, planned: planned)

            VStack(spacing: 0) {
                ForEach(Array(picks.enumerated()), id: \.element.id) { index, rider in
                    Button {
                        Haptics.selection()
                        selectedRider = rider
                    } label: {
                        riderPickRow(rider)
                    }
                    .buttonStyle(.plain)

                    if index < picks.count - 1 {
                        Rectangle()
                            .fill(Theme.cardStroke.opacity(0.6))
                            .frame(height: 1)
                            .padding(.leading, 61)
                    }
                }
            }

            Text("按骑行状态挑选，每次 3 位")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 2)
        }
    }

    /// 只给比例不给名单：一眼判断这条线此刻值不值得出发。
    private func riderStatusBar(riding: Int, finished: Int, planned: Int) -> some View {
        let total = max(riding + finished + planned, 1)
        return VStack(alignment: .leading, spacing: 7) {
            GeometryReader { proxy in
                let usable = max(proxy.size.width - 4, 12)
                HStack(spacing: 2) {
                    if riding > 0 {
                        Capsule()
                            .fill(Theme.success)
                            .frame(width: max(usable * CGFloat(riding) / CGFloat(total), 3))
                    }
                    if finished > 0 {
                        Capsule()
                            .fill(Theme.success.opacity(0.42))
                            .frame(width: max(usable * CGFloat(finished) / CGFloat(total), 3))
                    }
                    if planned > 0 {
                        Capsule()
                            .fill(Color(red: 0.82, green: 0.76, blue: 0.62))
                            .frame(width: max(usable * CGFloat(planned) / CGFloat(total), 3))
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 14) {
                riderLegend(color: Theme.success, title: "在骑", count: riding)
                riderLegend(color: Theme.success.opacity(0.42), title: "刚骑完", count: finished)
                riderLegend(
                    color: Color(red: 0.82, green: 0.76, blue: 0.62),
                    title: "计划中",
                    count: planned
                )
            }
        }
    }

    private func riderLegend(color: Color, title: String, count: Int) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text("\(title) \(count)")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func riderPickRow(_ rider: RiderProfile) -> some View {
        let state = RiderRouteStatus.of(rider)
        let subtitle = rider.style.title == rider.vehicleType
            ? rider.style.title
            : "\(rider.style.title)  \(rider.vehicleType)"
        return HStack(spacing: 11) {
            RiderAvatarView(profile: rider, size: 38)
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(state.dot)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .offset(x: 1, y: 1)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(rider.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(state.shortTitle)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(state.accent)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(state.accent.opacity(0.09)))

            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Theme.chevron)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(rider.displayName)，\(state.title)，查看匿名主页")
    }

    /// 推荐池固定在 12 人：在骑 6 位、刚骑完 3 位、计划中 3 位。
    /// 前两批先看在骑的人，继续换会自然过渡到刚骑完和计划中；
    /// 既不把「翻名单」重新变成任务，也不会让换一批永远只在同一状态里打转。
    private func riderPicks(from roster: [RiderProfile]) -> [RiderProfile] {
        func take(_ status: RiderRouteStatus, _ limit: Int) -> [RiderProfile] {
            Array(roster.filter { RiderRouteStatus.of($0) == status }.prefix(limit))
        }
        let pool = take(.riding, 6) + take(.finished, 3) + take(.planned, 3)
        guard pool.count > 3 else { return pool }
        let size = 3
        let start = (riderBatch * size) % pool.count
        return (0..<size).map { pool[(start + $0) % pool.count] }
    }

    /// 人数可能上千，本地画像只抽样到前 300 人。
    /// 这里按抽样比例换算，保证三类人数加起来与总数一致。
    private func riderStatusCount(_ status: RiderRouteStatus, in roster: [RiderProfile]) -> Int {
        guard !roster.isEmpty else { return 0 }
        let matched = roster.reduce(0) { $0 + (RiderRouteStatus.of($1) == status ? 1 : 0) }
        let total = max(routeRiderCount, roster.count)
        guard total > roster.count else { return matched }
        return Int((Double(matched) / Double(roster.count) * Double(total)).rounded())
    }

    private var privacyFootnote: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "lock.fill")
                .font(.system(size: 8, weight: .semibold))
                .padding(.top, 2)
            Text("只展示匿名化名与路线关系，不显示精确距离、实时坐标与联系方式")
                .font(.system(size: 10.5))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .foregroundStyle(Theme.textTertiary)
    }

    private struct RouteFact: Identifiable {
        let id: String
        let title: String
        let value: String
    }

    /// 出发前最需要快速判断的三个维度：多远、要爬多少、大概骑多久。
    /// 自由骑行没有这些数据就不渲染整行。
    private func routeFacts(_ route: Route) -> [RouteFact] {
        var facts: [RouteFact] = []
        if route.distanceM > 0 {
            let distance = Double(route.distanceM)
            facts.append(RouteFact(
                id: "distance",
                title: "路线里程",
                value: distance >= 1_000
                    ? String(format: "%.1f km", distance / 1_000)
                    : "\(route.distanceM) m"
            ))
        }
        if route.elevationM > 0 {
            facts.append(RouteFact(id: "elevation", title: "累计爬升", value: "\(route.elevationM) m"))
        }
        if let minutes = route.durationMin, minutes > 0 {
            facts.append(RouteFact(
                id: "duration",
                title: "预计用时",
                value: RideDurationText.inline(minutes: minutes)
            ))
        }
        return facts
    }

    private func routeFactRow(_ route: Route) -> some View {
        let facts = routeFacts(route)
        return HStack(spacing: 0) {
            ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                if index > 0 {
                    Rectangle()
                        .fill(Theme.separator)
                        .frame(width: 1, height: 28)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(fact.title)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Text(fact.value)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, index == 0 ? 11 : 9)
                .padding(.trailing, index == facts.count - 1 ? 11 : 0)
            }
        }
        .padding(.vertical, 10)
        .background(Theme.lightField)
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// 给「今天热不热」补一个可执行判断：现在出发大概几点到。
    /// 骑行中按真实均速和剩余里程算；出发前按路线预计巡航速度算。
    private var estimatedArrivalText: String? {
        guard let route = selectedRouteItem?.route, route.distanceM > 0 else { return nil }

        let remainingMeters: Double
        let riddenMeters: Double
        let rideSeconds: Int
        if isRideActive,
           let session = activeSession,
           session.route.id == route.id {
            let covered = min(max(session.distanceM, 0), Double(route.distanceM))
            remainingMeters = max(Double(route.distanceM) - covered, 0)
            riddenMeters = session.distanceM
            rideSeconds = session.durationS
        } else {
            remainingMeters = Double(route.distanceM)
            riddenMeters = 0
            rideSeconds = 0
        }
        guard remainingMeters > 1 else { return "已到达" }

        let secondsLeft = RideETAModel.remainingSeconds(
            remainingMeters: remainingMeters,
            riddenMeters: riddenMeters,
            rideSeconds: rideSeconds,
            route: route
        )
        guard secondsLeft.isFinite, secondsLeft > 0 else { return nil }

        let arrival = Date().addingTimeInterval(secondsLeft)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: Date()),
            to: calendar.startOfDay(for: arrival)
        ).day ?? 0
        let time = formatter.string(from: arrival)
        switch days {
        case 0: return time
        case 1: return "次日 \(time)"
        default: return "\(days) 天后 \(time)"
        }
    }

    /// 把人数与热度收敛成一句建议，避免用户盯着数字自己猜。
    /// 文案只引用匿名聚合结果和本次骑行状态，不涉及任何骑手身份。
    private var routeSuggestion: String {
        if isRideActive {
            return "保持车距，弯道提前减速；对向会车时切近光"
        }
        if let todayRiders, todayRiders == 0 {
            return "这条线今天还没人骑，适合安静跑山"
        }
        if let routeRiders, routeRiders >= 3 {
            return "现在出发，路上大概率能遇到同路线骑友"
        }
        if let todayRiders, todayRiders > 0 {
            return "今天已有人骑过，此刻出发路上更清静"
        }
        return "出发前留意天气与路况，结伴骑行更安心"
    }

    private func routeMetric(value: Int?, label: String, loading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if loading && value == nil {
                    ProgressView()
                        .controlSize(.small)
                        .frame(height: 24)
                } else {
                    Text(value.map(String.init) ?? "—")
                        .font(NumericType.display(22))
                        .foregroundStyle(Theme.textPrimary)
                }
                Text("人")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 统计范围下面从「设置卡」换成「关注与点赞」列表：
    /// 相遇回顾里点过关注或点赞的人会沉淀在这里，可以点进匿名主页。
    /// 隐私开关与会车提醒没有消失，收进右上角的「匿名设置」。
    private var reactionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("关注与点赞")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)

                if !reactionEntries.isEmpty {
                    Text("\(reactionEntries.count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }

                Spacer(minLength: 8)

                Button {
                    Haptics.selection()
                    anonymousSettingsOpen = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 11, weight: .semibold))
                        Text("匿名设置")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .fill(Theme.bandBackground)
                    )
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("参与附近汇总、对向提醒与我的匿名主页")
            }
            .padding(.horizontal, 2)

            if !reactionEntries.isEmpty {
                reactionFilterBar()
            }

            if filteredReactions.isEmpty {
                reactionEmptyCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(filteredReactions) { entry in
                        reactionRow(entry)
                    }
                }
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .stroke(Theme.cardStroke, lineWidth: 1)
                }
            }
        }
    }

    private func reactionFilterBar(bordered: Bool = true) -> some View {
        HStack(spacing: bordered ? 0 : 8) {
            ForEach(ReactionFilter.allCases) { filter in
                let selected = reactionFilter == filter
                Button {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                        reactionFilter = filter
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(filter.title)
                        Text("\(reactionCount(for: filter))")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(selected ? Theme.textSecondary : Theme.textTertiary)
                    }
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Theme.textPrimary : Theme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .fill(bordered ? Color.white : Theme.bandBackground)
                                .overlay {
                                    if bordered {
                                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                            .stroke(Theme.cardStroke, lineWidth: 1)
                                    }
                                }
                        }
                    }
                    .frame(height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(filter.title) \(reactionCount(for: filter)) 人")
            }
        }
        .padding(.horizontal, bordered ? 4 : 0)
        .background {
            if bordered {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Theme.bandBackground)
            }
        }
        .overlay {
            if bordered {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
        }
    }

    private func reactionRow(_ entry: RiderReactionEntry, bordered: Bool = true) -> some View {
        ZStack(alignment: .trailing) {
            Button {
                Haptics.selection()
                selectedRider = entry.profile
            } label: {
                HStack(spacing: 12) {
                    RiderAvatarView(profile: entry.profile, size: 44)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.profile.displayName)
                            .font(.system(size: 15.5, weight: .semibold))
                            .tracking(-0.15)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(entry.subtitle)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .padding(.trailing, 96)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("查看 \(entry.profile.displayName) 的匿名主页")

            reactionRowAction(entry, bordered: bordered)
                .padding(.trailing, 16)
        }
        .frame(minHeight: 72)
        .contextMenu {
            if entry.followedAt != nil {
                Button {
                    removeReaction(entry.profile, kind: .followed)
                } label: {
                    Label("取消关注", systemImage: "person.badge.minus")
                }
            }
            if entry.likedAt != nil {
                Button(role: .destructive) {
                    removeReaction(entry.profile, kind: .liked)
                } label: {
                    Label("取消点赞", systemImage: "heart.slash")
                }
            }
        }
    }

    /// Base list item：右侧固定 80pt 控制列，状态 11pt、动作 36pt 高，
    /// 但点击区域至少 48pt。关注与点赞同时存在时只显示「已关注」。
    private func reactionRowAction(_ entry: RiderReactionEntry, bordered: Bool = true) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if entry.followedAt != nil {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.successText)
                    Text("已关注")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }

                Button {
                    removeReaction(entry.profile, kind: .followed)
                } label: {
                    Text("取消关注")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 80, height: 32)
                        .background {
                            if bordered {
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .fill(Theme.bandBackground)
                            }
                        }
                        .frame(height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消关注 \(entry.profile.displayName)")
            } else {
                HStack(spacing: 3) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Color(red: 0.84, green: 0.30, blue: 0.34))
                    Text("已点赞")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }

                Button {
                    beginFollow(entry.profile)
                } label: {
                    Text("关注")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 80, height: 32)
                        .background {
                            if bordered {
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .fill(Theme.bandBackground)
                            }
                        }
                        .overlay {
                            if bordered {
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .stroke(Theme.cardStroke, lineWidth: 1)
                            }
                        }
                        .frame(height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关注 \(entry.profile.displayName)")
            }
        }
        .frame(width: 80, alignment: .trailing)
    }

    private func reactionEmptyCard(bordered: Bool = true) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "person.2")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
            Text(reactionEntries.isEmpty ? "还没有关注或点赞的骑友" : "这个筛选下还没有骑友")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(reactionEntries.isEmpty
                 ? "在骑行结束后的相遇回顾里，点关注或点赞会出现在这里"
                 : "切换到「全部」看看其他骑友")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 28)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay {
            if bordered {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
        }
    }

    /// 隐私开关和匿名主页入口收进这里，列表本身只做「人」的事。
    private var anonymousSettingsSheet: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("只影响附近人数的匿名汇总与个人主页，不会公开坐标、出发地或联系方式。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineSpacing(2)

                    VStack(spacing: 0) {
                        visibilityRow
                        Rectangle()
                            .fill(Theme.separator)
                            .frame(height: 1)
                            .padding(.leading, 70)
                        safetyRow
                        Rectangle()
                            .fill(Theme.separator)
                            .frame(height: 1)
                            .padding(.leading, 70)
                        myProfileRow
                    }
                    .wellwayBandCard()
                }
                .padding(20)
            }
            .background(Color.white)
            .navigationTitle("匿名与隐私")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { anonymousSettingsOpen = false }
                        .foregroundStyle(Theme.textPrimary)
                }
            }
        }
    }

    /// 自己的匿名主页入口：只编辑标签与预设头像，统计值来自本机骑行记录。
    private var myProfileRow: some View {
        NavigationLink {
            RiderProfileView(profile: RiderProfileStore.shared.me, isSelf: true)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 42, height: 42)
                    .background(Theme.lightField)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("我的匿名主页")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("预设头像、化名与汇总骑行画像")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.chevron)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    /// 附近汇总必须是一个用户能自己关掉的东西，而且关掉后要真的从统计里消失。
    private var visibilityRow: some View {
        HStack(spacing: 12) {
            Image(systemName: nearbyShareEnabled ? "eye.fill" : "eye.slash.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(nearbyShareEnabled ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 42, height: 42)
                .background(Theme.lightField)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(nearbyShareEnabled ? "已参与附近汇总" : "已隐身")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(nearbyShareEnabled
                     ? (isRideActive ? "本次骑行已匿名计入人数" : "骑行中将匿名计入人数")
                     : "关闭后不会出现在附近人数里")
                    .font(.system(size: 12))
                    .foregroundStyle(nearbyShareSaving ? Theme.textTertiary : Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: nearbyShareBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Theme.textPrimary)
                .disabled(!nearbyShareLoaded || nearbyShareSaving)
                .accessibilityLabel("参与附近匿名汇总")
                .accessibilityHint("仅在骑行中生效，不展示身份、坐标和距离")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private var nearbyShareBinding: Binding<Bool> {
        Binding(get: { nearbyShareEnabled }, set: { newValue in
            guard nearbyShareLoaded, !nearbyShareSaving, newValue != nearbyShareEnabled else { return }
            Haptics.selection()
            let previous = nearbyShareEnabled
            nearbyShareEnabled = newValue
            nearbyShareSaving = true
            Task {
                let saved = await auth.updateNearbyShareEnabled(newValue)
                nearbyShareSaving = false
                if !saved {
                    nearbyShareEnabled = previous
                }
            }
        })
    }

    private func loadVisibility() async {
        if let enabled = await auth.loadNearbyShareEnabled() {
            nearbyShareEnabled = enabled
        }
        nearbyShareLoaded = true
    }

    /// 提醒开关仍归设置页所有，这里只给一条路上真正会用到会车建议，
    /// 并让用户一眼看到当前提醒状态。
    private var safetyRow: some View {
        NavigationLink {
            SettingsView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "light.beacon.max.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 42, height: 42)
                    .background(Theme.lightField)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("对向会车提醒")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("弯道提前减速，夜间会车切近光")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(notifySameway ? "已开启" : "未开启")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(notifySameway ? Theme.success : Theme.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.chevron)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("前往设置调整对向提醒")
    }

    private func directionBar(_ counts: RiderNearbyCounts) -> some View {
        let oncoming = counts.oncoming ?? 0
        let behind = counts.behindSameDirection ?? 0
        let unknown = counts.unknownDirection
        return GeometryReader { proxy in
            let total = max(1, oncoming + behind + unknown)
            let gap: CGFloat = 2
            let available = max(0, proxy.size.width - gap * 2)
            HStack(spacing: gap) {
                if oncoming > 0 {
                    Capsule()
                        .fill(Theme.success)
                        .frame(width: available * CGFloat(oncoming) / CGFloat(total))
                }
                if behind > 0 {
                    Capsule()
                        .fill(Theme.textPrimary.opacity(0.22))
                        .frame(width: available * CGFloat(behind) / CGFloat(total))
                }
                if unknown > 0 {
                    Capsule()
                        .fill(Theme.separator)
                        .frame(width: available * CGFloat(unknown) / CGFloat(total))
                }
            }
        }
        .frame(height: 5)
    }

    /// 数值下方带一个与方向条同色的圆点：没有图例时，绿/灰各自代表哪个方向
    /// 只能靠猜；颜色一旦写进图表，就必须在文字侧说明它是什么。
    private func directionMetric(_ value: Int?, label: String, dot: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value.map(String.init) ?? "—")
                .font(NumericType.display(20))
                .foregroundStyle(Theme.textPrimary)
            // 色点放在文字后面：放在前面会把 12pt 标签整体右移 12pt，
            // 和上方的 24pt 数字左边缘对不齐。
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                Circle()
                    .fill(dot)
                    .frame(width: 6, height: 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Theme.separator)
            .frame(width: 1, height: 38)
            .padding(.horizontal, 18)
    }

    /// 空态右上角的更新时间。
    private var scopeLine: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 8)
            Text(updatedText)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    /// 还没有骑行记录时的空态：这一页现在只讲骑完之后，
    /// 没记录就给出一个「去哪儿骑」的出口，而不是附近人数的解释。
    private var rideRecordEmptyState: some View {
        VStack(spacing: 20) {
            DesignEmptyState(
                icon: "figure.outdoor.cycle",
                title: "还没有骑行记录",
                message: "结束一次骑行后，这里会记录\n路线、里程和途中遇到的人"
            )
            emptyActionButton("去找一条路线") {
                NotificationCenter.default.post(name: .switchToRoutesTab, object: nil)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            DesignEmptyState(
                // 定位相关的问题用定位图标：⇄ 表达的是「对向」这个概念，
                // 放在「定位权限未开启」上只会让人先愣一下。
                icon: locationDenied || locationUnavailable ? "location.slash" : "arrow.left.arrow.right",
                title: locationDenied
                    ? "定位权限未开启"
                    : (locationUnavailable ? "暂时无法获取位置" : "附近暂无骑手"),
                message: locationDenied
                    ? "开启定位权限后，这里会显示\n附近匿名骑手的数量"
                    : (locationUnavailable
                        ? "请到开阔处或稍后重试。\n定位恢复后会自动刷新。"
                        : "开始骑行并保持定位，这里只显示匿名汇总数量")
            )

            if locationDenied {
                emptyActionButton("去设置开启定位") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    openURL(url)
                }
            } else if locationUnavailable {
                emptyActionButton("重新获取") {
                    Task { await load() }
                }
            } else {
                emptyActionButton("去找一条路线") {
                    NotificationCenter.default.post(name: .switchToRoutesTab, object: nil)
                }
            }
        }
        // 外层滚动容器已统一加 20pt 边距，这里不能再叠一层，
        // 否则定位失败空态会比统计范围、地图多缩进 24pt。
    }

    /// 三个空态（无骑手 / 定位关闭 / 定位失败）共用同一个主按钮样式，
    /// 分散成三份后任何一次改高度都会漏掉其中两处。
    /// 与全站空态主行动同一档：16pt / 52pt / 通栏，不用 200×46 的小黑块。
    private func emptyActionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        }
        .buttonStyle(SolidPressStyle())
    }

    private var disclaimer: some View {
        Text("位置统计存在 GPS 延迟与定位误差，骑手数量仅作参考。\n不可作为道路会车、避险判断依据。")
            .font(.system(size: 12))
            .foregroundStyle(Theme.textSecondary)
            .lineSpacing(2)
            .padding(.horizontal, 2)
    }

    private var updatedText: String {
        let minutes = Int(Date().timeIntervalSince(lastUpdated) / 60)
        if minutes < 1 { return "刚刚更新" }
        return "\(minutes) 分钟前更新"
    }

    /// 骑行中优先跟随本次路线；未骑行时使用出发页最近添加的路线。
    /// 本次路线可能不在路线池里，所以临时补到选项首位。
    private var routeChoices: [DepartDraftItem] {
        var choices = draft.items
        if isRideActive,
           let session = activeSession,
           !choices.contains(where: { $0.route.id == session.route.id }) {
            choices.insert(
                DepartDraftItem(route: session.route, checkpoints: session.checkpoints),
                at: 0
            )
        }
        return choices
    }

    private var selectedRouteItem: DepartDraftItem? {
        if let selectedRouteId,
           let selected = routeChoices.first(where: { $0.route.id == selectedRouteId }) {
            return selected
        }
        return routeChoices.first
    }

    private func refreshRouteSelection() {
        if isRideActive, let session = activeSession {
            selectedRouteId = session.route.id
            return
        }
        if let selectedRouteId,
           draft.items.contains(where: { $0.route.id == selectedRouteId }) {
            return
        }
        selectedRouteId = draft.items.first?.route.id
    }

    private func loadRouteStats() async {
        guard let item = selectedRouteItem else {
            routeRiders = nil
            destinationRiders = nil
            todayRiders = nil
            routeStatsLoading = false
            routeStatsFailed = false
            return
        }

        let routeId = item.route.id
        routeStatsLoading = routeRiders == nil && destinationRiders == nil
        routeStatsFailed = false

        let onRoute = await TripService.ridersOnRoute(auth.client, routeId: routeId)
        guard !Task.isCancelled, selectedRouteItem?.route.id == routeId else { return }

        var toDestination: Int?
        if let destination = item.checkpoints.sorted(by: { $0.seq < $1.seq }).last,
           let lat = destination.lat,
           let lon = destination.lng {
            toDestination = await TripService.riderCountToDest(
                auth.client,
                destLat: lat,
                destLon: lon
            )?.count
        }
        guard !Task.isCancelled, selectedRouteItem?.route.id == routeId else { return }

        let today = await TripService.ridersTodayOnRoute(auth.client, routeId: routeId)
        guard !Task.isCancelled, selectedRouteItem?.route.id == routeId else { return }

        routeRiders = onRoute
        destinationRiders = toDestination
        todayRiders = today
        routeStatsFailed = onRoute == nil && toDestination == nil
        routeStatsLoading = false
    }

    private func load() async {
        refreshRideState()
        refreshRouteSelection()
        isLoading = counts == nil
        loadFailed = false
        lastUpdated = Date()
        defer {
            isLoading = false
            hasLoadedOnce = true
        }

        let status = CLLocationManager().authorizationStatus
        locationDenied = status == .denied || status == .restricted
        guard let location = await locationFetcher.fetchLocation() else {
            locationUnavailable = true
            currentCoordinate = nil
            counts = nil
            await loadRouteStats()
            return
        }
        locationDenied = false
        locationUnavailable = false
        currentCoordinate = location.coordinate
        // 地名只用于告诉用户「统计的是哪一片区域」，反查失败就不显示，
        // 且不能阻塞人数请求。
        let course = location.course >= 0 ? location.course : nil
        let result = await TripService.ridersNearby(
            auth.client,
            lat: location.coordinate.latitude,
            lon: location.coordinate.longitude,
            bearing: course,
            radiusM: nearbyRadiusM
        )
        counts = result
        loadFailed = result == nil
        lastUpdated = Date()
        await loadRouteStats()
    }

    /// 首屏只拉一次；从后台回前台或下拉刷新时强制重取，
    /// 这样刚骑完的一次记录能立刻出现在入口卡里。
    private func loadLatestEncounter(force: Bool = false) async {
        if !force, hasLoadedEncounter { return }
        #if DEBUG
        // 调试入口（-teamlatest）：不依赖云端骑行记录，检查沉浸地图与折叠列表。
        if LaunchArguments.all.contains("-teamlatest") {
            recentEncounters = demoEncounterRides()
            hasLoadedEncounter = true
            return
        }
        #endif
        guard let userId = auth.user?.id else { return }
        encounterLoading = true
        defer {
            encounterLoading = false
            hasLoadedEncounter = true
        }
        let loaded = await RideEncounterHistoryLoader.recent(
            client: auth.client,
            userId: userId,
            limit: 6
        )
        // 强制刷新失败（离线 / 刚结束还没同步完）时保留已有列表，避免闪空。
        guard !loaded.isEmpty else { return }
        recentEncounters = loaded

        let moments = loaded
            .prefix(3)
            .flatMap { RideEncounterFactory.moments(route: $0.route, summary: $0.summary) }
        if !moments.isEmpty {
            EncounterReactionStore.backfill(from: moments)
        }
        refreshReactions()
    }

    #if DEBUG
    /// -teamlatest 演示数据：一条带完整轨迹的最近骑行，加两条更早记录，
    /// 用来核对消息列表的缩略图、标题、时间和展开态。
    private func demoEncounterRides() -> [LatestEncounterRide] {
        func makeTrack(offset: Double) -> [CLLocationCoordinate2D] {
            // 香山 → 颐和园一线的手工航点，用来检查地图底图上的
            // 线宽、起终点标记和留白比例。
            let waypoints: [(Double, Double)] = [
                (39.9960, 116.1900), (39.9930, 116.1995),
                (39.9894, 116.2068), (39.9862, 116.2142),
                (39.9838, 116.2232), (39.9802, 116.2312),
                (39.9772, 116.2402), (39.9758, 116.2492),
                (39.9722, 116.2572), (39.9682, 116.2654),
                (39.9638, 116.2726), (39.9598, 116.2786)
            ]
            var points: [CLLocationCoordinate2D] = []
            for index in 0..<(waypoints.count - 1) {
                let a = waypoints[index]
                let b = waypoints[index + 1]
                for step in 0..<6 {
                    let t = Double(step) / 6
                    points.append(
                        CLLocationCoordinate2D(
                            latitude: a.0 + (b.0 - a.0) * t + offset
                                + sin(Double(points.count) * 0.9) * 0.00035,
                            longitude: a.1 + (b.1 - a.1) * t + offset * 1.4
                        )
                    )
                }
            }
            if let last = waypoints.last {
                points.append(
                    CLLocationCoordinate2D(latitude: last.0 + offset, longitude: last.1 + offset * 1.4)
                )
            }
            return points
        }

        func makeRide(
            routeId: Int,
            name: String,
            start: String,
            end: String,
            distanceM: Int,
            durationS: Int,
            elevationM: Int,
            daysAgo: Int,
            offset: Double
        ) -> LatestEncounterRide {
            let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
            let formatter = ISO8601DateFormatter()
            let record = RideRecord(
                id: UUID(),
                userId: UUID(),
                routeId: routeId,
                vehicleId: nil,
                name: name,
                startedAt: formatter.string(from: date),
                endedAt: formatter.string(from: date.addingTimeInterval(Double(durationS))),
                distanceM: distanceM,
                durationS: durationS,
                avgSpeedKmh: Double(distanceM) / 1_000 / (Double(durationS) / 3_600),
                maxSpeedKmh: 86,
                elevationGainM: elevationM,
                status: "completed"
            )
            return LatestEncounterRide(
                id: record.id,
                route: Route(
                    id: routeId,
                    name: name,
                    startName: start,
                    endName: end,
                    distanceM: distanceM,
                    elevationM: elevationM,
                    durationMin: durationS / 60,
                    mapUrl: nil,
                    coverImageUrl: nil,
                    province: "北京",
                    city: "北京"
                ),
                summary: RideSummary(
                    record: record,
                    checkedCheckpointIds: [],
                    awardedBadge: nil,
                    allCheckpointsDone: false,
                    track: makeTrack(offset: offset)
                )
            )
        }

        return [
            makeRide(
                routeId: 901, name: "南雁路", start: "苹果园", end: "南雁路",
                distanceM: 25_100, durationS: 5_040, elevationM: 523,
                daysAgo: 0, offset: 0
            ),
            makeRide(
                routeId: 902, name: "妙峰山路", start: "北安河", end: "妙峰山",
                distanceM: 18_400, durationS: 3_900, elevationM: 812,
                daysAgo: 3, offset: 0.012
            ),
            makeRide(
                routeId: 903, name: "潭柘寺环线", start: "石门营", end: "潭柘寺",
                distanceM: 32_600, durationS: 6_300, elevationM: 640,
                daysAgo: 9, offset: -0.009
            )
        ]
    }
    #endif

    /// 关注/点赞记录在回顾页写入，本页只负责读出来聚合成一份名单。
    private func refreshReactions() {
        #if DEBUG
        if LaunchArguments.all.contains("-teamreactions") {
            seedDebugReactionsIfNeeded()
        }
        #endif
        let followed = EncounterReactionStore.loadRecords(.followed)
        let liked = EncounterReactionStore.loadRecords(.liked)
        var byId: [String: RiderReactionEntry] = [:]
        for record in followed {
            byId[record.profile.id] = RiderReactionEntry(
                profile: record.profile,
                followedAt: record.savedAt,
                likedAt: nil
            )
        }
        for record in liked {
            if var entry = byId[record.profile.id] {
                entry.likedAt = record.savedAt
                byId[record.profile.id] = entry
            } else {
                byId[record.profile.id] = RiderReactionEntry(
                    profile: record.profile,
                    followedAt: nil,
                    likedAt: record.savedAt
                )
            }
        }
        reactionEntries = byId.values.sorted { $0.latestAt > $1.latestAt }
        if reactionFilter != .all, filteredReactions.isEmpty {
            reactionFilter = .all
        }
    }

    private func refreshGreetings() {
#if DEBUG
        // 调试入口（-teamgreetings）：只写入一次固定的演示数据。
        // 先清空旧数据，避免每次启动都把同一批人重新插入，越积越多。
        let seedKey = "wellway.debug.teamgreetingsSeeded"
        if LaunchArguments.all.contains("-teamgreetings"),
           !UserDefaults.standard.bool(forKey: seedKey) {
            UserDefaults.standard.set(true, forKey: seedKey)
            RiderGreetingStore.reset()
            let rides = demoEncounterRides()
            let moments = rides
                .prefix(2)
                .flatMap { RideEncounterFactory.moments(route: $0.route, summary: $0.summary) }
            for moment in moments.prefix(5) {
                RiderGreetingStore.set(moment.profile, isOn: true)
            }
        }
#endif
        greetings = RiderGreetingStore.load()
    }

    private var filteredReactions: [RiderReactionEntry] {
        switch reactionFilter {
        case .all: return reactionEntries
        case .following: return reactionEntries.filter { $0.followedAt != nil }
        case .liked: return reactionEntries.filter { $0.likedAt != nil }
        }
    }

    private func reactionCount(for filter: ReactionFilter) -> Int {
        switch filter {
        case .all: return reactionEntries.count
        case .following: return reactionEntries.filter { $0.followedAt != nil }.count
        case .liked: return reactionEntries.filter { $0.likedAt != nil }.count
        }
    }

    private func removeReaction(_ profile: RiderProfile, kind: EncounterReactionStore.Kind) {
        Haptics.selection()
        var ids = EncounterReactionStore.load(kind)
        ids.remove(profile.id)
        EncounterReactionStore.save(ids, kind: kind)
        EncounterReactionStore.set(profile, kind: kind, isOn: false)
        withAnimation(.easeOut(duration: 0.16)) {
            refreshReactions()
        }
    }

    /// 点赞行补关注时，和回顾页一样先说明「下次偶遇会有提醒」。
    private func beginFollow(_ profile: RiderProfile) {
        guard !EncounterReactionStore.load(.followed).contains(profile.id) else { return }
        if followReminderDismissed {
            setFollowed(true, for: profile)
        } else {
            followTipOptOut = false
            withAnimation(.easeOut(duration: 0.18)) {
                pendingFollowProfile = profile
            }
        }
    }

    private func setFollowed(_ isOn: Bool, for profile: RiderProfile) {
        var ids = EncounterReactionStore.load(.followed)
        if isOn { ids.insert(profile.id) } else { ids.remove(profile.id) }
        EncounterReactionStore.save(ids, kind: .followed)
        EncounterReactionStore.set(profile, kind: .followed, isOn: isOn)
        withAnimation(.easeOut(duration: 0.16)) {
            refreshReactions()
        }
    }

    private func dismissFollowReminder() {
        withAnimation(.easeOut(duration: 0.16)) {
            pendingFollowProfile = nil
        }
    }

    private func followReminderDialog(_ profile: RiderProfile) -> some View {
        EncounterFollowReminderDialog(
            profile: profile,
            optOut: $followTipOptOut,
            onCancel: dismissFollowReminder
        ) {
            if followTipOptOut { followReminderDismissed = true }
            withAnimation(.easeOut(duration: 0.16)) {
                pendingFollowProfile = nil
            }
            setFollowed(true, for: profile)
        }
    }

    #if DEBUG
    /// 截图/联调用：首次进入把示例数据写进真实存储，
    /// 这样「取消关注」「补关注」在模拟器里也能走完整状态流转。
    private func seedDebugReactionsIfNeeded() {
        let key = "wellway.debug.teamreactionsSeeded"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let roster = RiderDirectory.roster(routeId: 1, count: 5, limit: 5, seedSalt: 11)
        var followed = EncounterReactionStore.load(.followed)
        var liked = EncounterReactionStore.load(.liked)
        for (index, profile) in roster.enumerated() {
            if index < 3 {
                followed.insert(profile.id)
                EncounterReactionStore.set(profile, kind: .followed, isOn: true)
            }
            if index % 2 == 0 {
                liked.insert(profile.id)
                EncounterReactionStore.set(profile, kind: .liked, isOn: true)
            }
        }
        EncounterReactionStore.save(followed, kind: .followed)
        EncounterReactionStore.save(liked, kind: .liked)
    }
    #endif

    /// 「先选一条路线出发」只在真的还没上车时才成立。骑行引擎把进度写进
    /// 本地快照，这里读同一份快照，避免对向页在骑行中把用户当成还没出发。
    private func refreshRideState() {
        guard let session = ActiveRideSessionStore.load() else {
            isRideActive = false
            activeSession = nil
            return
        }
        let fresh = Date().timeIntervalSince(session.updatedAt) < 120
        isRideActive = (session.phase == "riding" || session.phase == "paused") && fresh
        activeSession = isRideActive ? session : nil
    }
}

/// 骑行总结、分享卡等页面复用的真实地图快照。
/// 底图、路线描边和起终点标记都沿用对向页那一套渲染，避免两处显示不一致。
enum RideTrackMapSnapshot {
    static func render(
        track: [CLLocationCoordinate2D],
        size: CGSize,
        showsEndpointLabels: Bool = true,
        layer: WellwayMapLayer = .standard
    ) async -> UIImage? {
        await TeamRidersView.RideMapSnapshot.render(
            track: track,
            size: size,
            people: [],
            showsEndpointLabels: showsEndpointLabels,
            layer: layer
        )
    }
}

/// 同路线骑友的匿名状态。用画像字段稳定派生，刷新时不跳变。
enum RiderRouteStatus: CaseIterable, Identifiable, Hashable {
    case riding, finished, planned

    var id: Self { self }

    /// 列表默认把正在路上的人排在前面，其次是刚骑完、计划中。
    var sortOrder: Int {
        switch self {
        case .riding: return 0
        case .finished: return 1
        case .planned: return 2
        }
    }

    var title: String {
        switch self {
        case .riding: return "正在这条线"
        case .finished: return "刚骑完这条线"
        case .planned: return "稍后计划出发"
        }
    }

    var shortTitle: String {
        switch self {
        case .riding: return "在骑"
        case .finished: return "刚骑完"
        case .planned: return "计划中"
        }
    }

    var accent: Color {
        switch self {
        case .riding: return Theme.successText
        case .finished: return Theme.textSecondary
        case .planned: return Color(red: 0.55, green: 0.40, blue: 0.16)
        }
    }

    var dot: Color {
        switch self {
        case .riding: return Theme.success
        case .finished: return Theme.success.opacity(0.55)
        case .planned: return Color(red: 0.62, green: 0.47, blue: 0.22)
        }
    }

    static func of(_ rider: RiderProfile) -> RiderRouteStatus {
        switch rider.passCount % 3 {
        case 0: return .riding
        case 1: return .finished
        default: return .planned
        }
    }
}


/// 对向页加载骨架：与真实汇总卡同构
private struct RiderCountSkeleton: View {
    private let block = Theme.cardStroke

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Capsule().fill(block).frame(width: 82, height: 12)
                Spacer()
                Capsule().fill(block).frame(width: 64, height: 12)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(block)
                    .frame(width: 72, height: 52)
                VStack(alignment: .leading, spacing: 7) {
                    Capsule().fill(block).frame(width: 64, height: 14)
                    Capsule().fill(block).frame(width: 88, height: 11)
                }
            }
            HStack(spacing: 20) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule().fill(block).frame(width: 42, height: 22)
                        Capsule().fill(block).frame(width: 58, height: 11)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(18)
        .background(Theme.lightField)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

/// 对向页整屏骨架：只画汇总卡时，下方近半屏留白，
/// 地图随后整块弹出，加载态和内容态像两个页面。
/// 这里按真实布局补出「统计范围」两行文字与地图占位。
private struct RiderPageSkeleton: View {
    let compact: Bool
    private let block = Theme.cardStroke

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RiderCountSkeleton()
            Text("正在获取位置，并统计附近骑手…")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 12)
                .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 10) {
                Capsule().fill(block).frame(width: 52, height: 12)
                Capsule().fill(block).frame(width: 168, height: 10)
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Theme.lightField)
                    // 真实地图在常规屏是 280pt、SE 是 140pt；骨架卡比汇总卡略矮，
                    // 这里各加 20pt，让加载态底边与内容态基本对齐。
                    .frame(height: compact ? 160 : 300)
                    .overlay {
                        Image(systemName: "map")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(Theme.dotIdle)
                    }
            }
            .padding(.top, 18)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在获取位置，并统计附近骑手")
    }
}

/// MapKit 的原生图层不响应 clipShape / mask：用页面底色遮住四角，等效出圆角
private struct MapCornerCover: View {
    let cornerRadius: CGFloat

    var body: some View {
        Rectangle()
            .fill(Color.white)
            .mask {
                Rectangle()
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

// MARK: - 本次相遇

/// 回顾页里的方向只负责分组和配色，不参与实时判断，也不会回传服务端。
enum RideEncounterDirection: String, Hashable {
    case same
    case opposite

    var title: String { self == .same ? "同向" : "对向" }
    var color: Color { self == .same ? Theme.success : RideEncounterPalette.opposite }
}

private enum RideEncounterPalette {
    static let opposite = Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255)
    static let map = Color(red: 0xEC / 255, green: 0xEF / 255, blue: 0xF3 / 255)
    static let stroke = Color(red: 0xE8 / 255, green: 0xEB / 255, blue: 0xF0 / 255)
}

/// 一次回顾里的一个相遇点。
/// 只有化名、方向、路线位置和同路时长，没有任何坐标、出发地或联系方式。
struct RideEncounterMoment: Identifiable, Hashable {
    let id: String
    let profile: RiderProfile
    let direction: RideEncounterDirection
    /// 0...1 的路线进度；只用于在本页轴上定位，不写库。
    let anchor: Double
    let minutesIntoRide: Int
    let passIndex: Int
    let feature: String
    let overlapMinutes: Int
}

private struct RideEncounterCluster: Identifiable {
    let id: String
    let direction: RideEncounterDirection
    let anchor: Double
    let moments: [RideEncounterMoment]
}

enum RideEncounterFactory {
    /// 完成骑行后，依据本次里程、时长与路线稳定派生一组匿名相遇。
    /// 同一条路线、相近里程每次进入看到的是同一批人，不会刷新就换一批。
    static func moments(route: Route, summary: RideSummary) -> [RideEncounterMoment] {
        let distanceM = summary.record?.distanceM ?? route.distanceM
        let durationS = durationSeconds(route: route, summary: summary)
        return moments(
            routeId: route.id,
            rideId: summary.record?.id,
            distanceM: distanceM,
            durationS: durationS
        )
    }

    /// 与完成页共用同一套匿名规则：只返回聚合相遇事实，不暴露骑手名单。
    /// 历史「此刻」参考没有完整 RideSummary 时，用路线与当时的里程、时长直接派生。
    static func moments(
        routeId: Int,
        rideId: UUID?,
        distanceM: Int,
        durationS: Int
    ) -> [RideEncounterMoment] {
        let distanceKm = Double(distanceM) / 1000
        guard distanceKm >= 0.4 else { return [] }

        // 把本次骑行 id 混进种子：同一路线的不同场次会得到不同的一批人，
        // 同一场次反复进入则完全稳定。不能用 hashValue，跨启动会变。
        let rideSalt = stableSeed(rideId)
        var generator = RiderSeededGenerator(
            seed: UInt64(bitPattern: Int64(routeId)) &* 31
                &+ UInt64(max(1, durationS / 60))
                &+ UInt64(max(1, Int(distanceKm * 10)))
                &+ rideSalt &* 2_654_435_761
        )
        // 短途也留两个人，长途中每多一段路增加一两位，最多 8 位。
        let count = min(
            8,
            max(2, 2 + Int(distanceKm / 7) + (durationS > 3_600 ? 1 : 0) + generator.int(0...1))
        )
        let roster = RiderDirectory.roster(
            routeId: routeId,
            count: count,
            limit: count,
            seedSalt: rideSalt &* 97 &+ 0x51ED
        )
        guard roster.count >= 2 else { return [] }

        // 路线上的锚点刻意留出一处三人重合、一处两人重合：
        // 默认折起来，点开后再沿路线展开，避免 6 个头像把地图挤满。
        let anchorPool: [Double] = [0.18, 0.40, 0.44, 0.48, 0.64, 0.68, 0.80, 0.30]
        let oppositeCount = max(1, count / 3)
        var directions = Array(repeating: RideEncounterDirection.same, count: count - oppositeCount)
        directions += Array(repeating: .opposite, count: oppositeCount)

        let totalMinutes = max(1, durationS / 60)
        let repeatRiderIndex = count >= 5 ? 2 : -1

        return zip(roster, zip(anchorPool.prefix(count), directions)).enumerated().map { index, item in
            let (profile, pair) = item
            let (anchor, direction) = pair
            let jitter = generator.int(-2...2)
            let minutes = min(totalMinutes, max(1, Int(Double(totalMinutes) * anchor) + jitter))
            let overlapMinutes = generator.int(3...13)
            return RideEncounterMoment(
                id: "\(profile.id)-\(direction.rawValue)-\(String(format: "%.2f", anchor))",
                profile: profile,
                direction: direction,
                anchor: anchor,
                minutesIntoRide: minutes,
                passIndex: index == repeatRiderIndex ? 2 : 1,
                feature: feature(for: profile.style),
                overlapMinutes: overlapMinutes
            )
        }
        .sorted { $0.anchor < $1.anchor }
    }

    static func durationSeconds(route: Route, summary: RideSummary) -> Int {
        if let seconds = summary.record?.durationS, seconds > 0 {
            return max(120, seconds)
        }
        return max(600, (route.durationMin ?? 30) * 60)
    }

    static func startedAt(summary: RideSummary) -> Date {
        if let raw = summary.record?.startedAt,
           let date = ISO8601DateFormatter.wellwayDate(from: raw) {
            return date
        }
        return Date()
    }

    /// UUID 的字节直接参与种子，保证跨启动、跨设备都稳定。
    private static func stableSeed(_ id: UUID?) -> UInt64 {
        guard let id else { return 0 }
        var value: UInt64 = 0xCBF29CE484222325
        withUnsafeBytes(of: id.uuid) { bytes in
            for byte in bytes {
                value = (value ^ UInt64(byte)) &* 0x100000001B3
            }
        }
        return value
    }

    private static func feature(for style: RideStyleTag) -> String {
        switch style {
        case .mountain: return "山路"
        case .commute: return "通勤"
        case .touring: return "长途"
        case .retro: return "复古"
        case .night: return "夜骑"
        case .allRound: return "全能"
        }
    }
}

enum RideEncounterFormat {
    static func dateLine(_ date: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let weekday = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][
            max(0, min(6, calendar.component(.weekday, from: date) - 1))
        ]
        return "\(month)月\(day)日 \(weekday)"
    }

    static func dayLine(_ date: Date) -> String {
        "\(dateLine(date)) \(clock(date)) 出发"
    }

    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func clock(_ start: Date, minutes: Int) -> String {
        clock(start.addingTimeInterval(TimeInterval(max(0, minutes) * 60)))
    }

    static func elapsed(_ seconds: Int) -> String {
        let hours = max(0, seconds) / 3_600
        let minutes = (max(0, seconds) % 3_600) / 60
        if hours > 0 { return "全程 \(hours) 小时 \(minutes) 分" }
        return "全程 \(max(1, minutes)) 分钟"
    }
}

private struct RideEncounterFilter: Equatable {
    enum Direction: String {
        case all, same, opposite
    }

    enum Window: String {
        case all, firstHalf, secondHalf
    }

    var direction: Direction = .all
    var window: Window = .all
    var feature: String?
    var repeatOnly = false

    var isDefault: Bool {
        direction == .all && window == .all && feature == nil && !repeatOnly
    }

    func matches(_ moment: RideEncounterMoment) -> Bool {
        switch direction {
        case .all: break
        case .same: if moment.direction != .same { return false }
        case .opposite: if moment.direction != .opposite { return false }
        }
        switch window {
        case .all: break
        case .firstHalf: if moment.anchor >= 0.5 { return false }
        case .secondHalf: if moment.anchor < 0.5 { return false }
        }
        if repeatOnly, moment.passIndex < 2 { return false }
        if let feature, moment.feature != feature { return false }
        return true
    }

    func count(in moments: [RideEncounterMoment]) -> Int {
        moments.filter(matches).count
    }
}

// MARK: - 对向页底图（MKMapView）

/// SwiftUI 的 `Map` 在同一视图里换 `mapStyle` 时不会重绘底图（同一个
/// `MapReader`/`fullScreenCover` 组合下必现），所以这里自己包一层
/// `MKMapView`：底图类型切换是 UIKit 层直接生效，路线也用原生 overlay 画，
/// 卫星图层不会把线吞掉。
private final class EncounterMapBridge {
    weak var mapView: MKMapView?

    func convert(_ coordinate: CLLocationCoordinate2D) -> CGPoint? {
        guard let mapView else { return nil }
        let point = mapView.convert(coordinate, toPointTo: mapView)
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return point
    }
}

private struct EncounterBaseMap: UIViewRepresentable {
    let style: WellwayMapLayer
    let initialRegion: MKCoordinateRegion
    let resetToken: Int
    let bridge: EncounterMapBridge
    let onRegionChange: (MKCoordinateRegion) -> Void
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.showsTraffic = false
        map.showsCompass = false
        map.showsScale = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        context.coordinator.applyStyle(style, to: map)
        map.setRegion(initialRegion, animated: false)
        context.coordinator.setRegion = initialRegion
        context.coordinator.appliedResetToken = resetToken
        bridge.mapView = map

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap)
        )
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.appliedStyle != style {
            context.coordinator.applyStyle(style, to: map)
        }
        if context.coordinator.appliedResetToken != resetToken {
            context.coordinator.appliedResetToken = resetToken
            map.setRegion(initialRegion, animated: true)
        }
        bridge.mapView = map
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: EncounterBaseMap
        var appliedStyle: WellwayMapLayer?
        var appliedResetToken: Int
        var setRegion: MKCoordinateRegion

        init(_ parent: EncounterBaseMap) {
            self.parent = parent
            self.appliedResetToken = parent.resetToken
            self.setRegion = parent.initialRegion
        }

        func applyStyle(_ style: WellwayMapLayer, to map: MKMapView) {
            appliedStyle = style
            map.preferredConfiguration = style.mapConfiguration
            map.overrideUserInterfaceStyle = style.interfaceStyle
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            report(mapView.region)
        }

        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            report(mapView.region)
        }

        private func report(_ region: MKCoordinateRegion) {
            let callback = parent.onRegionChange
            DispatchQueue.main.async { callback(region) }
        }

        @objc func handleTap() {
            let callback = parent.onTap
            DispatchQueue.main.async { callback() }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}

/// 路线单独画在底图之上，避免深色图层的去饱和滤镜把品牌绿也一起吃掉。
private struct EncounterRouteShape: Shape {
    let bridge: EncounterMapBridge
    let coordinates: [CLLocationCoordinate2D]
    let revision: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard coordinates.count >= 2, rect.width > 1, rect.height > 1 else { return path }
        _ = revision

        let step = max(1, coordinates.count / 1_600)
        var points: [CGPoint] = []

        for index in stride(from: 0, to: coordinates.count, by: step) {
            guard let point = bridge.convert(coordinates[index]),
                  point.x.isFinite, point.y.isFinite else { continue }
            if let last = points.last,
               hypot(point.x - last.x, point.y - last.y) < 0.6 { continue }
            points.append(point)
        }

        if let last = coordinates.last,
           let point = bridge.convert(last),
           point.x.isFinite, point.y.isFinite,
           points.last.map({ hypot(point.x - $0.x, point.y - $0.y) >= 0.6 }) ?? true {
            points.append(point)
        }

        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            for point in points.dropFirst() { path.addLine(to: point) }
            return path
        }

        let tension: CGFloat = 0.45
        for index in 0..<(points.count - 1) {
            let p0 = index == 0 ? points[index] : points[index - 1]
            let p1 = points[index]
            let p2 = points[index + 1]
            let p3 = index + 2 < points.count ? points[index + 2] : p2
            let control1 = CGPoint(
                x: p1.x + (p2.x - p0.x) * tension / 6,
                y: p1.y + (p2.y - p0.y) * tension / 6
            )
            let control2 = CGPoint(
                x: p2.x - (p3.x - p1.x) * tension / 6,
                y: p2.y - (p3.y - p1.y) * tension / 6
            )
            path.addCurve(to: p2, control1: control1, control2: control2)
        }
        return path
    }
}

/// 把本次真实 GPS 轨迹按累计距离参数化，相遇点只落在这条轨迹上。
/// 这里不做简化、不做示意线，anchor 0...1 始终对应真实里程比例。
private struct EncounterTrackMath {
    let points: [CLLocationCoordinate2D]
    let mapPoints: [CLLocationCoordinate2D]
    let cumulative: [CLLocationDistance]
    let total: CLLocationDistance

    init(track: [CLLocationCoordinate2D]) {
        var cleaned: [CLLocationCoordinate2D] = []
        var distances: [CLLocationDistance] = []
        var running: CLLocationDistance = 0

        for point in track where CLLocationCoordinate2DIsValid(point) {
            if let last = cleaned.last {
                let step = CLLocation(latitude: last.latitude, longitude: last.longitude)
                    .distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
                // 连续重复点不参与距离累计，但保留首点以维持起终点。
                if step < 0.35 { continue }
                running += step
            }
            cleaned.append(point)
            distances.append(running)
        }

        points = cleaned
        mapPoints = GeoCoordinate.mapCoordinates(forWGS84: cleaned)
        cumulative = distances
        total = running
    }

    var hasTrack: Bool { points.count >= 2 && total > 1 }

    func coordinate(at anchor: Double) -> CLLocationCoordinate2D? {
        guard let first = points.first else { return nil }
        guard points.count >= 2, total > 0 else { return first }

        let clamped = min(max(anchor, 0), 1)
        let target = clamped * total
        var low = 0
        var high = points.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if cumulative[mid] <= target {
                low = mid
            } else {
                high = mid
            }
        }

        let d0 = cumulative[low]
        let d1 = cumulative[high]
        let span = max(0.001, d1 - d0)
        let t = min(max((target - d0) / span, 0), 1)
        let a = points[low]
        let b = points[high]
        return CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * t,
            longitude: a.longitude + (b.longitude - a.longitude) * t
        )
    }

    func mapCoordinate(at anchor: Double) -> CLLocationCoordinate2D? {
        coordinate(at: anchor).map { GeoCoordinate.wgs84ToGCJ02($0) }
    }

    func fittedRegion() -> MKCoordinateRegion {
        guard mapPoints.count >= 2 else {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 39.9042, longitude: 116.4074),
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            )
        }

        let latitudes = mapPoints.map(\.latitude)
        let longitudes = mapPoints.map(\.longitude)
        guard let minLat = latitudes.min(), let maxLat = latitudes.max(),
              let minLng = longitudes.min(), let maxLng = longitudes.max() else {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 39.9042, longitude: 116.4074),
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            )
        }

        let rawLat = max(0.0004, maxLat - minLat)
        let rawLng = max(0.0004, maxLng - minLng)
        let latSpan = max(0.0024, rawLat * 1.55)
        let lngSpan = max(0.0024, rawLng * 1.55)
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2 - latSpan * 0.05,
            longitude: (minLng + maxLng) / 2
        )
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lngSpan)
        )
    }
}

private enum EncounterReactionStore {
    enum Kind: String {
        case followed = "wellway.encounter.followed"
        case liked = "wellway.encounter.liked"
    }

    /// 只存 ID 无法还原列表里的头像与化名，所以在原来的 ID 集合之外
    /// 再存一份档案快照。旧数据只有 ID 时会被跳过，不会出现空行。
    struct Record: Codable, Identifiable {
        var profile: RiderProfile
        var savedAt: Date

        var id: String { profile.id }
    }

    static func load(_ kind: Kind) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: kind.rawValue) ?? [])
    }

    static func save(_ ids: Set<String>, kind: Kind) {
        UserDefaults.standard.set(Array(ids), forKey: kind.rawValue)
    }

    private static func recordsKey(_ kind: Kind) -> String {
        kind.rawValue + ".profiles"
    }

    static func loadRecords(_ kind: Kind) -> [Record] {
        guard let data = UserDefaults.standard.data(forKey: recordsKey(kind)),
              let decoded = try? JSONDecoder().decode([Record].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.savedAt > $1.savedAt }
    }

    private static func saveRecords(_ records: [Record], kind: Kind) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: recordsKey(kind))
    }

    static func set(_ profile: RiderProfile, kind: Kind, isOn: Bool) {
        var records = loadRecords(kind)
        records.removeAll { $0.profile.id == profile.id }
        if isOn {
            records.insert(Record(profile: profile, savedAt: Date()), at: 0)
        }
        saveRecords(records, kind: kind)
    }

    /// 旧版本只写入了 ID 集合，这里用本次相遇名单补齐档案快照，
    /// 避免升级后「关注过但列表是空的」。
    static func backfill(from moments: [RideEncounterMoment]) {
        guard !moments.isEmpty else { return }
        for kind in [Kind.followed, Kind.liked] {
            let ids = load(kind)
            guard !ids.isEmpty else { continue }
            let existing = Set(loadRecords(kind).map(\.id))
            let missing = ids.subtracting(existing)
            guard !missing.isEmpty else { continue }
            var records = loadRecords(kind)
            for moment in moments where missing.contains(moment.profile.id) {
                records.append(Record(profile: moment.profile, savedAt: Date()))
            }
            saveRecords(records, kind: kind)
        }
    }
}

/// 轻量的「打招呼」记录：只保存对方档案快照和本地时间。
/// 不是私信、不是好友关系，仅仅用来在下次打开对向页时把聊过的人留在右侧。
private struct RiderGreetingRecord: Codable, Identifiable {
    var profile: RiderProfile
    var greetedAt: Date

    var id: String { profile.id }
}

private enum RiderGreetingStore {
    static let key = "wellway.encounter.greetings"

    static func load() -> [RiderGreetingRecord] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([RiderGreetingRecord].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.greetedAt > $1.greetedAt }
    }

    static func set(_ profile: RiderProfile, isOn: Bool) {
        var records = load()
        records.removeAll { $0.profile.id == profile.id }
        if isOn {
            records.insert(RiderGreetingRecord(profile: profile, greetedAt: Date()), at: 0)
        }
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func isGreeted(_ id: String) -> Bool {
        load().contains { $0.profile.id == id }
    }

#if DEBUG
    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
    }
#endif
}

private struct EncounterMapSpot {
    let moment: RideEncounterMoment
    let point: CGPoint
}

private struct EncounterMapNode: Identifiable {
    let id: String
    let members: [RideEncounterMoment]
    let point: CGPoint

    var lead: RideEncounterMoment {
        members.max { lhs, rhs in
            let left = lhs.overlapMinutes + lhs.passIndex * 3
            let right = rhs.overlapMinutes + rhs.passIndex * 3
            if left == right { return lhs.anchor > rhs.anchor }
            return left < right
        } ?? members[0]
    }

    var extraCount: Int { max(0, members.count - 1) }
}

struct RideEncounterView: View {
    let route: Route
    let summary: RideSummary

    private let trackMath: EncounterTrackMath
    private let resetRegion: MKCoordinateRegion

    @Environment(\.dismiss) private var dismiss
    @State private var cameraSpan: MKCoordinateSpan
    @State private var cameraRevision = 0
    @State private var resetToken = 0
    @State private var mapBridge = EncounterMapBridge()
    @AppStorage(WellwayMapLayer.storageKey) private var mapStyleRawValue = WellwayMapLayer.standard.rawValue
    @State private var filter = RideEncounterFilter()
    @State private var selectedMomentID: String?
    @State private var selectedClusterSize = 1
    @State private var openedProfile: RiderProfile?
    @State private var followedIDs: Set<String> = EncounterReactionStore.load(.followed)
    @State private var likedIDs: Set<String> = EncounterReactionStore.load(.liked)
    @State private var greetedIDs: Set<String> = Set(RiderGreetingStore.load().map(\.profile.id))
    /// 关注前先确认一次：关注后下次偶遇会提醒，避免误触后被动收到通知。
    @State private var pendingFollowProfile: RiderProfile?
    @State private var followTipOptOut = false
    @AppStorage("encounterFollowReminderDismissed") private var followReminderDismissed = false

    private var mapStyle: WellwayMapLayer {
        WellwayMapLayer(rawValue: mapStyleRawValue) ?? .standard
    }

    init(route: Route, summary: RideSummary) {
        self.route = route
        self.summary = summary
        let math = EncounterTrackMath(track: summary.track)
        let region = math.fittedRegion()
        self.trackMath = math
        self.resetRegion = region
        _cameraSpan = State(initialValue: region.span)
    }

    private var allMoments: [RideEncounterMoment] {
        RideEncounterFactory.moments(route: route, summary: summary)
    }

    private var visibleMoments: [RideEncounterMoment] {
        allMoments.filter(filter.matches)
    }

    private var selectedMoment: RideEncounterMoment? {
        guard let selectedMomentID else { return nil }
        return allMoments.first { $0.id == selectedMomentID }
    }

    private var startedAt: Date { RideEncounterFactory.startedAt(summary: summary) }
    private var durationS: Int { RideEncounterFactory.durationSeconds(route: route, summary: summary) }
    private var sameCount: Int { allMoments.filter { $0.direction == .same }.count }
    private var oppositeCount: Int { allMoments.filter { $0.direction == .opposite }.count }

    private var distanceText: String {
        String(format: "%.1f km", Double(summary.record?.distanceM ?? route.distanceM) / 1_000)
    }

    private var durationText: String {
        let minutes = max(1, durationS / 60)
        if minutes >= 60 { return "\(minutes / 60) 小时 \(minutes % 60) 分" }
        return "\(minutes) 分钟"
    }

    private var dateText: String {
        RideEncounterFormat.dateLine(startedAt)
    }

    var body: some View {
        ZStack {
            Theme.darkBackground.ignoresSafeArea()

            if trackMath.hasTrack {
                mapCanvas
            } else {
                emptyTrackPanel
            }

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if trackMath.hasTrack {
                    bottomChrome
                }
            }
            .safeAreaPadding(.top, 6)
            .safeAreaPadding(.bottom, 6)

            if let pendingFollowProfile {
                followReminderDialog(pendingFollowProfile)
                    .transition(.opacity)
                    .zIndex(5)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $openedProfile) { profile in
            NavigationStack {
                RiderProfileView(profile: profile)
                    .preferredColorScheme(.light)
            }
        }
    }

    private var mapCanvas: some View {
        GeometryReader { geometry in
            let _ = cameraRevision
            let nodes = mapNodes(bridge: mapBridge, size: geometry.size)

            ZStack {
                EncounterBaseMap(
                    style: mapStyle,
                    initialRegion: resetRegion,
                    resetToken: resetToken,
                    bridge: mapBridge,
                    onRegionChange: { region in
                        cameraSpan = region.span
                        cameraRevision &+= 1
                    },
                    onTap: {
                        guard selectedMomentID != nil else { return }
                        withAnimation(.easeOut(duration: 0.18)) {
                            selectedMomentID = nil
                            selectedClusterSize = 1
                        }
                    }
                )

                Group {
                    routeStroke(width: 8, color: .black.opacity(0.34))
                    routeStroke(width: 4.8, color: Color(red: 0.06, green: 0.46, blue: 0.35))
                    routeStroke(width: 2.6, color: Theme.success)
                }
                .allowsHitTesting(false)

                startEndOverlay(bridge: mapBridge)
                avatarOverlay(nodes)

                if visibleMoments.isEmpty {
                    emptyFilterPill
                }
            }
        }
        .ignoresSafeArea()
    }

    private func routeStroke(width: CGFloat, color: Color) -> some View {
        EncounterRouteShape(
            bridge: mapBridge,
            coordinates: trackMath.mapPoints,
            revision: cameraRevision
        )
        .stroke(
            color,
            style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        )
    }

    private func startEndOverlay(bridge: EncounterMapBridge) -> some View {
        ZStack {
            if let start = trackMath.mapPoints.first,
               let point = bridge.convert(start),
               point.x.isFinite, point.y.isFinite {
                ZStack {
                    Circle()
                        .fill(Color.black.opacity(0.65))
                        .frame(width: 29, height: 29)
                    Circle()
                        .fill(Theme.success)
                        .frame(width: 23, height: 23)
                    Text("起")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.black)
                }
                .shadow(color: .black.opacity(0.4), radius: 5, y: 2)
                .position(point)
            }

            if trackMath.mapPoints.count >= 2,
               let end = trackMath.mapPoints.last,
               let point = bridge.convert(end),
               point.x.isFinite, point.y.isFinite {
                ZStack {
                    Circle()
                        .fill(Color.black.opacity(0.65))
                        .frame(width: 27, height: 27)
                    Circle()
                        .fill(Theme.success)
                        .frame(width: 21, height: 21)
                    Image(systemName: "flag.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.black)
                }
                .shadow(color: Theme.success.opacity(0.45), radius: 7, y: 2)
                .position(point)
            }
        }
        .allowsHitTesting(false)
    }

    private func avatarOverlay(_ nodes: [EncounterMapNode]) -> some View {
        ZStack {
            ForEach(nodes) { node in
                Button {
                    Haptics.selection()
                    withAnimation(.easeOut(duration: 0.18)) {
                        selectedMomentID = node.lead.id
                        selectedClusterSize = node.members.count
                    }
                } label: {
                    EncounterMapAvatar(
                        profile: node.lead.profile,
                        direction: node.lead.direction,
                        extraCount: node.extraCount,
                        isSelected: selectedMomentID == node.lead.id
                    )
                }
                .buttonStyle(.plain)
                .position(node.point)
                .zIndex(selectedMomentID == node.lead.id ? 10 : Double(1 + node.extraCount))
                .accessibilityLabel(
                    "\(node.lead.profile.displayName)，\(node.lead.direction.title)，相遇 \(node.lead.overlapMinutes) 分钟"
                )
            }
        }
    }

    private var emptyFilterPill: some View {
        Text(allMoments.isEmpty ? "这趟没有记录到相遇" : "当前筛选下没有相遇")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Capsule().fill(Color.black.opacity(0.62)))
            .overlay(Capsule().stroke(.white.opacity(0.10), lineWidth: 1))
            .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 11) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(IconPressStyle())
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 3) {
                Text(route.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)

                HStack(spacing: 8) {
                    Text(dateText)
                    Text(distanceText)
                    Text(durationText)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.58))
                .lineLimit(1)

                HStack(spacing: 7) {
                    topCountLabel(Theme.success, text: "同向 \(sameCount)")
                    topCountLabel(RideEncounterPalette.opposite, text: "对向 \(oppositeCount)")
                    Text("共 \(allMoments.count) 位")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.80))
                }
            }

            Spacer(minLength: 2)

            Menu {
                Button {
                    resetCamera()
                } label: {
                    Label("回到全程", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                Divider()
                ForEach(WellwayMapLayer.allCases) { style in
                    Button {
                        Haptics.selection()
                        mapStyleRawValue = style.rawValue
                    } label: {
                        Label(
                            style.title,
                            systemImage: mapStyle == style ? "checkmark.circle.fill" : style.icon
                        )
                    }
                }
            } label: {
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .accessibilityLabel("地图图层与全览")
            .accessibilityValue(mapStyle.title)
            .accessibilityHint("切换浅色、深色、标准或卫星地图")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .fill(Color(red: 0x16 / 255, green: 0x18 / 255, blue: 0x1D / 255).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.34), radius: 18, y: 8)
        .padding(.horizontal, 14)
    }

    private func topCountLabel(_ color: Color, text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
    }

    private var bottomChrome: some View {
        VStack(spacing: 9) {
            filterBar
            if let moment = selectedMoment {
                profileCard(moment)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: selectedMomentID)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            encounterFilterPill(
                title: "全部",
                count: allMoments.count,
                color: Color.white,
                isOn: filter.direction == .all
            ) {
                filter = RideEncounterFilter()
            }
            encounterFilterPill(
                title: "同向",
                count: sameCount,
                color: Theme.success,
                isOn: filter.direction == .same
            ) {
                var next = RideEncounterFilter()
                next.direction = .same
                filter = next
            }
            encounterFilterPill(
                title: "对向",
                count: oppositeCount,
                color: RideEncounterPalette.opposite,
                isOn: filter.direction == .opposite
            ) {
                var next = RideEncounterFilter()
                next.direction = .opposite
                filter = next
            }
        }
        .padding(5)
        .background(Capsule().fill(Color(red: 0x16 / 255, green: 0x18 / 255, blue: 0x1D / 255).opacity(0.92)))
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.24), radius: 12, y: 5)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func encounterFilterPill(
        title: String,
        count: Int,
        color: Color,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.easeOut(duration: 0.18)) { action() }
        } label: {
            Text("\(title) \(count)")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isOn ? Color.black : color)
            .padding(.horizontal, 12)
            .frame(height: 31)
            .background(Capsule().fill(isOn ? Color.white : Color.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }

    private func profileCard(_ moment: RideEncounterMoment) -> some View {
        VStack(spacing: 11) {
            HStack(spacing: 11) {
                Button {
                    openedProfile = moment.profile
                } label: {
                    HStack(spacing: 11) {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.08))
                                .frame(width: 52, height: 52)
                            RiderAvatarView(profile: moment.profile, size: 46)
                            Circle()
                                .stroke(moment.direction.color, lineWidth: 2.2)
                                .frame(width: 50, height: 50)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(moment.profile.displayName)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1)

                                Text(moment.direction.title)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(moment.direction.color)
                                    .padding(.horizontal, 5)
                                    .frame(height: 17)
                                    .background(Capsule().fill(moment.direction.color.opacity(0.14)))
                            }

                            Text(encounterDirectionLine(moment))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.72))
                                .lineLimit(1)

                            Text("\(moment.profile.style.title)   \(moment.feature)   \(moment.profile.vehicleType)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.white.opacity(0.44))
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }

            HStack(spacing: 7) {
                followButton(moment.profile)
                likeButton(moment.profile)
                greetingButton(moment.profile)
                Spacer(minLength: 0)
            }

            HStack(spacing: 0) {
                profileMetric("同路", "\(moment.overlapMinutes) 分钟")
                metricDivider
                profileMetric("累计", totalKilometres(moment.profile.totalKm))
                metricDivider
                profileMetric("均速", String(format: "%.1f km/h", moment.profile.avgSpeedKmh))
            }

            if selectedClusterSize > 1 {
                Text("同一路段还有 \(selectedClusterSize - 1) 位骑友，放大地图可分开查看")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.46))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .fill(Color(red: 0x19 / 255, green: 0x1B / 255, blue: 0x21 / 255).opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.36), radius: 20, y: 10)
    }

    private func encounterDirectionLine(_ moment: RideEncounterMoment) -> String {
        switch moment.direction {
        case .same:
            return "与你同向，同路 \(moment.overlapMinutes) 分钟"
        case .opposite:
            return "对向相遇，正朝你骑来"
        }
    }

    private func followButton(_ profile: RiderProfile) -> some View {
        let isOn = followedIDs.contains(profile.id)
        return Button {
            Haptics.selection()
            if isOn {
                setFollowed(false, for: profile)
            } else if followReminderDismissed {
                setFollowed(true, for: profile)
            } else {
                followTipOptOut = false
                withAnimation(.easeOut(duration: 0.18)) {
                    pendingFollowProfile = profile
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "checkmark" : "plus")
                    .font(.system(size: 10, weight: .bold))
                Text(isOn ? "已关注" : "关注")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(isOn ? Color.black : Color.white)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Capsule().fill(isOn ? Theme.success : Color.white.opacity(0.10)))
            .overlay(Capsule().stroke(isOn ? Color.clear : Color.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "取消关注" : "关注")
    }

    private func setFollowed(_ isOn: Bool, for profile: RiderProfile) {
        withAnimation(.easeOut(duration: 0.18)) {
            if isOn { followedIDs.insert(profile.id) } else { followedIDs.remove(profile.id) }
        }
        EncounterReactionStore.save(followedIDs, kind: .followed)
        EncounterReactionStore.set(profile, kind: .followed, isOn: isOn)
    }

    /// 关注二次确认，弹窗样式与其他入口共用。
    private func followReminderDialog(_ profile: RiderProfile) -> some View {
        EncounterFollowReminderDialog(
            profile: profile,
            optOut: $followTipOptOut,
            onCancel: dismissFollowReminder
        ) {
            if followTipOptOut { followReminderDismissed = true }
            withAnimation(.easeOut(duration: 0.16)) {
                pendingFollowProfile = nil
            }
            setFollowed(true, for: profile)
        }
    }

    private func dismissFollowReminder() {
        withAnimation(.easeOut(duration: 0.16)) {
            pendingFollowProfile = nil
        }
    }

    private func likeButton(_ profile: RiderProfile) -> some View {
        let isOn = likedIDs.contains(profile.id)
        return Button {
            Haptics.selection()
            let next = !isOn
            withAnimation(.easeOut(duration: 0.18)) {
                if next { likedIDs.insert(profile.id) } else { likedIDs.remove(profile.id) }
            }
            EncounterReactionStore.save(likedIDs, kind: .liked)
            EncounterReactionStore.set(profile, kind: .liked, isOn: next)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "heart.fill" : "heart")
                    .font(.system(size: 11, weight: .semibold))
                Text(isOn ? "已赞" : "点赞")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(isOn ? Color(red: 1.0, green: 0.48, blue: 0.45) : Color.white)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                Capsule().fill(
                    isOn ? Color(red: 1.0, green: 0.30, blue: 0.28).opacity(0.18) : Color.white.opacity(0.10)
                )
            )
            .overlay(
                Capsule().stroke(
                    isOn ? Color(red: 1.0, green: 0.48, blue: 0.45).opacity(0.35) : Color.white.opacity(0.12),
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "取消点赞" : "点赞")
    }

    /// 只做本地「打过招呼」标记，不触发私信或陌生人聊天。
    private func greetingButton(_ profile: RiderProfile) -> some View {
        let isOn = greetedIDs.contains(profile.id)
        return Button {
            Haptics.selection()
            let next = !isOn
            withAnimation(.easeOut(duration: 0.18)) {
                if next { greetedIDs.insert(profile.id) } else { greetedIDs.remove(profile.id) }
            }
            RiderGreetingStore.set(profile, isOn: next)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "hand.wave.fill" : "hand.wave")
                    .font(.system(size: 11, weight: .semibold))
                Text(isOn ? "已打招呼" : "打招呼")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(isOn ? Theme.success : Color.white)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                Capsule().fill(isOn ? Theme.success.opacity(0.16) : Color.white.opacity(0.10))
            )
            .overlay(
                Capsule().stroke(
                    isOn ? Theme.success.opacity(0.35) : Color.white.opacity(0.12),
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "取消打招呼" : "打招呼")
    }

    private func profileMetric(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(Color.white.opacity(0.40))
        }
        .frame(maxWidth: .infinity)
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(width: 1, height: 24)
    }

    private func totalKilometres(_ km: Double) -> String {
        if km >= 10_000 { return String(format: "%.1f 万 km", km / 10_000) }
        return String(format: "%.0f km", km)
    }

    private var emptyTrackPanel: some View {
        VStack(spacing: 12) {
            Image(systemName: "location.slash.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.64))
            Text("本次没有保存有效轨迹")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white)
            Text("GPS 轨迹少于 2 个点，无法还原这次骑行的真实路线，因此不展示示意图。")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.50))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 260)
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .fill(Color(red: 0x19 / 255, green: 0x1B / 255, blue: 0x21 / 255))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func resetCamera() {
        Haptics.selection()
        cameraSpan = resetRegion.span
        resetToken &+= 1
    }

    /// 相遇点先映射到真实轨迹坐标，再投影到当前屏幕；
    /// 同向固定放轨迹上方、对向放下方，靠屏幕距离聚合，缩放越大显示得越开。
    private func mapNodes(bridge: EncounterMapBridge, size: CGSize) -> [EncounterMapNode] {
        let moments = visibleMoments
        guard !moments.isEmpty, size.width > 1, size.height > 1 else { return [] }

        let span = max(cameraSpan.latitudeDelta, 0.0005)
        let sideOffset: CGFloat = span > 0.05 ? 40 : 32
        var spots: [EncounterMapSpot] = []

        for (index, moment) in moments.enumerated() {
            guard let coordinate = trackMath.mapCoordinate(at: moment.anchor),
                  let base = bridge.convert(coordinate) else { continue }
            guard base.x.isFinite, base.y.isFinite else { continue }
            guard base.x > -160, base.x < size.width + 160,
                  base.y > -180, base.y < size.height + 180 else { continue }

            let beforeAnchor = max(0, moment.anchor - 0.004)
            let afterAnchor = min(1, moment.anchor + 0.004)
            let before = trackMath.mapCoordinate(at: beforeAnchor).flatMap { bridge.convert($0) }
            let after = trackMath.mapCoordinate(at: afterAnchor).flatMap { bridge.convert($0) }

            var tangent = CGPoint(x: 0, y: -1)
            if let before, let after {
                let dx = after.x - before.x
                let dy = after.y - before.y
                let length = hypot(dx, dy)
                if length > 0.6 { tangent = CGPoint(x: dx / length, y: dy / length) }
            }

            // 屏幕法线统一朝上，保证同向在上、对向在下，不随路线方向反转。
            var normal = CGPoint(x: -tangent.y, y: tangent.x)
            if normal.y > 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }

            let side: CGFloat = moment.direction == .same ? -1 : 1
            let lateral = sideOffset + CGFloat(index % 3) * 7
            let along = CGFloat((index % 2) * 2 - 1) * 12
            var point = CGPoint(
                x: base.x + normal.x * lateral * side + tangent.x * along,
                y: base.y + normal.y * lateral * side + tangent.y * along
            )

            guard point.x > -50, point.x < size.width + 50,
                  point.y > -50, point.y < size.height + 50 else { continue }
            point.x = min(max(point.x, 36), size.width - 36)
            point.y = min(max(point.y, 82), size.height - 36)
            spots.append(EncounterMapSpot(moment: moment, point: point))
        }

        guard !spots.isEmpty else { return [] }

        let clusterDistance: CGFloat = span > 0.10 ? 94 : span > 0.04 ? 70 : span > 0.018 ? 50 : 38
        let maxNodes = span > 0.10 ? 4 : span > 0.04 ? 6 : 10

        var groups: [[EncounterMapSpot]] = []
        for spot in spots {
            if let index = groups.firstIndex(where: { group in
                guard let first = group.first, first.moment.direction == spot.moment.direction else { return false }
                return group.contains {
                    hypot($0.point.x - spot.point.x, $0.point.y - spot.point.y) < clusterDistance
                }
            }) {
                groups[index].append(spot)
            } else {
                groups.append([spot])
            }
        }

        while groups.count > maxNodes {
            var best: (left: Int, right: Int, distance: CGFloat)?
            for left in groups.indices {
                for right in groups.indices where right > left {
                    guard groups[left].first?.moment.direction == groups[right].first?.moment.direction else { continue }
                    let distance = hypot(
                        centroid(of: groups[left]).x - centroid(of: groups[right]).x,
                        centroid(of: groups[left]).y - centroid(of: groups[right]).y
                    )
                    if best == nil || distance < best!.distance {
                        best = (left, right, distance)
                    }
                }
            }
            guard let best else { break }
            groups[best.left].append(contentsOf: groups[best.right])
            groups.remove(at: best.right)
        }

        return groups.compactMap { group in
            let members = group.map(\.moment).sorted { $0.anchor < $1.anchor }
            guard !members.isEmpty else { return nil }
            let point = centroid(of: group)
            return EncounterMapNode(
                id: members.map(\.id).joined(separator: "|"),
                members: members,
                point: point
            )
        }
    }

    private func centroid(of group: [EncounterMapSpot]) -> CGPoint {
        guard !group.isEmpty else { return .zero }
        let sum = group.reduce(CGPoint.zero) { partial, spot in
            CGPoint(x: partial.x + spot.point.x, y: partial.y + spot.point.y)
        }
        return CGPoint(x: sum.x / CGFloat(group.count), y: sum.y / CGFloat(group.count))
    }
}

private struct EncounterMapAvatar: View {
    let profile: RiderProfile
    let direction: RideEncounterDirection
    let extraCount: Int
    let isSelected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.52))
                .frame(width: 55, height: 55)

            Circle()
                .fill(Color(red: 0x16 / 255, green: 0x18 / 255, blue: 0x1D / 255))
                .frame(width: 50, height: 50)

            RiderAvatarView(profile: profile, size: 43)

            Circle()
                .stroke(direction.color, lineWidth: isSelected ? 3.2 : 2.4)
                .frame(width: 48, height: 48)

            if isSelected {
                Circle()
                    .stroke(Color.white.opacity(0.92), lineWidth: 1.2)
                    .frame(width: 55, height: 55)
            }

            if extraCount > 0 {
                Text("+\(extraCount)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.black)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.white))
                    .overlay(Circle().stroke(direction.color.opacity(0.4), lineWidth: 1))
                    .offset(x: 21, y: -21)
            }
        }
        .frame(width: 64, height: 64)
        .scaleEffect(isSelected ? 1.08 : 1)
        .shadow(color: Color.black.opacity(0.45), radius: 7, y: 3)
        .shadow(color: direction.color.opacity(isSelected ? 0.50 : 0.22), radius: isSelected ? 12 : 7)
        .animation(.spring(response: 0.26, dampingFraction: 0.78), value: isSelected)
    }
}

// 旧版列表式回顾页保留给旧调用点过渡，不再从新入口进入。
private struct RideEncounterLegacyView: View {
    let route: Route
    let summary: RideSummary

    @Environment(\.dismiss) private var dismiss
    @State private var filter = RideEncounterFilter()
    @State private var expanded: Set<String> = []
    @State private var showFilter = false
    @State private var showDetails = false
    @State private var selectedRider: RiderProfile?

    private var allMoments: [RideEncounterMoment] {
        RideEncounterFactory.moments(route: route, summary: summary)
    }

    private var visibleMoments: [RideEncounterMoment] {
        allMoments.filter(filter.matches)
    }

    private var clusters: [RideEncounterCluster] {
        Self.clusters(from: visibleMoments)
    }

    private var startedAt: Date { RideEncounterFactory.startedAt(summary: summary) }
    private var durationS: Int { RideEncounterFactory.durationSeconds(route: route, summary: summary) }

    private var sameCount: Int { allMoments.filter { $0.direction == .same }.count }
    private var oppositeCount: Int { allMoments.filter { $0.direction == .opposite }.count }
    private var repeatCount: Int { allMoments.filter { $0.passIndex > 1 }.count }
    private var longestOverlap: Int { visibleMoments.map(\.overlapMinutes).max() ?? 0 }

    private var shareText: String {
        let distance = String(format: "%.1f", Double(summary.record?.distanceM ?? route.distanceM) / 1000)
        return "我在 WELL WAY 骑完了「\(route.name)」\(distance) km，途中与 \(allMoments.count) 位骑友相遇：同向 \(sameCount) 人、对向 \(oppositeCount) 人。"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    identityBlock
                    RideEncounterMapCard(
                        clusters: clusters,
                        visibleMoments: visibleMoments,
                        expanded: $expanded,
                        onOpen: { selectedRider = $0 }
                    )
                    timeline
                    filterRow
                    detailEntry
                    privacyNote
                    Color.clear.frame(height: 18)
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
            }
        }
        .background(Theme.background)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showFilter) {
            RideEncounterFilterSheet(
                filter: $filter,
                moments: allMoments,
                startedAt: startedAt,
                durationS: durationS
            )
        }
        .sheet(isPresented: $showDetails) {
            RideEncounterDetailSheet(
                route: route,
                moments: visibleMoments,
                startedAt: startedAt
            )
        }
        .fullScreenCover(item: $selectedRider) { profile in
            NavigationStack {
                RiderProfileView(profile: profile)
            }
        }
        .preferredColorScheme(.light)
    }

    private var header: some View {
        ZStack(alignment: .topTrailing) {
            DesignPageHeader(title: "本次相遇", background: Theme.background)
            ShareLink(item: shareText) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 56, height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconPressStyle())
            .offset(y: 42)
            .accessibilityLabel("分享本次相遇")
        }
        .frame(height: 106)
    }

    private var identityBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(RideEncounterFormat.dayLine(startedAt))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)

            HStack(alignment: .top, spacing: 12) {
                Text(route.name)
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(allMoments.count)")
                            .font(NumericType.display(24))
                            .foregroundStyle(Theme.textPrimary)
                        Text("人")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text("同向 \(sameCount)，对向 \(oppositeCount)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                .fixedSize()
                .padding(.top, 2)
            }
        }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("相遇时间")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 6)
                Text("\(RideEncounterFormat.clock(startedAt)) — \(RideEncounterFormat.clock(startedAt.addingTimeInterval(TimeInterval(durationS))))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                Text(RideEncounterFormat.elapsed(durationS))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
            }

            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.black.opacity(0.06))
                        .frame(height: 5)
                    ForEach(visibleMoments) { moment in
                        Capsule()
                            .fill(moment.direction.color)
                            .frame(width: 13, height: 5)
                            .position(
                                x: min(width - 7, max(7, width * CGFloat(moment.anchor))),
                                y: 2.5
                            )
                    }
                }
            }
            .frame(height: 6)

            HStack {
                Text(RideEncounterFormat.clock(startedAt))
                Spacer()
                Text(RideEncounterFormat.clock(startedAt, minutes: max(1, durationS / 60 / 2)))
                Spacer()
                Text(RideEncounterFormat.clock(startedAt.addingTimeInterval(TimeInterval(durationS))))
            }
            .font(.system(size: 9.5))
            .foregroundStyle(Theme.textTertiary)
        }
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                RideEncounterChip(title: "全部 \(allMoments.count)", isOn: filter.isDefault) {
                    withAnimation(.easeOut(duration: 0.18)) { filter = RideEncounterFilter() }
                }
                RideEncounterChip(
                    title: "同向 \(sameCount)",
                    isOn: quickIsOn(.same)
                ) {
                    toggleQuick(.same)
                }
                RideEncounterChip(
                    title: "对向 \(oppositeCount)",
                    isOn: quickIsOn(.opposite)
                ) {
                    toggleQuick(.opposite)
                }
                RideEncounterChip(title: "第 2 次 \(repeatCount)", isOn: repeatIsOn) {
                    withAnimation(.easeOut(duration: 0.18)) {
                        filter = repeatIsOn ? RideEncounterFilter() : {
                            var next = RideEncounterFilter()
                            next.repeatOnly = true
                            return next
                        }()
                    }
                }
                Button {
                    showFilter = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 11, weight: .semibold))
                        Text("筛选")
                            .font(.system(size: 12, weight: .medium))
                        if !filter.isDefault {
                            Circle()
                                .fill(Theme.routeSignal)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 13)
                    .frame(height: 36)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .stroke(RideEncounterPalette.stroke, lineWidth: 1)
                    )
                }
                .buttonStyle(SolidPressStyle())
            }
            .padding(.vertical, 2)
        }
    }

    private var detailEntry: some View {
        Button {
            showDetails = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .fill(Theme.success.opacity(0.12))
                    Image(systemName: "figure.2")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.successText)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 3) {
                    Text("相遇明细")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(detailSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.chevron)
            }
            .padding(14)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .stroke(RideEncounterPalette.stroke, lineWidth: 1)
            )
        }
        .buttonStyle(SolidPressStyle())
        .accessibilityLabel("查看相遇明细")
    }

    private var detailSubtitle: String {
        guard !visibleMoments.isEmpty else { return "这一程没有记录到相遇" }
        return "\(visibleMoments.count) 人，最长同路 \(longestOverlap) 分钟，全部可回看"
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 11, weight: .semibold))
                .padding(.top, 1)
            Text("只显示双方都开启记录后的相遇，不显示实时位置、精确距离和出发地")
                .font(.system(size: 10.5))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.textTertiary)
    }

    private func quickIsOn(_ direction: RideEncounterFilter.Direction) -> Bool {
        filter.direction == direction && filter.window == .all && filter.feature == nil && !filter.repeatOnly
    }

    private var repeatIsOn: Bool {
        filter.repeatOnly && filter.direction == .all && filter.window == .all && filter.feature == nil
    }

    private func toggleQuick(_ direction: RideEncounterFilter.Direction) {
        withAnimation(.easeOut(duration: 0.18)) {
            if quickIsOn(direction) {
                filter = RideEncounterFilter()
            } else {
                var next = RideEncounterFilter()
                next.direction = direction
                filter = next
            }
        }
    }

    private static func clusters(from moments: [RideEncounterMoment]) -> [RideEncounterCluster] {
        let sorted = moments.sorted { $0.anchor < $1.anchor }
        var buckets: [[RideEncounterMoment]] = []
        for moment in sorted {
            if let last = buckets.last?.last,
               last.direction == moment.direction,
               abs(last.anchor - moment.anchor) < 0.05 {
                buckets[buckets.count - 1].append(moment)
            } else {
                buckets.append([moment])
            }
        }
        return buckets.compactMap { bucket in
            guard let first = bucket.first else { return nil }
            let anchor = bucket.map(\.anchor).reduce(0, +) / Double(bucket.count)
            return RideEncounterCluster(
                id: "\(first.direction.rawValue)-\(String(format: "%.2f", anchor))",
                direction: first.direction,
                anchor: anchor,
                moments: bucket
            )
        }
    }
}

// MARK: - 路线为轴的地图

private struct RideEncounterMapCard: View {
    let clusters: [RideEncounterCluster]
    let visibleMoments: [RideEncounterMoment]
    @Binding var expanded: Set<String>
    let onOpen: (RiderProfile) -> Void

    private var sameCount: Int { visibleMoments.filter { $0.direction == .same }.count }
    private var oppositeCount: Int { visibleMoments.filter { $0.direction == .opposite }.count }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let geometry = RideEncounterRouteGeometry(size: size)
            ZStack {
                RideEncounterMapBackdrop()
                routeShapes(geometry)
                connectorLayer(geometry, size: size)
                routeNodes(geometry)
                avatarLayer(geometry, size: size)
                chrome(size: size)
                if clusters.isEmpty {
                    emptyOverlay
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .frame(height: 428)
        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .stroke(Color.white, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func routeShapes(_ geometry: RideEncounterRouteGeometry) -> some View {
        routePath(geometry)
            .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
        routePath(geometry)
            .stroke(Theme.routeSignal, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
        Circle()
            .fill(Color.white)
            .frame(width: 12, height: 12)
            .overlay(Circle().stroke(Theme.routeSignal, lineWidth: 3))
            .position(geometry.point(at: 0).0)
        Circle()
            .fill(Theme.textPrimary)
            .frame(width: 10, height: 10)
            .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
            .position(geometry.point(at: 1).0)
    }

    private func routePath(_ geometry: RideEncounterRouteGeometry) -> Path {
        var path = Path()
        guard let first = geometry.points.first else { return path }
        path.move(to: first)
        for point in geometry.points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }

    @ViewBuilder
    private func connectorLayer(_ geometry: RideEncounterRouteGeometry, size: CGSize) -> some View {
        ForEach(clusters) { cluster in
            if cluster.moments.count > 1, expanded.contains(cluster.id) {
                ForEach(Array(cluster.moments.enumerated()), id: \.element.id) { index, _ in
                    let anchor = expandedAnchor(cluster, index: index)
                    connector(
                        from: geometry.point(at: anchor).0,
                        to: avatarPoint(geometry, anchor: anchor, direction: cluster.direction, distance: 46, size: size),
                        color: cluster.direction.color
                    )
                }
            } else {
                connector(
                    from: geometry.point(at: cluster.anchor).0,
                    to: avatarPoint(geometry, anchor: cluster.anchor, direction: cluster.direction, distance: 46, size: size),
                    color: cluster.direction.color
                )
            }
        }
    }

    private func connector(from: CGPoint, to: CGPoint, color: Color) -> some View {
        Path { path in
            path.move(to: from)
            path.addLine(to: to)
        }
        .stroke(color.opacity(0.38), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3, 3]))
    }

    @ViewBuilder
    private func routeNodes(_ geometry: RideEncounterRouteGeometry) -> some View {
        ForEach(clusters) { cluster in
            if cluster.moments.count > 1, expanded.contains(cluster.id) {
                ForEach(Array(cluster.moments.enumerated()), id: \.element.id) { index, _ in
                    let anchor = expandedAnchor(cluster, index: index)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(cluster.direction.color, lineWidth: 2))
                        .position(geometry.point(at: anchor).0)
                }
            } else {
                Circle()
                    .fill(Color.white)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(cluster.direction.color, lineWidth: 2))
                    .position(geometry.point(at: cluster.anchor).0)
            }
        }
    }

    @ViewBuilder
    private func avatarLayer(_ geometry: RideEncounterRouteGeometry, size: CGSize) -> some View {
        ForEach(clusters) { cluster in
            let primary = cluster.moments[0]
            let isGroup = cluster.moments.count > 1
            let isExpanded = isGroup && expanded.contains(cluster.id)
            let point = avatarPoint(
                geometry,
                anchor: cluster.anchor,
                direction: cluster.direction,
                distance: 46,
                size: size
            )

            if isExpanded {
                ForEach(Array(cluster.moments.enumerated()), id: \.element.id) { index, moment in
                    let anchor = expandedAnchor(cluster, index: index)
                    let expandedPoint = avatarPoint(
                        geometry,
                        anchor: anchor,
                        direction: cluster.direction,
                        distance: 46,
                        size: size
                    )
                    Button {
                        onOpen(moment.profile)
                    } label: {
                        RideEncounterAvatarNode(
                            profile: moment.profile,
                            direction: cluster.direction,
                            size: 40,
                            extraCount: 0
                        )
                    }
                    .buttonStyle(.plain)
                    .position(expandedPoint)
                    .transition(.scale(scale: 0.75).combined(with: .opacity))
                    .accessibilityLabel("查看 \(moment.profile.displayName) 的主页")
                }

                Button {
                    toggle(cluster.id)
                } label: {
                    RideEncounterLabelPill(
                        text: "\(primary.profile.alias)等 \(cluster.moments.count) 人",
                        color: cluster.direction.color,
                        chevron: "chevron.down",
                        width: 106
                    )
                }
                .buttonStyle(.plain)
                .position(
                    labelPoint(
                        avatar: avatarPoint(
                            geometry,
                            anchor: cluster.anchor,
                            direction: cluster.direction,
                            distance: 18,
                            size: size
                        ),
                        width: 106,
                        size: size
                    )
                )
            } else {
                Button {
                    if isGroup { toggle(cluster.id) } else { onOpen(primary.profile) }
                } label: {
                    RideEncounterAvatarNode(
                        profile: primary.profile,
                        direction: cluster.direction,
                        size: isGroup ? 46 : 42,
                        extraCount: isGroup ? cluster.moments.count - 1 : 0
                    )
                }
                .buttonStyle(.plain)
                .position(point)
                .accessibilityLabel(
                    isGroup
                    ? "展开 \(primary.profile.alias) 附近的 \(cluster.moments.count) 位骑友"
                    : "查看 \(primary.profile.displayName) 的主页"
                )

                let labelWidth: CGFloat = isGroup ? 106 : 78
                Button {
                    if isGroup { toggle(cluster.id) } else { onOpen(primary.profile) }
                } label: {
                    RideEncounterLabelPill(
                        text: isGroup ? "\(primary.profile.alias)等 \(cluster.moments.count) 人" : primary.profile.shortAlias,
                        color: cluster.direction.color,
                        chevron: isGroup ? "chevron.up" : nil,
                        width: labelWidth
                    )
                }
                .buttonStyle(.plain)
                .position(labelPoint(avatar: point, width: labelWidth, size: size))
            }
        }
    }

    private func chrome(size: CGSize) -> some View {
        VStack {
            HStack(alignment: .top) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Theme.success)
                        .frame(width: 6, height: 6)
                    Text("沿你的路线回看")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(Color.white.opacity(0.94)))

                Spacer(minLength: 8)

                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        expanded.removeAll()
                    }
                } label: {
                    Image(systemName: "scope")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.white.opacity(0.94)))
                }
                .buttonStyle(IconPressStyle())
                .accessibilityLabel("收起所有头像，回到路线全览")
            }

            Spacer()

            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    Circle().fill(Theme.success).frame(width: 6, height: 6)
                    Text("同向 \(sameCount)")
                }
                HStack(spacing: 5) {
                    Circle().fill(RideEncounterPalette.opposite).frame(width: 6, height: 6)
                    Text("对向 \(oppositeCount)")
                }
                Spacer(minLength: 6)
                Text("点头像看是谁")
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(Color.white.opacity(0.94)))
        }
        .padding(12)
        .allowsHitTesting(true)
    }

    private var emptyOverlay: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.2.slash")
                .font(.system(size: 20, weight: .light))
            Text("这一程没有记录到相遇")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 18)
        .frame(height: 74)
        .background(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).fill(Color.white.opacity(0.92)))
    }

    private func toggle(_ id: String) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            if expanded.contains(id) {
                expanded.remove(id)
            } else {
                expanded.insert(id)
            }
        }
    }

    private func expandedAnchor(_ cluster: RideEncounterCluster, index: Int) -> Double {
        let offset = Double(index) - Double(cluster.moments.count - 1) / 2
        return min(0.97, max(0.03, cluster.anchor + offset * 0.022))
    }

    private func avatarPoint(
        _ geometry: RideEncounterRouteGeometry,
        anchor: Double,
        direction: RideEncounterDirection,
        distance: CGFloat,
        size: CGSize
    ) -> CGPoint {
        let (point, tangent) = geometry.point(at: anchor)
        var nx = -tangent.dy
        var ny = tangent.dx
        let length = max(hypot(nx, ny), 0.001)
        nx /= length
        ny /= length
        if ny > 0 {
            nx = -nx
            ny = -ny
        }
        let sign: CGFloat = direction == .same ? 1 : -1
        return CGPoint(
            x: min(max(point.x + nx * distance * sign, 34), size.width - 34),
            y: min(max(point.y + ny * distance * sign, 76), size.height - 44)
        )
    }

    private func labelPoint(avatar: CGPoint, width: CGFloat, size: CGSize) -> CGPoint {
        let gap: CGFloat = 30
        var x = avatar.x + gap + width / 2
        if x + width / 2 > size.width - 8 {
            x = avatar.x - gap - width / 2
        }
        x = min(max(x, width / 2 + 8), size.width - width / 2 - 8)
        return CGPoint(x: x, y: avatar.y)
    }
}

private struct RideEncounterAvatarNode: View {
    let profile: RiderProfile
    let direction: RideEncounterDirection
    let size: CGFloat
    let extraCount: Int

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: size + 9, height: size + 9)
                .shadow(color: Color.black.opacity(0.10), radius: 6, y: 2)
            RiderAvatarView(profile: profile, size: size)
            Circle()
                .stroke(direction.color, lineWidth: 2.5)
                .frame(width: size + 3, height: size + 3)
            if extraCount > 0 {
                Text("+\(extraCount)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(Theme.textPrimary))
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .offset(x: size * 0.36, y: size * 0.34)
            }
        }
        .frame(width: size + 20, height: size + 20)
    }
}

/// 总结页入口里的叠放头像，只做预览，不承载点击。
struct RideEncounterPreviewAvatar: View {
    let profile: RiderProfile
    let direction: RideEncounterDirection
    var size: CGFloat = 46

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: size, height: size)
            RiderAvatarView(profile: profile, size: max(size - 6, 12))
            Circle()
                .stroke(direction.color, lineWidth: 2)
                .frame(width: max(size - 3, 10), height: max(size - 3, 10))
        }
        .accessibilityHidden(true)
    }
}

private struct RideEncounterLabelPill: View {
    let text: String
    let color: Color
    var chevron: String?
    let width: CGFloat

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let chevron {
                Image(systemName: chevron)
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 7)
        .frame(width: width, height: 22)
        .background(Capsule().fill(Color.white.opacity(0.95)))
        .overlay(Capsule().stroke(Color.black.opacity(0.05), lineWidth: 0.5))
    }
}

private struct RideEncounterChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn ? Color.white : Theme.textPrimary)
                .padding(.horizontal, 13)
                .frame(height: 36)
                .background(isOn ? Theme.textPrimary : Color.white)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(isOn ? Color.clear : RideEncounterPalette.stroke, lineWidth: 1)
                )
        }
        .buttonStyle(SolidPressStyle())
    }
}

// MARK: - 路面与路线几何

private struct RideEncounterMapBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                RideEncounterPalette.map
                Ellipse()
                    .fill(Theme.success.opacity(0.08))
                    .frame(width: size.width * 0.52, height: size.height * 0.30)
                    .position(x: size.width * 0.16, y: size.height * 0.10)
                Ellipse()
                    .fill(Theme.success.opacity(0.05))
                    .frame(width: size.width * 0.42, height: size.height * 0.22)
                    .position(x: size.width * 0.88, y: size.height * 0.58)

                road([(0.00, 0.26), (0.30, 0.22), (0.58, 0.24), (1.00, 0.16)], width: 17, size: size)
                road([(0.10, 1.00), (0.34, 0.72), (0.55, 0.52), (1.00, 0.40)], width: 12, size: size)
                road([(0.66, 0.00), (0.60, 0.26), (0.50, 0.56), (0.44, 1.00)], width: 10, size: size)
                road([(0.00, 0.62), (0.26, 0.68), (0.48, 0.84), (0.72, 1.00)], width: 9, size: size)
                road([(0.30, 0.00), (0.26, 0.24), (0.16, 0.52), (0.08, 0.90)], width: 8, size: size)
                road([(0.00, 0.86), (0.22, 0.82), (0.46, 0.76), (0.72, 0.62)], width: 7, size: size)
            }
        }
        .allowsHitTesting(false)
    }

    private func road(_ points: [(CGFloat, CGFloat)], width: CGFloat, size: CGSize) -> some View {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: CGPoint(x: first.0 * size.width, y: first.1 * size.height))
            for point in points.dropFirst() {
                path.addLine(to: CGPoint(x: point.0 * size.width, y: point.1 * size.height))
            }
        }
        .stroke(
            Color.white.opacity(0.86),
            style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        )
    }
}

private struct RideEncounterRouteGeometry {
    let points: [CGPoint]
    private let accumulated: [CGFloat]
    let total: CGFloat

    init(size: CGSize) {
        let unit: [CGPoint] = [
            CGPoint(x: 0.03, y: 0.97),
            CGPoint(x: 0.11, y: 0.83),
            CGPoint(x: 0.22, y: 0.74),
            CGPoint(x: 0.31, y: 0.66),
            CGPoint(x: 0.28, y: 0.55),
            CGPoint(x: 0.40, y: 0.48),
            CGPoint(x: 0.51, y: 0.46),
            CGPoint(x: 0.58, y: 0.34),
            CGPoint(x: 0.69, y: 0.29),
            CGPoint(x: 0.76, y: 0.19),
            CGPoint(x: 0.85, y: 0.11)
        ]
        let dense = Self.smoothed(unit, samples: 22)
        let minX: CGFloat = 14
        let maxX = max(minX + 1, size.width - 14)
        let minY: CGFloat = 64
        let maxY = max(minY + 1, size.height - 28)
        let mapped = dense.map { point in
            CGPoint(
                x: minX + point.x * (maxX - minX),
                y: minY + point.y * (maxY - minY)
            )
        }
        points = mapped

        var lengths: [CGFloat] = [0]
        var distance: CGFloat = 0
        if mapped.count > 1 {
            for index in 1..<mapped.count {
                distance += hypot(mapped[index].x - mapped[index - 1].x, mapped[index].y - mapped[index - 1].y)
                lengths.append(distance)
            }
        }
        accumulated = lengths
        total = max(distance, 1)
    }

    func point(at anchor: Double) -> (CGPoint, CGVector) {
        guard points.count > 1 else {
            return (points.first ?? .zero, CGVector(dx: 1, dy: 0))
        }
        let clamped = min(1, max(0, anchor))
        let target = CGFloat(clamped) * total
        var index = 1
        while index < accumulated.count - 1, accumulated[index] < target {
            index += 1
        }
        let previous = accumulated[index - 1]
        let current = accumulated[index]
        let fraction = min(1, max(0, (target - previous) / max(current - previous, 0.001)))
        let a = points[index - 1]
        let b = points[index]
        let point = CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = max(hypot(dx, dy), 0.001)
        return (point, CGVector(dx: dx / length, dy: dy / length))
    }

    private static func smoothed(_ points: [CGPoint], samples: Int) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var result: [CGPoint] = []
        for index in 0..<(points.count - 1) {
            let p0 = points[max(0, index - 1)]
            let p1 = points[index]
            let p2 = points[index + 1]
            let p3 = points[min(points.count - 1, index + 2)]
            for sample in 0..<samples {
                let t = CGFloat(sample) / CGFloat(samples)
                let t2 = t * t
                let t3 = t2 * t
                let x = 0.5 * ((2 * p1.x) + (-p0.x + p2.x) * t
                    + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2
                    + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3)
                let y = 0.5 * ((2 * p1.y) + (-p0.y + p2.y) * t
                    + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2
                    + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3)
                result.append(CGPoint(x: x, y: y))
            }
        }
        if let last = points.last { result.append(last) }
        return result
    }
}

// MARK: - 筛选 / 明细

private struct RideEncounterFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: RideEncounterFilter
    let moments: [RideEncounterMoment]
    let startedAt: Date
    let durationS: Int

    @State private var draft = RideEncounterFilter()

    private var repeatCount: Int { moments.filter { $0.passIndex > 1 }.count }
    private var sameCount: Int { moments.filter { $0.direction == .same }.count }
    private var oppositeCount: Int { moments.filter { $0.direction == .opposite }.count }

    private var featureOptions: [(String, Int)] {
        let order = ["山路", "复古", "夜骑", "长途", "通勤", "全能"]
        var counts: [String: Int] = [:]
        for moment in moments { counts[moment.feature, default: 0] += 1 }
        return order.compactMap { name in
            guard let count = counts[name], count > 0 else { return nil }
            return (name, count)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("筛选")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Button("重置") {
                    draft = RideEncounterFilter()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.routeSignal)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 16)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    filterSection(title: "时间") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach([RideEncounterFilter.Window.all, .firstHalf, .secondHalf], id: \.rawValue) { window in
                                RideEncounterChip(
                                    title: windowTitle(window),
                                    isOn: draft.window == window
                                ) {
                                    draft.window = window
                                }
                            }
                        }
                    }

                    filterSection(title: "方向") {
                        HStack(spacing: 8) {
                            RideEncounterChip(title: "全部 \(moments.count)", isOn: draft.direction == .all) {
                                draft.direction = .all
                            }
                            RideEncounterChip(title: "同向 \(sameCount)", isOn: draft.direction == .same) {
                                draft.direction = .same
                            }
                            RideEncounterChip(title: "对向 \(oppositeCount)", isOn: draft.direction == .opposite) {
                                draft.direction = .opposite
                            }
                        }
                    }

                    filterSection(title: "特征") {
                        flowChips([
                            ("第 2 次同路", repeatCount, draft.repeatOnly, {
                                draft.repeatOnly.toggle()
                            })
                        ] + featureOptions.map { option in
                            (option.0, option.1, draft.feature == option.0, {
                                draft.feature = draft.feature == option.0 ? nil : option.0
                            })
                        })
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }

            Button {
                filter = draft
                dismiss()
            } label: {
                Text("查看 \(draft.count(in: moments)) 人")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Theme.textPrimary)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            }
            .buttonStyle(SolidPressStyle())
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
        .background(Theme.background)
        .presentationDetents([.fraction(0.78)])
        .presentationDragIndicator(.visible)
        .onAppear { draft = filter }
    }

    private func filterSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func flowChips(_ items: [(String, Int, Bool, () -> Void)]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 82), spacing: 8, alignment: .leading)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                RideEncounterChip(title: "\(item.0) \(item.1)", isOn: item.2, action: item.3)
            }
        }
    }

    private func windowTitle(_ window: RideEncounterFilter.Window) -> String {
        let end = startedAt.addingTimeInterval(TimeInterval(durationS))
        let mid = startedAt.addingTimeInterval(TimeInterval(durationS / 2))
        switch window {
        case .all: return "全程"
        case .firstHalf:
            return "前半程 \(RideEncounterFormat.clock(startedAt))–\(RideEncounterFormat.clock(mid))"
        case .secondHalf:
            return "后半程 \(RideEncounterFormat.clock(mid))–\(RideEncounterFormat.clock(end))"
        }
    }
}

private struct RideEncounterDetailSheet: View {
    let route: Route
    let moments: [RideEncounterMoment]
    let startedAt: Date

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("相遇明细")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("\(route.name)  \(moments.count) 人  按相遇先后排列")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white))
                }
                .buttonStyle(IconPressStyle())
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 14)

            if moments.isEmpty {
                Spacer()
                DesignEmptyState(
                    icon: "person.2.slash",
                    title: "没有符合条件的相遇",
                    message: "调整筛选后再看看"
                )
                Spacer()
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(moments) { moment in
                            NavigationLink {
                                RiderProfileView(profile: moment.profile)
                            } label: {
                                detailRow(moment)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
            }
        }
        .background(Theme.background)
    }

    private func detailRow(_ moment: RideEncounterMoment) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.white)
                    .frame(width: 50, height: 50)
                RiderAvatarView(profile: moment.profile, size: 44)
                Circle()
                    .stroke(moment.direction.color, lineWidth: 2)
                    .frame(width: 47, height: 47)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(moment.profile.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(moment.direction.title)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(moment.direction.color)
                        .padding(.horizontal, 5)
                        .frame(height: 17)
                        .background(Capsule().fill(moment.direction.color.opacity(0.12)))
                }
                Text("\(RideEncounterFormat.clock(startedAt, minutes: moment.minutesIntoRide)) 相遇，同路 \(moment.overlapMinutes) 分钟")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 5) {
                    if moment.passIndex > 1 {
                        Text("第 \(moment.passIndex) 次同路")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(Capsule().fill(RideEncounterPalette.stroke.opacity(0.8)))
                    }
                    Text(moment.feature)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Capsule().fill(RideEncounterPalette.stroke.opacity(0.8)))
                }
            }

            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.chevron)
        }
        .padding(12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(RideEncounterPalette.stroke, lineWidth: 1)
        )
    }
}
