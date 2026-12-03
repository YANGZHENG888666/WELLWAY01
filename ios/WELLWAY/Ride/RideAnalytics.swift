import CoreLocation
import Foundation

/// 一次骑行结束后的细分统计。
///
/// 全部由轨迹样本推导，不依赖额外传感器：
/// 静止判定按规格的「3 秒窗口、1.5 km/h 以下持续 5 秒」，
/// 180 秒以内记拥堵等待，超过则记休息。
struct RideAnalysis: Codable, Hashable {
    var movingS: Int = 0
    var stoppedS: Int = 0
    var restS: Int = 0
    var congestionS: Int = 0
    var stopCount: Int = 0
    var ascentM: Int = 0
    var descentM: Int = 0
    var maxAltitudeM: Int? = nil
    var minAltitudeM: Int? = nil
    var maxSlopePct: Double = 0
    var nightDistanceM: Int = 0
    var curveCount: Int = 0
    var uTurnCount: Int = 0
    var hardAccelCount: Int = 0
    var hardBrakeCount: Int = 0
    var overspeedS: Int = 0
    var overspeedCount: Int = 0

    var hasAltitude: Bool { maxAltitudeM != nil && minAltitudeM != nil }

    /// 停留里有多少是可解释的「等灯/堵车」，用于展示而不是判断对错。
    var isStopRich: Bool { stoppedS >= 60 }

    static let empty = RideAnalysis()
}

enum RideAnalyzer {
    /// 与产品规格一致：静止窗口、休息分界、超速参考值。
    private static let idleSpeedKmh = 1.5
    private static let idleMinSeconds = 5.0
    private static let restThresholdS = 180.0
    private static let curveMinDegrees = 45.0
    private static let uTurnDegrees = 150.0
    private static let hardAccelMps2 = 2.5
    private static let hardBrakeMps2 = 3.0
    private static let overspeedKmh = 80.0

    static func analyze(
        samples: [RideTrackSample],
        durationS: Int,
        manualPauseS: Int = 0
    ) -> RideAnalysis {
        let sorted = samples.sorted { $0.recordedAt < $1.recordedAt }
        guard sorted.count >= 2 else {
            var empty = RideAnalysis()
            empty.movingS = max(durationS - manualPauseS, 0)
            empty.stoppedS = manualPauseS
            empty.restS = manualPauseS
            return empty
        }

        var result = RideAnalysis()
        var intervals: [Interval] = []
        intervals.reserveCapacity(sorted.count - 1)

        for (previous, current) in zip(sorted, sorted.dropFirst()) {
            let dt = current.recordedAt.timeIntervalSince(previous.recordedAt)
            guard dt.isFinite, dt > 0, dt <= 30 else { continue }
            let from = CLLocation(latitude: previous.lat, longitude: previous.lng)
            let to = CLLocation(latitude: current.lat, longitude: current.lng)
            let distance = from.distance(from: to)
            guard distance.isFinite, distance >= 0, distance <= 300 else { continue }
            let gpsSpeed = min(max((distance / dt) * 3.6, 0), 300)
            let reported = [previous.speedKmh, current.speedKmh]
                .filter { $0.isFinite && $0 >= 0 }
                .map { min(max($0, 0), 300) }
            let speed = reported.isEmpty ? gpsSpeed : max(gpsSpeed, reported.max() ?? 0)
            intervals.append(Interval(
                dt: dt,
                distanceM: distance,
                speedKmh: speed,
                startAltitude: validAltitude(previous.altitude),
                endAltitude: validAltitude(current.altitude),
                date: current.recordedAt,
                coordinate: to.coordinate,
                heading: heading(previous: previous, current: current)
            ))
        }

        guard !intervals.isEmpty else {
            var empty = RideAnalysis()
            empty.movingS = max(durationS - manualPauseS, 0)
            empty.stoppedS = manualPauseS
            empty.restS = manualPauseS
            return empty
        }

        // 1) 静止事件：先按 5 秒最短持续做形态学过滤，避免单点 GPS 抖动切碎一段静止。
        var idleFlags = intervals.map { $0.speedKmh < idleSpeedKmh }
        var index = 0
        while index < idleFlags.count {
            guard idleFlags[index] else { index += 1; continue }
            var end = index
            var seconds = 0.0
            while end < idleFlags.count, idleFlags[end] {
                seconds += intervals[end].dt
                end += 1
            }
            if seconds < idleMinSeconds {
                for offset in index..<end { idleFlags[offset] = false }
            }
            index = end
        }

        var recordedIdleS = 0.0
        var recordedRestS = 0.0
        index = 0
        while index < idleFlags.count {
            guard idleFlags[index] else { index += 1; continue }
            var end = index
            var seconds = 0.0
            while end < idleFlags.count, idleFlags[end] {
                seconds += intervals[end].dt
                end += 1
            }
            if seconds >= idleMinSeconds {
                recordedIdleS += seconds
                result.stopCount += 1
                if seconds >= restThresholdS {
                    recordedRestS += seconds
                }
            }
            index = end
        }

        let recordedMovingS = intervals.reduce(0) { $0 + $1.dt } - recordedIdleS
        let duration = max(Double(durationS), recordedMovingS + recordedIdleS)
        result.movingS = Int(max(recordedMovingS, 0).rounded())
        result.congestionS = Int(max(recordedIdleS - recordedRestS, 0).rounded())
        result.restS = Int((recordedRestS + Double(manualPauseS)).rounded())
        result.stoppedS = Int((recordedIdleS + Double(manualPauseS)).rounded())
        if manualPauseS >= 60 { result.stopCount += 1 }
        // 总时长必须能拆成移动 + 停留，四舍五入的零头归到移动，避免三个数字加起来对不上。
        if result.movingS + result.stoppedS != Int(duration.rounded()) {
            result.movingS = max(Int(duration.rounded()) - result.stoppedS, 0)
        }

        // 2) 海拔：EMA 平滑后按 1.5 米回差累计，过滤气压/GPS 噪声。
        analyzeAltitude(intervals, into: &result)

        // 3) 夜间里程：按区间中点时刻的太阳高度角判断，不依赖天气接口。
        var nightM = 0.0
        for interval in intervals {
            guard SolarPosition.elevation(date: interval.date, lat: interval.coordinate.latitude, lng: interval.coordinate.longitude) < -3 else { continue }
            nightM += interval.distanceM
        }
        result.nightDistanceM = Int(nightM.rounded())

        // 4) 弯道与 U 弯：按航向累计变化分组，过滤低速掉头和 GPS 抖动。
        analyzeCurves(intervals, into: &result)

        // 5) 急加速 / 急刹车：3 秒速度差换算加速度，同方向 6 秒内只记一次。
        analyzeAcceleration(intervals, into: &result)

        // 6) 超速：无外设版没有法定限速数据，先以 80 km/h 作为高速参考。
        analyzeOverspeed(intervals, into: &result)

        return result
    }

    // MARK: - 海拔

    private static func analyzeAltitude(_ intervals: [Interval], into result: inout RideAnalysis) {
        var smoothed: Double?
        var anchor: Double?
        var ascent = 0.0
        var descent = 0.0
        var maxAlt: Double?
        var minAlt: Double?
        var maxSlope = 0.0

        for interval in intervals {
            guard let raw = interval.endAltitude else { continue }
            let value: Double
            if let previous = smoothed {
                value = previous * 0.8 + raw * 0.2
            } else {
                value = raw
            }
            smoothed = value
            maxAlt = max(maxAlt ?? value, value)
            minAlt = min(minAlt ?? value, value)

            if let last = anchor {
                let delta = value - last
                if delta >= 1.5 {
                    ascent += delta
                    anchor = value
                } else if delta <= -1.5 {
                    descent += -delta
                    anchor = value
                }
            } else {
                anchor = value
            }

            if interval.distanceM >= 20, let start = interval.startAltitude {
                let grade = abs(value - start) / interval.distanceM * 100
                if grade <= 30 { maxSlope = max(maxSlope, grade) }
            }
        }

        guard maxAlt != nil else { return }
        result.ascentM = Int(ascent.rounded())
        result.descentM = Int(descent.rounded())
        result.maxAltitudeM = Int((maxAlt ?? 0).rounded())
        result.minAltitudeM = Int((minAlt ?? 0).rounded())
        result.maxSlopePct = (maxSlope * 10).rounded() / 10
    }

    // MARK: - 弯道

    private static func analyzeCurves(_ intervals: [Interval], into result: inout RideAnalysis) {
        var totalTurn = 0.0
        var lastHeading: Double?
        var lastDate: Date?
        var inCurve = false
        var quietSeconds = 0.0

        func finishCurve() {
            let magnitude = abs(totalTurn)
            if magnitude >= uTurnDegrees {
                result.uTurnCount += 1
                result.curveCount += 1
            } else if magnitude >= curveMinDegrees {
                result.curveCount += 1
            }
            totalTurn = 0
            inCurve = false
            quietSeconds = 0
        }

        for interval in intervals {
            guard interval.speedKmh >= 8, let heading = interval.heading else {
                if inCurve, let lastDate, interval.date.timeIntervalSince(lastDate) > 4 { finishCurve() }
                continue
            }
            if let lastDate, interval.date.timeIntervalSince(lastDate) > 6 {
                if inCurve { finishCurve() }
                lastHeading = nil
            }
            defer { lastDate = interval.date }
            guard let previous = lastHeading else {
                lastHeading = heading
                continue
            }
            var delta = heading - previous
            while delta > 180 { delta -= 360 }
            while delta < -180 { delta += 360 }
            lastHeading = heading

            // 同向累计，反向拐点先结算，避免连续 S 弯被算成一个 90° 弯。
            if abs(delta) < 1.2 {
                quietSeconds += interval.dt
                if inCurve, quietSeconds >= 2 { finishCurve() }
            } else {
                quietSeconds = 0
                if !inCurve {
                    totalTurn = delta
                    inCurve = true
                } else if (totalTurn > 0) == (delta > 0) {
                    totalTurn += delta
                } else {
                    finishCurve()
                    totalTurn = delta
                    inCurve = true
                }
            }
        }
        if inCurve { finishCurve() }
    }

    // MARK: - 加速度

    private static func analyzeAcceleration(_ intervals: [Interval], into result: inout RideAnalysis) {
        guard intervals.count >= 3 else { return }
        var previousBySign: (accel: Date?, brake: Date?) = (nil, nil)

        var index = 2
        while index < intervals.count {
            let window = intervals[(index - 2)...index]
            let dt = window.reduce(0) { $0 + $1.dt }
            guard dt >= 1.2, dt <= 8 else { index += 1; continue }
            let first = window.first!
            let last = window.last!
            guard last.speedKmh >= 12, first.speedKmh >= 5 else { index += 1; continue }
            let deltaMps = (last.speedKmh - first.speedKmh) / 3.6
            let acceleration = deltaMps / dt
            if acceleration >= hardAccelMps2 {
                if previousBySign.accel.map({ last.date.timeIntervalSince($0) > 6 }) ?? true {
                    result.hardAccelCount += 1
                    previousBySign.accel = last.date
                }
            } else if acceleration <= -hardBrakeMps2 {
                if previousBySign.brake.map({ last.date.timeIntervalSince($0) > 6 }) ?? true {
                    result.hardBrakeCount += 1
                    previousBySign.brake = last.date
                }
            }
            index += 1
        }
    }

    // MARK: - 超速

    private static func analyzeOverspeed(_ intervals: [Interval], into result: inout RideAnalysis) {
        var currentRun = 0.0
        var counting = false
        for interval in intervals {
            if interval.speedKmh > overspeedKmh {
                currentRun += interval.dt
                if !counting, currentRun >= 3 {
                    result.overspeedCount += 1
                    counting = true
                }
                if counting { result.overspeedS = Int(currentRun.rounded()) }
            } else if interval.speedKmh < overspeedKmh - 3 {
                currentRun = 0
                counting = false
            }
        }
    }

    // MARK: - 辅助

    private struct Interval {
        let dt: Double
        let distanceM: Double
        let speedKmh: Double
        let startAltitude: Double?
        let endAltitude: Double?
        let date: Date
        let coordinate: CLLocationCoordinate2D
        let heading: Double?
    }

    private static func validAltitude(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > -500, value < 9_000 else { return nil }
        return value
    }

    private static func heading(previous: RideTrackSample, current: RideTrackSample) -> Double? {
        if let bearing = current.bearing, bearing.isFinite {
            return (bearing + 360).truncatingRemainder(dividingBy: 360)
        }
        let from = CLLocation(latitude: previous.lat, longitude: previous.lng)
        let to = CLLocation(latitude: current.lat, longitude: current.lng)
        guard from.distance(from: to) >= 3 else { return nil }
        let degrees = from.coordinate.bearing(to: to.coordinate)
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }
}

private extension CLLocationCoordinate2D {
    /// 大圆方位角（度，正北为 0，顺时针）。
    func bearing(to other: CLLocationCoordinate2D) -> Double {
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return atan2(y, x) * 180 / .pi
    }
}

/// 太阳高度角：用于夜间里程判定，误差几分钟内对统计没有影响。
enum SolarPosition {
    static func elevation(date: Date, lat: Double, lng: Double) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let dayOfYear = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
        let components = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hour = Double(components.hour ?? 0)
            + Double(components.minute ?? 0) / 60
            + Double(components.second ?? 0) / 3_600

        let gamma = 2 * Double.pi / 365 * (dayOfYear - 1 + (hour - 12) / 24)
        let equationOfTime = 229.18 * (0.000075
            + 0.001868 * cos(gamma)
            - 0.032077 * sin(gamma)
            - 0.014615 * cos(2 * gamma)
            - 0.040849 * sin(2 * gamma))
        let declination = 0.006918
            - 0.399912 * cos(gamma)
            + 0.070257 * sin(gamma)
            - 0.006758 * cos(2 * gamma)
            + 0.000907 * sin(2 * gamma)
            - 0.002697 * cos(3 * gamma)
            + 0.00148 * sin(3 * gamma)
        let timeOffset = equationOfTime + 4 * lng
        let trueSolarMinutes = hour * 60 + timeOffset
        let hourAngle = (trueSolarMinutes / 4 - 180) * Double.pi / 180
        let latRad = lat * Double.pi / 180
        let cosZenith = sin(latRad) * sin(declination)
            + cos(latRad) * cos(declination) * cos(hourAngle)
        return 90 - acos(min(max(cosZenith, -1), 1)) * 180 / Double.pi
    }
}

/// `ride_records` 细分统计列的一次性写回。字段名与 0027 迁移保持一致。
struct RideAnalysisUpdate: Encodable {
    let movingS: Int
    let stoppedS: Int
    let restS: Int
    let congestionS: Int
    let stopCount: Int
    let descentM: Int
    let maxAltitudeM: Int?
    let minAltitudeM: Int?
    let maxSlopePct: Double
    let nightDistanceM: Int
    let curveCount: Int
    let uTurnCount: Int
    let hardAccelCount: Int
    let hardBrakeCount: Int
    let overspeedS: Int
    let overspeedCount: Int

    init(analysis: RideAnalysis) {
        movingS = analysis.movingS
        stoppedS = analysis.stoppedS
        restS = analysis.restS
        congestionS = analysis.congestionS
        stopCount = analysis.stopCount
        descentM = analysis.descentM
        maxAltitudeM = analysis.maxAltitudeM
        minAltitudeM = analysis.minAltitudeM
        maxSlopePct = analysis.maxSlopePct
        nightDistanceM = analysis.nightDistanceM
        curveCount = analysis.curveCount
        uTurnCount = analysis.uTurnCount
        hardAccelCount = analysis.hardAccelCount
        hardBrakeCount = analysis.hardBrakeCount
        overspeedS = analysis.overspeedS
        overspeedCount = analysis.overspeedCount
    }

    /// 追加到基础 select 之后；迁移未执行时不请求这些列。
    static let selectColumns = ", moving_s, stopped_s, rest_s, congestion_s, stop_count, descent_m, max_altitude_m, min_altitude_m, max_slope_pct, night_distance_m, curve_count, u_turn_count, hard_accel_count, hard_brake_count, overspeed_s, overspeed_count"

    enum CodingKeys: String, CodingKey {
        case movingS = "moving_s"
        case stoppedS = "stopped_s"
        case restS = "rest_s"
        case congestionS = "congestion_s"
        case stopCount = "stop_count"
        case descentM = "descent_m"
        case maxAltitudeM = "max_altitude_m"
        case minAltitudeM = "min_altitude_m"
        case maxSlopePct = "max_slope_pct"
        case nightDistanceM = "night_distance_m"
        case curveCount = "curve_count"
        case uTurnCount = "u_turn_count"
        case hardAccelCount = "hard_accel_count"
        case hardBrakeCount = "hard_brake_count"
        case overspeedS = "overspeed_s"
        case overspeedCount = "overspeed_count"
    }
}

/// 海拔曲线上的一个采样点：横轴是累计里程，纵轴是海拔。
struct RideElevationPoint: Identifiable, Hashable {
    let index: Int
    let distanceM: Double
    let altitudeM: Double

    var id: Int { index }
}

extension RideAnalyzer {
    /// 用真实定位点生成海拔曲线。缺失海拔的点不参与，避免整条曲线被 0 拉平。
    static func elevationProfile(
        samples: [RideTrackSample],
        maxPoints: Int = 160
    ) -> [RideElevationPoint] {
        let sorted = samples.sorted { $0.recordedAt < $1.recordedAt }
        return elevationProfile(
            maxPoints: maxPoints,
            count: sorted.count,
            altitudeAt: { sorted[$0].altitude },
            coordinateAt: { sorted[$0].coordinate }
        )
    }

    /// 记录详情页从 ride_points 拉回来的轨迹同样可以补算海拔曲线。
    static func elevationProfile(
        points: [RidePoint],
        maxPoints: Int = 160
    ) -> [RideElevationPoint] {
        elevationProfile(
            maxPoints: maxPoints,
            count: points.count,
            altitudeAt: { points[$0].altitude },
            coordinateAt: {
                CLLocationCoordinate2D(latitude: points[$0].lat, longitude: points[$0].lng)
            }
        )
    }

    private static func elevationProfile(
        maxPoints: Int,
        count: Int,
        altitudeAt: (Int) -> Double?,
        coordinateAt: (Int) -> CLLocationCoordinate2D
    ) -> [RideElevationPoint] {
        guard count >= 2 else { return [] }

        var raw: [(distance: Double, altitude: Double)] = []
        raw.reserveCapacity(count)
        var distance = 0.0
        var previousCoordinate: CLLocationCoordinate2D?
        for index in 0..<count {
            let coordinate = coordinateAt(index)
            if let previousCoordinate {
                let from = CLLocation(latitude: previousCoordinate.latitude, longitude: previousCoordinate.longitude)
                let to = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
                let step = from.distance(from: to)
                if step.isFinite, step >= 0, step <= 300 { distance += step }
            }
            previousCoordinate = coordinate
            guard let altitude = altitudeAt(index),
                  altitude.isFinite,
                  altitude > -400,
                  altitude < 9_000 else { continue }
            raw.append((distance, altitude))
        }
        guard raw.count >= 2 else { return [] }

        let step = max(1, Int(ceil(Double(raw.count) / Double(max(maxPoints, 2)))))
        var result: [RideElevationPoint] = []
        var index = 0
        while index < raw.count {
            result.append(RideElevationPoint(
                index: result.count,
                distanceM: raw[index].distance,
                altitudeM: raw[index].altitude
            ))
            index += step
        }
        if let last = raw.last, result.last?.altitudeM != last.altitude || result.last?.distanceM != last.distance {
            result.append(RideElevationPoint(
                index: result.count,
                distanceM: last.distance,
                altitudeM: last.altitude
            ))
        }
        return result
    }
}
