import SwiftUI

/// 匿名骑友主页：只展示汇总画像。
/// 没有出发地、没有坐标、没有实时状态，也没有任何联系入口。
struct RiderProfileView: View {
    @Environment(AuthManager.self) private var auth

    let profile: RiderProfile
    var isSelf: Bool = false

    @State private var store = RiderProfileStore.shared
    @State private var totals: MyTotals?

    private struct MyTotals: Equatable {
        var totalKm: Double
        var rideCount: Int
        var totalSeconds: Int
    }

    private var shown: RiderProfile {
        isSelf ? store.me : profile
    }

    private var totalKm: Double {
        if isSelf, let totals { return totals.totalKm }
        return shown.totalKm
    }

    private var avgSpeed: Double {
        if isSelf, let totals, totals.totalSeconds > 0 {
            return totals.totalKm / (Double(totals.totalSeconds) / 3_600)
        }
        return shown.avgSpeedKmh
    }

    private var rideCount: Int? {
        isSelf ? totals?.rideCount : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            DesignPageHeader(title: isSelf ? "我的匿名主页" : "骑友主页")
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    identityHeader
                    mileageHero
                    HStack(alignment: .top, spacing: 12) {
                        speedCard
                        badgeCard
                    }
                    personaCard
                    footprintCard
                    if isSelf {
                        NavigationLink {
                            RiderProfileEditView()
                        } label: {
                            HStack(spacing: 6) {
                                Text("编辑匿名主页")
                                Spacer(minLength: 8)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(SolidPressStyle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 118)
            }
        }
        .task {
            guard isSelf else { return }
            await loadMyTotals()
        }
        .background(Color.white)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: - v7 骑行档案

    /// 身份信息不再包一层厚卡片，避免和下面的数据卡抢层级。
    private var identityHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                RiderAvatarView(profile: shown, size: 68)
                    .overlay(Circle().stroke(Color.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.10), radius: 10, y: 4)

                VStack(alignment: .leading, spacing: 5) {
                    Text(shown.displayName)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)

                    Text("\(shown.numberText)  匿名骑友")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)

                    HStack(spacing: 6) {
                        tagChip(shown.style.title, filled: true)
                        if shown.vehicleType != shown.style.title {
                            tagChip(shown.vehicleType, filled: false)
                        }
                    }
                    .padding(.top, 1)
                }

                Spacer(minLength: 0)
            }

            if isSelf && !shown.isVisible {
                HStack(spacing: 7) {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("主页已隐藏，只有你自己能看到")
                        .font(.system(size: 12))
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(Theme.bandBackground)
                .clipShape(Capsule())
            }
        }
    }

    /// 累计里程是整页唯一的主数字：
    /// 大号读数 + 下一段位进度，替代原来的四宫格数字。
    private var mileageHero: some View {
        let target = nextMileageTarget
        let progress = target > 0 ? min(max(totalKm / target, 0), 1) : 0
        let remaining = max(target - totalKm, 0)

        return ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.11, blue: 0.13),
                         Color(red: 0.055, green: 0.06, blue: 0.075)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RiderHeroTexture()
                .opacity(0.9)

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        Text("累计里程")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.60))

                        Text("\(mileageLevel.name) Lv.\(mileageLevel.level)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.86))
                            .padding(.horizontal, 8)
                            .frame(height: 21)
                            .background(Color.white.opacity(0.10))
                            .clipShape(Capsule())
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(totalKmText)
                            .font(NumericType.display(46))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.62)
                        Text("km")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.52))
                    }

                    Text(heroCaption)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.58))
                        .lineLimit(1)
                }

                Spacer(minLength: 16)

                VStack(spacing: 8) {
                    GeometryReader { proxy in
                        let width = max(proxy.size.width, 1)
                        let fillWidth = max(8, width * CGFloat(progress))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.16))
                                .frame(height: 4)
                            Capsule()
                                .fill(LinearGradient(
                                    colors: [Theme.success.opacity(0.72), Theme.success],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ))
                                .frame(width: fillWidth, height: 4)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 8, height: 8)
                                .offset(x: max(0, fillWidth - 4))
                        }
                        .frame(maxHeight: .infinity, alignment: .center)
                    }
                    .frame(height: 9)

                    HStack(spacing: 8) {
                        Text("0 km")
                        Spacer(minLength: 8)
                        Text("\(meterText(target)) km")
                    }
                    .font(NumericType.display(9))
                    .foregroundStyle(Color.white.opacity(0.42))

                    HStack(spacing: 8) {
                        Text("距下一段位 \(meterText(remaining)) km")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.70))
                        Spacer(minLength: 8)
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(NumericType.display(11))
                            .foregroundStyle(Theme.success)
                    }
                }
            }
            .padding(20)
        }
        .frame(height: 204)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "累计里程 \(totalKmText) 公里，\(mileageLevel.name)，距下一段位 \(meterText(remaining)) 公里"
        )
    }

    private var heroCaption: String {
        if let rideCount {
            return "\(rideCount) 次骑行  ·  \(shown.vehicleType)"
        }
        return "\(shown.areas.count) 个常跑片区  ·  \(shown.vehicleType)"
    }

    private var speedCard: some View {
        let normalized = min(max(avgSpeed / 60, 0), 1)
        return VStack(alignment: .leading, spacing: 0) {
            Text("平均速度")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(avgSpeedText)
                    .font(NumericType.display(30))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("km/h")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.top, 7)

            Spacer(minLength: 8)

            VStack(spacing: 6) {
                GeometryReader { proxy in
                    let width = max(proxy.size.width, 1)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Theme.separator)
                            .frame(height: 4)
                        Capsule()
                            .fill(Theme.textPrimary)
                            .frame(width: max(5, width * CGFloat(normalized)), height: 4)
                        Circle()
                            .fill(Theme.textPrimary)
                            .frame(width: 9, height: 9)
                            .offset(x: max(0, width * CGFloat(normalized) - 4.5))
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(height: 10)

                HStack {
                    Text("0")
                    Spacer(minLength: 4)
                    Text("60")
                }
                .font(NumericType.display(9))
                .foregroundStyle(Theme.textTertiary)
            }

            Text(speedLabel)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 7)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 156)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("平均速度 \(avgSpeedText) 公里每小时，\(speedLabel)")
    }

    private var badgeCard: some View {
        let filled = min(max(shown.badgeCount, 0), 20)
        return VStack(alignment: .leading, spacing: 0) {
            Text("路线徽章")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(shown.badgeCount)")
                    .font(NumericType.display(30))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text("枚")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.top, 7)

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<5, id: \.self) { column in
                            let index = row * 5 + column
                            Circle()
                                .fill(index < filled ? Theme.textPrimary : Theme.hairlineStrong)
                                .frame(width: 6, height: 6)
                        }
                    }
                }
            }

            Text("已解锁 \(filled) / 20")
                .font(NumericType.display(10))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 7)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 156)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("路线徽章 \(shown.badgeCount) 枚")
    }

    private var personaCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("骑行画像")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text("相对水平")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }

            RiderRadarChart(axes: personaAxes)
                .frame(height: 238)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "骑行画像，里程 \(totalKmText) 公里，平均速度 \(avgSpeedText) 公里每小时，徽章 \(shown.badgeCount) 枚，擦肩 \(shown.passCount) 次"
        )
    }

    private var personaAxes: [RiderRadarAxis] {
        [
            RiderRadarAxis(label: "里程", valueText: totalKmText, value: totalKm / 50_000),
            RiderRadarAxis(label: "均速", valueText: avgSpeedText, value: avgSpeed / 60),
            RiderRadarAxis(label: "徽章", valueText: "\(shown.badgeCount)", value: Double(shown.badgeCount) / 20),
            RiderRadarAxis(label: "擦肩", valueText: "\(shown.passCount)", value: Double(shown.passCount) / 20)
        ]
    }

    private var footprintCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("常跑片区")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text("\(shown.areas.count) 个")
                    .font(NumericType.display(11))
                    .foregroundStyle(Theme.textSecondary)
            }

            if shown.areas.isEmpty {
                Text(isSelf ? "还没选择常跑片区，可在编辑主页时补充" : "这位骑友还没公开常跑片区")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 8) {
                    ForEach(Array(shown.areas.prefix(3)), id: \.self) { area in
                        HStack(spacing: 6) {
                            Image(systemName: "location.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text(area)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if shown.areas.count > 3 {
                        Text("+\(shown.areas.count - 3)")
                            .font(NumericType.display(11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 9, weight: .semibold))
                Text("只到区级，不含具体地点、出发地与联系方式")
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .foregroundStyle(Theme.textTertiary)
        }
        .padding(16)
        .wellwayBandCard()
    }

    // MARK: - 文案与数据

    private var totalKmText: String {
        guard totalKm > 0 else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: totalKm)) ?? String(format: "%.0f", totalKm)
    }

    private var avgSpeedText: String {
        guard avgSpeed > 0 else { return "—" }
        return String(format: "%.1f", avgSpeed)
    }

    private var mileageLevel: (name: String, level: Int) {
        switch totalKm {
        case ..<1_000: return ("初上路", 1)
        case ..<5_000: return ("城市骑手", 2)
        case ..<10_000: return ("周末骑士", 3)
        case ..<20_000: return ("长途骑手", 4)
        case ..<50_000: return ("资深骑手", 5)
        default: return ("公路传奇", 6)
        }
    }

    private var nextMileageTarget: Double {
        let milestones: [Double] = [5_000, 10_000, 20_000, 50_000, 100_000, 200_000]
        if let next = milestones.first(where: { totalKm < $0 }) {
            return next
        }
        return max(ceil(totalKm / 100_000) * 100_000, 200_000)
    }

    private var speedLabel: String {
        switch avgSpeed {
        case ..<20: return "从容巡航"
        case ..<30: return "城市节奏"
        case ..<40: return "稳定快骑"
        default: return "高速巡航"
        }
    }

    private func meterText(_ value: Double) -> String {
        guard value > 0 else { return "0" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.0f", value)
    }

    private func tagChip(_ text: String, filled: Bool) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(filled ? Color.white : Theme.textSecondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(filled ? Color.black : Theme.lightField)
            .clipShape(Capsule())
    }

    @MainActor
    private func loadMyTotals() async {
        guard let uid = auth.user?.id else { return }
        struct Row: Decodable {
            let distanceM: Int
            let durationS: Int
            enum CodingKeys: String, CodingKey {
                case distanceM = "distance_m"
                case durationS = "duration_s"
            }
        }
        guard let rows: [Row] = try? await auth.client
            .from("ride_records")
            .select("distance_m, duration_s")
            .eq("user_id", value: uid)
            .eq("status", value: "completed")
            .execute()
            .value else { return }

        totals = MyTotals(
            totalKm: rows.reduce(0.0) { $0 + Double($1.distanceM) / 1_000 },
            rideCount: rows.count,
            totalSeconds: rows.reduce(0) { $0 + max(0, $1.durationS) }
        )
    }
}

// MARK: - 骑行画像雷达图

private struct RiderRadarAxis {
    let label: String
    let valueText: String
    let value: Double
}

private struct RiderRadarPolygon: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        guard values.count >= 3 else { return Path() }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = RiderRadarGeometry.radius(in: rect.size)
        var path = Path()
        for index in values.indices {
            let point = RiderRadarGeometry.point(
                index: index,
                count: values.count,
                fraction: min(max(values[index], 0), 1),
                center: center,
                radius: radius
            )
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }
}

private enum RiderRadarGeometry {
    static func radius(in size: CGSize) -> CGFloat {
        min(size.width * 0.315, size.height * 0.29)
    }

    static func point(
        index: Int,
        count: Int,
        fraction: CGFloat,
        center: CGPoint,
        radius: CGFloat
    ) -> CGPoint {
        let angle = -Double.pi / 2 + (Double(index) * 2 * Double.pi / Double(max(count, 3)))
        return CGPoint(
            x: center.x + CGFloat(cos(angle)) * radius * fraction,
            y: center.y + CGFloat(sin(angle)) * radius * fraction
        )
    }
}

private struct RiderRadarChart: View {
    let axes: [RiderRadarAxis]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = RiderRadarGeometry.radius(in: size)

            ZStack {
                ForEach(0..<4, id: \.self) { level in
                    RiderRadarPolygon(
                        values: Array(
                            repeating: Double(level + 1) / 4.0,
                            count: axes.count
                        )
                    )
                    .stroke(
                        level == 3 ? Theme.separator : Theme.hairlineStrong.opacity(0.72),
                        lineWidth: level == 3 ? 1.2 : 0.8
                    )
                }

                ForEach(axes.indices, id: \.self) { index in
                    Path { path in
                        path.move(to: center)
                        path.addLine(to: RiderRadarGeometry.point(
                            index: index,
                            count: axes.count,
                            fraction: 1,
                            center: center,
                            radius: radius
                        ))
                    }
                    .stroke(Theme.hairlineStrong.opacity(0.9), lineWidth: 0.8)
                }

                RiderRadarPolygon(values: axes.map(\.value))
                    .fill(Theme.textPrimary.opacity(0.075))

                RiderRadarPolygon(values: axes.map(\.value))
                    .stroke(Theme.textPrimary, lineWidth: 1.6)

                ForEach(axes.indices, id: \.self) { index in
                    Circle()
                        .fill(Theme.success)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .position(RiderRadarGeometry.point(
                            index: index,
                            count: axes.count,
                            fraction: min(max(axes[index].value, 0), 1),
                            center: center,
                            radius: radius
                        ))
                }

                ForEach(axes.indices, id: \.self) { index in
                    VStack(spacing: 1) {
                        Text(axes[index].label)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textSecondary)
                        Text(axes[index].valueText)
                            .font(NumericType.display(11))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(width: 58)
                    .position(RiderRadarGeometry.point(
                        index: index,
                        count: axes.count,
                        fraction: 1,
                        center: center,
                        radius: radius + 27
                    ))
                }
            }
        }
    }
}

/// 深色里程卡上的等高线纹理，给纯色底一点道路与地形感。
private struct RiderHeroTexture: View {
    var body: some View {
        Canvas { context, size in
            let lineColor = GraphicsContext.Shading.color(Color.white.opacity(0.055))
            for index in 0..<5 {
                let baseY = size.height * 0.48 + CGFloat(index) * 19
                var path = Path()
                path.move(to: CGPoint(x: -24, y: baseY + 16))
                path.addCurve(
                    to: CGPoint(x: size.width + 24, y: baseY - 10),
                    control1: CGPoint(x: size.width * 0.26, y: baseY - 34),
                    control2: CGPoint(x: size.width * 0.58, y: baseY + 42)
                )
                context.stroke(path, with: lineColor, lineWidth: 1)
            }

            var ring = Path()
            ring.addEllipse(in: CGRect(
                x: size.width - 118,
                y: -76,
                width: 210,
                height: 210
            ))
            context.stroke(ring, with: lineColor, lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 编辑匿名主页

struct RiderProfileEditView: View {
    @State private var store = RiderProfileStore.shared

    private let avatarColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            DesignPageHeader(title: "编辑匿名主页")
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    avatarSection
                    aliasSection
                    styleSection
                    vehicleSection
                    areaSection
                    visibilitySection
                    noteSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var avatarSection: some View {
        section("预设头像") {
            LazyVGrid(columns: avatarColumns, spacing: 14) {
                ForEach(RiderAvatarStyle.allCases) { style in
                    Button {
                        Haptics.selection()
                        store.me.avatar = style
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .fill(LinearGradient(
                                        colors: style.gradient,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ))
                                Image(systemName: style.symbol)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.92))
                            }
                            .frame(width: 56, height: 56)
                            .overlay {
                                Circle()
                                    .stroke(store.me.avatar == style ? Color.black : Color.clear, lineWidth: 2)
                                    .padding(-3)
                            }
                            Text(style.title)
                                .font(.system(size: 11))
                                .foregroundStyle(store.me.avatar == style ? Theme.textPrimary : Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SolidPressStyle())
                }
            }
            Text("只提供预设头像，不支持上传照片")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
                .padding(.top, 2)
        }
    }

    private var aliasSection: some View {
        section("化名") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.me.displayName)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(store.me.numberText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 8)
                Button {
                    Haptics.selection()
                    store.randomizeAlias()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                        Text("换一个")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Theme.lightField)
                    .clipShape(Capsule())
                }
                .buttonStyle(SolidPressStyle())
            }
            Text("化名由系统从词库随机生成，不能自己填写")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private var styleSection: some View {
        section("骑行风格") {
            chipGrid(RideStyleTag.allCases.map(\.title), selected: store.me.style.title) { title in
                if let tag = RideStyleTag.allCases.first(where: { $0.title == title }) {
                    store.me.style = tag
                }
            }
        }
    }

    private var vehicleSection: some View {
        section("常骑车型") {
            chipGrid(RiderProfileVocabulary.vehicleTypes, selected: store.me.vehicleType) { title in
                store.me.vehicleType = title
            }
        }
    }

    private var areaSection: some View {
        section("常跑片区") {
            chipGrid(RiderProfileVocabulary.areas, selected: nil, multiSelected: store.me.areas) { title in
                if let index = store.me.areas.firstIndex(of: title) {
                    store.me.areas.remove(at: index)
                } else if store.me.areas.count < 3 {
                    store.me.areas.append(title)
                }
            }
            Text("最多选择 3 个，只展示到区级，不会暴露具体地点")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private var visibilitySection: some View {
        HStack(spacing: 12) {
            Image(systemName: store.me.isVisible ? "eye.fill" : "eye.slash.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 38, height: 38)
                .background(Theme.lightField)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("主页可见")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(store.me.isVisible ? "同路线骑友可以点开你的匿名主页" : "关闭后不出现在任何名单和主页里")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $store.me.isVisible)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Theme.textPrimary)
                .accessibilityLabel("匿名主页可见")
        }
        .padding(14)
        .background(Theme.bandBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var noteSection: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .padding(.top, 1)
            Text("匿名主页不包含出发地、实时位置与联系方式，也不提供私信。所有修改即时保存在本机。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            content()
        }
    }

    private func chipGrid(
        _ items: [String],
        selected: String?,
        multiSelected: [String] = [],
        action: @escaping (String) -> Void
    ) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 74), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(items, id: \.self) { item in
                let isOn = multiSelected.contains(item) || selected == item
                Button {
                    Haptics.selection()
                    action(item)
                } label: {
                    Text(item)
                        .font(.system(size: 13, weight: isOn ? .semibold : .regular))
                        .foregroundStyle(isOn ? Color.white : Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(isOn ? Color.black : Theme.lightField)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(SolidPressStyle())
            }
        }
    }
}
