import SwiftUI
import CoreLocation

// MARK: - 归一化天气模型(和风 QWeather 优先，Open-Meteo 兜底)

/// 单点当前天气 + 逐小时 + 灾害预警
/// - `current` / `daily` 沿用 Open-Meteo 字段名：和风的数据也归一化到这套字段，UI 只认一套。
/// - `hourly` / `warnings` / `source` 为 v1.1 新增：和风有值，Open-Meteo 兜底时为空。
struct WeatherSnapshot: Codable, Equatable {
    struct Current: Codable, Equatable {
        let temperature2m: Double
        let relativeHumidity2m: Double
        let apparentTemperature: Double
        let weatherCode: Int
        let windSpeed10m: Double
        let windDirection10m: Double

        // 详情页可视化用的补充字段。和风 / Open-Meteo 有值才展示对应卡片，
        // 缺失时直接隐藏，不用推测值把界面填满。
        var cloudCover: Double? = nil       // %
        var precipitation: Double? = nil    // mm
        var visibility: Double? = nil       // 米（和风公里已归一化）
        var surfacePressure: Double? = nil  // hPa
        var dewPoint: Double? = nil         // °C
        var uvIndex: Double? = nil
        var isDay: Int? = nil

        enum CodingKeys: String, CodingKey {
            case temperature2m = "temperature_2m"
            case relativeHumidity2m = "relative_humidity_2m"
            case apparentTemperature = "apparent_temperature"
            case weatherCode = "weather_code"
            case windSpeed10m = "wind_speed_10m"
            case windDirection10m = "wind_direction_10m"
            case cloudCover = "cloud_cover"
            case precipitation
            case visibility
            case surfacePressure = "surface_pressure"
            case dewPoint = "dew_point_2m"
            case uvIndex = "uv_index"
            case isDay = "is_day"
        }
    }

    struct Daily: Codable, Equatable {
        let sunrise: [String]
        let sunset: [String]
    }

    let current: Current
    let daily: Daily

    /// "qweather" | "open-meteo"
    var source: String? = nil
    /// 和风 now.text(如"多云"),Open-Meteo 下为 nil(由 weather_code 推)
    var placeText: String? = nil
    var hourly: [HourlyForecast]? = nil
    /// 当前小时之前的一小段逐小时数据，供首页「前后 4 小时」曲线使用。
    /// 和风 24h 接口只有未来，值为 nil；Open-Meteo 兜底时会带回过去 6 小时。
    var pastHourly: [HourlyForecast]? = nil
    var warnings: [WeatherWarning]? = nil
}

enum WeatherService {
    private struct OpenMeteoResponse: Decodable {
        struct Hourly: Decodable {
            let time: [String]
            let temperature2m: [Double]
            let weatherCode: [Int]
            let precipitationProbability: [Int?]?

            enum CodingKeys: String, CodingKey {
                case time
                case temperature2m = "temperature_2m"
                case weatherCode = "weather_code"
                case precipitationProbability = "precipitation_probability"
            }
        }

        let current: WeatherSnapshot.Current
        let daily: WeatherSnapshot.Daily
        let hourly: Hourly?
    }

    static func fetch(lat: Double, lng: Double) async throws -> WeatherSnapshot {
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", lng)),
            URLQueryItem(
                name: "current",
                value: "temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m,cloud_cover,precipitation,visibility,surface_pressure,dew_point_2m,uv_index,is_day"
            ),
            URLQueryItem(name: "daily", value: "sunrise,sunset"),
            URLQueryItem(
                name: "hourly",
                value: "temperature_2m,weather_code,precipitation_probability"
            ),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "2"),
            // 首页气温曲线要画当前小时之前 4 小时；只靠 forecast_days 在凌晨
            // 会没有历史点，past_days 保证跨过零点也有完整 9 个点。
            URLQueryItem(name: "past_days", value: "1"),
        ]
        // 超时 10s + 失败重试一次(移动网络下首次请求偶发超时)
        var request = URLRequest(url: comps.url!, timeoutInterval: 10)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            return try decode(data)
        } catch {
            try? await Task.sleep(for: .milliseconds(1200))
            let (data, _) = try await URLSession.shared.data(for: request)
            return try decode(data)
        }
    }

    private static func decode(_ data: Data) throws -> WeatherSnapshot {
        let response = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
        var snapshot = WeatherSnapshot(current: response.current, daily: response.daily)
        snapshot.source = "open-meteo"

        if let hourly = response.hourly {
            let count = min(
                hourly.time.count,
                min(hourly.temperature2m.count, hourly.weatherCode.count)
            )
            let mapped = (0..<count).map { index in
                let code = hourly.weatherCode[index]
                let pop = hourly.precipitationProbability.flatMap {
                    index < $0.count ? $0[index] : nil
                }
                return HourlyForecast(
                    id: hourly.time[index],
                    time: hourly.time[index],
                    temp: hourly.temperature2m[index],
                    icon: "",
                    text: WeatherVisuals.style(for: code).text,
                    pop: pop,
                    weatherCode: code
                )
            }
            let split = splitAtNow(mapped)
            snapshot.pastHourly = split.past
            snapshot.hourly = split.upcoming
        }
        return snapshot
    }

    /// Open-Meteo 的 hourly 从当天 0 点开始；按当前整点切开：
    /// `upcoming` 保持和风 24h 的「未来」语义，`past` 只留最近 6 小时给首页曲线。
    private static func splitAtNow(_ items: [HourlyForecast]) -> (past: [HourlyForecast], upcoming: [HourlyForecast]) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let now = Date()
        let cutoff = Calendar.current.date(
            bySettingHour: Calendar.current.component(.hour, from: now),
            minute: 0,
            second: 0,
            of: now
        ) ?? now
        var past: [HourlyForecast] = []
        var upcoming: [HourlyForecast] = []
        for item in items {
            guard let date = formatter.date(from: item.time) else {
                upcoming.append(item)
                continue
            }
            if date >= cutoff {
                upcoming.append(item)
            } else {
                past.append(item)
            }
        }
        return (Array(past.suffix(6)), upcoming)
    }
}

// MARK: - 空气质量(Open-Meteo Air Quality,免费、无需 key)

/// 当前空气指数(US AQI)
struct AirQualitySnapshot: Codable, Equatable {
    struct Current: Codable, Equatable {
        let usAqi: Int?
        var pm25: Double? = nil
        var pm10: Double? = nil

        enum CodingKeys: String, CodingKey {
            case usAqi = "us_aqi"
            case pm25 = "pm2_5"
            case pm10
        }
    }

    let current: Current
}

enum AirQualityService {
    static func fetch(lat: Double, lng: Double) async throws -> AirQualitySnapshot {
        var comps = URLComponents(string: "https://air-quality-api.open-meteo.com/v1/air-quality")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", lng)),
            URLQueryItem(name: "current", value: "us_aqi,pm2_5,pm10"),
        ]
        let request = URLRequest(url: comps.url!, timeoutInterval: 10)
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            return try JSONDecoder().decode(AirQualitySnapshot.self, from: data)
        } catch {
            try? await Task.sleep(for: .milliseconds(1200))
            let (data, _) = try await URLSession.shared.data(for: request)
            return try JSONDecoder().decode(AirQualitySnapshot.self, from: data)
        }
    }
}

/// AQI 等级文案(US AQI 标准)
/// 接口返回的是 `us_aqi`，不能套用中国 HJ 633-2012 的「轻度 / 中度污染」分级。
enum AirQualityVisuals {
    static func level(_ aqi: Int) -> String {
        switch aqi {
        case ..<51: return "良好"
        case ..<101: return "中等"
        case ..<151: return "敏感人群不健康"
        case ..<201: return "不健康"
        case ..<301: return "非常不健康"
        default: return "危险"
        }
    }

    /// 与全站一致的克制配色：只表达「可骑 / 一般 / 不宜久留」三档
    static func color(_ aqi: Int) -> Color {
        switch aqi {
        case ..<51: return Theme.success
        case ..<151: return Color(red: 0xE0 / 255, green: 0x9B / 255, blue: 0x2D / 255)
        default: return Theme.danger
        }
    }
}

// MARK: - 天气 → 图标 / 文案 / 配色

enum WeatherVisuals {
    struct Style {
        let icon: String
        let tint: Color
        let sky: [Color]
        let text: String
    }

    /// 夜间不再给晴/多云套太阳图标；只改变图标与色调，天气文案保持一致。
    /// 图标统一使用 Phosphor Icons Bold 天气图标。
    static func style(for code: Int, isNight: Bool = false) -> Style {
        switch code {
        case 0, 1:
            return Style(
                icon: isNight ? "PhosphorWeatherMoon" : "PhosphorWeatherSun",
                tint: isNight
                    ? Color(red: 0.55, green: 0.64, blue: 0.82)
                    : Color(red: 1.0, green: 0.78, blue: 0.25),
                sky: isNight
                    ? [Color(red: 0.13, green: 0.17, blue: 0.28), Color(red: 0.30, green: 0.38, blue: 0.56)]
                    : [Color(red: 1.0, green: 0.88, blue: 0.55), Color(red: 0.45, green: 0.75, blue: 1.0)],
                text: "晴"
            )
        case 2:
            return Style(
                icon: isNight ? "PhosphorWeatherCloudMoon" : "PhosphorWeatherCloudSun",
                tint: isNight
                    ? Color(red: 0.55, green: 0.64, blue: 0.82)
                    : Color(red: 1.0, green: 0.78, blue: 0.25),
                sky: isNight
                    ? [Color(red: 0.17, green: 0.21, blue: 0.31), Color(red: 0.38, green: 0.45, blue: 0.60)]
                    : [Color(red: 0.9, green: 0.94, blue: 0.99), Color(red: 0.5, green: 0.68, blue: 0.92)],
                text: "多云"
            )
        case 3:
            return Style(
                icon: "PhosphorWeatherCloud",
                tint: Color(red: 0.55, green: 0.58, blue: 0.64),
                sky: [Color(red: 0.85, green: 0.87, blue: 0.9), Color(red: 0.58, green: 0.61, blue: 0.68)],
                text: "阴"
            )
        case 45, 48:
            return Style(
                icon: "PhosphorWeatherCloudFog",
                tint: Color(red: 0.5, green: 0.53, blue: 0.58),
                sky: [Color(red: 0.79, green: 0.81, blue: 0.84), Color(red: 0.6, green: 0.63, blue: 0.66)],
                text: "雾"
            )
        case 51, 53, 55, 56, 57:
            return Style(
                icon: "PhosphorWeatherCloudRain",
                tint: Color(red: 0.3, green: 0.55, blue: 0.95),
                sky: [Color(red: 0.72, green: 0.83, blue: 0.95), Color(red: 0.42, green: 0.6, blue: 0.84)],
                text: "小雨"
            )
        case 61, 63, 65, 66, 67, 80, 81, 82:
            return Style(
                icon: "PhosphorWeatherCloudRain",
                tint: Color(red: 0.25, green: 0.5, blue: 0.92),
                sky: [Color(red: 0.58, green: 0.72, blue: 0.9), Color(red: 0.33, green: 0.5, blue: 0.78)],
                text: "雨"
            )
        case 71, 73, 75, 77:
            return Style(
                icon: "PhosphorWeatherCloudSnow",
                tint: Color(red: 0.35, green: 0.68, blue: 0.92),
                sky: [Color(red: 0.87, green: 0.92, blue: 0.97), Color(red: 0.6, green: 0.77, blue: 0.92)],
                text: "雪"
            )
        case 95, 96, 99:
            return Style(
                icon: "PhosphorWeatherCloudLightning",
                tint: Color(red: 0.48, green: 0.38, blue: 0.86),
                sky: [Color(red: 0.52, green: 0.52, blue: 0.68), Color(red: 0.28, green: 0.3, blue: 0.48)],
                text: "雷雨"
            )
        default:
            return Style(
                icon: "PhosphorWeatherCloud",
                tint: Color(red: 0.55, green: 0.58, blue: 0.64),
                sky: [Color(red: 0.85, green: 0.87, blue: 0.9), Color(red: 0.58, green: 0.61, blue: 0.68)],
                text: "未知"
            )
        }
    }

    /// 逐小时天气的 time 形如 2026-11-06T21:00+08:00；夜间按 18:00–06:00 处理。
    static func hour(from iso: String) -> Int? {
        guard let tIndex = iso.firstIndex(of: "T") else { return nil }
        let afterT = iso[iso.index(after: tIndex)...]
        return Int(afterT.prefix(2))
    }

    static func isNight(iso: String) -> Bool {
        guard let hour = hour(from: iso) else { return false }
        return hour < 6 || hour >= 18
    }

    static func isNightNow() -> Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour < 6 || hour >= 18
    }

    /// 风向(8 方位)
    static func windDirection(_ deg: Double) -> String {
        let dirs = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
        let idx = Int((deg + 22.5).truncatingRemainder(dividingBy: 360) / 45)
        return dirs[idx]
    }

    /// "2026-08-24T05:31" → "05:31"
    static func time(_ iso: String) -> String {
        guard iso.count >= 16 else { return iso }
        return String(iso.suffix(5))
    }
}

// MARK: - 出发页骑行信息面板

/// 骑行参考：双地天气对比 + 骑行适宜度仪表盘 + 拥堵预估(高可视化，不只显示数字)
struct RideInfoPanel: View {
    let route: Route?
    let checkpoints: [Checkpoint]
    /// 出发页首屏只露出摘要，避免拥堵卡被底部按钮栏切掉半张；
    /// 调试页 / 其他入口默认仍然展开。
    let collapsible: Bool
    /// 出发页首屏空间紧张：摘要只留结论，标题与辅助信息用更短的写法，
    /// 把纵向空间让给路线卡和底部主按钮。
    let compact: Bool
    /// 展开时通知外层把面板滚到顶部，避免展开内容被底部按钮栏裁掉
    let onExpand: (() -> Void)?
    /// 把摘要里的适宜度回传给外层：出发页要据此在「不建议骑行」时先确认再出发
    let onSuitabilityChange: ((Int?) -> Void)?
    /// 把摘要里的天气文案（如「24° 晴」）回传给外层：出发页的四项确认条直接用，
    /// 不再为同一份数据重复发一次天气请求
    let onWeatherSummaryChange: ((String?) -> Void)?

    @State private var isExpanded: Bool

    init(route: Route?,
         checkpoints: [Checkpoint],
         collapsible: Bool = false,
         compact: Bool = false,
         initiallyExpanded: Bool = true,
         onExpand: (() -> Void)? = nil,
         onSuitabilityChange: ((Int?) -> Void)? = nil,
         onWeatherSummaryChange: ((String?) -> Void)? = nil) {
        self.route = route
        self.checkpoints = checkpoints
        self.collapsible = collapsible
        self.compact = compact
        self.onExpand = onExpand
        self.onSuitabilityChange = onSuitabilityChange
        self.onWeatherSummaryChange = onWeatherSummaryChange
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    @Environment(AuthManager.self) private var auth
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var riderCount: Int?
    @State private var riderStatsLoaded = false
    @State private var riderStatsFailed = false
    @State private var currentWeather: WeatherSnapshot?
    @State private var destWeather: WeatherSnapshot?
    @State private var currentLoading = false
    @State private var destLoading = false
    @State private var currentFailed = false
    @State private var destFailed = false
    @State private var locationAuth = CLLocationManager().authorizationStatus
    @State private var locationFetcher = OneShotLocationFetcher()
    @State private var cache: [String: WeatherSnapshot] = [:]
    @State private var currentPlaceName: String?
    @State private var currentCoordinate: CLLocationCoordinate2D?
    @State private var currentAQI: Int?

    /// 与天气详情页同一套数据卡：白底、20pt 圆角、极浅描边和投影。
    /// 出发页底色是白色，如果只铺白卡会没有边界，所以这里保留一圈细描边。
    private var insightCardBackground: some View {
        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color.white,
                        Color(red: 0xF7 / 255, green: 0xFA / 255, blue: 0xFD / 255)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .stroke(Color.black.opacity(0.045), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.035), radius: 10, y: 3)
    }

    /// 路线终点坐标(按 seq 取最后一个带坐标的打卡点)
    private var destCoordinate: (lat: Double, lng: Double)? {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { $0.wgsLatLng }
            .last
    }

    /// 后台行程统计与距离、天气、路况查询保持一致，直接使用原始 WGS-84 坐标。
    private var rawDestCoordinate: (lat: Double, lng: Double)? {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { cp -> (lat: Double, lng: Double)? in
                guard let lat = cp.lat, let lng = cp.lng else { return nil }
                return (lat, lng)
            }
            .last
    }

    private var destKey: String {
        guard let c = destCoordinate else { return "none" }
        return String(format: "%.2f,%.2f", c.lat, c.lng)
    }

    private var routeKey: String {
        route.map { "\($0.id)" } ?? "none"
    }

    /// 终点地名：优先路线 end_name，其次最后一个打卡点；有城市时带上城市，
    /// 避免跨城路线只显示「中央公园」这类容易误解的通用地名。
    private var destTitle: String {
        let city = route?.city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        func withCity(_ name: String) -> String {
            guard !city.isEmpty, !name.contains(city) else { return name }
            return "\(city) \(name)"
        }
        if let end = route?.endName?.trimmingCharacters(in: .whitespacesAndNewlines), !end.isEmpty {
            return withCity(end)
        }
        if let last = checkpoints.sorted(by: { $0.seq < $1.seq }).last,
           !last.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return withCity(last.name)
        }
        return "目的地"
    }

    /// 目的地坐标变化(如 checkpoints 异步到达)时重新拉取
    private var destTaskID: String {
        "\(routeKey)|\(destKey)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if collapsible && !isExpanded {
                collapsedSummary
            } else {
            HStack(spacing: 0) {
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    // 路况是出发前最先要看的一眼；放在标题行右侧，不必滚到拥堵卡
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Congestion.levelColor(congestionLevel))
                            .frame(width: 5, height: 5)
                        Text(Congestion.short(congestionLevel))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("路况\(Congestion.summary(congestionLevel))")
                }
                if collapsible {
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) { isExpanded = false }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.chevron)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                    .accessibilityLabel("收起详情")
                }
            }
            .padding(.horizontal, 2)

            // 展开态＝同一套天气可视化：实况 → 气温趋势 → 风/湿度/空气 → 路况。
            // 折叠态只给结论，展开后必须真的「多看到东西」，否则展开没有意义。
            weatherHeroCard

            weatherTrendCard

            weatherMetricsCard

            // 顺序＝出发前的决策顺序：先看天，再看路上堵不堵，然后才是安全规则、
            // 同路热度和逐小时。拥堵原先排在逐小时之后，要翻过大半屏才看得到，
            // 而这恰恰是这个页面最该先回答的问题。
            adviceCard

            // 限行属于安全前置信息：放在逐小时预报之前，避免用户还没看到规则就出发；
            // 与路线热度留出更大间距，避免首屏底部只露出卡片的一条圆角边。
            MotoRuleCard(cityHint: currentPlaceName, fallbackCity: route?.city)
                .padding(.top, 12)

            // 路线热度：已经在路上/打算去同一目的地的人数
            RiderPlanCard(
                count: riderCount,
                destName: destTitle,
                isLoading: !riderStatsLoaded,
                failed: riderStatsFailed
            ) {
                Task { await loadRiderStats() }
            }

            WeatherDetailStrip(weather: currentWeather)

            DisclaimerFootnote(text: TripService.fallbackDisclaimer)
            }
        }
        .padding(.horizontal, 20)
        .task(id: destTaskID) {
            await loadDestWeather()
            await loadRiderStats()
        }
        .task {
            await loadCurrentWeather()
        }
        .onChange(of: summaryScore, initial: true) { _, score in
            onSuitabilityChange?(score)
        }
        .onChange(of: weatherSummaryText, initial: true) { _, text in
            onWeatherSummaryChange?(text)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            let current = CLLocationManager().authorizationStatus
            guard current != locationAuth else { return }
            locationAuth = current
            if current == .authorizedWhenInUse || current == .authorizedAlways {
                Task { await loadCurrentWeather() }
            }
        }
    }

    // MARK: 首屏摘要

    private var summaryWeather: WeatherSnapshot? { destWeather ?? currentWeather }

    private var summaryWeatherStyle: WeatherVisuals.Style? {
        summaryWeather.map {
            WeatherVisuals.style(
                for: $0.current.weatherCode,
                isNight: WeatherVisuals.isNightNow()
            )
        }
    }

    private var summaryScore: Int? {
        summaryWeather.map { Suitability.score($0) }
    }

    /// 出发页确认条用的一行天气：温度 + 天气现象；数据未到时不伪造，
    /// 由外层显示占位符
    private var weatherSummaryText: String? {
        guard let weather = summaryWeather else { return nil }
        let temperature = "\(Int(weather.current.temperature2m.rounded()))°"
        guard let phenomenon = summaryWeatherStyle?.text, !phenomenon.isEmpty else {
            return temperature
        }
        return "\(temperature) \(phenomenon)"
    }

    private var isShortScreen: Bool {
        let height = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .screen.bounds.height ?? 800
        return height < 700
    }

    private var collapsedSummary: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.22)) { isExpanded = true }
            onExpand?()
        } label: {
            // 折叠态沿用首页天气卡的可视化语言：大温度 + 区间徽标 + 温度曲线，
            // 适宜度/路况收成两枚状态徽标。原来那套三列等分文字读起来像报表，
            // 而且展开前看不到任何趋势。
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(summaryWeather.map { "\(Int($0.current.temperature2m.rounded()))°" } ?? "--")
                            .font(NumericType.display(30))
                            .foregroundStyle(summaryWeather == nil ? Theme.listGray : Theme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        if let range = summaryRangeText {
                            Text(range)
                                .font(NumericType.display(9.5, bold: true))
                                .foregroundStyle(summaryWeatherAccent)
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .frame(height: 19)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(summaryWeatherAccent.opacity(0.10))
                                )
                        }
                    }
                    .frame(height: 34, alignment: .bottom)

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.chevron)
                        .padding(.bottom, 8)
                }

                Text(collapsedWeatherDetail)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 2)

                if !isShortScreen {
                    summaryTemperatureCurve
                        .padding(.horizontal, -12)
                        .padding(.top, 6)
                }

                collapsedStatusRow
                    .padding(.top, isShortScreen ? 10 : 6)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 10)
            .background(insightCardBackground)
            .contentShape(Rectangle())
            // 同路线卡：无障碍修饰放在 label 内，避免 Button 自己再生成一条。
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summaryAccessibilityLabel)
            .accessibilityHint("查看完整详情")
        }
        .buttonStyle(CardPressStyle(scale: 0.98))
    }

    private var summaryWeatherAccent: Color {
        Color(red: 0.17, green: 0.41, blue: 0.76)
    }

    /// 卡片里只写「哪里的天气 + 现象 + 体感」，地名收成两个字，
    /// 免得一行被「目的地天气 · 多云 · 体感 22°」挤到省略号。
    private var collapsedWeatherDetail: String {
        guard let weather = summaryWeather else { return "待更新" }
        let place = destWeather != nil ? "目的地" : "当前"
        let feel = Int(weather.current.apparentTemperature.rounded())
        guard let phenomenon = summaryWeatherStyle?.text, !phenomenon.isEmpty else {
            return "\(place) 体感\(feel)°"
        }
        return "\(place) \(phenomenon) 体感\(feel)°"
    }

    /// 与首页同一条曲线：过去 4 小时 + 未来 5 小时，当前点带虚线引导。
    private var summaryCurve: (temps: [Double], currentIndex: Int)? {
        guard let weather = summaryWeather else { return nil }
        let head = Array((weather.pastHourly ?? []).map(\.temp).suffix(4))
        let tail = Array((weather.hourly ?? []).map(\.temp).prefix(9 - head.count))
        let temps = head + tail
        guard temps.count >= 2 else { return nil }
        return (temps, min(max(head.count, 0), temps.count - 1))
    }

    private var summaryRangeText: String? {
        guard let curve = summaryCurve,
              let low = curve.temps.min(),
              let high = curve.temps.max(),
              high - low >= 1 else { return nil }
        return "\(Int(low.rounded()))°–\(Int(high.rounded()))°"
    }

    private var collapsedStatusRow: some View {
        HStack(spacing: 6) {
            if let score = summaryScore {
                summaryStatusBadge("适宜 \(score) \(Suitability.shortLabel(score))",
                                   tint: scoreColor(score))
            } else {
                summaryStatusBadge("适宜度 --", tint: Theme.listGray)
            }

            summaryStatusBadge("路况 \(Congestion.short(congestionLevel))",
                               tint: Congestion.levelColor(congestionLevel),
                               showsLeadDot: true)

            if let aqi = currentAQI {
                Text("空气 \(aqi) \(AirQualityVisuals.level(aqi))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 4)

            HStack(spacing: 3) {
                Image(systemName: "nosign")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("限行")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(Theme.textSecondary)
            .fixedSize()
        }
    }

    /// 徽标底色只用 10% 的语义色，和首页温度区间徽标同一档；
    /// 好状态用绿、提醒用琥珀，文字本身仍可读。
    private func summaryStatusBadge(_ text: String,
                                    tint: Color,
                                    showsLeadDot: Bool = false) -> some View {
        HStack(spacing: 3) {
            if showsLeadDot {
                Circle()
                    .fill(tint)
                    .frame(width: 4.5, height: 4.5)
            }
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .frame(height: 19)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(tint.opacity(0.10))
        )
        .fixedSize()
    }

    @ViewBuilder
    private var summaryTemperatureCurve: some View {
        if let curve = summaryCurve {
            GeometryReader { geo in
                let points = summaryCurvePoints(curve.temps, size: geo.size)
                let baseline = geo.size.height - 2
                ZStack(alignment: .topLeading) {
                    summaryCurveArea(points, baseline: baseline)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.20, green: 0.46, blue: 0.82).opacity(0.28),
                                         Color(red: 0.20, green: 0.46, blue: 0.82).opacity(0.012)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    summaryCurvePath(points)
                        .stroke(
                            LinearGradient(
                                colors: [Color(red: 0.35, green: 0.60, blue: 0.93),
                                         Color(red: 0.11, green: 0.34, blue: 0.70)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)
                        )

                    if points.indices.contains(curve.currentIndex) {
                        let dot = points[curve.currentIndex]
                        Path { guide in
                            guide.move(to: CGPoint(x: dot.x, y: dot.y + 6))
                            guide.addLine(to: CGPoint(x: dot.x, y: baseline))
                        }
                        .stroke(
                            summaryWeatherAccent.opacity(0.24),
                            style: StrokeStyle(lineWidth: 1, dash: [2, 3])
                        )

                        Circle()
                            .fill(summaryWeatherAccent.opacity(0.13))
                            .frame(width: 14, height: 14)
                            .position(dot)
                        Circle()
                            .fill(Color.white)
                            .overlay(Circle().stroke(summaryWeatherAccent, lineWidth: 2))
                            .frame(width: 7.5, height: 7.5)
                            .position(dot)
                    }
                }
            }
            .frame(height: 38)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.90),
                        .init(color: .black.opacity(0.05), location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .accessibilityHidden(true)
        } else {
            HStack(spacing: 6) {
                Capsule()
                    .fill(Color.black.opacity(0.07))
                    .frame(height: 1)
                Text("待更新")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                Capsule()
                    .fill(Color.black.opacity(0.07))
                    .frame(height: 1)
            }
            .frame(height: 30)
            .accessibilityHidden(true)
        }
    }

    private func summaryCurvePoints(_ temps: [Double], size: CGSize) -> [CGPoint] {
        guard let low = temps.min(), let high = temps.max(), temps.count > 1 else { return [] }
        let span = max(high - low, 0.8)
        let left: CGFloat = 2
        let right = max(left + 1, size.width - 2)
        let top: CGFloat = 4
        let bottom = max(top + 1, size.height - 3)
        return temps.enumerated().map { index, temp in
            let x = left + CGFloat(index) / CGFloat(temps.count - 1) * (right - left)
            let y = top + (1 - CGFloat((temp - low) / span)) * (bottom - top)
            return CGPoint(x: x, y: y)
        }
    }

    private func summaryCurvePath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }
        for index in 0..<(points.count - 1) {
            let p0 = points[max(0, index - 1)]
            let p1 = points[index]
            let p2 = points[index + 1]
            let p3 = points[min(points.count - 1, index + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    private func summaryCurveArea(_ points: [CGPoint], baseline: CGFloat) -> Path {
        var path = summaryCurvePath(points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: baseline))
        path.addLine(to: CGPoint(x: first.x, y: baseline))
        path.closeSubpath()
        return path
    }

    private var shortSummaryRow: some View {
        HStack(spacing: 4) {
            if let style = summaryWeatherStyle {
                Image(style.icon)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 13, height: 13)
                    .foregroundStyle(style.tint)
            } else {
                // 拿不到目的地天气时，行首只剩一个「--」：没有图标也没有标签，
                // 用户看不出这一格是天气还是加载失败。小屏也要保留「天气」二字。
                Text("天气")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(summaryWeather.map { "\(Int($0.current.temperature2m.rounded()))°" } ?? "--")
                .font(NumericType.display(15))
                // 缺失值和适宜度保持同一档的灰，不要用墨黑粗体假装「有数据」。
                .foregroundStyle(summaryWeather == nil ? Theme.listGray : Theme.ink)
            // 小屏一行放不下「多云 / 适宜度 / 路况 / 限行」四组词：
            // 天气图标已经表达了阴晴，省下「多云」两个字给「路况」——
            // 否则单独一个「缓行」夹在适宜度和限行之间，没人知道它说的是路。
            // 空气质量单列在下一行，这里必须写「天气适宜度」，
            // 否则 95 分会被读成包含空气质量的综合结论。
            Text("天气适宜度")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            Text(summaryScore.map { "\($0)" } ?? "--")
                .font(NumericType.display(15))
                .foregroundStyle(summaryScore.map(scoreColor) ?? Theme.listGray)
            // 一个 65 放在「适宜度」后面没有判定词等于让用户自己猜量纲：
            // 紧凑行放不下「谨慎骑行」四个字，用两字判定补齐。
            if let score = summaryScore {
                Text(Suitability.shortLabel(score))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            Text("路况")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            Circle()
                .fill(Congestion.levelColor(congestionLevel))
                .frame(width: 5, height: 5)
            Text(Congestion.short(congestionLevel))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// 空气与限行同属出发前的安全信息，折叠态也必须露面。
    /// 空气质量只取当前位置，必须把地点写出来，避免和目的地天气被读成同一地点。
    private var collapsedAuxiliaryRow: some View {
        HStack(spacing: 6) {
            if let aqi = currentAQI {
                Circle()
                    .fill(AirQualityVisuals.color(aqi))
                    .frame(width: 5, height: 5)
                Text(compact
                     ? "当前空气 \(aqi) \(AirQualityVisuals.level(aqi))"
                     : "当前位置空气 \(aqi) \(AirQualityVisuals.level(aqi))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            // 拿不到空气质量时不再补一句「限行与路线热度可在详情查看」：
            // 右上角已经有「查看详情」，这类指路文案属于重复噪声。
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                Image(systemName: "nosign")
                    .font(.system(size: 11, weight: .semibold))
                Text(compact ? "限行" : "限行提示")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Theme.textSecondary)
        }
    }

    private var summaryWeatherTitle: String {
        if destWeather != nil { return "目的地天气" }
        if currentWeather != nil { return "当前天气" }
        return "目的地天气"
    }

    private var summaryWeatherColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(compact ? "天气" : summaryWeatherTitle)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let style = summaryWeatherStyle {
                    Image(style.icon)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 13, height: 13)
                        .foregroundStyle(style.tint)
                }
                Text(summaryWeather.map { "\(Int($0.current.temperature2m.rounded()))°" } ?? "--")
                    .font(NumericType.display(20))
                    .foregroundStyle(Theme.ink)
                if let style = summaryWeatherStyle {
                    Text(style.text)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summarySuitabilityColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(compact ? "适宜度" : "天气适宜度")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(summaryScore.map { "\($0)" } ?? "--")
                    .font(NumericType.display(20))
                    .foregroundStyle(summaryScore.map(scoreColor) ?? Theme.listGray)
                if let score = summaryScore {
                    Text(Suitability.label(score))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryCongestionColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("路况")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: 5) {
                Circle()
                    .fill(Congestion.levelColor(congestionLevel))
                    .frame(width: 5, height: 5)
                Text(Congestion.short(congestionLevel))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(Theme.separator)
            .frame(width: 1, height: 40)
            .padding(.horizontal, 10)
            .metricRowFixed()
    }

    private var summaryAccessibilityLabel: String {
        let weatherText = summaryWeather.map {
            "\(Int($0.current.temperature2m.rounded())) 度 \(summaryWeatherStyle?.text ?? "")"
        } ?? "天气暂无数据"
        let scoreText = summaryScore.map {
            "天气适宜度 \($0) 分，\(Suitability.label($0))"
        } ?? "天气适宜度暂无数据"
        var parts = [weatherText, scoreText, "路况\(Congestion.summary(congestionLevel))"]
        if let aqi = currentAQI {
            parts.append("当前位置空气质量指数 \(aqi)，\(AirQualityVisuals.level(aqi))")
        }
        parts.append("限行提示")
        return parts.joined(separator: "，")
    }

    // MARK: 双地天气

    /// 起点与终点天气一致时不再并排重复两遍，避免看起来像「复制」出来的数据
    private var weathersMatch: Bool {
        guard let a = currentWeather?.current, let b = destWeather?.current else { return false }
        return Int(a.temperature2m.rounded()) == Int(b.temperature2m.rounded())
            && a.weatherCode == b.weatherCode
    }

    /// 到路线终点的直线距离（公里）。不能用「天气相同」推断位置相近：
    /// 同一时刻几百公里外的城市也可能同温同天气。
    private var distanceToDestKm: Double? {
        guard let from = currentCoordinate, let to = destCoordinate else { return nil }
        let meters = CLLocation(latitude: from.latitude, longitude: from.longitude)
            .distance(from: CLLocation(latitude: to.lat, longitude: to.lng))
        return meters / 1000
    }

    /// 终点栏右侧的距离说明：一律给具体距离。
    /// 之前 3 km 内只写「与当前位置相近」，用户无法判断要不要先骑过去，
    /// 也不如一个数字好做决定；1 km 内按 50 m 取整，再远保留一位小数。
    private var proximityNote: String? {
        guard let km = distanceToDestKm else { return nil }
        if km < 1 {
            let meters = max(50, Int((km * 1000 / 50).rounded()) * 50)
            return "距当前位置 \(meters) m"
        }
        if km < 10 { return String(format: "距当前位置 %.1f km", km) }
        return String(format: "距当前位置 %.0f km", km)
    }

    // MARK: 展开态天气可视化 (与首页天气详情同一套视觉语言)

    /// 展开后先看目的地实况；没有目的地天气时退回当前位置。
    private var heroWeather: WeatherSnapshot? { destWeather ?? currentWeather }

    private var heroIsDestination: Bool { destWeather != nil }

    private var heroWeatherTitle: String {
        heroIsDestination ? destTitle : (currentPlaceName?.replacingOccurrences(of: "·", with: " ") ?? "当前位置")
    }

    private var heroFailureText: String {
        let authorized = locationAuth == .authorizedWhenInUse || locationAuth == .authorizedAlways
        if !authorized, currentWeather == nil { return "定位未开启" }
        if destCoordinate == nil, destWeather == nil, currentWeather == nil { return "该路线无终点坐标" }
        return "天气暂时获取不到"
    }

    private func retryHeroWeather() async {
        if destCoordinate != nil {
            await loadDestWeather()
        } else {
            await loadCurrentWeather()
        }
    }

    private func conditionText(_ weather: WeatherSnapshot) -> String {
        weather.placeText ?? WeatherVisuals.style(
            for: weather.current.weatherCode,
            isNight: WeatherVisuals.isNightNow()
        ).text
    }

    private var weatherHeroCard: some View {
        Group {
            if let weather = heroWeather {
                let style = WeatherVisuals.style(
                    for: weather.current.weatherCode,
                    isNight: WeatherVisuals.isNightNow()
                )
                let temp = Int(weather.current.temperature2m.rounded())
                let condition = conditionText(weather)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Image(systemName: heroIsDestination ? "mappin" : "location.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(heroWeatherTitle)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if heroIsDestination, let note = proximityNote {
                            Text(note)
                                .font(.system(size: 12))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(Theme.textSecondary)

                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(temp)°")
                                .font(NumericType.display(46))
                                .foregroundStyle(Theme.textPrimary)
                            Text(condition)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(style.icon)
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 38, height: 38)
                            .foregroundStyle(style.tint)
                            .padding(.top, 8)
                            .accessibilityHidden(true)
                    }
                    .padding(.top, 6)

                    HStack(spacing: 6) {
                        heroPill(
                            icon: "thermometer.medium",
                            text: "体感 \(Int(weather.current.apparentTemperature.rounded()))°"
                        )
                        heroPill(
                            icon: "figure.outdoor.cycle",
                            text: Suitability.shortLabel(Suitability.score(weather))
                        )
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 10)

                    // 双地出行时补一行「当前」对照：目的地是主角，但不丢起点的冷暖差。
                    if heroIsDestination,
                       let current = currentWeather,
                       !weathersMatch {
                        HStack(spacing: 4) {
                            Image(systemName: "location.fill")
                                .font(.system(size: 9, weight: .semibold))
                            Text("当前")
                            Text("\(Int(current.current.temperature2m.rounded()))°")
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.ink)
                            Text(conditionText(current))
                            Spacer(minLength: 0)
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 10)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [style.tint.opacity(0.16), Color.white],
                                startPoint: .topTrailing,
                                endPoint: .bottomLeading
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .stroke(Color.black.opacity(0.045), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.03), radius: 10, y: 3)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(heroWeatherTitle)，\(temp) 度，\(condition)，体感 \(Int(weather.current.apparentTemperature.rounded())) 度"
                )
            } else if currentLoading || destLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.listGray)
                    Text("正在获取天气")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(insightCardBackground)
                .accessibilityLabel("正在获取天气")
            } else {
                HStack(spacing: 10) {
                    Image("PhosphorWeatherCloud")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                        .foregroundStyle(Theme.textTertiary)
                        .accessibilityHidden(true)
                    Text(heroFailureText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                    Button {
                        Task { await retryHeroWeather() }
                    } label: {
                        Text("重试")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                    .accessibilityLabel("重试获取天气")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(insightCardBackground)
            }
        }
    }

    private func heroPill(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.85), in: Capsule())
    }

    // MARK: 气温趋势

    private var trendHours: [HourlyForecast] {
        Array((heroWeather?.hourly ?? []).prefix(12))
    }

    private var weatherTrendTemps: [Double] {
        guard let weather = heroWeather else { return [] }
        return [weather.current.temperature2m] + trendHours.map(\.temp)
    }

    private var weatherTrendCard: some View {
        let temps = weatherTrendTemps
        return Group {
            if temps.count > 2, let low = temps.min(), let high = temps.max() {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.system(size: 11, weight: .semibold))
                        Text("气温趋势")
                            .font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 0)
                        Text("\(Int(low.rounded()))° – \(Int(high.rounded()))°")
                            .font(NumericType.display(11))
                    }
                    .foregroundStyle(Theme.textSecondary)

                    GeometryReader { geo in
                        let points = trendPoints(temps, size: geo.size)
                        ZStack(alignment: .topLeading) {
                            trendAreaPath(points, baseline: geo.size.height - 16)
                                .fill(Theme.textPrimary.opacity(0.05))

                            trendLinePath(points)
                                .stroke(
                                    Theme.textPrimary,
                                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                                )

                            if let first = points.first {
                                Circle()
                                    .fill(Color.white)
                                    .overlay(Circle().stroke(Theme.textPrimary, lineWidth: 1.8))
                                    .frame(width: 7, height: 7)
                                    .position(first)
                            }

                            ForEach(trendLabelIndices(count: temps.count), id: \.self) { index in
                                Text(trendAxisLabel(index))
                                    .font(NumericType.display(10))
                                    .foregroundStyle(Theme.textTertiary)
                                    .position(
                                        x: min(max(points[index].x, 20), geo.size.width - 20),
                                        y: geo.size.height - 6
                                    )
                            }
                        }
                    }
                    .frame(height: 78)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(insightCardBackground)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(heroWeatherTitle)未来十二小时气温趋势，最低 \(Int(low.rounded())) 度，最高 \(Int(high.rounded())) 度"
                )
            } else {
                EmptyView()
            }
        }
    }

    private func trendLabelIndices(count: Int) -> [Int] {
        guard count > 2 else { return [] }
        if count >= 13 { return [0, 4, 8, 12] }
        let step = max(1, (count - 1) / 3)
        return Array(Set([0, step, step * 2, count - 1])).sorted()
    }

    private func trendAxisLabel(_ index: Int) -> String {
        if index == 0 { return "现在" }
        guard index - 1 < trendHours.count else { return "" }
        let iso = trendHours[index - 1].time
        guard let tIndex = iso.firstIndex(of: "T") else { return "" }
        let after = iso[iso.index(after: tIndex)...]
        let hour = after.prefix(2)
        return "\(Int(hour) ?? 0)时"
    }

    // MARK: 风 / 湿度 / 空气质量

    private var weatherMetricsCard: some View {
        Group {
            if let weather = heroWeather {
                HStack(spacing: 0) {
                    windCell(weather)
                    metricsDivider
                    humidityCell(weather)
                    metricsDivider
                    airCell
                }
                .frame(height: 108)
                .background(insightCardBackground)
            } else {
                EmptyView()
            }
        }
    }

    private var metricsDivider: some View {
        Rectangle()
            .fill(Color.black.opacity(0.05))
            .frame(width: 1)
            .padding(.vertical, 14)
    }

    private func metricsTitle(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(Theme.textSecondary)
        .accessibilityHidden(true)
    }

    private func windCell(_ weather: WeatherSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            metricsTitle("wind", "风")
            Spacer(minLength: 4)
            windCompass(degrees: weather.current.windDirection10m)
                .frame(width: 38, height: 38)
                .frame(maxWidth: .infinity, alignment: .center)
            Spacer(minLength: 3)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int(weather.current.windSpeed10m.rounded()))")
                    .font(NumericType.display(17))
                    .foregroundStyle(Theme.textPrimary)
                Text("km/h")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            Text("\(WeatherVisuals.windDirection(weather.current.windDirection10m))风")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "风，\(WeatherVisuals.windDirection(weather.current.windDirection10m))风 \(Int(weather.current.windSpeed10m.rounded())) 公里每小时"
        )
    }

    private func windCompass(degrees: Double) -> some View {
        ZStack {
            Circle()
                .fill(Color(red: 0xF1 / 255, green: 0xF6 / 255, blue: 0xFB / 255))
            Circle()
                .stroke(Color.black.opacity(0.05), lineWidth: 1)

            ForEach(0..<8, id: \.self) { index in
                Capsule()
                    .fill(Color.black.opacity(index % 2 == 0 ? 0.18 : 0.07))
                    .frame(width: index % 2 == 0 ? 1.4 : 1, height: index % 2 == 0 ? 4 : 2.6)
                    .offset(y: -14)
                    .rotationEffect(.degrees(Double(index) * 45))
            }

            ZStack {
                Capsule()
                    .fill(Theme.textPrimary)
                    .frame(width: 2, height: 13)
                    .offset(y: -6)
                Circle()
                    .fill(Theme.textPrimary)
                    .frame(width: 3.5, height: 3.5)
                    .offset(y: -13)
            }
            .rotationEffect(.degrees(degrees))

            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Theme.textPrimary, lineWidth: 1.4))
                .frame(width: 5, height: 5)
        }
        .accessibilityHidden(true)
    }

    private func humidityCell(_ weather: WeatherSnapshot) -> some View {
        let humidity = min(100, max(0, weather.current.relativeHumidity2m))
        return VStack(alignment: .leading, spacing: 0) {
            metricsTitle("humidity.fill", "湿度")
            Spacer(minLength: 4)
            HStack(alignment: .bottom, spacing: 7) {
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.black.opacity(0.06))
                        .frame(width: 9, height: 42)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.35, green: 0.62, blue: 0.92),
                                    Color(red: 0.55, green: 0.80, blue: 0.98)
                                ],
                                startPoint: .bottom,
                                endPoint: .top
                            )
                        )
                        .frame(width: 9, height: max(6, 42 * humidity / 100))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(Int(humidity.rounded()))%")
                        .font(NumericType.display(18))
                        .foregroundStyle(Theme.textPrimary)
                    Text(humidityNote(humidity))
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("湿度 \(Int(humidity.rounded()))%，\(humidityNote(humidity))")
    }

    private func humidityNote(_ value: Double) -> String {
        if value >= 75 { return "潮湿" }
        if value >= 40 { return "舒适" }
        return "干燥"
    }

    private var airCell: some View {
        VStack(alignment: .leading, spacing: 0) {
            metricsTitle("aqi.medium", "空气")
            Spacer(minLength: 4)
            if let aqi = currentAQI {
                Text("\(aqi)")
                    .font(NumericType.display(18))
                    .foregroundStyle(Theme.textPrimary)
                Text(AirQualityVisuals.level(aqi))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AirQualityVisuals.color(aqi))
                Spacer(minLength: 4)
                aqiGradientBar(aqi)
            } else {
                Text("--")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                Text("等待定位")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            currentAQI.map { "当前位置空气质量指数 \($0)，\(AirQualityVisuals.level($0))" } ?? "空气质量暂无数据"
        )
    }

    private func aqiGradientBar(_ aqi: Int) -> some View {
        GeometryReader { geo in
            let ratio = min(1, max(0, Double(aqi) / 300))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.49, green: 0.85, blue: 0.66),
                                Color(red: 0.91, green: 0.78, blue: 0.42),
                                Color(red: 0.89, green: 0.60, blue: 0.29),
                                Color(red: 0.79, green: 0.16, blue: 0.12)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 4)
                    .opacity(0.85)

                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Theme.textPrimary, lineWidth: 1.2))
                    .frame(width: 6, height: 6)
                    .offset(x: max(0, min(geo.size.width - 6, geo.size.width * ratio - 3)))
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }

    // MARK: 趋势曲线绘制

    /// 把逐小时气温映射到曲线区坐标，底部给轴标签留出空间。
    private func trendPoints(_ temps: [Double], size: CGSize) -> [CGPoint] {
        guard let low = temps.min(), let high = temps.max(), temps.count > 1 else { return [] }
        let span = max(high - low, 1)
        let usableWidth = max(1, size.width - 8)
        let top: CGFloat = 6
        let bottom = max(top + 1, size.height - 24)
        return temps.enumerated().map { index, temp in
            let x = 4 + CGFloat(index) / CGFloat(temps.count - 1) * usableWidth
            let y = top + (1 - CGFloat((temp - low) / span)) * (bottom - top)
            return CGPoint(x: x, y: y)
        }
    }

    /// 自然三次样条：曲线在相邻小时之间平滑过渡，不出现折角。
    private func trendLinePath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard points.count > 1 else {
            if let first = points.first { path.move(to: first) }
            return path
        }
        let count = points.count
        let step = points[1].x - points[0].x
        guard step > 0 else {
            path.move(to: points[0])
            path.addLine(to: points[count - 1])
            return path
        }

        var second = [CGFloat](repeating: 0, count: count)
        if count > 2 {
            var upper = [CGFloat](repeating: 1, count: count)
            var rhs = [CGFloat](repeating: 0, count: count)
            for index in 1..<(count - 1) {
                let ddy = points[index + 1].y - 2 * points[index].y + points[index - 1].y
                rhs[index] = 6 * ddy / (step * step)
            }
            for index in 1..<(count - 1) {
                let factor = 1 / (4 - (index == 1 ? 0 : upper[index - 1]))
                upper[index] = factor
                rhs[index] = (rhs[index] - (index == 1 ? 0 : rhs[index - 1])) * factor
            }
            for index in stride(from: count - 2, through: 1, by: -1) {
                second[index] = rhs[index] - upper[index] * second[index + 1]
            }
        }

        path.move(to: points[0])
        for index in 0..<(count - 1) {
            let start = points[index]
            let end = points[index + 1]
            let slope = (end.y - start.y) / step
            let startSlope = slope - step * (2 * second[index] + second[index + 1]) / 6
            let endSlope = slope + step * (second[index] + 2 * second[index + 1]) / 6
            let control1 = CGPoint(x: start.x + step / 3, y: start.y + step / 3 * startSlope)
            let control2 = CGPoint(x: end.x - step / 3, y: end.y - step / 3 * endSlope)
            path.addCurve(to: end, control1: control1, control2: control2)
        }
        return path
    }

    private func trendAreaPath(_ points: [CGPoint], baseline: CGFloat) -> Path {
        var path = trendLinePath(points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: baseline))
        path.addLine(to: CGPoint(x: first.x, y: baseline))
        path.closeSubpath()
        return path
    }

    private var hasLocationPermission: Bool {
        locationAuth == .authorizedWhenInUse || locationAuth == .authorizedAlways
    }

    /// 天气半栏：白底 + 数值 + 一行风/湿度，不再用天空渐变(与全站配色一致)
    private func weatherHalf(
        title: String,
        weather: WeatherSnapshot?,
        loading: Bool,
        failed: Bool,
        isCurrent: Bool,
        noCoordinate: Bool = false,
        note: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Image(systemName: isCurrent ? "location.fill" : "mappin")
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
                Text(isCurrent ? (currentPlaceName?.replacingOccurrences(of: "·", with: " ") ?? title) : title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let note {
                    Text(note)
                        .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(Theme.textSecondary)

            // 有数据时把温度压到卡片底部，和右栏的湿度行对齐；
            // 没有数据时只有一行说明，再顶到最下面会在标题和文字之间留出一个空洞。
            if weather != nil {
                Spacer(minLength: 0)
            } else {
                Color.clear.frame(height: 12)
            }

            if let weather {
                let style = WeatherVisuals.style(
                    for: weather.current.weatherCode,
                    isNight: WeatherVisuals.isNightNow()
                )

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // 天气图标放最前，和「温度 + 天气」形成一眼可读的一组
                    Image(style.icon)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                        .foregroundStyle(style.tint)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                    Text("\(Int(weather.current.temperature2m.rounded()))°")
                        .font(NumericType.display(28))
                        .foregroundStyle(Theme.ink)
                    Text(style.text)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                // 图标原本会被读成英文的「Rain」；温度、天气词、图标合成一句才读得懂
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Int(weather.current.temperature2m.rounded())) 度，\(style.text)")

                // 白底说明性整句按规范用 12pt，不再降到 11pt
                Text("\(WeatherVisuals.windDirection(weather.current.windDirection10m))风 \(Int(weather.current.windSpeed10m.rounded())) km/h，湿度 \(Int(weather.current.relativeHumidity2m.rounded()))%")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 6)
                // 「km/h」会被逐字母念出来。
                .accessibilityLabel("\(WeatherVisuals.windDirection(weather.current.windDirection10m))风 \(Int(weather.current.windSpeed10m.rounded())) 公里每小时，湿度 \(Int(weather.current.relativeHumidity2m.rounded()))%")
            } else if loading {
                HStack(alignment: .center, spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.listGray)
                    Text("正在获取")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                .accessibilityLabel("正在获取天气")
            } else {
                HStack(spacing: 8) {
                    Text(statusText(isCurrent: isCurrent, failed: failed, noCoordinate: noCoordinate))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if isCurrent, !hasLocationPermission {
                        Button("开启") {
                            Task { await enableCurrentLocation() }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                        .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                    } else if failed, !noCoordinate {
                        Button {
                            Task {
                                if isCurrent {
                                    await loadCurrentWeather()
                                } else {
                                    await loadDestWeather()
                                }
                            }
                        } label: {
                            Text("重试")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                        // 左右两栏各有一颗「重试」，读屏不能只报两个字：说清重试的是谁
                        .accessibilityLabel(isCurrent ? "重试获取当前位置天气" : "重试获取目的地天气")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // 左栏没有右栏那种 16pt leading，失败态的重试按钮会贴到分隔线上；
                // 单独补 12pt，让按钮和分隔线之间留出呼吸位。
                .padding(.trailing, isCurrent ? 12 : 0)
            }
        }
        .padding(.vertical, 12)
        // 顶部对齐：没有天气数据时只剩一行说明，垂直居中会在标题下方顶出一块空白
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func statusText(isCurrent: Bool, failed: Bool, noCoordinate: Bool) -> String {
        // 半栏只有 ~150pt，右侧还要放 44pt 的「重试」：像「目的地天气获取失败」
        // 这种 9 字提示会挤成两行、最后一行只剩一个「败」。
        // 单元格标题已经写明是本地还是目的地天气，状态行只说结论。
        if isCurrent {
            guard failed else { return "定位未开启" }
            let authorized = locationAuth == .authorizedWhenInUse || locationAuth == .authorizedAlways
            return authorized ? "暂时获取不到" : "定位未开启"
        }
        if noCoordinate { return "该路线无终点坐标" }
        return failed ? "暂时获取不到" : "暂无数据"
    }

    // MARK: 适宜度 + 拥堵(合并单框，与天气卡同款左右布局)

    private var adviceCard: some View {
        HStack(spacing: 0) {
            suitabilityHalf
            Rectangle()
                .fill(Color.black.opacity(0.06))
                .frame(width: 1)
            congestionHalf
        }
        // 132 只够说明文字一行；改成两行后底部会贴边，加高 8pt 留出呼吸位。
        .frame(height: 148)
        .background(insightCardBackground)
    }

    private var suitabilityHalf: some View {
        let score: Int? = {
            guard let weather = destWeather ?? currentWeather else { return nil }
            return Suitability.score(weather)
        }()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "figure.outdoor.cycle")
                    .font(.system(size: 11, weight: .semibold))
                Text("天气适宜度")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .padding(.bottom, 5)
            .accessibilityHidden(true)

            Spacer(minLength: 0)

            gauge(score: score)

            Spacer(minLength: 0)

            // 一行写「不建议骑行 · 综合天气、风与降水」在半栏里必然截断，
            // 拆成「结论 / 依据」两行，断句落在短语之间而不是句子中间。
            VStack(alignment: .leading, spacing: 2) {
                if let score {
                    Text(Suitability.label(score))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                } else {
                    // 环里是「--」时只剩一行方法论说明，等于没回答「今天能不能骑」
                    Text("暂无天气数据")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                Text("综合天气、风与降水")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func gauge(score: Int?) -> some View {
        ZStack {
            Circle()
                .stroke(Color.black.opacity(0.07), lineWidth: 6)
            if let score {
                Circle()
                    .trim(from: 0, to: CGFloat(score) / 100)
                    .stroke(
                        scoreColor(score),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }
            // 环内只放分数：状态词比环更宽，放进去会压到描边上
            Text(score.map { "\($0)" } ?? "--")
                .font(NumericType.display(17))
                .foregroundStyle(Theme.ink)
        }
        .frame(width: 60, height: 60)
        .frame(maxWidth: .infinity)
        // 环里只有一个裸数字，读屏会单独念出「35」，既不知道是什么分也不知道满分多少
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "天气适宜度 \($0) 分，满分 100" } ?? "天气适宜度暂无数据")
    }

    /// 单色分段，而不是一条彩虹渐变：分数只表达"好/一般/差"三档
    private func scoreColor(_ score: Int) -> Color {
        switch score {
        case 75...: return Theme.success
        case 45..<75: return Color(red: 0xE0 / 255, green: 0x9B / 255, blue: 0x2D / 255)
        default: return Theme.danger
        }
    }

    private var congestionHalf: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "car.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
                Text("拥堵预估")
                Spacer(minLength: 4)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .padding(.bottom, 5)
            .accessibilityHidden(true)

            Spacer(minLength: 0)

            // 四段等高刻度 = 「四档里的第几档」。之前用递增柱形，读起来更像信号强度，
            // 反而不像路况等级。
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(index <= congestionLevel
                              ? Congestion.levelColor(congestionLevel)
                              : Color.black.opacity(0.08))
                        .frame(maxWidth: .infinity)
                        .frame(height: 10)
                }
            }
            .frame(height: 36, alignment: .center)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("拥堵预估：\(Congestion.summary(congestionLevel))")

            Spacer(minLength: 0)

            // 颜色只交给圆点：左侧「不建议骑行」是墨色，右侧若是彩色粗体，
            // 同一张卡里两个结论的字重看起来不一样。
            // 第二行把「按路线类型与时段估算」收进卡里：原来它悬在卡外，
            // 左右两个结论也一个两行一个一行，底边对不齐。
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Congestion.levelColor(congestionLevel))
                        .frame(width: 5, height: 5)
                    Text(Congestion.summary(congestionLevel))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
                Text("按时段估算，非实时")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityHidden(true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var congestionLevel: Int {
        Congestion.level(for: route)
    }

    // MARK: 数据加载

    private func loadCurrentWeather() async {
        if LaunchArguments.all.contains("-departdatafail") {
            locationAuth = .authorizedWhenInUse
            currentWeather = nil
            currentLoading = false
            currentFailed = true
            currentAQI = nil
            return
        }
        locationAuth = CLLocationManager().authorizationStatus
        guard locationAuth == .authorizedWhenInUse || locationAuth == .authorizedAlways else { return }
        currentLoading = true
        currentFailed = false
        if let loc = await locationFetcher.fetchLocation() {
            currentCoordinate = loc.coordinate
            let lat = loc.coordinate.latitude
            let lng = loc.coordinate.longitude
            let key = String(format: "%.2f,%.2f", lat, lng)
            if let hit = cache[key] {
                currentWeather = hit
            } else if let w = await WeatherService.fetchSmart(lat: lat, lng: lng) {
                cache[key] = w
                currentWeather = w
            } else {
                // 进页面时当前天气和目的地天气会并发请求，偶发只有一侧超时；
                // 静默补一次（间隔很短，不拖长加载态）再落到失败态。
                try? await Task.sleep(nanoseconds: 600_000_000)
                if let retried = await WeatherService.fetchSmart(lat: lat, lng: lng) {
                    cache[key] = retried
                    currentWeather = retried
                } else {
                    currentFailed = true
                }
            }
            if currentPlaceName == nil {
                currentPlaceName = await PlaceNameService.name(for: loc)
            }
            if currentAQI == nil,
               let aqi = try? await AirQualityService.fetch(lat: lat, lng: lng),
               let value = aqi.current.usAqi {
                currentAQI = value
            }
        } else {
            currentFailed = true
        }
        currentLoading = false
    }

    private func loadDestWeather() async {
        if LaunchArguments.all.contains("-departdatafail") {
            destWeather = nil
            destLoading = false
            destFailed = true
            return
        }
        guard let c = destCoordinate else {
            destWeather = nil
            destLoading = false
            return
        }
        let key = String(format: "%.2f,%.2f", c.lat, c.lng)
        if let hit = cache[key] {
            destWeather = hit
            return
        }
        destLoading = true
        destFailed = false
        if let w = await WeatherService.fetchSmart(lat: c.lat, lng: c.lng) {
            cache[key] = w
            destWeather = w
        } else {
            // 和本地天气一样补一次：进页面时两边并发请求，免费额度下常有一侧被限流，
            // 只失败一次就报错会让「目的地天气」看起来长期不可用。
            try? await Task.sleep(nanoseconds: 600_000_000)
            if let retried = await WeatherService.fetchSmart(lat: c.lat, lng: c.lng) {
                cache[key] = retried
                destWeather = retried
            } else {
                destFailed = true
            }
        }
        destLoading = false
    }

    /// 查询同目的地骑友人数。
    /// 这里只读不写：行程计划在用户真正点击「开始骑行」后由 RidingView 创建，
    /// 避免浏览/切换路线时产生幽灵计划并抬高人数统计。
    private func loadRiderStats() async {
        riderStatsLoaded = false
        riderStatsFailed = false
        if LaunchArguments.all.contains("-departdatafail") {
            riderCount = nil
            riderStatsLoaded = true
            riderStatsFailed = true
            return
        }
        guard let c = rawDestCoordinate else {
            riderCount = nil
            riderStatsLoaded = true
            return
        }
        if let response = await TripService.riderCountToDest(
            auth.client, destLat: c.lat, destLon: c.lng
        ) {
            riderCount = response.count
        } else {
            riderCount = nil
            riderStatsFailed = true
        }
        riderStatsLoaded = true
    }

    private func enableCurrentLocation() async {
        locationAuth = CLLocationManager().authorizationStatus
        if locationAuth == .denied || locationAuth == .restricted {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
            return
        }
        await loadCurrentWeather()
        locationAuth = CLLocationManager().authorizationStatus
    }
}

// MARK: - 适宜度打分

enum Suitability {
    /// 100 分制：温度舒适度 + 降水 + 风力 + 气象预警。
    /// 不包含空气质量；UI 标题必须写「天气适宜度」，空气质量单独展示。
    static func score(_ w: WeatherSnapshot) -> Int {
        var score = 100
        let t = w.current.temperature2m
        if t < 5 || t > 32 {
            score -= 30
        } else if t < 10 || t > 28 {
            score -= 15
        } else if t < 15 || t > 26 {
            score -= 5
        }

        switch w.current.weatherCode {
        case 0, 1, 2:
            break
        case 3:
            score -= 5
        case 45, 48:
            // 雾天对摩托车是明显的能见度风险，不能因为温度和风力舒适就判为适宜。
            score -= 35
        case 51...57, 80...82:
            score -= 30
        case 61...67:
            score -= 35
        case 71...77:
            score -= 50
        case 95...99:
            score -= 60
        default:
            score -= 40
        }

        let wind = w.current.windSpeed10m
        if wind > 35 {
            score -= 25
        } else if wind > 25 {
            score -= 15
        } else if wind > 18 {
            score -= 8
        }

        // 气象预警是安全底线，不能被舒适温度和大风扣分抵消。
        // 橙/红/黑或 Severe/Extreme 直接判为不建议；任何预警至少降为谨慎。
        let warnings = w.warnings ?? []
        if warnings.contains(where: { $0.isSevere }) {
            score = min(score, 40)
        } else if !warnings.isEmpty {
            score = min(score, 65)
        }

        return max(0, min(100, score))
    }

    static func label(_ score: Int?) -> String {
        guard let score else { return "等待数据" }
        if score >= 80 { return "适宜骑行" }
        if score >= 55 { return "谨慎骑行" }
        return "不建议骑行"
    }

    /// 紧凑摘要（出发页 SE）里的两字判定：只保留「适宜 / 谨慎 / 不建议」，
    /// 「骑行」二字在同一个「适宜度」上下文里是重复的。
    static func shortLabel(_ score: Int) -> String {
        if score >= 80 { return "适宜" }
        if score >= 55 { return "谨慎" }
        return "不建议"
    }
}

// MARK: - 拥堵预估(按路线类型 × 时段启发式，标注"智能预估")

enum Congestion {
    static func levelColor(_ level: Int) -> Color {
        switch max(0, min(3, level)) {
        case 0: return Color(red: 0.2, green: 0.78, blue: 0.35)
        case 1: return Color(red: 1.0, green: 0.8, blue: 0.0)
        case 2: return Color(red: 1.0, green: 0.58, blue: 0.1)
        default: return Color(red: 1.0, green: 0.23, blue: 0.19)
        }
    }

    /// 摘要文字用色(比色块更深，保证浅色底可读)
    static func summaryColor(_ level: Int) -> Color {
        switch max(0, min(3, level)) {
        // 上一版 #219E47 / #D99400 在 #F5F6F7 卡片上只有 3.4:1 / 2.4:1，
        // 13pt 的「部分路段可能缓行」几乎糊在底色里。这一组都在 4.7:1 以上
        // （卡片底 5.0 / 5.1 / 4.7 / 5.9），白底只会更高。
        case 0: return Color(red: 0.078, green: 0.478, blue: 0.220)
        case 1: return Color(red: 0.549, green: 0.380, blue: 0.0)
        case 2: return Color(red: 0.722, green: 0.302, blue: 0.020)
        default: return Color(red: 0.722, green: 0.129, blue: 0.102)
        }
    }

    /// 按路线类型与时段估算一个综合档位；不伪造实时分段路况。
    static func level(for route: Route?, at date: Date = Date()) -> Int {
        let name = route?.name ?? ""
        let urban = name.contains("城市") || name.contains("通勤") || name.contains("滨江")
            || name.contains("中央") || name.contains("长安街") || name.contains("四惠")
        var level = urban ? 1 : 0
        let hour = Calendar.current.component(.hour, from: date)
        if (7...9).contains(hour) || (17...19).contains(hour) {
            level += 1
        }
        if name.contains("环路") || name.contains("高速") {
            level += 1
        }
        return min(3, level)
    }

    static func summary(_ level: Int) -> String {
        switch max(0, min(3, level)) {
        case 0: return "预估顺畅"
        case 1: return "部分路段可能缓行"
        case 2: return "部分路段可能拥堵"
        default: return "多处可能拥堵，建议错峰"
        }
    }

    /// 标题行里的一眼级标签：整句摘要放标题行会挤掉空气质量和刷新状态
    static func short(_ level: Int) -> String {
        switch max(0, min(3, level)) {
        case 0: return "顺畅"
        case 1: return "缓行"
        case 2: return "拥堵"
        default: return "严重拥堵"
        }
    }
}
