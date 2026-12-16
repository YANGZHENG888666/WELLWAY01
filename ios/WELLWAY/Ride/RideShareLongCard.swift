import SwiftUI
import UIKit
import MapKit
import CoreImage

struct RideShareLongCardData {
    let routeName: String
    let vehicleName: String?
    let dateText: String
    let distanceText: String
    let maxSpeedText: String
    let durationText: String
    let avgSpeedText: String
    let maxAltitudeText: String
    let accelerationText: String
    let avatarStyle: RiderAvatarStyle?
    let visuals: RideShareLongCardVisualData?

    init(
        routeName: String,
        vehicleName: String?,
        dateText: String,
        distanceText: String,
        maxSpeedText: String,
        durationText: String,
        avgSpeedText: String,
        maxAltitudeText: String,
        accelerationText: String,
        avatarStyle: RiderAvatarStyle? = nil,
        visuals: RideShareLongCardVisualData? = nil
    ) {
        self.routeName = routeName
        self.vehicleName = vehicleName
        self.dateText = dateText
        self.distanceText = distanceText
        self.maxSpeedText = maxSpeedText
        self.durationText = durationText
        self.avgSpeedText = avgSpeedText
        self.maxAltitudeText = maxAltitudeText
        self.accelerationText = accelerationText
        self.avatarStyle = avatarStyle
        self.visuals = visuals
    }
}

/// 分享长图用的真实轨迹可视化数据。
/// 柱状图来自每公里分段，环形图来自速度档时长占比，五维图由本次真实指标归一化得到。
struct RideShareLongCardVisualData {
    let segmentSpeedsKmh: [Double]
    let speedBandShares: [Double]
    let radarScores: [Double]
    let distanceKm: Double

    var hasSegments: Bool { segmentSpeedsKmh.count >= 2 }
    var hasSpeedBands: Bool { speedBandShares.contains { $0 > 0.001 } }
    var hasRadar: Bool { radarScores.count == 5 && radarScores.contains { $0 > 0.001 } }

    init?(
        splits: [RideSplit],
        speedProfile: RideSpeedProfile,
        distanceM: Int,
        durationS: Int,
        maxSpeedKmh: Double,
        avgSpeedKmh: Double
    ) {
        var splitSpeeds: [Double] = []
        var splitBandSeconds = [Double](repeating: 0, count: 4)
        for split in splits {
            guard split.distanceM >= 30, split.seconds > 0 else { continue }
            let speed = split.distanceM / Double(split.seconds) * 3.6
            guard speed.isFinite, speed > 0 else { continue }
            splitSpeeds.append(speed)
            splitBandSeconds[RideSpeedAnalyzer.bandIndex(for: speed)] += Double(split.seconds)
        }

        let profileSpeeds = speedProfile.samples
            .map(\.speedKmh)
            .filter { $0.isFinite && $0 > 0 }
        let segmentSource = splitSpeeds.count >= 2 ? splitSpeeds : profileSpeeds
        let segments = Self.downsample(segmentSource, maxCount: 24)

        let bandSource: [Double]
        if speedProfile.totalBandSeconds > 0, speedProfile.maxKmh > 0 {
            bandSource = speedProfile.bandSeconds
        } else if splitBandSeconds.reduce(0, +) > 0 {
            bandSource = splitBandSeconds
        } else if !profileSpeeds.isEmpty {
            var counts = [Double](repeating: 0, count: 4)
            for speed in profileSpeeds {
                counts[RideSpeedAnalyzer.bandIndex(for: speed)] += 1
            }
            bandSource = counts
        } else {
            bandSource = [0, 0, 0, 0]
        }
        let bandTotal = bandSource.reduce(0, +)
        let shares = bandTotal > 0 ? bandSource.map { $0 / bandTotal } : [0, 0, 0, 0]

        let resolvedMaxSpeed = maxSpeedKmh > 0
            ? maxSpeedKmh
            : (profileSpeeds.max() ?? splitSpeeds.max() ?? 0)
        let resolvedAvgSpeed = avgSpeedKmh > 0
            ? avgSpeedKmh
            : (speedProfile.averageKmh > 0 ? speedProfile.averageKmh : Self.average(segments))
        let resolvedDistanceKm = max(0, Double(distanceM)) / 1_000
        let rhythm = Self.rhythmScore(segmentSource)
        let radar = [
            Self.clamp(resolvedMaxSpeed / 60),
            Self.clamp(resolvedAvgSpeed / 40),
            Self.clamp(resolvedDistanceKm / 60),
            Self.clamp(Double(max(durationS, 0)) / 7_200),
            rhythm
        ]

        guard !segments.isEmpty || shares.contains(where: { $0 > 0 }) || radar.contains(where: { $0 > 0 }) else {
            return nil
        }

        self.segmentSpeedsKmh = segments
        self.speedBandShares = shares
        self.radarScores = radar
        self.distanceKm = resolvedDistanceKm
    }

    private static func downsample(_ values: [Double], maxCount: Int) -> [Double] {
        guard values.count > maxCount, maxCount > 0 else { return values }
        return (0..<maxCount).map { index in
            let lower = index * values.count / maxCount
            let upper = max(lower + 1, (index + 1) * values.count / maxCount)
            let slice = values[lower..<min(upper, values.count)]
            return slice.reduce(0, +) / Double(slice.count)
        }
    }

    private static func average(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    private static func rhythmScore(_ values: [Double]) -> Double {
        guard values.count >= 2 else { return 0 }
        let mean = average(values)
        guard mean > 0 else { return 0 }
        let variance = values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(values.count)
        let coefficient = sqrt(variance) / mean
        return min(max(1 - coefficient * 0.9, 0.15), 1)
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

enum RideShareLongCardFormat {
    static func date(_ iso: String?) -> String {
        guard let iso,
              let date = ISO8601DateFormatter.wellwayDate(from: iso) else { return "--" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    static func distanceKm(_ meters: Int?, hasTrack: Bool) -> String {
        guard hasTrack, let meters, meters > 0 else { return "--" }
        return String(format: "%.2f", Double(meters) / 1_000)
    }

    static func speed(_ value: Double?, hasTrack: Bool = true) -> String {
        guard hasTrack, let value, value > 0 else { return "--" }
        return String(format: "%.1f", value)
    }

    static func duration(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "--" }
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainder = seconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, remainder)
    }

    static func maxAltitude(_ value: Int?, hasTrack: Bool) -> String {
        guard hasTrack, let value, value > 0 else { return "--" }
        return String(format: "%.2f", Double(value))
    }
}

/// 骑行分享长图：与竞品保持同一套构图比例，使用 WellWay 黑白灰主题。
/// 顶部为全幅浅色标准地图与真实 GPS 轨迹，底部白色大圆角信息卡承载真实骑行数据。
struct RideShareLongCard: View {
    static let mapSize = CGSize(width: 540, height: 832)
    static let outputScale: CGFloat = 2.2334

    private static let cardRadius: CGFloat = 22
    private static let footerHeight: CGFloat = 135.7
    private static let baseCardHeight: CGFloat = 304
    private static let visualCardHeight: CGFloat = 654
    private static let contentInset: CGFloat = 30
    private static let contentWidth: CGFloat = 480

    private enum Palette {
        static let canvas = Color(red: 0xF7 / 255, green: 0xF7 / 255, blue: 0xF7 / 255)
        static let card = Color.white
        static let primary = Color(red: 0x11 / 255, green: 0x14 / 255, blue: 0x1D / 255)
        static let secondary = Color(red: 0x66 / 255, green: 0x66 / 255, blue: 0x6E / 255)
        static let tertiary = Color(red: 0x8A / 255, green: 0x8C / 255, blue: 0x94 / 255)
        static let panel = Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
        static let barTrack = Color(red: 0xE8 / 255, green: 0xE9 / 255, blue: 0xEC / 255)
        static let chartGrid = Color(red: 0xDD / 255, green: 0xDE / 255, blue: 0xE2 / 255)
        static let footer = Color(red: 0x22 / 255, green: 0x22 / 255, blue: 0x22 / 255)
        static let footerSecondary = Color(red: 0xA6 / 255, green: 0xA6 / 255, blue: 0xA6 / 255)
        static let hint = Color(red: 0x4C / 255, green: 0x52 / 255, blue: 0x53 / 255)
    }

    let data: RideShareLongCardData
    let mapImage: UIImage?
    let speedBubblePoint: CGPoint?
    let qrImage: UIImage?
    let hasTrack: Bool

    private var hasVisuals: Bool { data.visuals != nil }
    private var cardHeight: CGFloat { hasVisuals ? Self.visualCardHeight : Self.baseCardHeight }
    private var hintTop: CGFloat {
        Self.mapSize.height + cardHeight + 8.75
    }
    private var footerTop: CGFloat {
        hintTop + 22 + 8.55
    }
    private var canvasSize: CGSize {
        CGSize(width: Self.mapSize.width, height: footerTop + Self.footerHeight)
    }

    private var vehicleSubtitle: String {
        let name = data.vehicleName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "使用未记录车型骑行" : "使用 \(name) 车型骑行"
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Palette.canvas

            mapArea
                .frame(width: Self.mapSize.width, height: Self.mapSize.height)
                .clipped()

            infoCard
                .frame(width: Self.mapSize.width, height: cardHeight)
                .offset(x: 0, y: Self.mapSize.height)

            badge
                .frame(width: 69, height: 69)
                .position(x: 98, y: 849)

            hintRow
                .frame(width: Self.contentWidth, height: 22, alignment: .leading)
                .offset(x: Self.contentInset, y: hintTop)

            footer
                .frame(width: Self.mapSize.width, height: Self.footerHeight)
                .offset(x: 0, y: footerTop)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    @ViewBuilder
    private var mapArea: some View {
        ZStack(alignment: .topLeading) {
            if let mapImage {
                Image(uiImage: mapImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.mapSize.width, height: Self.mapSize.height)
                    .clipped()
            } else if hasTrack {
                Theme.lightField
            } else {
                ZStack {
                    Theme.lightField
                    VStack(spacing: 10) {
                        Image(systemName: "map")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(Theme.textTertiary)
                        Text("本次骑行未记录轨迹")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .offset(y: -36)
                }
            }

            if hasTrack, data.maxSpeedText != "--" {
                speedBubble
                    .position(speedBubblePoint ?? CGPoint(x: 270, y: 302))
            }
        }
        .frame(width: Self.mapSize.width, height: Self.mapSize.height)
        .clipped()
    }

    private var speedBubble: some View {
        HStack(alignment: .lastTextBaseline, spacing: 2) {
            Text(data.maxSpeedText)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("km/h")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(Color.white)
        .clipShape(Capsule())
        .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 3)
    }

    private var infoCard: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous)
                .fill(Palette.card)
                .shadow(color: Color.black.opacity(0.10), radius: 14, x: 0, y: 4)

            ZStack(alignment: .topLeading) {
                titleBlock
                    .frame(width: 220, height: 54, alignment: .topLeading)
                    .offset(x: Self.contentInset, y: 62.75)

                distanceBlock
                    .frame(width: 250, alignment: .trailing)
                    .offset(x: 260, y: 4.38)

                metricRow([
                    MetricItem(label: "极速", value: data.maxSpeedText, unit: "km/h"),
                    MetricItem(label: "骑行时长", value: data.durationText, unit: nil),
                    MetricItem(label: "平均速度", value: data.avgSpeedText, unit: "km/h")
                ], columnOffsets: [0, 164, 328])
                .offset(x: Self.contentInset, y: 118.9)

                metricRow([
                    MetricItem(label: "最高海拔", value: data.maxAltitudeText, unit: "m"),
                    MetricItem(label: "百公里加速", value: data.accelerationText, unit: nil)
                ], columnOffsets: [0, 164])
                .offset(x: Self.contentInset, y: 213.2)

                if let visuals = data.visuals {
                    visualBlocks(visuals)
                        .offset(x: Self.contentInset, y: 286)
                }
            }
            .frame(width: Self.mapSize.width, height: cardHeight, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous))
        }
        .frame(width: Self.mapSize.width, height: cardHeight)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3.45) {
            Text(data.routeName)
                .font(.system(size: 16.2, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .foregroundStyle(Palette.primary)

            Text(vehicleSubtitle)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
    }

    private var distanceBlock: some View {
        VStack(alignment: .trailing, spacing: -6.05) {
            HStack(alignment: .lastTextBaseline, spacing: 3.5) {
                Text(data.distanceText)
                    .font(.custom("BarlowCondensed-Bold", size: 68.1))
                    .foregroundStyle(Palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                    .tracking(0.45)
                Text("km")
                    .font(.system(size: 15.2, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .fixedSize()
                    .offset(y: -6.2)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)

            Text(data.dateText)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .tracking(0.27)
                .offset(x: 0.7)
        }
    }

    private struct MetricItem {
        let label: String
        let value: String
        let unit: String?
    }

    private func metricRow(_ items: [MetricItem], columnOffsets: [CGFloat]) -> some View {
        let totalWidth = Self.contentWidth
        let widths = columnOffsets.enumerated().map { index, offset in
            let next = index + 1 < columnOffsets.count ? columnOffsets[index + 1] : totalWidth
            return max(next - offset - 10, 80)
        }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                metricColumn(item)
                    .frame(width: widths[index], alignment: .leading)
                    .offset(x: columnOffsets[index])
            }
        }
        .frame(width: totalWidth, height: 66, alignment: .topLeading)
    }

    private func metricColumn(_ item: MetricItem) -> some View {
        VStack(alignment: .leading, spacing: 8.4) {
            Text(item.label)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            HStack(alignment: .lastTextBaseline, spacing: 5) {
                Text(item.value)
                    .font(.custom("BarlowCondensed-Bold", size: 30))
                    .foregroundStyle(Palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                    .tracking(item.value == "--" ? 4 : 0)
                    .offset(y: item.value == "--" ? -1.6 : 0)
                if let unit = item.unit, item.value != "--" {
                    Text(unit)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .offset(y: -1.65)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func visualBlocks(_ visuals: RideShareLongCardVisualData) -> some View {
        VStack(spacing: 12) {
            segmentSpeedPanel(visuals)

            HStack(spacing: 12) {
                speedSharePanel(visuals)
                    .frame(width: 234, height: 184)
                radarPanel(visuals)
                    .frame(width: 234, height: 184)
            }
        }
        .frame(width: Self.contentWidth, alignment: .topLeading)
    }

    private func segmentSpeedPanel(_ visuals: RideShareLongCardVisualData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("分段速度")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Palette.primary)
                Spacer(minLength: 8)
                Text("km/h")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Palette.tertiary)
            }

            Group {
                if visuals.hasSegments {
                    segmentBarChart(visuals.segmentSpeedsKmh)
                } else {
                    Text("暂无分段速度数据")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Palette.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 78)
            .padding(.top, 9)
            .padding(.bottom, 7)

            HStack {
                Text("0 km")
                Spacer(minLength: 8)
                Text(String(format: "%.1f km", visuals.distanceKm))
            }
            .font(.system(size: 10.2, weight: .medium))
            .foregroundStyle(Palette.tertiary)
            .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .frame(width: Self.contentWidth, height: 148, alignment: .topLeading)
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func segmentBarChart(_ values: [Double]) -> some View {
        GeometryReader { proxy in
            let chartHeight = proxy.size.height
            let slotWidth = proxy.size.width / CGFloat(max(values.count, 1))
            let barWidth = min(14, max(3.5, slotWidth * 0.62))
            let upperBound = max(values.max() ?? 1, 24)

            HStack(alignment: .bottom, spacing: 0) {
                ForEach(values.indices, id: \.self) { index in
                    let ratio = min(max(values[index] / upperBound, 0.08), 1)
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: barWidth / 2, style: .continuous)
                            .fill(Palette.barTrack)
                            .frame(width: barWidth, height: chartHeight)
                        RoundedRectangle(cornerRadius: barWidth / 2, style: .continuous)
                            .fill(Palette.primary)
                            .frame(width: barWidth, height: max(5, chartHeight * ratio))
                    }
                    .frame(width: slotWidth, height: chartHeight, alignment: .bottom)
                }
            }
            .frame(width: proxy.size.width, height: chartHeight, alignment: .bottom)
        }
    }

    private func speedSharePanel(_ visuals: RideShareLongCardVisualData) -> some View {
        let shares = (0..<4).map { index in
            visuals.speedBandShares.indices.contains(index)
                ? max(visuals.speedBandShares[index], 0)
                : 0
        }

        return VStack(alignment: .leading, spacing: 6) {
            Text("速度分布")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Palette.primary)

            HStack(alignment: .center, spacing: 10) {
                speedDonutChart(shares)
                    .frame(width: 90, height: 90)
                speedShareLegend(shares)
                    .frame(width: 90)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(width: 234, height: 184, alignment: .topLeading)
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func speedDonutChart(_ shares: [Double]) -> some View {
        let total = shares.reduce(0, +)
        let starts = donutSegmentStarts(shares)
        let dominantIndex = shares.indices.max { shares[$0] < shares[$1] } ?? 0
        let dominantShare = total > 0 ? shares[dominantIndex] / total : 0
        let centerValue = total > 0 ? "\(Int((dominantShare * 100).rounded()))%" : "--"
        let centerLabel = total > 0 ? Self.speedBandLabels[dominantIndex] : "无速度"

        return ZStack {
            Circle()
                .stroke(Palette.barTrack, style: StrokeStyle(lineWidth: 11))

            if total > 0 {
                ForEach(0..<4, id: \.self) { index in
                    let share = shares[index] / total
                    let start = starts[index]
                    let from = min(start + 0.004, 0.998)
                    let to = max(from, start + share - 0.004)
                    if share > 0.001, to > from {
                        Circle()
                            .trim(from: from, to: min(to, 0.998))
                            .stroke(
                                Self.speedBandColors[index],
                                style: StrokeStyle(lineWidth: 11, lineCap: .butt)
                            )
                            .rotationEffect(.degrees(-90))
                    }
                }
            }

            VStack(spacing: 0) {
                Text(centerValue)
                    .font(.custom("BarlowCondensed-Bold", size: 21))
                    .foregroundStyle(Palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                Text(centerLabel)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .padding(.horizontal, 12)
        }
    }

    private func speedShareLegend(_ shares: [Double]) -> some View {
        let total = shares.reduce(0, +)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 4) {
                    Circle()
                        .fill(Self.speedBandColors[index])
                        .frame(width: 6, height: 6)
                    Text(Self.speedBandLabels[index])
                        .font(.system(size: 10.2, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(total > 0 ? "\(Int((shares[index] / total * 100).rounded()))%" : "--")
                        .font(.system(size: 10.3, weight: .semibold))
                        .foregroundStyle(Palette.primary)
                        .monospacedDigit()
                }
            }
        }
    }

    private func donutSegmentStarts(_ shares: [Double]) -> [Double] {
        let total = max(shares.reduce(0, +), 0.0001)
        var starts = Array(repeating: 0.0, count: shares.count)
        var running = 0.0
        for index in shares.indices {
            starts[index] = running
            running += shares[index] / total
        }
        return starts
    }

    private func radarPanel(_ visuals: RideShareLongCardVisualData) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("骑行维度")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Palette.primary)

            if visuals.hasRadar {
                RideShareRadarChart(scores: visuals.radarScores)
            } else {
                Text("暂无维度数据")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Palette.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(width: 234, height: 184, alignment: .topLeading)
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private static let speedBandLabels = ["低速", "中低速", "中高速", "高速"]
    private static let speedBandColors: [Color] = [
        Color(red: 0x16 / 255, green: 0x18 / 255, blue: 0x1D / 255),
        Color(red: 0x5F / 255, green: 0x61 / 255, blue: 0x6A / 255),
        Color(red: 0xA1 / 255, green: 0xA3 / 255, blue: 0xAB / 255),
        Color(red: 0xD2 / 255, green: 0xD3 / 255, blue: 0xD8 / 255)
    ]

    private var badge: some View {
        ZStack {
            if let avatarStyle = data.avatarStyle {
                Circle()
                    .fill(Color.white)
                RiderPortraitView(style: avatarStyle, size: 65)
            } else {
                Circle()
                    .fill(Color.black)
                Image("BrandMarkLight")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.white)
                    .frame(width: 36, height: 34)
            }
        }
        .clipShape(Circle())
        .overlay {
            Circle().stroke(Color.black.opacity(0.06), lineWidth: 0.8)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 9, x: 0, y: 3)
    }

    private var hintRow: some View {
        HStack(spacing: 7.2) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 17.5, weight: .regular))
                .foregroundStyle(Palette.hint)
            Text("提示：骑行记录数据由本机生成，仅供参考！")
                .font(.system(size: 16.4, weight: .regular))
                .foregroundStyle(Palette.hint)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
    }

    private var footer: some View {
        ZStack(alignment: .topLeading) {
            Palette.footer

            qrTile
                .frame(width: 79, height: 79)
                .offset(x: 28.5, y: 29.0)

            VStack(alignment: .leading, spacing: 10.7) {
                Text("长按二维码，上 WellWay App")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .tracking(0.2)
                Text("查看全部骑行路线")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Palette.footerSecondary)
                    .lineLimit(1)
            }
            .frame(width: 300, alignment: .leading)
            .offset(x: 123, y: 39.95)

            brandBlock
                .frame(width: 79, height: 74)
                .offset(x: 432, y: 29.0)
        }
        .frame(width: Self.mapSize.width, height: Self.footerHeight)
    }

    private var qrTile: some View {
        ZStack {
            Color.white
            if let qrImage {
                Image(uiImage: qrImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 67, height: 67)
            } else {
                Image("BrandMark")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.black)
                    .frame(width: 34, height: 32)
            }
        }
    }

    private var brandBlock: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.white
                Image("Wordmark")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.black)
                    .frame(width: 62, height: 19)
            }
            .frame(width: 79, height: 59)

            ZStack {
                Color.black
                Text("记录每段路")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
            }
            .frame(width: 79, height: 15)
        }
    }

    private struct RideShareRadarChart: View {
        let scores: [Double]

        private static let axisTitles = ["极速", "均速", "里程", "时长", "节奏"]

        var body: some View {
            GeometryReader { proxy in
                let size = proxy.size
                let center = CGPoint(x: size.width / 2, y: size.height / 2 + 4)
                let radius = min(size.width * 0.36, size.height * 0.335)
                let values = (0..<5).map { index in
                    scores.indices.contains(index) ? min(max(scores[index], 0), 1) : 0
                }

                ZStack {
                    Canvas { context, _ in
                        func point(index: Int, scale: CGFloat) -> CGPoint {
                            let angle = -CGFloat.pi / 2 + CGFloat(index) * 2 * .pi / 5
                            return CGPoint(
                                x: center.x + cos(angle) * radius * scale,
                                y: center.y + sin(angle) * radius * scale
                            )
                        }

                        func polygon(scale: CGFloat) -> Path {
                            var path = Path()
                            for index in 0..<5 {
                                let vertex = point(index: index, scale: scale)
                                if index == 0 {
                                    path.move(to: vertex)
                                } else {
                                    path.addLine(to: vertex)
                                }
                            }
                            path.closeSubpath()
                            return path
                        }

                        for scale in [CGFloat(0.33), 0.66, 1.0] {
                            context.stroke(
                                polygon(scale: scale),
                                with: .color(Palette.chartGrid),
                                style: StrokeStyle(lineWidth: scale == 1 ? 1 : 0.75, lineJoin: .round)
                            )
                        }

                        for index in 0..<5 {
                            var axis = Path()
                            axis.move(to: center)
                            axis.addLine(to: point(index: index, scale: 1))
                            context.stroke(axis, with: .color(Palette.chartGrid), lineWidth: 0.75)
                        }

                        var dataPath = Path()
                        for index in 0..<5 {
                            let vertex = point(index: index, scale: CGFloat(max(values[index], 0.06)))
                            if index == 0 {
                                dataPath.move(to: vertex)
                            } else {
                                dataPath.addLine(to: vertex)
                            }
                        }
                        dataPath.closeSubpath()

                        context.fill(dataPath, with: .color(Palette.primary.opacity(0.14)))
                        context.stroke(
                            dataPath,
                            with: .color(Palette.primary),
                            style: StrokeStyle(lineWidth: 1.8, lineJoin: .round)
                        )

                        for index in 0..<5 {
                            let vertex = point(index: index, scale: CGFloat(max(values[index], 0.06)))
                            let dot = Path(ellipseIn: CGRect(
                                x: vertex.x - 2.1,
                                y: vertex.y - 2.1,
                                width: 4.2,
                                height: 4.2
                            ))
                            context.fill(dot, with: .color(Palette.primary))
                        }
                    }

                    ForEach(Array(Self.axisTitles.enumerated()), id: \.offset) { index, title in
                        let angle = -CGFloat.pi / 2 + CGFloat(index) * 2 * .pi / 5
                        let distance = radius + 12
                        Text(title)
                            .font(.system(size: 10.2, weight: .medium))
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                            .position(
                                x: center.x + cos(angle) * distance,
                                y: center.y + sin(angle) * distance
                            )
                    }
                }
            }
        }
    }
}

@MainActor
enum RideShareLongCardRenderer {
    static let shareURL = "https://yangzheng888666.github.io/WELLWAY01/"

    static func image(
        data: RideShareLongCardData,
        coordinates: [CLLocationCoordinate2D]
    ) async -> UIImage? {
        let hasTrack = coordinates.count >= 2
        var mapImage: UIImage?
        var bubblePoint: CGPoint?
        if hasTrack {
            let mapCoordinates = GeoCoordinate.mapCoordinates(forWGS84: coordinates)
            let mapLayer = WellwayMapLayer(
                rawValue: UserDefaults.standard.string(forKey: WellwayMapLayer.storageKey) ?? ""
            ) ?? .standard
            mapImage = await RideMapSnapshot.trackImage(
                coordinates: mapCoordinates,
                size: RideShareLongCard.mapSize,
                layer: mapLayer
            )
            if mapImage == nil { return nil }

            let region = RideMapSnapshot.region(
                for: mapCoordinates,
                size: RideShareLongCard.mapSize
            )
            let anchor = mapCoordinates[mapCoordinates.count * 2 / 5]
            let projected = RideMapSnapshot.projectedPoint(
                for: anchor,
                in: region,
                size: RideShareLongCard.mapSize
            )
            bubblePoint = CGPoint(
                x: min(max(projected.x, 88), RideShareLongCard.mapSize.width - 88),
                y: min(max(projected.y - 30, 72), RideShareLongCard.mapSize.height - 126)
            )
        }

        let card = RideShareLongCard(
            data: data,
            mapImage: mapImage,
            speedBubblePoint: bubblePoint,
            qrImage: qrCodeImage(from: shareURL),
            hasTrack: hasTrack
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = RideShareLongCard.outputScale
        renderer.isOpaque = true
        return renderer.uiImage
    }

    private static func qrCodeImage(from string: String) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

enum RideMapSnapshot {
    static func trackImage(
        coordinates: [CLLocationCoordinate2D],
        size: CGSize,
        layer: WellwayMapLayer = .standard
    ) async -> UIImage? {
        guard coordinates.count >= 2 else { return nil }

        let options = MKMapSnapshotter.Options()
        options.preferredConfiguration = layer.mapConfiguration
        options.traitCollection = UITraitCollection(userInterfaceStyle: layer.interfaceStyle)
        options.size = size
        options.scale = 2
        options.showsBuildings = false
        options.pointOfInterestFilter = .excludingAll
        options.region = region(for: coordinates, size: size)

        let snapshotter = MKMapSnapshotter(options: options)
        let snapshot: MKMapSnapshotter.Snapshot? = await withCheckedContinuation { continuation in
            snapshotter.start(with: .global(qos: .userInitiated)) { snapshot, _ in
                continuation.resume(returning: snapshot)
            }
        }
        guard let snapshot else { return nil }

        let image = snapshot.image
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(image.scale, 2)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)

        return renderer.image { context in
            image.draw(in: CGRect(origin: .zero, size: image.size))

            let points = coordinates.map { snapshot.point(for: $0) }
            guard let first = points.first, let last = points.last else { return }

            let path = UIBezierPath()
            path.move(to: first)
            for point in points.dropFirst() {
                path.addLine(to: point)
            }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round

            let cg = context.cgContext
            let ink = UIColor(red: 0x0F / 255, green: 0x11 / 255, blue: 0x15 / 255, alpha: 1)
            let routeHalo = layer.usesLightBasemap
                ? UIColor.white
                : UIColor.black.withAlphaComponent(0.72)
            let routeCore = layer.usesLightBasemap ? ink : UIColor.white

            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 7, color: UIColor.black.withAlphaComponent(0.22).cgColor)
            cg.setStrokeColor(routeHalo.cgColor)
            cg.setLineWidth(10)
            cg.addPath(path.cgPath)
            cg.strokePath()
            cg.restoreGState()

            cg.setStrokeColor(routeCore.cgColor)
            cg.setLineWidth(5)
            cg.addPath(path.cgPath)
            cg.strokePath()

            drawStartMarker(at: first, ink: ink, in: cg)
            drawDestinationPin(at: last, ink: ink, in: cg)
        }
    }

    private static func drawStartMarker(at point: CGPoint, ink: UIColor, in context: CGContext) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor.black.withAlphaComponent(0.28).cgColor)
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18))
        context.restoreGState()

        context.setFillColor(ink.cgColor)
        context.fillEllipse(in: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
    }

    private static func drawDestinationPin(at point: CGPoint, ink: UIColor, in context: CGContext) {
        let center = CGPoint(x: point.x, y: point.y - 20)

        func pinPath(radius: CGFloat, tipY: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            path.move(to: CGPoint(x: center.x - radius * 0.64, y: center.y + radius * 0.72))
            path.addLine(to: CGPoint(x: center.x, y: tipY))
            path.addLine(to: CGPoint(x: center.x + radius * 0.64, y: center.y + radius * 0.72))
            path.closeSubpath()
            return path
        }

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 3), blur: 8, color: UIColor.black.withAlphaComponent(0.30).cgColor)
        context.addPath(pinPath(radius: 15, tipY: point.y + 1))
        context.setFillColor(UIColor.white.cgColor)
        context.fillPath()
        context.restoreGState()

        context.addPath(pinPath(radius: 11.5, tipY: point.y - 3))
        context.setFillColor(ink.cgColor)
        context.fillPath()

        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8))
    }

    static func region(
        for coordinates: [CLLocationCoordinate2D],
        size: CGSize
    ) -> MKCoordinateRegion {
        let lats = coordinates.map(\.latitude)
        let lngs = coordinates.map(\.longitude)
        let minLat = lats.min() ?? 0
        let maxLat = lats.max() ?? 0
        let minLng = lngs.min() ?? 0
        let maxLng = lngs.max() ?? 0
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLng + maxLng) / 2
        )

        let latitude = center.latitude * .pi / 180
        let aspect = max(size.width / max(size.height, 1), 0.2)
        let longitudePerLatitude = aspect / max(cos(latitude), 0.35)

        var latitudeDelta = max((maxLat - minLat) * 1.6, 0.002)
        var longitudeDelta = max((maxLng - minLng) * 1.6, 0.002)

        if longitudeDelta / longitudePerLatitude > latitudeDelta {
            latitudeDelta = longitudeDelta / longitudePerLatitude
        } else {
            longitudeDelta = latitudeDelta * longitudePerLatitude
        }

        let minimumLatitudeDelta: Double = 0.011
        if latitudeDelta < minimumLatitudeDelta {
            latitudeDelta = minimumLatitudeDelta
            longitudeDelta = max(longitudeDelta, latitudeDelta * longitudePerLatitude)
        }

        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta)
        )
    }

    static func projectedPoint(
        for coordinate: CLLocationCoordinate2D,
        in region: MKCoordinateRegion,
        size: CGSize
    ) -> CGPoint {
        let northWest = CLLocationCoordinate2D(
            latitude: region.center.latitude + region.span.latitudeDelta / 2,
            longitude: region.center.longitude - region.span.longitudeDelta / 2
        )
        let southEast = CLLocationCoordinate2D(
            latitude: region.center.latitude - region.span.latitudeDelta / 2,
            longitude: region.center.longitude + region.span.longitudeDelta / 2
        )
        let nw = MKMapPoint(northWest)
        let se = MKMapPoint(southEast)
        let point = MKMapPoint(coordinate)
        let dx = max(se.x - nw.x, 1)
        let dy = max(se.y - nw.y, 1)
        return CGPoint(
            x: (point.x - nw.x) / dx * size.width,
            y: (point.y - nw.y) / dy * size.height
        )
    }
}
