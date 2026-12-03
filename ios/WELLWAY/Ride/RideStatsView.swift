import SwiftUI

/// 骑行统计：本周 / 本月，仅使用已完成的真实骑行记录。
/// 没有轨迹的记录仍计入次数与时长，但不虚报里程、爬升和均速。
struct RideStatsView: View {
    let store: RecordsStore
    @State private var range: StatsRange

    init(store: RecordsStore) {
        self.store = store
        let startsOnWeek = LaunchArguments.all.contains("-statsweek")
        _range = State(initialValue: startsOnWeek ? .week : .month)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.firstWeekday = 2
        return calendar
    }

    var body: some View {
        VStack(spacing: 0) {
            DesignPageHeader(title: "骑行统计")
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    DesignSegmentedControl(
                        options: StatsRange.allCases.map(\.title),
                        selection: rangeSelection
                    )

                    let period = makePeriod(range)
                    let summary = makeSummary(store.records, in: period.interval)
                    let previous = makeSummary(store.records, in: period.previous)

                    if summary.count == 0 {
                        DesignEmptyState(
                            icon: "chart.bar",
                            title: "\(range.title)还没有骑行",
                            message: "完成一次骑行后，这里会出现里程、时长和爬升统计"
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.top, 84)
                    } else {
                        hero(summary: summary, previous: previous)
                        overviewCard
                        if summary.trackedCount > 0 {
                            highlightsBand(summary: summary)
                        }
                        if summary.stoppedS > 0 {
                            RideTimeBreakdownBand(
                                movingS: summary.movingS,
                                congestionS: summary.congestionS,
                                restS: summary.restS,
                                title: "\(range.title)节奏"
                            )
                        }
                        distanceChart(summary: summary)
                        if recentTrendSamples.count >= 2 {
                            RideTrendBand(
                                title: "最近骑行",
                                unit: "km",
                                samples: recentTrendSamples
                            )
                        }
                        if summary.elevationM > 0 {
                            elevationChart(summary: summary)
                        }
                        if summary.hazardTotal > 0 || summary.nightDistanceM >= 100 {
                            RideSafetyBand(
                                items: [
                                    RideSafetyBand.Item(label: "弯道", value: summary.curveCount),
                                    RideSafetyBand.Item(label: "U 弯", value: summary.uTurnCount),
                                    RideSafetyBand.Item(label: "急加速", value: summary.hardAccelCount),
                                    RideSafetyBand.Item(label: "急刹车", value: summary.hardBrakeCount)
                                ],
                                nightDistanceM: summary.nightDistanceM,
                                title: "\(range.title)安全与路况"
                            )
                        }
                        if summary.count >= 2 {
                            TimeOfDayBand(rides: summary.rides)
                            SpeedZoneBand(rides: summary.rides)
                        }

                        if summary.missingTrackCount > 0 {
                            Text("另有 \(summary.missingTrackCount) 次骑行未记录轨迹，里程、爬升与均速按已记录部分统计。")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text("统计仅包含已完成的骑行记录，数据来自每次骑行的真实定位。")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .refreshable { await store.load() }
        }
        .background(Color.white)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .hidesAppTabBar()
    }

    private var rangeSelection: Binding<String> {
        Binding(
            get: { range.title },
            set: { range = StatsRange(title: $0) ?? .month }
        )
    }

    // MARK: - 里程主数据

    private func hero(summary: PeriodSummary, previous: PeriodSummary) -> some View {
        let missingDistance = summary.trackedCount == 0
        let totalDays = max(summary.buckets.count, 1)
        let activeDays = min(summary.activeDays, totalDays)
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text("\(range.title)里程")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(missingDistance ? "未记录" : String(format: "%.1f", summary.distanceKm))
                        .font(NumericType.display(missingDistance ? 22 : 40, bold: !missingDistance))
                        .foregroundStyle(missingDistance ? Theme.textSecondary : Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if !missingDistance {
                        Text("km")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Text("\(summary.count) 次  \(RideDurationText.words(seconds: summary.durationS))")
                    .font(NumericType.display(12))
                    .foregroundStyle(Theme.textSecondary)

                Text(comparisonText(previous: previous))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            RideRingGauge(
                progress: Double(activeDays) / Double(totalDays),
                value: "\(activeDays)/\(totalDays)",
                caption: "骑行天数",
                size: 94,
                lineWidth: 9,
                accessibilityText: "\(range.title)共 \(totalDays) 天，其中 \(activeDays) 天有骑行"
            )
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .wellwayBandCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(range.title)里程，"
                + (missingDistance
                    ? "未记录轨迹"
                    : "\(String(format: "%.1f", summary.distanceKm)) 公里")
                + "，共 \(summary.count) 次，骑行 \(activeDays) 天，\(comparisonText(previous: previous))"
        )
    }

    /// 个人总览：跨本周/本月，用累计数据回答「我一共骑了多少」。
    private var overviewCard: some View {
        let completed = store.records.filter(\.isCompleted)
        let tracked = completed.filter(\.hasRecordedTrack)
        let totalKm = tracked.reduce(0.0) { $0 + Double(max(0, $1.distanceM)) / 1_000 }
        let totalDuration = completed.reduce(0) { $0 + max(0, $1.durationS) }
        let totalElevation = tracked.reduce(0) { $0 + max(0, $1.elevationGainM) }
        return RideMetricBand(
            title: "全部骑行",
            items: [
                .init(
                    value: String(format: "%.0f", totalKm),
                    unit: "km",
                    label: "累计里程",
                    spoken: "累计里程 \(String(format: "%.0f", totalKm)) 公里"
                ),
                .init(
                    value: RideDurationText.elapsed(seconds: totalDuration),
                    unit: nil,
                    label: "总时长",
                    spoken: "总时长 \(RideDurationText.spoken(seconds: totalDuration))"
                ),
                .init(
                    value: "\(totalElevation)",
                    unit: "m",
                    label: "累计爬升",
                    spoken: "累计爬升 \(totalElevation) 米"
                ),
                .init(
                    value: "\(completed.count)",
                    unit: "次",
                    label: "骑行次数",
                    spoken: "共 \(completed.count) 次骑行"
                )
            ]
        )
    }

    private func comparisonText(previous: PeriodSummary) -> String {
        let noun = range == .week ? "上周" : "上月"
        if previous.count == 0 { return "\(noun)没有骑行" }
        if previous.trackedCount == 0 { return "\(noun) \(previous.count) 次，未记录轨迹" }
        return "\(noun) \(previous.count) 次  \(String(format: "%.1f", previous.distanceKm)) km"
    }

    // MARK: - 图表

    /// 最近 8 次有轨迹的骑行，按时间正序；不足两次不画趋势。
    private var recentTrendSamples: [RideTrendBand.Sample] {
        let completed = store.records.filter { $0.isCompleted && $0.hasRecordedTrack }
        let recent = Array(completed.prefix(8).reversed())
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M/d"
        return recent.compactMap { record in
            guard let date = ISO8601DateFormatter.wellwayDate(from: record.startedAt) else { return nil }
            return RideTrendBand.Sample(
                label: formatter.string(from: date),
                value: Double(max(0, record.distanceM)) / 1_000
            )
        }
    }

    private func distanceChart(summary: PeriodSummary) -> some View {
        let items = summary.buckets.map { bucket in
            RideBarBand.Item(label: bucket.label, value: bucket.distanceKm)
        }
        let average = summary.buckets.isEmpty
            ? 0
            : summary.distanceKm / Double(summary.buckets.count)
        return RideBarBand(
            title: "每日里程",
            unit: "km",
            items: items,
            average: average,
            highlightIndex: todayBucketIndex(summary.buckets),
            format: "%.1f"
        )
    }

    private func elevationChart(summary: PeriodSummary) -> some View {
        let items = summary.buckets.map { bucket in
            RideBarBand.Item(label: bucket.label, value: bucket.elevationM)
        }
        let average = summary.buckets.isEmpty
            ? 0
            : Double(summary.elevationM) / Double(summary.buckets.count)
        return RideBarBand(
            title: "每日爬升",
            unit: "m",
            items: items,
            average: average,
            highlightIndex: todayBucketIndex(summary.buckets),
            format: "%.0f"
        )
    }

    private func todayBucketIndex(_ buckets: [DayBucket]) -> Int? {
        buckets.firstIndex { calendar.isDateInToday($0.date) }
    }

    /// 摩托车骑行没有「卡路里/减碳」这种口径，换成全部来自真实记录的「本期之最」。
    private func highlightsBand(summary: PeriodSummary) -> some View {
        let hasSpeed = summary.fastestRideKmh > 0
        return RideMetricBand(
            title: "本期之最",
            items: [
                .init(
                    value: String(format: "%.1f", summary.longestRideKm),
                    unit: "km",
                    label: "最远单次",
                    spoken: "最远单次 \(String(format: "%.1f", summary.longestRideKm)) 公里"
                ),
                .init(
                    value: RideDurationText.elapsed(seconds: summary.longestDurationS),
                    unit: nil,
                    label: "最长单次",
                    spoken: "最长单次 \(RideDurationText.spoken(seconds: summary.longestDurationS))"
                ),
                .init(
                    value: hasSpeed ? String(format: "%.1f", summary.fastestRideKmh) : "—",
                    unit: hasSpeed ? "km/h" : nil,
                    label: "最快均速",
                    spoken: hasSpeed
                        ? "最快单次均速 \(String(format: "%.1f", summary.fastestRideKmh)) 公里每小时"
                        : "最快均速暂无数据"
                )
            ]
        )
    }

    // MARK: - 周期与汇总

    private func makePeriod(_ range: StatsRange) -> StatsPeriod {
        let now = Date()
        let component: Calendar.Component = range == .week ? .weekOfYear : .month
        let interval = calendar.dateInterval(of: component, for: now)
            ?? DateInterval(start: now, duration: 0)
        let previousInterval: DateInterval
        if range == .week {
            let previousStart = calendar.date(byAdding: .day, value: -7, to: interval.start) ?? interval.start
            previousInterval = DateInterval(start: previousStart, end: interval.start)
        } else {
            // 本月起点往前一秒即落在上个月，再取上个月的完整区间。
            previousInterval = calendar.dateInterval(of: .month, for: interval.start.addingTimeInterval(-1))
                ?? DateInterval(start: interval.start, end: interval.start)
        }
        return StatsPeriod(interval: interval, previous: previousInterval)
    }

    private func makeSummary(_ records: [RideRecord], in interval: DateInterval) -> PeriodSummary {
        let rides = records.filter { record in
            guard record.isCompleted,
                  let date = ISO8601DateFormatter.wellwayDate(from: record.startedAt) else { return false }
            return date >= interval.start && date < interval.end
        }
        let tracked = rides.filter(\.hasRecordedTrack)
        let distanceM = tracked.reduce(0) { $0 + max(0, $1.distanceM) }
        let durationS = rides.reduce(0) { $0 + max(0, $1.durationS) }
        let elevationM = tracked.reduce(0) { $0 + max(0, $1.elevationGainM) }
        let longestRideKm = tracked.map { Double(max(0, $0.distanceM)) / 1_000 }.max() ?? 0
        let longestDurationS = rides.map { max(0, $0.durationS) }.max() ?? 0
        let averageRideKm = tracked.isEmpty ? 0 : Double(distanceM) / 1_000 / Double(tracked.count)
        let movingS = rides.reduce(0) { total, ride in
            total + max(0, ride.movingS ?? max(ride.durationS - (ride.stoppedS ?? 0), 0))
        }
        let stoppedS = rides.reduce(0) { $0 + max(0, $1.stoppedS ?? 0) }
        let congestionS = rides.reduce(0) { $0 + max(0, $1.congestionS ?? 0) }
        let restS = rides.reduce(0) { $0 + max(0, $1.restS ?? 0) }
        let nightDistanceM = tracked.reduce(0) { $0 + max(0, $1.nightDistanceM ?? 0) }
        let curveCount = rides.reduce(0) { $0 + max(0, $1.curveCount ?? 0) }
        let uTurnCount = rides.reduce(0) { $0 + max(0, $1.uTurnCount ?? 0) }
        let hardAccelCount = rides.reduce(0) { $0 + max(0, $1.hardAccelCount ?? 0) }
        let hardBrakeCount = rides.reduce(0) { $0 + max(0, $1.hardBrakeCount ?? 0) }
        let activeDays = Set(rides.compactMap { record -> Date? in
            guard let date = ISO8601DateFormatter.wellwayDate(from: record.startedAt) else { return nil }
            return calendar.startOfDay(for: date)
        }).count

        let samples = tracked.compactMap { record -> (speed: Double, seconds: Double)? in
            guard record.durationS > 0 else { return nil }
            // 早期记录可能没写均速，用里程/时长补一个按时间加权的样本，
            // 否则整段均速会被少数带均速的记录拉偏。
            let speed = record.avgSpeedKmh
                ?? (record.distanceM > 0
                    ? Double(record.distanceM) / Double(record.durationS) * 3.6
                    : nil)
            guard let speed, speed > 0 else { return nil }
            return (speed, Double(record.durationS))
        }
        let sampleSeconds = samples.reduce(0) { $0 + $1.seconds }
        let fastestRideKmh = samples.map(\.speed).max() ?? 0
        let averageSpeedKmh: Double?
        if sampleSeconds > 0 {
            averageSpeedKmh = samples.reduce(0) { $0 + $1.speed * $1.seconds } / sampleSeconds
        } else {
            let trackedSeconds = tracked.reduce(0) { $0 + max(0, $1.durationS) }
            averageSpeedKmh = trackedSeconds > 0
                ? Double(distanceM) / Double(trackedSeconds) * 3.6
                : nil
        }

        return PeriodSummary(
            count: rides.count,
            trackedCount: tracked.count,
            missingTrackCount: rides.count - tracked.count,
            distanceKm: Double(distanceM) / 1_000,
            durationS: durationS,
            elevationM: elevationM,
            movingS: movingS,
            stoppedS: stoppedS,
            congestionS: congestionS,
            restS: restS,
            nightDistanceM: nightDistanceM,
            curveCount: curveCount,
            uTurnCount: uTurnCount,
            hardAccelCount: hardAccelCount,
            hardBrakeCount: hardBrakeCount,
            averageSpeedKmh: averageSpeedKmh,
            longestRideKm: longestRideKm,
            longestDurationS: longestDurationS,
            fastestRideKmh: fastestRideKmh,
            averageRideKm: averageRideKm,
            activeDays: activeDays,
            rides: rides,
            buckets: makeBuckets(tracked, in: interval)
        )
    }

    private func makeBuckets(_ tracked: [RideRecord], in interval: DateInterval) -> [DayBucket] {
        let dayCount = max(1, calendar.dateComponents(
            [.day],
            from: interval.start,
            to: interval.end
        ).day ?? 7)
        let weekdayNames = ["日", "一", "二", "三", "四", "五", "六"]

        return (0..<dayCount).map { index in
            let dayStart = calendar.date(byAdding: .day, value: index, to: interval.start) ?? interval.start
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            let totals = tracked.reduce(into: (km: 0.0, elevation: 0.0)) { total, record in
                guard let date = ISO8601DateFormatter.wellwayDate(from: record.startedAt),
                      date >= dayStart, date < dayEnd else { return }
                total.km += Double(max(0, record.distanceM)) / 1_000
                total.elevation += Double(max(0, record.elevationGainM))
            }
            let day = calendar.component(.day, from: dayStart)
            let weekday = calendar.component(.weekday, from: dayStart)
            let label: String
            if dayCount <= 7 {
                label = weekdayNames[max(0, min(6, weekday - 1))]
            } else if day == 1 || (day - 1) % 7 == 0 {
                label = "\(day)"
            } else {
                label = ""
            }
            return DayBucket(
                date: dayStart,
                label: label,
                distanceKm: totals.km,
                elevationM: totals.elevation
            )
        }
    }
}

private enum StatsRange: String, CaseIterable {
    case week
    case month

    var title: String {
        switch self {
        case .week: "本周"
        case .month: "本月"
        }
    }

    init?(title: String) {
        guard let value = Self.allCases.first(where: { $0.title == title }) else { return nil }
        self = value
    }
}

private struct StatsPeriod {
    let interval: DateInterval
    let previous: DateInterval
}

private struct PeriodSummary {
    let count: Int
    let trackedCount: Int
    let missingTrackCount: Int
    let distanceKm: Double
    let durationS: Int
    let elevationM: Int
    let movingS: Int
    let stoppedS: Int
    let congestionS: Int
    let restS: Int
    let nightDistanceM: Int
    let curveCount: Int
    let uTurnCount: Int
    let hardAccelCount: Int
    let hardBrakeCount: Int
    let averageSpeedKmh: Double?
    let longestRideKm: Double
    let longestDurationS: Int
    let fastestRideKmh: Double
    let averageRideKm: Double
    let activeDays: Int
    let rides: [RideRecord]
    let buckets: [DayBucket]

    var hazardTotal: Int {
        curveCount + uTurnCount + hardAccelCount + hardBrakeCount
    }
}

private struct DayBucket: Identifiable {
    let date: Date
    let label: String
    let distanceKm: Double
    let elevationM: Double

    var id: Date { date }
}

/// 出发时段占比：用环形图代替一串「早晨几次、晚上几次」。
private struct TimeOfDayBand: View {
    let rides: [RideRecord]

    private var counted: [(label: String, count: Int, color: Color)] {
        var morning = 0
        var forenoon = 0
        var afternoon = 0
        var night = 0
        for record in rides {
            guard let date = ISO8601DateFormatter.wellwayDate(from: record.startedAt) else { continue }
            let hour = Calendar.current.component(.hour, from: date)
            switch hour {
            case 5..<9: morning += 1
            case 9..<12: forenoon += 1
            case 12..<18: afternoon += 1
            default: night += 1
            }
        }
        return [
            ("清晨 5–9", morning, Theme.textPrimary),
            ("上午 9–12", forenoon, Theme.textSecondary.opacity(0.62)),
            ("午后 12–18", afternoon, Theme.textSecondary.opacity(0.40)),
            ("夜间", night, Theme.textSecondary.opacity(0.22))
        ]
    }

    var body: some View {
        let data = counted
        RideDonutBand(
            title: "出行时段",
            subtitle: "按出发时间",
            centerValue: "\(rides.count)",
            centerCaption: "次骑行",
            segments: data.filter { $0.count > 0 }.map { item in
                RideShareSegment(key: item.label, label: item.label, value: Double(item.count), color: item.color)
            }
        )
    }
}

/// 每次骑行的均速落在什么区间：横条比分四行文字更直观。
private struct SpeedZoneBand: View {
    let rides: [RideRecord]

    private var speeds: [Double] {
        rides.compactMap { record in
            if let speed = record.avgSpeedKmh, speed > 0 { return speed }
            guard record.distanceM > 0, record.durationS > 0 else { return nil }
            return Double(record.distanceM) / Double(record.durationS) * 3.6
        }
    }

    var body: some View {
        let values = speeds
        if values.count >= 2 {
            RideDistributionBand(
                title: "速度区间",
                subtitle: "按每次均速",
                segments: zones(values)
            )
        }
    }

    private func zones(_ values: [Double]) -> [RideShareSegment] {
        var slow = 0
        var steady = 0
        var fast = 0
        var flying = 0
        for speed in values {
            switch speed {
            case ..<12: slow += 1
            case 12..<18: steady += 1
            case 18..<24: fast += 1
            default: flying += 1
            }
        }
        return [
            RideShareSegment(key: "slow", label: "12 以下", value: Double(slow), color: Theme.textSecondary.opacity(0.22)),
            RideShareSegment(key: "steady", label: "12–18", value: Double(steady), color: Theme.textSecondary.opacity(0.40)),
            RideShareSegment(key: "fast", label: "18–24", value: Double(fast), color: Theme.textSecondary.opacity(0.62)),
            RideShareSegment(key: "flying", label: "24 以上", value: Double(flying), color: Theme.textPrimary)
        ].filter { $0.value > 0 }
    }
}
