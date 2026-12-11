import CoreLocation
import Foundation
import SwiftUI

/// 一次骑行里按公里切分的结果。只用于结果页/记录详情的展示，
/// 不参与里程与总时长的计算，避免和记录本身的口径打架。
struct RideSplit: Identifiable, Hashable {
    /// 第几公里（从 1 开始）
    let index: Int
    /// 该段实际覆盖的距离；最后一公里可能不足 1000 米
    let distanceM: Double
    /// 该段用时（秒）
    let seconds: Int

    var id: Int { index }
    var isPartial: Bool { distanceM < 950 }

    /// 折合每公里用时；距离太短时没有可比性，返回 nil。
    var paceSecondsPerKm: Int? {
        guard distanceM >= 100, seconds > 0 else { return nil }
        return Int((Double(seconds) * 1000 / distanceM).rounded())
    }

    static func paceText(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        let rest = max(0, seconds) % 60
        return String(format: "%d'%02d\"", minutes, rest)
    }

    static func paceSpokenText(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        let rest = max(0, seconds) % 60
        return "\(minutes) 分 \(rest) 秒"
    }
}

struct RideSplitInput {
    let coordinate: CLLocationCoordinate2D
    let recordedAt: Date
}

/// 剩余时间估算。
///
/// 后台路线的 `duration_min` 多按徒步/观光口径维护（约 8 km/h），
/// 直接拿来给摩托车算到达时间会出现「48 公里要 5 小时」这种明显离谱的结果。
/// 这里统一成摩托车口径：有足够样本时用真实均速，刚出发时用合理巡航速度。
enum RideETAModel {
    /// 实测均速至少累计 300 米 / 3 分钟才可信；
    /// 红灯、推车、原地导航都会把短样本的均速拉得很低。
    static let sampleMeters: Double = 300
    static let sampleSeconds: Int = 180
    /// 低于 12 km/h 视为停车/推车样本，不拿来放大剩余时间。
    static let minMeasuredKmh: Double = 12
    static let maxKmh: Double = 70

    static func measuredSpeedMps(riddenMeters: Double, rideSeconds: Int) -> Double? {
        guard riddenMeters >= sampleMeters, rideSeconds >= sampleSeconds else { return nil }
        let mps = riddenMeters / Double(rideSeconds)
        let kmh = mps * 3.6
        guard kmh >= minMeasuredKmh, kmh <= maxKmh else { return nil }
        return mps
    }

    /// 路线自带时长换算出的速度；低于 22 km/h 时视为徒步口径，
    /// 不再等比例压缩，直接换成按难度给出的摩托车巡航速度。
    static func routeCruiseSpeedMps(route: Route) -> Double {
        let fallbackKmh = fallbackKmh(for: route)
        guard let minutes = route.durationMin, minutes > 0, route.distanceM > 0 else {
            return fallbackKmh / 3.6
        }
        let impliedKmh = (Double(route.distanceM) / 1000) / (Double(minutes) / 60)
        guard impliedKmh >= 22 else { return fallbackKmh / 3.6 }
        return min(impliedKmh, maxKmh) / 3.6
    }

    /// 返回剩余秒数；剩余不足 1 米时返回 0。
    static func remainingSeconds(
        remainingMeters: Double,
        riddenMeters: Double,
        rideSeconds: Int,
        route: Route
    ) -> Double {
        guard remainingMeters > 1 else { return 0 }
        let mps = measuredSpeedMps(riddenMeters: riddenMeters, rideSeconds: rideSeconds)
            ?? routeCruiseSpeedMps(route: route)
        guard mps.isFinite, mps > 0 else { return 0 }
        return remainingMeters / mps
    }

    private static func fallbackKmh(for route: Route) -> Double {
        let difficulty = route.difficulty
        if difficulty.contains("难") || difficulty.lowercased().contains("hard") {
            return 26
        }
        if difficulty.contains("中") || difficulty.lowercased().contains("medium") {
            return 29
        }
        return 32
    }
}

enum RideSplitBuilder {
    /// 相邻点超过 300 米视为漂移（与 RideService 的里程口径一致）；
    /// 相邻时间超过 2 分钟视为中途停顿，这段不计入配速。
    static func splits(from inputs: [RideSplitInput]) -> [RideSplit] {
        guard inputs.count >= 2 else { return [] }

        var result: [RideSplit] = []
        var segmentDistance = 0.0
        var segmentSeconds = 0.0
        var nextBoundary = 1_000.0
        var previous = inputs[0]

        for current in inputs.dropFirst() {
            let from = CLLocation(latitude: previous.coordinate.latitude, longitude: previous.coordinate.longitude)
            let to = CLLocation(latitude: current.coordinate.latitude, longitude: current.coordinate.longitude)
            let distance = from.distance(from: to)
            let elapsed = current.recordedAt.timeIntervalSince(previous.recordedAt)
            previous = current

            guard distance.isFinite, distance >= 2, distance <= 300 else { continue }
            guard elapsed.isFinite, elapsed > 0, elapsed <= 120 else { continue }

            var remaining = distance
            while segmentDistance + remaining >= nextBoundary, result.count < 200 {
                let needed = nextBoundary - segmentDistance
                let ratio = min(max(needed / distance, 0), 1)
                result.append(RideSplit(
                    index: result.count + 1,
                    distanceM: 1_000,
                    seconds: Int((segmentSeconds + elapsed * ratio).rounded())
                ))
                remaining -= needed
                segmentDistance = 0
                segmentSeconds = 0
                nextBoundary += 1_000
                if remaining <= 0.001 { break }
            }

            guard remaining > 0.001 else { continue }
            segmentDistance += remaining
            segmentSeconds += elapsed * (remaining / distance)
        }

        // 最后不足一公里的部分至少骑车 300 米才展示，避免终点附近几米形成一行噪声。
        if segmentDistance >= 300, segmentSeconds >= 30, result.count < 200 {
            result.append(RideSplit(
                index: result.count + 1,
                distanceM: segmentDistance,
                seconds: Int(segmentSeconds.rounded())
            ))
        }
        return result
    }

    static func splits(from samples: [RideTrackSample]) -> [RideSplit] {
        splits(from: samples.map {
            RideSplitInput(coordinate: $0.coordinate, recordedAt: $0.recordedAt)
        })
    }

    static func splits(from points: [RidePoint]) -> [RideSplit] {
        splits(from: points.compactMap { point -> RideSplitInput? in
            guard let date = ISO8601DateFormatter.wellwayDate(from: point.recordedAt) else { return nil }
            return RideSplitInput(
                coordinate: CLLocationCoordinate2D(latitude: point.lat, longitude: point.lng),
                recordedAt: date
            )
        })
    }
}

// MARK: - 速度曲线

/// 速度曲线上的一点：横轴是从骑行开始算起的秒数。
struct RideSpeedSample: Identifiable, Hashable {
    let elapsedS: Double
    let speedKmh: Double

    var id: Double { elapsedS }
}

/// 速度四档。阈值固定，方便不同骑行之间横向比较。
struct RideSpeedBand: Identifiable {
    let key: String
    let label: String
    let rangeText: String
    let lowerKmh: Double
    let upperKmh: Double?
    let color: Color

    var id: String { key }
}

struct RideSpeedProfile {
    let samples: [RideSpeedSample]
    /// 每档累计的骑行秒数，用来算占比；停顿不计入。
    let bandSeconds: [Double]
    let averageKmh: Double
    let maxKmh: Double
    let startText: String
    let endText: String
    let dominantBandIndex: Int

    var isEmpty: Bool { samples.count < 2 }
    var bands: [RideSpeedBand] { RideSpeedAnalyzer.bands }
    var totalBandSeconds: Double { bandSeconds.reduce(0, +) }

    var dominantShare: Double {
        guard totalBandSeconds > 0, bands.indices.contains(dominantBandIndex) else { return 0 }
        return bandSeconds[dominantBandIndex] / totalBandSeconds
    }

    var styleTitle: String {
        switch dominantBandIndex {
        case 0: return "街巷慢行"
        case 1: return "从容巡航"
        case 2: return "畅快巡航"
        default: return "极速驰骋"
        }
    }

    var styleDetail: String {
        guard bands.indices.contains(dominantBandIndex), totalBandSeconds > 0 else {
            return "本次骑行速度数据不足"
        }
        let percent = Int((dominantShare * 100).rounded())
        return "\(bands[dominantBandIndex].label)骑行占比 \(percent)%"
    }

    /// 曲线纵轴上限：留 10% 余量，避免曲线贴顶或贴底。
    var chartMaxKmh: Double {
        max(40, ceil(maxKmh * 1.1 / 10) * 10)
    }

    static let empty = RideSpeedProfile(
        samples: [],
        bandSeconds: [0, 0, 0, 0],
        averageKmh: 0,
        maxKmh: 0,
        startText: "",
        endText: "",
        dominantBandIndex: 0
    )
}

enum RideSpeedAnalyzer {
    private struct RGB {
        let r: Double
        let g: Double
        let b: Double
    }

    /// 青 → 黄 → 橙 → 红，与四档一一对应。
    private static let palette: [RGB] = [
        RGB(r: 0x2E / 255, g: 0xC9 / 255, b: 0xB4 / 255),
        RGB(r: 0xFA / 255, g: 0xCC / 255, b: 0x40 / 255),
        RGB(r: 0xFF / 255, g: 0x94 / 255, b: 0x33 / 255),
        RGB(r: 0xF5 / 255, g: 0x5A / 255, b: 0x5C / 255)
    ]

    static let bands: [RideSpeedBand] = [
        RideSpeedBand(key: "low", label: "低速", rangeText: "＜20", lowerKmh: 0, upperKmh: 20, color: color(at: 0)),
        RideSpeedBand(key: "cruise", label: "中低速", rangeText: "20–35", lowerKmh: 20, upperKmh: 35, color: color(at: 1)),
        RideSpeedBand(key: "fast", label: "中高速", rangeText: "35–50", lowerKmh: 35, upperKmh: 50, color: color(at: 2)),
        RideSpeedBand(key: "top", label: "高速", rangeText: "≥50", lowerKmh: 50, upperKmh: nil, color: color(at: 3))
    ]

    static func bandIndex(for speedKmh: Double) -> Int {
        if speedKmh < 20 { return 0 }
        if speedKmh < 35 { return 1 }
        if speedKmh < 50 { return 2 }
        return 3
    }

    /// 曲线颜色在档位交界处做 4 km/h 的过渡，避免整条线像被切成四截。
    static func color(for speedKmh: Double) -> Color {
        let speed = max(0, speedKmh)
        if speed < 18 { return color(at: 0) }
        if speed < 22 { return blend(0, 1, (speed - 18) / 4) }
        if speed < 33 { return color(at: 1) }
        if speed < 37 { return blend(1, 2, (speed - 33) / 4) }
        if speed < 48 { return color(at: 2) }
        if speed < 52 { return blend(2, 3, (speed - 48) / 4) }
        return color(at: 3)
    }

    static func profile(samples: [RideTrackSample], maxPoints: Int = 180) -> RideSpeedProfile {
        let sorted = samples.sorted { $0.recordedAt < $1.recordedAt }
        guard sorted.count >= 2 else { return .empty }
        return profile(
            count: sorted.count,
            dateAt: { sorted[$0].recordedAt },
            coordinateAt: { sorted[$0].coordinate },
            speedAt: { sorted[$0].speedKmh },
            maxPoints: maxPoints
        )
    }

    static func profile(points: [RidePoint], maxPoints: Int = 180) -> RideSpeedProfile {
        let parsed: [(date: Date, coordinate: CLLocationCoordinate2D, speed: Double?)] = points
            .compactMap { point in
                guard let date = ISO8601DateFormatter.wellwayDate(from: point.recordedAt) else { return nil }
                return (
                    date,
                    CLLocationCoordinate2D(latitude: point.lat, longitude: point.lng),
                    point.speedKmh
                )
            }
            .sorted { $0.date < $1.date }
        guard parsed.count >= 2 else { return .empty }
        return profile(
            count: parsed.count,
            dateAt: { parsed[$0].date },
            coordinateAt: { parsed[$0].coordinate },
            speedAt: { parsed[$0].speed ?? 0 },
            maxPoints: maxPoints
        )
    }

    private static func profile(
        count: Int,
        dateAt: (Int) -> Date,
        coordinateAt: (Int) -> CLLocationCoordinate2D,
        speedAt: (Int) -> Double,
        maxPoints: Int
    ) -> RideSpeedProfile {
        guard count >= 2 else { return .empty }

        let startDate = dateAt(0)
        var previousDate = startDate
        var previousCoordinate = coordinateAt(0)
        var raw: [RideSpeedSample] = [
            RideSpeedSample(elapsedS: 0, speedKmh: sanitized(speedAt(0)))
        ]
        var bandSeconds = [Double](repeating: 0, count: 4)
        var distanceM = 0.0
        var movingS = 0.0
        var lastDate = startDate

        for index in 1..<count {
            let date = dateAt(index)
            let coordinate = coordinateAt(index)
            let dt = date.timeIntervalSince(previousDate)
            let from = CLLocation(latitude: previousCoordinate.latitude, longitude: previousCoordinate.longitude)
            let to = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let step = from.distance(from: to)
            let reported = speedAt(index)

            previousDate = date
            previousCoordinate = coordinate

            guard dt.isFinite, dt > 0, dt <= 120,
                  step.isFinite, step >= 0, step <= 300 else { continue }

            let speed: Double
            if reported.isFinite, reported > 0.5 {
                speed = sanitized(reported)
            } else {
                speed = sanitized(step / dt * 3.6)
            }

            let elapsed = date.timeIntervalSince(startDate)
            guard elapsed.isFinite, elapsed >= 0 else { continue }

            raw.append(RideSpeedSample(elapsedS: elapsed, speedKmh: speed))
            lastDate = date
            if step >= 2 { distanceM += step }
            if speed >= 3 {
                movingS += dt
                bandSeconds[bandIndex(for: speed)] += dt
            }
        }

        guard raw.count >= 2 else { return .empty }

        // 全程没有可用的瞬时速度时，退回到按采样点计数，至少还能给出档位分布。
        if movingS <= 0 {
            for sample in raw {
                bandSeconds[bandIndex(for: sample.speedKmh)] += 1
            }
        }

        let speeds = raw.map(\.speedKmh).sorted()
        let peakIndex = min(speeds.count - 1, Int(Double(speeds.count) * 0.95))
        let peak = peakIndex >= 0 ? speeds[peakIndex] : 0
        let average = movingS > 0 && distanceM > 0
            ? distanceM / movingS * 3.6
            : weightedAverage(raw)
        let dominant = bandSeconds.enumerated().max { $0.element < $1.element }?.offset ?? 0

        return RideSpeedProfile(
            samples: downsample(raw, maxPoints: maxPoints),
            bandSeconds: bandSeconds,
            averageKmh: max(0, average),
            maxKmh: max(0, peak),
            startText: clockText(startDate),
            endText: clockText(lastDate),
            dominantBandIndex: dominant
        )
    }

    private static func sanitized(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 0 }
        return min(value, 200)
    }

    private static func weightedAverage(_ samples: [RideSpeedSample]) -> Double {
        guard let first = samples.first, let last = samples.last else { return 0 }
        let duration = last.elapsedS - first.elapsedS
        guard duration > 0 else { return 0 }
        var weighted = 0.0
        for index in 1..<samples.count {
            let dt = samples[index].elapsedS - samples[index - 1].elapsedS
            weighted += (samples[index].speedKmh + samples[index - 1].speedKmh) / 2 * dt
        }
        return weighted / duration
    }

    private static func downsample(_ samples: [RideSpeedSample], maxPoints: Int) -> [RideSpeedSample] {
        guard maxPoints > 2, samples.count > maxPoints else { return samples }
        let step = Double(samples.count - 1) / Double(maxPoints - 1)
        var result: [RideSpeedSample] = []
        result.reserveCapacity(maxPoints)
        for index in 0..<maxPoints {
            let source = samples[min(samples.count - 1, Int((Double(index) * step).rounded()))]
            if result.last?.elapsedS != source.elapsedS {
                result.append(source)
            }
        }
        if let last = samples.last, result.last?.elapsedS != last.elapsedS {
            result.append(last)
        }
        return result
    }

    private static func color(at index: Int) -> Color {
        let value = palette[min(max(index, 0), palette.count - 1)]
        return Color(red: value.r, green: value.g, blue: value.b)
    }

    private static func blend(_ from: Int, _ to: Int, _ progress: Double) -> Color {
        let t = min(max(progress, 0), 1)
        let a = palette[min(max(from, 0), palette.count - 1)]
        let b = palette[min(max(to, 0), palette.count - 1)]
        return Color(
            red: a.r + (b.r - a.r) * t,
            green: a.g + (b.g - a.g) * t,
            blue: a.b + (b.b - a.b) * t
        )
    }

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func clockText(_ date: Date) -> String {
        clockFormatter.string(from: date)
    }
}

// MARK: - 共用展示块

/// 并列数字卡：多指标卡片共用一套排版，避免每个页面各写一份。
struct RideMetricBand: View {
    struct Item {
        let value: String
        let unit: String?
        let label: String
        var spoken: String? = nil
    }

    let title: String
    let items: [Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 {
                        Rectangle()
                            .fill(Theme.separator)
                            .frame(width: 1, height: 30)
                            .padding(.horizontal, 12)
                    }
                    metric(item)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func metric(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(item.value)
                    .font(NumericType.display(22))
                    .foregroundStyle(item.value == "—" ? Theme.textSecondary : Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit = item.unit {
                    Text(unit)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Text(item.label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    private var accessibilityText: String {
        guard !items.isEmpty else { return title + "，暂无数据" }
        let parts = items.map { item in
            item.spoken ?? "\(item.label) \(item.value)\(item.unit.map { " \($0)" } ?? "")"
        }
        return title + "，" + parts.joined(separator: "，")
    }
}

/// 每公里配速条：横向滚动，公里数再多也不会把卡片撑高。
// MARK: - 图表元件

/// 环形进度：只负责比例，中心文案由调用方决定。
struct RideRingGauge: View {
    let progress: Double
    let value: String
    let caption: String
    var size: CGFloat = 92
    var lineWidth: CGFloat = 9
    var accessibilityText: String?

    private var fraction: CGFloat {
        CGFloat(min(max(progress, 0), 1))
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.separator, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            Circle()
                .trim(from: 0, to: max(fraction, 0.006))
                .stroke(Theme.textPrimary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.55), value: fraction)
            VStack(spacing: 2) {
                Text(value)
                    .font(NumericType.display(max(15, size * 0.23)))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Text(caption)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, lineWidth + 3)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText ?? "\(caption)，\(value)")
    }
}

struct RideGaugeItem: Identifiable {
    let progress: Double
    let value: String
    let caption: String
    let detail: String?

    var id: String { caption }
}

/// 2～3 个环并排：路线完成度、打卡、计划用时这类「达成率」共用同一套读法。
struct RideGaugeBand: View {
    var title: String = "本次达成"
    let items: [RideGaugeItem]

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)

                HStack(alignment: .top, spacing: 6) {
                    ForEach(items) { item in
                        VStack(spacing: 7) {
                            RideRingGauge(
                                progress: item.progress,
                                value: item.value,
                                caption: item.caption,
                                size: items.count > 2 ? 76 : 86,
                                lineWidth: items.count > 2 ? 8 : 9
                            )
                            if let detail = item.detail, !detail.isEmpty {
                                Text(detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .wellwayBandCard()
        }
    }
}

/// 折线 + 面积 + 均值虚线。适合「最近几次骑行」这种 2～8 个点的短序列。
struct RideTrendChart: View {
    let values: [Double]
    var height: CGFloat = 96

    private var maxValue: Double { max(values.max() ?? 0, 0.001) }

    private var average: Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let height = max(proxy.size.height, 1)
            let plotHeight = max(height - 10, 10)
            let stepX = values.count > 1 ? width / CGFloat(values.count - 1) : width
            let points: [CGPoint] = values.enumerated().map { index, value in
                CGPoint(
                    x: values.count > 1 ? CGFloat(index) * stepX : width / 2,
                    y: plotHeight - plotHeight * CGFloat(max(value, 0) / maxValue)
                )
            }
            let line = Self.linePath(points)
            let area = Self.areaPath(points, baseline: height)
            let averageY = plotHeight - plotHeight * CGFloat(average / maxValue)

            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: averageY))
                    path.addLine(to: CGPoint(x: width, y: averageY))
                }
                .stroke(Theme.textSecondary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

                area
                    .fill(
                        LinearGradient(
                            colors: [Theme.textPrimary.opacity(0.16), Theme.textPrimary.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                line
                    .stroke(
                        Theme.textPrimary,
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )

                ForEach(points.indices, id: \.self) { index in
                    Circle()
                        .fill(Color.white)
                        .frame(width: 6, height: 6)
                        .overlay {
                            Circle().stroke(Theme.textPrimary, lineWidth: 1.8)
                        }
                        .position(points[index])
                }
            }
        }
        .frame(height: height)
    }

    private static func linePath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }

    private static func areaPath(_ points: [CGPoint], baseline: CGFloat) -> Path {
        var path = linePath(points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: baseline))
        path.addLine(to: CGPoint(x: first.x, y: baseline))
        path.closeSubpath()
        return path
    }
}

struct RideTrendBand: View {
    struct Sample {
        let label: String
        let value: Double
    }

    let title: String
    let unit: String
    let samples: [Sample]
    var format: String = "%.1f"

    private var average: Double {
        guard !samples.isEmpty else { return 0 }
        return samples.reduce(0.0) { $0 + $1.value } / Double(samples.count)
    }

    private var peak: Double { samples.map(\.value).max() ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text("平均 \(String(format: format, average))  最高 \(String(format: format, peak)) \(unit)")
                    .font(NumericType.display(11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            RideTrendChart(values: samples.map(\.value))

            HStack {
                Text(samples.first?.label ?? "")
                Spacer(minLength: 6)
                Text(samples.last?.label ?? "")
            }
            .font(NumericType.display(10))
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(16)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(title)，共 \(samples.count) 次，平均 \(String(format: format, average)) \(unit)，最高 \(String(format: format, peak)) \(unit)"
        )
    }
}

/// 每日柱状：圆角柱 + 数值高亮 + 均值虚线 + 三条水平参考线。
struct RideBarBand: View {
    struct Item {
        let label: String
        let value: Double
    }

    let title: String
    let unit: String
    let items: [Item]
    var average: Double?
    var highlightIndex: Int?
    var format: String = "%.1f"

    private var maxValue: Double { max(items.map(\.value).max() ?? 0, 0.001) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if let average, average > 0 {
                    Text("日均 \(String(format: format, average)) \(unit)")
                        .font(NumericType.display(11))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            let count = max(items.count, 1)
            let spacing: CGFloat = count > 20 ? 2 : 4

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let height = max(proxy.size.height, 1)
                let barMax = max(height - 20, 20)
                let barWidth = max((width - spacing * CGFloat(count - 1)) / CGFloat(count), 2)

                ZStack(alignment: .bottomLeading) {
                    ForEach(0..<3, id: \.self) { row in
                        let y = height - 1 - barMax * CGFloat(row) / 2
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: width, y: y))
                        }
                        .stroke(Theme.separator.opacity(row == 0 ? 0.9 : 0.45), lineWidth: 1)
                    }

                    if let average, average > 0 {
                        let y = height - 1 - barMax * CGFloat(min(average / maxValue, 1))
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: width, y: y))
                        }
                        .stroke(Theme.textSecondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    }

                    HStack(alignment: .bottom, spacing: spacing) {
                        ForEach(items.indices, id: \.self) { index in
                            let value = items[index].value
                            let highlighted = highlightIndex == index
                            VStack(spacing: 4) {
                                if highlighted, value > 0 {
                                    Text(String(format: format, value))
                                        .font(NumericType.display(9))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                        // 月份视图柱子只有 2pt 宽，标签不能被压成省略号
                                        .fixedSize()
                                } else {
                                    Color.clear.frame(height: 11)
                                }
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(barFill(value: value, highlighted: highlighted))
                                    .frame(
                                        width: barWidth,
                                        height: value <= 0 ? 2 : max(5, barMax * CGFloat(min(value / maxValue, 1)))
                                    )
                            }
                            .frame(width: barWidth)
                        }
                    }
                    .frame(width: width, alignment: .leading)
                }
            }
            .frame(height: 132)

            HStack(spacing: spacing) {
                ForEach(items.indices, id: \.self) { index in
                    Text(items[index].label)
                        .font(.system(size: 9, weight: highlightIndex == index ? .semibold : .regular))
                        .foregroundStyle(highlightIndex == index ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func barFill(value: Double, highlighted: Bool) -> LinearGradient {
        if value <= 0 {
            return LinearGradient(colors: [Theme.lightField, Theme.lightField], startPoint: .top, endPoint: .bottom)
        }
        if highlighted {
            return LinearGradient(
                colors: [Theme.textPrimary, Theme.textPrimary.opacity(0.7)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Theme.textSecondary.opacity(0.55), Theme.textSecondary.opacity(0.26)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var accessibilityText: String {
        let peak = items.map(\.value).max() ?? 0
        let avg = average ?? 0
        return "\(title)，单日最高 \(String(format: format, peak)) \(unit)，日均 \(String(format: format, avg)) \(unit)"
    }
}

struct RideShareSegment: Identifiable {
    let key: String
    let label: String
    let value: Double
    let color: Color

    var id: String { key }
}

/// 环形占比图：时段、强度这类分类数据用环 + 图例，比一串数字更像「统计」。
struct RideDonutBand: View {
    let title: String
    var subtitle: String?
    let centerValue: String
    let centerCaption: String
    let segments: [RideShareSegment]

    private var totalValue: Double {
        max(segments.reduce(0.0) { $0 + max($1.value, 0) }, 0)
    }

    private var slices: [(segment: RideShareSegment, from: CGFloat, to: CGFloat)] {
        guard totalValue > 0 else { return [] }
        var cursor: CGFloat = 0
        var result: [(RideShareSegment, CGFloat, CGFloat)] = []
        for segment in segments where segment.value > 0 {
            let fraction = CGFloat(segment.value / totalValue)
            result.append((segment, cursor, cursor + fraction))
            cursor += fraction
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            HStack(spacing: 22) {
                ZStack {
                    Circle()
                        .stroke(Theme.separator.opacity(0.55), lineWidth: 14)
                    ForEach(slices, id: \.segment.id) { slice in
                        Circle()
                            .trim(
                                from: slice.from + 0.004,
                                to: max(slice.from + 0.005, slice.to - 0.004)
                            )
                            .stroke(slice.segment.color, style: StrokeStyle(lineWidth: 14, lineCap: .butt))
                            .rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 2) {
                        Text(centerValue)
                            .font(NumericType.display(20))
                            .foregroundStyle(Theme.textPrimary)
                        Text(centerCaption)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .frame(width: 104, height: 104)

                VStack(alignment: .leading, spacing: 9) {
                    ForEach(segments) { segment in
                        HStack(spacing: 7) {
                            Circle()
                                .fill(segment.color)
                                .frame(width: 7, height: 7)
                            Text(segment.label)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(percentText(segment.value))
                                .font(NumericType.display(11))
                                .foregroundStyle(Theme.textPrimary)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            title + "，"
                + segments.map { "\($0.label) \(Int($0.value)) 次" }.joined(separator: "，")
        )
    }

    private func percentText(_ value: Double) -> String {
        guard totalValue > 0 else { return "0%" }
        return "\(Int((value / totalValue * 100).rounded()))%"
    }
}

/// 横向堆叠条：比环图更省纵向空间，适合速度区间这类 4 段分类。
struct RideDistributionBand: View {
    let title: String
    var subtitle: String?
    let segments: [RideShareSegment]

    private var totalValue: Double {
        max(segments.reduce(0.0) { $0 + max($1.value, 0) }, 0)
    }

    private var legendColumns: [GridItem] {
        let columnCount = segments.count <= 2 ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(), alignment: .leading),
            count: columnCount
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let visibleCount = max(segments.filter { $0.value > 0 }.count, 1)
                let spacing: CGFloat = 3
                let usable = max(width - spacing * CGFloat(visibleCount - 1), 1)
                HStack(spacing: spacing) {
                    ForEach(segments) { segment in
                        if segment.value > 0, totalValue > 0 {
                            Capsule()
                                .fill(segment.color)
                                .frame(width: max(usable * CGFloat(segment.value / totalValue), 4))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 16)
            .background(Capsule().fill(Theme.separator.opacity(0.4)))
            .clipShape(Capsule())

            LazyVGrid(
                columns: legendColumns,
                alignment: .leading,
                spacing: 9
            ) {
                ForEach(segments) { segment in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(segment.color)
                            .frame(width: 7, height: 7)
                        Text(segment.label)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(Int(segment.value)) 次")
                            .font(NumericType.display(11))
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
            }
        }
        .padding(16)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            title + "，"
                + segments.map { "\($0.label) \(Int($0.value)) 次" }.joined(separator: "，")
        )
    }
}

/// 骑行风格 + 速度曲线：按时间占比判断主导速度区间，
/// 曲线本身按瞬时速度在四档颜色之间过渡。
struct RideSpeedProfileBand: View {
    let profile: RideSpeedProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("骑行风格")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                Text(profile.styleTitle)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)

                Text(profile.styleDetail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }

            legend
            shareBar

            VStack(alignment: .leading, spacing: 8) {
                Text("速度曲线 (km/h)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)

                chart
                    .frame(height: 116)

                HStack(spacing: 6) {
                    Text(profile.startText)
                    Spacer(minLength: 6)
                    Text(profile.endText)
                }
                .font(NumericType.display(10))
                .foregroundStyle(Theme.textTertiary)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var legend: some View {
        HStack(spacing: 6) {
            ForEach(profile.bands) { band in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(band.color)
                        .frame(width: 7, height: 7)
                    Text(band.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Text(band.rangeText)
                        .font(NumericType.display(9))
                        .foregroundStyle(Theme.textTertiary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var shareBar: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            HStack(spacing: 0) {
                ForEach(profile.bands.indices, id: \.self) { index in
                    if profile.totalBandSeconds > 0, profile.bandSeconds[index] > 0 {
                        Rectangle()
                            .fill(profile.bands[index].color)
                            .frame(
                                width: max(
                                    width * CGFloat(profile.bandSeconds[index] / profile.totalBandSeconds),
                                    2
                                )
                            )
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .clipShape(Capsule())
        }
        .frame(height: 10)
        .background(Capsule().fill(Theme.separator.opacity(0.35)))
        .clipShape(Capsule())
    }

    private var chart: some View {
        Canvas { context, size in
            let width = max(size.width, 1)
            let height = max(size.height, 1)
            let topInset: CGFloat = 4
            let plotHeight = max(height - topInset, 1)
            let totalElapsed = max(profile.samples.last?.elapsedS ?? 1, 1)
            let scale = max(profile.chartMaxKmh, 1)
            let points: [CGPoint] = profile.samples.map { sample in
                let x = CGFloat(min(max(sample.elapsedS / totalElapsed, 0), 1)) * width
                let ratio = min(max(sample.speedKmh / scale, 0), 1)
                return CGPoint(x: x, y: topInset + plotHeight - CGFloat(ratio) * plotHeight)
            }
            guard points.count >= 2 else { return }

            for row in 1...3 {
                let y = topInset + plotHeight - plotHeight * CGFloat(row) / 4
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: width, y: y))
                context.stroke(
                    line,
                    with: .color(Theme.separator.opacity(0.55)),
                    style: StrokeStyle(lineWidth: 1, dash: [2, 4])
                )
            }

            var area = Path()
            area.move(to: CGPoint(x: points[0].x, y: topInset + plotHeight))
            for point in points {
                area.addLine(to: point)
            }
            area.addLine(to: CGPoint(x: points[points.count - 1].x, y: topInset + plotHeight))
            area.closeSubpath()
            context.fill(
                area,
                with: .linearGradient(
                    areaGradient(scale: scale),
                    startPoint: CGPoint(x: 0, y: height),
                    endPoint: CGPoint(x: 0, y: 0)
                )
            )

            for index in 1..<points.count {
                var segment = Path()
                segment.move(to: points[index - 1])
                segment.addLine(to: points[index])
                let speed = (profile.samples[index - 1].speedKmh + profile.samples[index].speedKmh) / 2
                context.stroke(
                    segment,
                    with: .color(RideSpeedAnalyzer.color(for: speed)),
                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }

    private func areaGradient(scale: Double) -> Gradient {
        func stop(_ speed: Double, _ color: Color, _ opacity: Double) -> Gradient.Stop {
            Gradient.Stop(
                color: color.opacity(opacity),
                location: min(max(speed / scale, 0), 1)
            )
        }
        return Gradient(stops: [
            stop(0, profile.bands[0].color, 0.05),
            stop(20, profile.bands[0].color, 0.22),
            stop(30, profile.bands[1].color, 0.18),
            stop(42, profile.bands[2].color, 0.22),
            stop(55, profile.bands[3].color, 0.28)
        ])
    }

    private var accessibilityText: String {
        guard !profile.isEmpty else { return "骑行风格，暂无速度数据" }
        var text = "骑行风格，\(profile.styleTitle)，\(profile.styleDetail)，平均时速 \(Int(profile.averageKmh.rounded())) 公里"
        let shares = profile.bands.indices.map { index -> String in
            let percent = profile.totalBandSeconds > 0
                ? Int((profile.bandSeconds[index] / profile.totalBandSeconds * 100).rounded())
                : 0
            return "\(profile.bands[index].label) \(percent)%"
        }
        text += "。速度区间占比：" + shares.joined(separator: "，")
        text += "。速度曲线从 \(profile.startText) 到 \(profile.endText)"
        return text
    }
}

/// 每公里配速柱：柱高代表速度（越快越高），最快一段用黑色并标出配速。
struct RideSplitsBand: View {
    let splits: [RideSplit]

    private struct Bucket: Identifiable {
        let startIndex: Int
        let endIndex: Int
        let pace: Int

        var id: Int { startIndex }
        var label: String { startIndex == endIndex ? "\(startIndex)" : "\(startIndex)–\(endIndex)" }
    }

    private var usable: [RideSplit] {
        splits.filter { ($0.paceSecondsPerKm ?? 0) > 0 }
    }

    /// 长距离按相邻公里合并，最多 10 根柱子；42 km 不会挤成一排细线。
    private var buckets: [Bucket] {
        let values = usable
        guard !values.isEmpty else { return [] }
        let size = max(1, Int(ceil(Double(values.count) / 10.0)))
        var result: [Bucket] = []
        var cursor = 0
        while cursor < values.count {
            let end = min(cursor + size, values.count)
            let slice = values[cursor..<end]
            let meters = slice.reduce(0.0) { $0 + $1.distanceM }
            let seconds = slice.reduce(0) { $0 + $1.seconds }
            if meters >= 100, seconds > 0, let first = slice.first, let last = slice.last {
                result.append(Bucket(
                    startIndex: first.index,
                    endIndex: last.index,
                    pace: Int((Double(seconds) * 1000 / meters).rounded())
                ))
            }
            cursor = end
        }
        return result
    }

    private var fastestPace: Int? {
        buckets.map(\.pace).min()
    }

    private var averagePace: Int? {
        let meters = splits.reduce(0.0) { $0 + $1.distanceM }
        let seconds = splits.reduce(0) { $0 + $1.seconds }
        guard meters >= 100, seconds > 0 else { return nil }
        return Int((Double(seconds) * 1000 / meters).rounded())
    }

    /// 柱越高越快。配速差通常只有十几秒，按区间拉伸，避免整排柱子一样高。
    private func ratio(for pace: Int) -> CGFloat {
        let paces = buckets.map(\.pace)
        guard let fastest = paces.min(), let slowest = paces.max() else { return 0.78 }
        let span = max(Double(slowest - fastest), 6)
        let progress = min(max(Double(pace - fastest) / span, 0), 1)
        return CGFloat(0.94 - 0.34 * progress)
    }

    var body: some View {
        let data = buckets
        let fastest = fastestPace
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("分段配速")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if let averagePace {
                    Text("均 \(RideSplit.paceText(averagePace))/km")
                        .font(NumericType.display(11))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            let count = max(data.count, 1)
            let spacing: CGFloat = count > 8 ? 6 : 10

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let height = max(proxy.size.height, 1)
                let labelHeight: CGFloat = 12
                let barMax = max(height - labelHeight - 4, 30)
                let barWidth = max((width - spacing * CGFloat(count - 1)) / CGFloat(count), 3)

                VStack(spacing: 4) {
                    HStack(spacing: spacing) {
                        ForEach(data) { bucket in
                            Text(RideSplit.paceText(bucket.pace))
                                .font(NumericType.display(8, bold: bucket.pace == fastest))
                                .foregroundStyle(bucket.pace == fastest ? Theme.textPrimary : Theme.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: labelHeight)

                    ZStack(alignment: .bottomLeading) {
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: barMax))
                            path.addLine(to: CGPoint(x: width, y: barMax))
                        }
                        .stroke(Theme.separator.opacity(0.9), lineWidth: 1)

                        if let averagePace {
                            let y = barMax - barMax * ratio(for: averagePace)
                            Path { path in
                                path.move(to: CGPoint(x: 0, y: y))
                                path.addLine(to: CGPoint(x: width, y: y))
                            }
                            .stroke(Theme.textSecondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        }

                        HStack(alignment: .bottom, spacing: spacing) {
                            ForEach(data) { bucket in
                                let isFastest = bucket.pace == fastest
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(isFastest ? Theme.textPrimary : Theme.textSecondary.opacity(0.26))
                                    .frame(width: barWidth, height: max(6, barMax * ratio(for: bucket.pace)))
                            }
                        }
                        .frame(width: width, alignment: .leading)
                    }
                    .frame(height: barMax)
                }
            }
            .frame(height: 128)

            HStack(spacing: spacing) {
                ForEach(data) { bucket in
                    Text(bucket.label)
                        .font(NumericType.display(8, bold: bucket.pace == fastest))
                        .foregroundStyle(bucket.pace == fastest ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard !buckets.isEmpty else { return "分段配速，暂无数据" }
        var parts = ["分段配速，共 \(buckets.count) 段"]
        if let averagePace {
            parts.append("平均每公里 \(RideSplit.paceSpokenText(averagePace))")
        }
        if let fastestPace {
            parts.append("最快每公里 \(RideSplit.paceSpokenText(fastestPace))")
        }
        return parts.joined(separator: "，")
    }
}

// MARK: - 节奏 / 海拔 / 安全

/// 时间去哪儿了：骑行、拥堵等待、休息按比例拼成一条横条。
/// 不用三行文字，是因为比例本身就是信息。
struct RideTimeBreakdownBand: View {
    let movingS: Int
    let congestionS: Int
    let restS: Int
    var title: String = "时间分配"

    private struct Segment: Identifiable {
        let label: String
        let seconds: Int
        let color: Color

        var id: String { label }
    }

    private var segments: [Segment] {
        [
            Segment(label: "骑行", seconds: max(movingS, 0), color: Theme.textPrimary),
            Segment(label: "拥堵等待", seconds: max(congestionS, 0), color: Theme.textSecondary.opacity(0.55)),
            Segment(label: "休息", seconds: max(restS, 0), color: Theme.textSecondary.opacity(0.25))
        ].filter { $0.seconds > 0 }
    }

    private var total: Int { segments.reduce(0) { $0 + $1.seconds } }

    @ViewBuilder
    var body: some View {
        if total > 0 {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                GeometryReader { proxy in
                    let width = max(proxy.size.width, 1)
                    HStack(spacing: 2) {
                        ForEach(segments) { segment in
                            RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                .fill(segment.color)
                                .frame(width: max(width * CGFloat(segment.seconds) / CGFloat(total) - 2, 3))
                        }
                    }
                }
                .frame(height: 14)

                VStack(spacing: 9) {
                    ForEach(segments) { segment in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(segment.color)
                                .frame(width: 8, height: 8)
                            Text(segment.label)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer(minLength: 8)
                            Text(RideDurationText.elapsed(seconds: segment.seconds))
                                .font(NumericType.display(12))
                                .foregroundStyle(Theme.textPrimary)
                            Text(percentText(segment.seconds))
                                .font(NumericType.display(11))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 42, alignment: .trailing)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .wellwayBandCard()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        }
    }

    private func percentText(_ seconds: Int) -> String {
        guard total > 0 else { return "—" }
        let value = Double(seconds) / Double(total) * 100
        if value > 0, value < 1 { return "<1%" }
        return String(format: "%.0f%%", value)
    }

    private var accessibilityText: String {
        let parts = segments.map {
            "\($0.label) \(RideDurationText.spoken(seconds: $0.seconds))，占 \(percentText($0.seconds))"
        }
        return title + "，" + parts.joined(separator: "，")
    }
}

/// 海拔曲线：横轴累计里程，纵轴海拔。最高点单独标注，爬升/下降放在标题右侧。
struct RideElevationProfileBand: View {
    let points: [RideElevationPoint]
    var ascentM: Int = 0
    var descentM: Int = 0
    var maxSlopePct: Double = 0

    private var minAltitude: Double { points.map(\.altitudeM).min() ?? 0 }
    private var maxAltitude: Double { points.map(\.altitudeM).max() ?? 0 }
    private var distanceKm: Double { (points.last?.distanceM ?? 0) / 1_000 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("海拔起伏")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if ascentM > 0 || descentM > 0 {
                    Text("↑ \(ascentM) m  ↓ \(descentM) m")
                        .font(NumericType.display(11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            chart
                .frame(height: 104)

            HStack(spacing: 6) {
                Text("0")
                Spacer(minLength: 6)
                Text(String(format: "%.1f km", distanceKm))
            }
            .font(NumericType.display(10))
            .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 16) {
                Text("最高 \(Int(maxAltitude.rounded())) m")
                if maxSlopePct > 0 {
                    Text(String(format: "最大坡度 %.1f%%", maxSlopePct))
                }
            }
            .font(NumericType.display(11))
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var chart: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let height = max(proxy.size.height, 1)
            let plotHeight = max(height - 8, 20)
            let span = max(maxAltitude - minAltitude, 8)
            let maxDistance = max(points.last?.distanceM ?? 0, 1)
            let plotPoints: [CGPoint] = points.map { point in
                CGPoint(
                    x: CGFloat(point.distanceM / maxDistance) * width,
                    y: plotHeight - CGFloat((point.altitudeM - minAltitude) / span) * plotHeight
                )
            }

            ZStack(alignment: .topLeading) {
                Self.areaPath(plotPoints, baseline: plotHeight)
                    .fill(
                        LinearGradient(
                            colors: [Theme.textPrimary.opacity(0.14), Theme.textPrimary.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                Self.linePath(plotPoints)
                    .stroke(
                        Theme.textPrimary,
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                    )

                if let peak = plotPoints.max(by: { $0.y > $1.y }) {
                    Circle()
                        .fill(Theme.textPrimary)
                        .frame(width: 7, height: 7)
                        .position(peak)
                }
                if let start = plotPoints.first {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 6, height: 6)
                        .overlay { Circle().stroke(Theme.textSecondary, lineWidth: 1.4) }
                        .position(start)
                }
                if let end = plotPoints.last {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 6, height: 6)
                        .overlay { Circle().stroke(Theme.textSecondary, lineWidth: 1.4) }
                        .position(end)
                }
            }
        }
    }

    private static func linePath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }

    private static func areaPath(_ points: [CGPoint], baseline: CGFloat) -> Path {
        var path = linePath(points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: baseline))
        path.addLine(to: CGPoint(x: first.x, y: baseline))
        path.closeSubpath()
        return path
    }

    private var accessibilityText: String {
        var parts = ["海拔起伏，全程 \(String(format: "%.1f", distanceKm)) 公里"]
        parts.append("最高 \(Int(maxAltitude.rounded())) 米")
        if ascentM > 0 { parts.append("累计爬升 \(ascentM) 米") }
        if descentM > 0 { parts.append("累计下降 \(descentM) 米") }
        if maxSlopePct > 0 { parts.append(String(format: "最大坡度 %.1f%%", maxSlopePct)) }
        return parts.joined(separator: "，")
    }
}

/// 安全与路况：弯道 / U 弯 / 急加速 / 急刹车 用四根竖条对比次数。
/// 夜间里程只做一枚小徽章，不占主看板。
struct RideSafetyBand: View {
    struct Item: Identifiable {
        let label: String
        let value: Int
        var spoken: String? = nil

        var id: String { label }
    }

    let items: [Item]
    var nightDistanceM: Int = 0
    var title: String = "安全与路况"

    private var peak: Int { max(items.map(\.value).max() ?? 0, 1) }
    private var nightKm: Double { Double(max(nightDistanceM, 0)) / 1_000 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if nightDistanceM >= 100 {
                    HStack(spacing: 4) {
                        Image(systemName: "moon.stars.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text(String(format: "夜间 %.1f km", nightKm))
                            .font(NumericType.display(11))
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.textPrimary.opacity(0.06)))
                }
            }

            GeometryReader { proxy in
                let count = max(items.count, 1)
                let spacing: CGFloat = 10
                let plotHeight: CGFloat = 58
                let barWidth = max((proxy.size.width - spacing * CGFloat(count - 1)) / CGFloat(count), 6)

                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(items) { item in
                        let ratio = CGFloat(item.value) / CGFloat(peak)
                        VStack(alignment: .leading, spacing: 7) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                    .fill(Theme.separator.opacity(0.55))
                                    .frame(width: barWidth, height: plotHeight)
                                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                    .fill(item.value == peak && peak > 1
                                          ? Theme.textPrimary
                                          : Theme.textPrimary.opacity(0.34))
                                    .frame(
                                        width: barWidth,
                                        height: max(5, plotHeight * max(ratio, 0.08))
                                    )
                            }
                            Text("\(item.value)")
                                .font(NumericType.display(15))
                                .foregroundStyle(Theme.textPrimary)
                            Text(item.label)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(width: barWidth, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 112)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = [title]
        parts.append(contentsOf: items.map { $0.spoken ?? "\($0.label) \($0.value) 次" })
        if nightDistanceM >= 100 {
            parts.append(String(format: "夜间骑行 %.1f 公里", nightKm))
        }
        return parts.joined(separator: "，")
    }
}
