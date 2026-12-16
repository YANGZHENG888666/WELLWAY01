import SwiftUI
import UIKit

// MARK: - 匿名骑手档案

/// 对向页只允许露出「化名 + 预设头像 + 汇总画像」。
/// 档案里没有任何账号、手机号、坐标、起点终点字段，头像也不支持上传。
/// 他人的档案后续由后端匿名接口下发；当前按路线与序号稳定派生，
/// 保证同一条线每次进入看到的是同一批人，不会「刷新就换一批」。
enum RiderAvatarStyle: String, CaseIterable, Codable, Identifiable, Hashable {
    case preset01, preset02, preset03, preset04, preset05, preset06
    case preset07, preset08, preset09, preset10, preset11, preset12
    case preset13, preset14, preset15, preset16, preset17

    var id: String { rawValue }

    var number: Int {
        Int(rawValue.dropFirst(6)) ?? 1
    }

    /// Asset 名称与导入的 17 张透明底头像一一对应。
    var imageName: String {
        String(format: "PresetAvatar%02d", number)
    }

    /// 存入 profiles.avatar_url 的稳定标识，不依赖本机图片路径。
    var presetIdentifier: String {
        String(format: "preset:%02d", number)
    }

    var accessibilityTitle: String {
        "预设头像 \(number)"
    }

    init?(presetIdentifier value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        let token: String
        if trimmed.hasPrefix("preset:") {
            token = String(trimmed.dropFirst("preset:".count))
        } else if trimmed.hasPrefix("preset") {
            token = trimmed
        } else if let legacy = Self.legacyRawValues[trimmed] {
            self = legacy
            return
        } else {
            return nil
        }

        let normalized = token.hasPrefix("preset") ? token : "preset\(token)"
        if let style = RiderAvatarStyle(rawValue: normalized) {
            self = style
        } else if let legacy = Self.legacyRawValues[token] {
            self = legacy
        } else {
            return nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let exact = RiderAvatarStyle(rawValue: raw) {
            self = exact
        } else if let legacy = Self.legacyRawValues[raw.lowercased()] {
            self = legacy
        } else {
            self = .preset01
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// 旧版程序化色板只保存在本机，升级后映射到新的预设头像，保留原选中状态。
    private static let legacyRawValues: [String: RiderAvatarStyle] = [
        "ridge": .preset01,
        "dusk": .preset02,
        "canyon": .preset03,
        "coast": .preset04,
        "night": .preset05,
        "asphalt": .preset06,
        "meadow": .preset07,
        "amber": .preset08
    ]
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

/// 匿名头像统一使用 WellWay 预设的透明底人物插画。
/// 不读取相册、不暴露真实身份；位图按「头像 + 尺寸」缓存。
enum RiderPortraitRenderer {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for style: RiderAvatarStyle, diameter: CGFloat) -> UIImage {
        let side = max(10, diameter.rounded(.up))
        let key = "\(style.rawValue)-\(Int(side))" as NSString
        if let hit = cache.object(forKey: key) { return hit }

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = max(2, UIScreen.main.scale)
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: side, height: side),
            format: format
        )
        let image = renderer.image { context in
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            let circle = UIBezierPath(ovalIn: rect)
            context.cgContext.saveGState()
            circle.addClip()
            if let preset = UIImage(named: style.imageName) {
                preset.draw(in: rect)
            } else {
                drawFallback(in: rect)
            }
            context.cgContext.restoreGState()
        }
        cache.setObject(image, forKey: key)
        return image
    }

    private static func drawFallback(in rect: CGRect) {
        let side = rect.width
        UIColor(red: 0.93, green: 0.93, blue: 0.92, alpha: 1).setFill()
        UIBezierPath(ovalIn: rect).fill()

        UIColor(red: 0.70, green: 0.70, blue: 0.68, alpha: 1).setFill()
        UIBezierPath(
            ovalIn: CGRect(x: side * 0.34, y: side * 0.20, width: side * 0.32, height: side * 0.32)
        ).fill()
        UIBezierPath(
            roundedRect: CGRect(x: side * 0.21, y: side * 0.58, width: side * 0.58, height: side * 0.30),
            cornerRadius: side * 0.15
        ).fill()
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

/// 预设头像选择器：5 列网格，17 张一次展示完。
/// 选中态只保留黑色描边与对号，不额外显示「已选」文字。
struct PresetAvatarPicker: View {
    let selection: RiderAvatarStyle
    var avatarSize: CGFloat = 52
    var spacing: CGFloat = 10
    let onSelect: (RiderAvatarStyle) -> Void

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: spacing), count: 5)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: spacing + 2) {
            ForEach(RiderAvatarStyle.allCases) { style in
                let isSelected = selection == style
                Button {
                    Haptics.selection()
                    onSelect(style)
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        RiderPortraitView(style: style, size: avatarSize)
                            .overlay {
                                Circle()
                                    .stroke(
                                        isSelected ? Color.black : Color.black.opacity(0.06),
                                        lineWidth: isSelected ? 2 : 0.5
                                    )
                                    .padding(isSelected ? -3 : 0)
                            }
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.white)
                                .frame(width: 18, height: 18)
                                .background(Color.black, in: Circle())
                                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                                .offset(x: 2, y: 2)
                        }
                    }
                    .frame(width: avatarSize + 6, height: avatarSize + 6)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SolidPressStyle())
                .accessibilityLabel(style.accessibilityTitle)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// 个人中心更换头像的半屏选择器。点「完成」后才写入并同步，避免滑动浏览时反复请求。
struct PresetAvatarPickerSheet: View {
    let current: RiderAvatarStyle
    let onConfirm: (RiderAvatarStyle) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: RiderAvatarStyle

    init(current: RiderAvatarStyle, onConfirm: @escaping (RiderAvatarStyle) -> Void) {
        self.current = current
        self.onConfirm = onConfirm
        _selected = State(initialValue: current)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("选择头像")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("只提供预设头像，不支持上传照片")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 12)
                Button("完成") {
                    onConfirm(selected)
                    dismiss()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Color.black, in: Capsule())
                .buttonStyle(SolidPressStyle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 14)

            ScrollView(showsIndicators: false) {
                PresetAvatarPicker(selection: selected, avatarSize: 52) { style in
                    selected = style
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .background(Color.white)
        .presentationDetents([.height(390)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Radius.sheet)
    }
}
