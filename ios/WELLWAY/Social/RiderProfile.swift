import SwiftUI
import UIKit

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

/// 匿名头像不再用「渐变圆 + SF Symbol」：几何符号一眼就是占位图，
/// 放在相遇、关注列表和地图节点里都缺少「这是一个人」的直觉。
/// 这里用 Core Graphics 画一个戴头盔的骑手半身像：
/// 肩膀 / 脖颈 / 脸 / 头盔 / 风镜 / 下颌带，全部由预设色板决定，
/// 不读取任何照片，也不暴露真实身份。位图按「色板 + 尺寸」缓存。
enum RiderPortraitRenderer {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for style: RiderAvatarStyle, diameter: CGFloat) -> UIImage {
        let side = max(10, diameter.rounded(.up))
        let key = "\(style.rawValue)-\(Int((side * 3).rounded()))" as NSString
        if let hit = cache.object(forKey: key) { return hit }

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let image = renderer.image { context in
            draw(style: style, side: side, context: context.cgContext)
        }
        cache.setObject(image, forKey: key)
        return image
    }

    private static func draw(style: RiderAvatarStyle, side s: CGFloat, context ctx: CGContext) {
        let helmet = UIColor(style.gradient[0])
        let jacket = UIColor(style.gradient[1])
        let helmetShade = helmet.darkened(0.78)
        let jacketShade = jacket.darkened(0.76)
        let backdrop = UIColor.white.mixed(with: jacket, amount: 0.12)
        let backdropDeep = UIColor.white.mixed(with: jacket, amount: 0.26)
        let skin = UIColor(red: 0.95, green: 0.79, blue: 0.66, alpha: 1)
        let skinShade = UIColor(red: 0.88, green: 0.69, blue: 0.56, alpha: 1)
        let visor = UIColor(red: 0.09, green: 0.11, blue: 0.14, alpha: 0.95)
        let feature = UIColor(red: 0.24, green: 0.16, blue: 0.12, alpha: 0.9)

        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
        }
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x * s, y: y * s)
        }

        ctx.saveGState()
        UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: s, height: s)).addClip()

        // 底色：一点色板的浅色晕染，让头像在白色列表里仍有边界。
        backdrop.setFill()
        UIBezierPath(rect: CGRect(x: 0, y: 0, width: s, height: s)).fill()
        backdropDeep.setFill()
        UIBezierPath(ovalIn: rect(0.12, 0.62, 0.76, 0.56)).fill()

        // 肩膀 / 骑行外套
        let shoulders = UIBezierPath(ovalIn: rect(-0.03, 0.735, 1.06, 0.60))
        jacket.setFill()
        shoulders.fill()

        // 领口
        let collar = UIBezierPath(roundedRect: rect(0.355, 0.700, 0.29, 0.105),
                                  cornerRadius: 0.045 * s)
        jacketShade.setFill()
        collar.fill()

        // 脖颈
        skinShade.setFill()
        UIBezierPath(roundedRect: rect(0.425, 0.575, 0.15, 0.20), cornerRadius: 0.055 * s).fill()

        // 耳朵
        skin.setFill()
        UIBezierPath(ovalIn: rect(0.262, 0.455, 0.078, 0.096)).fill()
        UIBezierPath(ovalIn: rect(0.660, 0.455, 0.078, 0.096)).fill()

        // 脸
        let face = UIBezierPath(ovalIn: rect(0.292, 0.232, 0.416, 0.474))
        skin.setFill()
        face.fill()

        // 下巴阴影，避免脸和脖子糊成一块
        skinShade.withAlphaComponent(0.45).setFill()
        UIBezierPath(ovalIn: rect(0.345, 0.610, 0.30, 0.12)).fill()

        // 头盔：顶部拱形 + 略微下压的下沿
        let dome = UIBezierPath()
        dome.move(to: point(0.250, 0.505))
        dome.addCurve(to: point(0.750, 0.505),
                      controlPoint1: point(0.250, 0.150),
                      controlPoint2: point(0.750, 0.150))
        dome.addLine(to: point(0.750, 0.548))
        dome.addCurve(to: point(0.250, 0.548),
                      controlPoint1: point(0.655, 0.610),
                      controlPoint2: point(0.345, 0.610))
        dome.close()
        helmet.setFill()
        dome.fill()

        // 头盔高光
        UIColor.white.withAlphaComponent(0.18).setFill()
        UIBezierPath(ovalIn: rect(0.305, 0.195, 0.205, 0.098)).fill()

        // 风镜
        let visorPath = UIBezierPath(roundedRect: rect(0.298, 0.345, 0.404, 0.118),
                                     cornerRadius: 0.058 * s)
        visor.setFill()
        visorPath.fill()
        UIColor.white.withAlphaComponent(0.22).setFill()
        UIBezierPath(roundedRect: rect(0.325, 0.362, 0.175, 0.026),
                     cornerRadius: 0.013 * s).fill()

        // 下颌带
        let strap = UIBezierPath()
        strap.move(to: point(0.315, 0.470))
        strap.addCurve(to: point(0.462, 0.660),
                       controlPoint1: point(0.345, 0.590),
                       controlPoint2: point(0.400, 0.640))
        strap.move(to: point(0.685, 0.470))
        strap.addCurve(to: point(0.538, 0.660),
                       controlPoint1: point(0.655, 0.590),
                       controlPoint2: point(0.600, 0.640))
        strap.lineCapStyle = .round
        strap.lineWidth = max(1, 0.016 * s)
        helmetShade.setStroke()
        strap.stroke()

        // 小尺寸（列表 20–28pt）只保留剪影，五官会糊成噪点。
        if s >= 30 {
            feature.setFill()
            UIBezierPath(ovalIn: rect(0.432, 0.505, 0.030, 0.030)).fill()
            UIBezierPath(ovalIn: rect(0.538, 0.505, 0.030, 0.030)).fill()

            let nose = UIBezierPath()
            nose.move(to: point(0.500, 0.532))
            nose.addLine(to: point(0.492, 0.566))
            nose.lineCapStyle = .round
            nose.lineWidth = max(1, 0.012 * s)
            skinShade.setStroke()
            nose.stroke()

            UIColor(red: 0.55, green: 0.31, blue: 0.27, alpha: 0.85).setFill()
            UIBezierPath(roundedRect: rect(0.466, 0.596, 0.068, 0.016),
                         cornerRadius: 0.008 * s).fill()
        }

        ctx.restoreGState()
    }
}

struct RiderPortraitView: View {
    let style: RiderAvatarStyle
    var size: CGFloat = 48

    var body: some View {
        Image(uiImage: RiderPortraitRenderer.image(for: style, diameter: size))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}

struct RiderAvatarView: View {
    let profile: RiderProfile
    var size: CGFloat = 48

    var body: some View {
        RiderPortraitView(style: profile.avatar, size: size)
            .overlay {
                Circle().stroke(Color.black.opacity(0.06), lineWidth: 0.5)
            }
            .accessibilityLabel("\(profile.displayName) 的匿名头像")
    }
}

private extension UIColor {
    func mixed(with other: UIColor, amount: CGFloat) -> UIColor {
        let t = min(max(amount, 0), 1)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t,
                       green: g1 + (g2 - g1) * t,
                       blue: b1 + (b2 - b1) * t,
                       alpha: a1 + (a2 - a1) * t)
    }

    func darkened(_ factor: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * factor, green: g * factor, blue: b * factor, alpha: a)
    }
}
