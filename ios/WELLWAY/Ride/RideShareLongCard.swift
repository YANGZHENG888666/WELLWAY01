import SwiftUI
import UIKit
import MapKit

/// 骑行分享长图：540×960pt，导出 2x 为 1080×1920。
/// 中部用真实卫星地图 + 本次 GPS 轨迹，底部保留全部真实指标。
struct RideShareLongCard: View {
    static let size = CGSize(width: 540, height: 960)
    static let mapSize = CGSize(width: 468, height: 520)

    let routeName: String
    let dateText: String
    let endpoints: String
    let metrics: [(label: String, value: String)]
    let mapImage: UIImage?
    let hasTrack: Bool

    private var heroMetrics: [(label: String, value: String)] { Array(metrics.prefix(3)) }
    private var extraMetrics: [(label: String, value: String)] { Array(metrics.dropFirst(3)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color(red: 0.09, green: 0.10, blue: 0.11), Theme.darkBackground],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Image("Wordmark")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(Color.white.opacity(0.94))
                        .frame(width: 106, height: 32)
                        .accessibilityLabel("WellWay")
                    Spacer(minLength: 12)
                    Text("RIDE RECORD")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(2.4)
                        .foregroundStyle(Color.white.opacity(0.42))
                }

                if !dateText.isEmpty {
                    Text(dateText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .padding(.top, 24)
                }

                Text(routeName)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 7)

                if !endpoints.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.5))
                        Text(endpoints)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.58))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.top, 8)
                }

                mapPanel
                    .padding(.top, 24)

                heroMetricsRow
                    .padding(.top, 26)

                if !extraMetrics.isEmpty {
                    extraMetricsRow
                        .padding(.top, 16)
                }

                Spacer(minLength: 0)

                footer
            }
            .padding(36)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var mapPanel: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .fill(Theme.darkCard)

            if let mapImage {
                Image(uiImage: mapImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.mapSize.width, height: Self.mapSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    }

                LinearGradient(
                    colors: [.clear, .black.opacity(0.42)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .frame(height: 120)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
                .allowsHitTesting(false)

                Text("地图数据 © Apple")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.36))
                    .clipShape(Capsule())
                    .padding(10)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "map")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.34))
                    Text("本次骑行未记录轨迹")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                    Text("开启定位后可生成卫星路线图")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.32))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: Self.mapSize.width, height: Self.mapSize.height)
        .clipped()
    }

    @ViewBuilder
    private var heroMetricsRow: some View {
        if heroMetrics.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: 0) {
                ForEach(Array(heroMetrics.enumerated()), id: \.offset) { index, metric in
                    if index > 0 {
                        Rectangle()
                            .fill(Color.white.opacity(0.14))
                            .frame(width: 1, height: 42)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(metric.value)
                            .font(NumericType.display(25))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.58)
                        Text(metric.label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, index == 0 ? 0 : 14)
                }
            }
        }
    }

    @ViewBuilder
    private var extraMetricsRow: some View {
        HStack(spacing: 8) {
            ForEach(Array(extraMetrics.enumerated()), id: \.offset) { _, metric in
                VStack(alignment: .leading, spacing: 3) {
                    Text(metric.label)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.44))
                    Text(metric.value)
                        .font(NumericType.display(13))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(minWidth: 118, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("WELLWAY")
                .font(.system(size: 9, weight: .bold))
                .tracking(3)
                .foregroundStyle(Color.white.opacity(0.34))
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 1)
            Text("记录每一段路")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.28))
                .fixedSize()
        }
    }
}

@MainActor
enum RideShareLongCardRenderer {
    /// 卫星快照取不到时返回 nil，调用方回退到旧版 4:5 分享卡，避免分享入口直接失败。
    static func image(
        routeName: String,
        dateText: String,
        endpoints: String,
        metrics: [(label: String, value: String)],
        coordinates: [CLLocationCoordinate2D]
    ) async -> UIImage? {
        let hasTrack = coordinates.count >= 2
        var mapImage: UIImage?
        if hasTrack {
            mapImage = await RideSatelliteSnapshot.trackImage(
                coordinates: coordinates,
                size: RideShareLongCard.mapSize
            )
            if mapImage == nil { return nil }
        }

        let card = RideShareLongCard(
            routeName: routeName,
            dateText: dateText,
            endpoints: endpoints,
            metrics: Array(metrics.prefix(5)),
            mapImage: mapImage,
            hasTrack: hasTrack
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

/// 卫星地图快照 + 轨迹叠加。起终点用白圈区分：起点绿芯、终点黑芯。
enum RideSatelliteSnapshot {
    static func trackImage(
        coordinates: [CLLocationCoordinate2D],
        size: CGSize
    ) async -> UIImage? {
        guard coordinates.count >= 2 else { return nil }

        let options = MKMapSnapshotter.Options()
        options.mapType = .satellite
        options.size = size
        options.showsBuildings = false
        options.pointOfInterestFilter = .excludingAll
        options.region = region(for: coordinates)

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
            image.draw(at: .zero)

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
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: 12, color: UIColor.black.withAlphaComponent(0.55).cgColor)
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(8)
            cg.addPath(path.cgPath)
            cg.strokePath()
            cg.restoreGState()

            drawMarker(at: first, inner: UIColor(red: 0.19, green: 0.78, blue: 0.43, alpha: 1), in: cg)
            drawMarker(at: last, inner: UIColor(red: 0.06, green: 0.07, blue: 0.08, alpha: 1), in: cg)
        }
    }

    private static func drawMarker(at point: CGPoint, inner: UIColor, in context: CGContext) {
        let outer: CGFloat = 13
        let innerRadius: CGFloat = 7.5

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 2), blur: 8, color: UIColor.black.withAlphaComponent(0.45).cgColor)
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: CGRect(x: point.x - outer, y: point.y - outer, width: outer * 2, height: outer * 2))
        context.restoreGState()

        context.setFillColor(inner.cgColor)
        context.fillEllipse(in: CGRect(
            x: point.x - innerRadius,
            y: point.y - innerRadius,
            width: innerRadius * 2,
            height: innerRadius * 2
        ))
    }

    private static func region(for coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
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
        // 1.6 倍留白让轨迹不贴边；最小跨度避免短距离骑行把卫星图放得过大。
        let span = MKCoordinateSpan(
            latitudeDelta: max((maxLat - minLat) * 1.6, 0.0035),
            longitudeDelta: max((maxLng - minLng) * 1.6, 0.0035)
        )
        return MKCoordinateRegion(center: center, span: span)
    }
}
