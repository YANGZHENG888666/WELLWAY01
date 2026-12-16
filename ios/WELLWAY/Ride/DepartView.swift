import SwiftUI
import UIKit
import CoreLocation
import MapKit

/// 出发(Figma Tab「出发」):选车 → 选路线 → 开始骑行
/// 流程复用：骑行前权限检查 → 导航方式选择 → 骑行中
struct DepartView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(NavChoiceCenter.self) private var navChoice
    /// 全局骑行会话：存在时把 HUD 交给 Tab 层，收起后仍可继续记录。
    /// 调试/独立预览没有注入时为 nil，退回本页自己的全屏 cover。
    @Environment(ActiveRideCenter.self) private var rideCenter: ActiveRideCenter?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    /// 出发页只展示用户主动加入的路线，不再把路线库全量塞进来。
    @State private var draft = DepartDraft.shared
    @State private var checkpointsByRoute: [Int: [Checkpoint]] = [:]
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// 路线列表可用但坐标没刷新成功:不能把它伪装成整页路线加载失败
    @State private var checkpointWarning: String?
    @State private var selectedRouteId: Int?
    @State private var routeToOpen: Route?
    @State private var showRoutePicker = false
    /// 路线管理态：进入后卡片右上角出现选择圆圈，支持多选批量删除。
    @State private var isSelectingRoutes = false
    @State private var selectedRouteIds: Set<Int> = []
    /// 横向路线分页的实时偏移，供自定义翻页阈值判断方向
    @State private var routePagerTracker = ScrollPagingTracker()
    /// 当前位置到路线终点的实时道路距离。按约 100m 的定位精度触发刷新，
    /// 避免每秒定位都重新请求算路。
    @State private var currentToDestinationM: Double?
    /// 出发页滚动内容的实测高度与可视高度：用来决定底部按钮是跟随内容还是固定在底部。
    @State private var scrollContentHeight: CGFloat = 0
    @State private var scrollViewportHeight: CGFloat = 0
    @State private var currentToDestinationKey: String?
    /// 选择「先导航到起点」后，只要路过起点一次，就不再重复把返程距离算进全程。
    @State private var connectorStartReachedRouteId: Int?

    @State private var defaultVehicle: (id: UUID, name: String, ordinal: Int?, imageUrl: String?)?
    @State private var hasVehicle = true
    /// 车辆接口失败 ≠ 没有车辆：不能把网络错误引导成「去添加车辆」
    @State private var vehicleLoadFailed = false
    @State private var showGarage = false
    @State private var showNoVehicleGuide = false
    @State private var showRiding = false
    /// 定位被拒绝时不能静默开始一条 0 轨迹的骑行记录
    @State private var showLocationRequired = false
    /// 路线缺少起终点坐标时，给出明确原因与重新加载入口，而不是点击无反应
    @State private var showRouteCoordinatesUnavailable = false
    /// 先导航到起点后回到 App:已到达起点附近，询问是否继续导航到终点
    @State private var showArrivedAtStart = false
    /// 骑行参考给出的适宜度：低于 55 分（不建议骑行）时，出发前必须再确认一次
    @State private var suitabilityScore: Int?
    /// 骑行参考回传的天气文案：出发前四项确认条直接复用，不再单独发一次天气请求
    @State private var weatherSummary: String?
    /// 调试：-departlowsuit 只覆盖确认框里的展示分数，真实天气数据仍按接口返回
    private var lowSuitabilityPreviewScore: Int? {
        #if DEBUG
        if LaunchArguments.all.contains("-departlowsuit") { return 45 }
        #endif
        return nil
    }
    /// 调试：-departlowsuit 冷启动即弹出确认框，便于截图复检
    @State private var showLowSuitability = LaunchArguments.all.contains("-departlowsuit")
    /// 低适宜度/无车辆弹窗确认后要走哪条分支：准备出发(选导航方式) 或 现在出发(直接记录)
    @State private var pendingStartIntent: StartIntent = .prepare
    /// WellWay 内记录时，若用户需要先去路线起点/终点，骑行页要画出这段接驳路线。
    @State private var pendingConnectorTarget: RideConnectorTarget?
    /// 出发前确认「先记录再打开外部地图」时，交给骑行页在本地定位启动后执行跳转。
    @State private var pendingExternalMap: PendingExternalMapOpen?

    /// 出发页的两条出口，对应思维导图的「准备出发 / 现在出发」
    private enum StartIntent {
        /// 先确认导航方式（应用内 / 高德 / 苹果地图）
        case prepare
        /// 跳过导航方式选择，直接用当前车辆与路线开始记录
        case now
    }

    private var selectedItem: DepartDraftItem? {
        let id = selectedRouteId ?? draft.lastAddedId ?? draft.items.first?.id
        return draft.items.first { $0.route.id == id }
    }

    private var selectedRoute: Route? {
        selectedItem?.route
    }

    /// 全局骑行会话正在出发页内嵌展示时，普通选车 / 选路线内容全部让位，
    /// 保证「暂停后仍停在当前页」，而不是跳回旧的出发前布局。
    private var showsInPageRide: Bool {
        guard let rideCenter else { return false }
        return rideCenter.isMinimized && rideCenter.request != nil && rideCenter.ride != nil
    }

    /// 屏幕高度只取一次：首帧若拿不到 windowScene 会回退 800，
    /// 随后再变成真实值，路线卡高度 160↔128 跳变就是「进页闪一下」的来源。
    private static let screenHeight: CGFloat = {
        if let height = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .screen.bounds.height {
            return height
        }
        return UIScreen.main.bounds.height
    }()

    /// SE 等 667pt 高的小屏：路线图从 160pt 收到 128pt，
    /// 让「骑行参考」摘要行完整落在开始按钮的 18pt 渐变上方。
    private var isShortScreen: Bool { Self.screenHeight < 700 }

    // 路线名与元信息已经压在图上，图本身可以比「图 + 三行字」再高一点，
    // 整体仍然比旧版矮一截；SE 收得更紧，给下方骑行参考留出空间。
    private var routePreviewHeight: CGFloat { isShortScreen ? 128 : 160 }

    private func checkpoints(for item: DepartDraftItem) -> [Checkpoint] {
        if !item.checkpoints.isEmpty {
            return item.checkpoints.sorted { $0.seq < $1.seq }
        }
        return (checkpointsByRoute[item.route.id] ?? []).sorted { $0.seq < $1.seq }
    }

    /// 通过全局覆盖层展示导航方式选择(盖住 Tab 栏，避开 iOS 26 浮动 sheet 底部留白)
    private func presentNavChoice() {
        guard let item = selectedItem else { return }
        navChoice.clearPendingExternalMap()
        pendingExternalMap = nil
        navChoice.route = item.route
        navChoice.onWellway = { target in beginInAppRide(connectorTarget: target) }
        let cps = checkpoints(for: item)
        navChoice.startLat = cps.first?.wgsLatLng?.lat
        navChoice.startLng = cps.first?.wgsLatLng?.lng
        navChoice.endLat = cps.last?.wgsLatLng?.lat
        navChoice.endLng = cps.last?.wgsLatLng?.lng
        navChoice.currentLat = nil
        navChoice.currentLng = nil
        // 出发前若人不在起点/终点附近，定位完成后先让用户选择导航目标，
        // 而不是点开地图 App 才知道该去哪。
        navChoice.askTargetOnOpen = true
        Task { await navChoice.fetchCurrentLocation() }
        // 弹层自己负责遮罩淡入与面板上滑；这里不要再套一层动画，
        // 否则整屏遮罩会跟着 transition 一起从底部扫上来，点按钮时会闪一下。
        navChoice.isPresented = true
    }

    private func beginInAppRide(connectorTarget: RideConnectorTarget? = nil) {
        let externalMap = navChoice.takePendingExternalMap()
        let status = CLLocationManager().authorizationStatus
        guard status != .denied, status != .restricted else {
            pendingExternalMap = nil
            showLocationRequired = true
            return
        }
        pendingConnectorTarget = connectorTarget
        if let rideCenter, let item = selectedItem {
            rideCenter.begin(
                route: item.route,
                checkpoints: checkpoints(for: item),
                vehicleId: defaultVehicle?.id,
                vehicleName: defaultVehicle?.name,
                vehicleImageUrl: defaultVehicle?.imageUrl,
                connectorTarget: connectorTarget,
                externalMap: externalMap
            )
            return
        }
        pendingExternalMap = externalMap
        showRiding = true
    }

    /// 展开后把「骑行参考」顶到可视区顶部。
    /// 只滚一次不够：面板展开会改变内容高度，第一次 scrollTo 还按旧高度算，
    /// 矮屏（SE）上会被夹回原位，表现成「点了展开什么都没发生」。动画结束后补一次。
    private func scrollToInfoPanel(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo("rideInfoPanel", anchor: .top)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo("rideInfoPanel", anchor: .top)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                GeometryReader { viewport in
                ScrollView(showsIndicators: false) {
                    // 保持出发页原有结构：车辆 → 路线 → 天气/适宜度/路况。
                    // 骑行卡只插在天气卡下方，不再整页替换出发前内容。
                    VStack(spacing: 0) {
                    vehicleCard
                    routeSection
                    if let item = selectedItem {
                        RideInfoPanel(
                            route: item.route,
                            checkpoints: checkpoints(for: item),
                            collapsible: true,
                            compact: true,
                            // 调试：-departexpanded 直接展开，便于截图复检收起按钮与长内容
                            initiallyExpanded: LaunchArguments.all.contains("-departexpanded"),
                            // 展开后统一把面板顶到可视区：大屏上折叠摘要贴近底部按钮栏，
                            // 展开内容的第一屏会被按钮栏裁掉，点「查看详情」看起来像没反应。
                            onExpand: { scrollToInfoPanel(proxy) },
                            onSuitabilityChange: { suitabilityScore = $0 },
                            onWeatherSummaryChange: { weatherSummary = $0 }
                        )
                        .id("rideInfoPanel")
                        // 指示点自带 12pt 间距和 22pt 命中区，这里再留 8pt 就够分段；
                        // 留太多会让路线卡和骑行参考看起来是两块断开的卡片。
                        .padding(.top, isShortScreen ? 4 : 6)
                    }
                    if let rideCenter, showsInPageRide,
                       let request = rideCenter.request, let ride = rideCenter.ride {
                        inPageRideCompactCard(request: request, ride: ride)
                            .padding(.horizontal, 16)
                            .padding(.top, selectedItem == nil ? 6 : 14)
                            .task(id: liveDistanceKey(request: request, ride: ride)) {
                                await refreshCurrentToDestination(request: request, ride: ride)
                            }
                    }
                    // 收尾呼吸：内嵌按钮时只留 8pt 紧接按钮，固定按钮时才需要 24pt
                    Color.clear.frame(height: showsInlineStartBar ? 8 : 24)
                        .id("pageBottom")
                    }
                    .background(
                        GeometryReader { content in
                            Color.clear.preference(
                                key: DepartScrollContentHeightKey.self,
                                value: content.size.height
                            )
                        }
                    )
                    // 内容不满一屏时按钮跟在卡片后面，避免中间出现一大块空白；
                    // 内容超过一屏时才固定到底部，保证滚动时按钮始终可点。
                    if showsInlineStartBar { startBar }
                }
                .onPreferenceChange(DepartScrollContentHeightKey.self) { scrollContentHeight = $0 }
                .onChange(of: viewport.size.height) { _, height in scrollViewportHeight = height }
                .onAppear { scrollViewportHeight = viewport.size.height }
                .onAppear {
                    let args = LaunchArguments.all
                    // 调试：-departexpanded 复检展开后滚到面板顶部的版式
                    if args.contains("-departexpanded") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                            scrollToInfoPanel(proxy)
                        }
                    }
                    // 调试：-departbottom 直接滚到页尾，检查逐小时条等长内容的收尾
                    if args.contains("-departbottom") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo("pageBottom", anchor: .bottom) }
                        }
                        // 天气 / 路线热度晚到时内容还会变高，补一次滚到底，
                        // 否则截图停在旧内容高度算出的位置，看到的不是真正的页尾。
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo("pageBottom", anchor: .bottom) }
                        }
                    }
                }
                // 主行动必须直接挂在 ScrollView 上：挂在 ScrollViewReader 外层时
                // 滚动区不会扣掉按钮栏高度，滚到底的免责说明会被整条按钮栏压住。
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if showsPinnedStartBar { startBar }
                }
                }
            }
        }
        .background(Color.white)
        .navigationDestination(isPresented: $showGarage) {
            // 出发页进来的是「更换车辆」:竖排选车列表，不是首页那套 P房
            VehicleSwitchView()
        }
        .navigationDestination(item: $routeToOpen) { route in
            RouteDetailView(
                route: route,
                checkpoints: draft.item(for: route.id)?.checkpoints
                    ?? checkpointsByRoute[route.id]
                    ?? [],
                ridersCount: 0,
                pickDestinationMode: true
            )
        }
        .sheet(isPresented: $showRoutePicker) {
            NavigationStack {
                RoutesView(onClose: { showRoutePicker = false }, picksDestination: true, inSheet: true)
            }
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(Radius.sheet)
        }
        .fullScreenCover(isPresented: $showRiding) {
            if let route = selectedRoute {
                RidingView(
                    route: route,
                    checkpoints: draft.item(for: route.id)?.checkpoints ?? [],
                    vehicleId: defaultVehicle?.id,
                    vehicleName: defaultVehicle?.name,
                    vehicleImageUrl: defaultVehicle?.imageUrl,
                    connectorTarget: pendingConnectorTarget,
                    pendingExternalMap: pendingExternalMap
                )
            }
        }
        .wellwayDialog(
            isPresented: $showLowSuitability,
            title: "当前不建议骑行",
            message: "天气适宜度 \((lowSuitabilityPreviewScore ?? suitabilityScore).map { "\($0)" } ?? "--") 分，天气或气象预警存在风险。如仍要出发，请谨慎慢行。",
            buttons: [
                WellwayDialogButton(title: "仍要出发", role: .primary) {
                    PermissionHelper.requestRidePermissions()
                    proceedStart(pendingStartIntent)
                },
                WellwayDialogButton(title: "取消", role: .plain) {}
            ]
        )
        .wellwayDialog(
            isPresented: $showNoVehicleGuide,
            title: "请先添加车辆",
            message: "添加后骑行记录会关联到你的车辆（可跳过）",
            buttons: [
                WellwayDialogButton(title: "去添加车辆", role: .primary) {
                    showGarage = true
                },
                WellwayDialogButton(title: "暂时跳过", role: .plain) {
                    PermissionHelper.requestRidePermissions()
                    proceedStart(pendingStartIntent)
                }
            ]
        )
        .wellwayDialog(
            isPresented: $showArrivedAtStart,
            title: "已到达起点附近",
            message: "您已到达\(navChoice.route?.name ?? "该路线")附近，是否需要从路线起点导航到路线终点？",
            buttons: [
                WellwayDialogButton(title: "导航到路线终点", role: .primary) {
                    let kind = navChoice.lastExternalKind ?? "amap"
                    navChoice.stageExternalMapAfterRecording(kind: kind, toStart: false)
                    navChoice.onWellway?(nil)
                }
            ],
            onCancel: {
                navChoice.awaitingArrivalAtStart = false
            }
        )
        .wellwayDialog(
            isPresented: $showLocationRequired,
            title: "定位权限未开启",
            message: "WellWay 需要定位来记录骑行轨迹和路线打卡。你仍可以使用高德或苹果地图导航。",
            buttons: [
                WellwayDialogButton(title: "去设置开启", role: .primary) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                },
                WellwayDialogButton(title: "取消", role: .plain) {}
            ]
        )
        .wellwayDialog(
            isPresented: $showRouteCoordinatesUnavailable,
            title: "路线坐标未就绪",
            message: "这条路线缺少起点或终点坐标，暂时无法开始导航。可以重新加载路线坐标后再试。",
            buttons: [
                WellwayDialogButton(title: "重新加载", role: .primary) {
                    Task { await loadCheckpoints() }
                },
                WellwayDialogButton(title: "取消", role: .plain) {}
            ]
        )
        .task {
            async let routes: Void = load()
            async let vehicle: Void = loadDefaultVehicle()
            _ = await (routes, vehicle)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            handleReturnFromExternalNavigation()
        }
        .onReceive(NotificationCenter.default.publisher(for: .departDraftUpdated)) { _ in
            applyDraftSelection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .destinationPickerDone)) { _ in
            showRoutePicker = false
            applyDraftSelection()
        }
        // 「更换车辆」选完车返回：刷新车辆卡片
        .onReceive(NotificationCenter.default.publisher(for: .defaultVehicleChanged)) { _ in
            Task { await loadDefaultVehicle() }
        }
    }

    /// 从第三方地图返回 App:若之前选择了「先导航到路线起点」,检测是否已到达起点附近
    private func handleReturnFromExternalNavigation() {
        guard navChoice.awaitingArrivalAtStart else { return }
        Task {
            await navChoice.fetchCurrentLocation()
            if let d = navChoice.distanceToStartKm, d <= 0.5 {
                navChoice.awaitingArrivalAtStart = false
                showArrivedAtStart = true
            }
            // 中途切回 App 但还没到起点时保留等待状态：
            // 用户再次从地图返回时继续判断，避免只回来一次就永久失去到达提示。
        }
    }

    private var header: some View {
        DesignPageHeader(title: "出发", showsBack: false, compact: true)
    }

    private var vehicleCard: some View {
        Button {
            if vehicleLoadFailed {
                Task { await loadDefaultVehicle() }
            } else {
                showGarage = true
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(defaultVehicle?.name ?? (vehicleLoadFailed ? "车辆信息加载失败" : "未选择车辆"))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .lineLimit(1)
                        // 同款多辆时给出序号：出发页决定这次用哪辆车，只写车型名会让
                        // 第 1 辆和第 3 辆 450SR 看起来完全一样（车辆列表页已有同一枚标签）。
                        if let ordinal = defaultVehicle?.ordinal {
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
                    if vehicleLoadFailed {
                        Text("点按重试")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    } else if defaultVehicle == nil {
                        Text("去车库添加你的爱车")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                DepartVehicleThumb(urlString: defaultVehicle?.imageUrl)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.chevron)
            }
            // SE 上折叠摘要多出空气 / 限行一行后，车辆行少留 4pt 纵向余量，
            // 让第二行完整落在底部按钮栏上方，而不是被切掉半行。
            .padding(.vertical, isShortScreen ? 10 : 14)
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .wellwayBandCard()
        // 车辆是出发前的一个独立信息块：用浅灰色块和下方的路线选择拉开层级，
        // 不再用一条横线把两段信息切开。
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    /// 分页卡与当前选中路线双向同步：
    /// 用户翻页会写回 selectedRouteId；点圆点或外部带入路线时，
    /// 选中值变化又会让分页滚到对应卡片。
    private var routePagerSelection: Binding<Int?> {
        Binding(
            get: {
                // 草稿被删除后当前选中项可能已不存在；让它回落到第一张，
                // 否则分页容器会停在已经不存在的那一页。
                if let id = selectedRouteId, draft.item(for: id) != nil {
                    return id
                }
                return draft.items.first?.id
            },
            set: { newValue in
                guard let newValue, newValue != selectedRouteId else { return }
                selectedRouteId = newValue
            }
        )
    }

    /// 分页卡的固定高度 = 路线图本身，名称与元信息已经叠在图上。
    /// 系统分页容器必须有确定高度，否则会向父视图要无限高度。
    private var routeCardHeight: CGFloat { routePreviewHeight }

    private var routeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text("选择路线")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                if !draft.items.isEmpty {
                    if isSelectingRoutes {
                        Button {
                            deleteSelectedRoutes()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "trash")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(selectedRouteIds.isEmpty ? "删除" : "删除 \(selectedRouteIds.count)")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(selectedRouteIds.isEmpty ? Theme.textTertiary : Color.red)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(selectedRouteIds.isEmpty ? Theme.lightField : Color.red.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        }
                        .buttonStyle(IconPressStyle(pressedOpacity: 0.65))
                        .disabled(selectedRouteIds.isEmpty)
                        .accessibilityLabel("删除已选路线")
                        .accessibilityValue("已选 \(selectedRouteIds.count) 条")

                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                isSelectingRoutes = false
                                selectedRouteIds.removeAll()
                            }
                        } label: {
                            Text("完成")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .background(Color.black)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        }
                        .buttonStyle(IconPressStyle(pressedOpacity: 0.65))
                    } else {
                        Button {
                            showRoutePicker = true
                        } label: {
                            Text("添加")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background(Theme.lightField)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        }
                        .buttonStyle(IconPressStyle(pressedOpacity: 0.65))
                        .accessibilityLabel("添加路线到出发页")

                        Button {
                            Haptics.tap()
                            withAnimation(.easeOut(duration: 0.18)) {
                                selectedRouteIds.removeAll()
                                isSelectingRoutes = true
                            }
                        } label: {
                            Text("选择")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background(Theme.lightField)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        }
                        .buttonStyle(IconPressStyle(pressedOpacity: 0.65))
                        .accessibilityHint("进入多选模式，可批量删除出发页路线")
                    }
                }
            }
            .padding(.horizontal, 20)

            if isLoading, draft.items.isEmpty {
                routeCardSkeleton
            } else if draft.items.isEmpty {
                VStack(spacing: 20) {
                    if let errorMessage {
                        InlineRefreshNotice(message: errorMessage) {
                            Task { await load() }
                        }
                    }
                    DesignEmptyState(
                        icon: "map",
                        title: "还没有选择路线",
                        message: "从路线库挑一条加入出发页，可以添加多条路线左右切换"
                    )
                    Button {
                        showRoutePicker = true
                    } label: {
                        Text("选择路线")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    }
                    .buttonStyle(SolidPressStyle())
                    .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                VStack(spacing: 0) {
                    if errorMessage != nil {
                        InlineRefreshNotice(message: "路线刷新失败，当前显示上次数据") {
                            Task { await load() }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                    }
                    if checkpointWarning != nil, errorMessage == nil {
                        InlineRefreshNotice(message: "路线坐标未更新，导航可能不完整") {
                            Task { await loadCheckpoints() }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                    }

                    // 单屏一张，用系统横向 ScrollView 分页承载左右切路线。
                    // TabView(.page) 底层是 UIPageViewController，嵌在纵向 ScrollView
                    // 里会抢走上下拖拽，表现为卡片区域「划不动」或整页发涩；
                    // 横向 ScrollView 让系统自己做方向锁、跟手位移和分页回弹，
                    // 纵向滚动仍然交给外层，小圆点负责明确指示并可点按切换。
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 0) {
                            ForEach(draft.items) { item in
                                routeButton(item)
                                    .containerRelativeFrame(.horizontal)
                                    .id(item.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(FlickPagingBehavior(tracker: routePagerTracker))
                    .pagingCoordinateSpace()
                    .scrollPosition(id: routePagerSelection)
                    .pagingOffsetTracking(routePagerTracker)
                    .scrollIndicators(.hidden)
                    .frame(height: routeCardHeight)

                    if draft.items.count > 1 {
                        // 指示器和首页车库切车保持一致：选中是 18×6 的胶囊、
                        // 未选中是 6×6 圆点，切换时宽度做动画。
                        // 每颗仍是独立按钮，命中区 22×22，点距不会被负间距叠住。
                        HStack(spacing: 0) {
                            ForEach(Array(draft.items.enumerated()), id: \.element.id) { index, item in
                                let active = item.id == selectedItem?.id
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        selectedRouteId = item.id
                                    }
                                } label: {
                                    Capsule()
                                        .fill(active ? Theme.textPrimary : Theme.dotIdle)
                                        .frame(width: active ? 18 : 6, height: 6)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(IconPressStyle(pressedOpacity: 0.6))
                                .accessibilityLabel("第 \(index + 1) 条路线，共 \(draft.items.count) 条，\(item.route.name)")
                                .accessibilityValue(active ? "已选择" : "未选择")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, -2)
                        .animation(.easeOut(duration: 0.18), value: selectedRouteId)
                    }
                }
            }
        }
        .padding(.top, isShortScreen ? 12 : 16)
    }

    /// 路线卡首次加载骨架：与横向分页卡同尺寸，避免冷启动时页面突然塌成转圈
    private var routeCardSkeleton: some View {
        let line = Color.black.opacity(0.08)
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: Radius.media, style: .continuous)
                .fill(Theme.bandBackground)
            VStack(alignment: .leading, spacing: 8) {
                line
                    .frame(width: 112, height: 15)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                line
                    .frame(width: 180, height: 11)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
        .frame(height: routePreviewHeight)
        .padding(.horizontal, 20)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func routeButton(_ item: DepartDraftItem) -> some View {
        let route = item.route
        let isSelected = selectedRouteIds.contains(route.id)

        let card = Button {
            if isSelectingRoutes {
                toggleRouteSelection(route.id)
            } else {
                selectedRouteId = route.id
                routeToOpen = route
            }
        } label: {
            ZStack(alignment: .bottom) {
                RouteThumbnailView(
                    route: route,
                    checkpoints: item.checkpoints,
                    reservesTextArea: false,
                    reservesBottomArea: true
                )
                .frame(maxWidth: .infinity)
                .frame(height: routePreviewHeight)

                // 浅色地图/封面往底部渐隐到白色，让深色文字压过轨迹线时仍然清晰。
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0), location: 0.30),
                        .init(color: .white.opacity(0.86), location: 0.56),
                        .init(color: .white.opacity(0.98), location: 0.76),
                        .init(color: .white, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                routeCardInfo(route)
            }
            .frame(maxWidth: .infinity)
            .frame(height: routePreviewHeight)
            .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
            // 选择圆圈必须叠在裁切之后，否则贴边部分会被卡片圆角切掉。
            .overlay(alignment: .topTrailing) {
                if isSelectingRoutes {
                    ZStack {
                        Circle()
                            .fill(isSelected ? Color.black : Color.white.opacity(0.94))
                        Circle()
                            .stroke(isSelected ? Color.white.opacity(0.96) : Color.black.opacity(0.34), lineWidth: 1.5)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.white)
                        }
                    }
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                    .padding(10)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
            // 卡片内是缩略图 + 两组文字，系统自动合并会把「·」和「km」直接念出来。
            // 这里改成显式文案：起点终点说清楚，距离用中文「公里」。
            // 修饰必须落在 label 内容上；加在 Button 外层会同时保留系统生成的
            // 自动合并元素，读屏里出现两条同名卡片。
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isSelectingRoutes
                                ? "\(route.name)，\(isSelected ? "已选中" : "未选中")"
                                : routeAccessibilityLabel(route))
            .accessibilityHint(isSelectingRoutes ? "轻点切换选中状态" : "查看路线详情，长按可删除")
        }
        .buttonStyle(CardPressStyle(scale: 0.98))
        .padding(.horizontal, 20)

        if isSelectingRoutes {
            card
        } else {
            card.contextMenu {
                Button(role: .destructive) {
                    removeDraft(item.id)
                } label: {
                    Label("删除路线", systemImage: "trash")
                }
            }
        }
    }

    private func toggleRouteSelection(_ routeId: Int) {
        Haptics.tap()
        withAnimation(.easeOut(duration: 0.16)) {
            if selectedRouteIds.contains(routeId) {
                selectedRouteIds.remove(routeId)
            } else {
                selectedRouteIds.insert(routeId)
            }
        }
    }

    private func deleteSelectedRoutes() {
        guard !selectedRouteIds.isEmpty else { return }
        let ids = selectedRouteIds
        Haptics.tap()
        withAnimation(.easeOut(duration: 0.22)) {
            for id in ids {
                draft.remove(id: id)
            }
            selectedRouteIds.removeAll()
            if let current = selectedRouteId, draft.item(for: current) == nil {
                selectedRouteId = draft.items.first?.id
            }
            if draft.items.isEmpty {
                isSelectingRoutes = false
            }
        }
    }

    /// 叠在路线缩略图底部的名称与元信息。
    /// 起终点和「地区 · 距离」合并成一行，比旧版图下三行少一大截，
    /// 同时在视觉上把路线卡变成一个完整的封面，而不是图片加说明文字。
    private func routeCardInfo(_ route: Route) -> some View {
        VStack(alignment: .leading, spacing: isShortScreen ? 4 : 5) {
            Text(route.name)
                .font(.system(size: isShortScreen ? 16 : 17, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)

            HStack(spacing: 5) {
                Text(route.startName ?? "起点")
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Image(systemName: "arrow.right")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 1)
                Text(route.endName ?? "终点")
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(routeMeta(route))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .layoutPriority(0)
            }
            .font(.system(size: isShortScreen ? 10.5 : 11.5, weight: .medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, isShortScreen ? 7 : 9)
        .padding(.bottom, isShortScreen ? 10 : 12)
    }

    /// 卡片副标题与路线列表保持一致：地区 · 距离
    private func routeMeta(_ route: Route, spoken: Bool = false) -> String {
        let province = route.province?.trimmingCharacters(in: .whitespaces) ?? ""
        let city = route.city?.trimmingCharacters(in: .whitespaces) ?? ""
        let place: String
        if !province.isEmpty, !city.isEmpty {
            place = province == city ? province : "\(province) \(city)"
        } else {
            place = province.isEmpty ? city : province
        }
        let km = Double(route.distanceM) / 1000
        // 屏幕上的距离统一用 km（与路线详情、车库、骑行总结一致），
        // 「公里」只出现在读屏文案里。
        let distance = (km == km.rounded() ? String(format: "%.0f", km) : String(format: "%.1f", km))
            + (spoken ? " 公里" : " km")
        let parts = [place, distance]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return parts.joined(separator: spoken ? "，" : "  ")
    }

    /// 读屏用路线卡文案。屏幕上的「·」会被念成停顿、「km」会被念成字母，
    /// 所以整卡合成一句：名称，起点 x，终点 y，地区，9.8 公里。
    private func routeAccessibilityLabel(_ route: Route) -> String {
        var parts = [route.name]
        if let start = route.startName?.trimmingCharacters(in: .whitespaces), !start.isEmpty {
            parts.append("起点 \(start)")
        }
        if let end = route.endName?.trimmingCharacters(in: .whitespaces), !end.isEmpty {
            parts.append("终点 \(end)")
        }
        parts.append(routeMeta(route, spoken: true))
        return parts
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "，")
    }

    /// 出发前的四项确认：车型 / 路线 / 路况 / 天气。
    /// 车辆卡、路线卡和「骑行参考」里已经各自有完整信息，早先再放一块
    /// 两行四格的确认区，等于同一批字在第一屏出现两遍。这里压成按钮
    /// 上方的一行小字，四项结论仍然一眼可见，但不再抢占纵向空间。
    private var departureChecks: some View {
        let congestionLevel = Congestion.level(for: selectedRoute)
        let congestion = selectedRoute == nil ? "--" : Congestion.short(congestionLevel)
        let separator = Text("  ").foregroundColor(Theme.chevron)
        return (Text(vehicleCheckText)
                + separator + Text(selectedRoute?.name ?? "未选择路线")
                + separator + Text(congestion)
                + separator + Text(weatherSummary ?? "天气 --"))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("出发前确认：车型 \(vehicleCheckText)，路线 \(selectedRoute?.name ?? "未选择")，路况 \(selectedRoute == nil ? "未知" : Congestion.short(congestionLevel))，天气 \(weatherSummary ?? "未知")")
    }

    /// 确认条里的车型：同款多辆时带上序号，和车辆卡保持一致
    private var vehicleCheckText: String {
        if vehicleLoadFailed { return "加载失败" }
        guard let vehicle = defaultVehicle else { return "未选车辆" }
        guard let ordinal = vehicle.ordinal else { return vehicle.name }
        return "\(vehicle.name) 第\(ordinal)辆"
    }

    private var startBarVisible: Bool { !showsInPageRide && !draft.items.isEmpty }

    /// 行动区实测高度约 151pt：确认条 19 + 两颗 52pt 按钮 + 8pt 间距 + 上下内边距。
    /// 再留 17pt 余量，宁可早一点固定到底部，也不要在接近满屏时出现「差一点」的挤压。
    private var startBarFitsInline: Bool {
        guard startBarVisible, scrollViewportHeight > 0, scrollContentHeight > 0 else { return false }
        return scrollContentHeight + 168 <= scrollViewportHeight
    }

    private var showsInlineStartBar: Bool { startBarFitsInline }

    private var showsPinnedStartBar: Bool { startBarVisible && !startBarFitsInline }

    /// 首帧还没测到内容高度时不显示按钮，避免先钉在底部再跳到内容末尾的闪动。
    private var startBar: some View {
        startButton.opacity(scrollContentHeight > 0 ? 1 : 0)
    }

    private var startButton: some View {
        VStack(spacing: 0) {
            departureChecks
            startButtonCore
        }
        .wellwayBottomBar(showsSeparator: false)
    }

    private var startButtonCore: some View {
        // Base Button dock：移动端避免并排大按钮（本地化后长文案会顶到圆角），
        // 次行动在上、主行动在下，两者同为 52pt 并保持 8pt 间距。
        VStack(spacing: 8) {
            Button {
                beginStart(.now)
            } label: {
                let canTap = selectedRoute != nil || vehicleLoadFailed
                Text(nowCtaTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(canTap ? Theme.textPrimary : Theme.listGray)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(canTap ? Color.white : Theme.lightField)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                            .stroke(canTap ? Theme.separator : Color.clear, lineWidth: 1)
                    }
            }
            .buttonStyle(SolidPressStyle())
            .accessibilityHint("跳过导航方式选择，直接用当前车辆和路线开始记录")

            Button {
                beginStart(.prepare)
            } label: {
                let canTap = selectedRoute != nil || vehicleLoadFailed
                // 前半句（缺车辆/缺路线）已经在确认条里写清楚，按钮只承担动作；
                // 375pt 窄屏上「添加车辆后开始骑行」会顶到圆角，短标签更稳。
                HStack(spacing: 6) {
                    Image("TabDepart")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                        // 资源画布底部对齐，视觉重心略低，向上补 2pt 与文字居中对齐
                        .offset(y: -2)
                        .accessibilityHidden(true)
                    Text(ctaTitle)
                        .lineLimit(1)
                        .font(.system(size: 16, weight: .bold))
                }
                .foregroundStyle(canTap ? Color.white : Theme.listGray)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(canTap ? Color.black : Theme.lightField)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            }
            .buttonStyle(SolidPressStyle())
            .accessibilityLabel(ctaTitle)
            .accessibilityHint("选择用应用内记录，或交给高德/苹果地图导航")
        }
        // 车辆接口失败时按钮用来重试，不能因为还没选中路线而被禁用。
        .allowsHitTesting(selectedRoute != nil || vehicleLoadFailed)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    /// 两条出口共用的前置检查：车辆重试、坐标就绪、安全提示、权限。
    /// 低适宜度/无车辆弹窗里确认后，再按用户点的是哪颗按钮继续。
    private func beginStart(_ intent: StartIntent) {
        if vehicleLoadFailed {
            Task { await loadDefaultVehicle() }
            return
        }
        // 只有「准备出发」要把路线交给地图导航，才需要起终点坐标；
        // 「现在出发」只记录 GPS 轨迹，不能被坐标缺失拦下。
        if intent == .prepare, !selectedRouteCoordinatesReady {
            showRouteCoordinatesUnavailable = true
            return
        }
        Haptics.tap()
        pendingStartIntent = intent
        guard hasVehicle else {
            showNoVehicleGuide = true
            return
        }
        // 天气恶劣/预警时适宜度会被压到 55 分以下：这时不能一点就走，
        // 让用户先看到结论再决定，避免安全提示只躺在展开面板里没人看。
        if let score = lowSuitabilityPreviewScore ?? suitabilityScore, score < 55 {
            showLowSuitability = true
            return
        }
        PermissionHelper.requestRidePermissions()
        proceedStart(intent)
    }

    private func proceedStart(_ intent: StartIntent) {
        switch intent {
        case .prepare: presentNavChoice()
        case .now: beginInAppRide()
        }
    }

    /// 「现在出发」直接开始记录，路线坐标未就绪时也应保持可用；
    /// 否则会和「准备出发」并排显示两个「重新载入」，用户分不清哪颗按钮能出发。
    private var nowCtaTitle: String {
        if vehicleLoadFailed { return "重新加载" }
        return "现在出发"
    }

    /// 主按钮文案要跟着前置条件走：没有车辆时不能只写「开始骑行」再弹提示
    private var ctaTitle: String {
        if vehicleLoadFailed { return "重新加载" }
        if selectedRoute == nil { return "先选路线" }
        // 路线详情页的同名文案是禁用按钮；出发页这里是可点重载的主行动，
        // 所以用动词文案，避免同一个标签在两页表示不同交互。
        if !selectedRouteCoordinatesReady { return "重新载入" }
        return hasVehicle ? "准备出发" : "添加车辆"
    }

    /// 导航起点与终点至少需要两枚有效坐标。
    private var selectedRouteCoordinatesReady: Bool {
        #if DEBUG
        // 调试：-departnocoords 复检「路线坐标未就绪」引导，不改动真实打卡点数据
        if LaunchArguments.all.contains("-departnocoords") { return false }
        #endif
        guard let item = selectedItem else { return false }
        return checkpoints(for: item).compactMap { $0.wgsCoordinate }.count >= 2
    }

    // MARK: - 数据

    private func load() async {
        if DepartPreviewData.isActive {
            // 调试样本绕开账号与网络，专门复检路线卡的分页手感与版面。
            checkpointsByRoute = DepartPreviewData.checkpointsByRoute
            errorMessage = nil
            checkpointWarning = nil
            isLoading = false
            if draft.items.isEmpty {
                for route in DepartPreviewData.routes.prefix(2) {
                    draft.add(route: route, checkpoints: checkpointsByRoute[route.id] ?? [])
                }
            }
            applyDraftSelection()
            return
        }
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil
        // 打卡点与路线互不依赖：并行拉取，避免串行等待
        async let checkpoints: Void = loadCheckpoints()
        do {
            let client = auth.client
            let loadedRoutes: [Route] = try await client
                .from("routes")
                .select("id, name, start_name, end_name, distance_m, elevation_m, duration_min, map_url, cover_image_url, province, city")
                .eq("is_active", value: true)
                .order("id")
                .execute()
                .value
            draft.refreshMetadata(loadedRoutes)
            applyDraftSelection()
        } catch {
            errorMessage = error.wellwayUserMessage
        }
        await checkpoints
    }

    /// 坐标与路线分两次查询：任一失败时保留另一份可用数据，并只提示对应部分
    private func loadCheckpoints() async {
        do {
            let checkpoints: [Checkpoint] = try await auth.client
                .from("checkpoints")
                .select("id, route_id, name, seq, lat, lng, radius_m")
                .order("seq")
                .execute()
                .value
            var grouped: [Int: [Checkpoint]] = [:]
            for cp in checkpoints {
                grouped[cp.routeId, default: []].append(cp)
            }
            checkpointsByRoute = grouped
            checkpointWarning = nil
        } catch {
            checkpointWarning = "路线坐标未更新，导航可能不完整"
        }
    }

    /// 选中路线：优先最近一次从路线库加入的路线，否则保留当前有效选择。
    private func applyDraftSelection() {
        if let lastAdded = draft.lastAddedId, draft.item(for: lastAdded) != nil {
            selectedRouteId = lastAdded
        } else if let current = selectedRouteId, draft.item(for: current) != nil {
            return
        } else if draft.items.isEmpty {
            selectedRouteId = nil
        } else {
            selectedRouteId = draft.items.first?.id
        }
    }

    /// 长按删除一条出发路线；删空后出发页回到「选择路线」空态。
    private func removeDraft(_ id: Int) {
        Haptics.tap()
        withAnimation(.easeOut(duration: 0.2)) {
            draft.remove(id: id)
            if selectedRouteId == id {
                selectedRouteId = draft.items.first?.id
            }
        }
    }

    /// 天气/路况卡下方的紧凑骑行卡。
    /// 只保留「在哪条路线、骑了多久、还剩多远」和两个动作，
    /// 不打断出发页原有信息层级，也能直接暂停或回到骑行 HUD。
    private func inPageRideCompactCard(request: ActiveRideCenter.Request, ride: RideService) -> some View {
        let paused = ride.phase == .paused
        let isFreeRide = request.route.isFreeRide
        let km = ride.distanceM / 1000
        let distanceText = km < 1
            ? "\(Int((km * 1000).rounded())) m"
            : String(format: "%.1f km", km)
        let remaining = liveRemainingMeters(request: request, ride: ride)
        let remainingText = formattedDistance(remaining)
        let destination = request.route.endName?.trimmingCharacters(in: .whitespaces) ?? request.route.name
        let statusColor = paused ? Color.orange : Theme.success

        return VStack(spacing: 12) {
            Button {
                Haptics.tap()
                rideCenter?.restore()
            } label: {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(paused ? "骑行已暂停" : "正在骑行")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(statusColor)
                            Text(RideDurationText.elapsed(seconds: ride.durationS))
                                .font(NumericType.display(11))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Text(request.route.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(paused
                             ? (isFreeRide ? "继续骑行后恢复里程与计时" : "已暂停，里程与计时已冻结")
                             : (isFreeRide ? "轨迹正在实时记录" : "前往 \(destination)"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 3) {
                        Text(isFreeRide ? "本次已骑" : "距终点")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.textTertiary)
                        Text(isFreeRide ? distanceText : remainingText)
                            .font(NumericType.display(17))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.chevron)
                        // 距离数字是右对齐的，箭头直接贴上去会挤在一起：
                        // 单独留 8pt，读起来才是「数字 → 指示可点」。
                        .padding(.leading, 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "\(paused ? "骑行已暂停" : "正在骑行")，路线 \(request.route.name)，"
                    + (isFreeRide
                       ? "本次已骑 \(distanceText)"
                       : "距 \(destination) 剩余 \(remainingText)")
            )
            .accessibilityHint("轻点回到骑行中页面")

            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    if paused {
                        ride.resume()
                    } else {
                        ride.pause()
                    }
                } label: {
                    Label(paused ? "继续骑行" : "暂停骑行", systemImage: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(Theme.background)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
                .buttonStyle(CardPressStyle(scale: 0.98))

                Button {
                    Haptics.tap()
                    rideCenter?.restore()
                } label: {
                    Label("进入骑行页", systemImage: "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(Theme.primary)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
                .buttonStyle(CardPressStyle(scale: 0.98))
            }
        }
        .padding(14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
    }

    /// 出发页内嵌骑行卡：只在出发 Tab 出现，替代此前全局悬浮条。
    /// 点按回到全屏骑行 HUD；本卡同时承担暂停后的「当前页停留」。
    private func inPageRideCard(request: ActiveRideCenter.Request, ride: RideService) -> some View {
        let paused = ride.phase == .paused
        let isFreeRide = request.route.isFreeRide
        let km = ride.distanceM / 1000
        let distanceText = km < 1
            ? "\(Int((km * 1000).rounded())) m"
            : String(format: "%.1f km", km)
        let remaining = liveRemainingMeters(request: request, ride: ride)
        let remainingText = formattedDistance(remaining)
        let routeDistanceText = formattedDistance(Double(request.route.distanceM))
        let destination = request.route.endName?.trimmingCharacters(in: .whitespaces) ?? request.route.name
        let averageKmh = ride.durationS > 0 ? (ride.distanceM / Double(ride.durationS)) * 3.6 : 0
        let averageText = averageKmh > 0.1 ? String(format: "%.1f km/h", averageKmh) : "—"
        return Button {
            Haptics.tap()
            rideCenter?.restore()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(paused ? Color.orange : Theme.success)
                        .frame(width: 7, height: 7)
                    Text(paused ? "骑行已暂停" : "正在骑行")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.86))
                    Spacer()
                    Text("轻点进入骑行页")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.52))
                }
                .padding(.horizontal, 16)
                .padding(.top, 15)

                ZStack(alignment: .bottom) {
                    Circle()
                        .fill(Color.white.opacity(0.055))
                        .frame(width: 156, height: 156)
                        .offset(y: 32)
                    inPageVehiclePhoto(urlString: request.vehicleImageUrl)
                        .frame(maxWidth: .infinity)
                        .frame(height: 108)
                        .padding(.horizontal, 32)
                        .padding(.top, 6)
                }
                .frame(height: 118)

                VStack(alignment: .leading, spacing: 7) {
                    Text(request.route.name)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Text(paused
                         ? (isFreeRide ? "已暂停，继续骑行后里程与计时恢复" : "已暂停，路线全长 \(routeDistanceText)")
                         : (isFreeRide ? "轨迹正在实时记录，不设终点" : "前往 \(destination)，路线全长 \(routeDistanceText)"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    HStack(spacing: 0) {
                        if isFreeRide {
                            inPageMetric(title: "本次已骑", value: distanceText)
                            inPageMetricDivider
                            inPageMetric(title: "骑行时长", value: RideDurationText.elapsed(seconds: ride.durationS))
                            inPageMetricDivider
                            inPageMetric(title: "平均速度", value: averageText)
                        } else {
                            inPageMetric(
                                title: "预计到\(destination)",
                                value: inPageArrivalText(route: request.route, ride: ride, remaining: remaining)
                            )
                            inPageMetricDivider
                            inPageMetric(title: "距\(destination)剩余", value: remainingText)
                            inPageMetricDivider
                            inPageMetric(title: "骑行时长", value: RideDurationText.elapsed(seconds: ride.durationS))
                        }
                    }
                    .padding(.top, 7)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [Theme.darkBackground, Color(red: 0.12, green: 0.13, blue: 0.15)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            }
        }
        .buttonStyle(CardPressStyle(scale: 0.99))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            isFreeRide
                ? "\(paused ? "骑行已暂停" : "正在自由骑行")，已骑 \(distanceText)，"
                    + "骑行时长 \(RideDurationText.spoken(seconds: ride.durationS))，平均速度 \(averageText)"
                : "\(paused ? "骑行已暂停" : "正在骑行")，路线 \(request.route.name)，前往 \(destination)，"
                    + "距 \(destination) 剩余 \(remainingText)，路线全长 \(routeDistanceText)，已骑 \(distanceText)，"
                    + "骑行时长 \(RideDurationText.spoken(seconds: ride.durationS))"
        )
        .accessibilityHint("轻点回到骑行中页面")
    }

    /// 骑行中出发页的实时数据。骑行卡负责「是谁、到哪、多久」，
    /// 这里补充速度、爬升和打卡进度，让收起 HUD 后仍然是一页可用的骑行看板。
    private func inPageRideDetails(request: ActiveRideCenter.Request, ride: RideService) -> some View {
        let isFreeRide = request.route.isFreeRide
        let averageKmh = ride.durationS > 0 ? (ride.distanceM / Double(ride.durationS)) * 3.6 : 0
        let completedCheckpoints = request.checkpoints.filter { ride.checkedCheckpointIds.contains($0.id) }.count
        let fourthTitle = isFreeRide ? "平均速度" : "打卡进度"
        let fourthValue = isFreeRide
            ? (averageKmh > 0.1 ? String(format: "%.1f", averageKmh) : "—")
            : "\(completedCheckpoints) / \(request.checkpoints.count)"
        let fourthUnit = isFreeRide ? "km/h" : "个"

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                Text("实时数据")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(ride.phase == .paused ? "已暂停，计时冻结" : "每秒更新")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ride.phase == .paused ? Color.orange : Theme.textTertiary)
            }

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                inPageRideStat(
                    title: "当前速度",
                    value: String(format: "%.0f", ride.speedKmh),
                    unit: "km/h",
                    icon: "speedometer"
                )
                inPageRideStat(
                    title: "最高速度",
                    value: String(format: "%.0f", ride.maxSpeedKmh),
                    unit: "km/h",
                    icon: "arrow.up.right"
                )
                inPageRideStat(
                    title: "累计爬升",
                    value: "\(Int(ride.elevationGainM.rounded()))",
                    unit: "m",
                    icon: "chart.line.uptrend.xyaxis"
                )
                inPageRideStat(
                    title: fourthTitle,
                    value: fourthValue,
                    unit: fourthUnit,
                    icon: isFreeRide ? "timer" : "mappin.and.ellipse"
                )
            }
        }
    }

    private func inPageRideStat(title: String, value: String, unit: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 4)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(NumericType.display(22))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(unit)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(Theme.cardStroke.opacity(0.8), lineWidth: 1)
        }
    }

    /// 收起 HUD 后仍可直接暂停 / 继续，不必先回到骑行页。
    private func inPageRideActions(ride: RideService) -> some View {
        let paused = ride.phase == .paused
        return HStack(spacing: 10) {
            Button {
                Haptics.tap()
                if paused {
                    ride.resume()
                } else {
                    ride.pause()
                }
            } label: {
                Label(paused ? "继续骑行" : "暂停骑行", systemImage: paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .stroke(Theme.cardStroke, lineWidth: 1)
                    }
            }
            .buttonStyle(CardPressStyle(scale: 0.98))

            Button {
                Haptics.tap()
                rideCenter?.restore()
            } label: {
                Label("进入骑行页", systemImage: "arrow.up.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.primary)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(CardPressStyle(scale: 0.98))
        }
    }

    private var inPageRideFootnote: some View {
        HStack(spacing: 6) {
            Image(systemName: "location.fill")
                .font(.system(size: 9, weight: .semibold))
            Text("切换到其他页面不会中断记录，回到出发页即可继续查看")
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(Theme.textTertiary)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 24)
    }

    private func inPageMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(value)
                .font(NumericType.display(15))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 出发页内嵌卡沿用骑行页的估算口径：有足够实测样本按真实均速，否则按摩托车巡航速度。
    private func inPageArrivalText(route: Route, ride: RideService, remaining: Double) -> String {
        guard remaining > 1 else { return "已到达" }
        let secondsLeft = RideETAModel.remainingSeconds(
            remainingMeters: remaining,
            riddenMeters: ride.distanceM,
            rideSeconds: ride.durationS,
            route: route
        )
        guard secondsLeft > 0 else { return "已到达" }
        let arrival = Date().addingTimeInterval(secondsLeft)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: Date()),
            to: calendar.startOfDay(for: arrival)
        ).day ?? 0
        let time = formatter.string(from: arrival)
        switch days {
        case 0: return time
        case 1: return "次日 \(time)"
        default: return "\(days) 天后 \(time)"
        }
    }

    // MARK: - 实时剩余距离

    /// 定位每变化约 100m 才重算一次；路线、接驳目标或「已到起点」状态变化时立即重算。
    private func liveDistanceKey(request: ActiveRideCenter.Request, ride: RideService) -> String {
        if request.route.isFreeRide { return "free-\(request.route.id)" }
        let target: String
        switch request.connectorTarget {
        case .start: target = "start"
        case .end: target = "end"
        case nil: target = "route"
        }
        let reached = connectorStartReachedRouteId == request.route.id ? "1" : "0"
        guard let lat = ride.lastLat, let lng = ride.lastLng else {
            return "\(request.route.id)-\(target)-\(reached)-no-gps"
        }
        let latKey = Int((lat / 0.001).rounded())
        let lngKey = Int((lng / 0.001).rounded())
        return "\(request.route.id)-\(target)-\(reached)-\(latKey)-\(lngKey)"
    }

    /// 卡片主数值：当前位置到终点的全程剩余。接驳去起点时会把「到起点」的一段算进去。
    private func liveRemainingMeters(request: ActiveRideCenter.Request, ride: RideService) -> Double {
        guard !request.route.isFreeRide else { return 0 }
        let key = liveDistanceKey(request: request, ride: ride)
        if let currentToDestinationM, currentToDestinationKey == key {
            return currentToDestinationM
        }
        return fallbackRemainingMeters(request: request, ride: ride)
    }

    private func formattedDistance(_ meters: Double) -> String {
        guard meters.isFinite, meters > 0 else { return "0 m" }
        if meters < 1000 {
            return "\(Int(meters.rounded())) m"
        }
        return String(format: "%.1f km", meters / 1000)
    }

    /// 算路结果返回前的即时估算：沿路线折线把当前位置映射到进度，
    /// 接驳去起点时额外加上当前位置到起点的直线距离。
    private func fallbackRemainingMeters(request: ActiveRideCenter.Request, ride: RideService) -> Double {
        let routeMeters = Double(max(request.route.distanceM, 0))
        guard let lat = ride.lastLat, let lng = ride.lastLng else { return routeMeters }
        let here = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        let points = routePathCoordinates(request.checkpoints)

        if request.connectorTarget == .start,
           connectorStartReachedRouteId != request.route.id,
           let start = points.first {
            let toStart = straightLineMeters(here, start)
            if toStart > 200 { return toStart + routeMeters }
        }
        if request.connectorTarget == .end, let end = points.last {
            return straightLineMeters(here, end)
        }
        return routeRemainingAlongPath(here, points: points, routeMeters: routeMeters)
    }

    private func routePathCoordinates(_ checkpoints: [Checkpoint]) -> [CLLocationCoordinate2D] {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { $0.wgsCoordinate }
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
        // 偏离路线超过 3km 时最近点没有参考价值，宁可回退到路线全长。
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

    private func roadDistanceMeters(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> Double? {
        let mapOrigin = GeoCoordinate.wgs84ToGCJ02(origin)
        let mapDestination = GeoCoordinate.wgs84ToGCJ02(destination)
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: mapOrigin))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: mapDestination))
        request.transportType = .automobile
        do {
            let response = try await MKDirections(request: request).calculate()
            return response.routes
                .min(by: { $0.expectedTravelTime < $1.expectedTravelTime })?
                .distance
        } catch {
            return nil
        }
    }

    /// 实时算路：接驳起点时 = 到起点 + 路线全长；其余情况 = 当前位置到终点。
    @MainActor
    private func refreshCurrentToDestination(request: ActiveRideCenter.Request, ride: RideService) async {
        guard !request.route.isFreeRide else {
            currentToDestinationM = nil
            currentToDestinationKey = nil
            return
        }
        guard let lat = ride.lastLat, let lng = ride.lastLng else { return }
        let here = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        let points = routePathCoordinates(request.checkpoints)
        let routeMeters = Double(max(request.route.distanceM, 0))
        let reachedBefore = connectorStartReachedRouteId
        let sampleKey = liveDistanceKey(request: request, ride: ride)
        var total: Double?

        if request.connectorTarget == .start,
           connectorStartReachedRouteId != request.route.id,
           let start = points.first {
            let toStart = straightLineMeters(here, start)
            if toStart <= 200 {
                connectorStartReachedRouteId = request.route.id
            } else {
                let road = await roadDistanceMeters(from: here, to: start)
                total = (road ?? toStart) + routeMeters
            }
        }

        if total == nil {
            switch request.connectorTarget {
            case .end:
                if let end = points.last {
                    total = await roadDistanceMeters(from: here, to: end) ?? straightLineMeters(here, end)
                }
            case .start, nil:
                total = fallbackRemainingMeters(request: request, ride: ride)
            }
        }

        guard !Task.isCancelled,
              connectorStartReachedRouteId == reachedBefore,
              liveDistanceKey(request: request, ride: ride) == sampleKey,
              let total else { return }
        currentToDestinationM = max(0, total)
        currentToDestinationKey = sampleKey
    }

    private var inPageMetricDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(width: 1, height: 26)
            .padding(.horizontal, 10)
    }

    @ViewBuilder
    private func inPageVehiclePhoto(urlString: String?) -> some View {
        let url = urlString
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

    /// 默认车辆(与路线详情页一致)
    private func loadDefaultVehicle() async {
        vehicleLoadFailed = false
        if let sample = DepartPreviewData.vehicle {
            defaultVehicle = sample
            hasVehicle = true
            return
        }
        guard let uid = auth.user?.id else {
            hasVehicle = false
            return
        }
        struct VehicleNames: Decodable {
            let id: UUID
            let nickname: String?
            let modelId: Int
            let model: NameRow?
            let brand: NameRow?
            struct NameRow: Decodable {
                let name: String
                let nameEn: String?
                let imageUrl: String?
                enum CodingKeys: String, CodingKey {
                    case name
                    case nameEn = "name_en"
                    case imageUrl = "image_url"
                }
            }
            enum CodingKeys: String, CodingKey {
                case id, nickname
                case model = "models"
                case brand = "brands"
                case modelId = "model_id"
            }
        }
        do {
            let vehicles: [VehicleNames] = try await auth.client
                .from("vehicles")
                .select("id, nickname, model_id, models(name, image_url), brands(name, name_en)")
                .eq("user_id", value: uid)
                .order("is_default", ascending: false)
                .order("created_at", ascending: false)
                .execute()
                .value
            guard let first = vehicles.first else {
                hasVehicle = false
                defaultVehicle = nil
                return
            }
            let name = VehicleDisplayName.make(
                brandName: first.brand?.name,
                brandNameEn: first.brand?.nameEn,
                rawModelName: first.model?.name,
                nickname: first.nickname
            )
            // 序号口径与「我的车辆」列表一致：同一 modelId 的车辆按同样排序取位置
            let sameModel = vehicles.filter { $0.modelId == first.modelId }
            let ordinal: Int? = sameModel.count > 1
                ? sameModel.firstIndex(where: { $0.id == first.id }).map { $0 + 1 }
                : nil
            defaultVehicle = (first.id, name, ordinal, first.model?.imageUrl)
            hasVehicle = true
        } catch {
            hasVehicle = false
            defaultVehicle = nil
            vehicleLoadFailed = true
        }
    }
}

/// 调试样本(-departsample)：无账号也能复检多路线分页。
private enum DepartPreviewData {
    static var isActive: Bool {
        LaunchArguments.all.contains("-departsample")
    }

    static var vehicle: (id: UUID, name: String, ordinal: Int?, imageUrl: String?)? {
        guard isActive else { return nil }
        return (
            UUID(uuidString: "00000000-0000-0000-0000-000000010701")!,
            "春风 450NK",
            nil,
            nil
        )
    }

    static let routes: [Route] = [
        Route(
            id: 9001, name: "洱海环湖", startName: "才村码头", endName: "双廊观景台",
            distanceM: 8_240, elevationM: 120, durationMin: 60,
            mapUrl: nil, coverImageUrl: nil, province: "云南", city: "大理"
        ),
        Route(
            id: 9002, name: "环滇池绿道", startName: "海埂公园", endName: "捞鱼河湿地",
            distanceM: 32_000, elevationM: 60, durationMin: 150,
            mapUrl: nil, coverImageUrl: nil, province: "云南", city: "昆明"
        ),
        Route(
            id: 9003, name: "西山盘山线", startName: "高峣", endName: "龙门",
            distanceM: 12_600, elevationM: 480, durationMin: 90,
            mapUrl: nil, coverImageUrl: nil, province: "云南", city: "昆明"
        )
    ]

    static let checkpointsByRoute: [Int: [Checkpoint]] = [
        9001: [
            Checkpoint(id: 9101, routeId: 9001, name: "才村码头", seq: 1,
                       lat: 25.7060, lng: 100.1580, radiusM: 120),
            Checkpoint(id: 9102, routeId: 9001, name: "喜洲古镇", seq: 2,
                       lat: 25.7660, lng: 100.1430, radiusM: 120),
            Checkpoint(id: 9103, routeId: 9001, name: "双廊观景台", seq: 3,
                       lat: 25.8520, lng: 100.1610, radiusM: 120)
        ],
        9002: [
            Checkpoint(id: 9201, routeId: 9002, name: "海埂公园", seq: 1,
                       lat: 24.9680, lng: 102.6640, radiusM: 120),
            Checkpoint(id: 9202, routeId: 9002, name: "捞鱼河湿地", seq: 2,
                       lat: 24.8730, lng: 102.8040, radiusM: 120)
        ],
        9003: [
            Checkpoint(id: 9301, routeId: 9003, name: "高峣", seq: 1,
                       lat: 24.9470, lng: 102.6310, radiusM: 120),
            Checkpoint(id: 9302, routeId: 9003, name: "龙门", seq: 2,
                       lat: 24.9560, lng: 102.6020, radiusM: 120)
        ]
    ]
}

/// 出发页车辆行缩略图：复用车型真图（透明抠图）缓存，没有图时不留空位。
private struct DepartVehicleThumb: View {
    let urlString: String?

    private var url: URL? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return URL(string: raw)
    }

    var body: some View {
        if let url {
            Group {
                if let image = ModelPhotoLoader.shared.cached(url) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Color.clear
                }
            }
            .frame(width: 64, height: 48)
            .task(id: url) { _ = await ModelPhotoLoader.shared.image(for: url) }
        }
    }
}

/// 出发页滚动内容高度：只测卡片内容，不含底部行动区，避免按钮进出内容流时来回抖动。
private struct DepartScrollContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
