import SwiftUI
import MapKit
import CoreLocation
import UserNotifications

/// 用户在出发前确认「先记录再使用外部地图」后，待骑行页启动本地定位再执行的地图跳转。
struct PendingExternalMapOpen: Equatable {
    let kind: String
    let toStart: Bool
    let currentLat: Double?
    let currentLng: Double?
    let startLat: Double?
    let startLng: Double?
    let endLat: Double?
    let endLng: Double?
}

/// 导航方式选择全局呈现状态：由 MainTabView 挂载覆盖层(盖住 Tab 栏),
/// 避开 iOS 26 浮动式 sheet 底部留白问题，保证面板贴底且完全不透明。
@Observable
@MainActor
final class NavChoiceCenter {
    var isPresented = false
    var route: Route?
    var onWellway: ((RideConnectorTarget?) -> Void)?
    var startLat: Double?
    var startLng: Double?
    var endLat: Double?
    var endLng: Double?
    /// 用户当前定位(打开第三方导航时作为起点，实现「当前位置-起点-终点」三段同步)
    var currentLat: Double?
    var currentLng: Double?
    /// 定位请求是否在途(面板顶部显示「正在获取当前位置…」)
    var isLocating = false
    /// 已选择「先导航到路线起点」:回到 App 后检测是否已到达起点附近
    var awaitingArrivalAtStart = false
    /// 上次选择的第三方地图(起点段与终点段保持一致)
    var lastExternalKind: String?
    /// 出发前置为 true：定位完成后先问「先去起点还是终点」，
    /// 而不是等用户点了某个地图 App 之后才提示。
    var askTargetOnOpen = false
    /// 已确认先开始记录，等骑行页启动本地定位后再打开的外部地图。
    var pendingExternalMap: PendingExternalMapOpen?

    /// 距路线起点的公里数(nil=缺起点坐标或定位)
    var distanceToStartKm: Double? {
        guard let currentLat, let currentLng, let startLat, let startLng else { return nil }
        let here = CLLocation(latitude: currentLat, longitude: currentLng)
        let start = CLLocation(latitude: startLat, longitude: startLng)
        return here.distance(from: start) / 1000
    }

    /// 距路线终点的公里数(nil=缺终点坐标或定位)
    var distanceToEndKm: Double? {
        guard let currentLat, let currentLng, let endLat, let endLng else { return nil }
        let here = CLLocation(latitude: currentLat, longitude: currentLng)
        let end = CLLocation(latitude: endLat, longitude: endLng)
        return here.distance(from: end) / 1000
    }

    private var fetcher = OneShotLocationFetcher()
    private(set) var locationTask: Task<Void, Never>?

    /// 单飞定位：已有在途请求时直接等待其完成，避免并发覆盖 continuation
    func fetchCurrentLocation() async {
        if isLocating {
            await locationTask?.value
            return
        }
        isLocating = true
        let task = Task {
            let loc = await fetcher.fetchLocation()
            isLocating = false
            if let loc {
                currentLat = loc.coordinate.latitude
                currentLng = loc.coordinate.longitude
            }
        }
        locationTask = task
        await task.value
    }

    /// 打开第三方地图。toStart=true 时只导航到路线起点，否则导航到路线终点；
    /// 起点判定后不再用多段停靠，避免第三方不支持。
    func openExternalMap(kind: String, toStart: Bool = false) {
        guard let route else { return }
        MapNavigator.open(
            kind: kind,
            route: route,
            current: currentLat.flatMap { lat in currentLng.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } },
            start: startLat.flatMap { lat in startLng.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } },
            end: endLat.flatMap { lat in endLng.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } },
            toStart: toStart
        )
    }

    /// 暂存待打开的外部地图，由骑行页在本地定位启动后消费。
    func stageExternalMapAfterRecording(kind: String, toStart: Bool = false) {
        pendingExternalMap = PendingExternalMapOpen(
            kind: kind,
            toStart: toStart,
            currentLat: currentLat,
            currentLng: currentLng,
            startLat: startLat,
            startLng: startLng,
            endLat: endLat,
            endLng: endLng
        )
    }

    func takePendingExternalMap() -> PendingExternalMapOpen? {
        defer { pendingExternalMap = nil }
        return pendingExternalMap
    }

    func clearPendingExternalMap() {
        pendingExternalMap = nil
    }
}

/// 导航方式选择(Figma「导航方式选择」)
struct NavChoiceSheet: View {
    /// 面板阶段：选导航方式 / 不在起点附近的确认 / 外部导航开始记录确认 / 定位失败
    enum Stage { case choice, chooseTarget, confirmStart, recordExternal, locationError }

    /// 用户明确选择的接驳目标：先去路线起点，还是直接去终点
    enum Target: Equatable { case start, end }

    @Binding var isPresented: Bool
    let route: Route
    var startLat: Double?
    var startLng: Double?
    var endLat: Double?
    var endLng: Double?
    var currentLat: Double?
    var currentLng: Double?
    var isLocating = false
    /// 数据源(挂载方传入):定位等异步更新后，按钮点击仍能读到最新值
    var center: NavChoiceCenter?
    /// 正在进行的定位任务(供入口等待定位完成后自动判定)
    var locationTask: Task<Void, Never>?
    /// 重新获取定位(由挂载方注入)
    var onRetryLocation: (() -> Void)?
    /// 调试入口：直接展示「不在起点附近」确认状态
    var autoConfirmGoToStart = false
    /// 调试入口：直接展示定位失败状态
    var autoLocationError = false
    /// 已经在 App 内记录骑行时，选择 WellWay 只表示留在当前记录，不重新开始
    var onWellwayChoice: ((RideConnectorTarget?) -> Void)? = nil
    /// 任何一条路径打开第三方地图后回调，供骑行页同步「外部地图」状态
    var onExternalKindSelected: ((String) -> Void)? = nil
    /// 出发前选择第三方地图时，是否先确认「开始记录本次骑行」；
    /// 已在骑行中打开导航面板时不会再重复询问。
    var confirmBeforeRecording = true
    let onWellway: (RideConnectorTarget?) -> Void

    @State private var stage: Stage = .choice
    /// 遮罩与面板拆开做入场：遮罩只淡入，面板单独上滑。
    /// 以前整屏视图共用 `.move(edge: .bottom)`，深色遮罩会从底部扫过整屏，看起来像闪。
    @State private var isShown = false
    /// 等待确认的第三方地图类型(amap / baidu / tencent / apple / google)
    @State private var pendingExternalKind: String?
    /// 用户在「不在起点附近」阶段选定的目标；nil 表示沿用原有判定
    @State private var chosenTarget: Target?
    /// 白名单 + canOpenURL 过滤后的已安装导航 App
    @State private var availableApps: [MapAppKind] = [.wellway, .apple]

    /// 距路线起点的公里数(nil=缺起点坐标或定位)
    private var distanceToStartKm: Double? {
        let curLat = center?.currentLat ?? currentLat
        let curLng = center?.currentLng ?? currentLng
        let sLat = center?.startLat ?? startLat
        let sLng = center?.startLng ?? startLng
        guard let curLat, let curLng, let sLat, let sLng else { return nil }
        let here = CLLocation(latitude: curLat, longitude: curLng)
        let start = CLLocation(latitude: sLat, longitude: sLng)
        return here.distance(from: start) / 1000
    }

    /// 距路线终点的公里数(nil=缺终点坐标或定位)
    private var distanceToEndKm: Double? {
        let curLat = center?.currentLat ?? currentLat
        let curLng = center?.currentLng ?? currentLng
        let eLat = center?.endLat ?? endLat
        let eLng = center?.endLng ?? endLng
        guard let curLat, let curLng, let eLat, let eLng else { return nil }
        let here = CLLocation(latitude: curLat, longitude: curLng)
        let end = CLLocation(latitude: eLat, longitude: eLng)
        return here.distance(from: end) / 1000
    }

    /// 是否已在路线起点附近(500m 内)。定位未知时不臆断，按「在起点」处理。
    private var atRouteStart: Bool {
        guard let d = distanceToStartKm else { return true }
        return d <= 0.5
    }

    /// 是否已在路线终点附近(500m 内)。定位未知时不能臆断，返回 false。
    private var atRouteEnd: Bool {
        guard let d = distanceToEndKm else { return false }
        return d <= 0.5
    }

    /// 超出该距离视为异地路线：不再建议「先骑到起点」(100 km 内仍属正常接驳)
    private var isFarFromStart: Bool {
        (distanceToStartKm ?? 0) >= 100
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(isShown ? 0.2 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    if stage == .choice { dismissPanel() } else { stage = .choice }
                }

            VStack(spacing: 0) {
                Capsule()
                    .fill(Theme.separator)
                    .frame(width: 40, height: 5)
                    .padding(.top, 10)

                switch stage {
                case .choice: choiceContent
                case .chooseTarget: chooseTargetContent
                case .confirmStart: confirmStartContent
                case .recordExternal: recordExternalContent
                case .locationError: locationErrorContent
                }
            }
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
                    .fill(Color.white)
                    .ignoresSafeArea(edges: .bottom)
            }
            .offset(y: isShown ? 0 : 900)
        }
        .pageMark(52)
        .onAppear {
            // 等首帧按 isShown=false 布局后再动画，避免直接以终态插入导致动画被吞。
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.9)) {
                    isShown = true
                }
            }
        }
        .task {
            availableApps = MapAppCatalog.available()
            if autoConfirmGoToStart {
                pendingExternalKind = "amap"
                stage = .confirmStart
            } else if autoLocationError {
                pendingExternalKind = "amap"
                stage = .locationError
            } else if center?.askTargetOnOpen == true {
                // 定位可能还在路上：等当前这次定位结束再判断，
                // 避免面板先闪一下导航方式列表再跳成目标选择。
                // 面板出现和 presentNavChoice() 发起的定位是两个异步任务，
                // 首帧时 locationTask 可能还没来得及写入。此时主动补一次定位，
                // 不能直接跳过判定，否则会永远停在普通导航方式列表。
                if center?.currentLat == nil || center?.currentLng == nil {
                    if let task = center?.locationTask ?? locationTask {
                        await task.value
                    }
                    if center?.currentLat == nil || center?.currentLng == nil {
                        await center?.fetchCurrentLocation()
                    }
                }
                center?.askTargetOnOpen = false
                if let dStart = distanceToStartKm, let dEnd = distanceToEndKm,
                   dStart > 0.5, dEnd > 0.5 {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        stage = .chooseTarget
                    }
                } else if distanceToStartKm == nil {
                    // 定位失败时仍让用户先选接驳目标；第三方地图可用自己的定位，
                    // 不应该把出发流程卡在一个没有结果的加载态。
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        stage = .chooseTarget
                    }
                }
            }
        }
    }

    // MARK: - 选导航方式

    private var choiceContent: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择导航方式")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)

            if startLat != nil, startLng != nil {
                statusRow
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    .padding(.bottom, 12)
            } else {
                Color.clear.frame(height: 12)
            }

            if let chosenTarget {
                HStack(spacing: 6) {
                    WellwayNavArrow()
                        .frame(width: 13, height: 12)
                    Text(chosenTarget == .start ? "前往路线起点" : "前往路线终点")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            self.chosenTarget = nil
                            stage = .chooseTarget
                        }
                    } label: {
                        Text("更改")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(IconPressStyle(pressedOpacity: 0.6))
                }
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Theme.lightField)
                .clipShape(Capsule())
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            VStack(spacing: 0) {
                Button {
                    chooseWellway(chosenTarget.map {
                        $0 == .start ? RideConnectorTarget.start : RideConnectorTarget.end
                    })
                } label: {
                    navRow(
                        kind: .wellway,
                        subtitle: wellwaySubtitle
                    )
                }
            }
            .padding(.horizontal, 20)

            HStack {
                Text("手机内已安装的导航 App")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 2)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(availableApps.filter { $0 != .wellway }) { kind in
                        Button {
                            handleExternalNavigation(kind.rawValue)
                        } label: {
                            navRow(
                                kind: kind,
                                subtitle: kind.subtitle,
                                badge: center?.lastExternalKind == kind.rawValue ? "上次使用" : nil
                            )
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .frame(maxHeight: 360)
            .scrollBounceBehavior(.basedOnSize)

            Button {
                dismissPanel()
            } label: {
                Text("取消")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
            }
        }
    }

    // MARK: - 不在起点附近

    /// 出发前的接驳选择：用户既不在起点、也不在终点 500m 内时，
    /// 先明确「这次要去哪个地点」，再由地图 App 提供对应路线。
    private var chooseTargetContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(confirmTitle)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 18)

            Text(destinationDistanceCopy)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    chosenTarget = .start
                    stage = .choice
                }
            } label: {
                destinationChoiceLabel(
                    title: "导航到起点",
                    detail: route.startName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                        ? route.startName!
                        : "路线起点",
                    distance: distanceToStartKm,
                    isPrimary: true
                )
            }
            .buttonStyle(SolidPressStyle())
            .padding(.top, 22)

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    chosenTarget = .end
                    stage = .choice
                }
            } label: {
                destinationChoiceLabel(
                    title: "导航到终点",
                    detail: route.endName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                        ? route.endName!
                        : "路线终点",
                    distance: distanceToEndKm,
                    isPrimary: false
                )
            }
            .buttonStyle(SolidPressStyle())
            .padding(.top, 12)

            Rectangle()
                .fill(Theme.separator)
                .frame(height: 1)
                .padding(.top, 14)

            Button {
                chooseWellway(nil)
            } label: {
                VStack(spacing: 2) {
                    Text("从当前位置直接开始记录")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("不导航到起点或终点，只记录本次轨迹")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 56)
            }
            .buttonStyle(RowPressStyle())

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { stage = .choice }
            } label: {
                Text("取消")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(RowPressStyle())
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private var confirmStartContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(confirmTitle)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 18)

            Text(destinationDistanceCopy)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Button {
                chooseWellway(.start)
            } label: {
                navRow(
                    kind: .wellway,
                    subtitle: "用 WellWay 导航到起点，接到后自动开始记录"
                )
            }
            .padding(.top, 18)

            Button {
                guard let kind = pendingExternalKind else { return }
                pendingExternalKind = nil
                center?.lastExternalKind = kind
                center?.awaitingArrivalAtStart = true
                dismissPanel()
                onExternalKindSelected?(kind)
                center?.openExternalMap(kind: kind, toStart: true)
            } label: {
                destinationChoiceLabel(
                    title: "导航到起点",
                    detail: route.startName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                        ? route.startName!
                        : "路线起点",
                    distance: distanceToStartKm,
                    isPrimary: true
                )
            }
            .buttonStyle(SolidPressStyle())
            .padding(.top, 12)

            if !atRouteEnd {
                Button {
                    guard let kind = pendingExternalKind else { return }
                    if confirmBeforeRecording {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            stage = .recordExternal
                        }
                        return
                    }
                    pendingExternalKind = nil
                    center?.lastExternalKind = kind
                    center?.awaitingArrivalAtStart = false
                    dismissPanel()
                    onExternalKindSelected?(kind)
                    center?.openExternalMap(kind: kind, toStart: false)
                } label: {
                    destinationChoiceLabel(
                        title: "导航到终点",
                        detail: route.endName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                            ? route.endName!
                            : "路线终点",
                        distance: distanceToEndKm,
                        isPrimary: false
                    )
                }
                .buttonStyle(SolidPressStyle())
                .padding(.top, 12)
            }

            Rectangle()
                .fill(Theme.separator)
                .frame(height: 1)
                .padding(.top, 6)

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { stage = .choice }
            } label: {
                Text("取消")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
            }
            .buttonStyle(RowPressStyle())
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    // MARK: - 外部导航开始记录确认

    /// 用户选择第三方地图时，明确区分「边记录边导航」和「只导航」，
    /// 避免直接跳走后整段骑行没有轨迹、里程与途中相遇。
    private var recordExternalContent: some View {
        let app = pendingExternalApp
        return VStack(alignment: .leading, spacing: 0) {
            Text("开始记录本次骑行？")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 18)

            Text("将打开\(app.title)。WellWay 会在后台继续记录轨迹、里程和途中相遇。")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Theme.primary)
                    .frame(width: 42, height: 42)
                    .overlay {
                        WellwayNavArrow()
                            .frame(width: 20, height: 20)
                            .foregroundStyle(.white)
                    }

                VStack(alignment: .leading, spacing: 3) {
                    Text(route.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text("当前位置 → \(routeEndName)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(estimatedTripDistanceText)
                    .font(NumericType.display(13))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 72)
            .background(Theme.lightField)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .padding(.top, 18)

            HStack(spacing: 7) {
                Image(systemName: "lock")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
                Text("位置仅用于本次骑行记录，不会自动公开")
                    .font(.system(size: 12))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textTertiary)
            .padding(.top, 12)

            Button {
                Haptics.tap()
                startExternalRecording()
            } label: {
                HStack(spacing: 8) {
                    MapAppIcon(kind: app, size: 22)
                    Text("开始记录并打开\(app.title)")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Theme.primary)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(SolidPressStyle())
            .padding(.top, 16)

            Button {
                navigateOnlyExternal()
            } label: {
                Text("仅导航，不记录")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Theme.lightField)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(SolidPressStyle())
            .padding(.top, 10)

            Button {
                pendingExternalKind = nil
                dismissPanel()
            } label: {
                Text("取消")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(RowPressStyle())
            .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private var confirmTitle: String {
        if atRouteEnd { return "你已在路线终点附近" }
        return isFarFromStart ? "路线距离较远" : "你不在路线起点附近"
    }

    private var pendingExternalApp: MapAppKind {
        pendingExternalKind.flatMap(MapAppKind.init(rawValue:)) ?? .amap
    }

    private var routeEndName: String {
        let name = route.endName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "路线终点" : name
    }

    /// 当前到起点若有一段接驳，和路线全程相加作为本次预计骑行距离。
    private var estimatedTripDistanceText: String {
        let routeKm = Double(route.distanceM) / 1000
        let connectorKm = (distanceToStartKm ?? 0) > 0.5 ? (distanceToStartKm ?? 0) : 0
        let totalKm = routeKm + connectorKm
        if totalKm >= 1 {
            return String(format: "约 %.1f km", totalKm)
        }
        return "约 \(Int((totalKm * 1000).rounded())) m"
    }

    /// 明确写出「到起点」和「到终点」各有多远，用户才知道该选哪一个；
    /// 如果已经在终点附近，就只引导去起点，不再给出无意义的「导航到终点」。
    private var destinationDistanceCopy: String {
        if atRouteEnd {
            let distance = distanceToStartKm.map {
                $0 >= 1 ? String(format: "距起点约 %.1f km。", $0)
                        : "距起点约 \(Int(($0 * 1000).rounded())) m。"
            } ?? ""
            return distance + "让地图 App 带你到路线起点，到达后回到 WellWay 即可开始记录这条路线。"
        }
        var parts: [String] = []
        if let start = distanceToStartKm, start >= 0.1 {
            parts.append(String(format: "距起点约 %.1f km", start))
        }
        if let end = distanceToEndKm, end >= 0.1 {
            parts.append(String(format: "距终点约 %.1f km", end))
        }
        let distances = parts.isEmpty ? "" : parts.joined(separator: "，") + "。"
        if isFarFromStart {
            return distances + "建议抵达路线附近后再开始骑行；也可以让地图 App 先带你到起点或终点。"
        }
        return distances + "请选择先导航到起点还是终点，地图 App 会提供前往该地点的路线。"
    }

    private func destinationChoiceLabel(
        title: String,
        detail: String,
        distance: Double?,
        isPrimary: Bool
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12, weight: .regular))
                    .opacity(0.68)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let distance {
                Text(distance >= 1
                     ? String(format: "%.1f km", distance)
                     : "\(Int((distance * 1000).rounded())) m")
                    .font(NumericType.display(14))
                    .opacity(0.78)
            }
        }
        .foregroundStyle(isPrimary ? Color.white : Theme.textPrimary)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .background(isPrimary ? Color.black : Theme.lightField)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    // MARK: - 定位失败

    private var locationErrorContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("无法获取你的位置")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 18)

            Text("可以重试，或让地图 App 使用自己的定位先导航到路线起点。")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { stage = .choice }
                onRetryLocation?()
            } label: {
                Text("重新获取")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            }
            .buttonStyle(SolidPressStyle())
            .padding(.top, 22)

            Button {
                guard let kind = pendingExternalKind else { return }
                pendingExternalKind = nil
                center?.lastExternalKind = kind
                center?.awaitingArrivalAtStart = true
                dismissPanel()
                onExternalKindSelected?(kind)
                center?.openExternalMap(kind: kind, toStart: true)
            } label: {
                Text("先导航到路线起点")
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.textPrimary.opacity(0.86))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
            }
            .buttonStyle(SolidPressStyle())
            .padding(.top, 12)

            Rectangle()
                .fill(Theme.separator)
                .frame(height: 1)
                .padding(.top, 6)

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { stage = .choice }
            } label: {
                Text("取消")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
            }
            .buttonStyle(RowPressStyle())
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private func dismissPanel() {
        withAnimation(.easeInOut(duration: 0.24)) {
            isShown = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
            isPresented = false
        }
    }

    /// WellWay 行必须始终可选：选中接驳目标后仍要能在应用内导航，
    /// 否则用户只能被迫跳到第三方地图。
    private func chooseWellway(_ target: RideConnectorTarget?) {
        dismissPanel()
        (onWellwayChoice ?? onWellway)(target)
    }

    /// 确认记录后先启动 WellWay 骑行会话，再打开第三方地图导航到终点。
    private func startExternalRecording() {
        guard let kind = pendingExternalKind else { return }
        pendingExternalKind = nil
        center?.lastExternalKind = kind
        center?.awaitingArrivalAtStart = false
        onExternalKindSelected?(kind)
        // 真正的地图跳转交给 RidingView：等 RideService 启动本地定位后再打开，
        // 避免外部地图先起来、定位还没开始导致最初路段漏记。
        center?.stageExternalMapAfterRecording(kind: kind, toStart: false)
        chooseWellway(nil)
    }

    /// 只借用第三方地图前往终点，不创建本次骑行记录。
    private func navigateOnlyExternal() {
        guard let kind = pendingExternalKind else { return }
        pendingExternalKind = nil
        center?.lastExternalKind = kind
        center?.awaitingArrivalAtStart = false
        dismissPanel()
        onExternalKindSelected?(kind)
        center?.openExternalMap(kind: kind, toStart: false)
    }

    private var wellwaySubtitle: String {
        switch chosenTarget {
        case .start:
            return "用 WellWay 导航到起点"
        case .end:
            return "用 WellWay 导航到终点"
        case nil:
            return atRouteStart
                ? "记录轨迹与打卡"
                : "从当前位置开始记录，可先骑到路线起点"
        }
    }

    /// 第三方地图入口：按用户当前位置分流
    /// - 已在路线起点附近：直接导航到终点，并同步开始 App 内记录；
    /// - 不在起点附近：先让用户明确选择要去起点还是终点，再交给地图 App 规划路线。
    private func handleExternalNavigation(_ kind: String) {
        // 出发前已明确选择接驳目标：只做第三方导航，不把接驳路程计入本次路线记录。
        // 此分支不依赖 App 是否拿到定位，地图 App 可以使用自己的定位能力。
        if let chosenTarget {
            switch chosenTarget {
            case .start:
                dismissPanel()
                center?.lastExternalKind = kind
                onExternalKindSelected?(kind)
                center?.awaitingArrivalAtStart = true
                center?.openExternalMap(kind: kind, toStart: true)
            case .end:
                pendingExternalKind = kind
                if confirmBeforeRecording {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        stage = .recordExternal
                    }
                } else {
                    navigateOnlyExternal()
                }
            }
            return
        }
        guard center?.currentLat != nil, center?.currentLng != nil else {
            if isLocating, let task = locationTask {
                // 定位仍在进行：等它完成后自动继续判定
                Task {
                    await task.value
                    handleExternalNavigation(kind)
                }
                return
            }
            pendingExternalKind = kind
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { stage = .locationError }
            return
        }
        if atRouteStart {
            if confirmBeforeRecording {
                pendingExternalKind = kind
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    stage = .recordExternal
                }
            } else {
                dismissPanel()
                center?.lastExternalKind = kind
                center?.awaitingArrivalAtStart = false
                onExternalKindSelected?(kind)
                center?.openExternalMap(kind: kind)
            }
        } else {
            pendingExternalKind = kind
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { stage = .confirmStart }
        }
    }

    /// 面板顶部状态行：距起终点距离 / 是否已到达 / 定位中
    @ViewBuilder
    private var statusRow: some View {
        if let d = distanceToStartKm {
            if d <= 0.5 {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.success)
                        // 装饰图标：读屏会单独念出一个「Selected」，和下面的文案重复
                        .accessibilityHidden(true)
                    Text("已到达路线起点，可直接导航至终点")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "location")
                        .font(.system(size: 12))
                        .accessibilityHidden(true)
                    Text(statusDistanceText)
                        .font(.system(size: 13))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.textSecondary)
            }
        } else {
            let locating = center?.isLocating ?? isLocating
            HStack(spacing: 6) {
                if locating {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在获取当前位置…")
                        .font(.system(size: 13))
                } else {
                    Image(systemName: "location.slash")
                        .font(.system(size: 12))
                        .accessibilityHidden(true)
                    Text("当前位置暂不可用，地图 App 会使用自己的定位")
                        .font(.system(size: 13))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textSecondary)
        }
    }

    private var statusDistanceText: String {
        var parts: [String] = []
        if let start = distanceToStartKm {
            parts.append(start >= 1
                         ? String(format: "距起点 %.1f km", start)
                         : "距起点 \(Int((start * 1000).rounded())) m")
        }
        if let end = distanceToEndKm {
            parts.append(end >= 1
                         ? String(format: "距终点 %.1f km", end)
                         : "距终点 \(Int((end * 1000).rounded())) m")
        }
        if atRouteEnd {
            return "你已在路线终点附近，可先导航到路线起点"
        }
        if isFarFromStart {
            return parts.joined(separator: "  ") + "，建议抵达当地后再出发"
        }
        return parts.joined(separator: "  ") + "，可先导航到起点或终点"
    }

    private func navRow(kind: MapAppKind, subtitle: String, badge: String? = nil) -> some View {
        HStack(spacing: 12) {
            MapAppIcon(kind: kind, size: 42)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(kind.title)
                        .font(.system(size: 16, weight: kind == .wellway ? .semibold : .medium))
                        .foregroundStyle(Theme.textPrimary)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.lightField)
                            .clipShape(Capsule())
                    }
                }
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.chevron)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.separator).frame(height: 1)
        }
    }
}

/// 骑行总结展示载体：通过 fullScreenCover(item:) 原子传值
struct RideSummaryItem: Identifiable {
    let id = UUID()
    let summary: RideSummary
}

/// 骑行中(Figma「骑行中」):速度 / 里程 / 时长 / 地图轨迹 / 暂停结束
/// 全局骑行会话：全屏 HUD 收起后仍持有 RideService，定位与计时继续，
/// 用户可以在其他 Tab 浏览；出发页的内嵌骑行卡负责恢复 HUD。
@Observable
@MainActor
final class ActiveRideCenter {
    struct Request {
        let route: Route
        let checkpoints: [Checkpoint]
        let vehicleId: UUID?
        let vehicleName: String?
        /// 出发页内嵌骑行卡展示当前车型真图；自由骑行等没有车辆时为 nil。
        let vehicleImageUrl: String?
        let resumeSession: ActiveRideSession?
        /// 本次记录是否要先在应用内导航到路线起点/终点。
        let connectorTarget: RideConnectorTarget?
        /// 用户确认先记录后使用的第三方地图；本地定位启动后由骑行页打开。
        let externalMap: PendingExternalMapOpen?
    }

    var isPresented = false
    var isMinimized = false
    private(set) var request: Request?
    /// 由 RidingView 创建并回填；收起 HUD 时这个引用保证骑行不中断。
    var ride: RideService?

    var hasActiveRide: Bool { request != nil && ride != nil }

    func begin(
        route: Route,
        checkpoints: [Checkpoint],
        vehicleId: UUID?,
        vehicleName: String?,
        vehicleImageUrl: String? = nil,
        resumeSession: ActiveRideSession? = nil,
        connectorTarget: RideConnectorTarget? = nil,
        externalMap: PendingExternalMapOpen? = nil
    ) {
        // 已有骑行时不要覆盖：从任意入口再次点「开始骑行」只回到当前 HUD。
        if request != nil, ride != nil {
            restore()
            return
        }
        request = Request(
            route: route,
            checkpoints: checkpoints,
            vehicleId: vehicleId,
            vehicleName: vehicleName,
            vehicleImageUrl: vehicleImageUrl,
            resumeSession: resumeSession,
            connectorTarget: connectorTarget,
            externalMap: externalMap
        )
        isMinimized = false
        isPresented = true
    }

    func minimize() {
        guard ride != nil else { return }
        isMinimized = true
        isPresented = false
    }

    func restore() {
        guard ride != nil else { return }
        isMinimized = false
        isPresented = true
    }

    /// 总结页确认完成后调用：清空会话，悬浮条与 HUD 一并消失。
    func finish() {
        ride = nil
        request = nil
        isPresented = false
        isMinimized = false
    }
}

struct RidingView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// 深色 HUD 期间把根视图外观压成深色(HUD 是全屏的,下层不可见)
    private var screenAppearance: ScreenAppearance { .shared }

    let route: Route
    let checkpoints: [Checkpoint]
    let vehicleId: UUID?
    let vehicleName: String?
    /// 本次出发选中的车型透明图；与首页/出发页保持同一张图。
    var vehicleImageUrl: String? = nil
    /// 设计自查入口专用：展示完整 HUD,但不启动定位/不写入骑行记录
    var demo: Bool = false
    /// 设计自查入口：直接展示「已到达终点」提示卡
    var demoArrival: Bool = false
    /// 冷启动恢复：复用上一次会话，而不是从零开始
    var resumeSession: ActiveRideSession? = nil
    /// 全局会话入口；为 nil 时保持旧的独立展示方式（设计自查、冷启动恢复）。
    var center: ActiveRideCenter? = nil
    /// 用户选择在 WellWay 内先骑到路线起点/终点时，地图上要画出这段接驳路线。
    var connectorTarget: RideConnectorTarget? = nil
    /// 出发前确认「先记录再打开外部地图」时，等本地定位启动后再执行跳转。
    var pendingExternalMap: PendingExternalMapOpen? = nil

    @State private var ride: RideService?
    @State private var showEndConfirm = false
    @State private var summaryItem: RideSummaryItem?
    @State private var ridersCount = 0
    @State private var showBanner = true
    @State private var didAnnounceArrival = false
    @State private var showTeamRiders = false
    @State private var showMapSwitch = false
    @State private var showSafetyRescue = false
    @State private var isEndingRide = false
    /// 当前位置 → 路线起点/终点的应用内接驳路线。
    @State private var connectorCoords: [CLLocationCoordinate2D] = []
    @State private var connectorLoading = false
    @State private var connectorFailed = false
    @State private var connectorArrived = false
    /// 打卡点之间按真实道路计算出的规划线；计算完成前先用打卡点折线占位。
    @State private var plannedRouteCoords: [CLLocationCoordinate2D] = []
    /// 总结页关闭后退出骑行：等全屏封面真正 dismiss 完再调用外层 dismiss，
    /// 避免两层 fullScreenCover 同时收起时外层请求被系统忽略。
    @State private var exitAfterSummaryDismiss = false
    /// 地图视野：默认自动，加载路线坐标后缩放到覆盖全程
    @State private var camera: MapCameraPosition = .automatic
    /// 全 App 共用同一套地图图层偏好，默认标准地图。
    @AppStorage(WellwayMapLayer.storageKey) private var ridingMapLayerRawValue = WellwayMapLayer.standard.rawValue

    private var ridingMapLayer: WellwayMapLayer {
        WellwayMapLayer(rawValue: ridingMapLayerRawValue) ?? .standard
    }

    private var isGlobalRide: Bool { center != nil }

    /// 自由骑行不参与同路骑手：没有路线就没有「这条路线上的人」，
    /// 骑手横幅与入口一并隐藏
    private var visibleRidersCount: Int { isFreeRide ? 0 : (demo ? 7 : ridersCount) }

    /// 自由骑行没有路线：没有终点、没有打卡、也不参与同路骑手。
    private var isFreeRide: Bool { route.isFreeRide }
    /// 调试入口：demo 下注入匿名汇总，验证骑行页内的统计条与免责声明。
    private var demoNearbyCounts: RiderNearbyCounts? {
        guard demo else { return nil }
        let args = LaunchArguments.all
        let disclaimer = "位置统计存在 GPS 延迟与定位误差，骑手数量仅为匿名汇总，不可作为道路会车、避险判断依据。"
        if args.contains("-ridingrows") {
            return RiderNearbyCounts(total: 7, behindSameDirection: 4, oncoming: 3,
                                     unknownDirection: 0, bearing: 90, radiusM: 2_000,
                                     disclaimer: disclaimer)
        }
        if args.contains("-ridingrowsnodir") {
            return RiderNearbyCounts(total: 5, behindSameDirection: nil, oncoming: nil,
                                     unknownDirection: 0, bearing: nil, radiusM: 2_000,
                                     disclaimer: disclaimer)
        }
        return nil
    }
    private var currentSpeedKmh: Double {
        if demo { return demoPaused ? 0 : 48 }
        return ride?.phase == .paused ? 0 : (ride?.speedKmh ?? 0)
    }

    /// 调试入口：`-ridingpaused` / `-ridingending` 在演示数据上静态展示暂停态与保存遮罩，
    /// 这两态要靠真实骑行才能触发，不做入口就只能读代码判断。
    private var demoPaused: Bool {
        demo && LaunchArguments.all.contains("-ridingpaused")
    }
    private var demoEnding: Bool {
        demo && LaunchArguments.all.contains("-ridingending")
    }
    private var riddenMeters: Double { demo ? (demoArrival ? Double(route.distanceM) : 8_200) : (ride?.distanceM ?? 0) }
    private var rideSeconds: Int { demo ? 2_138 : (ride?.durationS ?? 0) }

    /// 已接近/到达路线终点(短路线不触发，避免刚出发就提示)
    private var arrivalReached: Bool {
        !demo
            && ride?.phase == .riding
            && Double(route.distanceM) >= 500
            && remainingMeters <= 120
    }

    /// 顶部状态与到达提示共用同一个判断，避免「已到达」后仍显示骑行中
    private var hasArrived: Bool {
        demoArrival || arrivalReached
    }

    /// 路线规划线：按打卡点顺序连接(无轨迹时也能看到完整路线)
    private var routeCoords: [CLLocationCoordinate2D] {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { $0.wgsCoordinate }
    }

    private var routeMapCoords: [CLLocationCoordinate2D] {
        GeoCoordinate.mapCoordinates(forWGS84: routeCoords)
    }

    private var displayRouteCoords: [CLLocationCoordinate2D] {
        plannedRouteCoords.count >= 2 ? plannedRouteCoords : routeMapCoords
    }

    private var rawDestinationCoordinate: (lat: Double, lng: Double)? {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { cp -> (lat: Double, lng: Double)? in
                guard let lat = cp.lat, let lng = cp.lng else { return nil }
                return (lat, lng)
            }
            .last
    }

    /// 接驳终点：先去路线起点，或直接去路线终点。
    private var connectorDestination: CLLocationCoordinate2D? {
        switch connectorTarget {
        case .start: return routeCoords.first
        case .end: return routeCoords.last
        case nil: return nil
        }
    }

    /// 当前位置到接驳终点的直线距离；只用于提示与到达判定，路线仍按地图规划绘制。
    private var connectorRemainingMeters: Double? {
        guard let here = connectorLiveCoordinate, let dest = connectorDestination else { return nil }
        return CLLocation(latitude: here.latitude, longitude: here.longitude)
            .distance(from: CLLocation(latitude: dest.latitude, longitude: dest.longitude))
    }

    /// 接驳距离必须用真实定位，不能复用骑行页的路线预览坐标。
    /// `liveCoordinate` 在还没有 GPS 时会回退到路线起点，用来判断接驳到达会误判成 0 米。
    private var connectorLiveCoordinate: CLLocationCoordinate2D? {
        guard let ride, let lat = ride.lastLat, let lng = ride.lastLng else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private var connectorFinished: Bool {
        if connectorArrived { return true }
        guard let remaining = connectorRemainingMeters else { return false }
        return remaining <= 120
    }

    private var connectorTargetName: String {
        connectorTarget == .start ? "起点" : "终点"
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 700
            Group {
                if isEndingRide || demoEnding {
                    // 保存期间不再回到旧版 idle 页：地图和“正在保存”卡一直留在这里，
                    // 直到总结页关闭、整个骑行视图退出。
                    savingCanvas(compact: compact)
                } else if hasArrived {
                    // 到达态保留停车确认页：地图只用来确认终点，信息重点是打卡回看。
                    VStack(spacing: 0) {
                        header
                        mapArea(compact: compact)
                        statsPanel(compact: compact)
                            .motionAppear(delay: 0.15)
                    }
                } else if !demo && ride?.phase == .idle {
                    // 结束保存时先移除地图层，避免 MapKit 金属层与总结页 fullScreenCover 冲突导致内容空白
                    VStack(spacing: 0) {
                        header
                        if showBanner && visibleRidersCount > 0 {
                            banner
                        }
                        Color.clear
                            .frame(height: compact ? 190 : 280)
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                        statsPanel(compact: compact)
                            .motionAppear(delay: 0.15)
                    }
                } else {
                    ridingCanvas(compact: compact)
                        .motionAppear(delay: 0.05)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // 暂停时仍停留在这一张骑行卡上，只切换状态与按钮文案，不再跳回旧版暂停页。
            .accessibilityHidden(isEndingRide || demoEnding)
        }
        .background(Theme.darkBackground.ignoresSafeArea())
        // 作为全屏 cover 呈现时,cover 自己的外观声明才决定状态栏颜色;根视图的 push 只是兜底
        .preferredColorScheme(.dark)
        .onAppear { screenAppearance.push(.dark) }
        .onDisappear { screenAppearance.pop(.dark) }
        .onChange(of: arrivalReached) { _, reached in
            guard reached, !didAnnounceArrival else { return }
            didAnnounceArrival = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        .onChange(of: connectorRemainingMeters) { _, remaining in
            guard connectorTarget != nil, !connectorArrived,
                  let remaining, remaining <= 120 else { return }
            connectorArrived = true
            connectorCoords = []
            fitCameraToRoute()
        }
        .onAppear {
            // 从悬浮条恢复时直接复用仍在运行的会话，避免第一帧显示 0 公里。
            if ride == nil, let existing = center?.ride {
                ride = existing
            }
        }
        .task(id: routeCoordinateKey(routeCoords)) {
            await loadPlannedRouteIfNeeded()
        }
        .task {
            guard !demo, ride == nil else { return }
            if let existing = center?.ride {
                ride = existing
                await loadConnectorRouteIfNeeded()
                return
            }
            let session = resumeSession
            let service = RideService(
                client: auth.client,
                route: session?.route ?? route,
                checkpoints: session?.checkpoints ?? checkpoints,
                userId: auth.user?.id ?? session?.userId ?? UUID(),
                vehicleId: session?.vehicleId ?? vehicleId,
                vehicleName: session?.vehicleName ?? vehicleName,
                resumeSession: session
            )
            ride = service
            center?.ride = service
            service.startLocalIfNeeded()
            if let pendingExternalMap {
                openPendingExternalMap(pendingExternalMap)
            }
            await service.start()
            if isFreeRide {
                // 自由骑行跟着当前位置走：用户骑到哪，地图跟到哪。
                camera = .userLocation(fallback: .automatic)
            } else {
                Task { await reportTripPlan() }
                await loadRiders()
                fitCameraToRoute()
            }
            await loadConnectorRouteIfNeeded()
        }
        .onChange(of: scenePhase) { _, newValue in
            // 退到后台时立刻写一次快照：系统回收进程前不一定还有定位回调。
            if newValue != .active { ride?.persistNow() }
        }
        // item 方式传值：总结数据随封面原子传入，避免 isPresented + @State 时序不同步导致空白/加载态
        .fullScreenCover(item: $summaryItem, onDismiss: {
            guard exitAfterSummaryDismiss else { return }
            exitAfterSummaryDismiss = false
            if let center {
                center.finish()
            } else {
                dismiss()
            }
        }) { item in
            RideSummaryView(
                route: route,
                checkpoints: checkpoints,
                summary: item.summary,
                onFinish: {
                    // 等总结页关闭回调触发后，再退出整个骑行流程返回出发页
                    exitAfterSummaryDismiss = true
                    // 同步成功时给一次全局确认：否则「完成」之后回到出发页毫无反馈
                    if item.summary.saveWarning == nil {
                        let km = Double(item.summary.record?.distanceM ?? 0) / 1000
                        NotificationCenter.default.post(
                            name: .rideDidFinish,
                            object: km > 0
                                ? String(format: "骑行记录已保存，%.1f km", km)
                                : "骑行记录已保存"
                        )
                    }
                    summaryItem = nil
                },
                onRetrySave: {
                    guard let ride else { return false }
                    return await ride.retryCompletion()
                }
            )
        }
        .wellwayDialog(
            isPresented: $showEndConfirm,
            title: "结束本次骑行？",
            message: "结束后将生成骑行总结，轨迹会保存到你的骑行记录",
            buttons: [
                WellwayDialogButton(title: "结束骑行", role: .destructive) {
                    Task { await finishRide() }
                }
            ]
        )
        .fullScreenCover(isPresented: $showMapSwitch) {
            MapSwitchView(route: route, checkpoints: checkpoints, ride: ride, riddenMeters: riddenMeters)
        }
        .fullScreenCover(isPresented: $showSafetyRescue) {
            SafetyRescueView(
                routeName: route.name,
                latitude: rescueLatitude,
                longitude: rescueLongitude
            )
        }
        .fullScreenCover(isPresented: $showTeamRiders) {
            NavigationStack {
                RidersView(route: route, checkpoints: checkpoints)
            }
        }
        .pageMark(2)
    }

    /// 演示 HUD 使用固定假数据，没有可分享的真实定位，因此救援页显示无定位态；
    /// 正常态的坐标由 `-sos` 调试入口注入。正式骑行始终读 RideService 的实时坐标。
    private var rescueLatitude: Double? {
        demo ? nil : ride?.lastLat
    }
    private var rescueLongitude: Double? {
        demo ? nil : ride?.lastLng
    }

    /// HUD 的救援入口视觉保持 28pt 胶囊，命中区撑到 44pt；红色只落在盾牌图标上。
    /// 收起 HUD，回到 Tab 页；骑行本身继续记录，底部悬浮条负责恢复。
    @ViewBuilder
    private var minimizeButton: some View {
        if isGlobalRide {
            Button {
                center?.minimize()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(0.07))
                    .clipShape(Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconPressStyle())
            .accessibilityLabel("收起骑行")
            .accessibilityHint("骑行会在后台继续记录，可随时从出发页的骑行卡返回")
        }
    }

    private var rescueButton: some View {
        Button {
            showSafetyRescue = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                Text("救援")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(.white.opacity(0.07))
            .clipShape(Capsule())
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(IconPressStyle())
        .accessibilityLabel("安全救援")
        .accessibilityHint("打开紧急电话和位置分享")
    }

    /// 顶部：路线 / 车辆 + 当前状态
    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(route.name)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(vehicleName ?? "未选择车辆")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Theme.success)
                        .frame(width: 6, height: 6)
                    // 到达后页面中央已经有一个大号「已到达」，胶囊再写一遍是重复；
                    // 这里改成回答另一个问题：记录还在不在继续。
                    Text(hasArrived ? "记录中" : "骑行中")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.82))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(.white.opacity(0.07))
                .clipShape(Capsule())

                minimizeButton
                rescueButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    /// 结束请求涉及轨迹上传、统计重算和徽章发放。网络慢时必须有明确反馈，
    /// 同时用全屏遮罩阻止重复点击“结束骑行”。
    private var endingOverlay: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()
                .contentShape(Rectangle())

            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .accessibilityHidden(true)
                Text("正在保存骑行记录")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text("请稍候，不要退出 App")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 26)
            .background(Theme.darkCard)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(.white.opacity(0.10), lineWidth: 1)
            }
            // 保存期间整块遮罩只作为一个元素，读屏一句话说清状态
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("正在保存骑行记录，请稍候，不要退出 App")
        }
        .zIndex(100)
    }

    /// 结束骑行后的保存态：保留当前地图与轨迹，底部换成一张静态进度卡。
    /// 不再露出旧版 header / 统计 / 暂停结束按钮，避免用户看到“保存时跳回旧页面”。
    private func savingCanvas(compact: Bool) -> some View {
        GeometryReader { proxy in
            let cardHeight: CGFloat = compact ? 206 : 232
            let mapHeight = max(300, proxy.size.height - cardHeight + 28)
            ZStack(alignment: .bottom) {
                ridingMapCanvas()
                    .frame(height: mapHeight)
                    .clipped()
                    .frame(maxHeight: .infinity, alignment: .top)

                VStack(spacing: 13) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(Theme.textPrimary)
                        .accessibilityHidden(true)
                    Text("正在保存骑行记录")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("轨迹与打卡正在同步，请稍候")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: cardHeight)
                .background(Color.white)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("正在保存骑行记录，轨迹与打卡正在同步，请稍候")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.black)
        .ignoresSafeArea()
    }

    // MARK: - 骑行中（v9 白卡布局）

    /// 上地图下白卡：地图铺到屏幕顶部，白卡压住地图下沿 28pt。
    /// 骑行中不再把速度/里程摊成一整页数据，而是把「还要多久」放成主信息。
    private func ridingCanvas(compact: Bool) -> some View {
        GeometryReader { proxy in
            let cardHeight: CGFloat = compact ? 292 : 340
            let mapHeight = max(320, proxy.size.height - cardHeight + 28)
            let safeTop = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
                .keyWindow?.safeAreaInsets.top ?? 20

            ZStack(alignment: .top) {
                ridingMapCanvas()
                    .frame(height: mapHeight)
                    .clipped()

                VStack(spacing: 8) {
                    ridingMapControls
                    if connectorTarget != nil, !connectorFinished {
                        connectorStatusPill
                    }
                }
                .padding(.top, max(8, safeTop - 20))

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ridingCard(compact: compact, cardHeight: cardHeight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.black)
        .ignoresSafeArea()
    }

    private func ridingMapCanvas() -> some View {
        return Map(position: $camera) {
            if displayRouteCoords.count >= 2 {
                // 深色描边把整条路线从底图里提出来；白色是还没骑到的部分。
                MapPolyline(coordinates: displayRouteCoords)
                    .stroke(.black.opacity(0.42), style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: displayRouteCoords)
                    .stroke(.white.opacity(0.42), style: StrokeStyle(lineWidth: 4.6, lineCap: .round, lineJoin: .round))
            }

            if connectorCoords.count >= 2, !connectorFinished {
                // 接驳路线用蓝色虚线，和本次路线的白色实线明确区分。
                MapPolyline(coordinates: connectorCoords)
                    .stroke(.white.opacity(0.92), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: connectorCoords)
                    .stroke(
                        Color(red: 0.10, green: 0.48, blue: 1.0),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [10, 6])
                    )
            }

            if riddenPreviewCoords.count >= 2 {
                // 已骑部分：外圈青绿光晕 + 实线，和首页/出发页的品牌色一致。
                MapPolyline(coordinates: riddenPreviewCoords)
                    .stroke(Color(red: 0, green: 0.82, blue: 0.75).opacity(0.20),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: riddenPreviewCoords)
                    .stroke(Color(red: 0, green: 0.82, blue: 0.75),
                            style: StrokeStyle(lineWidth: 5.2, lineCap: .round, lineJoin: .round))
            }

            if let start = displayRouteCoords.first {
                Annotation("", coordinate: start) {
                    ZStack {
                        Circle().fill(.white).frame(width: 18, height: 18)
                        Circle().fill(Color(red: 0.06, green: 0.08, blue: 0.10)).frame(width: 7, height: 7)
                    }
                    .shadow(color: .black.opacity(0.30), radius: 4, y: 2)
                }
            }

            if let end = displayRouteCoords.last {
                Annotation("", coordinate: end) {
                    ZStack {
                        Circle().fill(.white).frame(width: 26, height: 26)
                        Image(systemName: "flag.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color(red: 0.06, green: 0.08, blue: 0.10))
                    }
                    .shadow(color: .black.opacity(0.30), radius: 5, y: 2)
                }
            }

            if let here = liveCoordinate {
                Annotation("", coordinate: GeoCoordinate.wgs84ToGCJ02(here)) {
                    WellwayLocationPuck(
                        mode: .navigation,
                        heading: ride?.currentBearing ?? 0,
                        size: .medium
                    )
                    .accessibilityLabel("当前位置")
                }
            }
        }
        .mapStyle(ridingMapLayer.mapStyle)
        .environment(\.colorScheme, ridingMapLayer.colorScheme)
        .id(ridingMapLayer)
        .mapControlVisibility(.hidden)
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [.black.opacity(0.72), .black.opacity(0.28), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 156)
            .allowsHitTesting(false)
        }
    }

    private var ridingMapControls: some View {
        HStack {
            Button {
                if isGlobalRide {
                    center?.minimize()
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 42, height: 42)
                    .background(Color.white)
                    .clipShape(Circle())
                    .shadow(color: .black.opacity(0.26), radius: 9, y: 6)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CardPressStyle(scale: 0.94))
            .accessibilityLabel(isGlobalRide ? "收起骑行" : "返回")

            Spacer()

            Menu {
                ForEach(WellwayMapLayer.allCases) { layer in
                    Button {
                        guard layer != ridingMapLayer else { return }
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            ridingMapLayerRawValue = layer.rawValue
                        }
                    } label: {
                        Label(
                            layer.title,
                            systemImage: layer == ridingMapLayer ? "checkmark" : layer.icon
                        )
                    }
                }
            } label: {
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 42, height: 42)
                    .background(Color.white)
                    .clipShape(Circle())
                    .shadow(color: .black.opacity(0.26), radius: 9, y: 6)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("地图图层")
            .accessibilityValue(ridingMapLayer.title)
            .accessibilityHint("切换浅色、深色、标准或卫星地图")
        }
        .padding(.horizontal, 16)
    }

    private var connectorStatusPill: some View {
        HStack(spacing: 7) {
            if connectorLoading {
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white)
            } else {
                if connectorFailed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                } else {
                    WellwayNavArrow()
                        .frame(width: 12, height: 11)
                }
            }
            Text(connectorStatusText)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 13)
        .frame(height: 32)
        .background(.black.opacity(0.58))
        .clipShape(Capsule())
        .overlay {
            Capsule().stroke(.white.opacity(0.18), lineWidth: 1)
        }
        .accessibilityLabel(connectorStatusText)
    }

    private var connectorStatusText: String {
        if connectorLoading { return "正在规划前往\(connectorTargetName)的接驳路线…" }
        if connectorFailed { return "接驳路线暂不可用，继续记录本次轨迹" }
        guard let remaining = connectorRemainingMeters else { return "前往路线\(connectorTargetName)" }
        let value = remaining < 1000
            ? "\(Int(remaining.rounded())) m"
            : String(format: "%.1f km", remaining / 1000)
        return "前往\(connectorTargetName)，剩余 \(value)"
    }

    private func ridingCard(compact: Bool, cardHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(ride?.phase == .paused ? Color.orange : Theme.success)
                        .frame(width: 7, height: 7)
                        .overlay {
                            Circle()
                                .fill((ride?.phase == .paused ? Color.orange : Theme.success).opacity(0.14))
                                .frame(width: 15, height: 15)
                        }
                    Text(ride?.phase == .paused ? "已暂停" : "正在骑行中")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }

                Spacer(minLength: 12)

                Text(displayVehicleName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.55, green: 0.57, blue: 0.61))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(height: 18)

            ridingCardHero(compact: compact)
                .padding(.top, compact ? 8 : 12)

            Rectangle()
                .fill(Color(red: 0.94, green: 0.95, blue: 0.96))
                .frame(height: 1)
                .padding(.top, compact ? 8 : 12)

            ridingDestRow(compact: compact)
                .padding(.top, compact ? 10 : 14)

            ridingProgressBlock(compact: compact)
                .padding(.top, compact ? 8 : 11)

            Spacer(minLength: 8)

            ridingCardActions(compact: compact)
        }
        .padding(.horizontal, 24)
        .padding(.top, compact ? 16 : 20)
        .padding(.bottom, compact ? 14 : 22)
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight)
        .background(Color.white)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.30), radius: 26, x: 0, y: -12)
    }

    private func ridingCardHero(compact: Bool) -> some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(ridingHeroLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.55, green: 0.57, blue: 0.61))
                    .tracking(0.6)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if isFreeRide {
                        Text(ridingHeroNumber)
                            .font(NumericType.display(compact ? 44 : 52))
                            .tracking(-2.2)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text("公里")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                    } else {
                        // 剩余时间不能再用「999 分钟」这种封顶写法：
                        // 超过 60 分钟按小时+分钟展示，超过一天按天+小时展示。
                        ridingHeroTimeText(compact: compact)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                    }
                }
                .padding(.top, 2)

                Text(ridingHeroSubtitle)
                    .font(NumericType.display(11.5))
                    .foregroundStyle(Color(red: 0.60, green: 0.63, blue: 0.67))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .padding(.top, compact ? 3 : 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ZStack(alignment: .bottom) {
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [Theme.textPrimary.opacity(0.16), Theme.textPrimary.opacity(0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 50
                        )
                    )
                    .frame(width: compact ? 130 : 156, height: 9)
                    .offset(y: 1)

                ridingVehiclePhoto
                    .frame(width: compact ? 112 : 142, height: compact ? 74 : 94)
                    .shadow(color: Theme.textPrimary.opacity(0.13), radius: 10, x: 0, y: 10)
            }
            .offset(x: 8)
        }
        .frame(height: compact ? 92 : 116)
    }

    private func ridingDestRow(compact: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(isFreeRide ? "状态" : "距")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color(red: 0.60, green: 0.63, blue: 0.67))

            Text(isFreeRide ? "自由骑行" : routeDestinationName)
                .font(.system(size: compact ? 16 : 17, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Spacer(minLength: 10)

            if !isFreeRide {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("剩余")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(red: 0.55, green: 0.57, blue: 0.61))
                    Text(String(format: "%.1f", remainingMeters / 1000))
                        .font(NumericType.display(15))
                        .foregroundStyle(Theme.textPrimary)
                    Text("km")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(red: 0.55, green: 0.57, blue: 0.61))
                }
                .fixedSize()
            }
        }
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            isFreeRide
                ? "自由骑行"
                : "距 \(routeDestinationName) 剩余 \(String(format: "%.1f", remainingMeters / 1000)) 公里"
        )
    }

    private func ridingProgressBlock(compact: Bool) -> some View {
        VStack(spacing: compact ? 5 : 7) {
            if !isFreeRide {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(red: 0.93, green: 0.94, blue: 0.95))
                        Capsule()
                            .fill(Theme.routeSignal)
                            .frame(width: max(0, proxy.size.width * ridingProgress))
                    }
                }
                .frame(height: 5)
            }

            // 「全程 42.1 km」会和右侧「距终点剩余」并排出现，两个口径一对比就像导航算错了；
            // 这里只保留已骑与骑行时长，剩余里程交给上方的主指标。
            Text("已骑 " + String(format: "%.1f", riddenMeters / 1000) + " km，骑行 " + formatDuration(rideSeconds))
                .font(NumericType.display(11.5))
                .foregroundStyle(Color(red: 0.60, green: 0.63, blue: 0.67))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            isFreeRide
                ? "已骑 \(String(format: "%.1f", riddenMeters / 1000)) 公里，骑行 \(spokenDuration(rideSeconds))，自由骑行不设终点"
                : "已骑 \(String(format: "%.1f", riddenMeters / 1000)) 公里，骑行 \(spokenDuration(rideSeconds))"
        )
    }

    private func ridingCardActions(compact: Bool) -> some View {
        GeometryReader { proxy in
            HStack(spacing: 10) {
                Button {
                    if ride?.phase == .paused {
                        ride?.resume()
                    } else {
                        ride?.pause()
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: ride?.phase == .paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(ride?.phase == .paused ? "继续" : "暂停")
                            .font(.system(size: compact ? 14 : 15.5, weight: .semibold))
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: max(0, (proxy.size.width - 10) * 0.37), height: compact ? 48 : 52)
                    .background(Color(red: 0.95, green: 0.96, blue: 0.97))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(SolidPressStyle())
                .accessibilityLabel(ride?.phase == .paused ? "继续骑行" : "暂停骑行")

                Button {
                    showEndConfirm = true
                } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(.white)
                            .frame(width: 11, height: 11)
                        Text("结束骑行")
                            .font(.system(size: compact ? 14 : 15.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: compact ? 48 : 52)
                    .background(Color(red: 0.063, green: 0.071, blue: 0.09))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(SolidPressStyle())
            }
        }
        .frame(height: compact ? 48 : 52)
    }

    private var displayVehicleName: String {
        let name = vehicleName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "本次骑行" : name
    }

    /// 本次骑行卡里的车型图：与出发页/车库使用同一张透明车型图，
    /// 只有没选车或图片尚未缓存时才回退到线稿。
    @ViewBuilder
    private var ridingVehiclePhoto: some View {
        let url = vehicleImageUrl
            .flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if let url, let image = ModelPhotoLoader.shared.cached(url) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        } else if let url {
            Image("ConceptBike")
                .resizable()
                .scaledToFit()
                .opacity(0.35)
                .task(id: url) { _ = await ModelPhotoLoader.shared.image(for: url) }
        } else {
            Image("ConceptBike")
                .resizable()
                .scaledToFit()
        }
    }

    /// 卡片上的目的地文案：优先路线终点名，其次最后一个打卡点，最后回退路线名。
    private var routeDestinationName: String {
        if isFreeRide { return "自由骑行" }
        if let end = route.endName?.trimmingCharacters(in: .whitespacesAndNewlines), !end.isEmpty {
            return end
        }
        if let last = sortedCheckpoints.last {
            let name = last.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return route.name
    }

    /// 预计剩余分钟：有足够实测样本按真实均速，刚出发时按摩托车巡航速度推算。
    private var ridingMinutes: Int {
        if demo { return 18 }
        let secondsLeft = RideETAModel.remainingSeconds(
            remainingMeters: remainingMeters,
            riddenMeters: riddenMeters,
            rideSeconds: rideSeconds,
            route: route
        )
        return max(1, Int((secondsLeft / 60).rounded()))
    }

    private var ridingHeroNumber: String {
        if hasArrived { return "0" }
        return isFreeRide
            ? String(format: "%.1f", riddenMeters / 1000)
            : "\(ridingMinutes)"
    }

    /// 预计剩余时间：60 分钟内只写分钟；超过 60 分钟写「x 小时 x 分钟」；
    /// 跨天时写「x 天 x 小时」，避免出现 166 小时这种难读的数。
    private func ridingHeroTimeText(compact: Bool) -> Text {
        let numberFont = NumericType.display(compact ? 42 : 48)
        let unitFont = Font.system(size: 15, weight: .medium)
        let totalMinutes = hasArrived ? 0 : ridingMinutes

        if totalMinutes < 60 {
            return Text("\(totalMinutes)").font(numberFont)
                + Text(" 分钟").font(unitFont)
        }

        let totalHours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if totalHours < 24 {
            var text = Text("\(totalHours)").font(numberFont)
                + Text(" 小时").font(unitFont)
            if minutes > 0 {
                text = text
                    + Text(" \(minutes)").font(numberFont)
                    + Text(" 分钟").font(unitFont)
            }
            return text
        }

        let days = totalHours / 24
        let hours = totalHours % 24
        var text = Text("\(days)").font(numberFont)
            + Text(" 天").font(unitFont)
        if hours > 0 {
            text = text
                + Text(" \(hours)").font(numberFont)
                + Text(" 小时").font(unitFont)
        }
        return text
    }

    private var ridingHeroLabel: String {
        if isFreeRide { return "本次已骑" }
        if hasArrived { return "已到达 \(routeDestinationName)" }
        return "预计到达 \(routeDestinationName)"
    }

    private var ridingHeroSubtitle: String {
        if isFreeRide { return "轨迹正在实时记录" }
        if hasArrived { return "已到达 \(routeDestinationName)" }
        return "预计 \(estimatedArrival) 到达 \(routeDestinationName)"
    }

    private var ridingProgress: Double {
        guard route.distanceM > 0 else { return 0 }
        return min(max(riddenMeters / Double(route.distanceM), 0), 1)
    }

    /// 演示态没有真实定位：取规划路线 1/3 处，保证设计自查也能看到「我」和已骑段。
    private var liveCoordinate: CLLocationCoordinate2D? {
        if demo {
            guard !routeCoords.isEmpty else { return nil }
            return routeCoords[min(routeCoords.count - 1, routeCoords.count / 3)]
        }
        if let ride, let lat = ride.lastLat, let lng = ride.lastLng {
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
        return routeCoords.first
    }

    /// 已骑段优先用真实轨迹；还没开始记录时取规划线前 1/3 做预览。
    private var riddenPreviewCoords: [CLLocationCoordinate2D] {
        if !demo, let ride, ride.track.count >= 2 {
            return GeoCoordinate.mapCoordinates(forWGS84: ride.track)
        }
        guard !demo else {
            guard displayRouteCoords.count >= 2 else { return [] }
            let end = max(2, displayRouteCoords.count / 3)
            return Array(displayRouteCoords.prefix(end))
        }
        return []
    }

    private func mapArea(compact: Bool) -> some View {
        let trackColor: Color = ridingMapLayer.usesLightBasemap ? Color.black.opacity(0.78) : .white
        let plannedRouteColor: Color = ridingMapLayer.usesLightBasemap ? Color.black.opacity(0.45) : Color.white.opacity(0.55)

        return Map(position: $camera) {
            if let ride, let lat = ride.lastLat, let lng = ride.lastLng {
                Annotation("", coordinate: GeoCoordinate.wgs84ToGCJ02(CLLocationCoordinate2D(latitude: lat, longitude: lng))) {
                    // 深色底图上用导航态定位点，白盘保证可读性。
                    WellwayLocationPuck(
                        mode: .navigation,
                        heading: ride.currentBearing ?? 0,
                        size: .small
                    )
                }
            }
            if let ride, ride.track.count >= 2 {
                // 实际轨迹用实线，和骑行记录详情同一套；
                // 规划路线用低透明度虚线，实线/虚线一眼可分。
                MapPolyline(coordinates: GeoCoordinate.mapCoordinates(forWGS84: ride.track))
                    .stroke(trackColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            // 规划路线(打卡点连线，虚线白):即使 GPS 轨迹还没画出来也能看到整条路线
            if displayRouteCoords.count >= 2 {
                MapPolyline(coordinates: displayRouteCoords)
                    .stroke(
                        plannedRouteColor,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [8, 6])
                    )
            }
            ForEach(checkpoints) { cp in
                if let coordinate = cp.mapCoordinate {
                    // 名称放到图钉上方：MapKit 默认把标题压在坐标下方，
                    // 点位靠近地图下沿时会和「高德地图」标注叠在一起。
                    Annotation("", coordinate: coordinate, anchor: .bottom) {
                        VStack(spacing: 3) {
                            Text(cp.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(.black.opacity(0.62)))
                            ZStack {
                                Circle()
                                    .fill(.white)
                                    .frame(width: 26, height: 26)
                                Group {
                                    if let glyph = routeCheckpointGlyph(cp, in: checkpoints) {
                                        Text(glyph)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(Theme.darkBackground)
                                    } else {
                                        Image(systemName: "mappin")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(Theme.darkBackground)
                                    }
                                }
                            }
                            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        }
                    }
                }
            }
        }
        .mapStyle(ridingMapLayer.mapStyle)
        .environment(\.colorScheme, ridingMapLayer.colorScheme)
        .id(ridingMapLayer)
        .frame(maxWidth: .infinity)
        // 到达态要在同一块剩余空间里同时放下状态、三项指标、打卡回看和固定
        // 行动区；SE 上如果仍按骑行态的地图高度排，第三条打卡会被页脚切掉。
        // 停好车之后地图只用于确认终点，缩短不会丢信息。
        .frame(height: compact ? (hasArrived ? 168 : 190) : 280)
        // MapKit 把 "Legal / 高德地图" 画在底边 0pt 处，14pt 圆角会把标注下沿切掉；
        // 留 6pt 安全区后标注完整可见，背景色与底图边缘保持一致。
        .padding(.bottom, 6)
        .background(ridingMapLayer.usesLightBasemap ? Color.white : Theme.darkBackground)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        }
        .padding(.horizontal, 16)
        .overlay(alignment: .topTrailing) {
            Button {
                showMapSwitch = true
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(0.52))
                    .clipShape(Circle())
                    .overlay {
                        Circle().stroke(.white.opacity(0.16), lineWidth: 1)
                    }
                    // AX 会把 44pt 缩放取整成 43.9，留 2pt 余量保证实测达标。
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CardPressStyle(scale: 0.94))
            .accessibilityLabel("全屏查看路线")
            .padding(.trailing, 24)
            .padding(.top, 8)
        }
    }

    /// 同路提示：只保留一条轻量信息，不再叠标题/关闭等多层操作
    private var banner: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("路线骑手")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("正在这条路线骑行 \(visibleRidersCount) 位骑手")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("路线骑手，正在这条路线骑行 \(visibleRidersCount) 位")

            Spacer(minLength: 8)

            Button {
                showTeamRiders = true
            } label: {
                // 行内跳转用「文字 + 细箭头」，不再给胶囊底：
                // 同一行已经有 ×，再加一个带底的胶囊就是两种按钮语言
                HStack(spacing: 2) {
                    Text("查看")
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconPressStyle(pressedOpacity: 0.5))

            Button {
                showBanner = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 28, height: 28)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconPressStyle())
            .accessibilityLabel("关闭路线骑手提示")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(Theme.darkCard)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    /// 数据面板(Figma 骑行中):白卡 16 圆角 + 大速度 + 里程/时长/平均 + 暂停/结束
    /// 沿途匿名统计：只给聚合数字，不含任何骑手信息
    private func nearbyRidersStrip(_ counts: RiderNearbyCounts) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.darkMeta)
                if counts.hasDirection {
                    if let behind = counts.behindSameDirection, behind > 0 {
                        nearbyRidersItem("后方同向", behind)
                    }
                    if let oncoming = counts.oncoming, oncoming > 0 {
                        nearbyRidersItem("对向驶来", oncoming)
                    }
                } else {
                    nearbyRidersItem("附近骑手", counts.total)
                }
            }
            Text("仅匿名汇总数字，不可作为会车、避险判断依据")
                .font(.system(size: 11))
                .foregroundColor(Theme.listGray)
        }
        .padding(.top, 14)
        .padding(.horizontal, 24)
    }

    private func nearbyRidersItem(_ label: String, _ value: Int) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(Theme.darkMeta)
            Text("\(value)")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
        }
    }

    private func statsPanel(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if hasArrived {
                // 已到达态比骑行态多出打卡回看。SE 上整块内容高于剩余空间，
                // 固定按钮会被顶出屏幕；让回看内容自己滚动，行动区始终钉在底部。
                ScrollView {
                    VStack(spacing: 0) {
                        statsHeader(compact: compact)
                        statsMetrics(compact: compact)

                        if !checkpoints.isEmpty {
                            checkpointReviewCard(compact: compact)
                                .padding(.top, compact ? 10 : 14)
                        }

                        if let counts = ride?.nearbyRiders ?? demoNearbyCounts, counts.total > 0 {
                            nearbyRidersStrip(counts)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.hidden)

                Text(arrivalFooterNote)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, compact ? 8 : 10)
                    .padding(.horizontal, 16)

                statsActions(compact: compact)
            } else {
                // 骑行数据随路线、匿名统计等状态增减，窄屏上整块内容可能高于
                // 剩余空间。让数据区自己滚动，底部暂停/结束始终钉在屏幕上，
                // 避免按钮被顶到屏幕外只剩半截。
                ScrollView {
                    VStack(spacing: 0) {
                        statsHeader(compact: compact)
                        statsMetrics(compact: compact)
                        if isFreeRide {
                            freeRideNote
                        } else {
                            tripProgressStrip(compact: compact)
                        }

                        if let counts = ride?.nearbyRiders ?? demoNearbyCounts, counts.total > 0 {
                            nearbyRidersStrip(counts)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.hidden)

                statsActions(compact: compact)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func statsHeader(compact: Bool) -> some View {
        if hasArrived {
            // 状态胶囊已经写了「已到达」，这里只保留一次大字状态 + 一句行动指引，
            // 不再额外叠一条同样标题的提示卡。
            VStack(spacing: 8) {
                Text("已到达")
                    .font(.system(size: compact ? 30 : 34, weight: .bold))
                    .foregroundColor(.white)
                Text("请就近安全停车，再结束骑行")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.55))
            }
            .padding(.top, compact ? 16 : 24)
            .padding(.bottom, compact ? 8 : 10)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(currentSpeedKmh, format: .number.precision(.fractionLength(0)))
                    .font(NumericType.display(compact ? 62 : 76))
                    .foregroundColor(.white)
                Text("km/h")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.5))
            }
            // 读数会被拆成「48」「km/h」两段，听不出是时速
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("当前时速 \(Int(currentSpeedKmh.rounded())) 公里每小时")
            .padding(.top, compact ? 12 : 28)
            .padding(.bottom, compact ? 10 : 20)
        }
    }

    private func statsMetrics(compact: Bool) -> some View {
        MetricRowLayout {
            statCell("里程", value: String(format: "%.1f km", riddenMeters / 1000))
            dividerOnLight
            statCell("时长", value: formatDuration(rideSeconds))
            dividerOnLight
            statCell("均速", value: averageSpeed + " km/h")
        }
        .padding(.vertical, compact && hasArrived ? 14 : 18)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        }
        .padding(.horizontal, 16)
        // 三格按布局顺序会念成「8.2 km、35:38、13.8 km/h、里程、时长、均速」
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "里程 " + String(format: "%.1f", riddenMeters / 1000) + " 公里，"
                + "时长 \(spokenDuration(rideSeconds))，均速 \(averageSpeed) 公里每小时"
        )
    }

    private func statsActions(compact: Bool) -> some View {
        HStack(spacing: 10) {
            if !hasArrived {
                Button {
                    if ride?.phase == .riding {
                        ride?.pause()
                    } else if ride?.phase == .paused {
                        ride?.resume()
                    }
                } label: {
                    Image(systemName: ride?.phase == .paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 16, weight: .semibold))
                        // 骑行中最容易误触的是「结束」：实心白留给暂停/继续，
                        // 结束降为描边次级。和暂停页「继续骑行实心 / 结束描边」保持一致。
                        .foregroundColor(Theme.darkBackground)
                        .frame(width: 52, height: 52)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .buttonStyle(SolidPressStyle())
                .accessibilityLabel(ride?.phase == .paused ? "继续骑行" : "暂停骑行")
            }

            Button {
                showEndConfirm = true
            } label: {
                Text("结束骑行")
                    // 已到达时结束是这一页唯一的主行动，必须是实心白；
                    // 骑行中暂停才是主行动，结束保持描边次级。
                    .font(.system(size: 16, weight: hasArrived ? .semibold : .medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .foregroundColor(hasArrived ? Theme.darkBackground : .white)
                    .background(hasArrived ? Color.white : Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .overlay {
                        if !hasArrived {
                            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                                .stroke(.white.opacity(0.12), lineWidth: 1)
                        }
                    }
            }
            .buttonStyle(SolidPressStyle())
        }
        .padding(.horizontal, 16)
        .padding(.bottom, compact ? 12 : 16)
    }

    private var dividerOnLight: some View {
        Rectangle()
            .fill(.white.opacity(0.09))
            .frame(width: 1, height: 34)
            .metricRowFixed()
    }

    private var dividerOnDark: some View {
        Rectangle()
            .fill(.white.opacity(0.09))
            .frame(width: 1, height: 34)
            .metricRowFixed()
    }

    private func pauseStatBlock(_ title: String, value: String) -> some View {
        VStack(spacing: 6) {
            Text(value)
                .font(NumericType.display(18))
                .foregroundStyle(.white)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
    }

    /// 白卡内统计格
    private func statCell(_ title: String, value: String) -> some View {
        VStack(spacing: 6) {
            Text(value)
                .font(NumericType.display(18))
                .foregroundColor(.white)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
    }

    private var averageSpeed: String {
        let duration = Double(rideSeconds) / 3600
        guard duration > 0 else { return "0.0" }
        let avg = riddenMeters / 1000 / duration
        return String(format: "%.1f", avg)
    }

    /// 与出发页卡片同一口径：当前位置到终点的全程剩余。
    /// 接驳去起点时还没到起点，就把「到起点」的一段也算进去。
    private var remainingMeters: Double {
        guard !isFreeRide else { return 0 }
        let routeMeters = Double(max(route.distanceM, 0))
        guard !demo, let lat = ride?.lastLat, let lng = ride?.lastLng else {
            return max(0, routeMeters - riddenMeters)
        }
        let here = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        let points = GeoCoordinate.wgs84Coordinates(forMap: displayRouteCoords)

        if connectorTarget == .start,
           !connectorFinished,
           let start = points.first {
            let toStart = straightLineMeters(here, start)
            if toStart > 200 { return toStart + routeMeters }
        }
        if connectorTarget == .end, let end = points.last {
            return straightLineMeters(here, end)
        }
        return routeRemainingAlongPath(here, points: points, routeMeters: routeMeters)
    }

    /// 将当前位置投影到路线折线，按折线长度比例换算成后台维护的路线里程。
    private func routeRemainingAlongPath(
        _ here: CLLocationCoordinate2D,
        points: [CLLocationCoordinate2D],
        routeMeters: Double
    ) -> Double {
        guard routeMeters > 0 else { return 0 }
        guard points.count >= 2 else { return routeMeters }

        var cumulative: [Double] = [0]
        cumulative.reserveCapacity(points.count)
        for index in 1..<points.count {
            cumulative.append(cumulative[index - 1] + straightLineMeters(points[index - 1], points[index]))
        }
        let geometryMeters = cumulative.last ?? 0
        guard geometryMeters > 1 else { return routeMeters }

        var bestDistance = Double.greatestFiniteMagnitude
        var bestAlong = 0.0
        for index in 0..<(points.count - 1) {
            let projection = project(here, ontoSegmentFrom: points[index], to: points[index + 1])
            if projection.distance < bestDistance {
                bestDistance = projection.distance
                bestAlong = cumulative[index] + projection.t * (cumulative[index + 1] - cumulative[index])
            }
        }
        guard bestDistance < 3_000 else { return routeMeters }
        let fraction = min(max(bestAlong / geometryMeters, 0), 1)
        return routeMeters * (1 - fraction)
    }

    private func project(
        _ point: CLLocationCoordinate2D,
        ontoSegmentFrom a: CLLocationCoordinate2D,
        to b: CLLocationCoordinate2D
    ) -> (distance: Double, t: Double) {
        let metersPerDegreeLat = 111_320.0
        let metersPerDegreeLng = 111_320.0 * cos(point.latitude * .pi / 180)
        let ax = (a.longitude - point.longitude) * metersPerDegreeLng
        let ay = (a.latitude - point.latitude) * metersPerDegreeLat
        let bx = (b.longitude - point.longitude) * metersPerDegreeLng
        let by = (b.latitude - point.latitude) * metersPerDegreeLat
        let dx = bx - ax
        let dy = by - ay
        let lengthSquared = dx * dx + dy * dy
        let rawT = lengthSquared > 0 ? -(ax * dx + ay * dy) / lengthSquared : 0
        let t = min(max(rawT, 0), 1)
        let x = ax + t * dx
        let y = ay + t * dy
        return ((x * x + y * y).squareRoot(), t)
    }

    private func straightLineMeters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    /// 三格按布局顺序会被念成「剩余里程、预计到达、打卡、4.4 km、21:13、0/2」，
    /// 数值和标签全部错位，必须合成一句
    private var tripProgressAccessibilityLabel: String {
        var parts = [
            "剩余里程 " + String(format: "%.1f", remainingMeters / 1000) + " 公里",
            "预计到达 \(estimatedArrival)"
        ]
        if !checkpoints.isEmpty {
                parts.append("打卡 \(checkedCheckpointCount) 个，共 \(checkpoints.count) 个")
        }
        return parts.joined(separator: "，")
    }


    /// 暂停时也要能判断「继续还是结束」：把剩余里程、预计到达、打卡进度压成一行。
    private var pauseRemainingText: String {
        if isFreeRide {
            // 上方统计卡已经写了里程/时长/均速，这里不重复数字，
            // 只说清「停下来之后会发生什么」
            return "自由骑行不设终点，结束后保存轨迹与里程"
        }
        var parts = ["剩余 " + String(format: "%.1f km", remainingMeters / 1000),
                     "预计到达 \(estimatedArrival)"]
        if !checkpoints.isEmpty {
            parts.append("打卡 \(checkedCheckpointCount)/\(checkpoints.count)")
        }
        return parts.joined(separator: "  ")
    }

    /// 读屏版本：单位念中文，打卡不念成「0/2」。
    private var pauseRemainingAccessibilityLabel: String {
        if isFreeRide {
            return "自由骑行不设终点，结束骑行后会保存本次轨迹与里程"
        }
        var parts = ["剩余 " + String(format: "%.1f", remainingMeters / 1000) + " 公里",
                     "预计到达 \(estimatedArrival)"]
        if !checkpoints.isEmpty {
            parts.append("打卡 \(checkedCheckpointCount) 个，共 \(checkpoints.count) 个")
        }
        return parts.joined(separator: "，")
    }

    /// 到达页页脚：打卡没打全时先说清「结束后不再补打卡」，
    /// 只写「会保存本次记录」等于把最重要的信息藏起来。
    private var arrivalFooterNote: String {
        let total = sortedCheckpoints.count
        let done = checkedCheckpointCount
        if total > 0, done < total {
            return "还有 \(total - done) 个打卡点未完成，结束后本次不再补打卡"
        }
        return "结束骑行后会保存本次记录，可在车库查看"
    }

    /// 到达后回看打卡：这趟到底打全了没有，逐个点位给结论
    private func checkpointReviewCard(compact: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("打卡记录")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 8)
                Text("\(checkedCheckpointCount)/\(sortedCheckpoints.count)")
                    .font(NumericType.display(12))
                    .foregroundStyle(checkedCheckpointCount >= sortedCheckpoints.count
                                     ? Theme.success
                                     : .white.opacity(0.55))
            }
            .padding(.top, compact ? 10 : 12)
            .padding(.bottom, compact ? 3 : 4)

            ForEach(Array(sortedCheckpoints.enumerated()), id: \.element.id) { index, cp in
                let done = ride?.checkedCheckpointIds.contains(cp.id) ?? false
                HStack(spacing: 10) {
                    // 空心圈在 App 里是「勾选协议」的手势语言，这里只是状态回看，
                    // 换成和「记录详情 · 打卡明细」同一套序号徽章，避免读成可以点。
                    ZStack {
                        Circle().fill(done ? Theme.success : .white.opacity(0.14))
                        Text("\(index + 1)")
                            .font(NumericType.display(10))
                            .foregroundStyle(done ? Color.white : .white.opacity(0.55))
                    }
                    .frame(width: 20, height: 20)
                    Text(cp.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(done ? 0.9 : 0.6))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(done ? "已打卡" : "未打卡")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(done ? Theme.success : .white.opacity(0.55))
                }
                .frame(height: compact ? 38 : 42)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(cp.name)，\(done ? "已打卡" : "未打卡")")

                if index < sortedCheckpoints.count - 1 {
                    Rectangle()
                        .fill(.white.opacity(0.07))
                        .frame(height: 1)
                        .padding(.leading, 25)
                }
            }
        }
        .padding(.horizontal, 14)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        }
        .padding(.horizontal, 16)
    }

    private var sortedCheckpoints: [Checkpoint] {
        checkpoints.sorted { $0.seq < $1.seq }
    }

    private func tripProgressStrip(compact: Bool) -> some View {
        VStack(spacing: 5) {
            // 剩余里程 / 预计到达 / 打卡：三项都是「骑行中现在需要看」的数据，同一行并列。
            // 打卡数此前挂在预计到达下方，会被读成「预计到达 17:35 打卡 0/2」的一整句。
            HStack(alignment: .top, spacing: 12) {
                progressCell("距\(routeDestinationName)剩余", value: String(format: "%.1f km", remainingMeters / 1000), alignment: .leading)
                progressCell("到达\(routeDestinationName)", value: estimatedArrival, alignment: .center)
                if !checkpoints.isEmpty {
                    progressCell("打卡", value: "\(checkedCheckpointCount)/\(checkpoints.count)", alignment: .trailing)
                }
            }
            .padding(.horizontal, 24)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tripProgressAccessibilityLabel)

            // 已到达后剩余里程恒为 0，估算说明已无意义
            if !hasArrived {
                Text("按当前均速估算，实际以道路与休息情况为准")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
            }
        }
        .padding(.top, compact ? 8 : 18)
        .padding(.bottom, compact ? 4 : 10)
    }

    /// 自由骑行：statsMetrics 已经是里程 / 时长 / 均速，
    /// 这里只补一句「没有终点」，不再把同一组数字重排一遍
    private var freeRideNote: some View {
        Text("自由骑行不设终点，轨迹按实际路线记录")
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.55))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 8)
    }

    /// HUD 底部三栏数据单元：标签在上、数值在下，labels 与数值共用同一套白色层级
    private func progressCell(_ label: String, value: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.62)
            Text(value)
                .font(NumericType.display(20))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity,
               alignment: alignment == .leading ? .leading : (alignment == .trailing ? .trailing : .center))
    }

    private var checkedCheckpointCount: Int {
        demo ? 0 : (ride?.checkedCheckpointIds.count ?? 0)
    }

    private var estimatedArrival: String {
        guard remainingMeters > 1 else { return "已到达" }
        let secondsLeft = RideETAModel.remainingSeconds(
            remainingMeters: remainingMeters,
            riddenMeters: riddenMeters,
            rideSeconds: rideSeconds,
            route: route
        )
        let now = Date()
        let arrival = now.addingTimeInterval(secondsLeft)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        // 夜骑跨零点时只写 00:55 会被读成「马上就到」，加一个「次日」前缀。
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: arrival)
        ).day ?? 0
        let time = formatter.string(from: arrival)
        switch days {
        case 0: return time
        case 1: return "次日 \(time)"
        default: return "\(days) 天后 \(time)"
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    /// 读屏用时：「2 小时 8 分 5 秒」。
    private func spokenDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) 小时") }
        if m > 0 { parts.append("\(m) 分") }
        if s > 0 || parts.isEmpty { parts.append("\(s) 秒") }
        return parts.joined(separator: " ")
    }

    /// 出发时上报行程计划(POST /api/trip/plan):仅用于匿名统计，失败静默
    @MainActor
    private func reportTripPlan() async {
        guard TripSession.shared.tripId == nil, let dest = rawDestinationCoordinate else { return }
        let here = await OneShotLocationFetcher().fetchLocation()
        let tripId = await TripService.createPlan(
            auth.client,
            destLat: dest.lat,
            destLon: dest.lng,
            destName: route.name,
            startLat: here?.coordinate.latitude,
            startLon: here?.coordinate.longitude
        )
        TripSession.shared.tripId = tripId
        if let tripId {
            _ = await TripService.updateStatus(auth.client, tripId: tripId, status: "riding")
        }
    }

    private func loadRiders() async {
        guard let count = await TripService.ridersOnRoute(auth.client, routeId: route.id) else {
            ridersCount = 0
            return
        }
        ridersCount = count
        if ridersCount > 0 && !NotificationHelper.isForeground && NotificationHelper.isEnabled("notifySameway") {
            NotificationHelper.post(
                title: "路线骑手",
                body: "正在这条路线骑行 \(ridersCount) 位骑手，点按查看",
                identifier: "sameway-\(route.id)"
            )
        }
    }

    /// 地图视野缩放到覆盖整条路线(含终点打卡点)
    private func fitCameraToRoute() {
        var coords = displayRouteCoords
        if let ride, let lat = ride.lastLat, let lng = ride.lastLng {
            coords.append(GeoCoordinate.wgs84ToGCJ02(CLLocationCoordinate2D(latitude: lat, longitude: lng)))
        }
        guard !coords.isEmpty else { return }
        let lats = coords.map(\.latitude)
        let lngs = coords.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLng = lngs.min(), let maxLng = lngs.max() else { return }
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLng + maxLng) / 2
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.02, (maxLat - minLat) * 1.8),
            longitudeDelta: max(0.02, (maxLng - minLng) * 1.8)
        )
        camera = .region(MKCoordinateRegion(center: center, span: span))
    }

    @MainActor
    private func loadPlannedRouteIfNeeded() async {
        guard !isFreeRide else {
            plannedRouteCoords = []
            return
        }
        let points = routeCoords
        guard points.count >= 2 else {
            plannedRouteCoords = []
            return
        }
        if let cached = RoadRouteService.cachedRoute(through: points) {
            plannedRouteCoords = cached
            return
        }
        let road = await RoadRouteService.route(through: points)
        guard !Task.isCancelled else { return }
        plannedRouteCoords = road
    }

    /// 用户选择「先去路线起点/终点」后，规划当前位置到接驳点的驾驶路线。
    /// 这段线只用于地图展示，不替代本次骑行路线本身。
    private func loadConnectorRouteIfNeeded() async {
        guard !demo, !isFreeRide, connectorTarget != nil,
              let destination = connectorDestination,
              connectorCoords.isEmpty, !connectorLoading, !connectorArrived else { return }

        connectorLoading = true
        connectorFailed = false
        defer { connectorLoading = false }

        let origin: CLLocationCoordinate2D?
        if let here = connectorLiveCoordinate {
            origin = here
        } else {
            origin = await OneShotLocationFetcher().fetchLocation()?.coordinate
        }
        guard let origin else {
            connectorFailed = true
            return
        }

        let straightMeters = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        if straightMeters <= 120 {
            connectorArrived = true
            fitCameraToRoute()
            return
        }

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: GeoCoordinate.wgs84ToGCJ02(origin)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: GeoCoordinate.wgs84ToGCJ02(destination)))
        request.transportType = .automobile

        do {
            let response = try await MKDirections(request: request).calculate()
            guard let route = response.routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }) else {
                connectorFailed = true
                return
            }
            connectorCoords = coordinates(of: route.polyline)
            fitCameraToConnector(origin: origin, destination: destination)
        } catch {
            connectorFailed = true
            fitCameraToRoute()
        }
    }

    private func coordinates(of polyline: MKPolyline) -> [CLLocationCoordinate2D] {
        guard polyline.pointCount > 0 else { return [] }
        var coords = Array(
            repeating: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            count: polyline.pointCount
        )
        polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
        return coords
    }

    private func fitCameraToConnector(origin: CLLocationCoordinate2D, destination: CLLocationCoordinate2D) {
        var coords = connectorCoords
        coords.append(GeoCoordinate.wgs84ToGCJ02(origin))
        coords.append(GeoCoordinate.wgs84ToGCJ02(destination))
        guard !coords.isEmpty else { return }
        let lats = coords.map(\.latitude)
        let lngs = coords.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLng = lngs.min(), let maxLng = lngs.max() else { return }
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLng + maxLng) / 2
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.006, (maxLat - minLat) * 1.45),
            longitudeDelta: max(0.006, (maxLng - minLng) * 1.45)
        )
        camera = .region(MKCoordinateRegion(center: center, span: span))
    }

    /// 打开确认后延后的外部地图。优先使用骑行页刚收到的定位，退回选择面板缓存的位置。
    private func openPendingExternalMap(_ pending: PendingExternalMapOpen) {
        let sorted = checkpoints.sorted { $0.seq < $1.seq }
        let current: CLLocationCoordinate2D? = {
            if let lat = ride?.lastLat, let lng = ride?.lastLng {
                return CLLocationCoordinate2D(latitude: lat, longitude: lng)
            }
            if let lat = pending.currentLat, let lng = pending.currentLng {
                return CLLocationCoordinate2D(latitude: lat, longitude: lng)
            }
            return nil
        }()
        let start: CLLocationCoordinate2D? = {
            if let lat = pending.startLat, let lng = pending.startLng {
                return CLLocationCoordinate2D(latitude: lat, longitude: lng)
            }
            guard let coord = sorted.first?.wgsLatLng else { return nil }
            return CLLocationCoordinate2D(latitude: coord.lat, longitude: coord.lng)
        }()
        let end: CLLocationCoordinate2D? = {
            if let lat = pending.endLat, let lng = pending.endLng {
                return CLLocationCoordinate2D(latitude: lat, longitude: lng)
            }
            guard let coord = sorted.last?.wgsLatLng else { return nil }
            return CLLocationCoordinate2D(latitude: coord.lat, longitude: coord.lng)
        }()
        MapNavigator.open(
            kind: pending.kind,
            route: route,
            current: current,
            start: start,
            end: end,
            toStart: pending.toStart
        )
    }

    private func finishRide() async {
        guard !isEndingRide else { return }

        guard let ride else {
            let fallback = RideSummary(
                record: nil,
                checkedCheckpointIds: [],
                awardedBadge: nil,
                allCheckpointsDone: false,
                track: [],
                saveWarning: demo ? nil : "本次骑行未能建立记录，轨迹未保存"
            )
            summaryItem = RideSummaryItem(summary: fallback)
            return
        }

        isEndingRide = true
        let result = await ride.end()
        summaryItem = RideSummaryItem(summary: result)
    }
}

/// 全屏路线地图：地图铺满，信息与切换集中在底部浮层
struct MapSwitchView: View {
    @Environment(\.dismiss) private var dismiss
    let route: Route
    let checkpoints: [Checkpoint]
    let ride: RideService?
    /// 与 HUD 使用同一个里程源；demo 骑行为 nil 时也能显示正确的剩余里程
    var riddenMeters: Double? = nil

    @State private var stateB = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var plannedRouteCoords: [CLLocationCoordinate2D] = []
    @State private var showExternalChoice = false
    @State private var externalKind: String?
    @State private var mapLauncher = NavChoiceCenter()
    @AppStorage(WellwayMapLayer.storageKey) private var mapLayerRawValue = WellwayMapLayer.standard.rawValue

    private var mapLayer: WellwayMapLayer {
        WellwayMapLayer(rawValue: mapLayerRawValue) ?? .standard
    }

    /// 自由骑行没有终点：不显示剩余里程，也不提供外部导航（没有目的地可导）。
    private var isFreeRide: Bool { route.isFreeRide }

    /// 规划路线(打卡点连线):全览地图上也显示完整路线
    private var routeCoords: [CLLocationCoordinate2D] {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { $0.wgsCoordinate }
    }

    private var routeMapCoords: [CLLocationCoordinate2D] {
        GeoCoordinate.mapCoordinates(forWGS84: routeCoords)
    }

    private var displayRouteCoords: [CLLocationCoordinate2D] {
        plannedRouteCoords.count >= 2 ? plannedRouteCoords : routeMapCoords
    }

    var body: some View {
        let trackColor: Color = mapLayer.usesLightBasemap ? Color.black.opacity(0.78) : .white
        let plannedRouteColor: Color = mapLayer.usesLightBasemap ? Color.black.opacity(0.45) : Color.white.opacity(0.55)

        ZStack {
            Map(position: $camera) {
                if let ride, let lat = ride.lastLat, let lng = ride.lastLng {
                    Annotation("", coordinate: GeoCoordinate.wgs84ToGCJ02(CLLocationCoordinate2D(latitude: lat, longitude: lng))) {
                        Circle()
                            .fill(Theme.success)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                }
                if let ride, ride.track.count >= 2 {
                    MapPolyline(coordinates: GeoCoordinate.mapCoordinates(forWGS84: ride.track))
                        .stroke(trackColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                if displayRouteCoords.count >= 2 {
                    MapPolyline(coordinates: displayRouteCoords)
                        .stroke(
                            plannedRouteColor,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [8, 6])
                        )
                }
                ForEach(checkpoints) { cp in
                    if let coordinate = cp.mapCoordinate {
                        // 名称放到图钉上方：MapKit 默认把标题压在坐标下方，
                        // 点位靠近地图下沿时会和「高德地图」标注叠在一起。
                        Annotation("", coordinate: coordinate, anchor: .bottom) {
                            VStack(spacing: 3) {
                                Text(cp.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(.black.opacity(0.62)))
                                ZStack {
                                    Circle()
                                        .fill(.white)
                                        .frame(width: 26, height: 26)
                                    Group {
                                        if let glyph = routeCheckpointGlyph(cp, in: checkpoints) {
                                            Text(glyph)
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(Theme.darkBackground)
                                        } else {
                                            Image(systemName: "mappin")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(Theme.darkBackground)
                                        }
                                    }
                                }
                                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                            }
                        }
                    }
                }
            }
            .mapStyle(mapLayer.mapStyle)
            .environment(\.colorScheme, mapLayer.colorScheme)
            .id(mapLayer)
            .ignoresSafeArea()

            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(0.42), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 150)
                .allowsHitTesting(false)

                Spacer()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.28)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 180)
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 42, height: 42)
                            .background(.black.opacity(0.62))
                            .clipShape(Circle())
                            .overlay {
                                Circle().stroke(.white.opacity(0.26), lineWidth: 1)
                            }
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(CardPressStyle(scale: 0.94))
                    .accessibilityLabel("返回")
                    Spacer()

                    Menu {
                        ForEach(WellwayMapLayer.allCases) { layer in
                            Button {
                                guard layer != mapLayer else { return }
                                Haptics.selection()
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    mapLayerRawValue = layer.rawValue
                                }
                            } label: {
                                Label(
                                    layer.title,
                                    systemImage: layer == mapLayer ? "checkmark" : layer.icon
                                )
                            }
                        }
                    } label: {
                        Image(systemName: "square.3.layers.3d")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 42, height: 42)
                            .background(.black.opacity(0.62))
                            .clipShape(Circle())
                            .overlay {
                                Circle().stroke(.white.opacity(0.26), lineWidth: 1)
                            }
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("地图图层")
                    .accessibilityValue(mapLayer.title)
                    .accessibilityHint("切换浅色、深色、标准或卫星地图")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(route.name)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(isFreeRide
                                 ? "不设终点，实时记录轨迹与里程"
                                 : "爬升 \(route.elevationM) m")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.58))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        if !isFreeRide {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("剩余")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.white.opacity(0.45))
                                Text("\(remainingKm) km")
                                    .font(NumericType.display(16))
                                    .foregroundColor(.white)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("剩余 \(remainingKm) 公里")
                        }
                    }

                    if !isFreeRide {
                        HStack(spacing: 4) {
                            segmentButton("骑行模式", active: !stateB) {
                                withAnimation(.easeInOut(duration: 0.2)) { stateB = false; externalKind = nil }
                            }
                            segmentButton("外部地图", active: stateB) {
                                prepareMapLauncher()
                                showExternalChoice = true
                            }
                        }
                        .padding(4)
                        .background(.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))

                        HStack(spacing: 7) {
                            Circle()
                                .fill(stateB ? Color.white.opacity(0.45) : Theme.success)
                                .frame(width: 6, height: 6)
                            Text(externalStatusText)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white.opacity(0.52))
                        }
                    }
                }
                .padding(16)
                // 0.88 时路网线条仍会隐约透到标题区，压到 0.92 让文字区彻底干净
                .background(Color.black.opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .stroke(.white.opacity(0.10), lineWidth: 1)
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 22)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { ScreenAppearance.shared.push(.dark) }
        .onDisappear { ScreenAppearance.shared.pop(.dark) }
        .overlay {
            if showExternalChoice {
                NavChoiceSheet(
                    isPresented: $showExternalChoice,
                    route: route,
                    startLat: routeCoords.first?.latitude,
                    startLng: routeCoords.first?.longitude,
                    endLat: routeCoords.last?.latitude,
                    endLng: routeCoords.last?.longitude,
                    currentLat: ride?.lastLat,
                    currentLng: ride?.lastLng,
                    center: mapLauncher,
                    onWellwayChoice: { _ in
                        withAnimation(.easeInOut(duration: 0.2)) { stateB = false }
                        externalKind = nil
                    },
                    onExternalKindSelected: { kind in
                        mapLauncher.lastExternalKind = kind
                        externalKind = kind
                        stateB = true
                    },
                    confirmBeforeRecording: false,
                    onWellway: { _ in }
                )
            }
        }
        .task {
            fitCameraToRoute()
            guard LaunchArguments.all.contains("-mapchoice") else { return }
            try? await Task.sleep(for: .milliseconds(600))
            prepareMapLauncher()
            showExternalChoice = true
        }
        .task(id: routeCoordinateKey(routeCoords)) {
            await loadPlannedRouteIfNeeded()
        }
        .pageMark(stateB ? 62 : 61)
    }

    private func segmentButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                // 0.62 在 0.08 白的深色分段条上偏虚，提到 0.72 才和选中态形成清晰对比
                .foregroundColor(active ? .black : .white.opacity(0.72))
                .frame(maxWidth: .infinity)
                // 分段条嵌在地图卡片里，34pt 高时「外部地图」只剩文字本身可点；
                // 抬到 44pt 才能同时满足触控尺寸和选中态色块的高度。
                .frame(height: 44)
                .background(active ? Color.white : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                // 未选中时背景是透明的，不补 contentShape 的话命中区会缩回文字本身。
                .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle(scale: 0.97))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var remainingKm: String {
        let total = Double(route.distanceM) / 1000
        let ridden = (riddenMeters ?? Double(ride?.distanceM ?? 0)) / 1000
        return String(format: "%.1f", max(0, total - ridden))
    }

    private var externalStatusText: String {
        guard stateB else { return "WellWay 正在记录本次骑行" }
        guard let externalKind else { return "选择地图后继续导航" }
        return "\(MapAppCatalog.title(for: externalKind))导航中，返回 App 继续记录"
    }

    /// 交给 NavChoiceSheet 前先补齐路线与当前位置，面板里的距离判定和跳转都读这份数据
    private func prepareMapLauncher() {
        let sorted = checkpoints.sorted { $0.seq < $1.seq }
        mapLauncher.route = route
        mapLauncher.startLat = sorted.first?.wgsLatLng?.lat
        mapLauncher.startLng = sorted.first?.wgsLatLng?.lng
        mapLauncher.endLat = sorted.last?.wgsLatLng?.lat
        mapLauncher.endLng = sorted.last?.wgsLatLng?.lng
        mapLauncher.currentLat = ride?.lastLat
        mapLauncher.currentLng = ride?.lastLng
    }

    private func fitCameraToRoute() {
        var coords = displayRouteCoords
        if let ride, let lat = ride.lastLat, let lng = ride.lastLng {
            coords.append(GeoCoordinate.wgs84ToGCJ02(CLLocationCoordinate2D(latitude: lat, longitude: lng)))
        }
        guard !coords.isEmpty else { return }
        let lats = coords.map(\.latitude)
        let lngs = coords.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLng = lngs.min(), let maxLng = lngs.max() else { return }
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLng + maxLng) / 2
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.02, (maxLat - minLat) * 1.8),
            longitudeDelta: max(0.02, (maxLng - minLng) * 1.8)
        )
        camera = .region(MKCoordinateRegion(center: center, span: span))
    }

    @MainActor
    private func loadPlannedRouteIfNeeded() async {
        guard !isFreeRide else {
            plannedRouteCoords = []
            return
        }
        let points = routeCoords
        guard points.count >= 2 else {
            plannedRouteCoords = []
            return
        }
        if let cached = RoadRouteService.cachedRoute(through: points) {
            plannedRouteCoords = cached
            fitCameraToRoute()
            return
        }
        let road = await RoadRouteService.route(through: points)
        guard !Task.isCancelled else { return }
        plannedRouteCoords = road
        fitCameraToRoute()
    }
}


/// 全屏地图与骑行地图共用：同款白圈图钉无法一眼分出起点和终点，
/// 起点画「起」、终点画「终」，中间打卡点保留图钉；只有一个打卡点时仍用图钉。
private func routeCheckpointGlyph(_ cp: Checkpoint, in checkpoints: [Checkpoint]) -> String? {
    let sorted = checkpoints.sorted { $0.seq < $1.seq }
    guard sorted.count >= 2 else { return nil }
    if cp.id == sorted.first?.id { return "起" }
    if cp.id == sorted.last?.id { return "终" }
    return nil
}

private func routeCoordinateKey(_ coordinates: [CLLocationCoordinate2D]) -> String {
    coordinates.map {
        "\(Int(($0.latitude * 1_000_000).rounded())):\(Int(($0.longitude * 1_000_000).rounded()))"
    }.joined(separator: ",")
}
