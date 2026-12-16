import SwiftUI
import UIKit
import MapKit
import Observation

/// WELL WAY 设计规范(Figma `wellway` 稿):浅灰背景、白卡片、黑白主色(无蓝色)
// MARK: - 触觉反馈

/// 主行动、选择、成功三类触觉集中在一处：
/// 之前只有收藏和选车调了 selection，开始骑行、添加到出发页这些
/// 真正"重"的动作反而没有反馈，点下去像点了个图片。
enum Haptics {
    /// 主行动（开始骑行 / 添加车辆 / 添加到出发页）
    static func tap() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// 单选、收藏这类轻量状态切换
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

/// 全 App 统一的地图图层：浅色、深色、标准、卫星。
/// 默认使用标准地图；选择结果通过同一个 AppStorage 同步到各张地图。
enum WellwayMapLayer: String, CaseIterable, Identifiable {
    case light
    case dark
    case standard
    case satellite

    static let storageKey = "wellwayMapLayer"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .standard: return "标准"
        case .satellite: return "卫星"
        }
    }

    var icon: String {
        switch self {
        case .light: return "sun.max"
        case .dark: return "moon.fill"
        case .standard: return "map"
        case .satellite: return "globe.asia.australia.fill"
        }
    }

    var colorScheme: ColorScheme {
        switch self {
        case .light, .standard: return .light
        case .dark, .satellite: return .dark
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light, .standard: return .light
        case .dark, .satellite: return .dark
        }
    }

    /// 浅色底图上的路线需要深色描边，才能在路网里保持清晰。
    var usesLightBasemap: Bool {
        self == .light || self == .standard
    }

    var mapStyle: MapStyle {
        switch self {
        case .light:
            return .standard(
                elevation: .flat,
                emphasis: .muted,
                pointsOfInterest: .excludingAll,
                showsTraffic: false
            )
        case .dark:
            return .standard(
                elevation: .flat,
                emphasis: .automatic,
                pointsOfInterest: .excludingAll,
                showsTraffic: false
            )
        case .standard:
            return .standard(
                elevation: .flat,
                emphasis: .automatic,
                pointsOfInterest: .excludingAll,
                showsTraffic: false
            )
        case .satellite:
            return .imagery(elevation: .realistic)
        }
    }

    var mapConfiguration: MKMapConfiguration {
        switch self {
        case .light:
            let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            configuration.pointOfInterestFilter = .excludingAll
            configuration.showsTraffic = false
            return configuration
        case .dark, .standard:
            let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
            configuration.pointOfInterestFilter = .excludingAll
            configuration.showsTraffic = false
            return configuration
        case .satellite:
            return MKImageryMapConfiguration(elevationStyle: .realistic)
        }
    }
}

/// 仪表盘数字：温度、油价、里程、时速等读数统一走系统字体。
/// 中文由苹方渲染，数字由系统按同字重匹配，和正文不再有两套字形。
enum NumericType {
    static func display(_ size: CGFloat, bold: Bool = true) -> Font {
        // 回到系统字体：中文即苹方，数字由系统按同字重渲染，阅读更统一。
        .system(size: size, weight: bold ? .semibold : .regular)
        // 等宽数字：速度、距离、计时刷新时列宽不跳动。
        .monospacedDigit()
    }
}

/// 圆角 ramp。页面只从这里取语义值，不再写孤立半径。
/// 来源：Uber Base「Corner radius / Elevation」规范。
enum Radius {
    /// 微型标记、进度条、6pt 小标签
    static let xs: CGFloat = 6
    /// Chip、筛选、小图标底
    static let sm: CGFloat = 8
    /// 输入框、行内小按钮、分段控件、卡片
    static let md: CGFloat = 12
    /// 内容卡、信息模块、路线卡、主按钮。Uber Base 卡片标准 12。
    static let lg: CGFloat = 12
    /// Dialog / Sheet 顶角。固定 16，不再用 24。
    static let xl: CGFloat = 16
    /// 地图、图片、大 hero 等媒体主视觉
    static let xxl: CGFloat = 24
    /// 胶囊、圆形
    static let full: CGFloat = 999

    // MARK: 语义别名（新代码优先用这些）

    /// 卡片、列表容器、主按钮：12
    static let card: CGFloat = 12
    /// 输入框、搜索框：12
    static let field: CGFloat = 12
    /// Dialog：16
    static let dialog: CGFloat = 16
    /// 底部 Sheet 顶角：16
    static let sheet: CGFloat = 16
    /// 地图、封面图、大媒体：24
    static let media: CGFloat = 24
}

// MARK: - 按钮（对齐 Uber Base：语义、尺寸、圆角成组使用）

/// 按钮语义。颜色只由语义决定，页面不再各写一套黑底白字。
enum WellwayButtonRole {
    /// 黑底白字：一屏唯一的重动作
    case primary
    /// 白底发丝描边：与主行动并排的次行动
    case secondary
    /// 纯文字：轻量跳转、取消
    case tertiary
    /// 白底深字：压在深色地图 / 深色卡上的主行动
    case onDarkPrimary
    /// 半透明白底白字：压在深色底上的次行动
    case onDarkSecondary
    /// 危险动作：删除、结束并丢弃
    case destructive
    /// 弹窗内的次行动行：无底色、深色文字
    case plain
}

/// 按钮尺寸。高度、字号、内边距成组使用，不再出现 44 / 50 / 52 / 56 混排。
enum WellwayButtonSize {
    /// 页面底部主行动：52pt / 16pt semibold
    case large
    /// 行内动作、卡片内主按钮：44pt / 15pt semibold
    case medium
    /// Chip、筛选旁的小动作：36pt / 13pt semibold
    case small
    /// 标签内最小的文字动作：28pt / 12pt semibold
    case xSmall

    var height: CGFloat {
        switch self {
        case .large: return 52
        case .medium: return 44
        case .small: return 36
        case .xSmall: return 28
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .large: return 16
        case .medium: return 15
        case .small: return 13
        case .xSmall: return 12
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .large: return 20
        case .medium: return 16
        case .small: return 12
        case .xSmall: return 10
        }
    }
}

/// 全站按钮外观。只负责形态、颜色、字号和按压反馈，
/// 动作与图标仍由调用方提供，避免把业务塞进样式层。
struct WellwayButtonStyle: ButtonStyle {
    var role: WellwayButtonRole
    var size: WellwayButtonSize

    init(_ role: WellwayButtonRole, size: WellwayButtonSize = .large) {
        self.role = role
        self.size = size
    }

    func makeBody(configuration: Configuration) -> some View {
        WellwayButtonBody(configuration: configuration, role: role, size: size)
    }

    private struct WellwayButtonBody: View {
        let configuration: Configuration
        let role: WellwayButtonRole
        let size: WellwayButtonSize
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: size.fontSize, weight: .semibold))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, size.horizontalPadding)
                .frame(maxWidth: .infinity)
                .frame(height: size.height)
                .background(background)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay {
                    if showsBorder {
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .stroke(borderColor, lineWidth: 1)
                    }
                }
                .opacity(configuration.isPressed ? 0.86 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }

        private var foreground: Color {
            guard isEnabled else { return Theme.listGray }
            switch role {
            case .primary, .destructive: return .white
            case .secondary, .tertiary, .plain: return Theme.textPrimary
            case .onDarkPrimary: return Theme.darkBackground
            case .onDarkSecondary: return .white
            }
        }

        private var background: Color {
            guard isEnabled else { return Theme.lightField }
            switch role {
            case .primary: return Theme.textPrimary
            case .secondary: return .white
            case .tertiary, .plain: return .clear
            case .onDarkPrimary: return .white
            case .onDarkSecondary: return .white.opacity(0.06)
            case .destructive: return Theme.danger
            }
        }

        private var showsBorder: Bool {
            switch role {
            case .secondary, .onDarkSecondary: return isEnabled
            default: return false
            }
        }

        private var borderColor: Color {
            switch role {
            case .secondary: return Theme.separator
            case .onDarkSecondary: return .white.opacity(0.12)
            default: return .clear
            }
        }
    }
}

/// 方形图标按钮：分享、回到定位、关闭等。
/// 视觉尺寸默认 44，命中区始终补到 48×48（Uber Base 最小触控目标）。
struct WellwayIconButtonStyle: ButtonStyle {
    enum Surface {
        case light
        case dark
        /// 白底深字：深色地图上的暂停 / 继续方块
        case solidWhite
        case clear
    }

    var surface: Surface = .light
    var size: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(surface == .dark
                             ? Color.white
                             : (surface == .solidWhite ? Theme.darkBackground : Theme.textPrimary))
            .frame(width: size, height: size)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay {
                if surface == .dark {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .stroke(.white.opacity(0.12), lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(Motion.instant, value: configuration.isPressed)
            // 视觉仍是 44，但外扩到 48 保证手指落点；不改变白底方块的大小。
            .frame(width: max(size, 48), height: max(size, 48))
            .contentShape(Rectangle())
    }

    private var background: Color {
        switch surface {
        case .light: return Theme.lightField
        case .dark: return .white.opacity(0.06)
        case .solidWhite: return .white
        case .clear: return .clear
        }
    }
}


enum Theme {
    static let primary = Color.black
    static let background = Color(red: 0xF5 / 255, green: 0xF7 / 255, blue: 0xFA / 255)
    static let card = Color.white
    static let textPrimary = Color(red: 0x0F / 255, green: 0x11 / 255, blue: 0x15 / 255)
    static let textSecondary = Color(red: 0x6F / 255, green: 0x76 / 255, blue: 0x83 / 255)
    /// 第三层级文字：只用于说明、占位和未选中项，不用于正文或主数据。
    static let textTertiary = Color(red: 0x7C / 255, green: 0x82 / 255, blue: 0x8C / 255)
    static let separator = Color(red: 0xE6 / 255, green: 0xE9 / 255, blue: 0xEF / 255)
    /// 列表右侧箭头(比分隔线更深一档，保证可见)
    static let chevron = Color(red: 0xC2 / 255, green: 0xC7 / 255, blue: 0xD0 / 255)
    static let success = Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x7E / 255)
    /// 白底上的成功色文字：品牌绿 #22C57E 对白底只有约 2.1:1，
    /// 只用于填充 / 图标；「已打卡」「已完成」这类文字改用这一档，约 5:1。
    static let successText = Color(red: 0x0B / 255, green: 0x7F / 255, blue: 0x52 / 255)
    /// 危险色同时用于文字（删除记录 / 移除 / 未开启）和填充。
    /// #E53939 对白底只有 4.2:1，16pt 常规字重不达标，压到 #C9281F（5.5:1）。
    static let danger = Color(red: 0xC9 / 255, green: 0x28 / 255, blue: 0x1F / 255)


    // 路线页深色 HUD 与浅色列表共用色板
    static let darkBackground = Color(red: 0x14 / 255, green: 0x15 / 255, blue: 0x1A / 255)
    static let darkCard = Color(red: 0x24 / 255, green: 0x26 / 255, blue: 0x2B / 255)
    static let darkMeta = Color(red: 0xDA / 255, green: 0xDA / 255, blue: 0xDA / 255)
    static let listGray = Color(red: 0x9A / 255, green: 0x9A / 255, blue: 0x9A / 255)
    static let lightField = Color(red: 0xF2 / 255, green: 0xF2 / 255, blue: 0xF2 / 255)
    static let chipBackground = Color(red: 0xF7 / 255, green: 0xF7 / 255, blue: 0xF7 / 255)
    static let ink = Color(red: 0x24 / 255, green: 0x26 / 255, blue: 0x2B / 255)
    static let cardStroke = Color(red: 0xE9 / 255, green: 0xE9 / 255, blue: 0xEB / 255)

    // 车库首页的数据带、发丝线与轮播点；v6 只允许从这里取中性色。
    static let bandBackground = Color(red: 0xF7 / 255, green: 0xF8 / 255, blue: 0xFA / 255)
    static let hairline = Color(red: 0xF1 / 255, green: 0xF3 / 255, blue: 0xF5 / 255)
    static let hairlineStrong = Color(red: 0xE7 / 255, green: 0xEA / 255, blue: 0xEE / 255)
    static let dotIdle = Color(red: 0xB8 / 255, green: 0xBE / 255, blue: 0xC8 / 255)
    /// 真实轨迹与路线信号的专用色，不随文字灰阶变化。
    static let routeSignal = Color(red: 0x00 / 255, green: 0xA9 / 255, blue: 0x9D / 255)

    /// 车辆空态统一使用两轮车图标；iOS 18 起系统提供摩托车，旧系统回退到自行车。
    static var vehicleSymbol: String {
        if #available(iOS 18.0, *) { return "motorcycle" }
        return "bicycle"
    }

    /// 通用卡片样式
    static func cardStyle(_ view: some View) -> some View {
        view
            .background(card)
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// 全站搜索框共用外观：44pt 高、14pt 内边距、12pt 圆角矩形。
/// 焦点、提交和清除按钮仍由页面自己处理，避免各页复制出不同的内边距或圆角。
private struct WellwaySearchFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Theme.lightField)
            .clipShape(RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
    }
}

extension View {
    func wellwaySearchFieldStyle() -> some View {
        modifier(WellwaySearchFieldStyle())
    }
}

/// 通用空态：裸图标 + 16 semibold 标题 + 13 说明(全站统一，不用系统 ContentUnavailableView)
struct DesignEmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                // 空态图标是装饰：读屏会念出 SF Symbol 的英文名（motorcycle / bell）
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 14)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
                .padding(.horizontal, 32)

            // Uber Base：空态必须给出下一步出口，不能只是告知「没有内容」。
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(WellwayButtonStyle(.secondary, size: .medium))
                    .padding(.top, 20)
                    .padding(.horizontal, 36)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 二级页隐藏 Tab 栏

extension View {
    /// 二级页统一隐藏底部 Tab 栏。
    /// iOS 26 的悬浮 Tab 栏由系统绘制，连 UIKit 的 tabBar.isHidden 也会被覆盖，
    /// 因此这里只声明意图；页面自身仍要留出底部安全间距，避免内容被悬浮栏压住。
    @ViewBuilder
    func hidesAppTabBar() -> some View {
        if #available(iOS 18.0, *) {
            self.toolbarVisibility(.hidden, for: .tabBar)
        } else {
            self.toolbar(.hidden, for: .tabBar)
        }
    }
}

/// 面向用户的错误文案：不把 URLSession / PostgREST 的英文原文直接暴露在界面里。
extension Error {
    var wellwayUserMessage: String {
        if let urlError = self as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "网络连接不可用，请检查网络后重试"
            case .timedOut:
                return "请求超时，请稍后重试"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "服务暂时不可用，请稍后重试"
            default:
                break
            }
        }

        let raw = localizedDescription.lowercased()
        if raw.contains("network") || raw.contains("internet") || raw.contains("offline") {
            return "网络连接不可用，请检查网络后重试"
        }
        if raw.contains("timeout") || raw.contains("timed out") {
            return "请求超时，请稍后重试"
        }
        if raw.contains("permission") || raw.contains("denied") || raw.contains("row-level security") {
            return "当前操作没有权限"
        }
        return "操作未完成，请稍后重试"
    }
}

/// 网络错误页(Figma「网络错误」)
struct NetworkErrorView: View {
    @Environment(AuthManager.self) private var auth
    @State private var isSigningOut = false

    let message: String?
    let retry: () -> Void

    private var rawMessage: String {
        (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 标题已经写了「网络连接失败」，正文不能再从「网络连接不可用」开头：
    /// 两行连起来读就是同一句话说了两遍（各页把 URLError 的兜底文案直接传进来时必然触发）。
    private var displayMessage: String {
        if rawMessage.isEmpty { return "请检查网络设置" }
        if rawMessage.hasPrefix("网络连接不可用") || rawMessage.hasPrefix("网络连接失败") {
            return "请检查网络设置"
        }
        // 标题已经写「请求超时」，正文再重复一遍会把两行读成同一句话。
        if rawMessage.hasPrefix("请求超时") {
            return "服务器响应较慢"
        }
        // 同理：标题是「没有操作权限」，正文别再重复「没有权限」，也不再承诺一个「重试」做不到的重登。
        if rawMessage.hasPrefix("当前操作没有权限") {
            return "当前账号无权访问该内容"
        }
        return rawMessage
    }

    /// 只有真正连不上网才配 wifi.slash +「网络连接失败」。
    /// 服务端 5xx、表缺失（PGRST205）、RLS 拒绝都会走到这里，
    /// 一律套上「请检查网络设置」会让用户去查自己的 Wi-Fi，问题却在我们这边。
    private enum Kind { case network, timeout, permission, generic }

    private var kind: Kind {
        if rawMessage.isEmpty { return .network }
        if rawMessage.contains("网络") { return .network }
        if rawMessage.contains("超时") { return .timeout }
        if rawMessage.contains("权限") || rawMessage.contains("登录") { return .permission }
        return .generic
    }

    private var title: String {
        switch kind {
        case .network: return "网络连接失败"
        case .timeout: return "请求超时"
        case .permission: return "没有操作权限"
        case .generic: return "加载失败"
        }
    }

    private var icon: String {
        switch kind {
        case .network: return "wifi.slash"
        case .timeout: return "clock"
        case .permission: return "lock"
        case .generic: return "exclamationmark.triangle"
        }
    }

    /// 权限错误重试同一个请求不会恢复权限；这里必须真的清掉会话回登录页。
    private var actionTitle: String {
        guard kind == .permission else { return "重试" }
        return isSigningOut ? "正在退出…" : "重新登录"
    }

    private func performAction() {
        guard kind == .permission else {
            retry()
            return
        }
        guard !isSigningOut else { return }
        isSigningOut = true
        Task {
            await auth.signOut()
            isSigningOut = false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            DesignEmptyState(
                icon: icon,
                title: title,
                message: displayMessage
            )
            Button(action: performAction) {
                Text(actionTitle)
                    // 与全站空态主行动同一档：16pt / 52pt / 通栏。
                    // 200×46 的小黑块是旧规格，错误态会被读成次要操作。
                    // 组件自己留 20pt 边距：它既会出现在已带 20pt 内边距的页面里，
                    // 也会直接铺在根容器上，不能指望调用方补边距。
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Theme.primary)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(SolidPressStyle())
            .disabled(isSigningOut)
            .accessibilityHint(kind == .permission ? "退出当前账号并返回登录页" : "重新加载当前内容")
            .padding(.horizontal, 20)
            .padding(.top, 20)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }
}

/// 刷新失败但仍有上次数据时的轻量提示：不打断当前内容，只提示并允许重试。
struct InlineRefreshNotice: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.danger)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(action: retry) {
                Text("重试")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    // 12pt 文字自身只有十几点高，热区必须由内容补齐到 44pt，
                    // 否则提示条右侧成了一个看得见、点不准的小角落。
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 12)
        // 固定 42pt 会把重试按钮的 44pt 热区裁掉，改成只给下限。
        .frame(minHeight: 44)
        .background(Theme.danger.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

/// 行内文字动作（重试、返回等）：视觉仍保持 12–14pt，
/// 但点击区域必须补齐 44pt，避免小字看得见、点不准。
struct InlineActionButton: View {
    let title: String
    var fontSize: CGFloat = 13
    var alignment: Alignment = .center
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(minWidth: 44, minHeight: 44, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
    }
}

/// 设计稿子页头部：返回箭头(中心 28,74) + 左对齐标题 17 Bold(文字起点 x=48,中心 y=74)
/// 固定坐标，不依赖 safeAreaInsets,保证所有页面(含 ignoresSafeArea 的空态页)位置完全一致
/// compact:Tab 根页面使用(容器从安全区顶部开始),标题中心也落在 74,头部高度按安全区自适应
/// 固定底部主按钮栏的统一底：白底铺到屏幕底部 + 顶部发丝线 + 18pt 白→透明渐变。
/// 渐变让被按钮栏齐边切断的滚动内容读成「滑到栏下」，而不是卡片被裁坏。
struct WellwayBottomBarModifier: ViewModifier {
    /// 出发页主按钮上方不需要分隔线：确认条本身就是内容边界，
    /// 再加一条发丝线会把按钮和页面切成两块。
    var showsSeparator: Bool = true

    func body(content: Content) -> some View {
        content
            .background(
                Color.white
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .top) {
                        if showsSeparator {
                            Rectangle().fill(Theme.separator).frame(height: 1)
                        }
                    }
            )
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [Color.white.opacity(0), Color.white],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 18)
                .offset(y: -18)
                .allowsHitTesting(false)
            }
    }
}

extension View {
    func wellwayBottomBar(showsSeparator: Bool = true) -> some View {
        modifier(WellwayBottomBarModifier(showsSeparator: showsSeparator))
    }
}

struct DesignPageHeader: View {
    let title: String
    /// Tab 根页面(无上级可返回)传 false,不显示返回箭头，标题位置保持不变
    var showsBack: Bool = true
    /// Tab 根页面传 true:标题中心 y≈70,内容起始 y≈131(与参考图一致)
    var compact: Bool = false
    /// 覆盖默认的 dismiss 行为：全屏覆盖层用 onClose 回调关闭时传它
    var onBack: (() -> Void)? = nil
    /// 页头底色。默认白底；浅灰底的回顾类页面可传入页面底色，避免顶部出现一条白带。
    var background: Color = .white
    @Environment(\.dismiss) private var dismiss

    /// 所有页面共用的标题绝对中心线：Tab 根页、子页、覆盖层都落在 74pt，
    /// 避免「路线」比「徽章 / 设置」高 3pt 这类跨页跳动。
    static let titleCenterY: CGFloat = 74
    /// compact 页头里标题中心距容器顶部的距离（容器从安全区顶部开始）。
    /// 用绝对中心线减去真实安全区，保证不同机型、不同状态栏高度下都对齐同一条基线。
    /// 页面若要在标题同一行挂右侧控件（关闭/更多），必须用这个值定位，
    /// 否则控件会落到 48pt 页头的正中，比标题低 12–15pt。
    static var compactTitleCenterY: CGFloat {
        let safeTop = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .keyWindow?.safeAreaInsets.top ?? 20
        return max(12, titleCenterY - safeTop)
    }
    private var compactTitleY: CGFloat { Self.compactTitleCenterY }
    private var titleY: CGFloat { compact ? compactTitleY : Self.titleCenterY }
    // 标题 frame 240 宽左对齐：文字起点 = titleX-120。
    // 非 compact(子页)文字起点 x=48,更靠近返回键；compact(Tab 根页)文字起点 x=20,
    // 与页面 20pt 内容边距对齐（此前 16pt 会让标题比正文明显左移）。
    private var titleX: CGFloat { compact ? 140 : 168 }
    /// 非 compact 子页：标题仍在 y=74，但页头向下多留 20pt。
    /// 页面 ignoresSafeArea 后 0–62pt 被状态栏吃掉，返回键 56×64 的热点
    /// 只有落在 62pt 以下才可点；把页头做到 106pt 才能凑满 44pt 可点高度。
    private var headerHeight: CGFloat { compact ? max(48, titleY + 24) : (showsBack ? 106 : 86) }
    /// 返回键的视觉中心是 (28, titleY)。页头从屏幕顶开始（页面 ignoresSafeArea），
    /// 顶部 0–62pt 是状态栏、收不到点击，若热点只铺页头高度，实际可点只剩 24pt。
    /// 所以热点以箭头为中心做成 56×64：状态栏以下仍有 44pt，且不用挪动箭头视觉位置。
    private var backCenterY: CGFloat { titleY }
    private var backIconOffsetY: CGFloat { 0 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if showsBack {
                Button {
                    if let onBack { onBack() } else { dismiss() }
                } label: {
                    BackChevron()
                        .frame(width: 24, height: 24)
                        .offset(y: backIconOffsetY)
                        // 56×64：横向左缘贴齐屏幕(0)，纵向以箭头为中心补足 44pt 可点高度。
                        .frame(width: 56, height: 64)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconPressStyle())
                .accessibilityLabel("返回")
                .position(x: 28, y: backCenterY)
            }

            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Theme.textPrimary)
                .frame(width: 240, height: 24, alignment: .leading)
                .position(x: titleX, y: titleY)
        }
        // 头部用全宽 + 左对齐，避免 375 设计稿宽度在 402pt 屏上居中导致整体右移 13.5pt
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: headerHeight, alignment: .topLeading)
        // 固定页头必须有实底：协议页等内容会在下方滚动，
        // 透明页头会让正文从标题和返回箭头上穿过去，形成两层文字重叠。
        .background(background)
    }
}

/// 加载中(Figma「加载中」158:2182):返回键 + 标题 + 圆环 + 加载文案
struct LoadingPageView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white

            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.black)
                    // 与 DesignPageHeader 一致：56×64 才能让状态栏以下保留 44pt 可点高度。
                    .frame(width: 56, height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconPressStyle())
            .accessibilityLabel("返回")
            .position(x: 28, y: 74)

            Text("加载中")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.black)
                .position(x: 97, y: 74)

            ZStack {
                Circle()
                    .stroke(Color(red: 0xf2/255, green: 0xf2/255, blue: 0xf2/255), lineWidth: 6)
                    .frame(width: 80, height: 80)
                Circle()
                    .trim(from: 0, to: 0.3)
                    .stroke(Color.black, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .frame(width: 80, height: 80)
                    .rotationEffect(.degrees(-90))
                Circle()
                    .fill(Color.black)
                    .frame(width: 12, height: 12)
                    .offset(x: 28, y: 0)
            }
            .position(x: 187.5, y: 280)

            Text("加载中...")
                .font(.system(size: 14))
                .foregroundColor(Color(red: 0x9a/255, green: 0x9a/255, blue: 0x9a/255))
                .position(x: 187.5, y: 388.5)
        }
        .frame(width: 375, height: 812)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .pageMark(42)
    }
}

// MARK: - 日期解析

extension ISO8601DateFormatter {
    /// 解析 Supabase timestamptz(带小数秒),默认格式失败时回退带小数秒格式
    static func wellwayDate(from iso: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: iso) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: iso)
    }
}

// MARK: - 黑白分享按钮

/// 分享/保存按钮(Figma 黑白主题):普通 Button 呈现，点击弹出系统分享面板。
/// 不用 ShareLink —— 它在 iOS 26 上会套用系统 Liquid Glass 蓝色样式，破坏黑白主题。
struct ShareButton: View {
    let title: String
    let items: [String]
    @State private var showShare = false

    var body: some View {
        Button {
            showShare = true
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.primary)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(SolidPressStyle())
        .sheet(isPresented: $showShare) {
            ShareSheet(items: items)
        }
    }
}

/// 与主行动并排的次要分享按钮：52pt 方形、浅灰底、黑色图标，
/// 不跟主按钮抢注意力，也不用系统蓝。
struct ShareIconButton: View {
    let items: [String]
    var accessibilityLabel: String = "分享"
    @State private var showShare = false

    var body: some View {
        Button {
            showShare = true
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 52, height: 52)
                .background(Theme.lightField)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(CardPressStyle(scale: 0.94))
        .accessibilityLabel(accessibilityLabel)
        .sheet(isPresented: $showShare) {
            ShareSheet(items: items)
        }
    }
}

/// 列表里的分享行：与「重命名」等操作行同高，右侧用分享图标代替 chevron
struct ShareRowButton: View {
    let title: String
    let items: [String]
    @State private var showShare = false

    var body: some View {
        Button {
            showShare = true
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.chevron)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .sheet(isPresented: $showShare) {
            ShareSheet(items: items)
        }
    }
}

/// 系统分享面板封装；字符串和图片可以一起交给系统，由用户选择存图或分享。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var fileName: String = "WELLWAY 分享卡"

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: ShareExport.items(from: items, fileName: fileName), applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 分享载荷：用 `sheet(item:)` 承载，避免 `items` 数组与 `isPresented`
/// 在同一次状态更新里被 SwiftUI 读到旧值、弹出空面板。
struct SharePayload: Identifiable {
    let id = UUID()
    var items: [Any]
    var fileName: String = "WELLWAY 分享卡"
}

/// 分享载荷整理：`ImageRenderer` 产出的内存位图直接交给分享面板时，
/// 缩略图会显示为空白棋盘格；落成临时 PNG 文件、改传文件 URL 则可以正常预览。
enum ShareExport {
    static func items(from items: [Any], fileName: String) -> [Any] {
        return items.map { item in
            guard let image = item as? UIImage else { return item }
            return pngFile(for: image, fileName: fileName) ?? image
        }
    }

    private static func pngFile(for image: UIImage, fileName: String) -> URL? {
        guard let data = pngData(for: image) else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("WellwayShare", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("\(sanitized(fileName))-\(Self.stamp()).png")
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static func pngData(for image: UIImage) -> Data? {
        if let data = image.pngData() { return data }
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).pngData { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func sanitized(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = name
            .components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "WELLWAY 分享卡" : cleaned
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMdd-HHmm"
        return formatter.string(from: Date())
    }
}

/// 车型真图下载器(内存缓存 + 失败重试),替代 `AsyncImage`。
///
/// 不用 `AsyncImage` 的原因：请求一旦被取消(视图重建/转场)它会把状态永久钉在 `.failure`
/// 且**不会重试**,「添加车辆」页的已选卡片正好在导航返回的转场里重建，于是照片区永远只剩插画回落。
/// 这里自己做：同一 URL 全程只下载一份、失败退避重试，下载与解码都在主线程之外。
@MainActor
@Observable
final class ModelPhotoLoader {
    static let shared = ModelPhotoLoader()

    /// 已下载完成的真图。视图 body 直接读它(观察追踪),所以图片到货后会自动刷新 ——
    /// 不依赖发起下载的那个 `.task` 是否已经被取消。
    private(set) var images: [URL: UIImage] = [:]
    private var inflight: [URL: Task<UIImage?, Never>] = [:]

    func cached(_ url: URL) -> UIImage? { images[url] }

    /// 取图：命中缓存直接返回；同一个 URL 的并发调用共用同一次下载
    func image(for url: URL) async -> UIImage? {
        if let image = images[url] { return image }
        if let running = inflight[url] { return await running.value }
        let task = Task<UIImage?, Never> { [weak self] in
            let image = await ModelPhotoLoader.download(url)
            if let image { self?.images[url] = image }
            self?.inflight[url] = nil
            return image
        }
        inflight[url] = task
        return await task.value
    }

    private static func download(_ url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) {
            for attempt in 0..<3 {
                if let data = try? await URLSession.shared.data(from: url).0,
                   let image = UIImage(data: data) {
                    // 云端抠图常常是 2000px 级原图，直接交给 SwiftUI 会按原尺寸
                    // 上传纹理；车库首屏是分页大图，多辆车并排时显存和合成都会吃紧。
                    // 先降到展示所需的尺寸，再按 alpha 裁透明边。
                    return trimmed(downscaled(image, maxDimension: 1_400))
                }
                try? await Task.sleep(nanoseconds: 400_000_000 * UInt64(attempt + 1))
            }
            return nil
        }.value
    }

    /// 云端抠图四周留白并不统一(实测内容只占画布的 57%~100%,中位 81%),
    /// 直接用会在卡片里显得又小又空。这里按 alpha 把四周透明边裁掉、只留 4% 呼吸位，
    /// 让每个车型在框里都尽量"填满",尺寸/构图也统一。
    nonisolated private static func trimmed(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0, cg.bitsPerPixel == 32 else { return image }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // 不要在这里加 translate/scale 翻转：位图上下文画完后，**缓冲区第 0 行本来就是图片顶行**
            // (已用 2x2 红蓝图实测)。之前多翻了一次，车是倒着的。
            context.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard drawn else { return image }

        var minX = width, minY = height, maxX = -1, maxY = -1
        pixels.withUnsafeBufferPointer { buffer in
            for y in 0..<height {
                let row = y * width * 4
                for x in 0..<width where buffer[row + x * 4 + 3] > 12 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return image }

        let contentWidth = maxX - minX + 1
        let contentHeight = maxY - minY + 1
        let pad = Int((Double(max(contentWidth, contentHeight)) * 0.04).rounded())
        let outWidth = contentWidth + pad * 2
        let outHeight = contentHeight + pad * 2
        // 本来就贴边(没留白)的图不折腾
        guard outWidth < width || outHeight < height else { return image }

        var out = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        let rendered: CGImage? = out.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: outWidth,
                height: outHeight,
                bitsPerComponent: 8,
                bytesPerRow: outWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.interpolationQuality = .high
            // 同上：不翻转，扫描出来的行号才能直接当裁剪/绘制坐标用
            context.draw(cg, in: CGRect(
                x: CGFloat(pad - minX),
                y: CGFloat(pad - minY),
                width: CGFloat(width),
                height: CGFloat(height)
            ))
            return context.makeImage()
        }
        guard let rendered else { return image }
        return UIImage(cgImage: rendered)
    }

    nonisolated private static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let size = CGSize(
            width: max((image.size.width * scale).rounded(), 1),
            height: max((image.size.height * scale).rounded(), 1)
        )
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// 路线封面下载器：后台封面常见 7000px 级原图，直接交给 AsyncImage 会按原尺寸解码。
/// 这里统一下载、降采样到展示所需尺寸并缓存，避免列表滚动时内存暴涨。
@MainActor
@Observable
final class RouteCoverPhotoLoader {
    static let shared = RouteCoverPhotoLoader()

    private(set) var images: [URL: UIImage] = [:]
    private var inflight: [URL: Task<UIImage?, Never>] = [:]

    func cached(_ url: URL) -> UIImage? { images[url] }

    func image(for url: URL) async -> UIImage? {
        if let image = images[url] { return image }
        if let running = inflight[url] { return await running.value }
        let task = Task<UIImage?, Never> { [weak self] in
            let image = await RouteCoverPhotoLoader.download(url)
            if let image { self?.images[url] = image }
            self?.inflight[url] = nil
            return image
        }
        inflight[url] = task
        return await task.value
    }

    private static func download(_ url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) {
            for attempt in 0..<2 {
                if let data = try? await URLSession.shared.data(from: url).0,
                   let image = UIImage(data: data) {
                    return downscaled(image, maxDimension: 1_600)
                }
                try? await Task.sleep(nanoseconds: 350_000_000 * UInt64(attempt + 1))
            }
            return nil
        }.value
    }

    nonisolated private static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxDimension else { return image }
        let scale = maxDimension / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// 车型图片本体：云端 `image_url` 有真图就用真图（透明底整车抠图，4:3，用 fit 不裁切），
/// 没有(或没下下来)就回落到按分类的线稿插画。调用方负责给深色底和圆角。
struct ModelImage: View {
    let model: VehicleModel?
    /// 插画四周留白(真图有自己的透明留白，不额外加)
    var artPadding: CGFloat = 0
    /// 下载完成后必须落到本视图状态里，SwiftUI 才会重新渲染；
    /// ModelPhotoLoader 的缓存不是 Observable，仅读缓存会让冷启动停在占位图。
    @State private var loadedPhoto: UIImage?

    private var remoteURL: URL? {
        guard let raw = model?.imageUrl?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    var body: some View {
        Group {
            if let photo = loadedPhoto ?? cachedPhoto {
                // 真车抠图常贴着画布边缘，留一点呼吸位，避免轮胎被卡片边切到
                Image(uiImage: photo).resizable().scaledToFit().padding(artPadding)
            } else {
                art
            }
        }
        .task(id: remoteURL) {
            guard let url = remoteURL else {
                loadedPhoto = nil
                return
            }
            if let cached = ModelPhotoLoader.shared.cached(url) {
                loadedPhoto = cached
                return
            }
            loadedPhoto = await ModelPhotoLoader.shared.image(for: url)
        }
    }

    /// 已经下载好的真图：先读缓存，保证列表滚动回来时首帧就是真图
    private var cachedPhoto: UIImage? {
        guard let url = remoteURL else { return nil }
        return ModelPhotoLoader.shared.cached(url)
    }

    private var art: some View {
        // 没有实车图时用系统摩托车实心图形占位：线稿在 68pt 下容易被看成自行车，
        // 与产品语境不符。实心轮廓在列表缩略图尺寸下更清楚。
        GeometryReader { geo in
            Image(systemName: "motorcycle.fill")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .foregroundStyle(Theme.listGray.opacity(0.50))
                .frame(width: geo.size.width * 0.62, height: geo.size.height * 0.62)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .padding(artPadding)
    }
}

/// 车型缩略图。
///
/// 原来是一块 72x72 的深色方块、图缩在中间 —— 抠图是 4:3 横构图，塞进正方形上下会空掉一大半，
/// 所以改成和抠图同比例的框(默认 96x72),并且**不再垫任何不透明底色**:真车抠图是透明 PNG,
/// 直接落在行的白卡片上即可，车也就真正"填满"了整个框。
struct ModelThumbnail: View {
    let model: VehicleModel?
    /// 框高(与原来一致，行高不变)
    var size: CGFloat = 72
    /// 框宽高比：贴近真车抠图的 4:3 横构图，才能贴边填满(纯 4:3 会挤掉车名的宽度)
    var aspectRatio: CGFloat = 1.25

    var body: some View {
        ModelImage(model: model, artPadding: size * 0.06)
            .frame(width: size * aspectRatio, height: size)
    }
}


// MARK: - 时长文案

/// 路线预计用时：不再把 180 分钟直接怼给用户
enum RideDurationText {
    static func parts(minutes: Int) -> (value: String, unit: String?) {
        let total = max(0, minutes)
        guard total >= 60 else { return ("\(total)", "分钟") }
        let hours = total / 60
        let rest = total % 60
        return rest == 0 ? ("\(hours)", "小时") : ("\(hours) 小时 \(rest)", "分")
    }

    /// 指标行用的紧凑时长：把「2 小时 30 分」拆成大字「2」和小字「小时 30 分」，
    /// 四列 20pt 指标行里不会再被截成「2…」。
    static func metricParts(minutes: Int) -> (value: String, unit: String?) {
        let total = max(0, minutes)
        guard total >= 60 else { return ("\(total)", "分钟") }
        let hours = total / 60
        let rest = total % 60
        return rest == 0 ? ("\(hours)", "小时") : ("\(hours)", "小时 \(rest) 分")
    }

    static func inline(minutes: Int) -> String {
        let part = parts(minutes: minutes)
        return part.unit.map { "\(part.value) \($0)" } ?? part.value
    }

    
    /// 记录列表用的中文时长：8 秒 / 10 分 8 秒 / 1 小时 2 分 8 秒
    static func words(seconds: Int) -> String {
        let total = max(0, seconds)
        if total < 60 { return "\(total) 秒" }
        let h = total / 3_600
        let m = (total % 3_600) / 60
        let s = total % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) 小时") }
        if m > 0 { parts.append("\(m) 分") }
        if s > 0 { parts.append("\(s) 秒") }
        return parts.joined(separator: " ")
    }
    /// 读屏用：屏幕上的「1 小时 8 分」在这里补成「1 小时 8 分钟」，
    /// 单念「分」容易被听成「八分」这种分数。
    static func spoken(seconds: Int) -> String {
        let text = words(seconds: seconds)
        if text.hasSuffix(" 分") { return String(text.dropLast(2)) + " 分钟" }
        return text
    }

    /// 单次骑行时长：不足 1 分钟用「18 秒」，其余用 m:ss / h:mm:ss
    static func elapsed(seconds: Int) -> String {
        let total = max(0, seconds)
        if total < 60 { return "\(total) 秒" }
        let h = total / 3_600
        let m = (total % 3_600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - 底部面板按内容贴合

/// 面板内容高度实测值。
struct SheetFitHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 让底部面板按内容高度贴合。
/// 固定高度的 detent 在内容比预设更短时，会把多余高度留在面板底部，
/// 看起来像「没加载完」。这里实测内容高度；空态/未加载时退回 fallback。
private struct FittedSheetHeight: ViewModifier {
    let fallback: CGFloat
    let maxHeight: CGFloat
    @State private var measured: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: SheetFitHeightKey.self, value: proxy.size.height)
                }
            )
            .onPreferenceChange(SheetFitHeightKey.self) { height in
                guard height > 0, abs(height - measured) > 0.5 else { return }
                measured = min(height, maxHeight)
            }
            .presentationDetents([.height(measured > 0 ? measured : fallback)])
    }
}

extension View {
    /// - Parameters:
    ///   - fallback: 内容还没量出来（或为空态）时使用的高度
    ///   - maxHeight: 上限，文字放大到撑满屏幕时不让面板超过可读高度
    func fittedSheetHeight(fallback: CGFloat, maxHeight: CGFloat = 620) -> some View {
        modifier(FittedSheetHeight(fallback: fallback, maxHeight: maxHeight))
    }
}

// MARK: - 分段控件

/// 分段控件：8pt 圆角浅灰轨道 + 6pt 圆角黑色选中片，44pt 热区。
/// 记录页的「全部 / 已完成」与统计页的「本周 / 本月」共用同一套比例，
/// 避免同一个 App 里出现两种高度或两种选中样式。
struct DesignSegmentedControl: View {
    let options: [String]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    selection = option
                } label: {
                    Text(option)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.white : Theme.textSecondary)
                        .frame(width: 76, height: 30)
                        .background(isSelected ? Theme.textPrimary : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        .frame(width: 76, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CardPressStyle(scale: 0.96))
                // 选中态只靠黑底白字表达时，旁白读不出当前筛选；补上系统选中特征。
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 44)
        .background {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(Theme.lightField)
                .frame(height: 36)
        }
    }
}

// MARK: - 等宽指标行

/// 指标行里「不参与等分」的子视图（分隔线）标记：宽度按自身固定，其余列严格等分。
private struct MetricRowFixedKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// 标记指标行里的分隔线：不参与等分，保留自身固定宽度。
    func metricRowFixed() -> some View {
        layoutValue(key: MetricRowFixedKey.self, value: true)
    }
}

/// 指标行的等宽列：每列分到的宽度完全一样。
/// 直接用 HStack 时，SwiftUI 会把剩余空间让给理想宽度更大的列，数字长短一变，
/// 竖向分隔线就跟着漂（骑行总结四列实测漂 8–19pt，同一个组件在四个页面各漂各的）。
struct MetricRowLayout: Layout {
    var spacing: CGFloat = 0

    private func columnWidth(total: CGFloat, subviews: Subviews) -> CGFloat {
        var fixed: CGFloat = 0
        var flexible = 0
        for view in subviews {
            if view[MetricRowFixedKey.self] {
                fixed += view.sizeThatFits(.unspecified).width
            } else {
                flexible += 1
            }
        }
        guard flexible > 0 else { return 0 }
        let gaps = spacing * CGFloat(max(0, subviews.count - 1))
        return max(0, (total - fixed - gaps) / CGFloat(flexible))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let column = columnWidth(total: width, subviews: subviews)
        var height: CGFloat = 0
        for view in subviews {
            let w = view[MetricRowFixedKey.self] ? view.sizeThatFits(.unspecified).width : column
            height = max(height, view.sizeThatFits(ProposedViewSize(width: w, height: nil)).height)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = columnWidth(total: bounds.width, subviews: subviews)
        var x = bounds.minX
        for view in subviews {
            let isFixed = view[MetricRowFixedKey.self]
            let w = isFixed ? view.sizeThatFits(.unspecified).width : column
            view.place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: w, height: bounds.height)
            )
            x += w + spacing
        }
    }
}

extension View {
    /// 浅灰色块分组：用底色而不是横线划分层级，与「我的」「设置」保持一致。
    func wellwayBandCard(cornerRadius: CGFloat = 16) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Theme.bandBackground)
        )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - 分页手势

/// 记录横向分页容器当前的内容偏移。
/// `ScrollTargetBehaviorContext` 只提供预测终点、容器尺寸和速度，没有
/// 当前 contentOffset；而没有当前位置就无法区分「从第 0 页向前拖 30%」
/// 和「从第 1 页往回拖 30%」，往回滑会被误判成下一页。
/// 用一个引用对象存实时偏移，供 `FlickPagingBehavior` 读取。
final class ScrollPagingTracker {
    var offset: CGFloat = 0
    /// 本轮手势按下时所在的整页页码。
    /// 不能每帧用 `offset / page` 四舍五入当基准页：拖过半屏后基准页会
    /// 跳到相邻页，位移量瞬间反向，表现就是「拖了 60% 却弹回原页」。
    var dragStartPage: CGFloat?
    /// 最近一次真正停在整页上的页码。程序滚动（点圆点、新增车辆后跳转）
    /// 结束后也靠它把锚点同步到新页。
    var settledPage: CGFloat?
    /// 分页宽度，由 `FlickPagingBehavior` 在每次手势结束时写入。
    var pageWidth: CGFloat = 0

    /// 记录实时偏移。只有几乎正落在整页上时才更新稳定页；
    /// 拖拽途中的中间位置不能改写锚点。
    func record(offset: CGFloat) {
        self.offset = offset
        guard pageWidth > 1 else { return }
        let page = offset / pageWidth
        let nearest = page.rounded()
        if abs(page - nearest) * pageWidth <= 2 {
            settledPage = nearest
        }
    }

    func beginDrag() {
        guard pageWidth > 1 else { return }
        dragStartPage = (offset / pageWidth).rounded()
    }

    func endDrag() {
        dragStartPage = nil
    }
}

enum PagingCoordinateSpace {
    static let name = "wellwayPager"
}

private struct PagingOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// 只测量容器宽度，用于把「当前停在整页上」换算成页码。
/// 宽度在首次布局时就能拿到，保证第一次滑动也有正确的基准页。
private struct PagingWidthReader: View {
    let tracker: ScrollPagingTracker

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { apply(proxy.size.width) }
                .onChange(of: proxy.size.width) { _, width in apply(width) }
        }
    }

    private func apply(_ width: CGFloat) {
        guard width > 1, abs(width - tracker.pageWidth) > 0.5 else { return }
        tracker.pageWidth = width
        tracker.record(offset: tracker.offset)
    }
}

/// 挂在分页内容背景上，把内容左边缘相对容器的位置换算成 contentOffset。
struct PagingOffsetReader: View {
    let tracker: ScrollPagingTracker

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: PagingOffsetPreferenceKey.self,
                value: -proxy.frame(in: .named(PagingCoordinateSpace.name)).minX
            )
        }
        .onPreferenceChange(PagingOffsetPreferenceKey.self) { offset in
            tracker.record(offset: offset)
        }
    }
}

extension View {
    /// 标在横向分页 ScrollView 上，供 `PagingOffsetReader` 计算偏移。
    func pagingCoordinateSpace() -> some View {
        coordinateSpace(name: PagingCoordinateSpace.name)
    }

    /// 记录分页偏移。iOS 18 起直接读 ScrollGeometry，不再用 GeometryReader
    /// 把一个会随每一帧滚动手势变化的 preference 往视图树上抛；后者会让
    /// 卡片所在的整块内容在滑动过程中反复失效，手感发涩。旧系统保留原实现。
    @ViewBuilder
    func pagingOffsetTracking(_ tracker: ScrollPagingTracker) -> some View {
        if #available(iOS 18.0, *) {
            onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.x
            } action: { _, offset in
                tracker.record(offset: offset)
            }
            // 手指按下的那一刻锁定基准页，整个拖拽过程不再变动。
            .onScrollPhaseChange { _, newPhase in
                switch newPhase {
                case .tracking, .interacting:
                    if tracker.dragStartPage == nil { tracker.beginDrag() }
                default:
                    tracker.endDrag()
                }
            }
            .background(PagingWidthReader(tracker: tracker))
        } else {
            background(PagingOffsetReader(tracker: tracker))
        }
    }
}

/// 横向卡片分页的翻页判定。
/// 系统 `.paging` 以「拖过一屏的一半」为准：整屏宽的卡片上，正常的一下轻扫
/// （通常只有屏宽的 1/4~1/3）会被弹回原页，手感像「划不动」。
/// 这里把翻页阈值降到 22%，并在松手速度足够快时至少翻一页，
/// 既保留系统滚动的跟手、方向锁和回弹，又不会让短滑失效。
struct FlickPagingBehavior: ScrollTargetBehavior {
    let tracker: ScrollPagingTracker
    var commitFraction: CGFloat = 0.22
    var flickVelocity: CGFloat = 260

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let page = context.containerSize.width
        guard page > 0 else { return }
        tracker.pageWidth = page

        // 以「按下时所在的页」为基准，看向拖拽方向移动了多少。
        // 没有手势信息时（旧系统或首次布局）退化为当前最近页。
        let currentPage = tracker.dragStartPage
            ?? tracker.settledPage
            ?? (tracker.offset / page).rounded()
        let proposedPage = target.rect.minX / page
        let movement = proposedPage - currentPage

        // 速度只用来判断「是不是一下轻甩」，方向一律以实际位移为准。
        // 不同系统版本对 velocity 正负号的定义不一致，拿符号判方向会在
        // 某些机型上把下一页翻成上一页。
        let isFlick = abs(context.velocity.dx) >= flickVelocity
        let threshold = isFlick ? 0.02 : commitFraction

        var pageIndex = currentPage
        if movement >= threshold {
            pageIndex = currentPage + 1
        } else if movement <= -threshold {
            pageIndex = currentPage - 1
        }

        target.rect.origin.x = max(0, pageIndex) * page
    }
}

/// 原生横向分页容器。
///
/// 拖拽、方向锁和松手后的减速全部交给 UIScrollView：只在
/// `scrollViewWillEndDragging` 里按 22% 位移 / 轻扫速度决定落点，再把系统的
/// `targetContentOffset` 设成该页边界。系统用自己的减速曲线滑过去，
/// 跟手、锁定和收尾都是原生手感（和相册、淘宝主图同一套机制）。
///
/// 不要改成 CADisplayLink 逐帧 `setContentOffset` 自定义曲线：大图分页每帧
/// 重新提交一次滚动位置，主线程和排版都跟着每帧走，录出来就是一顿一顿的。
private final class HorizontalPagingScrollView: UIScrollView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            // 外层首页是纵向 ScrollView。横向分页只接管明显偏横向的拖动，
            // 否则 UIScrollView 会在斜向手势里抢走外层的上下滚动。
            // 判定留一点余量：起手瞬间的速度方向有噪声，1:1 会把略斜的横滑
            // 误判成纵向滚动，表现就是「划一下没动」。
            if abs(velocity.y) > abs(velocity.x) * 1.6 {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

struct FlickPagingView<Page: View>: UIViewRepresentable {
    @Binding var index: Int
    let pageCount: Int
    let pageWidth: CGFloat
    let pageHeight: CGFloat
    /// 页内容本身发生变化时重建宿主视图；仅当前页变化不会重建，避免滚动中
    /// 反复替换 SwiftUI 视图树造成掉帧。
    let identity: AnyHashable
    /// 慢拖时至少要拖过一页宽度的多少比例才翻页。
    var commitFraction: CGFloat = 0.22
    /// 轻扫判定速度（points / second）。达到这个速度就至少翻一页。
    var flickVelocity: CGFloat = 300
    let content: (Int) -> Page

    init(
        index: Binding<Int>,
        pageCount: Int,
        pageWidth: CGFloat,
        pageHeight: CGFloat,
        identity: AnyHashable,
        commitFraction: CGFloat = 0.22,
        flickVelocity: CGFloat = 300,
        @ViewBuilder content: @escaping (Int) -> Page
    ) {
        _index = index
        self.pageCount = pageCount
        self.pageWidth = pageWidth
        self.pageHeight = pageHeight
        self.identity = identity
        self.commitFraction = commitFraction
        self.flickVelocity = flickVelocity
        self.content = content
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = HorizontalPagingScrollView()
        scrollView.delegate = context.coordinator
        // 不用 isPagingEnabled：翻页落点由代理按 commitFraction 决定。
        // 只改 targetContentOffset，减速本身仍然由系统完成。
        scrollView.isPagingEnabled = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.isDirectionalLockEnabled = true
        scrollView.decelerationRate = .fast
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear
        scrollView.scrollsToTop = false

        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        scrollView.addSubview(host.view)
        context.coordinator.host = host
        context.coordinator.scrollView = scrollView
        context.coordinator.sync(with: self, force: true)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.sync(with: self, force: false)
    }

    static func dismantleUIView(_ scrollView: UIScrollView, coordinator: Coordinator) {
        coordinator.host?.view.removeFromSuperview()
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        private var parent: FlickPagingView
        weak var scrollView: UIScrollView?
        var host: UIHostingController<AnyView>?

        private var appliedPageCount = -1
        private var appliedPageWidth: CGFloat = 0
        private var appliedPageHeight: CGFloat = 0
        private var appliedIdentity: AnyHashable?
        private var dragStartPage: CGFloat?
        private var reportedPage = 0
        private var isProgrammaticAnimating = false

        init(_ parent: FlickPagingView) {
            self.parent = parent
            super.init()
        }

        func sync(with parent: FlickPagingView, force: Bool) {
            self.parent = parent
            guard let scrollView else { return }

            let count = max(0, parent.pageCount)
            let width = max(0, parent.pageWidth)
            let height = max(0, parent.pageHeight)
            let needsRebuild = force
                || count != appliedPageCount
                || abs(width - appliedPageWidth) > 0.5
                || abs(height - appliedPageHeight) > 0.5
                || parent.identity != appliedIdentity

            if needsRebuild {
                appliedPageCount = count
                appliedPageWidth = width
                appliedPageHeight = height
                appliedIdentity = parent.identity

                host?.rootView = AnyView(pages())
                let size = CGSize(width: width * CGFloat(count), height: height)
                host?.view.frame = CGRect(origin: .zero, size: size)
                scrollView.contentSize = size
                scrollView.isScrollEnabled = count > 1
                scrollView.alwaysBounceHorizontal = count > 1
                scrollView.bounces = count > 1
            }

            guard width > 1, count > 0 else {
                reportedPage = 0
                return
            }

            let page = min(max(parent.index, 0), count - 1)
            // 手势和系统减速进行中时，不从 SwiftUI 侧抢滚动位置。
            guard dragStartPage == nil,
                  !isProgrammaticAnimating,
                  !scrollView.isDragging,
                  !scrollView.isDecelerating else { return }

            guard page != reportedPage else { return }

            reportedPage = page
            let targetX = CGFloat(page) * width
            if abs(scrollView.contentOffset.x - targetX) > 0.5 {
                isProgrammaticAnimating = true
                scrollView.setContentOffset(
                    CGPoint(x: targetX, y: scrollView.contentOffset.y),
                    animated: true
                )
            }
        }

        private func pages() -> some View {
            let count = max(0, parent.pageCount)
            let width = max(0, parent.pageWidth)
            let height = max(0, parent.pageHeight)
            return HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { page in
                    self.parent.content(page)
                        .frame(width: width, height: height)
                }
            }
            .frame(width: width * CGFloat(count), height: height, alignment: .leading)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            isProgrammaticAnimating = false
            guard parent.pageWidth > 1 else { return }
            // 从任意位置重新抓住时，以当前落点为基准判断松手方向。
            dragStartPage = scrollView.contentOffset.x / parent.pageWidth
        }

        func scrollViewWillEndDragging(
            _ scrollView: UIScrollView,
            withVelocity velocity: CGPoint,
            targetContentOffset: UnsafeMutablePointer<CGPoint>
        ) {
            let width = parent.pageWidth
            let count = parent.pageCount
            guard width > 1, count > 0 else {
                targetContentOffset.pointee = scrollView.contentOffset
                return
            }

            let startPage = dragStartPage
                ?? (scrollView.contentOffset.x / width).rounded()
            let proposedPage = targetContentOffset.pointee.x / width
            let movement = proposedPage - startPage
            // 代理回调里的 velocity 单位是 points / millisecond，和
            // flickVelocity 的 points / second 差 1000 倍。统一用 pan 手势
            // 的速度（points / second）判断轻扫。
            let panVelocity = scrollView.panGestureRecognizer.velocity(in: scrollView).x
            let releaseVelocity = abs(panVelocity) > 1 ? panVelocity : velocity.x * 1000
            let isFlick = abs(releaseVelocity) >= parent.flickVelocity
            let threshold = isFlick ? 0.02 : parent.commitFraction

            var targetPage = startPage
            if movement >= threshold {
                targetPage = startPage + 1
            } else if movement <= -threshold {
                targetPage = startPage - 1
            }
            targetPage = min(max(targetPage.rounded(), 0), CGFloat(count - 1))

            dragStartPage = nil
            // 只决定落点，把减速交还给系统。
            targetContentOffset.pointee.x = targetPage * width
            targetContentOffset.pointee.y = scrollView.contentOffset.y
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(toNearestPageIn: scrollView) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            settle(toNearestPageIn: scrollView)
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            isProgrammaticAnimating = false
            settle(toNearestPageIn: scrollView)
        }

        /// 系统减速结束后把位置精确对齐到页边界，并把页码回写给 SwiftUI。
        private func settle(toNearestPageIn scrollView: UIScrollView) {
            let width = parent.pageWidth
            guard width > 1, parent.pageCount > 0 else { return }
            let raw = (scrollView.contentOffset.x / width).rounded()
            let page = min(max(Int(raw), 0), parent.pageCount - 1)
            let targetX = CGFloat(page) * width
            if abs(scrollView.contentOffset.x - targetX) > 0.5 {
                scrollView.setContentOffset(
                    CGPoint(x: targetX, y: scrollView.contentOffset.y),
                    animated: false
                )
            }
            reportedPage = page
            if parent.index != page {
                parent.index = page
            }
        }
    }
}

// MARK: - 通用排版组件（Uber Base 复现）

/// 页面布局常量。Uber Base 卡片左右 16；WELLWAY 保留品牌 20 的页面边距，
/// 卡片内部统一 16。新页面不要再写魔法数字。
enum WellwayLayout {
    /// 页面左右边距（品牌值）
    static let pageMargin: CGFloat = 20
    /// 卡片内部内边距（Uber Base）
    static let cardPadding: CGFloat = 16
    /// 卡片间距（Uber Base）
    static let cardGap: CGFloat = 12
    /// 列表行最小高度（Uber Base 标准）
    static let rowHeight: CGFloat = 64
    /// 紧凑列表行最小高度（Uber Base compact）
    static let rowHeightCompact: CGFloat = 48
    /// 最小触控目标（Uber Base）
    static let hitTarget: CGFloat = 48
}

/// 分区标题：上下 16，右侧可选动作；动作热区至少 48。
struct SectionHeading: View {
    let title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minHeight: WellwayLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 8)
    }
}

/// 标准/紧凑列表行。标准 64、紧凑 48；chevron 只表示「进入下一级」，
/// 整行只有一个动作时整行可点。
struct WellwayListItem<Leading: View, Trailing: View>: View {
    var compact: Bool = false
    var showsChevron: Bool = false
    let leading: Leading
    let title: String
    var subtitle: String? = nil
    let trailing: Trailing

    init(
        title: String,
        subtitle: String? = nil,
        compact: Bool = false,
        showsChevron: Bool = false,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.compact = compact
        self.showsChevron = showsChevron
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.chevron)
            }
        }
        .padding(.horizontal, WellwayLayout.cardPadding)
        .frame(minHeight: compact ? WellwayLayout.rowHeightCompact : WellwayLayout.rowHeight)
        .contentShape(Rectangle())
    }
}

extension WellwayListItem where Leading == EmptyView, Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, compact: Bool = false, showsChevron: Bool = false) {
        self.init(
            title: title,
            subtitle: subtitle,
            compact: compact,
            showsChevron: showsChevron,
            leading: { EmptyView() },
            trailing: { EmptyView() }
        )
    }
}

/// 筛选 Chip：圆角矩形、两端对齐的条带里使用；选中反色，不靠颜色区分。
struct WellwayChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? Color.white : Theme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(isSelected ? Theme.textPrimary : Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay {
                    if !isSelected {
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .stroke(Theme.cardStroke, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle(scale: 0.96))
        .animation(Motion.chip, value: isSelected)
    }
}

// MARK: - 定位点（Uber Base Location Puck）

/// 全局导航箭头素材，模板渲染以跟随所在上下文着色。
struct WellwayNavArrow: View {
    var body: some View {
        Image("NavArrow")
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .accessibilityHidden(true)
    }
}

/// 定位点的两种语义：
/// - consumer：地图上的“我”，小尺寸、常驻
/// - navigation：骑行导航中的车头，尺寸更大、带导航箭头
enum WellwayPuckMode {
    case consumer
    case navigation
}

enum WellwayPuckSize {
    case small
    case medium
    case large

    /// 导航态基准白盘直径：Uber Base 36 / 54 / 72。
    var navigationDiameter: CGFloat {
        switch self {
        case .small: return 36
        case .medium: return 54
        case .large: return 72
        }
    }
}

/// 统一用户定位点。地图上的“我”只能从这里取，页面不再各画一个绿点。
///
/// Consumer：12pt 核心 + 1.5pt 白描边 + 上方航向箭头 + 12% 精度环。
/// Navigation：72pt 基准白盘 + 6pt 品牌色描边 + 黑色导航箭头。
struct WellwayLocationPuck: View {
    var mode: WellwayPuckMode = .consumer
    /// 航向角，0 表示正北。
    var heading: Double = 0
    var size: WellwayPuckSize = .medium
    var tint: Color = Theme.routeSignal
    var showsAccuracyRing: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch mode {
            case .consumer: consumerPuck
            case .navigation: navigationPuck
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mode == .consumer ? "我的位置" : "导航中的车辆位置")
        .animation(reduceMotion ? Motion.instant : Motion.puck, value: heading)
    }

    // MARK: Consumer

    private var consumerPuck: some View {
        ZStack {
            if showsAccuracyRing {
                Circle()
                    .fill(tint.opacity(0.12))
                    .frame(width: 44, height: 44)
            }

            Circle()
                .fill(Color.white)
                .frame(width: 22, height: 22)
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)

            Circle()
                .fill(tint)
                .frame(width: 13, height: 13)
                .overlay {
                    Circle().stroke(Color.white, lineWidth: 1.5)
                }

            WellwayNavArrow()
                .frame(width: 13, height: 12)
                .foregroundStyle(tint)
                .rotationEffect(.degrees(heading))
                .offset(y: -17)
        }
        .frame(width: 44, height: 44)
    }

    // MARK: Navigation

    private var navigationPuck: some View {
        let diameter = size.navigationDiameter
        return ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: diameter, height: diameter)
                .shadow(color: .black.opacity(0.22), radius: 10, y: 4)

            Circle()
                .stroke(tint, lineWidth: max(4, diameter * 0.11))
                .frame(width: diameter - 7, height: diameter - 7)

            WellwayNavArrow()
                .frame(width: diameter * 0.36, height: diameter * 0.33)
                .foregroundStyle(Theme.darkBackground)
                .rotationEffect(.degrees(heading))
                .offset(y: -diameter * 0.025)
        }
        .frame(width: diameter, height: diameter)
    }
}

// MARK: - Banner（Uber Base：可关闭、单一动作、语义色）

enum WellwayBannerKind {
    case info
    case success
    case warning
    case error

    var icon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .info: return Theme.textSecondary
        case .success: return Theme.successText
        case .warning: return Color(red: 0xB4 / 255, green: 0x64 / 255, blue: 0x00 / 255)
        case .error: return Theme.danger
        }
    }
}

/// 页面内提示条：不打断内容，只说明状态并给出一个动作。
/// 与 Snackbar 的分工：Banner 常驻在内容流里，Snackbar 浮在页面底部短暂出现。
struct WellwayBanner: View {
    var kind: WellwayBannerKind
    var title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: kind.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(kind.tint)
                .frame(width: 24, height: 24)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let message, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 4)

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 4)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                .padding(.vertical, -12)
            }

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                .padding(.vertical, -14)
                .padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(kind.tint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(kind.tint.opacity(0.16), lineWidth: 1)
        }
    }
}

/// 浮层轻提示：12 圆角、16 内边距、24pt 图标盒、深色 96% 底。
/// 与 Banner 的分工：Snackbar 浮在内容之上、短暂出现，不占文档流。
struct WellwaySnackbar: View {
    let text: String
    var icon: String? = "checkmark"

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(.white.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .padding(.top, icon == nil ? 0 : 3)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color(red: 0.16, green: 0.17, blue: 0.19).opacity(0.96))
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 选择控件

/// 复选框：22pt 方块 + 48pt 行热区。选中用实心黑底白勾，不靠颜色单独表意。
struct WellwayCheckbox: View {
    @Binding var isOn: Bool
    var title: String
    var subtitle: String? = nil

    var body: some View {
        Button {
            Haptics.selection()
            isOn.toggle()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .fill(isOn ? Theme.textPrimary : Color.clear)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                            .stroke(isOn ? Theme.textPrimary : Theme.chevron, lineWidth: 1.5)
                    }
                    .overlay {
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.leading)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .frame(minHeight: WellwayLayout.hitTarget, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// 单选框：22pt 圆环 + 10pt 实心点。
struct WellwayRadio: View {
    @Binding var isOn: Bool
    var title: String
    var subtitle: String? = nil

    var body: some View {
        Button {
            Haptics.selection()
            isOn = true
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Circle()
                    .stroke(isOn ? Theme.textPrimary : Theme.chevron, lineWidth: 1.5)
                    .overlay {
                        if isOn {
                            Circle()
                                .fill(Theme.textPrimary)
                                .frame(width: 10, height: 10)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.leading)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .frame(minHeight: WellwayLayout.hitTarget, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// 展开/收起：标题行 56pt，右侧 chevron 旋转；内容只做纵向展开。
struct WellwayAccordion<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isExpanded: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(Motion.standard) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.chevron)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(.vertical, 14)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityAddTraits(isExpanded ? [.isButton, .isSelected] : .isButton)

            if isExpanded {
                content()
                    .padding(.bottom, 16)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

// MARK: - 数据展示

/// 线性进度：6pt 轨道、圆角 3、单一语义色。
struct WellwayProgressBar: View {
    var value: Double
    var tint: Color = Theme.textPrimary
    var height: CGFloat = 6

    private var clamped: Double { min(max(value, 0), 1) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.lightField)
                Capsule()
                    .fill(tint)
                    .frame(width: max(height, geo.size.width * clamped))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("进度")
        .accessibilityValue("\(Int(clamped * 100))%")
    }
}

enum WellwayStatusKind {
    case neutral
    case positive
    case warning
    case negative
    case accent

    var foreground: Color {
        switch self {
        case .neutral: return Theme.textSecondary
        case .positive: return Theme.successText
        case .warning: return Color(red: 0x8A / 255, green: 0x4D / 255, blue: 0x00 / 255)
        case .negative: return Theme.danger
        case .accent: return Theme.routeSignal
        }
    }
}

/// 状态胶囊：只用文字 + 语义色，不加边框，避免一屏到处是描边。
struct WellwayStatusPill: View {
    let text: String
    var kind: WellwayStatusKind = .neutral

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(kind.foreground)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(kind.foreground.opacity(0.1))
            .clipShape(Capsule())
    }
}

/// 键值行：左标签右值，值为等宽数字时右对齐不跳动。
struct WellwayKeyValueRow: View {
    let label: String
    let value: String
    var valueColor: Color = Theme.textPrimary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 40)
    }
}

/// 简单数据表：卡片内表头 + 行；只有表格内部允许发丝线。
struct WellwayTable: View {
    let columns: [String]
    let rows: [[String]]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    Text(column)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .trailing)
                }
            }
            .padding(.vertical, 10)

            Rectangle()
                .fill(Theme.separator)
                .frame(height: 1)

            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: 8) {
                    ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                        Text(cell)
                            .font(.system(size: 13, weight: index == 0 ? .medium : .regular))
                            .foregroundStyle(index == 0 ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .trailing)
                    }
                }
                .frame(height: 40)

                if rowIndex < rows.count - 1 {
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)
                }
            }
        }
        .padding(.horizontal, 16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
    }
}
