import SwiftUI
import UIKit
import CoreLocation
import os

struct RootView: View {
    @Environment(AuthManager.self) private var auth
    @State private var showSplash = true
    /// 根视图是外观的唯一真源：preferredColorScheme 只有最外层生效,
    /// 子页面(骑行 HUD 等)通过 ScreenAppearance.shared 请求,不能各自声明。
    /// 用单例而不是 environment:全屏 cover 的环境传递并不总是可靠。
    private var screenAppearance: ScreenAppearance { .shared }

    /// 调试启动页：`-routes` 进路线 Tab,`-depart` 进出发 Tab,`-profile` 进个人中心 Tab,默认首页
    private static var debugInitialTab: Int {
        let args = LaunchArguments.all
        if args.contains("-depart") { return 2 }
        if args.contains("-routes") { return 1 }
        if args.contains("-team") { return 3 }
        if args.contains("-profile") { return 4 }
        return 0
    }

    var body: some View {
        rootContent
            .preferredColorScheme(screenAppearance.colorScheme)
    }

    @ViewBuilder
    private var rootContent: some View {
        if LaunchArguments.all.contains("-signup") {
            EmailSignupView()
        } else if LaunchArguments.all.contains("-codelogin") {
            EmailSignupView(codeLoginMode: true)
        } else if LaunchArguments.all.contains("-passwordlogin") {
            PasswordLoginView()
        } else if LaunchArguments.all.contains("-forgot") {
            ForgotPasswordView()
        } else if LaunchArguments.all.contains("-loginsuccess") {
            LoginSuccessView(onEnter: {})
        } else if LaunchArguments.all.contains("-login") {
            AuthView()
        } else if LaunchArguments.all.contains("-components") {
            ComponentGalleryView()
        } else if LaunchArguments.all.contains("-gallery") {
            DesignGalleryView()
        } else if LaunchArguments.all.contains("-summary") {
            DebugRideSummaryLoader()
        } else if LaunchArguments.all.contains("-sharecard") {
            DebugRideShareCardLoader()
        } else if LaunchArguments.all.contains("-badgeearned") {
            DebugBadgeEarnedLoader()
        } else if LaunchArguments.all.contains("-badgedetail") {
            DebugBadgeDetailLoader(earned: !LaunchArguments.all.contains("-badgelocked"))
                .environment(NavChoiceCenter())
        } else if LaunchArguments.all.contains("-badgesharepreview") {
            DebugBadgeSharePreview()
        } else if LaunchArguments.all.contains("-riderecovery")
                    || LaunchArguments.all.contains("-riderecoveryended") {
            DebugRideRecoveryLoader(
                ended: LaunchArguments.all.contains("-riderecoveryended")
            )
        } else if LaunchArguments.all.contains("-freeride") {
            // 设计自查入口：自由骑行 HUD（不设终点、只记轨迹与里程）
            DebugRideLoader(freeRide: true)
        } else if LaunchArguments.all.contains("-riding") {
            DebugRideLoader()
        } else if LaunchArguments.all.contains("-arrival") {
            DebugRideLoader(arrival: true)
        } else if LaunchArguments.all.contains("-sosaccident")
                    || LaunchArguments.all.contains("-sosaccidentfailed")
                    || LaunchArguments.all.contains("-sosaccidentnolocation")
                    || LaunchArguments.all.contains("-sosaccidentreceipt")
                    || LaunchArguments.all.contains("-sosaccidentsubmitting") {
            // 事故记录页直接入口：位置默认取路线首个打卡点，
            // 加 -sosaccidentnolocation 复检无定位态。
            DebugRideLoader(accident: true)
        } else if LaunchArguments.all.contains("-sos") {
            // 安全救援页直接入口：位置默认取该路线首个打卡点，
            // 加 -sosnolocation 复检无定位态。
            DebugRideLoader(safety: true)
        } else if LaunchArguments.all.contains("-mapswitch") {
            DebugRideLoader(mapOnly: true)
        } else if LaunchArguments.all.contains("-navchoice") {
            DebugNavChoiceLoader()
        } else if LaunchArguments.all.contains("-dialogdemo") {
            DebugDialogLoader()
        } else if LaunchArguments.all.contains("-routedetailpicker") {
            DebugRouteDetailLoader(pickDestinationMode: true)
        } else if LaunchArguments.all.contains("-routedetail") {
            DebugRouteDetailLoader()
        } else if LaunchArguments.all.contains("-destinationpicker") {
            // 路线详情要读 NavChoiceCenter：调试入口没注入会在点开任一条路线时直接崩溃
            NavigationStack { RoutesView(onClose: {}) }
                .environment(NavChoiceCenter())
        } else if LaunchArguments.all.contains("-riders") {
            DebugRouteDetailLoader(ridersOnly: true)
        } else if LaunchArguments.all.contains("-departinfo") {
            DebugDepartInfoLoader()
        } else if LaunchArguments.all.contains("-records") {
            NavigationStack { RecordsView() }
        } else if LaunchArguments.all.contains("-favorites") {
            // 收藏列表点进路线详情要读 NavChoiceCenter，调试入口必须与路线页同样注入
            NavigationStack { FavoriteRoutesView() }
                .environment(NavChoiceCenter())
        } else if LaunchArguments.all.contains("-profilepage") {
            // 调试：「我的」单页复检(不带 Tab 栏)。-profile 仍按 Tab 4 启动
            NavigationStack { ProfileView() }
        } else if LaunchArguments.all.contains("-riderprofile") {
            // 调试：匿名骑友主页视觉复检
            NavigationStack { RiderProfileView(profile: RiderDirectory.profile(seed: 20_241_203)) }
        } else if LaunchArguments.all.contains("-settings") {
            NavigationStack { SettingsView() }
        } else if LaunchArguments.all.contains("-vehicleswitch") {
            NavigationStack { VehicleSwitchView() }
        } else if LaunchArguments.all.contains("-vehicles") {
            NavigationStack { MyVehiclesView() }
        } else if LaunchArguments.all.contains("-badges") {
            NavigationStack { BadgesView(initialBadgeId: LaunchArguments.all.contains("-badgedeeplink") ? 1 : nil) }
                .environment(NavChoiceCenter())
        } else if LaunchArguments.all.contains("-recorddetail") {
            DebugRecordDetailLoader()
        } else if LaunchArguments.all.contains("-recorddetailsample") {
            DebugRecordDetailSampleLoader()
        } else if LaunchArguments.all.contains("-garagesample") {
            DebugGarageHomeLoader()
        } else if LaunchArguments.all.contains("-departsample") {
            DebugDepartSampleLoader()
        } else if LaunchArguments.all.contains("-notifications") {
            NavigationStack { NotificationsView() }
        } else if LaunchArguments.all.contains("-agreement-user") {
            NavigationStack { AgreementView(kind: .userAgreement) }
        } else if LaunchArguments.all.contains("-agreement-intro") {
            NavigationStack { AgreementView(kind: .privacyIntro) }
        } else if LaunchArguments.all.contains("-agreement") {
            NavigationStack { AgreementView(kind: .privacyPolicy) }
        } else if LaunchArguments.all.contains("-emailbind")
                    || LaunchArguments.all.contains("-emailbindsuccess")
                    || LaunchArguments.all.contains("-emailbindrebind") {
            NavigationStack { EmailBindView() }
        } else if LaunchArguments.all.contains("-networkerror") {
            // 四种错误体验证入口：默认断网，另加 -networkerror-server / -auth / -timeout
            let args = LaunchArguments.all
            let sample = args.contains("-networkerror-server") ? "操作未完成，请稍后重试"
                : args.contains("-networkerror-auth") ? "当前操作没有权限，请重新登录后再试"
                : args.contains("-networkerror-timeout") ? "请求超时，请稍后重试"
                : "网络连接不可用，请检查网络后重试"
            NetworkErrorView(message: sample) {}
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white)
        } else if LaunchArguments.all.contains("-about") || LaunchArguments.all.contains("-feedback") {
            NavigationStack { AboutFeedbackView() }
        } else if LaunchArguments.all.contains("-addvehicle") {
            DebugGarageFlowLoader(mode: .addVehicle)
        } else if LaunchArguments.all.contains("-picker") {
            DebugGarageFlowLoader(mode: .picker)
        } else if LaunchArguments.all.contains("-pickermodels") {
            DebugGarageFlowLoader(mode: .modelPicker)
        } else if LaunchArguments.all.contains("-addvehicleselected") {
            DebugGarageFlowLoader(mode: .addVehicleSelected)
        } else {
            ZStack {
                // 正式内容(登录/主界面)铺底，开屏动画在其上层播放后淡出
                content

                if showSplash {
                    SplashView {
                        showSplash = false
                    }
                    .transition(.opacity)
                    .zIndex(10)
                }
            }
            .tint(Theme.primary)
            .animation(.easeInOut(duration: 0.28), value: auth.state)
            .animation(.easeInOut(duration: 0.28), value: auth.pendingLoginSuccess)
        }
    }

    /// 登录/主界面内容(与开屏动画同层，位于其下层)
    private var content: some View {
        ZStack {
            switch auth.state {
            case .loading:
                VStack(spacing: 12) {
                    Image("BrandMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 42)
                    ProgressView()
                    Text("正在进入 WellWay…")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .transition(.opacity)
            case .signedOut:
                AuthView()
                    .transition(.opacity)
            case .signedIn:
                if auth.pendingLoginSuccess {
                    LoginSuccessView(onEnter: {
                        auth.enterMain()
                    })
                    .transition(.opacity)
                } else {
                    MainTabView(initialTab: Self.debugInitialTab)
                        .transition(.opacity)
                }
            }
        }
    }
}

/// 调试入口（-navchoice）：直接打开导航方式弹层，用于设计自查与截图
struct DebugNavChoiceLoader: View {
    @State private var isPresented = true
    @State private var center = NavChoiceCenter()

    private static var isFarDemo: Bool {
        LaunchArguments.all.contains("-navchoice-far")
    }
    private static var confirmDemo: Bool {
        LaunchArguments.all.contains("-navchoice-confirm")
    }
    private static var locationErrorDemo: Bool {
        LaunchArguments.all.contains("-navchoice-locationerror")
    }

    private let route = Route(
        id: 0,
        name: "四惠桥通勤线",
        startName: "四惠桥",
        endName: "国贸",
        distanceM: 12_600,
        elevationM: 120,
        durationMin: 45,
        mapUrl: nil,
        coverImageUrl: nil,
        province: "北京",
        city: "北京"
    )

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            if isPresented {
                NavChoiceSheet(
                    isPresented: $isPresented,
                    route: route,
                    startLat: 39.9087,
                    startLng: 116.3975,
                    endLat: 39.9097,
                    endLng: 116.4575,
                    currentLat: Self.locationErrorDemo ? nil : (Self.isFarDemo ? 39.9330 : 39.9088),
                    currentLng: Self.locationErrorDemo ? nil : (Self.isFarDemo ? 116.4200 : 116.3976),
                    center: center,
                    autoConfirmGoToStart: Self.confirmDemo,
                    autoLocationError: Self.locationErrorDemo,
                    onWellway: { _ in }
                )
            }
        }
    }
}

/// 调试入口（-dialogdemo）：检查全局弹窗样式
struct DebugDialogLoader: View {
    @State private var multi = !LaunchArguments.all.contains("-dialogprompt")
    @State private var single = false
    @State private var destructive = false
    @State private var promptOpen = LaunchArguments.all.contains("-dialogprompt")
    @State private var promptText = "我的 CB400F"

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            Text("弹窗样式")
                .font(.system(size: 20, weight: .bold))
        }
        .wellwayDialog(
            isPresented: $multi,
            title: "你不在起点附近",
            message: "距路线起点约 3.3 km。可以先导航到起点，也可以直接前往终点。",
            buttons: [
                WellwayDialogButton(title: "导航到该路线起点", role: .primary) {},
                WellwayDialogButton(title: "导航到该路线终点", role: .plain) {}
            ]
        )
        .wellwayDialog(
            isPresented: $single,
            title: "已保存",
            message: "车辆信息已更新。",
            buttons: [WellwayDialogButton(title: "知道了", role: .primary) {}]
        )
        .wellwayPrompt(
            isPresented: $promptOpen,
            title: "重命名车辆",
            placeholder: "车辆名称",
            text: $promptText
        ) {}
        .wellwayDialog(
            isPresented: $destructive,
            title: "删除这辆车？",
            message: "将从车库移除这辆车，骑行记录会保留。",
            buttons: [
                WellwayDialogButton(title: "删除车辆", role: .destructive) {},
                WellwayDialogButton(title: "取消", role: .plain) {}
            ]
        )
    }
}

/// 主 Tab 栏(Figma「Tab Bar」292:36):首页 / 路线 / 出发 / 对向 / 个人中心(仅图标)
struct MainTabView: View {
    var initialTab: Int = 0
    @Environment(AuthManager.self) private var auth
    @State private var selectedTab = 0
    /// 跨 Tab 跳转时用来把各 Tab 的导航栈收回根页面：
    /// 只切 selectedTab 不会弹掉「车库 → 记录」「我的 → 设置」这类已经推开的页面，
    /// 用户会看到新 Tab 里还压着一层旧页面。
    @State private var stackEpoch = 0
    /// 导航方式选择覆盖层状态(挂载在 Tab 层之上，盖住 Tab 栏)
    @State private var navChoice = NavChoiceCenter()
    /// 骑行会话挂在 Tab 层：HUD 收起后仍继续记录，并允许用户切到任意 Tab。
    @State private var rideCenter = ActiveRideCenter()
    /// 全局轻提示：骑行结束后确认记录去向，2.8 秒自动消失
    @State private var toastText: String?
    /// 提示前的图标：成功是勾，失败提示必须是警示，不能给错误配一个对勾
    @State private var toastIcon: String? = "checkmark"
    @State private var toastWork: DispatchWorkItem?
    /// 冷启动发现有未收尾的骑行：先展示恢复页，不能直接把它标成 abandoned。
    /// 用会话本身驱动唯一的 cover，避免 isPresented 先翻转时内容还是空的，
    /// 也避免同一层挂两个 fullScreenCover 导致「继续记录」弹出纯白页。
    @State private var recoverySession: ActiveRideSession?

    private static let recoveryLogger = Logger(subsystem: "com.wellway.app", category: "RideRecovery")

    /// Tab 栏黑白配色(设计稿：未选中 #9A9A9A / 选中黑色，白底，不用系统蓝)
    init(initialTab: Int = 0) {
        self.initialTab = initialTab
        _selectedTab = State(initialValue: initialTab)
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .white
        let normal = UIColor(Theme.listGray)
        for layout in [appearance.stackedLayoutAppearance,
                       appearance.inlineLayoutAppearance,
                       appearance.compactInlineLayoutAppearance] {
            layout.normal.iconColor = normal
            layout.selected.iconColor = .black
            layout.normal.titleTextAttributes = [.foregroundColor: normal]
            layout.selected.titleTextAttributes = [.foregroundColor: UIColor.black]
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                GarageView()
            }
            .id(stackEpoch)
            .tabItem { tabItem(TabIcons.home, "车库") }
            .tag(0)
            NavigationStack {
                RoutesView()
            }
            .id(stackEpoch)
            .tabItem { tabItem(TabIcons.compass, "路线") }
            .tag(1)
            NavigationStack {
                DepartView()
            }
            .id(stackEpoch)
            .tabItem { tabItemBrandMark }
            .tag(2)
            NavigationStack {
                TeamRidersView(title: "对向", showsBack: false)
            }
            .id(stackEpoch)
            .tabItem { tabItem(TabIcons.team, "对向") }
                .tag(3)
            NavigationStack {
                ProfileView()
            }
            .id(stackEpoch)
            .tabItem { tabItem(TabIcons.person, "我的") }
                .tag(4)
        }
        .onReceive(NotificationCenter.default.publisher(for: .switchToDepartTab)) { _ in
            // P房「选择目的地」添加路线后需先收起全屏 cover 再切 Tab:
            // 同帧切换会与 cover 收起动画冲突导致停留在车库，延迟等动画完成
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) {
                stackEpoch += 1
                selectedTab = 2
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .switchToRoutesTab)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                stackEpoch += 1
                selectedTab = 1
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rideDidFinish)) { note in
            showToast((note.object as? String) ?? "骑行记录已保存")
        }
        .onReceive(NotificationCenter.default.publisher(for: .showToast)) { note in
            guard let message = note.object as? ToastMessage, !message.text.isEmpty else { return }
            showToast(message.text, icon: message.icon)
        }
        .environment(navChoice)
        .environment(rideCenter)
        .fullScreenCover(isPresented: $rideCenter.isPresented) {
            if let request = rideCenter.request {
                RidingView(
                    route: request.route,
                    checkpoints: request.checkpoints,
                    vehicleId: request.vehicleId,
                    vehicleName: request.vehicleName,
                    vehicleImageUrl: request.vehicleImageUrl,
                    resumeSession: request.resumeSession,
                    center: rideCenter,
                    connectorTarget: request.connectorTarget,
                    pendingExternalMap: request.externalMap
                )
            }
        }
        // 车库首页已改为白底，全部 Tab 统一浅色 Tab 栏
        .onAppear {
            applyTabBarStyle(dark: false)
            if LaunchArguments.all.contains("-departlate") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { selectedTab = 2 }
            }
            // 调试：-tabride 直接开一条自由骑行，复检「收起 HUD → 切 Tab → 悬浮条恢复」。
            if LaunchArguments.all.contains("-tabride") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    rideCenter.begin(
                        route: .freeRide,
                        checkpoints: [],
                        vehicleId: nil,
                        vehicleName: nil
                    )
                }
            }
            // 调试：-departdraftdemo 完整模拟「路线详情 → 添加到出发页」：
            // 取 id 最大的一条路线写入草稿，再走正式通知链路切 Tab，
            // 用于确认出发页真的选中了这条路线，而不是默认第一条。
            if LaunchArguments.all.contains("-departdraftdemo") {
                Task {
                    do {
                        let routes: [Route] = try await auth.client
                            .from("routes")
                            .select("id, name, start_name, end_name, distance_m, elevation_m, duration_min, map_url, cover_image_url, province, city")
                            .eq("is_active", value: true)
                            .order("id")
                            .execute()
                            .value
                        guard let route = routes.last else { return }
                        let cps: [Checkpoint] = (try? await auth.client
                            .from("checkpoints")
                            .select("id, route_id, name, seq, lat, lng, radius_m")
                            .eq("route_id", value: route.id)
                            .order("seq")
                            .execute()
                            .value) ?? []
                        DepartDraft.shared.add(route: route, checkpoints: cps)
                        NotificationCenter.default.post(name: .departDraftUpdated, object: nil)
                        NotificationCenter.default.post(name: .destinationPickerDone, object: nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            NotificationCenter.default.post(name: .switchToDepartTab, object: nil)
                        }
                    } catch {}
                }
            }
            // 调试：-toastdemo 走通知通道预览轻提示(和刷新失败共用同一条链路)
            if LaunchArguments.all.contains("-toastdemo") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    NotificationCenter.default.post(
                        name: .showToast,
                        object: ToastMessage(text: "网络异常，车辆信息未更新", icon: "exclamationmark.triangle.fill")
                    )
                }
            }
        }
        .task {
            guard let userId = auth.user?.id else { return }
            // 有本机快照时说明进程被杀前骑行仍在进行：让用户决定继续还是收尾。
            // 只有完全没有快照的遗留 riding 记录才按「未完成」收尾，
            // 否则会把一次真实骑行静默改成未完成，轨迹也一起丢掉。
            if let session = ActiveRideSessionStore.load() {
                if session.userId == userId {
                    recoverySession = session
                    return
                }
                Self.recoveryLogger.error("Snapshot belongs to another user; ignoring")
            }
            await InterruptedRideRecovery.abandonInterruptedRides(client: auth.client, userId: userId)
        }
        .fullScreenCover(item: $recoverySession) { session in
            RideRecoveryFlow(session: session) {
                recoverySession = nil
            }
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
        .overlay {
            if navChoice.isPresented, let route = navChoice.route {
                NavChoiceSheet(
                    isPresented: $navChoice.isPresented,
                    route: route,
                    startLat: navChoice.startLat,
                    startLng: navChoice.startLng,
                    endLat: navChoice.endLat,
                    endLng: navChoice.endLng,
                    currentLat: navChoice.currentLat,
                    currentLng: navChoice.currentLng,
                    isLocating: navChoice.isLocating,
                    center: navChoice,
                    locationTask: navChoice.locationTask,
                    onRetryLocation: {
                        Task { await navChoice.fetchCurrentLocation() }
                    }
                ) { target in
                    navChoice.onWellway?(target)
                }
                .zIndex(50)
            }
        }
        .overlay(alignment: .bottom) {
            if let toastText {
                WellwaySnackbar(text: toastText, icon: toastIcon)
                // 让开底部悬浮 Tab 胶囊，同时和主按钮留出呼吸距离。
                .padding(.horizontal, 16)
                .padding(.bottom, 156)
                .transition(.asymmetric(
                    insertion: .opacity
                        .combined(with: .move(edge: .bottom))
                        .animation(Motion.snackbar),
                    removal: .opacity.animation(Motion.snackbar)
                ))
                .allowsHitTesting(false)
                .zIndex(60)
            }
        }
    }

    /// 全局轻提示：同一时刻只保留最新一条
    private func showToast(_ text: String, icon: String? = "checkmark") {
        toastWork?.cancel()
        toastText = text
        toastIcon = icon

        // Uber Base：1 行 3s、2 行 5s、3 行 7s。用实际排版行数而不是字数，
        // 中英文混排、长句换行时长度才准。
        let width = max(160, UIScreen.main.bounds.width - 32 - 32 - 30)
        let font = UIFont.systemFont(ofSize: 13, weight: .medium)
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        let lines = max(1, Int(ceil(rect.height / font.lineHeight)))
        let seconds: Double = lines <= 1 ? 3 : (lines == 2 ? 5 : 7)

        let work = DispatchWorkItem {
            withAnimation(Motion.instant) { toastText = nil }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// 首页为深色页面，其余页面为浅色：Tab 栏配色跟随当前 Tab
    private func applyTabBarStyle(dark: Bool) {
        let bg = dark
            ? UIColor(red: 0.04, green: 0.04, blue: 0.04, alpha: 1)
            : UIColor.white
        let normal = dark
            ? UIColor(white: 1.0, alpha: 0.45)
            : UIColor(Theme.listGray)
        let selected = dark ? UIColor.white : UIColor.black
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = bg
        // iOS 26 的悬浮 Tab 栏使用系统玻璃材质，appearance 背景色不会进入该图层。
        appearance.backgroundEffect = nil
        appearance.shadowColor = dark ? .clear : UIColor(white: 0, alpha: 0.12)
        for layout in [appearance.stackedLayoutAppearance,
                       appearance.inlineLayoutAppearance,
                       appearance.compactInlineLayoutAppearance] {
            layout.normal.iconColor = normal
            layout.normal.titleTextAttributes = [.foregroundColor: normal]
            layout.selected.iconColor = selected
            layout.selected.titleTextAttributes = [.foregroundColor: selected]
        }
        // 注意：不要设置 isTranslucent = false。iOS 26 上强制设为不透明会让 Tab 栏高度
        // 被重复计入底部安全区，各 Tab 内容底部多出整整一条 Tab 栏的空白（出发页
        // 「开始骑行」按钮会被挤出可见区域）。
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController,
              let tabBar = Self.findTabBar(in: root)?.tabBar else { return }
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
        tabBar.setNeedsLayout()
    }

    private static func findTabBar(in vc: UIViewController) -> UITabBarController? {
        if let tab = vc as? UITabBarController { return tab }
        for child in vc.children {
            if let tab = findTabBar(in: child) { return tab }
        }
        if let presented = vc.presentedViewController {
            return findTabBar(in: presented)
        }
        return nil
    }

    /// 设计稿 Tab Bar 图标(UIImage template 渲染),不带文字标签
    @ViewBuilder
    private func tabItem(_ image: UIImage, _ label: String) -> some View {
        Image(uiImage: image)
            .renderingMode(.template)
            .accessibilityLabel(label)
    }

    /// 出发 Tab:直接用品牌 logo 图片资源(Assets/TabDepart,由「第五版logo反色.svg」生成)。
    /// 必须走 template：路线页等深色内容会让 iOS 26 的悬浮 Tab 栏变成深色玻璃，
    /// 其余四个 Tab 的 template 图标会自动转白，而 original 会保留近黑原色、直接看不见。
    /// 形状与选中/未选中用同一张图，不做旋转等点击变换。
    private var tabItemBrandMark: some View {
        Image("TabDepart")
            .renderingMode(.template)
            .accessibilityLabel("出发")
    }
}


extension Notification.Name {
    /// 「去骑第一条路线」等场景切换到出发 Tab
    static let switchToDepartTab = Notification.Name("switchToDepartTab")
    /// 「去看看路线」等场景切换到热力轨迹 Tab
    static let switchToRoutesTab = Notification.Name("switchToRoutesTab")
    /// P房「选择目的地」完成后：关闭目的地选择弹层
    static let destinationPickerDone = Notification.Name("destinationPickerDone")
    /// 路线已添加到出发页：出发页据此选中/定位该路线
    static let departDraftUpdated = Notification.Name("departDraftUpdated")
    /// 默认车辆已切换(出发 → 更换车辆):出发页据此刷新车辆卡片
    static let defaultVehicleChanged = Notification.Name("defaultVehicleChanged")
    /// 添加车辆全屏流程关闭：车库首页据此跳到刚添加的车辆
    static let addVehicleFlowDismissed = Notification.Name("addVehicleFlowDismissed")
    /// 附近片区路线合集关闭：首页刷新聚合人数
    static let nearbyActivityRefreshRequested = Notification.Name("nearbyActivityRefreshRequested")
    /// 车辆照片已更换(object 为车辆 id)：首页需丢弃旧缓存并重新拉取
    static let vehiclePhotoChanged = Notification.Name("vehiclePhotoChanged")
    /// 骑行记录保存成功(object 为提示文案)：全局提示一次，避免「点完成之后什么都没发生」
    static let rideDidFinish = Notification.Name("rideDidFinish")
    /// 通用轻提示(object 为提示文案)：刷新失败等不该打断当前内容的一次性反馈
    static let showToast = Notification.Name("showToast")
}

/// 全局轻提示内容：文案 + 前置图标（成功用 checkmark，失败提示用警示图标）
struct ToastMessage {
    let text: String
    let icon: String?
}


/// 调试入口(`-routedetail`):直接打开第一条路线详情，用于设计自查与截图
struct DebugRouteDetailLoader: View {
    /// 只渲染「路线骑手」页：对向页点「查看」的落地页，没有独立入口时无法截图评审。
    var ridersOnly = false
    /// 复检 P房「选择目的地」进入时的底部主行动与关闭路径。
    var pickDestinationMode = false
    @Environment(AuthManager.self) private var auth
    @State private var route: Route?
    @State private var checkpoints: [Checkpoint] = []
    @State private var failed = false
    @State private var navChoice = NavChoiceCenter()

    private var elevationPreview: RouteDetailElevationPreview {
        let args = LaunchArguments.all
        if args.contains("-elevationpreviewfailed") { return .failed }
        if args.contains("-elevationpreviewslow") { return .slow }
        if args.contains("-elevationpreviewnocoords") { return .missingCoordinates }
        return .live
    }

    var body: some View {
        NavigationStack {
            Group {
                if let route {
                    if ridersOnly {
                        RidersView(route: route, checkpoints: checkpoints)
                    } else {
                        RouteDetailView(
                            route: route,
                            checkpoints: checkpoints,
                            pickDestinationMode: pickDestinationMode,
                            elevationPreview: elevationPreview
                        )
                    }
                } else if failed {
                    Text("路线加载失败")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ProgressView()
                }
            }
        }
        .environment(navChoice)
        .task {
            do {
                let routes: [Route] = try await auth.client
                    .from("routes")
                    .select("*")
                    .execute()
                    .value
                // -routename=山路打卡线：直接打开指定路线，便于逐条复核指标行与海拔剖面。
                let requestedName = LaunchArguments.all
                    .first { $0.hasPrefix("-routename=") }
                    .map { String($0.dropFirst("-routename=".count)) }
                guard let first = routes.first(where: { $0.name == requestedName }) ?? routes.first else {
                    failed = true
                    return
                }
                // -longnames：真实路线数据不变，只替换展示名称，验证长标题换行。
                let displayRoute: Route
                if LaunchArguments.all.contains("-longnames") {
                    displayRoute = Route(
                        id: first.id,
                        name: "大理古城到双廊的环洱海长距离耐力骑行挑战路线",
                        startName: first.startName,
                        endName: first.endName,
                        distanceM: first.distanceM,
                        elevationM: first.elevationM,
                        durationMin: first.durationMin,
                        mapUrl: first.mapUrl,
                        coverImageUrl: first.coverImageUrl,
                        province: first.province,
                        city: first.city
                    )
                } else {
                    displayRoute = first
                }
                let cps: [Checkpoint] = try await auth.client
                    .from("checkpoints")
                    .select("*")
                    .eq("route_id", value: first.id)
                    .order("seq", ascending: true)
                    .execute()
                    .value
                route = displayRoute
                checkpoints = cps
            } catch {
                failed = true
            }
        }
    }
}


/// 调试入口(`-badgeearned`):静态展示打卡完成徽章页
struct DebugBadgeEarnedLoader: View {
    private let checkpoints = [
        Checkpoint(id: 1, routeId: 1, name: "大理古城", seq: 1, lat: 25.693, lng: 100.162, radiusM: 300),
        Checkpoint(id: 2, routeId: 1, name: "喜洲古镇", seq: 2, lat: 25.852, lng: 100.130, radiusM: 300),
        Checkpoint(id: 3, routeId: 1, name: "双廊", seq: 3, lat: 25.900, lng: 100.194, radiusM: 300)
    ]

    var body: some View {
        BadgeEarnedView(
            badge: Badge(
                id: 1,
                routeId: 1,
                name: "洱海初见",
                imageUrl: nil,
                conditionDesc: "完成洱海环湖线全部打卡点",
                seq: 1
            ),
            checkpoints: checkpoints,
            checkedIds: [1, 2, 3],
            rideDistanceM: 32_400,
            rideDurationS: 4_260,
            rideAvgSpeedKmh: 27.4,
            onClose: {}
        )
    }
}

/// 调试入口(`-badgesharepreview`)：直接展示分享卡渲染结果，验证 ImageRenderer 出图。
/// 可配 `-badgesharelong` 验证长名称/长条件，配 `-badgesharenodate` 验证无获得日期。
struct DebugBadgeSharePreview: View {
    @State private var image: UIImage?
    @State private var failed = false

    private var badge: Badge {
        let long = LaunchArguments.all.contains("-badgesharelong")
        return Badge(
            id: 1,
            routeId: 1,
            name: long ? "洱海环湖夜骑与双廊日出长距离挑战徽章" : "洱海初见",
            imageUrl: nil,
            conditionDesc: long
                ? "完成洱海环湖线全部打卡点，并在日落前抵达双廊终点，全程不得借助外部交通工具"
                : "完成洱海环湖线全部打卡点",
            seq: 1
        )
    }

    private var dateText: String {
        LaunchArguments.all.contains("-badgesharenodate") ? "" : "2026年11月12日 18:40"
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .background(Color.white)
                    .ignoresSafeArea()
            } else if failed {
                Text("分享卡渲染失败")
                    .foregroundStyle(Theme.textPrimary)
            } else {
                ProgressView()
            }
        }
        .task {
            guard image == nil, !failed else { return }
            image = BadgeShareCardRenderer.image(
                badge: badge,
                name: badge.name,
                condition: badge.conditionDesc ?? "",
                dateText: dateText
            )
            failed = image == nil
        }
    }
}

/// 调试入口(`-badgedetail`, 可配 `-badgelocked`):分别展示已获得/未获得的徽章详情
struct DebugBadgeDetailLoader: View {
    let earned: Bool
    @Environment(AuthManager.self) private var auth
    @State private var store: BadgesStore?

    private var selectedEntry: BadgeEntry? {
        guard let store, let first = store.entries.first else { return nil }
        if LaunchArguments.all.contains("-badgeglobal"),
           let global = store.entries.first(where: { $0.badge.routeId == nil }) {
            return global
        }
        return earned ? first : (store.entries.count > 2 ? store.entries[2] : first)
    }

    var body: some View {
        Group {
            if let store, let entry = selectedEntry {
                NavigationStack {
                    BadgeDetailView(entry: entry, store: store)
                }
            } else {
                ProgressView()
            }
        }
        .task {
            guard store == nil else { return }
            let service = BadgesStore(client: auth.client, userId: auth.user?.id ?? UUID())
            service.applyDebugSample()
            store = service
        }
    }
}


/// 调试入口(`-summary`):静态展示骑行总结，不写数据库
struct DebugRideSummaryLoader: View {
    /// -longnames：把名称换成真实骑行团常出现的长名字，用来验证截断与换行
    private var sampleRouteName: String {
        LaunchArguments.all.contains("-longnames")
            ? "大理古城到双廊的环洱海长距离耐力骑行挑战路线"
            : "洱海环湖骑行"
    }

    /// -summaryfree：自由骑行总结（没有路线与打卡点）。
    /// 再加 -summarynotrack 时模拟「开了定位但没骑出里程」的零里程态。
    private var isFreeRide: Bool {
        LaunchArguments.all.contains("-summaryfree")
    }

    private var route: Route {
        if isFreeRide { return .freeRide }
        return Route(
        id: 1,
        name: sampleRouteName,
        startName: "大理古城",
        endName: "双廊",
        distanceM: 42_100,
        elevationM: 560,
        durationMin: 180,
        mapUrl: nil,
        coverImageUrl: nil,
        province: "云南",
        city: "大理"
        )
    }

    private var checkpoints: [Checkpoint] {
        guard !isFreeRide else { return [] }
        return [
            Checkpoint(id: 1, routeId: 1, name: "大理古城", seq: 1, lat: 25.693, lng: 100.162, radiusM: 300),
            Checkpoint(id: 2, routeId: 1, name: "喜洲古镇", seq: 2, lat: 25.852, lng: 100.130, radiusM: 300),
            Checkpoint(id: 3, routeId: 1, name: "双廊", seq: 3, lat: 25.900, lng: 100.194, radiusM: 300)
        ]
    }

    /// -summaryfailed：记录已建、收尾没同步（可重试）
    /// -summarylost：记录根本没建起来（重试无从下手，只能确认离开）
    private var summaryWarning: String? {
        let args = LaunchArguments.all
        if args.contains("-summarylost") { return "骑行记录未能创建，本次轨迹与打卡没有保存" }
        return args.contains("-summaryfailed") ? "骑行记录未能同步到服务器" : nil
    }

    private var summary: RideSummary {
        let noTrack = LaunchArguments.all.contains("-summarynotrack")
        let trackProfile = noTrack ? RideSpeedProfile.empty : sampleSpeedProfile
        let hasTrack = LaunchArguments.all.contains("-summarytrack")
        let record = RideRecord(
            id: UUID(),
            userId: UUID(),
            routeId: isFreeRide ? nil : 1,
            vehicleId: nil,
            name: isFreeRide ? "自由骑行" : "洱海环湖骑行",
            startedAt: "2026-11-05T10:00:00Z",
            endedAt: hasTrack ? "2026-11-05T11:03:00Z" : "2026-11-05T12:08:00Z",
            distanceM: noTrack ? 0 : (isFreeRide ? 8_200 : 42_100),
            durationS: hasTrack ? 3_780 : 7_680,
            avgSpeedKmh: noTrack
                ? nil
                : (hasTrack ? trackProfile.averageKmh : (isFreeRide ? 13.8 : 19.7)),
            maxSpeedKmh: noTrack ? nil : 64.0,
            elevationGainM: noTrack ? 0 : (isFreeRide ? 0 : 560),
            status: "finished"
        )
        return RideSummary(
            record: record,
            checkedCheckpointIds: isFreeRide ? [] : [1, 2, 3],
            awardedBadge: nil,
            allCheckpointsDone: !isFreeRide,
            track: LaunchArguments.all.contains("-summarytrack")
                ? [
                    CLLocationCoordinate2D(latitude: 25.6930, longitude: 100.1620),
                    CLLocationCoordinate2D(latitude: 25.7240, longitude: 100.1510),
                    CLLocationCoordinate2D(latitude: 25.7660, longitude: 100.1430),
                    CLLocationCoordinate2D(latitude: 25.8100, longitude: 100.1450),
                    CLLocationCoordinate2D(latitude: 25.8520, longitude: 100.1610),
                    CLLocationCoordinate2D(latitude: 25.8850, longitude: 100.1880),
                    CLLocationCoordinate2D(latitude: 25.9130, longitude: 100.2360),
                    CLLocationCoordinate2D(latitude: 25.9180, longitude: 100.2540)
                ]
                : [],
            saveWarning: summaryWarning,
            canRetrySave: !LaunchArguments.all.contains("-summarylost"),
            splits: sampleSplits,
            speedProfile: trackProfile
        )
    }

    /// -summarytrack 时造一段带加速、巡航和路口减速的速度曲线，方便截图检查新样式。
    private var sampleSpeedProfile: RideSpeedProfile {
        guard LaunchArguments.all.contains("-summarytrack"),
              let start = ISO8601DateFormatter.wellwayDate(from: "2026-11-05T10:00:00Z") else {
            return .empty
        }
        let anchors: [(Double, Double)] = [
            (25.6930, 100.1620), (25.7240, 100.1510), (25.7660, 100.1430),
            (25.8100, 100.1450), (25.8520, 100.1610), (25.8850, 100.1880),
            (25.9130, 100.2360), (25.9180, 100.2540)
        ]
        let totalSeconds = 3_780.0
        let count = 190
        var samples: [RideTrackSample] = []
        samples.reserveCapacity(count)
        for index in 0..<count {
            let progress = Double(index) / Double(count - 1)
            let position = progress * Double(anchors.count - 1)
            let segment = min(Int(position), anchors.count - 2)
            let local = position - Double(segment)
            let lat = anchors[segment].0 + (anchors[segment + 1].0 - anchors[segment].0) * local
            let lng = anchors[segment].1 + (anchors[segment + 1].1 - anchors[segment].1) * local
            var speed = 42
                + 9 * sin(progress * .pi * 19)
                + 5 * sin(progress * .pi * 47 + 1.1)
            if sin(progress * .pi * 31 + 0.6) > 0.88 { speed -= 27 }
            samples.append(RideTrackSample(
                lat: lat,
                lng: lng,
                recordedAt: start.addingTimeInterval(progress * totalSeconds),
                speedKmh: max(8, speed),
                bearing: nil
            ))
        }
        return RideSpeedAnalyzer.profile(samples: samples)
    }

    /// -summarytrack 时造一组接近真实起伏的公里配速，便于截图检查分段条。
    private var sampleSplits: [RideSplit] {
        guard LaunchArguments.all.contains("-summarytrack") else { return [] }
        let distanceM = summaryRecordDistance
        guard distanceM >= 300 else { return [] }
        let base = 7_680 * 1_000 / distanceM
        let offsets = [0, 4, -3, 7, -5, 2, 9, -2, 5, -6]
        let fullCount = distanceM / 1_000
        var splits: [RideSplit] = (0..<fullCount).map { index in
            RideSplit(
                index: index + 1,
                distanceM: 1_000,
                seconds: max(60, base + offsets[index % offsets.count])
            )
        }
        let remainder = distanceM - fullCount * 1_000
        if remainder >= 300 {
            splits.append(RideSplit(
                index: fullCount + 1,
                distanceM: Double(remainder),
                seconds: max(30, Int(Double(remainder) / 1_000 * Double(base)))
            ))
        }
        return splits
    }

    private var summaryRecordDistance: Int {
        LaunchArguments.all.contains("-summarynotrack") ? 0 : (isFreeRide ? 8_200 : 42_100)
    }

    var body: some View {
        RideSummaryView(route: route, checkpoints: checkpoints, summary: summary, onFinish: {}, onRetrySave: { false })
    }
}

/// 调试入口 -sharecard：直接渲染分享长图，方便检查 1080×1920 版式、卫星底图与轨迹
struct DebugRideShareCardLoader: View {
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.lightField.ignoresSafeArea()
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(18)
            } else {
                ProgressView()
            }
        }
        .task {
            // `-sharecardnotrack`：没有轨迹时卡面不留假线，只保留真实有值的指标。
            if LaunchArguments.all.contains("-sharecardnotrack") {
                image = await RideShareLongCardRenderer.image(
                    data: RideShareLongCardData(
                        routeName: "长安街夜骑线",
                        vehicleName: nil,
                        dateText: "--",
                        distanceText: "--",
                        maxSpeedText: "--",
                        durationText: "--",
                        avgSpeedText: "--",
                        maxAltitudeText: "--",
                        accelerationText: "--",
                        avatarStyle: RiderProfileStore.shared.me.avatar
                    ),
                    coordinates: []
                )
                return
            }
            let sampleCoordinates = [
                CLLocationCoordinate2D(latitude: 25.7000, longitude: 100.1600),
                CLLocationCoordinate2D(latitude: 25.7062, longitude: 100.1676),
                CLLocationCoordinate2D(latitude: 25.7128, longitude: 100.1740),
                CLLocationCoordinate2D(latitude: 25.7200, longitude: 100.1800),
                CLLocationCoordinate2D(latitude: 25.7292, longitude: 100.1892),
                CLLocationCoordinate2D(latitude: 25.7385, longitude: 100.1970),
                CLLocationCoordinate2D(latitude: 25.7460, longitude: 100.2050),
                CLLocationCoordinate2D(latitude: 25.7500, longitude: 100.2100)
            ]
            let splitPattern: [Double] = [
                0.72, 0.88, 1.06, 1.22, 1.35, 1.18, 1.05, 0.95,
                0.84, 0.76, 0.82, 0.98, 1.12, 1.26, 1.36, 1.20,
                1.08, 0.94, 0.82, 0.74, 0.78, 0.92, 1.04, 1.18
            ]
            let splitCount = splitPattern.count
            let splitDistance = 42_100.0 / Double(splitCount)
            let baseSplitSeconds = 7_680.0 / Double(splitCount)
            let sampleSplits = splitPattern.enumerated().map { index, factor in
                RideSplit(
                    index: index + 1,
                    distanceM: splitDistance,
                    seconds: max(1, Int((baseSplitSeconds * factor).rounded()))
                )
            }
            let sampleVisuals = RideShareLongCardVisualData(
                splits: sampleSplits,
                speedProfile: .empty,
                distanceM: 42_100,
                durationS: 7_680,
                maxSpeedKmh: 34.8,
                avgSpeedKmh: 19.7
            )
            image = await RideShareLongCardRenderer.image(
                data: RideShareLongCardData(
                    // -longnames：长名字是分享卡最容易溢出的输入，卡面必须自己截断
                    routeName: LaunchArguments.all.contains("-longnames")
                        ? "大理古城到双廊的环洱海长距离耐力骑行挑战路线"
                        : "洱海环湖骑行",
                    vehicleName: "春风 250SR",
                    // 与 -summary 的示例同一趟骑行：时间、指标、轨迹走向都要一致，
                    // 否则两张截图放在一起评审会以为分享卡画错了线。
                    dateText: "2026-11-05 18:00",
                    distanceText: "42.10",
                    maxSpeedText: "34.8",
                    durationText: "02:08:00",
                    avgSpeedText: "19.7",
                    maxAltitudeText: "1972.00",
                    accelerationText: "--",
                    avatarStyle: RiderProfileStore.shared.me.avatar,
                    visuals: sampleVisuals
                ),
                coordinates: sampleCoordinates
            )
        }
    }
}


/// 调试入口(`-riding`):静态展示骑行中 HUD,不启动定位、不写骑行记录
struct DebugRideLoader: View {
    @Environment(AuthManager.self) private var auth
    var mapOnly: Bool = false
    var arrival: Bool = false
    var safety: Bool = false
    var accident: Bool = false
    var freeRide: Bool = false
    @State private var route: Route?
    @State private var checkpoints: [Checkpoint] = []
    @State private var failed = false

    var body: some View {
        Group {
            if freeRide {
                RidingView(
                    route: .freeRide,
                    checkpoints: [],
                    vehicleId: nil,
                    vehicleName: nil,
                    demo: true
                )
            } else if let route {
                if mapOnly {
                    MapSwitchView(route: route, checkpoints: checkpoints, ride: nil)
                } else if accident {
                    let showsLocation = !LaunchArguments.all.contains("-sosaccidentnolocation")
                    let point = checkpoints.first
                    IncidentReportView(
                        routeName: route.name,
                        latitude: showsLocation ? point?.lat : nil,
                        longitude: showsLocation ? point?.lng : nil
                    )
                } else if safety {
                    let showsLocation = !LaunchArguments.all.contains("-sosnolocation")
                    let point = checkpoints.first
                    SafetyRescueView(
                        routeName: route.name,
                        latitude: showsLocation ? point?.lat : nil,
                        longitude: showsLocation ? point?.lng : nil
                    )
                } else {
                    RidingView(
                        route: route,
                        checkpoints: checkpoints,
                        vehicleId: nil,
                        vehicleName: "春风动力 800NK",
                        demo: true,
                        demoArrival: arrival
                    )
                }
            } else if failed {
                Text("路线加载失败")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ProgressView()
            }
        }
        .task {
            do {
                let routes: [Route] = try await auth.client
                    .from("routes")
                    .select("*")
                    .limit(1)
                    .execute()
                    .value
                guard let first = routes.first else {
                    failed = true
                    return
                }
                let cps: [Checkpoint] = try await auth.client
                    .from("checkpoints")
                    .select("*")
                    .eq("route_id", value: first.id)
                    .order("seq", ascending: true)
                    .execute()
                    .value
                route = first
                checkpoints = cps
            } catch {
                failed = true
            }
        }
    }
}


/// 调试入口(`-recorddetail`):打开最近一条骑行记录的详情
struct DebugRecordDetailLoader: View {
    @Environment(AuthManager.self) private var auth
    @State private var store: RecordsStore?
    @State private var recordId: UUID?
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            Group {
                if let store, let recordId {
                    RecordDetailView(store: store, recordId: recordId)
                } else if isLoading {
                    ProgressView()
                } else {
                    DesignEmptyState(
                        icon: "clock.arrow.circlepath",
                        title: "还没有骑行记录",
                        message: "完成第一次骑行后，记录会出现在这里"
                    )
                }
            }
        }
        .task {
            defer { isLoading = false }
            #if DEBUG
            // 截图流程没有键盘输入通道：等启动会话定态后，可用环境变量传入一次性测试账号
            for _ in 0..<80 where auth.state == .loading {
                try? await Task.sleep(for: .milliseconds(100))
            }
            // 模拟器可能残留上一次的登录会话，账号不一致时也要强制切换
            if let email = ProcessInfo.processInfo.environment["WELLWAY_TEST_EMAIL"],
               let password = ProcessInfo.processInfo.environment["WELLWAY_TEST_PASSWORD"],
               auth.user?.email != email {
                await auth.signInWithPassword(email: email, password: password)
            }
            #endif
            guard let uid = auth.user?.id else { return }
            let service = RecordsStore(client: auth.client, userId: uid)
            await service.load()
            store = service
            if LaunchArguments.all.contains("-recorddetailmissing") {
                recordId = UUID()
            } else {
                recordId = service.records.first?.id
            }
            if let id = recordId,
               LaunchArguments.all.contains("-recordtrackpreview") {
                service.applyDebugTrackPreview(for: id)
            } else if let id = recordId,
                      LaunchArguments.all.contains("-recordtracksample") {
                service.applyDebugTrack(for: id)
            } else if let id = recordId,
                      LaunchArguments.all.contains("-recorddetailtrackfailed") {
                // 确保进入详情时轨迹卡是可见的，再让 loadTrack 落到失败态。
                service.applyDebugTrackPreview(for: id)
            }
        }
    }
}


/// 调试入口：添加车辆 / 车型选择器(需先加载品牌车型目录)
struct DebugGarageFlowLoader: View {
    enum Mode { case addVehicle, picker, modelPicker, addVehicleSelected }
    let mode: Mode
    @Environment(AuthManager.self) private var auth
    @State private var garage: GarageService?
    @State private var modelId: Int?

    var body: some View {
        Group {
            if let garage {
                switch mode {
                case .addVehicle:
                    AddVehicleFlowView(garage: garage)
                case .addVehicleSelected:
                    AddVehicleFlowView(
                        garage: garage,
                        preselectedModelIds: garage.modelsByBrand.values.flatMap { $0 }.prefix(2).map { $0.id }
                    )
                case .picker:
                    NavigationStack {
                        VehiclePickerView(garage: garage, selectedModelId: $modelId)
                    }
                case .modelPicker:
                    NavigationStack {
                        VehiclePickerView(
                            garage: garage,
                            selectedModelId: $modelId,
                            // 目录里的车型按品牌懒加载，modelsByBrand 此时可能还是空的，
                            // 用第一个品牌 id 当入口，调试入口才能稳定落到车型页。
                            initialBrandId: garage.brands.first?.id,
                            // 调试「已添加」态：把已加载车型的第一辆当成已选
                            existingModelIds: Set((garage.modelsByBrand[garage.brands.first?.id ?? -1] ?? []).prefix(1).map { $0.id })
                        )
                    }
                }
            } else {
                ProgressView()
            }
        }
        .task {
            guard garage == nil else { return }
            let service = GarageService(client: auth.client)
            // 先加载目录再挂载视图：否则预选车型时目录还是空的
            await service.loadCatalog()
            garage = service
        }
    }
}

/// 调试入口(-garagesample)：无账号渲染有车车库，覆盖车辆、统计和最近骑行正常态
struct DebugGarageHomeLoader: View {
    @Environment(AuthManager.self) private var auth
    @State private var garage: GarageService?
    @State private var showAddVehicle = false
    @State private var showDestinations = false
    @State private var nearbyRoutesDestination: NearbyRoutesDestination?
    @State private var sample: (userId: UUID, vehicleId: UUID, secondVehicleId: UUID)?

    var body: some View {
        // 真机上 DesignHomeView 由 MainTabView 的 NavigationStack 包着:
        // 「上次骑行」「记录」等跳转依赖它,调试入口必须保持同样的层级,否则自查会失真。
        NavigationStack {
            Group {
                if let garage, let sample {
                    DesignHomeView(
                    garage: garage,
                    onAddVehicle: { showAddVehicle = true },
                    onPickDestination: { showDestinations = true },
                    onOpenNearbyRegion: { province, city in
                        nearbyRoutesDestination = NearbyRoutesDestination(
                            province: province,
                            city: city
                        )
                    },
                    checkpointsByRoute: Self.sampleCheckpoints,
                    rideStatsByVehicle: [
                        sample.vehicleId: RideStats(totalKm: 1_286.4, rideCount: 23, totalSeconds: 165_240)
                    ],
                    rideStatsLoaded: true,
                    recentRidesByVehicle: [
                        sample.vehicleId: RecentRide(
                            id: UUID(uuidString: "00000000-0000-0000-0000-000000010703")!,
                            routeName: "洱海环湖",
                            startedAt: Date(timeIntervalSinceNow: -2 * 24 * 60 * 60),
                            distanceM: 8_240,
                            durationS: 1_284,
                            avgSpeed: 23.1,
                            maxSpeed: 46.8,
                            routeId: 9001
                        )
                    ],
                    recentRidesLoaded: true,
                    frequentDestination: FrequentDestination(
                        name: "总部基地8区4号楼",
                        visitCount: 6
                    )
                    )
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            guard garage == nil else { return }
            let service = GarageService(client: auth.client)
            sample = service.applyDebugSample()
            garage = service
        }
        .fullScreenCover(isPresented: $showAddVehicle) {
            if let garage {
                AddVehicleFlowView(garage: garage)
            }
        }
        .fullScreenCover(isPresented: $showDestinations) {
            NavigationStack {
                RoutesView(onClose: { showDestinations = false })
            }
        }
        .fullScreenCover(item: $nearbyRoutesDestination) { destination in
            NavigationStack {
                RoutesView(
                    onClose: { nearbyRoutesDestination = nil },
                    initialProvince: destination.province,
                    initialCity: destination.city,
                    pageTitle: "路线",
                    picksDestination: false
                )
                .id(destination.id)
            }
        }
    }

    private static let sampleCheckpoints: [Int: [Checkpoint]] = [
        9001: [
            Checkpoint(id: 9101, routeId: 9001, name: "才村码头", seq: 1,
                       lat: 25.7060, lng: 100.1580, radiusM: 120),
            Checkpoint(id: 9102, routeId: 9001, name: "喜洲古镇", seq: 2,
                       lat: 25.7660, lng: 100.1430, radiusM: 120),
            Checkpoint(id: 9103, routeId: 9001, name: "双廊观景台", seq: 3,
                       lat: 25.8520, lng: 100.1610, radiusM: 120),
            Checkpoint(id: 9104, routeId: 9001, name: "小普陀", seq: 4,
                       lat: 25.9070, lng: 100.2190, radiusM: 120)
        ]
    ]
}

/// 调试入口(-departsample)：无账号渲染出发页，覆盖多路线分页与卡片版面。
struct DebugDepartSampleLoader: View {
    @State private var navChoice = NavChoiceCenter()

    var body: some View {
        NavigationStack {
            DepartView()
        }
        .environment(navChoice)
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// 调试入口(-recorddetailsample)：无账号渲染完整记录详情（指标 + 轨迹 + 打卡）
struct DebugRecordDetailSampleLoader: View {
    @Environment(AuthManager.self) private var auth
    @State private var store: RecordsStore?
    @State private var recordId: UUID?

    var body: some View {
        NavigationStack {
            Group {
                if let store, let recordId {
                    RecordDetailView(store: store, recordId: recordId)
                } else {
                    ProgressView()
                }
            }
        }
        .task {
            guard store == nil else { return }
            let service = RecordsStore(
                client: auth.client,
                userId: UUID(uuidString: "00000000-0000-0000-0000-000000010700")!
            )
            recordId = service.applyDebugSampleDetail()
            store = service
        }
    }
}

/// 调试入口(-departinfo)：单独渲染出发页的「骑行参考」面板，方便逐卡检查
struct DebugDepartInfoLoader: View {
    @Environment(AuthManager.self) private var auth
    @State private var route: Route?
    @State private var checkpoints: [Checkpoint] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let route {
                    RideInfoPanel(route: route, checkpoints: checkpoints)
                        .padding(.top, 80)
                } else {
                    ProgressView()
                        .padding(.top, 200)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 40)
        }
        .background(Color.white)
        .task {
            do {
                let routes: [Route] = try await auth.client
                    .from("routes")
                    .select("*")
                    .limit(1)
                    .execute()
                    .value
                guard let first = routes.first else { return }
                let cps: [Checkpoint] = try await auth.client
                    .from("checkpoints")
                    .select("*")
                    .eq("route_id", value: first.id)
                    .order("seq", ascending: true)
                    .execute()
                    .value
                checkpoints = cps
                route = first
            } catch {
                // 调试页保持空白即可
            }
        }
    }
}

/// 全屏深色页面(骑行 HUD)需要白字状态栏,但 preferredColorScheme 只认最外层,
/// 所以子页面把诉求压进这个栈,由 RootView 统一应用到窗口。
@Observable
final class ScreenAppearance {
    static let shared = ScreenAppearance()

    private(set) var stack: [ColorScheme] = []

    var colorScheme: ColorScheme { stack.last ?? .light }

    func push(_ scheme: ColorScheme) {
        stack.append(scheme)
    }

    func pop(_ scheme: ColorScheme) {
        if let index = stack.lastIndex(of: scheme) {
            stack.remove(at: index)
        }
    }
}
