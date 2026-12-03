import SwiftUI
import UIKit
import CoreLocation

/// WellWay 内记录时，用户需要先接驳到路线的哪一端。
/// nil 表示从当前位置直接开始记录，不规划接驳路线。
enum RideConnectorTarget: Equatable {
    case start
    case end
}

/// iOS 不提供「列出所有可导航 App」的系统 API，也不能读取其他 App 的图标。
/// 这里维护一份常见导航 App 白名单，用各自的 URL Scheme + canOpenURL 判断是否安装，
/// 图标使用与微信导航列表一致的官方 App Store 图标资源。
enum MapAppKind: String, CaseIterable, Identifiable {
    case wellway
    case amap
    case baidu
    case tencent
    case apple
    case google

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wellway: return "WellWay 骑行模式"
        case .amap: return "高德地图"
        case .baidu: return "百度地图"
        case .tencent: return "腾讯地图"
        case .apple: return "苹果地图"
        case .google: return "Google 地图"
        }
    }

    var subtitle: String {
        switch self {
        case .wellway: return "记录轨迹与打卡"
        case .amap: return "跳转后在高德内切换摩托车路线"
        case .baidu: return "支持摩托车路线与实时路况"
        case .tencent: return "支持驾车路线与实时路况"
        case .apple: return "仅驾车导航，无摩托车模式"
        case .google: return "驾车路线，境外使用"
        }
    }

    /// App Store 官方图标资源名；苹果地图使用系统自带的绘制图标。
    var iconAsset: String? {
        switch self {
        case .amap: return "MapIconAmap"
        case .baidu: return "MapIconBaidu"
        case .tencent: return "MapIconTencent"
        case .google: return "MapIconGoogle"
        case .wellway, .apple: return nil
        }
    }

    /// 用于 canOpenURL 检测的 scheme。苹果地图总是可用，不参与过滤。
    var probeScheme: String? {
        switch self {
        case .wellway: return nil
        case .amap: return "iosamap"
        case .baidu: return "baidumap"
        case .tencent: return "qqmap"
        case .apple: return nil
        case .google: return "comgooglemaps"
        }
    }

    @MainActor
    func isInstalled() -> Bool {
        if self == .apple { return true }
        guard let probeScheme, let url = URL(string: "\(probeScheme)://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }
}

@MainActor
enum MapAppCatalog {
    /// 顺序即展示顺序：自家模式最前，其次国内常用地图，最后苹果/Google。
    static func available() -> [MapAppKind] {
        MapAppKind.allCases.filter { $0 == .wellway || $0.isInstalled() }
    }

    static func title(for kind: String) -> String {
        MapAppKind(rawValue: kind)?.title ?? "地图"
    }
}

/// 导航 App 图标：第三方地图直接用官方 App Store 图标，
/// WellWay 用品牌字标，苹果地图用系统地图图形绘制，保证一眼可辨。
struct MapAppIcon: View {
    let kind: MapAppKind
    var size: CGFloat = 44

    private var corner: CGFloat { size * 0.225 }

    var body: some View {
        Group {
            if let asset = kind.iconAsset {
                Image(asset)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .stroke(Color.black.opacity(0.06), lineWidth: 1)
                    }
            } else if kind == .wellway {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color.black)
                    .frame(width: size, height: size)
                    .overlay {
                        Image("BrandMarkLight")
                            .resizable()
                            .scaledToFit()
                            .padding(size * 0.15)
                    }
            } else {
                appleMapsIcon
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// 苹果地图没有可随包分发的官方图标资源，这里用地图路网 + 绿色定位针复刻系统图标观感。
    private var appleMapsIcon: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color(red: 0.98, green: 0.97, blue: 0.94))
            .frame(width: size, height: size)
            .overlay {
                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height
                    ZStack {
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: h * 0.64))
                            path.addCurve(
                                to: CGPoint(x: w, y: h * 0.42),
                                control1: CGPoint(x: w * 0.34, y: h * 0.52),
                                control2: CGPoint(x: w * 0.66, y: h * 0.74)
                            )
                        }
                        .stroke(Color(red: 0.62, green: 0.84, blue: 0.95), lineWidth: max(2, w * 0.10))

                        Path { path in
                            path.move(to: CGPoint(x: -w * 0.05, y: h * 0.30))
                            path.addLine(to: CGPoint(x: w * 1.05, y: h * 0.86))
                            path.move(to: CGPoint(x: w * 0.28, y: -h * 0.05))
                            path.addLine(to: CGPoint(x: w * 0.52, y: h * 1.05))
                        }
                        .stroke(Color(red: 0.99, green: 0.82, blue: 0.38), lineWidth: max(1.6, w * 0.07))

                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: w * 0.46, weight: .bold))
                            .foregroundStyle(Color(red: 0.13, green: 0.66, blue: 0.34), Color.white)
                            .offset(y: -h * 0.06)
                    }
                    .frame(width: w, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(Color.black.opacity(0.06), lineWidth: 1)
            }
    }
}


/// 第三方地图 URL 拼装。所有入参都是 WGS-84 原始坐标：
/// 高德用 dev=1 让 App 自行纠偏；百度/腾讯通过 coord_type=wgs84/1 声明坐标系；
/// 苹果/Google 本来就吃 WGS-84。
@MainActor
enum MapNavigator {
    static func open(
        kind: String,
        route: Route,
        current: CLLocationCoordinate2D?,
        start: CLLocationCoordinate2D?,
        end: CLLocationCoordinate2D?,
        toStart: Bool
    ) {
        switch MapAppKind(rawValue: kind) ?? .apple {
        case .amap:
            openAmap(route: route, current: current, start: start, end: end, toStart: toStart)
        case .baidu:
            openBaidu(route: route, current: current, start: start, end: end, toStart: toStart)
        case .tencent:
            openTencent(route: route, current: current, start: start, end: end, toStart: toStart)
        case .google:
            openGoogle(route: route, current: current, start: start, end: end, toStart: toStart)
        case .wellway:
            // 自家模式不打开外部地图，由调用方切回 App 内骑行记录。
            return
        case .apple:
            openApple(route: route, current: current, start: start, end: end, toStart: toStart)
        }
    }

    private static func destination(route: Route, start: CLLocationCoordinate2D?, end: CLLocationCoordinate2D?, toStart: Bool)
        -> (coordinate: CLLocationCoordinate2D?, name: String) {
        if toStart, let start {
            return (start, route.startName ?? "路线起点")
        }
        return (end, route.endName ?? route.name)
    }

    private static func openAmap(
        route: Route,
        current: CLLocationCoordinate2D?,
        start: CLLocationCoordinate2D?,
        end: CLLocationCoordinate2D?,
        toStart: Bool
    ) {
        let dest = destination(route: route, start: start, end: end, toStart: toStart)
        var legacy = URLComponents(string: "iosamap://path")
        var items = [
            URLQueryItem(name: "sourceApplication", value: "WELLWAY"),
            URLQueryItem(name: "t", value: "3"),
            URLQueryItem(name: "dev", value: "1")
        ]
        if let coordinate = dest.coordinate {
            items.append(URLQueryItem(name: "dlat", value: "\(coordinate.latitude)"))
            items.append(URLQueryItem(name: "dlon", value: "\(coordinate.longitude)"))
            items.append(URLQueryItem(name: "dname", value: dest.name))
        } else {
            items.append(URLQueryItem(name: "dname", value: dest.name))
        }
        if let current {
            items.append(URLQueryItem(name: "slat", value: "\(current.latitude)"))
            items.append(URLQueryItem(name: "slon", value: "\(current.longitude)"))
            items.append(URLQueryItem(name: "sname", value: "我的位置"))
        } else if !toStart, let routeStart = start {
            // 没有实时定位时沿用「路线起点 → 终点」，但不冒充当前位置。
            items.append(URLQueryItem(name: "slat", value: "\(routeStart.latitude)"))
            items.append(URLQueryItem(name: "slon", value: "\(routeStart.longitude)"))
            items.append(URLQueryItem(name: "sname", value: route.startName ?? "路线起点"))
        }
        legacy?.queryItems = items
        if let url = legacy?.url, UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
            return
        }

        var comps = URLComponents(string: "https://uri.amap.com/navigation")
        var webItems: [URLQueryItem] = []
        if let current {
            webItems.append(URLQueryItem(name: "from", value: "\(current.longitude),\(current.latitude),我的位置"))
        } else if !toStart, let routeStart = start {
            webItems.append(URLQueryItem(name: "from", value: "\(routeStart.longitude),\(routeStart.latitude),\(route.startName ?? "路线起点")"))
        }
        if let coordinate = dest.coordinate {
            webItems.append(URLQueryItem(name: "to", value: "\(coordinate.longitude),\(coordinate.latitude),\(dest.name)"))
        } else {
            webItems.append(URLQueryItem(name: "to", value: dest.name))
        }
        webItems.append(URLQueryItem(name: "mode", value: "ride"))
        webItems.append(URLQueryItem(name: "callnative", value: "1"))
        webItems.append(URLQueryItem(name: "src", value: "wellway"))
        comps?.queryItems = webItems
        if let url = comps?.url { UIApplication.shared.open(url) }
    }

    private static func openBaidu(
        route: Route,
        current: CLLocationCoordinate2D?,
        start: CLLocationCoordinate2D?,
        end: CLLocationCoordinate2D?,
        toStart: Bool
    ) {
        let dest = destination(route: route, start: start, end: end, toStart: toStart)
        var items: [URLQueryItem] = [
            URLQueryItem(name: "coord_type", value: "wgs84"),
            URLQueryItem(name: "mode", value: "driving"),
            URLQueryItem(name: "src", value: "com.wellway.WELLWAY")
        ]
        if let current {
            items.append(URLQueryItem(name: "origin", value: "latlng:\(current.latitude),\(current.longitude)|name:我的位置"))
        }
        if let coordinate = dest.coordinate {
            items.append(URLQueryItem(name: "destination", value: "latlng:\(coordinate.latitude),\(coordinate.longitude)|name:\(dest.name)"))
        } else {
            items.append(URLQueryItem(name: "destination", value: dest.name))
        }

        var comps = URLComponents()
        comps.scheme = "baidumap"
        comps.host = "map"
        comps.path = "/direction"
        comps.queryItems = items
        if let url = comps.url, UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
            return
        }

        var web = URLComponents(string: "https://api.map.baidu.com/direction")
        var webItems = items.filter { $0.name != "src" }
        webItems.append(URLQueryItem(name: "output", value: "html"))
        webItems.append(URLQueryItem(name: "src", value: "wellway"))
        web?.queryItems = webItems
        if let url = web?.url { UIApplication.shared.open(url) }
    }

    private static func openTencent(
        route: Route,
        current: CLLocationCoordinate2D?,
        start: CLLocationCoordinate2D?,
        end: CLLocationCoordinate2D?,
        toStart: Bool
    ) {
        let dest = destination(route: route, start: start, end: end, toStart: toStart)
        var items: [URLQueryItem] = [
            URLQueryItem(name: "type", value: "drive"),
            URLQueryItem(name: "from", value: "我的位置"),
            URLQueryItem(name: "referer", value: "WELLWAY"),
            URLQueryItem(name: "coord_type", value: "1")
        ]
        if let current {
            items.append(URLQueryItem(name: "fromcoord", value: "\(current.latitude),\(current.longitude)"))
        }
        if let coordinate = dest.coordinate {
            items.append(URLQueryItem(name: "to", value: dest.name))
            items.append(URLQueryItem(name: "tocoord", value: "\(coordinate.latitude),\(coordinate.longitude)"))
        } else {
            items.append(URLQueryItem(name: "to", value: dest.name))
        }

        var comps = URLComponents()
        comps.scheme = "qqmap"
        comps.host = "map"
        comps.path = "/routeplan"
        comps.queryItems = items
        if let url = comps.url, UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
            return
        }

        var web = URLComponents(string: "https://apis.map.qq.com/uri/v1/routeplan")
        web?.queryItems = items
        if let url = web?.url { UIApplication.shared.open(url) }
    }

    private static func openGoogle(
        route: Route,
        current: CLLocationCoordinate2D?,
        start: CLLocationCoordinate2D?,
        end: CLLocationCoordinate2D?,
        toStart: Bool
    ) {
        let dest = destination(route: route, start: start, end: end, toStart: toStart)
        var items: [URLQueryItem] = [URLQueryItem(name: "directionsmode", value: "driving")]
        if let current {
            items.append(URLQueryItem(name: "saddr", value: "\(current.latitude),\(current.longitude)"))
        }
        if let coordinate = dest.coordinate {
            items.append(URLQueryItem(name: "daddr", value: "\(coordinate.latitude),\(coordinate.longitude)"))
        } else {
            items.append(URLQueryItem(name: "daddr", value: dest.name))
        }

        var comps = URLComponents()
        comps.scheme = "comgooglemaps"
        comps.queryItems = items
        if let url = comps.url, UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
            return
        }

        var web = URLComponents(string: "https://www.google.com/maps/dir/")
        var webItems: [URLQueryItem] = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "travelmode", value: "driving")]
        if let current {
            webItems.append(URLQueryItem(name: "origin", value: "\(current.latitude),\(current.longitude)"))
        }
        if let coordinate = dest.coordinate {
            webItems.append(URLQueryItem(name: "destination", value: "\(coordinate.latitude),\(coordinate.longitude)"))
        } else {
            webItems.append(URLQueryItem(name: "destination", value: dest.name))
        }
        web?.queryItems = webItems
        if let url = web?.url { UIApplication.shared.open(url) }
    }

    private static func openApple(
        route: Route,
        current: CLLocationCoordinate2D?,
        start: CLLocationCoordinate2D?,
        end: CLLocationCoordinate2D?,
        toStart: Bool
    ) {
        let dest = destination(route: route, start: start, end: end, toStart: toStart)
        var items: [URLQueryItem] = [URLQueryItem(name: "dirflg", value: "d")]
        if let current {
            items.append(URLQueryItem(name: "saddr", value: "\(current.latitude),\(current.longitude)"))
        } else if !toStart, let start {
            items.append(URLQueryItem(name: "saddr", value: "\(start.latitude),\(start.longitude)"))
        }
        if let coordinate = dest.coordinate {
            items.append(URLQueryItem(name: "daddr", value: "\(coordinate.latitude),\(coordinate.longitude)"))
        } else {
            items.append(URLQueryItem(name: "daddr", value: dest.name))
        }
        var comps = URLComponents()
        comps.scheme = "maps"
        comps.queryItems = items
        if let url = comps.url {
            UIApplication.shared.open(url)
        }
    }
}
