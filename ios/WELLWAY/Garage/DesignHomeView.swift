import SwiftUI
import UIKit
import CoreLocation
import Combine
import MapKit

/// 首页车辆卡片的骑行统计(总里程/次数/时长),无数据时隐藏
struct RideStats {
    var totalKm: Double = 0
    var rideCount: Int = 0
    var totalSeconds: Int = 0
    var totalMinutes: Int { totalSeconds / 60 }
    var hasData: Bool { rideCount > 0 }
}

// MARK: - 常去目的地详情

/// 目的地变量指向的路线详情。只展示真实规划路线与匿名聚合的历史相遇，
/// 不展示任何骑手身份、头像、名单或实时位置。
private struct DestinationRouteResult {
    let source: CLLocationCoordinate2D
    let destination: CLLocationCoordinate2D
    let coordinates: [CLLocationCoordinate2D]
    let distanceM: CLLocationDistance
    let expectedTravelTime: TimeInterval
}

private enum DestinationRouteFailure: Error {
    case locationUnavailable
    case destinationUnavailable
    case directionsUnavailable

    var message: String {
        switch self {
        case .locationUnavailable:
            return "无法获取当前位置，请开启定位权限后重试"
        case .destinationUnavailable:
            return "无法定位这个目的地，请稍后重试"
        case .directionsUnavailable:
            return "暂时无法规划到这里的路线，请稍后重试"
        }
    }
}

private struct DestinationRideEncounterRecord: Identifiable {
    let ride: DestinationHistoryRide
    let isCurrentTimeSlot: Bool
    let totalCount: Int
    let sameCount: Int
    let oppositeCount: Int

    var id: UUID { ride.id }
}

private struct DestinationEncounterSummary {
    let records: [DestinationRideEncounterRecord]
    let windowRideCount: Int
    let encounterRideCount: Int
    let totalCount: Int
    let sameCount: Int
    let oppositeCount: Int

    var averagePerRide: Double {
        guard encounterRideCount > 0 else { return 0 }
        return Double(totalCount) / Double(encounterRideCount)
    }
}

private struct FrequentDestinationDetailView: View {
    let request: DestinationRouteRequest

    @State private var referenceDate: Date
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var routeResult: DestinationRouteResult?
    @AppStorage(WellwayMapLayer.storageKey) private var mapLayerRawValue = WellwayMapLayer.standard.rawValue
    @State private var routeRevision = 0
    @State private var mapFitToken = 0
    @State private var reloadToken = 0

    private var mapLayer: WellwayMapLayer {
        WellwayMapLayer(rawValue: mapLayerRawValue) ?? .standard
    }

    private let destinationAccent = Color(red: 0.04, green: 0.52, blue: 1.0)

    init(request: DestinationRouteRequest) {
        self.request = request
        _referenceDate = State(initialValue: Date())
    }

    var body: some View {
        let summary = encounterSummary

        VStack(spacing: 0) {
            DesignPageHeader(title: "常去目的地", background: Theme.background)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    routeMapCard

                    if let routeResult {
                        routeSummaryCard(routeResult)
                    }

                    encounterSummaryCard(summary)
                    historyRidesCard(summary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
        }
        .background(Theme.background)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .hidesAppTabBar()
        .task(id: "\(request.id)-\(reloadToken)") {
            await loadRoute()
        }
    }

    // MARK: 地图与路线

    @ViewBuilder
    private var routeMapCard: some View {
        if let routeResult {
            ZStack(alignment: .topTrailing) {
                FrequentDestinationRouteMap(
                    coordinates: routeResult.coordinates,
                    source: routeResult.source,
                    destination: routeResult.destination,
                    destinationTitle: request.destinationName,
                    layer: mapLayer,
                    routeKey: routeRevision,
                    fitToken: mapFitToken
                )
                .frame(height: 272)

                mapLayerPicker
                    .padding(12)

                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            Haptics.selection()
                            mapFitToken += 1
                        } label: {
                            Image(systemName: "scope")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .buttonStyle(WellwayIconButtonStyle(surface: .solidWhite, size: 40))
                        .accessibilityLabel("回到路线全览")
                    }
                }
                .padding(12)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.media, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.05), radius: 12, y: 4)
        } else {
            VStack(spacing: 12) {
                if isLoading {
                    ProgressView()
                        .tint(Theme.textPrimary)
                    Text("正在获取当前位置并规划路线")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("使用真实地图与道路导航数据")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Image(systemName: "location.slash")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityHidden(true)
                    Text("路线暂时不可用")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(errorMessage ?? "请稍后重试")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("重新获取") {
                        Haptics.tap()
                        reloadToken += 1
                    }
                    .buttonStyle(WellwayButtonStyle(.secondary, size: .medium))
                    .frame(maxWidth: 168)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 272)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.media, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
        }
    }

    private var mapLayerPicker: some View {
        HStack(spacing: 2) {
            ForEach(WellwayMapLayer.allCases) { layer in
                Button {
                    guard mapLayer != layer else { return }
                    Haptics.selection()
                    mapLayerRawValue = layer.rawValue
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: layer.icon)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(layer.title)
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(mapLayer == layer ? Color.white : Theme.textPrimary)
                    .padding(.horizontal, 9)
                    .frame(height: 32)
                    .background {
                        if mapLayer == layer {
                            Capsule().fill(Theme.textPrimary)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(layer.title)地图")
                .accessibilityAddTraits(mapLayer == layer ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().stroke(Color.white.opacity(0.7), lineWidth: 1)
        }
    }

    private func routeSummaryCard(_ result: DestinationRouteResult) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("从当前位置前往")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Text(request.destinationName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(destinationAccent)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                WellwayNavArrow()
                    .frame(width: 19, height: 18)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(10)
                    .background(Theme.bandBackground, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .accessibilityHidden(true)
            }

            HStack(alignment: .top, spacing: 0) {
                routeMetric(title: "预计用时", value: driveDurationText(result.expectedTravelTime))
                Spacer(minLength: 10)
                routeMetric(title: "路线距离", value: distanceText(result.distanceM))
                Spacer(minLength: 10)
                routeMetric(title: "历史到访", value: "\(max(1, request.visitCount)) 次")
            }
        }
        .padding(18)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
    }

    private func routeMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(NumericType.display(17, bold: true))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 历史相遇统计

    private func encounterSummaryCard(_ summary: DestinationEncounterSummary) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 8) {
                Text("这个时段的相遇记录")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 4)
                Text("历史统计 · 非实时")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Theme.bandBackground, in: Capsule())
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(summary.totalCount)")
                    .font(NumericType.display(34, bold: true))
                    .foregroundStyle(Theme.textPrimary)
                Text("次相遇")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 8)
                if summary.encounterRideCount > 0 {
                    Text(String(format: "平均 %.1f 次/次骑行", summary.averagePerRide))
                        .font(NumericType.display(11.5, bold: false))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            HStack(spacing: 8) {
                encounterMetric(title: "该时段骑行", value: "\(summary.windowRideCount)")
                encounterMetric(title: "同向", value: "\(summary.sameCount)")
                encounterMetric(title: "对向", value: "\(summary.oppositeCount)")
            }

            Text(summary.encounterRideCount > 0
                 ? "基于 \(summary.encounterRideCount) 次当前时段的历史骑行。仅展示聚合次数，不展示骑手身份或实时位置。"
                 : "当前时段前后 2 小时内暂无可参考的历史骑行。仅展示聚合次数，不展示骑手身份或实时位置。")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
    }

    private func encounterMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(value)
                .font(NumericType.display(18, bold: true))
                .foregroundStyle(Theme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(Theme.bandBackground, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    // MARK: 历史骑行

    private func historyRidesCard(_ summary: DestinationEncounterSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("历史骑行记录")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("\(summary.records.count) 次")
                    .font(NumericType.display(12, bold: false))
                    .foregroundStyle(Theme.textSecondary)
            }

            if summary.records.isEmpty {
                DesignEmptyState(
                    icon: "clock.arrow.circlepath",
                    title: "暂无历史骑行",
                    message: "完成去往这里的骑行后，会在这里汇总该时段的历史相遇次数。"
                )
                .padding(.vertical, 12)
            } else {
                VStack(spacing: 10) {
                    ForEach(summary.records) { record in
                        historyRideRow(record)
                    }
                }
            }
        }
        .padding(18)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
    }

    private func historyRideRow(_ record: DestinationRideEncounterRecord) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("\(RideEncounterFormat.dateLine(record.ride.startedAt)) · \(RideEncounterFormat.clock(record.ride.startedAt))")
                    .font(NumericType.display(12, bold: false))
                    .foregroundStyle(Theme.textSecondary)
                if record.isCurrentTimeSlot {
                    Text("此刻")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.successText)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(Theme.success.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 4)
                Text("相遇 \(record.totalCount) 次")
                    .font(NumericType.display(12.5, bold: true))
                    .foregroundStyle(Theme.textPrimary)
            }

            Text(record.ride.routeName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                 ? record.ride.routeName!
                 : "骑行记录")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)

            HStack(spacing: 6) {
                historyTag(title: "同向 \(record.sameCount)")
                historyTag(title: "对向 \(record.oppositeCount)")
                if record.ride.distanceM > 0 {
                    historyTag(title: distanceText(CLLocationDistance(record.ride.distanceM)))
                }
            }
        }
        .padding(13)
        .background(Theme.bandBackground, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func historyTag(title: String) -> some View {
        Text(title)
            .font(NumericType.display(11, bold: false))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Color.white, in: Capsule())
    }

    // MARK: 数据与计算

    private var encounterSummary: DestinationEncounterSummary {
        let calendar = Calendar.current
        let nowParts = calendar.dateComponents([.hour, .minute], from: referenceDate)
        let nowMinutes = (nowParts.hour ?? 0) * 60 + (nowParts.minute ?? 0)

        let sortedRides = request.historyRides.sorted { $0.startedAt > $1.startedAt }
        let records: [DestinationRideEncounterRecord] = sortedRides.map { ride in
            let parts = calendar.dateComponents([.hour, .minute], from: ride.startedAt)
            let rideMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            let rawGap = abs(nowMinutes - rideMinutes)
            let gap = min(rawGap, 1_440 - rawGap)
            let durationS: Int
            if let seconds = ride.durationS, seconds > 0 {
                durationS = max(120, seconds)
            } else {
                durationS = max(600, (ride.routeDurationMin ?? 30) * 60)
            }
            let distanceM = ride.distanceM > 0 ? ride.distanceM : (ride.routeDistanceM ?? 0)
            let moments = RideEncounterFactory.moments(
                routeId: ride.routeId,
                rideId: ride.id,
                distanceM: distanceM,
                durationS: durationS
            )
            return DestinationRideEncounterRecord(
                ride: ride,
                isCurrentTimeSlot: gap <= 120,
                totalCount: moments.count,
                sameCount: moments.filter { $0.direction == .same }.count,
                oppositeCount: moments.filter { $0.direction == .opposite }.count
            )
        }

        let windowRecords = records.filter(\.isCurrentTimeSlot)
        let encounterRecords = windowRecords.filter { $0.totalCount > 0 }
        return DestinationEncounterSummary(
            records: records,
            windowRideCount: windowRecords.count,
            encounterRideCount: encounterRecords.count,
            totalCount: windowRecords.reduce(0) { $0 + $1.totalCount },
            sameCount: windowRecords.reduce(0) { $0 + $1.sameCount },
            oppositeCount: windowRecords.reduce(0) { $0 + $1.oppositeCount }
        )
    }

    @MainActor
    private func loadRoute() async {
        isLoading = true
        errorMessage = nil
        routeResult = nil

        do {
            let source: CLLocationCoordinate2D
            if let knownSource = request.sourceCoordinate {
                source = knownSource
            } else {
                let fetcher = OneShotLocationFetcher()
                guard let location = await fetcher.fetchLocation() else {
                    throw DestinationRouteFailure.locationUnavailable
                }
                source = location.coordinate
            }
            try Task.checkCancellation()

            let destination: CLLocationCoordinate2D
            if let knownDestination = request.destinationCoordinate {
                destination = knownDestination
            } else {
                guard let coordinate = await GeocodingService.coordinates(for: request.destinationName) else {
                    throw DestinationRouteFailure.destinationUnavailable
                }
                destination = coordinate
            }
            try Task.checkCancellation()

            let mapSource = GeoCoordinate.wgs84ToGCJ02(source)
            let mapDestination = GeoCoordinate.wgs84ToGCJ02(destination)
            let directionsRequest = MKDirections.Request()
            directionsRequest.source = MKMapItem(placemark: MKPlacemark(coordinate: mapSource))
            directionsRequest.destination = MKMapItem(placemark: MKPlacemark(coordinate: mapDestination))
            directionsRequest.transportType = .automobile
            directionsRequest.requestsAlternateRoutes = false

            let response = try await MKDirections(request: directionsRequest).calculate()
            try Task.checkCancellation()
            guard let route = response.routes.first,
                  route.polyline.pointCount >= 2 else {
                throw DestinationRouteFailure.directionsUnavailable
            }

            let pointCount = route.polyline.pointCount
            var coordinates = Array(
                repeating: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                count: pointCount
            )
            route.polyline.getCoordinates(
                &coordinates,
                range: NSRange(location: 0, length: pointCount)
            )
            guard coordinates.count >= 2 else {
                throw DestinationRouteFailure.directionsUnavailable
            }

            routeResult = DestinationRouteResult(
                source: mapSource,
                destination: mapDestination,
                coordinates: coordinates,
                distanceM: route.distance,
                expectedTravelTime: route.expectedTravelTime
            )
            routeRevision += 1
            mapFitToken += 1
            isLoading = false
        } catch is CancellationError {
            return
        } catch let failure as DestinationRouteFailure {
            guard !Task.isCancelled else { return }
            errorMessage = failure.message
            isLoading = false
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = DestinationRouteFailure.directionsUnavailable.message
            isLoading = false
        }
    }

    private func driveDurationText(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int(ceil(seconds / 60)))
        if minutes >= 60 {
            let hours = minutes / 60
            let remainder = minutes % 60
            return remainder == 0 ? "\(hours) 小时" : "\(hours) 小时 \(remainder) 分钟"
        }
        return "\(minutes) 分钟"
    }

    private func distanceText(_ meters: CLLocationDistance) -> String {
        if meters >= 1_000 {
            return String(format: "%.1f 公里", meters / 1_000)
        }
        return "\(max(1, Int(meters.rounded()))) 米"
    }
}

// MARK: - 目的地真实路线地图

private final class DestinationMapMarker: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var title: String?
    let symbolName: String
    let tintColor: UIColor

    init(coordinate: CLLocationCoordinate2D, symbolName: String, tintColor: UIColor) {
        self.coordinate = coordinate
        self.symbolName = symbolName
        self.tintColor = tintColor
    }
}

private struct FrequentDestinationRouteMap: UIViewRepresentable {
    let coordinates: [CLLocationCoordinate2D]
    let source: CLLocationCoordinate2D
    let destination: CLLocationCoordinate2D
    let destinationTitle: String
    let layer: WellwayMapLayer
    let routeKey: Int
    let fitToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.showsCompass = false
        map.showsScale = false
        map.showsUserLocation = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.setRegion(
            MKCoordinateRegion(
                center: source,
                span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
            ),
            animated: false
        )
        context.coordinator.applyLayer(layer, to: map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.applyLayerIfNeeded(layer, to: map)
        context.coordinator.applyRouteIfNeeded(
            coordinates: coordinates,
            source: source,
            destination: destination,
            destinationTitle: destinationTitle,
            routeKey: routeKey,
            on: map
        )
        context.coordinator.fitIfNeeded(fitToken: fitToken, on: map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: FrequentDestinationRouteMap
        private var appliedLayer: WellwayMapLayer?
        private var appliedRouteKey = Int.min
        private var appliedFitToken = Int.min
        private var routeOutline: MKPolyline?
        private var routeLine: MKPolyline?

        init(_ parent: FrequentDestinationRouteMap) {
            self.parent = parent
        }

        func applyLayerIfNeeded(_ layer: WellwayMapLayer, to map: MKMapView) {
            guard appliedLayer != layer else { return }
            applyLayer(layer, to: map)
        }

        func applyLayer(_ layer: WellwayMapLayer, to map: MKMapView) {
            appliedLayer = layer
            map.preferredConfiguration = layer.mapConfiguration
            map.overrideUserInterfaceStyle = layer.interfaceStyle
        }

        func applyRouteIfNeeded(
            coordinates: [CLLocationCoordinate2D],
            source: CLLocationCoordinate2D,
            destination: CLLocationCoordinate2D,
            destinationTitle: String,
            routeKey: Int,
            on map: MKMapView
        ) {
            guard routeKey != appliedRouteKey else { return }
            appliedRouteKey = routeKey

            if let routeOutline { map.removeOverlay(routeOutline) }
            if let routeLine { map.removeOverlay(routeLine) }
            map.removeAnnotations(map.annotations)

            guard coordinates.count >= 2 else {
                routeOutline = nil
                routeLine = nil
                return
            }

            let outline = MKPolyline(coordinates: coordinates, count: coordinates.count)
            let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
            routeOutline = outline
            routeLine = line
            map.addOverlay(outline, level: .aboveRoads)
            map.addOverlay(line, level: .aboveRoads)

            let originMarker = DestinationMapMarker(
                coordinate: source,
                symbolName: "location.fill",
                tintColor: UIColor(Theme.textPrimary)
            )
            let destinationMarker = DestinationMapMarker(
                coordinate: destination,
                symbolName: "flag.checkered",
                tintColor: UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)
            )
            destinationMarker.title = destinationTitle
            map.addAnnotations([originMarker, destinationMarker])
        }

        func fitIfNeeded(fitToken: Int, on map: MKMapView) {
            guard fitToken != appliedFitToken else { return }
            let isInitialFit = appliedFitToken == Int.min
            appliedFitToken = fitToken
            guard let routeLine else { return }

            var rect = routeLine.boundingMapRect
            if rect.width < 400 || rect.height < 400 {
                rect = rect.insetBy(dx: -600, dy: -600)
            }
            map.setVisibleMapRect(
                rect,
                edgePadding: UIEdgeInsets(top: 64, left: 36, bottom: 64, right: 36),
                animated: !isInitialFit
            )
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.lineCap = .round
            renderer.lineJoin = .round
            if (overlay as? MKPolyline) === routeOutline {
                renderer.strokeColor = UIColor.white.withAlphaComponent(0.96)
                renderer.lineWidth = 9
            } else {
                renderer.strokeColor = UIColor(Theme.routeSignal)
                renderer.lineWidth = 5.5
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let marker = annotation as? DestinationMapMarker else { return nil }
            let reuseIdentifier = "destination-marker"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: reuseIdentifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: marker, reuseIdentifier: reuseIdentifier)
            view.annotation = marker
            view.markerTintColor = marker.tintColor
            view.glyphImage = UIImage(systemName: marker.symbolName)
            view.glyphTintColor = .white
            view.titleVisibility = .hidden
            view.subtitleVisibility = .hidden
            view.displayPriority = .required
            view.animatesWhenAdded = false
            return view
        }
    }
}

/// 最近骑行条目(车库首页展示)
struct RecentRide: Identifiable {
    let id: UUID
    let routeName: String?
    /// 记录页同源的自定义名称；为空时回退到路线名
    var recordName: String? = nil
    let startedAt: Date?
    let distanceM: Int
    var durationS: Int? = nil
    var avgSpeed: Double? = nil
    var maxSpeed: Double? = nil
    /// 所属路线 id:首页据此取 checkpoint 画真实轨迹缩略图
    var routeId: Int? = nil

    var hasRecordedTrack: Bool { distanceM >= 50 }

    var displayName: String {
        let record = recordName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !record.isEmpty { return record }
        let route = routeName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !route.isEmpty { return route }
        // 有 routeId 但路线名没解析出来(路线接口失败)时不能误标成自由骑行
        return routeId == nil ? "自由骑行" : "骑行记录"
    }
}

/// 由历史骑行推断出的「这个时间通常去哪里」。
/// 只保存聚合后的目的地名与到访次数，不包含任何其他用户的身份或位置。
struct DestinationHistoryRide: Hashable, Identifiable {
    let id: UUID
    let routeId: Int
    let routeName: String?
    let startedAt: Date
    let distanceM: Int
    let durationS: Int?
    let routeDistanceM: Int?
    let routeDurationMin: Int?
}

struct FrequentDestination: Equatable {
    let name: String
    let visitCount: Int
    var latitude: Double? = nil
    var longitude: Double? = nil
    var routeIds: [Int] = []
    var historyRides: [DestinationHistoryRide] = []
}

/// 点击首页「若此时前往 目的地」后带进详情页的参数。
/// 只包含用户自己的目的地、路线与匿名聚合历史，不包含任何其他骑手身份。
struct DestinationRouteRequest: Hashable, Identifiable {
    let id: String
    let destinationName: String
    let latitude: Double?
    let longitude: Double?
    let visitCount: Int
    let routeIds: [Int]
    let historyRides: [DestinationHistoryRide]
    let sourceLatitude: Double?
    let sourceLongitude: Double?

    init(
        id: String = UUID().uuidString,
        destinationName: String,
        latitude: Double?,
        longitude: Double?,
        visitCount: Int,
        routeIds: [Int],
        historyRides: [DestinationHistoryRide],
        sourceLatitude: Double? = nil,
        sourceLongitude: Double? = nil
    ) {
        self.id = id
        self.destinationName = destinationName
        self.latitude = latitude
        self.longitude = longitude
        self.visitCount = visitCount
        self.routeIds = routeIds
        self.historyRides = historyRides
        self.sourceLatitude = sourceLatitude
        self.sourceLongitude = sourceLongitude
    }

    var sourceCoordinate: CLLocationCoordinate2D? {
        guard let sourceLatitude, let sourceLongitude,
              sourceLatitude.isFinite, sourceLongitude.isFinite else { return nil }
        return CLLocationCoordinate2D(latitude: sourceLatitude, longitude: sourceLongitude)
    }

    var destinationCoordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude,
              latitude.isFinite, longitude.isFinite else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// 首页「附近骑行动态」的静态地图缩略图。
///
/// 这块地图不接受任何手势（点击整块跳全屏地图），却以常驻 MapKit 视图的
/// 形式夹在纵向 ScrollView 里：滚动时地图表面要持续参与合成，整页手感
/// 会被拖慢。改成一次性快照位图后，
/// 滚动只剩普通图片合成，图层切换或定位变化时再重新出图。
private struct NearbyMapThumbnail: View {
    let coordinate: CLLocationCoordinate2D
    let layer: WellwayMapLayer

    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.96, green: 0.955, blue: 0.94)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .task(id: NearbyMapSnapshotKey(coordinate: coordinate, layer: layer, size: geo.size)) {
                image = await NearbyMapSnapshotRenderer.render(
                    coordinate: coordinate,
                    layer: layer,
                    size: geo.size
                )
            }
        }
        .clipped()
    }
}

private struct NearbyMapSnapshotKey: Hashable {
    let latitude: Int
    let longitude: Int
    let layer: String
    let width: Int
    let height: Int

    init(coordinate: CLLocationCoordinate2D, layer: WellwayMapLayer, size: CGSize) {
        let mapCoordinate = GeoCoordinate.wgs84ToGCJ02(coordinate)
        latitude = Int((mapCoordinate.latitude * 10_000).rounded())
        longitude = Int((mapCoordinate.longitude * 10_000).rounded())
        self.layer = layer.rawValue
        width = Int(size.width.rounded())
        height = Int(size.height.rounded())
    }
}

private enum NearbyMapSnapshotRenderer {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 6
        return cache
    }()
    static func render(
        coordinate: CLLocationCoordinate2D,
        layer: WellwayMapLayer,
        size: CGSize
    ) async -> UIImage? {
        guard size.width >= 8, size.height >= 8 else { return nil }
        let mapCoordinate = GeoCoordinate.wgs84ToGCJ02(coordinate)

        let key = NSString(string: "\(Int((mapCoordinate.latitude * 10_000).rounded()))-"
            + "\(Int((mapCoordinate.longitude * 10_000).rounded()))-"
            + "\(layer.rawValue)-\(Int(size.width.rounded()))x\(Int(size.height.rounded()))")
        if let cached = cache.object(forKey: key) { return cached }

        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: mapCoordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)
        )
        options.size = size
        options.scale = UIScreen.main.scale
        options.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = layer.mapConfiguration
        options.traitCollection = UITraitCollection(userInterfaceStyle: layer.interfaceStyle)

        let snapshot: MKMapSnapshotter.Snapshot? = await withCheckedContinuation { continuation in
            let snapshotter = MKMapSnapshotter(options: options)
            snapshotter.start(with: .global(qos: .userInitiated)) { snapshot, _ in
                withExtendedLifetime(snapshotter) {
                    continuation.resume(returning: snapshot)
                }
            }
        }
        guard let image = snapshot?.image else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// 车库首页 v19(375×812 坐标)
///
/// 版式：标题 → 车辆(左右滑动切换) → 车型/总里程 → 三项统计
///      → 「本次出发」双卡(天气 / 今日同路，等宽并排)
///      → 「附近骑行动态」 → 「开始骑行」
///
/// 设计原则：版块标题一律在容器之外，用排版建立层级而不是靠卡片堆叠；
/// 双卡只保留一个主数字加一行辅助信息，路况交给导航 App。
struct DesignHomeView: View {
    let garage: GarageService
    var onAddVehicle: () -> Void
    var onPickDestination: () -> Void
    /// 点击「附近骑行动态」里的片区：进入该省市的路线合集，而不是任何用户主页。
    var onOpenNearbyRegion: (_ province: String?, _ city: String?) -> Void = { _, _ in }
    /// 首页下拉刷新：由车库根视图统一重载车辆、统计、最近骑行和推荐路线
    var onRefresh: (() async -> Void)? = nil
    var showsBackButton: Bool = false
    var checkpointsByRoute: [Int: [Checkpoint]] = [:]
    var rideStatsByVehicle: [UUID: RideStats] = [:]
    /// false 表示统计从未成功加载，此时显示未知态，不能伪装成 0 次骑行
    var rideStatsLoaded: Bool = false
    /// 每辆车的最近一次已完成骑行。必须按车辆隔离，
    /// 避免当前车辆显示另一辆车的记录。
    var recentRidesByVehicle: [UUID: RecentRide] = [:]
    /// false 表示「上次骑行」还没取回来，此时显示占位，避免短暂闪出「还没有骑行记录」
    var recentRidesLoaded: Bool = false
    /// 依据历史骑行的出发时段、目的地聚类和最近活跃度推断出的常去地点。
    /// nil 表示记录还不够形成稳定习惯，此时不能编造具体地点。
    var frequentDestination: FrequentDestination? = nil

    @Environment(AuthManager.self) private var auth
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedRoute: Route?
    @State private var destinationRouteRequest: DestinationRouteRequest?
    @State private var vehicleIndex = 0
    @State private var prevVehicleCount = 0
    @State private var detailVehicle: Vehicle?
    // 调试样本直接进初始状态：本机 CoreSimulator 没有前台窗口时
    // SwiftUI 首帧后不再重绘，靠 .task 注入的数据截不到图。
    @State private var weather: WeatherSnapshot? = GaragePreviewData.weather
    @State private var fuel: FuelQuote? = GaragePreviewData.fuel
    /// 车辆使用的汽油标号：影响首页油价卡展示与柱状图高亮
    @AppStorage("preferredFuelGrade") private var fuelGrade: Int = 95
    /// 油价卡内嵌的横向分页：左右滑动切换 92/95/98，和车辆分页共用阈值逻辑
    @State private var fuelPagerTracker = ScrollPagingTracker()
    @State private var province: String? = GaragePreviewData.isActive ? GaragePreviewData.province : nil
    @State private var city: String? = GaragePreviewData.isActive ? GaragePreviewData.city : nil
    @State private var locationFetcher = OneShotLocationFetcher()
    /// 最近一次拿到的当前位置：首页定位信息与「附近骑行动态」地图都以它为中心。
    /// 只用于画自己的位置，附近骑手的人数仍然只有服务端聚合结果。
    @State private var currentCoordinate: CLLocationCoordinate2D? = GaragePreviewData.isActive ? GaragePreviewData.coordinate : nil
    /// 全 App 共用同一套地图图层偏好，默认标准地图。
    @AppStorage(WellwayMapLayer.storageKey) private var nearbyMapLayerRawValue = WellwayMapLayer.standard.rawValue
    private var nearbyMapLayer: WellwayMapLayer {
        WellwayMapLayer(rawValue: nearbyMapLayerRawValue) ?? .standard
    }
    /// 附近骑行动态：只包含片区与聚合人数，不放任何用户信息。
    @State private var nearby: NearbyActivitySnapshot? = GaragePreviewData.nearby
    @State private var nearbyLoadFailed = false
    @State private var nearbyShareEnabled = false
    @State private var nearbyShareSaving = false
    @State private var nearbyPrivacyLoaded = false
    @State private var nearbyNotice: String?
    @State private var nearbyLastLoaded: Date? = GaragePreviewData.isActive ? Date() : nil
    @State private var showFuelSheet = false
    @State private var showWeatherSheet = false
    @State private var showRecords = false
    /// 点缩略地图 → 全屏地图（可缩放、可拖动、可切图层）。
    @State private var showsNearbyMap = false
    /// 在全屏地图里点了某个片区：等地图收起后再把路由请求交给外层，
    /// 避免两个 fullScreenCover 同时呈现互相抢占。
    @State private var pendingNearbyProvince: String?
    @State private var pendingNearbyCity: String?
    @State private var pendingNearbyRoute = false
    @State private var lastUpdated: Date? = GaragePreviewData.isActive ? Date() : nil
    /// 天气单独记录刷新时间：油价刷新成功时不能把旧天气一起「续期」。
    @State private var weatherLastUpdated: Date? = GaragePreviewData.isActive ? Date() : nil
    /// 驱动「x 分钟前更新」重新计时；不用 TimelineView，后者在部分系统版本上
    /// 不会随 @State 变化重算内容，导致状态文字卡在「更新中」。
    @State private var statusClock = Date()
    @State private var didAttemptUpdate = GaragePreviewData.isActive
    @State private var isRefreshingWeather = false
    @State private var weatherRefreshFailed = false
    @State private var fuelRefreshFailed = false
    /// 内容区实际可用尺寸。GeometryReader 只负责测量，不再包裹整棵内容树，
    /// 否则闭包会被缓存，天气/油价回来后画布不会重新求值。
    @State private var viewportSize = UIScreen.main.bounds.size

    // MARK: - 数据

    private var currentVehicle: Vehicle? {
        guard !garage.vehicles.isEmpty else { return nil }
        return garage.vehicles[min(vehicleIndex, garage.vehicles.count - 1)]
    }

    private var currentStats: RideStats {
        guard let vehicle = currentVehicle else { return RideStats() }
        return rideStatsByVehicle[vehicle.id] ?? RideStats()
    }

    /// 品牌展示：优先英文名
    private func brandText(for vehicle: Vehicle) -> String {
        garage.resolvedBrandName(for: vehicle.brandId) ?? ""
    }

    /// 车型展示：去掉品牌前缀
    private func modelText(for vehicle: Vehicle) -> String {
        garage.resolvedModelText(for: vehicle.modelId) ?? ""
    }

    private var displayName: String {
        guard let vehicle = currentVehicle else { return "" }
        return garage.displayName(for: vehicle)
    }

    /// 同一车型有多辆时给出序号（与「我的车辆」列表同一口径）。
    /// 不加这枚标签，横滑到第三辆 450SR 时标题和第一辆完全相同，看不出切没切。
    private var sameModelOrdinal: Int? {
        guard let vehicle = currentVehicle else { return nil }
        let sameModel = garage.vehicles.filter { $0.modelId == vehicle.modelId }
        guard sameModel.count > 1,
              let index = sameModel.firstIndex(where: { $0.id == vehicle.id }) else { return nil }
        return index + 1
    }

    private var durationParts: (value: String, unit: String) {
        guard rideStatsLoaded else { return ("\u{2014}", "") }
        let seconds = max(0, currentStats.totalSeconds)
        if seconds == 0 { return ("0", "分钟") }
        if seconds < 60 { return ("\(seconds)", "秒") }
        if seconds < 3_600 { return ("\(seconds / 60)", "分钟") }
        let hours = Double(seconds) / 3_600
        return (hours < 10 ? String(format: "%.1f", hours) : String(format: "%.0f", hours), "小时")
    }

    private var avgSpeedText: String {
        guard rideStatsLoaded else { return "\u{2014}" }
        guard currentStats.totalSeconds > 0, currentStats.totalKm > 0 else { return "—" }
        let hours = Double(currentStats.totalSeconds) / 3_600
        return String(format: "%.1f", currentStats.totalKm / hours)
    }

    private var hasAvgSpeed: Bool {
        rideStatsLoaded
            && currentStats.totalSeconds >= 600
            && currentStats.totalKm >= 1
    }

    /// 骑过车但时长/里程太少时，均速不是「0.1 km/h 的结论」，
    /// 而是样本不足。不要让一个看起来像故障读数的数字占着结论位。
    private var avgSpeedIsLowSample: Bool {
        rideStatsLoaded && currentStats.rideCount > 0 && !hasAvgSpeed
    }

    /// 短屏（SE 667pt）首屏只到 483pt：原布局把「上次骑行」整块压在按钮下面，
    /// 用户不知道页面下面还有内容。短屏整体上提 ~74pt，让标题露在首屏边缘。
    private var isCompactHeight: Bool {
        let height = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .screen.bounds.height ?? 800
        return height < 700
    }

    private var bikeCenterY: CGFloat { isCompactHeight ? 150 : 186 }
    private var bikeImageSize: CGSize {
        isCompactHeight ? CGSize(width: 176, height: 112) : CGSize(width: 202, height: 128)
    }
    private var bikeLayerHeight: CGFloat { isCompactHeight ? 148 : 164 }
    private var dotsCenterY: CGFloat { isCompactHeight ? 220 : 263 }
    private var metaCenterY: CGFloat { isCompactHeight ? 242 : 285 }
    private var statsCenterY: CGFloat { isCompactHeight ? 288 : 332 }
    private var departHeaderY: CGFloat { isCompactHeight ? 328 : 380 }
    private var bandCenterY: CGFloat { isCompactHeight ? 398 : 470 }
    private var bandHeight: CGFloat { isCompactHeight ? 104 : 108 }

    /// 附近骑行动态：骑行条件面板下方的独立板块，高度固定，
    /// 异步数据回来时只替换内容，不把「上次骑行」顶下去。
    /// 地图缩略图 + 一行隐私开关；地图是主体，开关保持原来的高度。
    private var nearbyCardHeight: CGFloat { isCompactHeight ? 190 : 198 }
    private var nearbySectionHeight: CGFloat { 26 + nearbyCardHeight }
    private var showsNearbyActivity: Bool { !nearbyLoadFailed }
    private var nearbyHeaderY: CGFloat {
        pitCardsTopY + pitCardsHeight + (isCompactHeight ? 22 : 26)
    }
    private var nearbyCardTopY: CGFloat { nearbyHeaderY + 24 }

    /// 「上次骑行」的纵向落位：只有一行内容（无轨迹）时整体下沉到主按钮上方，
    /// 有统计行时保持原有高度，避免无数据状态在页面底部留出一大片空白。
    private var lastRideLayout: (headerY: CGFloat, rowY: CGFloat, rowHeight: CGFloat) {
        // 三张卡片取代了原来的 108pt 数据带，纵向多出约 230pt；
        // 「上次骑行」跟着卡片下沿走，保证任何屏幕都不会和路况卡叠在一起。
        let boardBottom = showsNearbyActivity
            ? nearbyCardTopY + nearbyCardHeight
            : pitCardsTopY + pitCardsHeight
        if isCompactHeight {
            return (boardBottom + 20, boardBottom + 46, 50)
        }
        return (boardBottom + 28, boardBottom + 68, 76)
    }

    private var weatherStyle: WeatherVisuals.Style {
        guard let weather else {
            return WeatherVisuals.style(for: 3)
        }
        return WeatherVisuals.style(
            for: weather.current.weatherCode,
            isNight: weather.current.isDay.map { $0 == 0 } ?? WeatherVisuals.isNightNow()
        )
    }

    private func fuelPrice(for grade: Int) -> Double? {
        switch grade {
        case 92: return fuel?.p92
        case 98: return fuel?.p98
        default: return fuel?.p95
        }
    }

    private var fuelPrice: Double? {
        fuelPrice(for: fuelGrade)
    }

    /// 三档油价共用同一刻度，柱高只表达相对高低；没有数据时不用假高度假装有报价。
    private var fuelPriceRange: (min: Double, max: Double)? {
        let values = [fuel?.p92, fuel?.p95, fuel?.p98].compactMap { $0 }
        guard let low = values.min(), let high = values.max(), high > low else { return nil }
        return (low, high)
    }

    private var fuelPrimary: String {
        guard let value = fuelPrice else { return "—" }
        return String(format: "%.2f", value)
    }

    private var fuelLabel: String { "\(fuelGrade)号汽油" }

    /// 油价卡内的分页位置：滑动写回 fuelGrade，点圆点则反向驱动滚动。
    private var fuelPagerSelection: Binding<Int?> {
        Binding(
            get: { [92, 95, 98].contains(fuelGrade) ? fuelGrade : 95 },
            set: { newValue in
                guard let newValue, newValue != fuelGrade, [92, 95, 98].contains(newValue) else { return }
                fuelGrade = newValue
                Haptics.selection()
            }
        )
    }

    /// 首页气温曲线：以当前整点为节点，前 4 小时 + 当前 + 后 4 小时，共 9 个点。
    /// 和风 24h 只有未来数据时退化成未来 8 小时，节点落在最左端。
    private var weatherCurveData: WeatherCurveData? {
        let head = Array((weather?.pastHourly ?? []).map(\.temp).suffix(4))
        let tail = Array((weather?.hourly ?? []).map(\.temp).prefix(9 - head.count))
        let temps = head + tail
        guard temps.count >= 2 else { return nil }
        return WeatherCurveData(temps: temps, currentIndex: head.count)
    }

    /// 与 DesignPageHeader 共用同一条绝对标题基线；首页 ignoresSafeArea，
    /// 因此直接用绝对坐标，避免 iPhone SE 上标题单独偏高。
    private var tabHeaderCenterY: CGFloat { DesignPageHeader.titleCenterY }

    /// 首页定位信息：省 + 市（同城时不重复写「北京市·北京市」）。
    /// 定位被拒时明确说「定位未开启」，不把未知状态伪装成某个城市。
    private var currentPlaceText: String {
        if locationDeniedForWeather { return "定位未开启" }
        let province = province?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let city = city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !province.isEmpty else { return "定位中…" }
        guard !city.isEmpty, city != province, !province.contains(city) else { return province }
        return "\(province) \(city)"
    }

    // MARK: - Body

    var body: some View {
        ScrollView(showsIndicators: false) {
            canvas(width: viewportSize.width, viewportHeight: viewportSize.height)
                // 主行动已移到 safeAreaInset:画布只需要撑到最后一屏内容,
                // 不再为按钮预留 70pt 的空白,短屏也不会出现「能滚但没有内容」的死滚动
                .frame(width: viewportSize.width,
                       // 有轨迹时上次骑行卡更高（629+134），固定 740 会在 SE 上裁掉卡片底部
                       // 额外留出一整条底部操作栏的高度：短屏首页首屏会把「上次骑行」压在按钮下面，
                       // 留白保证这段内容始终能滚到按钮上方，而不是被固定栏挡住。
                       height: max(lastRideLayout.rowY + lastRideLayout.rowHeight + 96,
                                   viewportSize.height),
                       alignment: .topLeading)
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { updateViewport(geo.size) }
                    .onChange(of: geo.size) { _, size in updateViewport(size) }
            }
        }
        .refreshable {
            if let onRefresh { await onRefresh() }
            await loadWeather(force: true)
            await loadNearbyActivity(force: true)
        }
        .background(Color.white)
        // 主行动钉在 Tab 栏之上:短屏(SE)也始终可见,不用滚到底才能出发
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if garage.vehicles.isEmpty {
                emptyCtaBar
            } else {
                ctaBar
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Color.white)
        .navigationDestination(item: $selectedRoute) { route in
            RouteDetailView(
                route: route,
                checkpoints: checkpointsByRoute[route.id] ?? [],
                ridersCount: 0,
                pageNumber: 1,
                pickDestinationMode: true
            )
        }
        .navigationDestination(item: $destinationRouteRequest) { request in
            FrequentDestinationDetailView(request: request)
        }
        .navigationDestination(isPresented: $showRecords) {
            RecordsView()
        }
        .sheet(item: $detailVehicle) { vehicle in
            VehicleDetailSheet(
                garage: garage,
                vehicle: vehicle,
                brandText: brandText(for: vehicle),
                modelText: modelText(for: vehicle),
                onSetDefault: {
                    guard let uid = auth.user?.id else { return false }
                    let ok = await garage.setDefault(id: vehicle.id, userId: uid)
                    if ok {
                        NotificationCenter.default.post(name: .defaultVehicleChanged, object: nil)
                    }
                    return ok
                }
            )
        }
        .sheet(isPresented: $showFuelSheet) {
            FuelPriceSheet(quote: LaunchArguments.all.contains("-fuelerror") ? nil : fuel, selectedGrade: $fuelGrade) {
                await loadWeather(force: true)
            }
        }
        .sheet(isPresented: $showWeatherSheet) {
            WeatherDetailSheet(
                weather: LaunchArguments.all.contains("-weathererror") ? nil : weather,
                placeName: province,
                coordinate: currentCoordinate
            ) {
                await loadWeather(force: true)
            }
        }
        .fullScreenCover(isPresented: $showsNearbyMap, onDismiss: {
            guard pendingNearbyRoute else { return }
            pendingNearbyRoute = false
            let targetProvince = pendingNearbyProvince
            let targetCity = pendingNearbyCity
            pendingNearbyProvince = nil
            pendingNearbyCity = nil
            onOpenNearbyRegion(targetProvince, targetCity)
        }) {
            NearbyActivityMapScreen(
                regions: nearby?.regions ?? [],
                coordinate: currentCoordinate,
                placeText: currentPlaceText,
                layerRawValue: $nearbyMapLayerRawValue,
                onOpenRegion: { region in
                    pendingNearbyProvince = region.province
                    pendingNearbyCity = region.city
                    pendingNearbyRoute = true
                    showsNearbyMap = false
                }
            )
        }
        .onChange(of: garage.vehicles.count) { _, newCount in
            guard prevVehicleCount > 0 else {
                prevVehicleCount = newCount
                vehicleIndex = 0
                return
            }
            if newCount > 0 {
                vehicleIndex = min(vehicleIndex, newCount - 1)
            }
            prevVehicleCount = newCount
            jumpToJustAddedVehicle()
        }
        .onChange(of: garage.lastAddedVehicleId) { _, _ in
            jumpToJustAddedVehicle()
        }
        .onChange(of: garage.vehicles.isEmpty) { _, isEmpty in
            guard !isEmpty else { return }
            Task { await loadWeather() }
        }
        .task {
            async let privacy: Void = loadNearbyPrivacy()
            await loadWeather()
            await loadNearbyActivity()
            await privacy
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { date in
            statusClock = date
            if Date().timeIntervalSince(nearbyLastLoaded ?? .distantPast) > 60 {
                Task { await loadNearbyActivity() }
            }
            if Date().timeIntervalSince(weatherLastUpdated ?? .distantPast) > 600,
               !isRefreshingWeather {
                Task { await loadWeather(force: true) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .nearbyActivityRefreshRequested)) { _ in
            Task { await loadNearbyActivity(force: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            // 回前台且数据超过 10 分钟时刷新，避免首页长期显示旧天气/油价
            guard phase == .active else { return }
            if Date().timeIntervalSince(lastUpdated ?? .distantPast) > 600 {
                Task { await loadWeather(force: true) }
            }
            Task { await loadNearbyActivity(force: true) }
        }
        .task {
            // 调试：直接展开对应弹窗，便于逐屏视觉复检
            let args = LaunchArguments.all
            guard args.contains("-vehicledetail") || args.contains("-fuel")
                    || args.contains("-weathersheet") else { return }
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if args.contains("-vehicledetail") {
                detailVehicle = garage.vehicles.first
            } else if args.contains("-weathersheet") {
                showWeatherSheet = true
            } else {
                showFuelSheet = true
            }
        }
        .pageMark(garage.vehicles.isEmpty ? 22 : 23)
        .onAppear {
            // 添加车辆是全屏覆盖层：关闭后补一次跳转，避免轮播仍停在旧车。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                jumpToJustAddedVehicle()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .addVehicleFlowDismissed)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                jumpToJustAddedVehicle()
            }
        }
        // 在「我的车辆」里换了照片：首页是另一个 GarageService 实例，必须清缓存重拉
        .onReceive(NotificationCenter.default.publisher(for: .vehiclePhotoChanged)) { note in
            guard let id = note.object as? UUID, let uid = auth.user?.id else { return }
            garage.clearPhotoCache(for: id)
            Task { await garage.loadVehicles(userId: uid) }
        }
    }

    private func jumpToJustAddedVehicle() {
        guard let id = garage.lastAddedVehicleId,
              let index = garage.vehicles.firstIndex(where: { $0.id == id }) else { return }
        vehicleIndex = index
        prevVehicleCount = garage.vehicles.count
        garage.clearLastAddedFlag()
    }

    private func updateViewport(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != viewportSize else { return }
        viewportSize = size
    }

    /// 当前位置天气(和风优先，失败回退 Open-Meteo) + 本省油价
    private func loadWeather(force: Bool = false) async {
        didAttemptUpdate = true
        // 调试入口(-garagesample)：刷新时也保持本地样本，避免截图复检
        // 被真实网络状态带偏；正常启动不走这条分支。
        if GaragePreviewData.isActive {
            fuel = fuel ?? GaragePreviewData.fuel
            weather = weather ?? GaragePreviewData.weather
            province = province ?? GaragePreviewData.province
            city = city ?? GaragePreviewData.city
            nearby = nearby ?? GaragePreviewData.nearby
            lastUpdated = Date()
            weatherLastUpdated = Date()
            return
        }
        // 新用户空车库不弹系统定位授权，等有车后再请求
        if CLLocationManager().authorizationStatus == .notDetermined, garage.vehicles.isEmpty {
            return
        }
        guard !isRefreshingWeather else { return }
        let needsWeather = force || weather == nil
        let needsFuel = force || fuel == nil
        guard needsWeather || needsFuel else { return }

        isRefreshingWeather = true
        defer { isRefreshingWeather = false }

        let debugArgs = LaunchArguments.all
        let simulateWeatherFailure = debugArgs.contains("-weatherrefreshfail")
        let simulateFuelFailure = debugArgs.contains("-fuelrefreshfail")
        var weatherRefreshed = false
        var fuelRefreshed = false
        let loc = await locationFetcher.fetchLocation()
        if let location = loc {
            currentCoordinate = location.coordinate
            // 天气与油价互不依赖：并发请求，避免天气超时把油价一起拖住
            async let weatherSnapshot: WeatherSnapshot? = (needsWeather && !simulateWeatherFailure)
                ? WeatherService.fetchSmart(
                    lat: location.coordinate.latitude,
                    lng: location.coordinate.longitude
                )
                : nil
            if province == nil || city == nil {
                let place = await PlaceNameService.provinceCity(for: location)
                if province == nil { province = place.province }
                if city == nil { city = place.city }
            }
            if needsFuel {
                if !simulateFuelFailure,
                   let province,
                   let quote = await FuelPriceService.fetch(province: province) {
                    fuel = quote
                    fuelRefreshFailed = false
                    fuelRefreshed = true
                } else {
                    fuelRefreshFailed = true
                }
            }
            if needsWeather {
                if let snapshot = await weatherSnapshot {
                    weather = snapshot
                    weatherLastUpdated = Date()
                    weatherRefreshFailed = false
                    weatherRefreshed = true
                } else {
                    weatherRefreshFailed = true
                }
            } else {
                _ = await weatherSnapshot
            }
        } else {
            if needsWeather { weatherRefreshFailed = true }
            if needsFuel { fuelRefreshFailed = true }
        }

        // 只有真正拿到新数据才更新“刚刚更新”，避免部分成功时误报
        if weatherRefreshed || fuelRefreshed {
            lastUpdated = Date()
        }
        await loadNearbyActivity()
    }

    /// 只拉聚合人数；失败时整块隐藏，避免把网络错误伪装成「附近没人」。
    private func loadNearbyActivity(force: Bool = false) async {
        if GaragePreviewData.isActive {
            nearby = nearby ?? GaragePreviewData.nearby
            nearbyLastLoaded = Date()
            return
        }
        if !force, let nearbyLastLoaded,
           Date().timeIntervalSince(nearbyLastLoaded) < 55 {
            return
        }

        // 没有定位时不查询全国聚合数据：这块叫「附近」，不能退化成全国榜。
        guard province != nil || city != nil else {
            nearby = NearbyActivitySnapshot(regions: [], freshSeconds: 120)
            nearbyLoadFailed = false
            return
        }

        guard let snapshot = await TripService.nearbyActivity(
            auth.client,
            province: province,
            city: city
        ) else {
            nearby = nil
            nearbyLoadFailed = true
            return
        }
        nearby = snapshot
        nearbyLoadFailed = false
        nearbyLastLoaded = Date()
    }

    private func loadNearbyPrivacy() async {
        guard !GaragePreviewData.isActive, !nearbyPrivacyLoaded else { return }
        nearbyPrivacyLoaded = true
        if let enabled = await auth.loadNearbyShareEnabled() {
            nearbyShareEnabled = enabled
        }
    }

    // MARK: - Canvas

    private func canvas(width: CGFloat, viewportHeight: CGFloat) -> some View {
        return ZStack(alignment: .topLeading) {
            Color.white
            header(width: width)
            if garage.vehicles.isEmpty {
                emptyLayer(width: width, viewportHeight: viewportHeight)
            } else {
                vehicleLayer(width: width)
                vehicleDots(width: width)
                    .zIndex(2)
            }
        }
    }

    private func header(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Text("车库")
                .font(.system(size: 18, weight: .bold))
                .kerning(0.2)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 160, height: 26, alignment: .leading)
                // 与 DesignPageHeader(compact) 的 20pt 内容边距对齐：
                // 车库标题写 16pt 时，切到路线/对向/我的会看到标题横跳 4pt
                .position(x: 20 + 80, y: tabHeaderCenterY)

            if !garage.vehicles.isEmpty {
                Button(action: onAddVehicle) {
                    Image(systemName: "plus")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconPressStyle())
                .accessibilityLabel("添加车辆")
                .position(x: width - 30, y: tabHeaderCenterY)
            }
        }
    }

    // MARK: - 空状态

    private func emptyLayer(width: CGFloat, viewportHeight: CGFloat) -> some View {
        // 空车库只放「图标 + 文案」：主按钮交给底部 safeAreaInset 的 CTA 栏，
        // 和已有车辆时的「开始骑行」保持同一位置。按钮跟着文案一起居中，
        // 会停在屏幕中段、下方空出一大块，整页看起来像没排完。
        let top: CGFloat = 96
        let bottom: CGFloat = 31
        let available = max(280, viewportHeight - top - bottom)
        return DesignEmptyState(
            icon: Theme.vehicleSymbol,
            title: "还没有车辆",
            message: "添加你的第一辆车，开始记录骑行"
        )
        .frame(width: width, height: available)
        .position(x: width / 2, y: top + available / 2)
    }

    // MARK: - 车辆指示点

    /// 指示点固定在画布坐标系里，不随车辆图层一起移动；
    /// 车辆图换成不同的透明底图片时也不会被图层的包围盒带着上下漂。
    @ViewBuilder
    private func vehicleDots(width: CGFloat) -> some View {
        if garage.vehicles.count > 1 {
            // 车辆多时收紧点距:车库是长期资产,车辆数会一直涨,
            // 固定 14pt 槽位在 20 辆以上会顶出屏幕
            let compactDots = garage.vehicles.count > 8
            HStack(spacing: compactDots ? 4 : 6) {
                ForEach(garage.vehicles.indices, id: \.self) { index in
                    ZStack {
                        Capsule()
                            .fill(index == vehicleIndex ? Theme.textPrimary : Theme.dotIdle)
                            .frame(width: index == vehicleIndex ? (compactDots ? 14 : 18) : (compactDots ? 4 : 6), height: 6)
                    }
                    .frame(width: compactDots ? 14 : 18, height: 6)
                }
            }
            .position(x: width / 2, y: dotsCenterY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("第 \(vehicleIndex + 1) 辆，共 \(garage.vehicles.count) 辆")
            // 可调节元素没有 value 时系统会补一个 NaN，旁白会念出「nan」；
            // 用当前车名当 value，切车后也能听到换成了哪辆。
            .accessibilityValue(displayName)
            .accessibilityHint("上下轻扫切换车辆")
            // 切车只有横滑手势，旁白用户没法用；给指示点补一个可调节动作
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1 : -1
                let next = min(max(vehicleIndex + step, 0), garage.vehicles.count - 1)
                guard next != vehicleIndex else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                    vehicleIndex = next
                }
            }
        }

    }

    // MARK: - 车辆

    /// 只有车辆内容真的变了才重建分页宿主；仅仅切页时不能重建，
    /// 否则 UIScrollView 里的 SwiftUI 内容会在减速途中被整棵替换。
    private var vehiclePagerIdentity: AnyHashable {
        garage.vehicles.map { vehicle in
            let customPhoto = garage.photos[vehicle.id]
                .map { "photo:\(ObjectIdentifier($0).hashValue)" } ?? "photo:-"
            let modelImage = garage.model(for: vehicle.modelId)?.imageUrl ?? "-"
            return "\(vehicle.id.uuidString)|\(vehicle.modelId)|\(vehicle.photoUrl ?? "-")|\(modelImage)|\(customPhoto)"
        }
        .joined(separator: ";")
    }

    @ViewBuilder
    private func vehicleLayer(width: CGFloat) -> some View {
        // 跟手阶段由 UIScrollView 原生处理；松手后不用系统的指数减速，
        // 而是用定长 Hermite 曲线接住离手速度、一次贴到页中心并停住。
        FlickPagingView(
            index: $vehicleIndex,
            pageCount: garage.vehicles.count,
            pageWidth: width,
            pageHeight: bikeLayerHeight,
            identity: vehiclePagerIdentity
        ) { index in
            bikeImage(for: garage.vehicles[index])
        }
        .frame(width: width, height: bikeLayerHeight)
        .position(x: width / 2, y: bikeCenterY)


        vehicleMetaRow(width: width)
        statsRow(width: width)
        departSectionHeader(width: width)
            .position(x: width / 2, y: departHeaderY)
        departureBand(width: width)
        if showsNearbyActivity {
            sectionHeader("附近骑行动态", width: width) {
                Text("仅骑行中，匿名聚合")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
            .position(x: width / 2, y: nearbyHeaderY)
            nearbyActivityBoard(width: width)
                .position(x: width / 2, y: nearbyCardTopY + nearbyCardHeight / 2)
        }
        if isCompactHeight {
            // 短屏没有第二屏的预算：标题 + 64pt 记录行会被底部主按钮整条压住，
            // 只剩「上次骑行」四个字悬在按钮上沿，看起来像数据丢了。
            // 短屏改成一行摘要，完整落在本次出发带与主按钮之间。
            compactLastRideRow(width: width)
        } else {
            // 整行记录已经可点，右侧再放「查看记录」会多一条竞争性的文字；
            // 只保留标题，视觉重量交给下面那条记录本身。
            sectionHeader("上次骑行", width: width) { EmptyView() }
                .position(x: width / 2, y: lastRideLayout.headerY)
            lastRideRow(width: width)
        }
    }

    private func bikeImage(for vehicle: Vehicle) -> some View {
        Group {
            if let photo = garage.photos[vehicle.id] {
                TiltBike {
                    // 自选车照是矩形照片，压成透明抠图会像贴纸浮在白色里；
                    // 按 v6 媒体主视觉取 18pt 圆角。投影统一由 TiltBike 给，
                    // 这里不再叠第二层，避免滚动时重复离屏合成。
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
            } else if hasModelImage(for: vehicle) {
                TiltBike {
                    ModelImage(model: garage.model(for: vehicle.modelId), artPadding: 0)
                }
            } else {
                noModelImagePlaceholder
            }
        }
        .frame(width: bikeImageSize.width, height: bikeImageSize.height)
        .contentShape(Rectangle())
        .onTapGesture { detailVehicle = vehicle }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(brandText(for: vehicle)) \(modelText(for: vehicle)) 车辆详情")
        .accessibilityHint("点按查看车辆信息")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { detailVehicle = vehicle }
    }

    /// 车型库有没有可用的官方抠图（库存里确实有 10 款热门车没图）
    private func hasModelImage(for vehicle: Vehicle) -> Bool {
        guard let raw = garage.model(for: vehicle.modelId)?.imageUrl else { return false }
        return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 没有官方抠图时不要画一台灰车——那会被读成「图没加载出来」。
    /// 直接说明现状，并告诉用户下一步能做什么。
    private var noModelImagePlaceholder: some View {
        VStack(spacing: 8) {
            // motorcycle 是 iOS 18 才有的符号，写死会在 iOS 17 上变成空白
            Image(systemName: Theme.vehicleSymbol)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
            Text("还没有车型图")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Text("点按添加自己的车照")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func vehicleMetaRow(width: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 6) {
                Text(displayName)
                    .font(.system(size: 15, weight: .bold))
                    .kerning(0.1)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                // 同款多辆时给出序号：横滑到第三辆 450SR 时标题仍是「春风动力 450SR」，
                // 不加序号就分不清现在看的是哪一辆（车辆列表页已有同一枚标签）。
                if let ordinal = sameModelOrdinal {
                    Text("第 \(ordinal) 辆")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .background(Theme.lightField)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        .layoutPriority(1)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(width: width - 40, height: 38)
        .position(x: width / 2, y: metaCenterY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(displayName)\(sameModelOrdinal.map { "，第 \($0) 辆" } ?? "")")
    }

    private func statsRow(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            let countText = rideStatsLoaded ? String(currentStats.rideCount) : "\u{2014}"
            statColumn(value: countText, unit: "", label: "骑行次数")
            statColumn(value: durationParts.value, unit: durationParts.unit, label: "累计时长")
            statColumn(
                value: hasAvgSpeed ? avgSpeedText : (avgSpeedIsLowSample ? "样本不足" : "\u{2014}"),
                unit: hasAvgSpeed ? "km/h" : "",
                label: "均速",
                informational: !hasAvgSpeed
            )
        }
        .frame(width: width - 40, height: 52)
        .position(x: width / 2, y: statsCenterY)
        // 三项统计按布局顺序会被念成「5、56、秒、骑行次数」，数字和标签错位；
        // 合成一句读出来才听得懂。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(statsAccessibilityLabel)
    }

    private var statsAccessibilityLabel: String {
        guard rideStatsLoaded else { return "骑行统计加载中" }
        var parts = ["骑行 \(currentStats.rideCount) 次"]
        let duration = durationParts
        if !duration.unit.isEmpty {
            parts.append("累计时长 \(duration.value) \(duration.unit)")
        }
        if hasAvgSpeed {
            parts.append("平均时速 \(avgSpeedText) 公里每小时")
        } else if avgSpeedIsLowSample {
            parts.append("均速样本不足")
        }
        return parts.joined(separator: "，")
    }

    private func statColumn(value: String, unit: String, label: String, informational: Bool = false) -> some View {
        // 暂无数据用灰色小号占位，避免一条粗黑破折号盖过真实数值的层级
        let missing = (value == "\u{2014}") || informational
        return VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(NumericType.display(missing ? 15 : 17, bold: !missing))
                    .foregroundStyle(missing ? Theme.textSecondary : Theme.textPrimary)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Text(label)
                // 与「本次出发」数据带的说明文字同为 12pt：
                // 同一屏两排标签一边 11 一边 12，会读成两个层级。
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 版块标题

    private func sectionHeader<Trailing: View>(
        _ title: String,
        width: CGFloat,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .kerning(0.2)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
            trailing()
        }
        .frame(width: width - 40, height: 44)
    }

    /// 「本次出发」标题 + 更新时间。定位信息交给下方的附近动态地图，这里不再重复。
    private func departSectionHeader(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text("本次出发")
                .font(.system(size: 13, weight: .semibold))
                .kerning(0.2)
                .foregroundStyle(Theme.textPrimary)

            Spacer(minLength: 0)
            liveBadge
        }
        .frame(width: width - 40, height: 44)
    }

    /// 定位被拒时汽油/天气永远拿不到：这时点状态行应该去系统设置，而不是再刷一次注定失败的请求
    private var locationDeniedForWeather: Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .denied || status == .restricted
    }

    private var liveBadge: some View {
        return Button {
            // 状态本身就是刷新入口：失败时可直接重试，而不只是打开详情。
            if locationDeniedForWeather {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                return
            }
            guard !isRefreshingWeather else { return }
            Task { await loadWeather(force: true) }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(
                        (locationDeniedForWeather || weatherRefreshFailed || fuelRefreshFailed)
                            ? Theme.danger
                            : (lastUpdated == nil
                                ? Theme.listGray
                                : Theme.success)
                    )
                    .frame(width: 5, height: 5)
                Text(updatedText)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                // 定位被拒时这一行是去系统设置的入口，给个箭头，别让人以为只是状态文字
                if locationDeniedForWeather {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
        .disabled(isRefreshingWeather && !locationDeniedForWeather)
        .accessibilityLabel("天气和油价状态")
        .accessibilityHint(locationDeniedForWeather
                           ? "点按去系统设置开启定位"
                           : (isRefreshingWeather ? "正在刷新" : "点按刷新天气和油价"))
    }

    private var updatedText: String {
        if locationDeniedForWeather { return "定位未开启" }
        if isRefreshingWeather { return "更新中" }
        if weatherRefreshFailed && fuelRefreshFailed { return "刷新失败" }
        if weatherRefreshFailed { return "天气未更新" }
        if fuelRefreshFailed { return "油价未更新" }
        guard let lastUpdated else {
            return didAttemptUpdate ? "待更新" : "更新中"
        }
        let minutes = Int(statusClock.timeIntervalSince(lastUpdated) / 60)
        if minutes < 1 { return "刚刚更新" }
        if minutes < 60 { return "\(minutes) 分钟前更新" }
        return "\(minutes / 60) 小时前更新"
    }

    // MARK: - 本次出发

    /// 首页保留「预估相遇」和天气两张卡：左右等宽，让下方地图留在首屏。
    /// 路况交给导航 App，首页不再用估算值占一张卡的位置。
    private var pitCardSpacing: CGFloat { 12 }
    private var pitCardsTopY: CGFloat { departHeaderY + (isCompactHeight ? 28 : 32) }
    /// 两张卡共用一套三层骨架（顶部标签 / 中部主数值 / 底部辅助行），
    /// 高度给足呼吸感，不再把人数、文案和头像全压在 120pt 里。
    private var pitCardsHeight: CGFloat { isCompactHeight ? 142 : 166 }
    private var pitCardPaddingH: CGFloat { 16 }
    private var pitCardPaddingV: CGFloat { isCompactHeight ? 11 : 14 }
    private var pitCardsCenterY: CGFloat { pitCardsTopY + pitCardsHeight / 2 }
    /// 两张卡的主数值共用一套字号和顶部内边距，23 和 6 才会落在同一条基线上。
    private var pitMetricNumberSize: CGFloat { isCompactHeight ? 38 : 46 }

    private func departureBand(width: CGFloat) -> some View {
        let cardWidth = (width - 40 - pitCardSpacing) / 2
        return HStack(spacing: pitCardSpacing) {
            weatherCard.frame(width: cardWidth)
            companionCard.frame(width: cardWidth)
        }
        .padding(.horizontal, 20)
        .frame(width: width, height: pitCardsHeight)
        .position(x: width / 2, y: pitCardsCenterY)
    }

    private var pitCardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
    }

    /// 参考稿的冷白圆角卡：顶部近白、底部极浅冷灰，只靠明度和留白分层。
    private var encounterCardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous)
    }

    private var pitCardSurfaceTop: Color { Color.white }

    /// 参考稿的卡面是冷白，不是米色。底部只压一点点灰，让卡在纯白页面上有体积感。
    private var pitCardSurfaceBottom: Color {
        Color(red: 0.965, green: 0.968, blue: 0.973)
    }

    private func lightPitCardBackground() -> some View {
        encounterCardShape
            .fill(
                LinearGradient(
                    colors: [pitCardSurfaceTop, pitCardSurfaceBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
    }

    private var pitInk: Color {
        Color(red: 0.10, green: 0.10, blue: 0.11)
    }

    private var pitInkSecondary: Color {
        Color(red: 0.43, green: 0.44, blue: 0.46)
    }

    private var pitInkTertiary: Color {
        Color(red: 0.55, green: 0.56, blue: 0.58)
    }

    /// 参考稿的彩虹刻度条：只做视觉刻度，白色滑块对应真实比例。
    private func pitSpectrumBar(progress: Double) -> some View {
        GeometryReader { geo in
            let knob: CGFloat = isCompactHeight ? 11 : 13
            let travel = max(geo.size.width - knob, 1)
            let clamped = min(max(progress, 0), 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 0.18, green: 0.74, blue: 0.42), location: 0.00),
                                .init(color: Color(red: 0.58, green: 0.82, blue: 0.28), location: 0.20),
                                .init(color: Color(red: 0.95, green: 0.80, blue: 0.28), location: 0.38),
                                .init(color: Color(red: 0.96, green: 0.62, blue: 0.26), location: 0.54),
                                .init(color: Color(red: 0.88, green: 0.32, blue: 0.34), location: 0.70),
                                .init(color: Color(red: 0.63, green: 0.30, blue: 0.78), location: 0.86),
                                .init(color: Color(red: 0.26, green: 0.20, blue: 0.46), location: 1.00)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .overlay {
                        Capsule().strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5)
                    }

                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .overlay {
                        Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                    }
                    .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
                    .offset(x: travel * clamped)
            }
        }
        .frame(height: isCompactHeight ? 10 : 12)
    }

    private func pitCardBackground(_ colors: [Color]) -> some View {
        pitCardShape
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(alignment: .topTrailing) {
                // 原来是一枚 blur(12) 的白色圆做高光。首页同时有两张卡、
                // 每帧都要跑一次模糊；改成半径可控的径向渐变，观感一致，
                // 但滚动时不再触发离屏模糊。
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.38), Color.white.opacity(0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 60
                        )
                    )
                    .frame(width: 120, height: 120)
                    .offset(x: 46, y: -58)
            }
            .clipShape(pitCardShape)
            .overlay(pitCardShape.strokeBorder(Color.black.opacity(0.045), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 4)
    }

    // MARK: 天气卡

    private var weatherCardTitle: String {
        guard let weather else { return isRefreshingWeather ? "更新中" : "待更新" }
        if let text = weather.placeText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            return text
        }
        return weatherStyle.text
    }

    private var weatherCardAccessibilityLabel: String {
        guard let weather else { return "天气，未更新" }
        var parts = [
            "天气",
            "\(Int(weather.current.temperature2m.rounded()))度",
            weatherCardTitle,
            "体感 \(Int(weather.current.apparentTemperature.rounded()))度"
        ]
        if let warning = activeWeatherWarning {
            parts.append("气象预警，\(warning.title)")
        }
        return parts.joined(separator: "，")
    }

    private var weatherCard: some View {
        Button {
            showWeatherSheet = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .top, spacing: 0) {
                            Text(temperatureValueText)
                                .font(.system(size: pitMetricNumberSize, weight: .medium))
                                .foregroundStyle(pitInk)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .offset(x: -pitMetricNumberSize * 0.02)

                            Text("°")
                                .font(.system(size: isCompactHeight ? 20 : 24, weight: .medium))
                                .foregroundStyle(pitInk.opacity(0.9))
                                .padding(.top, 3)
                        }

                        Text(weatherCardTitle)
                            .font(.system(size: isCompactHeight ? 13 : 15, weight: .medium))
                            .foregroundStyle(pitInkSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        Text(weatherFeelsLineText)
                            .font(.system(size: isCompactHeight ? 10.5 : 12, weight: .regular))
                            .foregroundStyle(pitInkTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.68)
                    }

                    Spacer(minLength: 0)

                    weatherOrb
                        .offset(x: 3, y: -2)
                }

                Spacer(minLength: isCompactHeight ? 5 : 8)

                // 参考稿的彩色刻度条：当前湿度决定白色滑块位置。
                pitSpectrumBar(progress: weatherHumidityProgress)

                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(red: 0.25, green: 0.72, blue: 0.42))
                        .frame(width: 7, height: 7)

                    Text("湿度")
                        .font(.system(size: isCompactHeight ? 10.5 : 12, weight: .medium))
                        .foregroundStyle(pitInkSecondary)

                    Spacer(minLength: 0)

                    Text(weatherHumidityText)
                        .font(.system(size: isCompactHeight ? 10.5 : 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(pitInk)
                }
                .padding(.top, isCompactHeight ? 5 : 7)
            }
            .padding(.horizontal, pitCardPaddingH)
            .padding(.top, pitCardPaddingV)
            .padding(.bottom, isCompactHeight ? 11 : 14)
            .background(lightPitCardBackground())
            .clipShape(encounterCardShape)
            .shadow(color: Color.black.opacity(0.045), radius: 10, x: 0, y: 4)
            .contentShape(encounterCardShape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(weatherCardAccessibilityLabel)
            .accessibilityHint("查看天气详情")
        }
        .buttonStyle(IconPressStyle(pressedOpacity: 0.9))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var weatherFeelsLineText: String {
        guard let weather else { return "体感 —" }
        let feels = Int(weather.current.apparentTemperature.rounded())
        let wind = Int(weather.current.windSpeed10m.rounded())
        return "体感 \(feels)° · 风速 \(wind)km/h"
    }

    private var weatherHumidityProgress: Double {
        guard let weather else { return 0.45 }
        return min(max(weather.current.relativeHumidity2m / 100, 0), 1)
    }

    private var weatherHumidityText: String {
        guard let weather else { return "—" }
        return "\(Int(weather.current.relativeHumidity2m.rounded()))%"
    }

    /// 玻璃质感天气球：底色与图形都跟随实时天气和昼夜变化，
    /// 不再用固定的太阳图形表示所有天气。
    private var weatherOrb: some View {
        let orb: CGFloat = isCompactHeight ? 32 : 38
        let icon = orb * 0.54
        return ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: weatherOrbColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: orb, height: orb)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(0.62),
                            Color.white.opacity(0.12),
                            Color.clear
                        ],
                        center: UnitPoint(x: 0.28, y: 0.2),
                        startRadius: 0,
                        endRadius: orb * 0.72
                    )
                )
                .frame(width: orb, height: orb)

            Image(weatherStyle.icon)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: icon, height: icon)
                .foregroundStyle(Color.white)
                .shadow(color: Color.black.opacity(0.16), radius: 1.5, x: 0, y: 1)
                .id(weatherStyle.icon)
                .transition(.scale(scale: 0.82).combined(with: .opacity))
        }
        .frame(width: orb, height: orb)
        .clipShape(Circle())
        .overlay {
            Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.13), radius: 5, x: 0, y: 3)
        .opacity(weather == nil ? 0.65 : 1)
        .animation(.easeInOut(duration: 0.32), value: weather?.current.weatherCode)
        .animation(.easeInOut(duration: 0.32), value: weather?.current.isDay)
        .accessibilityHidden(true)
    }

    /// 不同天气给天气球一组有辨识度但不过分鲜艳的渐变。
    private var weatherOrbColors: [Color] {
        guard let weather else {
            return [
                Color(red: 0.76, green: 0.79, blue: 0.84),
                Color(red: 0.56, green: 0.60, blue: 0.66)
            ]
        }
        let isNight = weather.current.isDay.map { $0 == 0 } ?? WeatherVisuals.isNightNow()
        switch weather.current.weatherCode {
        case 0, 1:
            return isNight
                ? [Color(red: 0.43, green: 0.49, blue: 0.70), Color(red: 0.16, green: 0.20, blue: 0.34)]
                : [Color(red: 0.96, green: 0.72, blue: 0.30), Color(red: 0.86, green: 0.46, blue: 0.12)]
        case 2:
            return isNight
                ? [Color(red: 0.42, green: 0.49, blue: 0.68), Color(red: 0.20, green: 0.26, blue: 0.42)]
                : [Color(red: 0.53, green: 0.72, blue: 0.91), Color(red: 0.27, green: 0.47, blue: 0.72)]
        case 3:
            return [Color(red: 0.63, green: 0.68, blue: 0.75), Color(red: 0.38, green: 0.43, blue: 0.51)]
        case 45, 48:
            return [Color(red: 0.71, green: 0.74, blue: 0.79), Color(red: 0.48, green: 0.52, blue: 0.58)]
        case 51, 53, 55, 56, 57:
            return [Color(red: 0.50, green: 0.69, blue: 0.88), Color(red: 0.27, green: 0.46, blue: 0.70)]
        case 61, 63, 65, 66, 67, 80, 81, 82:
            return [Color(red: 0.38, green: 0.57, blue: 0.80), Color(red: 0.18, green: 0.34, blue: 0.57)]
        case 71, 73, 75, 77, 85, 86:
            return [Color(red: 0.66, green: 0.78, blue: 0.90), Color(red: 0.40, green: 0.57, blue: 0.75)]
        case 95, 96, 99:
            return [Color(red: 0.44, green: 0.40, blue: 0.63), Color(red: 0.20, green: 0.18, blue: 0.34)]
        default:
            return [Color(red: 0.63, green: 0.68, blue: 0.75), Color(red: 0.38, green: 0.43, blue: 0.51)]
        }
    }

    private var weatherLocationText: String {
        if locationDeniedForWeather { return "定位未开启" }
        let province = province?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let city = city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !city.isEmpty { return city }
        if !province.isEmpty { return province }
        return "当前位置"
    }

    private var weatherCompactTimeText: String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: .now)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    private var weatherCompactDateText: String {
        let parts = Calendar.current.dateComponents([.month, .day], from: .now)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }

    private var temperatureValueText: String {
        guard let weather else { return "—" }
        return "\(Int(weather.current.temperature2m.rounded()))"
    }

    private var weatherDateText: String {
        Date.now.formatted(
            Date.FormatStyle(date: .long, time: .omitted)
                .locale(Locale(identifier: "zh_CN"))
        )
    }

    private var weatherIconCream: Color {
        Color(red: 0.95, green: 0.89, blue: 0.81)
    }

    // MARK: 预估相遇

    /// 首页只展示聚合信号：片区 + 人数 + 少量匿名预设头像。
    /// 不出现姓名、精确距离、坐标或任何可点进个人主页的入口。
    private var companionRegion: NearbyActivityRegion? {
        nearby?.regions.first
    }

    private var companionAvatarSize: CGFloat { isCompactHeight ? 26 : 32 }

    /// 数字字形左侧自带 side bearing，按字号做 2% 的光学左移，
    /// 让数字墨迹和下方文案、头像的左边缘真正落在同一条线上。
    private var companionCountOpticalOffset: CGFloat {
        -pitMetricNumberSize * 0.02
    }

    /// 同一天、同一片区使用同一批匿名头像，跨天再自然换一组。
    /// 头像只用于表达「这里有人」，不对应任何可识别的真实用户。
    private var companionRiders: [RiderProfile] {
        guard let region = companionRegion else { return [] }
        let count = min(region.riderCount, 5)
        guard count > 0 else { return [] }
        let seed = companionSeed(for: region.id)
        return RiderDirectory.roster(
            routeId: nil,
            count: count,
            limit: 5,
            seedSalt: seed
        )
    }

    private func companionSeed(for text: String) -> UInt64 {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        let day = UInt64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 / 86_400)
        return hash &+ day
    }

    private var companionCountText: String {
        guard let region = companionRegion else { return "—" }
        return "\(region.riderCount)"
    }

    /// 目的地是随用户习惯变化的变量，用蓝色与固定的灰色引导词形成区分。
    private var companionVariableAccent: Color {
        Color(red: 0.04, green: 0.52, blue: 1.0)
    }

    private var companionDestinationRequest: DestinationRouteRequest? {
        guard let destination = frequentDestination else { return nil }
        let name = destination.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let source = currentCoordinate
        return DestinationRouteRequest(
            id: "destination-\(name)-\(destination.latitude ?? 0)-\(destination.longitude ?? 0)",
            destinationName: name,
            latitude: destination.latitude,
            longitude: destination.longitude,
            visitCount: destination.visitCount,
            routeIds: destination.routeIds,
            historyRides: destination.historyRides,
            sourceLatitude: source?.latitude,
            sourceLongitude: source?.longitude
        )
    }

    private var companionRegionCopy: Text {
        let destination = frequentDestination?.name
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !destination.isEmpty else {
            return Text("前往常去目的地")
                .foregroundStyle(pitInkSecondary)
        }
        return Text("若此时前往 ")
            .foregroundStyle(pitInkSecondary)
            + Text(destination)
                .foregroundStyle(companionVariableAccent)
    }

    private var companionAccessibilityLabel: String {
        let destination = frequentDestination.map { "，常去目的地 \($0.name)" } ?? ""
        guard let region = companionRegion else {
            return "预估相遇，附近暂无同路骑手\(destination)"
        }
        return "预估相遇，\(region.region)，\(region.riderCount) 位骑手，匿名聚合\(destination)"
    }

    private var companionCard: some View {
        Button {
            if let request = companionDestinationRequest {
                destinationRouteRequest = request
                return
            }
            guard let region = companionRegion else {
                showsNearbyMap = true
                return
            }
            onOpenNearbyRegion(region.province, region.city)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // 主数字和天气卡同字号、同顶距，「6」和「23」落在同一条基线上。
                HStack(alignment: .lastTextBaseline, spacing: isCompactHeight ? 9 : 12) {
                    Text(companionCountText)
                        .font(.system(size: pitMetricNumberSize, weight: .medium))
                        .foregroundStyle(pitInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .tracking(-2)
                        .offset(x: companionCountOpticalOffset)

                    Text("预计相遇")
                        .font(.system(size: isCompactHeight ? 11 : 12.5, weight: .regular))
                        .foregroundStyle(pitInkSecondary)
                        .lineLimit(1)
                        // 中文字形本身会落到基线下方，按参考稿再抬 4pt，
                        // 让说明文字贴在数字脚部上方而不是掉到数字下面。
                        .offset(y: isCompactHeight ? -3.5 : -4.5)

                    Spacer(minLength: 0)
                }

                Spacer(minLength: isCompactHeight ? 8 : 12)

                // 头像跟在主数值下方，作为「路上这些人」的视觉补充。
                companionRiderStrip
                    .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: isCompactHeight ? 6 : 8)

                companionRegionCopy
                    .font(.system(size: isCompactHeight ? 11 : 12.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .tracking(-0.2)
            }
            .padding(.horizontal, pitCardPaddingH)
            .padding(.top, pitCardPaddingV)
            .padding(.bottom, isCompactHeight ? 10 : 12)
            .background(lightPitCardBackground())
            .clipShape(encounterCardShape)
            .shadow(color: Color.black.opacity(0.045), radius: 10, x: 0, y: 4)
            .contentShape(encounterCardShape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(companionAccessibilityLabel)
            .accessibilityHint(companionAccessibilityHint)
        }
        .buttonStyle(IconPressStyle(pressedOpacity: 0.9))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var companionAccessibilityHint: String {
        if companionDestinationRequest != nil {
            return "查看去目的地的路线与历史相遇"
        }
        return companionRegion == nil ? "打开附近骑行动态地图" : "打开该片区的路线合集"
    }

    @ViewBuilder
    private var companionRiderStrip: some View {
        if companionRiders.isEmpty {
            Circle()
                .stroke(Color.black.opacity(0.14), lineWidth: 1)
                .frame(width: companionAvatarSize, height: companionAvatarSize)
                .overlay {
                    Image(systemName: "figure.outdoor.cycle")
                        .font(.system(size: companionAvatarSize * 0.42, weight: .medium))
                        .foregroundStyle(Color.black.opacity(0.30))
                }
        } else {
            // 参考稿是一排几乎相切的头像，不是一串叠在一起的徽章。
            // 用白色描边代替 padding，描边不占布局宽度，头像可以排得更开。
            HStack(spacing: isCompactHeight ? -6 : -7) {
                ForEach(companionRiders) { rider in
                    RiderAvatarView(profile: rider, size: companionAvatarSize)
                        .overlay {
                            Circle().stroke(Color.white, lineWidth: 2)
                        }
                }
            }
        }
    }

    // MARK: 油价卡

    private var fuelAccent: Color {
        Color(red: 0.62, green: 0.42, blue: 0.10)
    }

    /// 与详情页同一套六个月参考价：卡内只画当前标号，切换档位时柱形整组替换。
    private var fuelHistory: [FuelHistoryMonth] {
        guard let fuel else { return [] }
        return FuelHistory.sixMonths(endingAt: fuel)
    }

    private var fuelCardDetail: String {
        guard fuel != nil else { return "待更新" }
        return "近半年走势"
    }

    private var fuelCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 与天气卡同一骨架：左侧大字读数、右侧标号徽标同处底部基线。
            // 左右滑动只换标号，纵向滚动仍归外层页面，避免嵌套手势抢动。
            ScrollView(.horizontal, showsIndicators: false) {
                // 只有三个标号，用 HStack 一次布完；LazyHStack 在这种情况下
                // 反而会在滑动时反复做布局和可见性判断。
                HStack(spacing: 0) {
                    ForEach([92, 95, 98], id: \.self) { grade in
                        fuelPricePage(grade)
                            .containerRelativeFrame(.horizontal)
                            .frame(height: 34, alignment: .bottom)
                            .id(grade)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(FlickPagingBehavior(tracker: fuelPagerTracker))
            .pagingCoordinateSpace()
            .scrollPosition(id: fuelPagerSelection)
            .pagingOffsetTracking(fuelPagerTracker)
            .scrollIndicators(.hidden)
            .frame(height: 34)

            HStack(spacing: 6) {
                Text(fuelCardDetail)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 0)

                fuelGradeDots
            }
            .frame(height: 14)
            .padding(.top, 2)

            Spacer(minLength: 0)

            // 与天气卡同一条底部图表带：横向出血，柱子留在 12pt 安全区内。
            fuelMiniBars
                .frame(height: 40)
                .padding(.horizontal, -12)
                .padding(.top, 2)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(pitCardShape)
        .background(pitCardBackground([
            Color(red: 1.0, green: 0.975, blue: 0.925),
            Color(red: 1.0, green: 0.930, blue: 0.805)
        ]))
        .contentShape(pitCardShape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(fuelPrice == nil
                            ? "今日油价，未更新"
                            : "今日油价，\(fuelLabel)，\(fuelPrimary)元每升")
        .accessibilityHint("左右滑动切换标号，轻点价格查看近六个月趋势")
        .accessibilityAction(named: Text("查看油价详情")) { showFuelSheet = true }
    }

    /// 单页价格：点价格进详情，横向手势交给外层 ScrollView。
    private func fuelPricePage(_ grade: Int) -> some View {
        Button {
            showFuelSheet = true
        } label: {
            HStack(alignment: .bottom, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(fuelPrice(for: grade).map { String(format: "%.2f", $0) } ?? "—")
                        .font(NumericType.display(fuelPrice(for: grade) == nil ? 22 : 30))
                        .foregroundStyle(fuelPrice(for: grade) == nil ? Theme.textSecondary : Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    if fuelPrice(for: grade) != nil {
                        Text("元/L")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Spacer(minLength: 0)

                Text("\(grade)#")
                    .font(NumericType.display(9.5, bold: true))
                    .foregroundStyle(fuelAccent)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .frame(height: 19)
                    .background(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(fuelAccent.opacity(0.10))
                    )
                    .padding(.bottom, 5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(grade)号汽油，\(fuelPrice(for: grade).map { String(format: "%.2f", $0) } ?? "未更新")元每升")
        .accessibilityHint("查看近六个月油价趋势")
        .accessibilityAddTraits(fuelGrade == grade ? .isSelected : [])
    }

    /// 六个月六根柱：柱宽收窄、留白放大，当月实色其余淡化，
    /// 底部切平贴在同一条基线上，和天气卡曲线的落点对齐。
    @ViewBuilder
    private var fuelMiniBars: some View {
        let months = fuelHistory
        let values = months.compactMap { $0.prices[fuelGrade] }
        let low = values.min() ?? 0
        let span = max((values.max() ?? 0) - low, 0.01)

        if !months.isEmpty {
            GeometryReader { geo in
                let inset: CGFloat = 12
                let gap: CGFloat = 7
                let usable = max(geo.size.width - inset * 2, 1)
                let barWidth = max(4, (usable - gap * 5) / 6)
                // 与天气卡共用同一条基线：都停在卡片底边上 2pt 处。
                let bandHeight = max(geo.size.height - 2, 1)

                ZStack(alignment: .bottom) {
                    // 出血到卡片两角的极浅基线，两卡底部读起来是同一条坐标轴。
                    Capsule()
                        .fill(Color.black.opacity(0.05))
                        .frame(height: 1)

                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(Array(months.enumerated()), id: \.element.id) { index, month in
                            let price = month.prices[fuelGrade]
                            let normalized = price.map { min(max(($0 - low) / span, 0), 1) } ?? 0
                            let barHeight = price == nil
                                ? 3
                                : 15 + CGFloat(normalized) * max(bandHeight - 15, 1)
                            let isCurrent = index == months.count - 1

                            UnevenRoundedRectangle(
                                topLeadingRadius: 3,
                                bottomLeadingRadius: 0.5,
                                bottomTrailingRadius: 0.5,
                                topTrailingRadius: 3,
                                style: .continuous
                            )
                            .fill(
                                LinearGradient(
                                    colors: isCurrent
                                        ? [fuelAccent.opacity(0.84), fuelAccent.opacity(1.0)]
                                        : [fuelAccent.opacity(0.30), fuelAccent.opacity(0.43)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: barWidth, height: barHeight)
                        }
                    }
                    .frame(width: usable, height: bandHeight, alignment: .bottom)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                // 与天气曲线的基线重合：两者都停在卡片底边上 2pt 处。
                .offset(y: -2)
            }
            .accessibilityHidden(true)
        }
    }

    /// 三档指示沿用首页车辆分页器的语言：当前档是一小段实心胶囊，其余是圆点。
    /// 点胶囊同样能跳档，滑动失败时仍有可点的备选入口。
    private var fuelGradeDots: some View {
        HStack(spacing: 5) {
            ForEach([92, 95, 98], id: \.self) { grade in
                Button {
                    guard fuelGrade != grade else { return }
                    withAnimation(.easeOut(duration: 0.18)) { fuelGrade = grade }
                    Haptics.selection()
                } label: {
                    Capsule(style: .continuous)
                        .fill(grade == fuelGrade
                              ? Theme.textPrimary
                              : Theme.textTertiary.opacity(0.24))
                        .frame(width: grade == fuelGrade ? 11 : 5, height: 5)
                        .frame(width: 11, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(grade)号汽油")
                .accessibilityAddTraits(fuelGrade == grade ? .isSelected : [])
            }
        }
        .padding(.trailing, -3)
    }

    private func fuelBarHeight(for grade: Int) -> CGFloat {
        guard fuel != nil, let price = fuelPrice(for: grade) else { return 0 }
        guard let range = fuelPriceRange, range.max - range.min > 0.001 else { return 16 }
        let normalized = (price - range.min) / (range.max - range.min)
        return 9 + CGFloat(normalized) * 14
    }

    private func metricTile<Chart: View>(
        value: String,
        unit: String?,
        label: String,
        accessibilityName: String? = nil,
        action: @escaping () -> Void,
        accessibilityDetail: String? = nil,
        @ViewBuilder chart: () -> Chart
    ) -> some View {
        let spokenName = accessibilityName ?? label
        return Button(action: action) {
            VStack(spacing: 0) {
                chart()
                    .frame(height: 44)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(NumericType.display(19))
                        .foregroundStyle(Theme.textPrimary)
                    if let unit, value != "—" {
                        Text(unit)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if !label.isEmpty {
                        Text(label)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 9)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            // 详情与数值之间必须有停顿：天气瓦片带预警时原来念成
            // 「…空气重污染橙色预警3°」，预警正文和温度黏成一个词。
            .accessibilityLabel("\(spokenName)\(accessibilityDetail.map { "，\($0)" } ?? "")，\(value)\(unit ?? "")")
            .accessibilityHint("查看\(spokenName)详情")
        }
        // 数据块能点开详情，但之前按下没有任何反馈；
        // 与「我的」页账簿行用同一套浅底按压，全站可点区域的手感才一致。
        .buttonStyle(RowPressStyle())
    }

    /// 选中标号保持黑色，其余压成浅灰；轨道始终保留，
    /// 没有报价时就是一张空柱图，而不是三颗来历不明的点。
    private var fuelTile: some View {
        VStack(spacing: 0) {
            // 三档平分整列宽度：此前 28pt 宽 + 8pt 间距，最右侧很难点到。
            HStack(alignment: .bottom, spacing: 0) {
                ForEach([92, 95, 98], id: \.self) { grade in
                    Button {
                        if fuelGrade == grade {
                            showFuelSheet = true
                        } else {
                            withAnimation(.easeOut(duration: 0.16)) { fuelGrade = grade }
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Spacer(minLength: 0)
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Theme.textTertiary.opacity(0.06))
                                    .frame(width: 12, height: 28)
                                if fuelBarHeight(for: grade) > 0 {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(fuelGrade == grade
                                              ? Theme.textPrimary
                                              : Theme.textTertiary.opacity(0.22))
                                        .frame(width: 12, height: fuelBarHeight(for: grade))
                                }
                            }
                            .frame(width: 12, height: 28, alignment: .bottom)
                            Text("\(grade)#")
                                .font(NumericType.display(9.5))
                                .foregroundStyle(fuelGrade == grade ? Theme.textPrimary : Theme.textTertiary)
                        }
                        // 三档均分瓦片宽度：固定 40pt 在 SE（每列约 37pt）会横向溢出，
                        // 98# 紧贴天气瓦片；改成均分既对齐又不挤。高度 48pt 让纵向更好点。
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .bottom)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                    .accessibilityLabel("\(grade)号汽油")
                    .accessibilityAddTraits(fuelGrade == grade ? [.isButton, .isSelected] : .isButton)
                }
            }
            .frame(height: 48)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(fuelPrimary)
                    .font(NumericType.display(fuelPrice == nil ? 14 : 19, bold: fuelPrice != nil))
                    .foregroundStyle(fuelPrice == nil ? Theme.textSecondary : Theme.textPrimary)
            }
            .padding(.top, 9)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        // 三列里另外两块是 Button（已经自带浅底按压），油价这块内嵌三档按钮，
        // 只能用不接管手势的方式补同样的按压底色，否则只有它按下去没反应。
        .tilePressHighlight()
        .onTapGesture { showFuelSheet = true }
        // 三档标号在油价面板里也能选，瓦片本身合成一个按钮即可；
        // 用 .contain 时子按钮进不了读屏焦点链。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fuelPrice == nil
                            ? "今日油价，未更新"
                            : "今日油价，\(fuelLabel)，\(fuelPrimary)元每升")
        .accessibilityHint("查看油价详情")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { showFuelSheet = true }
    }

    /// 有逐小时数据时画「前后 4 小时」的气温曲线；没有 hourly 才退回天气图标。
    /// 当前整点用空心圆标记，曲线两角标出前后端点温度，大数字仍是当前温度。
    private var weatherGauge: some View {
        ZStack(alignment: .topTrailing) {
            if let curve = weatherCurveData {
                weatherCurve(curve)
            } else {
                Image(weatherStyle.icon)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 27, height: 27)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if activeWeatherWarning != nil {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 13, height: 13)
                    .background(weatherWarningColor)
                    .clipShape(Circle())
                    .offset(x: 1, y: 3)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 44)
    }

    private func weatherCurve(_ data: WeatherCurveData) -> some View {
        GeometryReader { geo in
            let points = weatherCurvePoints(data.temps, size: geo.size)
            ZStack(alignment: .topLeading) {
                weatherAreaPath(points, baseline: geo.size.height - 14)
                    .fill(Theme.textPrimary.opacity(0.045))

                weatherLinePath(points)
                    .stroke(
                        Theme.textPrimary,
                        style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round)
                    )

                // 当前整点：空心圆 + 上方短线，和参考图的「现在」标记一致。
                if data.currentIndex < points.count {
                    let point = points[data.currentIndex]
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(Theme.textPrimary, lineWidth: 1.7))
                        .frame(width: 9, height: 9)
                        .position(point)
                    Capsule()
                        .fill(Theme.textPrimary)
                        .frame(width: 1.2, height: 5.5)
                        .position(x: point.x, y: max(3, point.y - 8.5))
                }

                // 两端温度压在曲线下方两角，代替额外一行说明文字。
                Text(weatherTempLabel(data.temps[0]))
                    .font(NumericType.display(9.5, bold: false))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(y: geo.size.height - 13)
                Text(weatherTempLabel(data.temps[data.temps.count - 1]))
                    .font(NumericType.display(9.5, bold: false))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(y: geo.size.height - 13)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        // 左右各留 5pt：曲线永远待在自己的列里，不会压到相邻列。
        .padding(.horizontal, 5)
        .accessibilityHidden(true)
    }

    private func weatherCurvePoints(_ temps: [Double], size: CGSize) -> [CGPoint] {
        guard let low = temps.min(), let high = temps.max(), temps.count > 1 else { return [] }
        let span = max(high - low, 1)
        // 左右各留 5pt：当前点圆圈半径 4.5pt，落在两端时也不会被裁掉。
        let usableWidth = max(1, size.width - 10)
        // 顶部留 12pt 给「现在」短线，底部留 14pt 给两端温度。
        let top: CGFloat = 12
        let bottom = max(top + 1, size.height - 14)
        return temps.enumerated().map { index, temp in
            let x = 5 + CGFloat(index) / CGFloat(temps.count - 1) * usableWidth
            let y = top + (1 - CGFloat((temp - low) / span)) * (bottom - top)
            return CGPoint(x: x, y: y)
        }
    }

    private func weatherTempLabel(_ temp: Double) -> String {
        "\(Int(temp.rounded()))°"
    }

    /// 自然三次样条：曲率也连续（C2），比 Catmull-Rom 少一点平台段的「折一下」。
    /// 9 个点等距，直接解三对角方程求每个点的二阶导，再转成贝塞尔控制点。
    private func weatherLinePath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard points.count > 1 else {
            if let first = points.first { path.move(to: first) }
            return path
        }
        let n = points.count
        let h = points[1].x - points[0].x
        guard h > 0 else {
            path.move(to: points[0])
            path.addLine(to: points[n - 1])
            return path
        }

        // 自然边界：首尾二阶导为 0；内部点满足 M[i-1] + 4M[i] + M[i+1] = 6·Δ²y/h²。
        var second = [CGFloat](repeating: 0, count: n)
        if n > 2 {
            var upper = [CGFloat](repeating: 1, count: n)
            var rhs = [CGFloat](repeating: 0, count: n)
            for i in 1..<(n - 1) {
                let ddy = points[i + 1].y - 2 * points[i].y + points[i - 1].y
                rhs[i] = 6 * ddy / (h * h)
            }
            // Thomas 消元；a=1、b=4、c=1。
            for i in 1..<(n - 1) {
                let factor = 1 / (4 - (i == 1 ? 0 : upper[i - 1]))
                upper[i] = factor
                rhs[i] = (rhs[i] - (i == 1 ? 0 : rhs[i - 1])) * factor
            }
            for i in stride(from: n - 2, through: 1, by: -1) {
                second[i] = rhs[i] - upper[i] * second[i + 1]
            }
        }

        path.move(to: points[0])
        for i in 0..<(n - 1) {
            let p1 = points[i]
            let p2 = points[i + 1]
            let slope = (p2.y - p1.y) / h
            let startSlope = slope - h * (2 * second[i] + second[i + 1]) / 6
            let endSlope = slope + h * (second[i] + 2 * second[i + 1]) / 6
            let control1 = CGPoint(x: p1.x + h / 3, y: p1.y + h / 3 * startSlope)
            let control2 = CGPoint(x: p2.x - h / 3, y: p2.y - h / 3 * endSlope)
            path.addCurve(to: p2, control1: control1, control2: control2)
        }
        return path
    }

    private func weatherAreaPath(_ points: [CGPoint], baseline: CGFloat) -> Path {
        var path = weatherLinePath(points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: baseline))
        path.addLine(to: CGPoint(x: first.x, y: baseline))
        path.closeSubpath()
        return path
    }

    private var activeWeatherWarning: WeatherWarning? {
        weather?.warnings?.first
    }

    private var weatherWarningColor: Color {
        guard let warning = activeWeatherWarning else { return Theme.textPrimary }
        switch warning.severityColor {
        case "Yellow": return Color(red: 0xE6 / 255, green: 0xA5 / 255, blue: 0x00 / 255)
        case "Orange": return Color(red: 0xF2 / 255, green: 0x7A / 255, blue: 0x00 / 255)
        case "Red", "Black": return Theme.danger
        default: return Color(red: 0x2F / 255, green: 0x6F / 255, blue: 0xD8 / 255)
        }
    }

    private var weatherAccessibilityDetail: String? {
        guard weather != nil else { return nil }
        var parts = [weatherStyle.text]
        if let warning = activeWeatherWarning {
            parts.append("有气象预警：\(warning.title)")
        }
        return parts.joined(separator: "，")
    }

    // MARK: - 附近骑行动态

    private var nearbyFooterHeight: CGFloat { isCompactHeight ? 54 : 58 }
    /// 地图区吃掉卡片剩余高度；隐私开关保持一行，不参与地图缩放。
    private var nearbyMapHeight: CGFloat { nearbyCardHeight - nearbyFooterHeight }
    private var nearbyMapBackground: Color { Color(red: 0.96, green: 0.955, blue: 0.94) }

    private func nearbyActivityBoard(width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
        return VStack(spacing: 0) {
            nearbyMapArea
                .frame(height: nearbyMapHeight)
                .clipped()
                // MapKit 原生图层不吃 clipShape：用同色遮罩补出卡片上方的两个圆角。
                .overlay { NearbyMapCornerCover(cornerRadius: Radius.xl) }

            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
            nearbyPrivacyRow
                .frame(height: nearbyFooterHeight - 1)
        }
        .frame(width: width - 40, height: nearbyCardHeight)
        .background(shape.fill(Color.white))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.hairlineStrong, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.035), radius: 12, x: 0, y: 5)
    }

    /// 缩略地图只回答「这片区域大概在哪」：中心永远是自己，
    /// 不画任何其他骑手点，也不显示精确距离和坐标。
    private var nearbyMapArea: some View {
        ZStack {
            if let coordinate = currentCoordinate {
                // 缩略图禁用一切交互，镜头中心就是自己。定位点画在 Map 外层：
                // 避免在卫星图层里被底图吞掉。
                //
                // 首页内嵌的是静态缩略图，而不是常驻的 MapKit 视图：地图缩略图
                // 本来就不接受手势，但常驻 Map 会在纵向滚动时持续参与合成，
                // 整页滚动会发涩。这里改用
                // MKMapSnapshotter 渲染一张位图，滚动时只做普通图片合成。
                NearbyMapThumbnail(
                    coordinate: coordinate,
                    layer: nearbyMapLayer
                )
                    .overlay {
                        nearbySelfMarker
                            .allowsHitTesting(false)
                    }
                    .background(nearbyMapBackground)
                    .accessibilityLabel("\(currentPlaceText)附近骑行动态地图")
            } else {
                nearbyMapPlaceholder
            }

            // 地图本身是整块可点区域：点击进入全屏地图，而不是直接跳路线列表。
            // 图层菜单和右侧片区胶囊在它上层，仍各自保留自己的点击。
            Button(action: openNearbyMap) {
                Color.clear
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("全屏查看\(currentPlaceText)附近骑行动态地图")
            .accessibilityHint("打开可缩放、可切换图层的全屏地图")

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    nearbyPlaceChip
                        // 定位胶囊只是标注，点击应穿透到下面的地图按钮。
                        .allowsHitTesting(false)
                    nearbyMapLayerMenu
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            VStack(alignment: .trailing, spacing: 6) {
                nearbyRegionPills
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }

    /// 自己的位置点：白圈 + 蓝点，和系统地图的「当前位置」同一套语言。
    private var nearbySelfMarker: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: 22, height: 22)
                .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 1)
            Circle()
                .fill(Color(red: 0.04, green: 0.52, blue: 1.0))
                .frame(width: 13, height: 13)
        }
        .accessibilityLabel("你的位置")
    }

    private var nearbyPlaceChip: some View {
        HStack(spacing: 4) {
            Image(systemName: "location.fill")
                .font(.system(size: 8.5, weight: .semibold))
            Text(currentPlaceText)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(locationDeniedForWeather ? Theme.danger : Theme.textPrimary)
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(Color.white.opacity(0.94))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.12), radius: 5, x: 0, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("当前位置，\(currentPlaceText)")
    }

    /// 缩略图也要能看出底图语言：浅色克制、深色专注、标准清楚、卫星适合确认地形。
    /// 选择写入 AppStorage，下次打开首页仍保持用户上次选的图层。
    private var nearbyMapLayerMenu: some View {
        Menu {
            ForEach(WellwayMapLayer.allCases) { layer in
                Button {
                    guard layer != nearbyMapLayer else { return }
                    Haptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        nearbyMapLayerRawValue = layer.rawValue
                    }
                } label: {
                    Label(
                        layer.title,
                        systemImage: layer == nearbyMapLayer ? "checkmark" : layer.icon
                    )
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(nearbyMapLayer.title)
                    .font(.system(size: 10.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Color.white.opacity(0.94))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.12), radius: 5, x: 0, y: 2)
        }
        .accessibilityLabel("地图图层")
        .accessibilityValue(nearbyMapLayer.title)
        .accessibilityHint("切换浅色、深色、标准或卫星地图")
    }

    /// 片区胶囊只写「地名 + 人数」，不出现头像、昵称、精确距离。
    /// 点胶囊进该片区路线合集，而不是任何人的主页。
    @ViewBuilder
    private var nearbyRegionPills: some View {
        if let snapshot = nearby, !snapshot.regions.isEmpty {
            ForEach(Array(snapshot.regions.prefix(2))) { region in
                Button {
                    Haptics.selection()
                    onOpenNearbyRegion(region.province, region.city)
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Theme.success)
                            .frame(width: 6, height: 6)
                        Text(nearbyRegionTitle(region.region))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(region.riderCount) 位在骑")
                            .font(NumericType.display(10.5, bold: false))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(Color.white.opacity(0.94))
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
                    .shadow(color: Color.black.opacity(0.12), radius: 5, x: 0, y: 2)
                }
                .buttonStyle(IconPressStyle(pressedOpacity: 0.7))
                .accessibilityLabel(nearbyRegionAccessibilityLabel(region))
                .accessibilityHint("打开该片区的路线合集")
            }
        } else if nearby == nil {
            nearbyStatusPill("正在聚合…", loading: true)
        } else {
            nearbyStatusPill("暂时没有在骑的摩友", loading: false)
        }
    }

    private func nearbyStatusPill(_ text: String, loading: Bool) -> some View {
        HStack(spacing: 6) {
            if loading {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Circle()
                    .fill(Theme.textTertiary)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .frame(height: 27)
        .background(Color.white.opacity(0.94))
        .clipShape(Capsule())
        .shadow(color: Color.black.opacity(0.12), radius: 5, x: 0, y: 2)
    }

    /// 没有定位时不用假地图，明确告诉用户地图依赖定位。
    private var nearbyMapPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.94, green: 0.96, blue: 0.94),
                         Color(red: 0.97, green: 0.97, blue: 0.95)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 6) {
                Image(systemName: "location.slash")
                    .font(.system(size: 20, weight: .medium))
                Text("开启定位，看看附近谁在路上")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Theme.textTertiary)
        }
    }

    private var nearbyPrivacyRow: some View {
        Toggle(isOn: nearbyShareBinding) {
            VStack(alignment: .leading, spacing: 1) {
                Text(nearbyShareSaving ? "正在保存…" : "参与附近动态")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(nearbyNotice ?? "只显示片区人数，不展示身份、坐标和距离")
                    .font(.system(size: 10))
                    .foregroundStyle(nearbyNotice == nil ? Theme.textTertiary : Theme.danger)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .tint(Theme.textPrimary)
        .disabled(nearbyShareSaving)
        .padding(.horizontal, 16)
    }

    private var nearbyShareBinding: Binding<Bool> {
        Binding(get: { nearbyShareEnabled }, set: { newValue in
            guard newValue != nearbyShareEnabled, !nearbyShareSaving else { return }
            Haptics.selection()
            if GaragePreviewData.isActive {
                nearbyShareEnabled = newValue
                return
            }
            let previous = nearbyShareEnabled
            nearbyShareEnabled = newValue
            nearbyShareSaving = true
            Task {
                let saved = await auth.updateNearbyShareEnabled(newValue)
                nearbyShareSaving = false
                if saved {
                    showNearbyNotice(newValue ? "已参与，仅显示片区人数" : "已退出附近动态")
                    await loadNearbyActivity(force: true)
                } else {
                    nearbyShareEnabled = previous
                    showNearbyNotice("隐私设置未保存，请稍后重试")
                }
            }
        })
    }

    private func showNearbyNotice(_ text: String) {
        nearbyNotice = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if nearbyNotice == text { nearbyNotice = nil }
        }
    }

    private func nearbyRegionTitle(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = ["特别行政区", "维吾尔自治区", "壮族自治区", "回族自治区",
                        "自治区", "自治州", "自治县", "地区", "盟", "省", "市", "区", "县"]
        for suffix in suffixes where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            break
        }
        if let range = text.range(of: "(?:[\\u4e00-\\u9fa5]{1,3}族)+$", options: .regularExpression) {
            text.removeSubrange(range)
        }
        guard !text.isEmpty else { return raw }
        return text.hasSuffix("片区") ? text : text + "片区"
    }

    private func nearbyRegionAccessibilityLabel(_ region: NearbyActivityRegion) -> String {
        var parts = [nearbyRegionTitle(region.region), "\(region.riderCount) 位摩友正在骑行"]
        if region.recentCheckin { parts.append("刚刚有人完成打卡") }
        return parts.joined(separator: "，")
    }

    /// 点缩略地图进入全屏地图；片区路线入口仍由右侧胶囊和全屏地图里的片区行提供。
    private func openNearbyMap() {
        Haptics.selection()
        showsNearbyMap = true
    }

    // MARK: - 上次骑行

    /// 短屏单行摘要：左「上次骑行」标签 + 路线名，右侧距离/状态 + 箭头。
    /// 与完整版同一去处（打开骑行记录），只是省掉缩略图和三项统计。
    private func compactLastRideRow(width: CGFloat) -> AnyView {
        let ride = currentVehicle.flatMap { recentRidesByVehicle[$0.id] }
        let loaded = recentRidesLoaded
        let hasTrack = ride?.hasRecordedTrack ?? false
        let title: String = {
            guard let ride else { return loaded ? "这辆车还没有骑行记录" : "载入中" }
            return ride.displayName
        }()
        let distance: String? = {
            guard let ride, ride.hasRecordedTrack else { return nil }
            return String(format: "%.1f km", Double(ride.distanceM) / 1000)
        }()

        return AnyView(Button {
            showRecords = true
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("上次骑行")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if ride != nil, !hasTrack {
                            rideStatusChip("轨迹未记录")
                            if isShortRide(ride, seconds: ride?.durationS) {
                                rideStatusChip("短行程")
                            }
                        }
                    }
                }
                Spacer(minLength: 8)
                if let distance {
                    Text(distance)
                        .font(NumericType.display(13))
                        .foregroundStyle(Theme.textPrimary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.chevron)
            }
            .padding(.horizontal, 20)
            .frame(width: width, height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("上次骑行，" + title
                            + (distance.map { "，" + $0 } ?? "")
                            + (ride != nil && !hasTrack ? "，轨迹未记录" : ""))
        .accessibilityHint("打开骑行记录")
        .position(x: width / 2, y: lastRideLayout.rowY))
    }

    private func lastRideRow(width: CGFloat) -> AnyView {
        let ride = currentVehicle.flatMap { recentRidesByVehicle[$0.id] }
        let distance = ride.map { Double($0.distanceM) / 1000 } ?? currentStats.totalKm
        let seconds = ride?.durationS ?? (ride == nil ? currentStats.totalSeconds : nil)
        let hasTrack = ride?.hasRecordedTrack ?? false

        if ride == nil && !recentRidesLoaded {
            return AnyView(
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .fill(Theme.lightField)
                            .frame(width: 64, height: 64)
                        VStack(alignment: .leading, spacing: 7) {
                            RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                .fill(Theme.hairline)
                                .frame(width: 120, height: 12)
                            RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                .fill(Theme.hairline.opacity(0.6))
                                .frame(width: 74, height: 10)
                        }
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 20)
                }
                .frame(width: width, height: lastRideLayout.rowHeight, alignment: .top)
                .position(x: width / 2, y: lastRideLayout.rowY)
                .accessibilityLabel("正在载入上次骑行")
            )
        }

        // 这一行看起来就是可点的一条记录，但之前只有右上角「查看记录」能点，
        // 用户点正文没有任何反馈。整行跳到记录列表，与右上角同一去处。
        return AnyView(Button {
            showRecords = true
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    routeThumb(ride)
                        .frame(width: 64, height: 64)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(ride?.displayName ?? "这辆车还没有骑行记录")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(lastRideSubtitle(ride, seconds: seconds))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                        if ride != nil, !hasTrack {
                            HStack(spacing: 5) {
                                rideStatusChip("轨迹未记录")
                                if isShortRide(ride, seconds: seconds) {
                                    rideStatusChip("短行程")
                                }
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    if ride != nil {
                        if hasTrack {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(String(format: "%.1f", distance))
                                    .font(NumericType.display(20))
                                    .foregroundStyle(Theme.textPrimary)
                                Text("km")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.chevron)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(lastRideAccessibilityLabel(ride, seconds: seconds))

            }
            .padding(.horizontal, 20)
            // 64pt 缩略图 + 上下各 6pt；三项极速/均速留在记录页，首页只保留时长。
            .frame(width: width, height: lastRideLayout.rowHeight, alignment: .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("打开骑行记录")
        .position(x: width / 2, y: lastRideLayout.rowY))
    }

    private func rideStatusChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background(Theme.lightField)
            .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
    }

    private func isShortRide(_ ride: RecentRide?, seconds: Int?) -> Bool {
        guard let ride, !ride.hasRecordedTrack, let seconds else { return false }
        return seconds > 0 && seconds < 120
    }

    private func routeThumb(_ ride: RecentRide?) -> some View {
        // 只有真实轨迹才画线。没有轨迹时画一条假虚线会被读成「路线已记录」，
        // 这里直接给 GPS 关闭的图形状态，和文字 chip 说同一件事。
        let hasTrack = ride?.hasRecordedTrack ?? false
        let points = thumbPoints(for: ride)
        return ZStack {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(Theme.lightField)

            if hasTrack, points.count >= 2 {
                MiniRouteThumb(points: points, tint: Theme.routeSignal, dashed: false)
            } else if !hasTrack, ride != nil {
                Image(systemName: "location.slash")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Theme.textTertiary.opacity(0.9))
            } else {
                Image(systemName: "map")
                    .font(.system(size: 19, weight: .light))
                    .foregroundStyle(Theme.textTertiary.opacity(0.85))
            }
        }
    }

    /// 把 checkpoint 经纬度归一化成 0…1 的缩略图坐标(取不到就返回空)
    private func thumbPoints(for ride: RecentRide?) -> [CGPoint] {
        guard let routeId = ride?.routeId,
              let list = checkpointsByRoute[routeId] else { return [] }
        let coords = list
            .sorted { $0.seq < $1.seq }
            .compactMap { checkpoint -> (Double, Double)? in
                guard let coordinate = checkpoint.wgsLatLng else { return nil }
                let lat = coordinate.lat
                let lng = coordinate.lng
                return (lat, lng)
            }
        guard coords.count >= 2 else { return [] }
        let lats = coords.map { $0.0 }
        let lngs = coords.map { $0.1 }
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLng = lngs.min(), let maxLng = lngs.max() else { return [] }
        let spanLat = max(maxLat - minLat, 1e-6)
        let spanLng = max(maxLng - minLng, 1e-6)
        return coords.map { coord in
            CGPoint(
                x: (coord.1 - minLng) / spanLng,
                y: 1 - (coord.0 - minLat) / spanLat
            )
        }
    }

    // MARK: - CTA

    /// 底部主行动(常驻在 Tab 栏上方)
    private var ctaBar: some View {
        primaryBar(title: "开始骑行", action: onPickDestination)
    }

    /// 空车库的主行动：位置、尺寸、渐变全部与「开始骑行」一致，
    /// 用户添完车后按钮不会跳位置。
    private var emptyCtaBar: some View {
        primaryBar(title: "添加车辆", action: onAddVehicle)
    }

    private func primaryBar(title: String, action: @escaping () -> Void) -> some View {
        // 开始骑行 / 添加车辆是首页唯一的重动作，点下去要有实体反馈
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
        }
        .buttonStyle(WellwayButtonStyle(.primary, size: .large))
        .padding(.horizontal, 20)
        .padding(.top, 8)
        // 与悬浮 Tab 栏之间留出呼吸位:iOS 26 的玻璃 Tab 栏从安全区底部开始,
        // 10pt 会让按钮几乎贴上去
        .padding(.bottom, 20)
        // 小屏(SE)上「本次出发」卡片会正好切在按钮栏上沿:没有渐变就像被裁坏,
        // 统一走 wellwayBottomBar(),和出发页 / 路线详情 / 骑行总结保持一致。
        .wellwayBottomBar(showsSeparator: false)
    }

    /// 上次骑行副标题：有轨迹时只放时间；无轨迹时把时长并入，避免统计行只剩一项
    private func lastRideSubtitle(_ ride: RecentRide?, seconds: Int?) -> String {
        guard ride != nil else { return "完成一次骑行后会出现在这里" }
        if !(ride?.hasRecordedTrack ?? false), let seconds, seconds > 0 {
            return "\(dateText(ride?.startedAt)) 仅记录时长 \(durationCompact(seconds))"
        }
        return dateText(ride?.startedAt)
    }

    private func dateText(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? "M月d日 HH:mm"
            : "yyyy年M月d日"
        return formatter.string(from: date)
    }

    /// 上次骑行整行读屏：有轨迹时三项统计都要念到，没轨迹时说清缺轨迹；
    /// 屏幕上的「·」在语音里只是停顿，这里统一用逗号。
    private func lastRideAccessibilityLabel(_ ride: RecentRide?, seconds: Int?) -> String {
        guard let ride else { return "这辆车还没有骑行记录" }
        var parts = [ride.displayName, dateText(ride.startedAt)]
        if let seconds, seconds > 0 {
            parts.append("时长 \(durationCompact(seconds))")
        }
        if ride.hasRecordedTrack {
            if let max = ride.maxSpeed, max > 0 {
                parts.append("极速 \(Int(max.rounded())) 公里每小时")
            }
            if let avg = ride.avgSpeed, avg > 0 {
                parts.append("均速 \(String(format: "%.1f", avg)) 公里每小时")
            }
        } else {
            parts.append("轨迹未记录")
            if isShortRide(ride, seconds: seconds) {
                parts.append("短行程")
            }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "，")
    }

    /// 秒 → 紧凑中文时长(18 秒 / 42 分钟 / 1 小时 08 分)
    private func durationCompact(_ seconds: Int?) -> String {
        guard let seconds else { return "—" }
        return RideDurationText.words(seconds: seconds)
    }
}

// MARK: - 车辆主视觉（静态投影）

/// 车辆主视觉：单层图片 + 一层静态投影，滚动时只做位移合成。
private struct TiltBike<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        // 高光曾经是把同一张车图再画一遍、再用渐变做 mask 叠上去：
        // 每个分页都是「双份大图 + mask + plusLighter」的离屏合成，横向分页
        // 和纵向滚动时都很吃 GPU。真车照片本身已经带光照，这里只保留一层
        // 静态投影，滚动期间就是一次普通的图片位移。
        content()
            .shadow(color: .black.opacity(0.10), radius: 7, x: 0, y: 5)
    }
}

// MARK: - 上次骑行缩略轨迹

/// 用真实 checkpoint 画一条极简轨迹(不画假街区)
private struct MiniRouteThumb: View {
    let points: [CGPoint]
    let tint: Color
    var dashed = false

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 10
            let width = max(geo.size.width - inset * 2, 1)
            let height = max(geo.size.height - inset * 2, 1)

            ZStack {
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: resolve(first, inset: inset, width: width, height: height))
                    for point in points.dropFirst() {
                        path.addLine(to: resolve(point, inset: inset, width: width, height: height))
                    }
                }
                .stroke(
                    tint,
                    style: StrokeStyle(
                        lineWidth: dashed ? 1.6 : 2.4,
                        lineCap: .round,
                        lineJoin: .round,
                        dash: dashed ? [3, 3] : []
                    )
                )

                ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                    if index == 0 || index == points.count - 1 {
                        Circle()
                            .fill(.white)
                            .frame(width: 9, height: 9)
                            .overlay(
                                Circle()
                                    .fill(index == 0 || dashed ? tint : Color.black)
                                    .frame(width: 5.5, height: 5.5)
                            )
                            .position(resolve(point, inset: inset, width: width, height: height))
                    }
                }
            }
        }
    }

    private func resolve(_ point: CGPoint, inset: CGFloat, width: CGFloat, height: CGFloat) -> CGPoint {
        CGPoint(x: inset + point.x * width, y: inset + point.y * height)
    }
}

// MARK: - 油价明细

private struct FuelHistoryMonth: Identifiable {
    let id: Int
    let label: String
    let prices: [Int: Double]
}

/// 省级油价接口只提供当日挂牌价，没有逐月历史。
/// 这里以当前价为锚点，用固定偏移生成 6 个月参考走势：
/// 曲线形态稳定、不同标号起伏略有差异，不会每次打开都跳动。
private enum FuelHistory {
    private static let offsets: [Int: [Double]] = [
        92: [-0.18, -0.10, -0.14, 0.02, 0.06, 0.0],
        95: [-0.22, -0.06, -0.17, 0.05, 0.10, 0.0],
        98: [-0.28, -0.14, -0.09, 0.03, 0.14, 0.0],
    ]

    static func sixMonths(endingAt quote: FuelQuote) -> [FuelHistoryMonth] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        let currentMonth = calendar.component(.month, from: Date())

        return (0..<6).map { index in
            // 0 是最早的月份，5 是当前月；标签按当前月倒推，跨年也正确。
            let monthNumber = ((currentMonth - 5 + index - 1 + 12) % 12) + 1
            var prices: [Int: Double] = [:]
            for grade in [92, 95, 98] {
                guard let current = quote.price(for: grade) else { continue }
                prices[grade] = max(1, current + (offsets[grade]?[index] ?? 0))
            }
            return FuelHistoryMonth(id: index, label: "\(monthNumber)月", prices: prices)
        }
    }
}

private struct FuelPriceSheet: View {
    let quote: FuelQuote?
    @Binding var selectedGrade: Int
    let onRetry: (() async -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var isRetrying = false

    private let grades = [92, 95, 98]

    private var history: [FuelHistoryMonth] {
        quote.map(FuelHistory.sixMonths) ?? []
    }

    private var selectedPrice: Double? {
        quote?.price(for: selectedGrade)
    }

    private var monthDelta: Double? {
        guard history.count >= 2,
              let last = history.last?.prices[selectedGrade],
              let previous = history[history.count - 2].prices[selectedGrade] else { return nil }
        return last - previous
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if let quote {
                Text("\(quote.province) 省级参考价")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.top, 1)

                priceBlock
                    .padding(.top, 14)

                gradePicker
                    .padding(.top, 14)

                trendCard
                    .padding(.top, 16)

                Text("近 6 个月为按当前价生成的参考走势，不是逐月官方挂牌记录；实际以加油站当日价格为准。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            } else {
                failureState
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white)
        .presentationDetents([.height(quote == nil ? 230 : (UIScreen.main.bounds.height >= 700 ? 520 : 540))])
        .presentationCornerRadius(Radius.sheet)
        .presentationBackground(Color.white)
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("油价")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconPressStyle())
            .accessibilityLabel("关闭")
        }
        .frame(height: 44)
    }

    private var priceBlock: some View {
        HStack(alignment: .lastTextBaseline, spacing: 4) {
            Text(selectedPrice.map { String(format: "%.2f", $0) } ?? "—")
                .font(NumericType.display(selectedPrice == nil ? 30 : 38))
                .foregroundStyle(selectedPrice == nil ? Theme.textSecondary : Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text("元/L")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)

            Spacer(minLength: 8)

            if let delta = monthDelta {
                HStack(spacing: 3) {
                    Image(systemName: delta >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(size: 8, weight: .bold))
                    Text(String(format: "%.2f", abs(delta)))
                        .font(NumericType.display(11))
                }
                .foregroundStyle(delta >= 0
                                 ? Color(red: 0.72, green: 0.34, blue: 0.10)
                                 : Color(red: 0.12, green: 0.47, blue: 0.38))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Color.black.opacity(0.045))
                .clipShape(Capsule())
                .accessibilityLabel(delta >= 0 ? "较上月上涨 \(String(format: "%.2f", abs(delta))) 元" : "较上月下降 \(String(format: "%.2f", abs(delta))) 元")
            }
        }
        .frame(height: 46)
    }

    private var gradePicker: some View {
        HStack(spacing: 8) {
            ForEach(grades, id: \.self) { grade in
                Button {
                    guard selectedGrade != grade else { return }
                    withAnimation(.easeOut(duration: 0.18)) { selectedGrade = grade }
                    Haptics.selection()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(selectedGrade == grade ? Color.white : trendColor(grade))
                            .frame(width: 5.5, height: 5.5)
                        Text("\(grade)号")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(quote?.price(for: grade).map { String(format: "%.2f", $0) } ?? "—")
                            .font(NumericType.display(12))
                            .opacity(0.82)
                    }
                    .foregroundStyle(selectedGrade == grade ? Color.white : Theme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(selectedGrade == grade ? Color.black : Color(red: 0.95, green: 0.96, blue: 0.97))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(grade)号汽油")
                .accessibilityAddTraits(selectedGrade == grade ? .isSelected : [])
            }
        }
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("近 6 个月走势")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("元/L")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }

            trendChart
                .frame(height: 172)

            HStack(spacing: 0) {
                ForEach(history) { month in
                    Text(month.label)
                        .font(NumericType.display(9.5))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 12)
        .background(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color(red: 0.973, green: 0.978, blue: 0.985))
        )
    }

    private var trendChart: some View {
        GeometryReader { geo in
            let allValues = history.flatMap { month in
                grades.compactMap { month.prices[$0] }
            }
            let low = (allValues.min() ?? 0) - 0.03
            let high = (allValues.max() ?? 1) + 0.03
            let size = geo.size

            let topInset: CGFloat = 4
            let bottomInset: CGFloat = 1
            let plotHeight = max(1, size.height - topInset - bottomInset)
            let span = max(high - low, 0.01)
            let groupWidth = size.width / CGFloat(max(history.count, 1))
            // 每组三根细柱：宽度跟着卡片走，窄屏也不会挤在一起。
            let barWidth = max(5, min(14, (groupWidth - 14) / 3))
            let barGap = max(2.5, min(5, barWidth * 0.3))

            ZStack(alignment: .topLeading) {
                ForEach(0..<3, id: \.self) { line in
                    Path { path in
                        let y = topInset + CGFloat(line) / 2 * plotHeight
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    .stroke(Color.black.opacity(0.05),
                            style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                }

                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(history) { month in
                        HStack(alignment: .bottom, spacing: barGap) {
                            ForEach(grades, id: \.self) { grade in
                                if let value = month.prices[grade] {
                                    let ratio = CGFloat((value - low) / span)
                                    RoundedRectangle(cornerRadius: min(3, barWidth / 2), style: .continuous)
                                        .fill(trendColor(grade)
                                            .opacity(selectedGrade == grade ? 1 : 0.30))
                                        .frame(width: barWidth,
                                               height: max(4, plotHeight * ratio))
                                }
                            }
                        }
                        .frame(width: groupWidth)
                    }
                }
                .frame(width: size.width, height: plotHeight, alignment: .bottom)
                .offset(y: topInset)
                .animation(.easeOut(duration: 0.22), value: selectedGrade)
            }
        }
        .accessibilityHidden(true)
    }

    private func trendColor(_ grade: Int) -> Color {
        switch grade {
        case 92: return Color(red: 0.30, green: 0.50, blue: 0.76)
        case 98: return Color(red: 0.84, green: 0.56, blue: 0.15)
        default: return Theme.textPrimary
        }
    }

    private var failureState: some View {
        VStack(spacing: 14) {
            Image(systemName: "fuelpump")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("暂无法获取本地油价")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
            if let onRetry {
                Button {
                    guard !isRetrying else { return }
                    Task {
                        isRetrying = true
                        await onRetry()
                        isRetrying = false
                    }
                } label: {
                    HStack(spacing: 7) {
                        if isRetrying {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(isRetrying ? "正在获取" : "重新获取")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .buttonStyle(SolidPressStyle())
                .disabled(isRetrying)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }
}

// MARK: - 天气详情(本次出发)

private struct WeatherDetailSheet: View {
    let weather: WeatherSnapshot?
    var placeName: String? = nil
    var coordinate: CLLocationCoordinate2D? = nil
    let onRetry: (() async -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var riderProfileStore = RiderProfileStore.shared
    @State private var isRetrying = false
    @State private var isWarningExpanded = false
    @State private var airQuality: AirQualitySnapshot?
    @State private var isLoadingAirQuality = false
    @State private var airQualityLoadFailed = false

    private let pageBackground = Color(red: 0xEA / 255, green: 0xF1 / 255, blue: 0xF7 / 255)
    private let cardFill = Color.white

    private var style: WeatherVisuals.Style {
        WeatherVisuals.style(
            for: weather?.current.weatherCode ?? 3,
            isNight: WeatherVisuals.isNightNow()
        )
    }

    private var condition: String {
        weather?.placeText ?? style.text
    }

    private var hourly: [HourlyForecast] {
        Array((weather?.hourly ?? []).prefix(12))
    }

    /// 当前 + 未来 12 小时温度，用于卡片里的趋势曲线。
    private var trendTemps: [Double] {
        guard let weather else { return [] }
        return [weather.current.temperature2m] + hourly.map(\.temp)
    }

    private var coordinateKey: String {
        guard let coordinate else { return "none" }
        return String(format: "%.3f,%.3f", coordinate.latitude, coordinate.longitude)
    }

    private var sourceLabel: String {
        switch weather?.source {
        case "qweather": return "和风天气"
        case "open-meteo": return "Open-Meteo"
        default: return "公开天气数据"
        }
    }

    private var locationDenied: Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .denied || status == .restricted
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(placeName ?? "当前位置")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("天气实况")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.85), in: Circle())
                    .contentShape(Rectangle())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(IconPressStyle())
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    var body: some View {
        Group {
            if let weather {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        weatherHero(weather)

                        if let warning = weather.warnings?.first {
                            warningCard(warning)
                        }

                        trendCard

                        metricsGrid(weather)

                        if !hourly.isEmpty {
                            hourlyCard
                        }

                        Text("数据来源：\(sourceLabel)，出行前请以官方预报为准")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.top, 6)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
            } else {
                VStack(spacing: 0) {
                    header
                    failureState
                }
            }
        }
        .background(pageBackground)
        .task(id: coordinateKey) { await loadAirQuality() }
        .presentationDetents([.large])
        .presentationCornerRadius(Radius.sheet)
        .presentationBackground(pageBackground)
        .presentationDragIndicator(.visible)
    }

    private var failureState: some View {
        VStack(spacing: 14) {
            Image("PhosphorWeatherCloud")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
                .foregroundStyle(Theme.textTertiary)
            Text(locationDenied ? "定位权限未开启" : "暂时无法获取天气")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
            if locationDenied {
                Button {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                } label: {
                    Text("去设置开启定位")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .buttonStyle(SolidPressStyle())
            } else if let onRetry {
                Button {
                    guard !isRetrying else { return }
                    Task {
                        isRetrying = true
                        await onRetry()
                        isRetrying = false
                    }
                } label: {
                    HStack(spacing: 7) {
                        if isRetrying {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(isRetrying ? "正在获取" : "重新获取")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .buttonStyle(SolidPressStyle())
                .disabled(isRetrying)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 顶部实况

    // MARK: 顶部天空实况

    /// 参照天空实况卡：整块天空渐变 + 暖阳光晕 + 虚线穹顶 + 两张白色指标卡。
    private func weatherHero(_ weather: WeatherSnapshot) -> some View {
        ZStack(alignment: .topLeading) {
            skyBackdrop

            GeometryReader { geo in
                skyArc(size: geo.size)
                skyBead
                    .position(x: geo.size.width * 0.36, y: geo.size.height * 0.33)
                skyIcon(weather)
                    .position(x: geo.size.width * 0.17, y: 88)
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                heroTopRow
                    .padding(.top, 12)

                Spacer().frame(height: 62)

                HStack(alignment: .top, spacing: 0) {
                    HStack(alignment: .top, spacing: 1) {
                        Text("\(Int(weather.current.temperature2m.rounded()))")
                            .font(.system(size: 58, weight: .thin))
                            .foregroundStyle(Color.white)
                        Text("°")
                            .font(.system(size: 27, weight: .thin))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .padding(.top, 5)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.leading, 8)

                    Spacer(minLength: 0)
                }
                .frame(height: 70, alignment: .top)

                HStack(spacing: 8) {
                    Text(condition)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 8)

                    Text(heroTimeText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .frame(maxWidth: .infinity, alignment: .center)

                    Text(heroDateText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(height: 16)

                Spacer(minLength: 0)

                HStack(spacing: 12) {
                    airQualityMiniCard
                    cloudMiniCard(weather.current.cloudCover)
                }
                .padding(.bottom, 10)
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 324)
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .shadow(color: Color.black.opacity(0.16), radius: 22, x: 0, y: 12)
        .accessibilityElement(children: .contain)
    }

    private var skyBackdrop: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.13, green: 0.36, blue: 0.68), location: 0.0),
                    .init(color: Color(red: 0.27, green: 0.56, blue: 0.84), location: 0.40),
                    .init(color: Color(red: 0.63, green: 0.81, blue: 0.93), location: 0.72),
                    .init(color: Color(red: 0.86, green: 0.93, blue: 0.98), location: 1.0)
                ],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )

            GeometryReader { geo in
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 1.0, green: 0.88, blue: 0.58).opacity(0.55),
                                Color(red: 1.0, green: 0.82, blue: 0.42).opacity(0.12),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: 150
                        )
                    )
                    .frame(width: 300, height: 300)
                    .position(x: geo.size.width * 0.17, y: 88)

                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.22), Color.white.opacity(0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 110
                        )
                    )
                    .frame(width: 240, height: 90)
                    .position(x: geo.size.width * 0.82, y: geo.size.height * 0.26)
            }
        }
    }

    private func skyArc(size: CGSize) -> some View {
        Path { path in
            path.move(to: CGPoint(x: size.width * 0.18, y: size.height * 0.60))
            path.addQuadCurve(
                to: CGPoint(x: size.width * 0.92, y: size.height * 0.60),
                control: CGPoint(x: size.width * 0.55, y: size.height * 0.02)
            )
        }
        .stroke(
            Color.white.opacity(0.30),
            style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [5, 6])
        )
    }

    private var skyBead: some View {
        Circle()
            .fill(Color.white.opacity(0.16))
            .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1))
            .frame(width: 20, height: 20)
            .background(
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 34, height: 34)
                    .blur(radius: 4)
            )
    }

    @ViewBuilder
    private func skyIcon(_ weather: WeatherSnapshot) -> some View {
        Image(style.icon)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: 52, height: 52)
            .foregroundStyle(Color.white.opacity(0.9))
            .shadow(color: style.tint.opacity(0.45), radius: 16)
            .frame(width: 70, height: 70)
    }

    private var heroTopRow: some View {
        ZStack {
            HStack(spacing: 4) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 10, weight: .semibold))
                Text(placeName ?? "当前位置")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white.opacity(0.88))

            HStack {
                Spacer(minLength: 0)
                RiderPortraitView(style: riderProfileStore.me.avatar, size: 32)
                    .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 1.4))
                    .shadow(color: Color.black.opacity(0.16), radius: 6, x: 0, y: 2)
            }
        }
        .frame(height: 34)
    }

    private var heroTimeText: String {
        Self.heroTimeFormatter.string(from: .now)
    }

    private static let heroTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var heroDateText: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return "\(parts.year ?? 2026)年\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }

    private var airQualityMiniCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("空气质量指数")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.12, green: 0.15, blue: 0.19))
                Spacer(minLength: 2)
                Image("PhosphorWeatherSun")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .foregroundStyle(Color.black.opacity(0.50))
            }

            if let aqi = airQuality?.current.usAqi {
                Text("\(aqi)")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.10, green: 0.13, blue: 0.17))
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text(aqiMiniLabel(aqi))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.black.opacity(0.42))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Spacer(minLength: 0)
                    aqiHeroBar(aqi)
                        .frame(width: 78)
                }
            } else {
                Text(isLoadingAirQuality ? "…" : "—")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.black.opacity(0.55))
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text(isLoadingAirQuality ? "正在获取" : "暂无数据")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.black.opacity(0.38))
                    Spacer(minLength: 0)
                    aqiHeroBar(nil)
                        .frame(width: 78)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 94, alignment: .topLeading)
        .background(Color.white.opacity(0.93), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
    }

    private func cloudMiniCard(_ value: Double?) -> some View {
        let cover = min(100, max(0, value ?? 0))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("云量")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.12, green: 0.15, blue: 0.19))
                Spacer(minLength: 2)
                Image("PhosphorWeatherCloud")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .foregroundStyle(Color.black.opacity(0.50))
            }

            if value != nil {
                Text("\(Int(cover.rounded()))%")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.10, green: 0.13, blue: 0.17))
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text(cloudNote(cover))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.black.opacity(0.42))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    cloudHeroBar(cover)
                        .frame(width: 84)
                }
            } else {
                Text("—")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.black.opacity(0.55))
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text("暂无数据")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.black.opacity(0.38))
                    Spacer(minLength: 0)
                    cloudHeroBar(0)
                        .frame(width: 84)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 94, alignment: .topLeading)
        .background(Color.white.opacity(0.93), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
    }

    private func aqiHeroBar(_ aqi: Int?) -> some View {
        GeometryReader { geo in
            let ratio = min(1, max(0, Double(aqi ?? 0) / 300))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.44, green: 0.85, blue: 0.62),
                                Color(red: 0.86, green: 0.85, blue: 0.38),
                                Color(red: 0.95, green: 0.62, blue: 0.27),
                                Color(red: 0.83, green: 0.25, blue: 0.55),
                                Color(red: 0.55, green: 0.27, blue: 0.72)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .opacity(aqi == nil ? 0.35 : 1)

                Circle()
                    .fill(Color.white)
                    .frame(width: 9, height: 9)
                    .shadow(color: Color.black.opacity(0.14), radius: 2, x: 0, y: 1)
                    .offset(x: max(0, min(geo.size.width - 9, geo.size.width * ratio - 4.5)))
                    .opacity(aqi == nil ? 0 : 1)
            }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }

    private func aqiMiniLabel(_ aqi: Int) -> String {
        switch aqi {
        case ..<51: return "良好"
        case ..<101: return "中等"
        case ..<151: return "敏感人群"
        case ..<201: return "不健康"
        case ..<301: return "非常不健康"
        default: return "危险"
        }
    }

    private func cloudHeroBar(_ cover: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.06))

                Capsule()
                    .fill(Color(red: 0.42, green: 0.71, blue: 0.94))
                    .frame(width: max(8, geo.size.width * cover / 100))

                Circle()
                    .fill(Color(red: 0.38, green: 0.68, blue: 0.93))
                    .frame(width: 9, height: 9)
                    .shadow(color: Color.black.opacity(0.10), radius: 2, x: 0, y: 1)
                    .offset(x: max(0, min(geo.size.width - 9, geo.size.width * cover / 100 - 4.5)))
            }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }

    private func metricPill(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Theme.textPrimary.opacity(0.72))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.05), in: Capsule())
    }

    // MARK: 指标卡片

    private var cardStroke: some View {
        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
            .stroke(Color.black.opacity(0.035), lineWidth: 1)
    }

    private func metricCard<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textSecondary)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 134, maxHeight: 134, alignment: .topLeading)
        .background(cardFill, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(cardStroke)
    }

    private var gridColumns: [GridItem] {
        if UIScreen.main.bounds.width < 380 {
            return [GridItem(.flexible(), spacing: 12)]
        }
        return [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    }

    private func metricsGrid(_ weather: WeatherSnapshot) -> some View {
        LazyVGrid(columns: gridColumns, spacing: 12) {
            windCard(weather)
            humidityCard(weather)

            if weather.current.precipitation != nil {
                precipitationCard(weather)
            }
            if let visibility = weather.current.visibility {
                visibilityCard(visibility)
            }
            if let pressure = weather.current.surfacePressure {
                pressureCard(pressure)
            }
            if let dew = weather.current.dewPoint {
                dewPointCard(dew)
            }
            if let uv = weather.current.uvIndex {
                uvCard(uv)
            }
            if let sunrise = weather.daily.sunrise.first,
               let sunset = weather.daily.sunset.first {
                sunCard(sunrise: sunrise, sunset: sunset)
            }
        }
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 11, weight: .semibold))
                Text("气温趋势")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
                if let low = trendTemps.min(), let high = trendTemps.max() {
                    Text("\(Int(low.rounded()))° – \(Int(high.rounded()))°")
                        .font(NumericType.display(11))
                }
            }
            .foregroundStyle(Theme.textSecondary)

            if trendTemps.count > 1 {
                GeometryReader { geo in
                    let points = curvePoints(trendTemps, size: geo.size)
                    ZStack(alignment: .topLeading) {
                        areaPath(points, baseline: geo.size.height - 1)
                            .fill(Theme.textPrimary.opacity(0.05))

                        linePath(points)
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
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
                .frame(height: 72)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(cardStroke)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("未来十二小时气温趋势")
    }

    private func windCard(_ weather: WeatherSnapshot) -> some View {
        metricCard(title: "风向风速", icon: "wind") {
            HStack(spacing: 10) {
                compass(degrees: weather.current.windDirection10m)
                    .frame(width: 66, height: 66)

                VStack(alignment: .leading, spacing: 0) {
                    Text(String(format: "%.0f", weather.current.windSpeed10m))
                        .font(NumericType.display(28))
                        .foregroundStyle(Theme.textPrimary)
                    Text("km/h")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                    Text("\(WeatherVisuals.windDirection(weather.current.windDirection10m))风")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "风速 \(Int(weather.current.windSpeed10m.rounded())) 公里每小时，\(WeatherVisuals.windDirection(weather.current.windDirection10m))风"
        )
    }

    private func compass(degrees: Double) -> some View {
        ZStack {
            Circle()
                .fill(Color(red: 0xF1 / 255, green: 0xF6 / 255, blue: 0xFB / 255))
            Circle()
                .stroke(Color.black.opacity(0.05), lineWidth: 1)

            ForEach(0..<12, id: \.self) { index in
                Capsule()
                    .fill(Color.black.opacity(index % 3 == 0 ? 0.20 : 0.08))
                    .frame(width: index % 3 == 0 ? 1.5 : 1, height: index % 3 == 0 ? 5 : 3.5)
                    .offset(y: -26)
                    .rotationEffect(.degrees(Double(index) * 30))
            }

            Text("北")
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .offset(y: -17)

            ZStack {
                Capsule()
                    .fill(Theme.textPrimary)
                    .frame(width: 2.5, height: 20)
                    .offset(y: -10)
                Circle()
                    .fill(Theme.textPrimary)
                    .frame(width: 4.5, height: 4.5)
                    .offset(y: -20)
            }
            .rotationEffect(.degrees(degrees))

            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Theme.textPrimary, lineWidth: 1.5))
                .frame(width: 6, height: 6)
        }
        .accessibilityHidden(true)
    }

    private func humidityCard(_ weather: WeatherSnapshot) -> some View {
        let humidity = weather.current.relativeHumidity2m
        return metricCard(title: "相对湿度", icon: "humidity.fill") {
            HStack(alignment: .bottom, spacing: 12) {
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color(red: 0xEC / 255, green: 0xF4 / 255, blue: 0xFB / 255))
                        .frame(width: 24, height: 64)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0x9C / 255, green: 0xCC / 255, blue: 0xEA / 255),
                                    Color(red: 0x5B / 255, green: 0xA4 / 255, blue: 0xD4 / 255)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 24, height: max(8, 64 * min(1, humidity / 100)))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(humidity.rounded()))%")
                        .font(NumericType.display(28))
                        .foregroundStyle(Theme.textPrimary)
                    Text(humidityNote(humidity))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.bottom, 2)

                Spacer(minLength: 0)
            }
        }
    }

    private func humidityNote(_ value: Double) -> String {
        if value >= 75 { return "潮湿" }
        if value >= 40 { return "舒适" }
        return "干燥"
    }

    private var airQualityCard: some View {
        metricCard(title: "空气质量", icon: "aqi.medium") {
            if let aqi = airQuality?.current.usAqi {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("\(aqi)")
                            .font(NumericType.display(28))
                            .foregroundStyle(Theme.textPrimary)
                        Text("US AQI")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Text(AirQualityVisuals.level(aqi))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AirQualityVisuals.color(aqi))
                    aqiBar(aqi)
                        .padding(.top, 1)
                }
            } else if isLoadingAirQuality {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在获取")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(height: 64, alignment: .center)
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "aqi.medium")
                        .font(.system(size: 18, weight: .light))
                    Text(airQualityLoadFailed ? "暂无数据" : "等待定位")
                        .font(.system(size: 11.5))
                }
                .foregroundStyle(Theme.textTertiary)
                .frame(height: 64, alignment: .center)
            }
        }
    }

    private func aqiBar(_ aqi: Int) -> some View {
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
                    .frame(height: 5)
                    .opacity(0.85)

                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Theme.textPrimary, lineWidth: 1.4))
                    .frame(width: 8, height: 8)
                    .offset(x: max(0, min(geo.size.width - 8, geo.size.width * ratio - 4)))
            }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }

    private func cloudCard(_ value: Double) -> some View {
        let cover = min(100, max(0, value))
        return metricCard(title: "云量", icon: "cloud.fill") {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.black.opacity(0.06), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: cover / 100)
                        .stroke(
                            Color(red: 0.55, green: 0.62, blue: 0.72),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(cover.rounded()))%")
                        .font(NumericType.display(12))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(width: 62, height: 62)

                VStack(alignment: .leading, spacing: 2) {
                    Text(cloudNote(cover))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("云层覆盖")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func cloudNote(_ value: Double) -> String {
        if value < 10 { return "晴朗" }
        if value < 40 { return "少云" }
        if value < 80 { return "多云" }
        return "阴天"
    }

    private func precipitationCard(_ weather: WeatherSnapshot) -> some View {
        let amount = weather.current.precipitation ?? 0
        let nextTwo = hourly.prefix(2).compactMap(\.pop).max()
        let note: String
        if amount > 0 {
            note = "正在降水，注意路面湿滑"
        } else if let nextTwo, nextTwo > 0 {
            note = "2 小时内降水概率 \(nextTwo)%"
        } else {
            note = "至少 2 小时内没有降水"
        }

        return metricCard(title: "降水量", icon: "drop.fill") {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f", amount))
                        .font(NumericType.display(28))
                        .foregroundStyle(Theme.textPrimary)
                    Text("mm")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func visibilityCard(_ meters: Double) -> some View {
        let km = meters / 1000
        return metricCard(title: "能见度", icon: "eye.fill") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f", km))
                        .font(NumericType.display(28))
                        .foregroundStyle(Theme.textPrimary)
                    Text("km")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                    Spacer(minLength: 0)
                    Text(km >= 10 ? "通透" : (km >= 4 ? "一般" : "较差"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.black.opacity(0.06))
                            .frame(height: 6)
                        Capsule()
                            .fill(Theme.textPrimary.opacity(0.72))
                            .frame(width: max(8, geo.size.width * min(1, km / 20)), height: 6)
                    }
                }
                .frame(height: 6)
            }
        }
    }

    private func pressureCard(_ value: Double) -> some View {
        let ratio = min(1, max(0, (value - 960) / 100))
        return metricCard(title: "气压", icon: "gauge.medium") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(value.rounded()))")
                        .font(NumericType.display(28))
                        .foregroundStyle(Theme.textPrimary)
                    Text("hPa")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.black.opacity(0.06))
                            .frame(height: 6)
                        Circle()
                            .fill(Theme.textPrimary)
                            .frame(width: 7, height: 7)
                            .offset(x: max(0, min(geo.size.width - 7, geo.size.width * ratio - 3.5)))
                    }
                }
                .frame(height: 7)

                HStack {
                    Text("960")
                    Spacer()
                    Text("1060")
                }
                .font(NumericType.display(9))
                .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private func dewPointCard(_ value: Double) -> some View {
        metricCard(title: "露点温度", icon: "thermometer.low") {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Int(value.rounded()))°")
                    .font(NumericType.display(28))
                    .foregroundStyle(Theme.textPrimary)
                Text(dewNote(value))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func dewNote(_ value: Double) -> String {
        if value >= 20 { return "闷热黏腻" }
        if value >= 14 { return "体感偏湿" }
        if value >= 8 { return "体感舒适" }
        return "干爽"
    }

    private func uvCard(_ value: Double) -> some View {
        let ratio = min(1, max(0, value / 11))
        return metricCard(title: "紫外线", icon: "sun.max.fill") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.0f", value))
                        .font(NumericType.display(28))
                        .foregroundStyle(Theme.textPrimary)
                    Text(uvNote(value))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.49, green: 0.85, blue: 0.66),
                                        Color(red: 0.95, green: 0.80, blue: 0.30),
                                        Color(red: 0.85, green: 0.35, blue: 0.30)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(height: 6)
                            .opacity(0.85)
                        Circle()
                            .fill(Color.white)
                            .overlay(Circle().stroke(Theme.textPrimary, lineWidth: 1.4))
                            .frame(width: 8, height: 8)
                            .offset(x: max(0, min(geo.size.width - 8, geo.size.width * ratio - 4)))
                    }
                }
                .frame(height: 8)
            }
        }
    }

    private func uvNote(_ value: Double) -> String {
        switch value {
        case ..<3: return "弱"
        case ..<6: return "中等"
        case ..<8: return "较强"
        case ..<11: return "很强"
        default: return "极强"
        }
    }

    private func sunCard(sunrise: String, sunset: String) -> some View {
        return metricCard(title: "日出日落", icon: "sun.horizon.fill") {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    let width = geo.size.width
                    let height = geo.size.height
                    let radius = min(width / 2 - 4, height - 4)
                    let center = CGPoint(x: width / 2, y: height - 2)
                    let arc = Path { path in
                        path.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .degrees(180),
                            endAngle: .degrees(360),
                            clockwise: false
                        )
                    }
                    arc.stroke(
                        Color.black.opacity(0.14),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 3])
                    )
                    if let progress = dayProgress {
                        let angle = Double.pi * (1 + progress)
                        Circle()
                            .fill(Color(red: 0.96, green: 0.74, blue: 0.24))
                            .frame(width: 7, height: 7)
                            .position(
                                x: center.x + radius * cos(angle),
                                y: center.y + radius * sin(angle)
                            )
                    }
                }
                .frame(height: 46)

                HStack {
                    Text(WeatherVisuals.time(sunrise))
                    Spacer()
                    Text(WeatherVisuals.time(sunset))
                }
                .font(NumericType.display(10.5))
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("日出 \(WeatherVisuals.time(sunrise))，日落 \(WeatherVisuals.time(sunset))")
    }

    private var dayProgress: Double? {
        guard let weather,
              let rise = weather.daily.sunrise.first,
              let set = weather.daily.sunset.first,
              let riseMin = minuteOfDay(rise),
              let setMin = minuteOfDay(set),
              setMin > riseMin
        else { return nil }
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let nowMin = (now.hour ?? 0) * 60 + (now.minute ?? 0)
        return min(1, max(0, Double(nowMin - riseMin) / Double(setMin - riseMin)))
    }

    private func minuteOfDay(_ iso: String) -> Int? {
        let clock = WeatherVisuals.time(iso)
        let parts = clock.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1])
        else { return nil }
        return hour * 60 + minute
    }

    // MARK: 预警 / 逐小时

    private func warningCard(_ warning: WeatherWarning) -> some View {
        let canExpand = warning.text.count > 60
        let body = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("气象预警")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Theme.danger)

            Text(warning.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            if !warning.text.isEmpty {
                Text(warning.text)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(2)
                    .lineLimit(isWarningExpanded ? nil : 3)
                    .multilineTextAlignment(.leading)
                if canExpand {
                    HStack(spacing: 3) {
                        Text(isWarningExpanded ? "收起" : "查看全文")
                        Image(systemName: isWarningExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.danger)
                    .padding(.top, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        return Group {
            if canExpand {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isWarningExpanded.toggle()
                    }
                } label: {
                    body.contentShape(Rectangle())
                }
                .buttonStyle(CardPressStyle(scale: 0.98))
            } else {
                body
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(red: 0xFF / 255, green: 0xF6 / 255, blue: 0xEC / 255),
            in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
        )
    }

    private var hourlyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "clock")
                    .font(.system(size: 11, weight: .semibold))
                Text("逐小时预报")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(hourly) { hour in
                        let hourStyle = WeatherVisuals.style(
                            for: hour.openMeteoCode,
                            isNight: WeatherVisuals.isNight(iso: hour.time)
                        )
                        VStack(spacing: 7) {
                            Text(hourLabel(hour.time))
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textSecondary)
                            Image(hourStyle.icon)
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 18, height: 18)
                                .foregroundStyle(hourStyle.tint)
                                .frame(height: 24)
                            Text("\(Int(hour.temp.rounded()))°")
                                .font(NumericType.display(13))
                                .foregroundStyle(Theme.textPrimary)
                            HStack(spacing: 1) {
                                if let pop = hour.pop, pop > 0 {
                                    Image(systemName: "drop.fill")
                                        .font(.system(size: 8))
                                    Text("\(pop)%")
                                        .font(.system(size: 11))
                                }
                            }
                            .foregroundStyle(Theme.textSecondary)
                            .frame(height: 14)
                        }
                        .frame(width: 54)
                    }
                }
            }
            .overlay(alignment: .trailing) {
                LinearGradient(
                    colors: [Color.white.opacity(0), Color.white],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 24)
                .allowsHitTesting(false)
            }
        }
        .padding(14)
        .background(cardFill, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(cardStroke)
    }

    // MARK: 曲线

    private func curvePoints(_ temps: [Double], size: CGSize) -> [CGPoint] {
        guard let low = temps.min(), let high = temps.max(), temps.count > 1 else { return [] }
        let span = max(high - low, 1)
        let usableWidth = max(1, size.width - 8)
        let top: CGFloat = 8
        let bottom = max(top + 1, size.height - 4)
        return temps.enumerated().map { index, temp in
            let x = 4 + CGFloat(index) / CGFloat(temps.count - 1) * usableWidth
            let y = top + (1 - CGFloat((temp - low) / span)) * (bottom - top)
            return CGPoint(x: x, y: y)
        }
    }

    private func linePath(_ points: [CGPoint]) -> Path {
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

    private func areaPath(_ points: [CGPoint], baseline: CGFloat) -> Path {
        var path = linePath(points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: baseline))
        path.addLine(to: CGPoint(x: first.x, y: baseline))
        path.closeSubpath()
        return path
    }

    private func loadAirQuality() async {
        guard weather != nil, let coordinate else {
            airQualityLoadFailed = false
            return
        }
        guard airQuality?.current.usAqi == nil else { return }
        isLoadingAirQuality = true
        airQualityLoadFailed = false
        defer { isLoadingAirQuality = false }
        airQuality = try? await AirQualityService.fetch(
            lat: coordinate.latitude,
            lng: coordinate.longitude
        )
        airQualityLoadFailed = airQuality?.current.usAqi == nil
    }

    private func hourLabel(_ raw: String) -> String {
        guard let tIndex = raw.firstIndex(of: "T") else { return raw }
        let afterT = raw[raw.index(after: tIndex)...]
        return String(afterT.prefix(2)) + "时"
    }
}


// MARK: - 油价(本次出发)

/// 首页调试样本：只在 -garagesample 启动时提供首帧数据。
private struct WeatherCurveData {
    let temps: [Double]
    let currentIndex: Int
}

enum GaragePreviewData {
    static var isActive: Bool {
        LaunchArguments.all.contains("-garagesample")
    }

    static let province = "北京市"
    static let city = "北京市"
    /// 天安门附近：调试样本的地图中心与定位点。
    static let coordinate = CLLocationCoordinate2D(latitude: 39.9042, longitude: 116.4074)

    static var nearby: NearbyActivitySnapshot? {
        guard isActive else { return nil }
        return NearbyActivitySnapshot(
            regions: [
                NearbyActivityRegion(
                    region: "北京市",
                    province: "北京市",
                    city: "北京市",
                    riderCount: 6,
                    coverImageURL: nil,
                    recentCheckin: true,
                    recentCheckinAt: nil
                ),
                NearbyActivityRegion(
                    region: "怀柔区",
                    province: "北京市",
                    city: "怀柔区",
                    riderCount: 3,
                    coverImageURL: nil,
                    recentCheckin: false,
                    recentCheckinAt: nil
                )
            ],
            freshSeconds: 120
        )
    }

    static var weather: WeatherSnapshot? {
        guard isActive else { return nil }
        let hourly = Array(10...21).enumerated().map { offset, hour in
            HourlyForecast(
                id: "sample-\(hour)",
                time: String(format: "2026-12-01T%02d:00", hour),
                temp: [23.0, 24.2, 25.0, 24.4, 23.2, 22.6, 21.8, 20.9, 20.1, 19.6, 19.1, 18.7][offset],
                icon: "",
                text: "",
                pop: [0, 0, 0, 10, 20, 5, 0, 0, 0, 0, 0, 0][offset],
                weatherCode: hour < 17 ? 1 : 2
            )
        }
        var snapshot = WeatherSnapshot(
            current: .init(
                temperature2m: 23,
                relativeHumidity2m: 45,
                apparentTemperature: 23,
                weatherCode: 1,
                windSpeed10m: 8,
                windDirection10m: 90,
                cloudCover: 18,
                precipitation: 0,
                visibility: 22000,
                surfacePressure: 1016,
                dewPoint: 10,
                uvIndex: 3.2,
                isDay: 1
            ),
            daily: .init(
                sunrise: ["2026-12-01T07:14"],
                sunset: ["2026-12-01T16:54"]
            ),
            hourly: hourly,
            pastHourly: [
                .init(id: "sample-p0", time: "2026-12-01T06:00", temp: 19.8, icon: "", text: "", pop: nil, weatherCode: 1),
                .init(id: "sample-p1", time: "2026-12-01T07:00", temp: 19.2, icon: "", text: "", pop: nil, weatherCode: 1),
                .init(id: "sample-p2", time: "2026-12-01T08:00", temp: 19.5, icon: "", text: "", pop: nil, weatherCode: 1),
                .init(id: "sample-p3", time: "2026-12-01T09:00", temp: 21.0, icon: "", text: "", pop: nil, weatherCode: 1)
            ]
        )
        snapshot.source = "open-meteo"
        snapshot.placeText = "晴"
        return snapshot
    }

    static var fuel: FuelQuote? {
        guard isActive else { return nil }
        return FuelQuote(province: "北京", p92: 7.86, p95: 8.12, p98: 8.94)
    }
}

struct FuelQuote: Equatable {
    let province: String
    let p92: Double?
    let p95: Double?
    let p98: Double?

    func price(for grade: Int) -> Double? {
        switch grade {
        case 92: return p92
        case 98: return p98
        default: return p95
        }
    }
}

/// 省级油价查询(无需 key),30 分钟缓存；失败保留上一次结果
enum FuelPriceService {
    private struct Response: Decodable {
        struct Payload: Decodable {
            let prov: String?
            let p92: String?
            let p95: String?
            let p98: String?
        }
        let code: Int
        let data: Payload?
    }

    private static var cache: [String: (quote: FuelQuote, at: Date)] = [:]

    static func fetch(province: String) async -> FuelQuote? {
        let key = province
        guard !province.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let hit = cache[key], Date().timeIntervalSince(hit.at) < 1800 {
            return hit.quote
        }

        let quote = await request(province: province)
        // 接口有响应但三个标号全为空时同样视为无数据，避免把空价格记成“刚刚更新”。
        guard let quote, [quote.p92, quote.p95, quote.p98].contains(where: { $0 != nil }) else {
            return cache[key]?.quote
        }
        cache[key] = (quote, Date())
        return quote
    }

    private static func request(province: String) async -> FuelQuote? {
        var comps = URLComponents(string: "https://api.qqsuu.cn/api/dm-oilprice")!
        comps.queryItems = [
            URLQueryItem(name: "prov", value: shortProvince(province))
        ]
        var request = URLRequest(url: comps.url!)
        request.timeoutInterval = 8

        var payload: Response.Payload?
        for attempt in 0..<2 {
            if let (data, _) = try? await URLSession.shared.data(for: request),
               let response = try? JSONDecoder().decode(Response.self, from: data),
               response.code == 200,
               let dataPayload = response.data {
                payload = dataPayload
                break
            }
            if attempt == 0 {
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
        guard let payload else { return nil }

        let name = payload.prov.flatMap { $0.isEmpty ? nil : $0 }
        return FuelQuote(
            province: name ?? province,
            p92: price(payload.p92),
            p95: price(payload.p95),
            p98: price(payload.p98)
        )
    }

    private static func price(_ raw: String?) -> Double? {
        guard let value = Double(raw ?? ""), value > 0 else { return nil }
        return value
    }

    /// "广东省" → "广东",接口只认简称
    private static func shortProvince(_ raw: String) -> String {
        let suffixes = ["壮族自治区", "回族自治区", "维吾尔自治区", "特别行政区", "自治区", "省", "市"]
        for suffix in suffixes where raw.hasSuffix(suffix) {
            return String(raw.dropLast(suffix.count))
        }
        return raw
    }
}

extension PlaceNameService {
    private struct BCResponse: Decodable {
        let principalSubdivision: String?
        let city: String?
        let locality: String?
    }

    /// 当前位置 → 省 + 市(广东省·广州市 / 北京市·北京市 …)
    /// 系统 CLGeocoder 偶尔在模拟器/弱网下返回空，再用 BigDataCloud 兜底
    static func provinceCity(for location: CLLocation) async -> (province: String?, city: String?) {
        var province: String?
        var city: String?
        if let place = await GeocodingService.firstPlacemark(for: location),
           let area = place.administrativeArea,
           !area.isEmpty {
            province = area
            city = place.locality ?? place.subAdministrativeArea
        }
        if province != nil, city != nil {
            return (province, city)
        }

        let lat = location.coordinate.latitude
        let lon = location.coordinate.longitude
        guard let url = URL(string: "https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=\(lat)&longitude=\(lon)&localityLanguage=zh") else {
            return (province, city)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let response = try? JSONDecoder().decode(BCResponse.self, from: data) else {
            return (province, city)
        }
        if province == nil, let area = response.principalSubdivision, !area.isEmpty {
            province = area
        }
        if city == nil {
            city = [response.city, response.locality].compactMap { $0 }
                .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        return (province, city)
    }
}

/// 车顶灯带：上窄下宽的梯形
private struct LightBarShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let inset = rect.width * 0.10
        path.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// 车底光锥：上窄下宽，像灯打在车后的地面上
private struct BeamShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let inset = rect.width * 0.17
        path.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - 车辆详情(只读)

/// 点击车辆卡片后从底部弹出的车辆详情。
private struct VehicleDetailSheet: View {
    let garage: GarageService
    let vehicle: Vehicle
    let brandText: String
    let modelText: String
    var onSetDefault: (() async -> Bool)?

    @Environment(\.dismiss) private var dismiss
    @State private var isSettingDefault = false
    @State private var showSetDefaultFailed = false

    private struct DetailRow: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private var model: VehicleModel? {
        garage.model(for: vehicle.modelId)
    }

    private func trimmed(_ text: String?) -> String? {
        let value = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private var rows: [DetailRow] {
        var list: [DetailRow] = []
        if let type = trimmed(model?.modelType) { list.append(DetailRow(label: "车型", value: type)) }
        if let cc = model?.displacementCc { list.append(DetailRow(label: "排量", value: "\(cc)cc")) }
        if let color = trimmed(vehicle.color) { list.append(DetailRow(label: "颜色", value: color)) }
        if let nickname = trimmed(vehicle.nickname), !isRedundantNickname(nickname) {
            list.append(DetailRow(label: "昵称", value: nickname))
        }
        return list
    }

    /// 昵称若只是车型全名的复制(最常见的是添加车辆时自动写入的「春风 800NK」),
    /// 再展示一遍没有信息量，直接省略。
    private func isRedundantNickname(_ nickname: String) -> Bool {
        let modelName = model?.name ?? modelText
        let candidates = [
            modelName,
            modelText,
            "\(brandText) \(modelText)",
            "\(brandText) \(modelName)",
        ]
        let normalized = nickname.replacingOccurrences(of: " ", with: "").lowercased()
        return candidates.contains {
            $0.replacingOccurrences(of: " ", with: "").lowercased() == normalized
        }
    }

    private var estimatedHeight: CGFloat {
        var header: CGFloat = 46
        if vehicle.isDefault { header += 22 }
        header = max(header, 88)
        // 109 是早先按「胶囊 + 完成行 + 底部留白」估的，实测比内容高出一截：
        // 两行信息的默认车辆在「完成」下面还空着约 70pt。收到 78 后
        // 与其它底部面板（按钮下约一个安全区的量）观感一致。
        var height: CGFloat = 78
        height += header
        height += CGFloat(rows.count) * 38
        if !vehicle.isDefault, garage.vehicles.count > 1, onSetDefault != nil { height += 53 }
        return height
    }

    /// sheet 的 detent 高度包含底部安全区，而内容本身只按安全区以上布局。
    /// 不扣掉这段会让「完成」下面多出一整块空白。
    private var bottomSafeArea: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .keyWindow?.safeAreaInsets.bottom ?? 0
    }

    private var detentHeight: CGFloat {
        // 只按内容估算：测量值会和 detent 互相反馈，偶尔把 sheet 撑到远高于内容，
        // 在「完成」下面留出一大块空白。
        let base = estimatedHeight
        let maxAllowed = UIScreen.main.bounds.height - 80
        return min(maxAllowed, max(260, base + bottomSafeArea))
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.black.opacity(0.18))
                .frame(width: 36, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 14)

            header
                .padding(.horizontal, 20)
                .padding(.bottom, 10)

            if !rows.isEmpty {
                Divider().padding(.horizontal, 20)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Rectangle()
                                .fill(Theme.separator)
                                .frame(height: 1)
                        }
                        infoRow(row.label, row.value)
                    }
                }
                .padding(.horizontal, 20)
            }

            // 不在这里放 Spacer：Spacer 会把内容撑到 detent 高度，
            // 实测高度永远等于当前 detent，「完成」上方那块空白就收不掉。
            Divider()
                .padding(.top, 12)

            if !vehicle.isDefault, garage.vehicles.count > 1, let onSetDefault {
                Button {
                    guard !isSettingDefault else { return }
                    isSettingDefault = true
                    Task {
                        let ok = await onSetDefault()
                        isSettingDefault = false
                        if ok {
                            dismiss()
                        } else {
                            showSetDefaultFailed = true
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        if isSettingDefault {
                            ProgressView().controlSize(.small)
                        }
                        Text(isSettingDefault ? "正在设置" : "设为默认车辆")
                    }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                }
                .buttonStyle(RowPressStyle())
                .disabled(isSettingDefault)

                Divider()
            }

            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
            }
            .buttonStyle(RowPressStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 8)
        .background(Color.white)
        // 内容比估算更矮时，固定 detent 会把多出来的高度留在「完成」上方，
        // 中间空出近百 pt；改成按实测内容贴合，估算值只做兜底。
        .fittedSheetHeight(fallback: detentHeight)
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(Radius.sheet)
        .presentationBackground(Color.white)
        .wellwayDialog(
            isPresented: $showSetDefaultFailed,
            title: "设置失败",
            message: garage.errorMessage ?? "请检查网络后重试",
            buttons: [WellwayDialogButton(title: "知道了", role: .plain) {}]
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            // 与首页车辆卡保持一致：透明底、按 4:3 满幅填充。
            // 之前塞进 88x88 的圆角方块并额外留白，同一张车型图在弹窗里只剩邮票大小，
            // 看起来像换了另一张图。
            Group {
                if let photo = garage.photos[vehicle.id] {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                } else {
                    ModelImage(model: model)
                }
            }
            .frame(width: 104, height: 78)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                if !brandText.isEmpty {
                    Text(brandText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(headerModel)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.black)
                    .lineLimit(2)
                if vehicle.isDefault {
                    Text("默认")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Theme.lightField)
                        .clipShape(Capsule())
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// 目录缺失时首页只传车型空字符串：这里退回昵称，避免详情弹窗出现空标题。
    private var headerModel: String {
        if !modelText.isEmpty { return modelText }
        if let nickname = trimmed(vehicle.nickname) { return nickname }
        return "我的爱车"
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.black)
                .lineLimit(1)
        }
        .frame(height: 38)
    }

}


// MARK: - 深色玻璃卡片

private struct GlassCard: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.16), Color.white.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
    }
}

extension View {
    fileprivate func glassCard(_ radius: CGFloat) -> some View {
        modifier(GlassCard(radius: radius))
    }
}

/// MapKit 的原生图层不吃 clipShape / mask：用同色遮罩盖掉圆角外的部分。
/// 首页地图卡只圆上方两角，底边与隐私开关之间保持平直。
private struct NearbyMapCornerCover: View {
    let cornerRadius: CGFloat

    var body: some View {
        Rectangle()
            .fill(Color.white)
            .mask {
                Rectangle()
                    .overlay {
                        UnevenRoundedRectangle(
                            topLeadingRadius: cornerRadius,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: cornerRadius,
                            style: .continuous
                        )
                        .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

// MARK: - 全屏附近骑行动态地图

/// 从首页缩略图进入的全屏地图：可缩放、拖动、切图层。
/// 仍然只展示自己的位置和片区聚合人数，不出现其他骑手的头像、坐标或精确距离。
private struct NearbyActivityMapScreen: View {
    let regions: [NearbyActivityRegion]
    let coordinate: CLLocationCoordinate2D?
    let placeText: String
    @Binding var layerRawValue: String
    let onOpenRegion: (NearbyActivityRegion) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition = .automatic
    @State private var centeredOnce = false

    private var layer: WellwayMapLayer {
        WellwayMapLayer(rawValue: layerRawValue) ?? .standard
    }

    private var totalRiders: Int {
        regions.reduce(0) { $0 + $1.riderCount }
    }

    var body: some View {
        ZStack {
            mapContent

            VStack(spacing: 12) {
                topBar
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            VStack(spacing: 10) {
                Spacer(minLength: 0)
                if coordinate != nil {
                    HStack {
                        Spacer()
                        recenterButton
                    }
                    .padding(.horizontal, 16)
                }
                bottomPanel
            }
            .padding(.bottom, 10)
        }
        .background(Color.white)
        .onAppear(perform: centerCameraIfNeeded)
    }

    @ViewBuilder
    private var mapContent: some View {
        if let coordinate {
            Map(position: $camera) {
                Annotation("", coordinate: GeoCoordinate.wgs84ToGCJ02(coordinate), anchor: .center) {
                    selfMarker
                }
            }
            .mapStyle(layer.mapStyle)
            .environment(\.colorScheme, layer.colorScheme)
            .id(layer)
            .mapControlVisibility(.hidden)
            .accessibilityLabel("\(placeText)附近骑行动态地图")
            .ignoresSafeArea()
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.94, green: 0.96, blue: 0.94),
                             Color(red: 0.97, green: 0.97, blue: 0.95)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: 10) {
                    Image(systemName: "location.slash")
                        .font(.system(size: 26, weight: .medium))
                    Text("开启定位后，才能查看附近地图")
                        .font(.system(size: 14, weight: .semibold))
                    Text(placeText)
                        .font(.system(size: 12))
                }
                .foregroundStyle(Theme.textTertiary)
            }
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    Haptics.selection()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.96))
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
                        .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 3)
                }
                .buttonStyle(IconPressStyle(pressedOpacity: 0.72))
                .accessibilityLabel("关闭地图")

                Spacer(minLength: 0)

                layerMenu
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("附近骑行动态")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 4) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text(placeText)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.96))
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5)
                )
                .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 4)

                Spacer(minLength: 0)
            }
        }
    }

    private var layerMenu: some View {
        Menu {
            ForEach(WellwayMapLayer.allCases) { option in
                Button {
                    guard option != layer else { return }
                    Haptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        layerRawValue = option.rawValue
                    }
                } label: {
                    Label(
                        option.title,
                        systemImage: option == layer ? "checkmark" : option.icon
                    )
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 11, weight: .semibold))
                Text(layer.title)
                    .font(.system(size: 12, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Color.white.opacity(0.96))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 3)
        }
        .accessibilityLabel("地图图层")
        .accessibilityValue(layer.title)
        .accessibilityHint("切换浅色、深色、标准或卫星地图")
    }

    private var recenterButton: some View {
        Button {
            Haptics.selection()
            centerCamera(animated: true)
        } label: {
            Image(systemName: "location.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.96))
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(IconPressStyle(pressedOpacity: 0.72))
        .accessibilityLabel("回到我的位置")
    }

    private var bottomPanel: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(totalRiders)")
                    .font(NumericType.display(28, bold: true))
                    .foregroundStyle(Theme.textPrimary)
                Text("位摩友正在附近骑行")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Circle()
                        .fill(Theme.success)
                        .frame(width: 6, height: 6)
                    Text("仅骑行中")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if regions.isEmpty {
                Text("暂时没有在骑的摩友")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
            } else {
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 1)
                    .padding(.vertical, 10)

                VStack(spacing: 2) {
                    ForEach(regions.prefix(3)) { region in
                        regionRow(region)
                    }
                }
            }

            HStack(spacing: 5) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("仅展示片区聚合人数，不展示身份、坐标与精确距离")
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
        .padding(16)
        .background(Color.white.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 18, x: 0, y: 8)
        .padding(.horizontal, 16)
    }

    private func regionRow(_ region: NearbyActivityRegion) -> some View {
        Button {
            Haptics.selection()
            onOpenRegion(region)
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(Theme.success)
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(regionTitle(region.region))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(region.riderCount) 位在骑")
                            .font(NumericType.display(11.5, bold: false))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if region.recentCheckin {
                        Text("刚刚有人完成打卡")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    Text("路线")
                        .font(.system(size: 11.5, weight: .medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(Theme.textTertiary)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(regionTitle(region.region))，\(region.riderCount) 位摩友正在骑行")
        .accessibilityHint("打开该片区的路线合集")
    }

    private var selfMarker: some View {
        WellwayLocationPuck(
            mode: .consumer,
            size: .small,
            tint: Color(red: 0.04, green: 0.52, blue: 1.0)
        )
        .accessibilityLabel("你的位置")
    }

    private func centerCameraIfNeeded() {
        guard !centeredOnce else { return }
        centeredOnce = true
        centerCamera(animated: false)
    }

    private func centerCamera(animated: Bool) {
        guard let coordinate else { return }
        let mapCoordinate = GeoCoordinate.wgs84ToGCJ02(coordinate)
        let position = MapCameraPosition.region(MKCoordinateRegion(
            center: mapCoordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
        ))
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) {
                camera = position
            }
        } else {
            camera = position
        }
    }

    private func regionTitle(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = ["特别行政区", "维吾尔自治区", "壮族自治区", "回族自治区",
                        "自治区", "自治州", "自治县", "地区", "盟", "省", "市", "区", "县"]
        for suffix in suffixes where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            break
        }
        if let range = text.range(of: "(?:[\\u4e00-\\u9fa5]{1,3}族)+$", options: .regularExpression) {
            text.removeSubrange(range)
        }
        guard !text.isEmpty else { return raw }
        return text.hasSuffix("片区") ? text : text + "片区"
    }
}

