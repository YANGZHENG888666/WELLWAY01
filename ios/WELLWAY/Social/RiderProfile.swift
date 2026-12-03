import SwiftUI

// MARK: - 匿名骑手档案

/// 对向页只允许露出「化名 + 预设头像 + 汇总画像」。
/// 档案里没有任何账号、手机号、坐标、起点终点字段，头像也不支持上传。
/// 他人的档案后续由后端匿名接口下发；当前按路线与序号稳定派生，
/// 保证同一条线每次进入看到的是同一批人，不会「刷新就换一批」。
enum RiderAvatarStyle: String, CaseIterable, Codable, Identifiable, Hashable {
    case ridge, dusk, canyon, coast, night, asphalt, meadow, amber

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ridge: return "山脊"
        case .dusk: return "暮色"
        case .canyon: return "峡谷"
        case .coast: return "海风"
        case .night: return "夜航"
        case .asphalt: return "柏油"
        case .meadow: return "草甸"
        case .amber: return "暖灯"
        }
    }

    var symbol: String {
        switch self {
        case .ridge: return "mountain.2.fill"
        case .dusk: return "sun.horizon.fill"
        case .canyon: return "road.lanes"
        case .coast: return "wind"
        case .night: return "moon.stars.fill"
        case .asphalt: return "circle.grid.cross.fill"
        case .meadow: return "leaf.fill"
        case .amber: return "flame.fill"
        }
    }

    /// 莫兰迪色系，避免匿名头像抢掉页面主角。
    var gradient: [Color] {
        switch self {
        case .ridge:
            return [Color(red: 0.20, green: 0.26, blue: 0.30),
                    Color(red: 0.33, green: 0.41, blue: 0.46)]
        case .dusk:
            return [Color(red: 0.36, green: 0.30, blue: 0.45),
                    Color(red: 0.56, green: 0.45, blue: 0.60)]
        case .canyon:
            return [Color(red: 0.47, green: 0.32, blue: 0.25),
                    Color(red: 0.66, green: 0.50, blue: 0.40)]
        case .coast:
            return [Color(red: 0.23, green: 0.36, blue: 0.42),
                    Color(red: 0.38, green: 0.55, blue: 0.60)]
        case .night:
            return [Color(red: 0.13, green: 0.15, blue: 0.22),
                    Color(red: 0.26, green: 0.30, blue: 0.42)]
        case .asphalt:
            return [Color(red: 0.28, green: 0.29, blue: 0.31),
                    Color(red: 0.45, green: 0.46, blue: 0.48)]
        case .meadow:
            return [Color(red: 0.27, green: 0.38, blue: 0.29),
                    Color(red: 0.44, green: 0.56, blue: 0.42)]
        case .amber:
            return [Color(red: 0.48, green: 0.35, blue: 0.20),
                    Color(red: 0.68, green: 0.53, blue: 0.34)]
        }
    }
}

enum RideStyleTag: String, CaseIterable, Codable, Identifiable, Hashable {
    case mountain, commute, touring, retro, night, allRound

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mountain: return "跑山"
        case .commute: return "通勤"
        case .touring: return "长途"
        case .retro: return "复古"
        case .night: return "夜骑"
        case .allRound: return "全能"
        }
    }
}

/// 一个人在前台能看到的全部信息。这里刻意只有汇总值：
/// 常跑片区只到区级，没有具体地点、没有出发地、没有时间线。
struct RiderProfile: Codable, Identifiable, Hashable {
    var id: String
    var alias: String
    var number: Int
    var avatar: RiderAvatarStyle
    var style: RideStyleTag
    var years: Int
    var totalKm: Double
    var avgSpeedKmh: Double
    var areas: [String]
    var vehicleType: String
    var badgeCount: Int
    var passCount: Int
    var isVisible: Bool

    var displayName: String { "\(alias) \(String(format: "%02d", number))" }
    var shortAlias: String { String(format: "%@ %02d", alias, number) }
    /// 头像下方的短标签：只给化名与序号，不拼接任何身份信息。
    var statusLabel: String { shortAlias }
    var numberText: String { String(format: "#%04d", number * 37 % 9_999) }
}

enum RiderProfileVocabulary {
    /// 化名只从词库拼，不允许自填：自填昵称是骚扰和擦边的第一入口。
    static let prefixes = [
        "夜航", "弯道", "山道", "西线", "逆风", "长坡",
        "早班", "远灯", "雨后", "苔石", "午后", "北岭",
        "碎石", "旧路", "晨雾", "无名", "山风", "低速"
    ]

    /// 常跑片区只到区级，不允许出现具体地标、起点或路段。
    static let areas = [
        "门头沟", "怀柔", "延庆", "昌平", "房山",
        "海淀", "朝阳", "顺义", "密云", "平谷", "通州", "大兴"
    ]

    static let vehicleTypes = ["跨骑", "踏板", "复古", "巡航", "拉力", "街车"]
}

@Observable
final class RiderProfileStore {
    static let shared = RiderProfileStore()
    private static let storageKey = "wellway.rider.profile.v1"

    /// 自己的档案。编辑页只改标签与头像，统计数据由本机骑行记录汇总。
    var me: RiderProfile {
        didSet { persist() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(RiderProfile.self, from: data) {
            me = decoded
        } else {
            me = Self.makeSelf()
        }
    }

    func randomizeAlias() {
        var generator = RiderSeededGenerator(seed: UInt64(Date().timeIntervalSince1970 * 1_000))
        me.alias = RiderProfileVocabulary.prefixes[generator.int(0...(RiderProfileVocabulary.prefixes.count - 1))]
        me.number = generator.int(1...99)
    }

    func persist() {
        guard let data = try? JSONEncoder().encode(me) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    static func makeSelf() -> RiderProfile {
        var generator = RiderSeededGenerator(seed: UInt64(Date().timeIntervalSince1970 * 1_000))
        return RiderProfile(
            id: UUID().uuidString,
            alias: RiderProfileVocabulary.prefixes[generator.int(0...(RiderProfileVocabulary.prefixes.count - 1))],
            number: generator.int(1...99),
            avatar: RiderAvatarStyle.allCases[generator.int(0...(RiderAvatarStyle.allCases.count - 1))],
            style: .mountain,
            years: 1,
            totalKm: 0,
            avgSpeedKmh: 0,
            areas: [],
            vehicleType: RiderProfileVocabulary.vehicleTypes[0],
            badgeCount: 0,
            passCount: 0,
            isVisible: true
        )
    }
}

/// 同一条路线、同一个位置每次派生同一个人，避免列表在刷新时跳来跳去。
enum RiderDirectory {
    /// `seedSalt` 让同一路线的不同场次拿到不同的一批匿名骑友，
    /// 但同一场次内（同一个 salt）始终稳定，不会刷新就换人。
    static func roster(routeId: Int?, count: Int, limit: Int = 6, seedSalt: UInt64 = 0) -> [RiderProfile] {
        let total = max(0, min(count, limit))
        guard total > 0 else { return [] }
        let base = UInt64(bitPattern: Int64(routeId ?? 0)) &* 1_000_003 &+ 0x9E37 &+ seedSalt
        var roster: [RiderProfile] = []
        var usedNames = Set<String>()
        var index = 0
        while roster.count < total {
            var attempt = 0
            var rider = profile(seed: base &+ UInt64(index) &* 7_919)
            // 化名与序号都来自有限词库，少量样本也可能撞名。
            // 同一批骑友里重复姓名会被误读为「同一个人出现了两次」，因此稳定地顺延种子。
            while usedNames.contains(rider.displayName) {
                attempt += 1
                rider = profile(seed: base &+ UInt64(index) &* 7_919 &+ UInt64(attempt) &* 104_729)
            }
            usedNames.insert(rider.displayName)
            roster.append(rider)
            index += 1
        }
        return roster
    }

    static func profile(seed: UInt64) -> RiderProfile {
        var generator = RiderSeededGenerator(seed: seed)
        let avatar = RiderAvatarStyle.allCases[generator.int(0...(RiderAvatarStyle.allCases.count - 1))]
        let style = RideStyleTag.allCases[generator.int(0...(RideStyleTag.allCases.count - 1))]
        let areas = pickAreas(&generator)
        return RiderProfile(
            id: "rider-\(seed)",
            alias: RiderProfileVocabulary.prefixes[generator.int(0...(RiderProfileVocabulary.prefixes.count - 1))],
            number: generator.int(1...99),
            avatar: avatar,
            style: style,
            years: generator.int(1...18),
            totalKm: Double(generator.int(6_800...42_000)),
            avgSpeedKmh: Double(generator.int(320...560)) / 10,
            areas: areas,
            vehicleType: RiderProfileVocabulary.vehicleTypes[generator.int(0...(RiderProfileVocabulary.vehicleTypes.count - 1))],
            badgeCount: generator.int(2...18),
            passCount: generator.int(0...6),
            isVisible: true
        )
    }

    private static func pickAreas(_ generator: inout RiderSeededGenerator) -> [String] {
        let pool = RiderProfileVocabulary.areas
        let first = generator.int(0...(pool.count - 1))
        var result = [pool[first]]
        if generator.int(0...1) == 1 {
            let second = generator.int(0...(pool.count - 1))
            if second != first { result.append(pool[second]) }
        }
        return result
    }
}

/// 不依赖 Swift 的 hashValue（每次启动都会变），保证匿名化名稳定。
struct RiderSeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x4D595DF4D0F33173 : seed
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }
}

// MARK: - 头像

struct RiderAvatarView: View {
    let profile: RiderProfile
    var size: CGFloat = 48

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: profile.avatar.gradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            Image(systemName: profile.avatar.symbol)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.92))
        }
        .frame(width: size, height: size)
        .overlay {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: 1)
        }
        .accessibilityLabel("\(profile.displayName) 的匿名头像")
    }
}
