import SwiftUI
import MapKit
import UIKit
import CoreImage
import CoreLocation

/// 行政区名归一化：去掉省市/自治区/自治州等后缀与末尾民族名，
/// 让路线库里的「大理」「大理市」「大理白族自治州」能落到同一个筛选条件。
private func normalizedAdministrativeName(_ value: String?) -> String {
    var text = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let suffixes = ["特别行政区", "维吾尔自治区", "壮族自治区", "回族自治区",
                    "自治区", "自治州", "自治县", "地区", "盟", "省", "市", "区", "县"]
    for suffix in suffixes where text.hasSuffix(suffix) {
        text = String(text.dropLast(suffix.count))
        break
    }
    if let range = text.range(of: "(?:[\\u4e00-\\u9fa5]{1,3}族)+$", options: .regularExpression) {
        text.removeSubrange(range)
    }
    return text
}

/// 附近骑行动态 → 片区路线合集。直接把这个值交给 `fullScreenCover(item:)`，
/// 避免同时改多个 @State 时，全屏页先读到旧的 nil 省市。
struct NearbyRoutesDestination: Identifiable, Equatable {
    let province: String?
    let city: String?

    var id: String { "\(province ?? "")|\(city ?? "")" }
}

/// 路线列表(Figma「路线列表-卡片模式」/「路线列表-列表模式」/「搜索无结果」)
/// 统一白色主题：白底 + 白色圆角卡片(深色地图预览 + 白色轨迹 + 快慢翻滚动效)
/// 卡片模式：纵向卡片流，向上滑动时卡片收缩淡出；列表模式：搜索框 + 省份/城市/里程筛选
struct RoutesView: View {
    @Environment(AuthManager.self) private var auth
    /// 全局骑行会话：存在时交给 Tab 层承载 HUD，自由骑行也能收起后切页。
    @Environment(ActiveRideCenter.self) private var rideCenter: ActiveRideCenter?
    /// 以 sheet 弹出时传入，用于显示右上角关闭按钮
    var onClose: (() -> Void)?
    /// 从「附近骑行动态」进入时预置的省市筛选
    var initialProvince: String?
    var initialCity: String?
    /// nil 时沿用旧规则：无 onClose =「路线」，有 onClose =「选择目的地」
    var pageTitle: String?
    /// 只有真正从出发页选目的地时才为 true，附近动态进入仍是纯浏览。
    var picksDestination: Bool
    /// 以系统 sheet（自带拖拽抓手）弹出时为 true。
    /// sheet 的内安全区与全屏页不同，绝对定位的 compact 页头会顶到抓手上，
    /// 这里改用普通布局把标题压在抓手下方。
    var inSheet: Bool

    init(onClose: (() -> Void)? = nil,
         initialProvince: String? = nil,
         initialCity: String? = nil,
         pageTitle: String? = nil,
         picksDestination: Bool = false,
         inSheet: Bool = false) {
        self.onClose = onClose
        self.initialProvince = initialProvince
        self.initialCity = initialCity
        self.pageTitle = pageTitle
        self.picksDestination = picksDestination
        self.inSheet = inSheet

        let provinceKey = normalizedAdministrativeName(initialProvince)
        let cityKey = normalizedAdministrativeName(initialCity)
        var provinceSelection = "全部"
        var citySelection = "全部"
        if !provinceKey.isEmpty,
           let region = Self.regionOptions.first(where: {
               let key = normalizedAdministrativeName($0.name)
               return key == provinceKey || key.contains(provinceKey) || provinceKey.contains(key)
           }) {
            provinceSelection = region.name
            if !cityKey.isEmpty {
                citySelection = region.cities.first(where: {
                    let key = normalizedAdministrativeName($0)
                    return key == cityKey || key.contains(cityKey) || cityKey.contains(key)
                }) ?? (initialCity ?? "全部")
            }
        } else if !cityKey.isEmpty {
            citySelection = initialCity ?? "全部"
        }
        _provinceFilter = State(initialValue: provinceSelection)
        _cityFilter = State(initialValue: citySelection)
    }

    @State private var routes: [Route] = []
    @State private var checkpointsByRoute: [Int: [Checkpoint]] = [:]
    @State private var ridersByRoute: [Int: Int] = [:]
    @State private var ridersLoaded = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// 路线本体已加载、仅打卡点失败时单独提示，不误报成「整页刷新失败」
    @State private var checkpointWarning: String?
    /// 折叠详情「添加到出发页」直接弹出的全屏路线图
    @State private var fullscreenRoute: Route?
    /// 折叠卡内的路线若缺少起终点坐标，明确提示并阻止写入出发页
    @State private var showRouteCoordinatesUnavailable = false

    @State private var searchText = ""
    /// 路线页两个分区：热门沿用原路线库；探索放自由骑行等新入口
    /// 调试：-routesexplore 直接落探索分区，便于截图复检
    @State private var section = LaunchArguments.all.contains("-routesexplore") ? "探索" : "热门"
    @State private var showFreeRide = false
    @State private var showFreeRideLocationDenied = false
    @State private var provinceFilter = "全部"
    @State private var cityFilter = "全部"
    @State private var distanceFilter = "不限"
    @State private var favorites: FavoritesStore?
    @State private var favoritesOnly = false
    /// 自由骑行也要沿用本次选中的车型（透明车图 + 名称），不再用通用图标兜底。
    @State private var defaultVehicle: (id: UUID, name: String, imageUrl: String?)?
    /// 全国 34 个省级行政区及对应地级市(筛选选项，与路线数据无关)
    private static let regionOptions: [(name: String, cities: [String])] = [
        ("北京", ["北京市"]),
        ("天津", ["天津市"]),
        ("河北", ["石家庄市", "唐山市", "秦皇岛市", "邯郸市", "邢台市", "保定市", "张家口市", "承德市", "沧州市", "廊坊市", "衡水市"]),
        ("山西", ["太原市", "大同市", "阳泉市", "长治市", "晋城市", "朔州市", "晋中市", "运城市", "忻州市", "临汾市", "吕梁市"]),
        ("内蒙古", ["呼和浩特市", "包头市", "乌海市", "赤峰市", "通辽市", "鄂尔多斯市", "呼伦贝尔市", "巴彦淖尔市", "乌兰察布市", "兴安盟", "锡林郭勒盟", "阿拉善盟"]),
        ("辽宁", ["沈阳市", "大连市", "鞍山市", "抚顺市", "本溪市", "丹东市", "锦州市", "营口市", "阜新市", "辽阳市", "盘锦市", "铁岭市", "朝阳市", "葫芦岛市"]),
        ("吉林", ["长春市", "吉林市", "四平市", "辽源市", "通化市", "白山市", "松原市", "白城市", "延边朝鲜族自治州"]),
        ("黑龙江", ["哈尔滨市", "齐齐哈尔市", "鸡西市", "鹤岗市", "双鸭山市", "大庆市", "伊春市", "佳木斯市", "七台河市", "牡丹江市", "黑河市", "绥化市", "大兴安岭地区"]),
        ("上海", ["上海市"]),
        ("江苏", ["南京市", "无锡市", "徐州市", "常州市", "苏州市", "南通市", "连云港市", "淮安市", "盐城市", "扬州市", "镇江市", "泰州市", "宿迁市"]),
        ("浙江", ["杭州市", "宁波市", "温州市", "嘉兴市", "湖州市", "绍兴市", "金华市", "衢州市", "舟山市", "台州市", "丽水市"]),
        ("安徽", ["合肥市", "芜湖市", "蚌埠市", "淮南市", "马鞍山市", "淮北市", "铜陵市", "安庆市", "黄山市", "滁州市", "阜阳市", "宿州市", "六安市", "亳州市", "池州市", "宣城市"]),
        ("福建", ["福州市", "厦门市", "莆田市", "三明市", "泉州市", "漳州市", "南平市", "龙岩市", "宁德市"]),
        ("江西", ["南昌市", "景德镇市", "萍乡市", "九江市", "新余市", "鹰潭市", "赣州市", "吉安市", "宜春市", "抚州市", "上饶市"]),
        ("山东", ["济南市", "青岛市", "淄博市", "枣庄市", "东营市", "烟台市", "潍坊市", "济宁市", "泰安市", "威海市", "日照市", "临沂市", "德州市", "聊城市", "滨州市", "菏泽市"]),
        ("河南", ["郑州市", "开封市", "洛阳市", "平顶山市", "安阳市", "鹤壁市", "新乡市", "焦作市", "濮阳市", "许昌市", "漯河市", "三门峡市", "南阳市", "商丘市", "信阳市", "周口市", "驻马店市", "济源市"]),
        ("湖北", ["武汉市", "黄石市", "十堰市", "宜昌市", "襄阳市", "鄂州市", "荆门市", "孝感市", "荆州市", "黄冈市", "咸宁市", "随州市", "恩施土家族苗族自治州", "仙桃市", "潜江市", "天门市", "神农架林区"]),
        ("湖南", ["长沙市", "株洲市", "湘潭市", "衡阳市", "邵阳市", "岳阳市", "常德市", "张家界市", "益阳市", "郴州市", "永州市", "怀化市", "娄底市", "湘西土家族苗族自治州"]),
        ("广东", ["广州市", "韶关市", "深圳市", "珠海市", "汕头市", "佛山市", "江门市", "湛江市", "茂名市", "肇庆市", "惠州市", "梅州市", "汕尾市", "河源市", "阳江市", "清远市", "东莞市", "中山市", "潮州市", "揭阳市", "云浮市"]),
        ("广西", ["南宁市", "柳州市", "桂林市", "梧州市", "北海市", "防城港市", "钦州市", "贵港市", "玉林市", "百色市", "贺州市", "河池市", "来宾市", "崇左市"]),
        ("海南", ["海口市", "三亚市", "三沙市", "儋州市"]),
        ("重庆", ["重庆市"]),
        ("四川", ["成都市", "自贡市", "攀枝花市", "泸州市", "德阳市", "绵阳市", "广元市", "遂宁市", "内江市", "乐山市", "南充市", "眉山市", "宜宾市", "广安市", "达州市", "雅安市", "巴中市", "资阳市", "阿坝藏族羌族自治州", "甘孜藏族自治州", "凉山彝族自治州"]),
        ("贵州", ["贵阳市", "六盘水市", "遵义市", "安顺市", "毕节市", "铜仁市", "黔西南布依族苗族自治州", "黔东南苗族侗族自治州", "黔南布依族苗族自治州"]),
        ("云南", ["昆明市", "曲靖市", "玉溪市", "保山市", "昭通市", "丽江市", "普洱市", "临沧市", "楚雄彝族自治州", "红河哈尼族彝族自治州", "文山壮族苗族自治州", "西双版纳傣族自治州", "大理白族自治州", "德宏傣族景颇族自治州", "怒江傈僳族自治州", "迪庆藏族自治州"]),
        ("西藏", ["拉萨市", "日喀则市", "昌都市", "林芝市", "山南市", "那曲市", "阿里地区"]),
        ("陕西", ["西安市", "铜川市", "宝鸡市", "咸阳市", "渭南市", "延安市", "汉中市", "榆林市", "安康市", "商洛市"]),
        ("甘肃", ["兰州市", "嘉峪关市", "金昌市", "白银市", "天水市", "武威市", "张掖市", "平凉市", "酒泉市", "庆阳市", "定西市", "陇南市", "临夏回族自治州", "甘南藏族自治州"]),
        ("青海", ["西宁市", "海东市", "海北藏族自治州", "黄南藏族自治州", "海南藏族自治州", "果洛藏族自治州", "玉树藏族自治州", "海西蒙古族藏族自治州"]),
        ("宁夏", ["银川市", "石嘴山市", "吴忠市", "固原市", "中卫市"]),
        ("新疆", ["乌鲁木齐市", "克拉玛依市", "吐鲁番市", "哈密市", "昌吉回族自治州", "博尔塔拉蒙古自治州", "巴音郭楞蒙古自治州", "阿克苏地区", "克孜勒苏柯尔克孜自治州", "喀什地区", "和田地区", "伊犁哈萨克自治州", "塔城地区", "阿勒泰地区"]),
        ("香港", ["香港"]),
        ("澳门", ["澳门"]),
        ("台湾", ["台北市", "新北市", "台中市", "台南市", "高雄市"])
    ]

    /// 地区筛选按钮文案：全部 / 省份 / 省份·城市
    private var regionDisplay: String {
        if provinceFilter == "全部" { return "地区 全部" }
        if cityFilter == "全部" { return provinceFilter }
        if normalizedAdministrativeName(cityFilter) == normalizedAdministrativeName(provinceFilter) {
            return provinceFilter
        }
        return "\(provinceFilter) \(cityFilter)"
    }

    private var filteredRoutes: [Route] {
        routes.filter { route in
            if favoritesOnly, favorites?.isFavorite(route.id) != true {
                return false
            }
            let normalizedProvince = normalizedAdministrativeName(provinceFilter)
            let normalizedCity = normalizedAdministrativeName(cityFilter)
            let routeProvince = normalizedAdministrativeName(route.province)
            let routeCity = normalizedAdministrativeName(route.city)
            let matchesProvince = provinceFilter == "全部"
                || routeProvince == normalizedProvince
                || routeProvince.contains(normalizedProvince)
                || normalizedProvince.contains(routeProvince)
                || (route.startName ?? "").hasPrefix(normalizedProvince)
                || (route.endName ?? "").hasPrefix(normalizedProvince)
            let matchesCity = cityFilter == "全部"
                || routeCity == normalizedCity
                || routeCity.contains(normalizedCity)
                || normalizedCity.contains(routeCity)
                || (route.startName ?? "").contains(normalizedCity)
                || (route.endName ?? "").contains(normalizedCity)
            let km = Double(route.distanceM) / 1000
            let matchesDistance: Bool
            if distanceFilter == "不限" {
                matchesDistance = true
            } else {
                // 选项文案形如 "50 km 内"，直接取数字，新增档位不用再改这里
                let limit = Double(distanceFilter.filter(\.isNumber)) ?? .infinity
                matchesDistance = km <= limit
            }
            let keyword = searchText.trimmingCharacters(in: .whitespaces)
            // 搜索「北京市」也要能找到路线库里的「北京」。
            // 只输入「市」时归一化结果为空，不能因此匹配全部路线。
            let regionKeyword = normalizedAdministrativeName(keyword)
            let matchesRegionKeyword = !regionKeyword.isEmpty
                && (routeProvince.localizedCaseInsensitiveContains(regionKeyword)
                    || routeCity.localizedCaseInsensitiveContains(regionKeyword))
            let matchesKeyword = keyword.isEmpty
                || route.name.localizedCaseInsensitiveContains(keyword)
                || matchesRegionKeyword
                || (route.startName ?? "").localizedCaseInsensitiveContains(keyword)
                || (route.endName ?? "").localizedCaseInsensitiveContains(keyword)
            return matchesProvince && matchesCity && matchesDistance && matchesKeyword
        }
    }

    /// 收藏为空与普通筛选无结果需要不同文案和出口，避免用户误以为路线库没有内容。
    private var hasKeyword: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var hasOnlyFavoriteFilter: Bool {
        favoritesOnly
            && !hasKeyword
            && provinceFilter == "全部"
            && cityFilter == "全部"
            && distanceFilter == "不限"
    }

    private func resetRouteFilters() {
        searchText = ""
        provinceFilter = "全部"
        cityFilter = "全部"
        distanceFilter = "不限"
        favoritesOnly = false
    }

    /// 筛选无结果时把唯一出口固定在页底，和车库、换车、徽章、记录空态保持一致。
    private var showsFilteredEmptyAction: Bool {
        !isLoading && errorMessage == nil && !routes.isEmpty && filteredRoutes.isEmpty
    }

    private var filteredEmptyAction: some View {
        Button {
            resetRouteFilters()
        } label: {
            Text(hasOnlyFavoriteFilter ? "查看全部路线" : "清除筛选")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        }
        .buttonStyle(SolidPressStyle())
        .accessibilityHint(hasOnlyFavoriteFilter ? "关闭收藏筛选并显示全部路线" : "清除搜索词和全部筛选条件")
    }

    /// 后台补了新路线时，空态必须能原地重新拉取；不能只让用户切 Tab 碰运气。
    private var showsRouteEmptyAction: Bool {
        !isLoading && errorMessage == nil && routes.isEmpty
    }

    private var routeEmptyAction: some View {
        Button {
            Task { await load() }
        } label: {
            Text("刷新路线")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        }
        .buttonStyle(SolidPressStyle())
        .accessibilityHint("重新加载路线列表")
    }

    var body: some View {
        ZStack {
                // 统一白底
                Color.white
                    .ignoresSafeArea(edges: .all)

                VStack(spacing: 0) {
                    controls
                    if section == "探索" {
                        exploreContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        cardContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                routeDestination(route)
            }
            .fullScreenCover(item: $fullscreenRoute) { route in
                RouteMapFullscreenView(
                    route: route,
                    checkpoints: checkpointsByRoute[route.id] ?? []
                )
            }
            .fullScreenCover(isPresented: $showFreeRide) {
                RidingView(
                    route: .freeRide,
                    checkpoints: [],
                    vehicleId: defaultVehicle?.id,
                    vehicleName: defaultVehicle?.name,
                    vehicleImageUrl: defaultVehicle?.imageUrl
                )
            }
            .wellwayDialog(
                isPresented: $showFreeRideLocationDenied,
                title: "需要定位权限",
                message: "自由骑行依靠定位记录轨迹与里程。请到系统设置中允许 WellWay 使用定位后再试。",
                buttons: [WellwayDialogButton(title: "知道了", role: .plain) {}]
            )
            .wellwayDialog(
                isPresented: $showRouteCoordinatesUnavailable,
                title: "路线坐标未就绪",
                message: "这条路线缺少起点或终点坐标，暂时无法添加到出发页。请稍后刷新路线再试。",
                buttons: [WellwayDialogButton(title: "知道了", role: .plain) {}]
            )
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if section == "热门", showsFilteredEmptyAction {
                    filteredEmptyAction
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                        .background(Color.white)
                } else if section == "热门", showsRouteEmptyAction {
                    routeEmptyAction
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                        .background(Color.white)
                }
            }
            .task {
                if favorites == nil, let uid = auth.user?.id {
                    let store = FavoritesStore(client: auth.client, userId: uid)
                    favorites = store
                    await store.load()
                }
                await load()
            }
            .task { await loadDefaultVehicle() }
        .pageMark(
            errorMessage != nil ? 43
            : isLoading ? 63
            : filteredRoutes.isEmpty && !routes.isEmpty ? 36
            : 31
        )
    }

    /// 内容区：错误/加载/空态 / 卡片模式整屏卡片流 / 列表模式
    @ViewBuilder
    private var cardContent: some View {
        if let errorMessage, routes.isEmpty {
            NetworkErrorView(message: errorMessage) {
                Task { await load() }
            }
        } else if isLoading, routes.isEmpty {
            RouteSkeletonList(dark: false)
        } else if routes.isEmpty {
            VStack {
                Spacer(minLength: 0)
                DesignEmptyState(icon: "map", title: "暂无路线", message: "新路线正在准备中，稍后再来看看")
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredRoutes.isEmpty {
            VStack(spacing: 24) {
                Spacer(minLength: 0)
                if hasOnlyFavoriteFilter {
                    DesignEmptyState(
                        icon: "star",
                        title: "还没有收藏路线",
                        message: "在路线详情点亮星标后，收藏的路线会显示在这里"
                    )
                } else {
                    DesignEmptyState(
                        icon: "line.3.horizontal.decrease.circle",
                        title: "没有符合筛选的路线",
                        message: hasKeyword ? "换个关键词，或清除筛选条件试试" : "调整筛选条件，或清除筛选后再看看"
                    )
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                if errorMessage != nil {
                    InlineRefreshNotice(message: "路线刷新失败，当前显示上次数据") {
                        Task { await load() }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                } else if checkpointWarning != nil {
                    InlineRefreshNotice(message: checkpointWarning ?? "路线坐标未更新") {
                        Task { await load() }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                }
                listContent
            }
        }
    }

    // MARK: - 顶部控件

    // MARK: - 探索分区

    /// 探索＝不依赖具体路线库的玩法。首个入口是自由骑行：不选路线直接出发，
    /// 轨迹与里程由定位实时记录，结束后照样进记录。
    private var exploreContent: some View {
        ScrollView {
            VStack(spacing: 12) {
                Button {
                    startFreeRide()
                } label: {
                    HStack(spacing: 14) {
                        WellwayNavArrow()
                            .frame(width: 24, height: 22)
                            .foregroundStyle(Color.white)
                            .frame(width: 52, height: 52)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("自由骑行")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Color.white)
                            Text("不设终点，自动记录轨迹与里程")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.72))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .accessibilityHidden(true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .background(Theme.darkBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .buttonStyle(CardPressStyle(scale: 0.98))
                .accessibilityLabel("自由骑行")
                .accessibilityHint("不设终点，直接出发，自动记录轨迹与里程")

                // 别人的路线需要公开的骑手轨迹数据，与当前匿名设计冲突，
                // 宁可明确置灰也不放一个点不出结果的入口。
                HStack(spacing: 14) {
                    Image(systemName: "person.2")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.chevron)
                        .frame(width: 52, height: 52)
                        .background(Theme.lightField)
                        .clipShape(Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("别人的路线")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.chevron)
                            Text("即将开放")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Theme.lightField)
                                .clipShape(Capsule())
                        }
                        Text("看看附近骑友走过的路线")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.chevron)
                    }
                    Spacer(minLength: 8)
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .stroke(Theme.lightField, lineWidth: 1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("别人的路线，即将开放")
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// 自由骑行必须能定位：已明确拒绝时直接提示去设置，别再弹一次系统框。
    private func startFreeRide() {
        let status = CLLocationManager().authorizationStatus
        if status == .denied || status == .restricted {
            showFreeRideLocationDenied = true
            return
        }
        PermissionHelper.requestRidePermissions()
        if let rideCenter {
            rideCenter.begin(
                route: .freeRide,
                checkpoints: [],
                vehicleId: defaultVehicle?.id,
                vehicleName: defaultVehicle?.name,
                vehicleImageUrl: defaultVehicle?.imageUrl
            )
            return
        }
        showFreeRide = true
    }

    /// 当前默认车辆：与出发页、路线详情页保持同一套取数口径。
    private func loadDefaultVehicle() async {
        guard let uid = auth.user?.id else {
            defaultVehicle = nil
            return
        }
        struct VehicleNames: Decodable {
            let id: UUID
            let nickname: String?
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
            }
        }
        do {
            let vehicles: [VehicleNames] = try await auth.client
                .from("vehicles")
                .select("id, nickname, models(name, image_url), brands(name, name_en)")
                .eq("user_id", value: uid)
                .order("is_default", ascending: false)
                .order("created_at", ascending: false)
                .execute()
                .value
            guard let first = vehicles.first else {
                defaultVehicle = nil
                return
            }
            let name = VehicleDisplayName.make(
                brandName: first.brand?.name,
                brandNameEn: first.brand?.nameEn,
                rawModelName: first.model?.name,
                nickname: first.nickname
            )
            defaultVehicle = (first.id, name, first.model?.imageUrl)
        } catch {
            defaultVehicle = nil
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            // 与出发、我的统一使用 compact 页头；选择目的地模式右侧补关闭按钮。
            if inSheet {
                HStack(spacing: 12) {
                    Text(resolvedTitle)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Theme.textPrimary)
                    Spacer(minLength: 0)
                    if onClose != nil {
                        closeButton
                    }
                }
                .padding(.horizontal, 20)
                // 系统抓手约占 16pt，标题从 24pt 起排，留出呼吸空间又不会把
                // 搜索框推得太远。
                .padding(.top, 24)
                .padding(.bottom, 2)
            } else {
                ZStack(alignment: .topTrailing) {
                    DesignPageHeader(
                        title: resolvedTitle,
                        showsBack: false,
                        compact: true
                    )
                    if onClose != nil {
                        closeButton
                            // 只移动图标去对齐标题基线；48pt 热点本身留在 48pt 页头内。
                            // 之前整体 offset 会把热点顶部推出页头，边缘 10pt 点不到。
                            .offset(y: DesignPageHeader.compactTitleCenterY - 24)
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                            .padding(.trailing, 16)
                    }
                }
            }

            // 热门＝路线库；探索＝自由骑行等玩法。从出发页「添加路线」进来时
            // 只该挑一条路线，探索里的自由骑行不属于这个流程，整块分区切换都隐藏。
            if !picksDestination {
                DesignSegmentedControl(options: ["热门", "探索"], selection: $section)
                    .frame(maxWidth: .infinity)
                    .padding(.top, segmentedControlTopPadding)
            }
            if (section == "热门" || picksDestination), !routes.isEmpty {
                // 没有路线可筛时，搜索与筛选只会制造可点但不产生结果的控件。
                // 加载中也先不占位，等首批路线到达后一起出现，避免先亮后收的跳动。
                searchField
                filterChips
            }
        }
        .padding(.bottom, 8)
        .background(Color.white)
    }

    private var segmentedControlTopPadding: CGFloat {
        guard !inSheet else { return 0 }
        let compactHeaderHeight = max(48, DesignPageHeader.compactTitleCenterY + 24)
        return DesignPageHeader.compactTitleCenterY + 14 - compactHeaderHeight
    }

    private var resolvedTitle: String {
        pageTitle ?? (picksDestination ? "添加路线" : (onClose == nil ? "路线" : "选择目的地"))
    }

    private var closeButton: some View {
        Button {
            onClose?()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.black)
                .frame(width: 32, height: 32)
                .background(Theme.lightField)
                .clipShape(Circle())
        }
        .buttonStyle(CardPressStyle(scale: 0.94))
        .accessibilityLabel("关闭")
    }

    /// 外观交给 `wellwaySearchFieldStyle()`，与车型库搜索框共用同一套高度、胶囊和内边距。
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            TextField("搜索路线 / 城市", text: $searchText)
                .font(.system(size: 14))
                .autocorrectionDisabled()
                .foregroundStyle(Theme.textPrimary)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.chevron)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconPressStyle())
                .accessibilityLabel("清除搜索")
            }
        }
        .wellwaySearchFieldStyle()
        .padding(.horizontal, 20)
    }

    private var filterChips: some View {
        // 两项等宽圆角按钮铺满整行，左右贴齐内容边距。
        HStack(spacing: 8) {
            regionChip
            filterChip("里程", selection: $distanceFilter, options: ["不限", "20 km 内", "50 km 内", "100 km 内"])
        }
        .padding(.horizontal, 20)
    }

    /// 地区筛选：下拉菜单(全部 + 34 省级，进入省份子菜单再选城市),纯文字无图标
    private var regionChip: some View {
        let active = provinceFilter != "全部"
        return AccessibleFilterMenu(
            title: regionDisplay,
            accessibilityLabel: regionDisplay,
            accessibilityHint: "选择省份和城市",
            fontSize: 13,
            fontWeight: active ? .semibold : .medium,
            color: active ? Color.white : Theme.textPrimary,
            menu: regionMenu
        )
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .background(active ? Theme.textPrimary : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            if !active {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
        }
    }

    private var regionMenu: UIMenu {
        let all = UIAction(
            title: "全部",
            state: provinceFilter == "全部" ? .on : .off
        ) { _ in
            provinceFilter = "全部"
            cityFilter = "全部"
        }
        let provinces = Self.regionOptions.map { region in
            let allCities = UIAction(
                title: "全部城市",
                state: provinceFilter == region.name && cityFilter == "全部" ? .on : .off
            ) { _ in
                provinceFilter = region.name
                cityFilter = "全部"
            }
            let cities = region.cities.map { city in
                UIAction(
                    title: city,
                    state: provinceFilter == region.name && cityFilter == city ? .on : .off
                ) { _ in
                    provinceFilter = region.name
                    cityFilter = city
                }
            }
            return UIMenu(title: region.name, children: [allCities] + cities)
        }
        return UIMenu(children: [all] + provinces)
    }

    /// 把屏幕文案里的「20 km 内」换成读屏用的「20 公里内」，其余选项原样返回。
    private func spokenDistanceOption(_ option: String) -> String {
        option.replacingOccurrences(of: " km 内", with: " 公里内")
    }

    private func filterChip(_ label: String, selection: Binding<String>, options: [String]) -> some View {
        let active = selection.wrappedValue != options.first
        let actions = options.map { option in
            UIAction(
                title: "\(label) \(option)",
                state: option == selection.wrappedValue ? .on : .off
            ) { _ in
                selection.wrappedValue = option
            }
        }
        return AccessibleFilterMenu(
            title: "\(label) \(selection.wrappedValue)",
            accessibilityLabel: "\(label) \(spokenDistanceOption(selection.wrappedValue))",
            accessibilityHint: "筛选\(label)",
            fontSize: 13,
            fontWeight: active ? .semibold : .medium,
            color: active ? Color.white : Theme.textPrimary,
            menu: UIMenu(children: actions)
        )
        .frame(maxWidth: .infinity)
        .frame(height: 36)
        .background(active ? Theme.textPrimary : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            if !active {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
        }
    }


    /// 路线详情页
    private func routeDestination(_ route: Route) -> some View {
        RouteDetailView(
            route: route,
            checkpoints: checkpointsByRoute[route.id] ?? [],
            ridersCount: ridersByRoute[route.id] ?? 0,
            pageNumber: 83,
            pickDestinationMode: picksDestination,
            favoritesStore: favorites
        )
    }

    // MARK: - 列表模式

    private var listContent: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(filteredRoutes) { route in
                    NavigationLink(value: route) {
                        listRow(route)
                    }
                    // 路线卡是整屏最大的可点面：按下要有一点收缩，否则点下去没有回音
                    .buttonStyle(CardPressStyle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            // 添加路线是模态弹层，底下没有 Tab 栏，不需要给 Tab 栏预留 120pt。
            .padding(.bottom, picksDestination ? 28 : 120)
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .modifier(RoutesBottomScrollEdgeEffect())
        .refreshable { await load() }
    }

    private func listRow(_ route: Route) -> some View {
        let checkpoints = checkpointsByRoute[route.id] ?? []
        return RouteListCard(
            route: route,
            checkpoints: checkpoints,
            subtitle: subtitleText(route),
            accessibilityLabel: accessibilityText(route),
            isFavorite: favorites?.isFavorite(route.id) == true
        )
    }

    /// 卡片副标题：省 · 市(两者相同时只显示一次),缺失时回退到起点/终点
    private func regionText(_ route: Route) -> String {
        let province = route.province?.trimmingCharacters(in: .whitespaces) ?? ""
        let city = route.city?.trimmingCharacters(in: .whitespaces) ?? ""
        if !province.isEmpty, !city.isEmpty {
            return province == city ? province : "\(province) \(city)"
        }
        if !province.isEmpty { return province }
        if !city.isEmpty { return city }
        let start = route.startName ?? ""
        let end = route.endName ?? ""
        if !start.isEmpty, !end.isEmpty { return "\(start) → \(end)" }
        return ""
    }

    /// 卡片副标题：省市可能缺失，缺失时不能把「省市未填写」这种后台占位文案露给用户
    /// spoken == true 时用中文单位（读屏不能念成「k m」）；屏幕上一律 km，
    /// 与路线详情的「北京 · 12.6 km」保持一致。
    private func subtitleText(_ route: Route, spoken: Bool = false) -> String {
        let km = Double(route.distanceM) / 1000
        let value = km == km.rounded() ? String(format: "%.0f", km) : String(format: "%.1f", km)
        let distance = value + (spoken ? " 公里" : " km")
        return [regionText(route), distance]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "  ")
    }

    private func accessibilityText(_ route: Route) -> String {
        let parts = [route.name, subtitleText(route, spoken: true)]
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let favorite = favorites?.isFavorite(route.id) == true ? "，已收藏" : ""
        return parts.joined(separator: "，") + favorite
    }

    // MARK: - 文案

    private func metaText(_ route: Route) -> String {
        String(format: "%.1f km  爬升 %d m", Double(route.distanceM) / 1000, route.elevationM)
    }

    private func listMetaText(_ route: Route) -> String {
        String(format: "%.1f km  爬升 %d m", Double(route.distanceM) / 1000, route.elevationM)
    }

    /// 出发建议：依据拥堵峰值时段给出提示(纯本地启发式，不依赖网络)
    private func departureSuggestion(for level: Int) -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        let isRushHour = (7...9).contains(hour) || (17...19).contains(hour)
        if level >= 2, isRushHour {
            return "当前正值高峰，建议错峰出发"
        }
        if level >= 2 {
            return "建议避开早晚高峰出发"
        }
        return "预估路况顺畅，请以实际道路为准"
    }

    private func heatText(_ route: Route) -> String {
        guard ridersLoaded else { return "骑手数据暂不可用" }
        let count = ridersByRoute[route.id] ?? 0
        return count > 0 ? "今天有 \(count) 位骑手骑行" : "今天暂无骑手骑行"
    }

    // MARK: - 数据

    private func load() async {
        let args = LaunchArguments.all
        if args.contains("-routesempty") {
            routes = []
            ridersByRoute = [:]
            isLoading = false
            errorMessage = nil
            checkpointWarning = nil
            return
        }
        if args.contains("-routeserror") {
            routes = []
            ridersByRoute = [:]
            isLoading = false
            errorMessage = "服务暂时不可用，请稍后重试"
            checkpointWarning = nil
            return
        }
        // 留一个稳定的筛选空态入口；真实筛选需要点按，截图巡检无法复现。
        if args.contains("-routesfilterempty") {
            searchText = "不存在的路线"
        }
        // 固定一个带单位的筛选档位，用来复检数值与 km 的排版。
        if args.contains("-routesfilterdistance") {
            distanceFilter = "50 km 内"
        }
        let isFirstLoad = routes.isEmpty
        if isFirstLoad { isLoading = true }
        defer { if isFirstLoad { isLoading = false } }
        errorMessage = nil
        checkpointWarning = nil
        let client = auth.client
        async let routesTask: [Route] = client
            .from("routes")
            .select("id, name, start_name, end_name, distance_m, elevation_m, duration_min, map_url, cover_image_url, province, city")
            .eq("is_active", value: true)
            .order("id")
            .execute()
            .value
        async let checkpointsTask: [Checkpoint] = client
            .from("checkpoints")
            .select("id, route_id, name, seq, lat, lng, radius_m")
            .order("seq")
            .execute()
            .value

        do {
            routes = try await routesTask
        } catch {
            errorMessage = error.wellwayUserMessage
            // 列表已有内容时不打断页面：正文顶部的 InlineRefreshNotice 已经说明
            // 「刷新失败 + 仍显示上次数据」，这里再弹一条 3 秒轻提示就是同一件事说两遍，
            // 而且两句措辞还不一样。
        }

        do {
            let checkpoints = try await checkpointsTask
            var grouped: [Int: [Checkpoint]] = [:]
            for cp in checkpoints {
                grouped[cp.routeId, default: []].append(cp)
            }
            checkpointsByRoute = grouped
        } catch {
            checkpointWarning = "路线坐标未更新，缩略图与导航可能不完整"
        }

        // 真实骑行人数：后台安全聚合函数(今天北京时间，去重用户)
        if let counts: [RouteRiderCount] = try? await client
            .rpc("count_route_riders_today")
            .execute()
            .value {
            ridersByRoute = Dictionary(uniqueKeysWithValues: counts.map { ($0.routeId, $0.riderCount) })
            ridersLoaded = true
        } else {
            ridersByRoute = [:]
            ridersLoaded = false
        }
    }
}

/// iOS 26 的底部滚动边缘效果默认把内容软化成灰雾，
/// 深色路线卡滑到悬浮 Tab 上方时会被读成「没加载出来」。
/// 用 hard 边缘只做实边裁切、不再淡化内容；不要改回自定义 `.mask`。
private struct RoutesBottomScrollEdgeEffect: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.hard, for: .bottom)
        } else {
            content
        }
    }
}

// MARK: - 轨迹

/// 把打卡点经纬度归一化为 0~1 单位点(纬度翻转，保证 y 向下)
private func trackUnitPoints(_ checkpoints: [Checkpoint]) -> [CGPoint] {
    let coords = checkpoints.compactMap { cp -> (lat: Double, lng: Double)? in
        guard let coordinate = cp.wgsLatLng else { return nil }
        let lat = coordinate.lat
        let lng = coordinate.lng
        return (lat, lng)
    }
    guard coords.count >= 2 else { return [] }
    let minLat = coords.map(\.lat).min()!
    let maxLat = coords.map(\.lat).max()!
    let minLng = coords.map(\.lng).min()!
    let maxLng = coords.map(\.lng).max()!
    let latSpan = max(maxLat - minLat, 0.0001)
    let lngSpan = max(maxLng - minLng, 0.0001)
    return coords.map { coord in
        CGPoint(x: (coord.lng - minLng) / lngSpan, y: 1 - (coord.lat - minLat) / latSpan)
    }
}

/// 轨迹预览：起点(粉) + 轨迹 + 终点；颜色可配置(卡片白底用黑色轨迹)
struct TrackPreview: View {
    let unitPoints: [CGPoint]
    let trackRect: CGRect
    let startDot: CGPoint
    let endDot: CGPoint
    let dotSize: CGFloat
    var trackColor: Color = Color.white
    var startColor: Color = Theme.success
    var endColor: Color = Color.white
    /// 没有真实轨迹时用虚线画路线示意
    var dashed: Bool = false
    /// 赛道缩略图用方块收尾，和起点圆点形成明确的方向层级
    var endSquare: Bool = false

    private var start: CGPoint {
        guard let first = unitPoints.first else { return startDot }
        return CGPoint(x: trackRect.minX + first.x * trackRect.width,
                       y: trackRect.minY + first.y * trackRect.height)
    }

    private var end: CGPoint {
        guard let last = unitPoints.last else { return endDot }
        return CGPoint(x: trackRect.minX + last.x * trackRect.width,
                       y: trackRect.minY + last.y * trackRect.height)
    }

    /// 只有起终点两个点时插一个侧向中点，避免画成一条直线(未配图的路线大多如此)
    private var displayPoints: [CGPoint] {
        if unitPoints.isEmpty { return TrackShape.fallbackUnit }
        guard unitPoints.count == 2 else { return unitPoints }
        let a = unitPoints[0]
        let b = unitPoints[1]
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = max(sqrt(dx * dx + dy * dy), 0.0001)
        let bend: CGFloat = 0.14
        let offset = CGPoint(x: -dy / length * bend, y: dx / length * bend)
        return [a, CGPoint(x: mid.x + offset.x, y: mid.y + offset.y), b]
    }

    var body: some View {
        ZStack {
            TrackShape(points: displayPoints, endInset: endSquare ? dotSize * 0.62 : 0)
                .stroke(trackColor, style: StrokeStyle(
                    lineWidth: dotSize * 0.29,
                    lineCap: .round,
                    lineJoin: .round,
                    dash: dashed ? [6, 6] : []
                ))
                // Shape 自己不知道 trackRect:必须显式约束到这个区域，否则会按整张卡片铺满
                .frame(width: trackRect.width, height: trackRect.height)
                .position(x: trackRect.midX, y: trackRect.midY)
            Circle()
                .fill(startColor)
                .frame(width: dotSize, height: dotSize)
                .position(start)
            if endSquare {
                // 实心方块在 8pt 时只剩一个黑块，像渲染错误；
                // 改成描边方框，既有「终点」语义，又能看清是图形而不是脏点。
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .stroke(endColor, lineWidth: max(1.6, dotSize * 0.22))
                    .frame(width: dotSize, height: dotSize)
                    .position(end)
            } else {
                Circle()
                    .fill(endColor)
                    .frame(width: dotSize, height: dotSize)
                    .position(end)
            }
        }
    }
}

private struct TrackShape: Shape {
    let points: [CGPoint]
    /// 终点画成描边方框时，轨迹线要停在方框外沿：否则 8pt 的方框里会多出一截
    /// 白色圆头，看起来像方框里被画了一道斜线。
    var endInset: CGFloat = 0

    /// 无坐标时的示例轨迹(左下 → 右上，对应设计稿里的轨迹线)
    static let fallbackUnit: [CGPoint] = [
        CGPoint(x: 0.08, y: 0.92),
        CGPoint(x: 0.32, y: 0.86),
        CGPoint(x: 0.42, y: 0.58),
        CGPoint(x: 0.68, y: 0.46),
        CGPoint(x: 0.92, y: 0.12),
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard points.count >= 2 else { return path }

        func mapped(_ point: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + point.x * rect.width,
                    y: rect.minY + point.y * rect.height)
        }
        var pts = points.map(mapped)
        guard pts.count >= 2 else { return path }
        if endInset > 0, pts.count >= 2 {
            let last = pts[pts.count - 1]
            let prev = pts[pts.count - 2]
            let dx = last.x - prev.x
            let dy = last.y - prev.y
            let len = max(sqrt(dx * dx + dy * dy), 0.0001)
            let inset = min(endInset, len * 0.9)
            pts[pts.count - 1] = CGPoint(x: last.x - dx / len * inset,
                                         y: last.y - dy / len * inset)
        }
        path.move(to: pts[0])
        // Catmull-Rom → 贝塞尔：过点平滑，不会像二次曲线那样在手柄处打折
        for index in 0..<(pts.count - 1) {
            let p0 = pts[max(index - 1, 0)]
            let p1 = pts[index]
            let p2 = pts[index + 1]
            let p3 = pts[min(index + 2, pts.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

/// 路线图：后台上传的 map_url(高清 PNG)优先显示；无图时回退画线轨迹，
/// 保证旧数据与未配图路线仍正常展示。图片按卡片比例填满裁剪。
struct RouteMapImage: View {
    let route: Route
    let checkpoints: [Checkpoint]
    let trackRect: CGRect
    let startDot: CGPoint
    let endDot: CGPoint
    let dotSize: CGFloat
    var trackColor: Color = Color.white
    var startColor: Color = Theme.success
    var endColor: Color = Color.white
    /// 全屏黑底场景：对上传图做反色(白底→黑底、黑线→白线),贴合「黑底白色纯路线」设计
    var invertImage: Bool = false

    var body: some View {
        if let urlString = route.mapUrl, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    Group {
                        if invertImage {
                            image.resizable().scaledToFit().clipped().colorInvert()
                        } else {
                            image.resizable().scaledToFit().clipped()
                        }
                    }
                case .failure:
                    fallback
                case .empty:
                    Color.clear
                        .overlay(ProgressView().tint(invertImage ? .white : Theme.listGray))
                @unknown default:
                    fallback
                }
            }
        } else {
            fallback
        }
    }

    private var fallback: some View {
        TrackPreview(
            unitPoints: trackUnitPoints(checkpoints),
            trackRect: trackRect,
            startDot: startDot,
            endDot: endDot,
            dotSize: dotSize,
            trackColor: trackColor,
            startColor: startColor,
            endColor: endColor
        )
    }
}

/// 可缩放路线图(纯路线感):捏合 1x~8x 缩放、缩放后可拖拽平移、双击 1x↔3x。
/// 矢量画线回退时任意缩放不糊；后台上传图放大到图片分辨率上限为止。
struct ZoomableRouteMap: View {
    let route: Route
    let checkpoints: [Checkpoint]
    let trackRect: CGRect
    let startDot: CGPoint
    let endDot: CGPoint
    let dotSize: CGFloat
    var trackColor: Color = Color.white
    var endColor: Color = Color.white
    var invertImage: Bool = false
    /// 可平移边界用整个地图区的尺寸(默认取 trackRect 尺寸)
    var viewportSize: CGSize? = nil
    var maxScale: CGFloat = 8

    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastScale: CGFloat = 1
    @State private var lastOffset: CGSize = .zero

    private let minScale: CGFloat = 1

    var body: some View {
        RouteMapImage(
            route: route,
            checkpoints: checkpoints,
            trackRect: trackRect,
            startDot: startDot,
            endDot: endDot,
            dotSize: dotSize,
            trackColor: trackColor,
            endColor: endColor,
            invertImage: invertImage
        )
        .contentShape(Rectangle())
        .scaleEffect(scale)
        .offset(offset)
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { value in
                    scale = min(max(lastScale * value, minScale), maxScale)
                }
                .onEnded { _ in
                    lastScale = scale
                    clampOffset()
                }
        )
        .simultaneousGesture(
            DragGesture()
                .onChanged { value in
                    guard scale > 1.001 else { return }
                    offset = clamped(
                        CGSize(width: lastOffset.width + value.translation.width,
                               height: lastOffset.height + value.translation.height)
                    )
                }
                .onEnded { _ in
                    lastOffset = offset
                }
        )
        .simultaneousGesture(
            TapGesture(count: 2)
                .onEnded {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        if scale > 1.01 {
                            scale = 1
                            offset = .zero
                        } else {
                            scale = 3
                        }
                        lastScale = scale
                        lastOffset = offset
                    }
                }
        )
    }

    private func clamped(_ proposed: CGSize) -> CGSize {
        let size = viewportSize ?? trackRect.size
        let maxX = max(0, size.width * (scale - 1) / 2)
        let maxY = max(0, size.height * (scale - 1) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }

    private func clampOffset() {
        offset = clamped(offset)
        lastOffset = offset
    }
}

/// 全屏路线查看：点路线图进入。黑底 + 白色纯路线(品牌风格),
/// 手指捏合缩放 / 双击缩放复位 / 缩放后拖拽平移；矢量画线任意放大不糊。
struct RouteMapFullscreenView: View {
    let route: Route
    let checkpoints: [Checkpoint]
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WellwayMapLayer.storageKey)
    private var mapLayerRawValue = WellwayMapLayer.standard.rawValue

    @State private var camera: MapCameraPosition = .automatic
    @State private var roadCoordinates: [CLLocationCoordinate2D] = []

    private var mapLayer: WellwayMapLayer {
        WellwayMapLayer(rawValue: mapLayerRawValue) ?? .standard
    }

    private var routeHaloColor: Color {
        mapLayer.usesLightBasemap ? Color.white.opacity(0.92) : Color.black.opacity(0.62)
    }

    private var routeLineColor: Color {
        mapLayer.usesLightBasemap ? Color(white: 0.10) : .white
    }

    private var checkpointCoordinates: [CLLocationCoordinate2D] {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { $0.mapCoordinate }
    }

    private var checkpointWGS: [CLLocationCoordinate2D] {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { $0.wgsCoordinate }
    }

    private var displayCoordinates: [CLLocationCoordinate2D] {
        roadCoordinates.count >= 2 ? roadCoordinates : checkpointCoordinates
    }

    var body: some View {
        ZStack {
            Map(position: $camera) {
                if displayCoordinates.count >= 2 {
                    MapPolyline(coordinates: displayCoordinates)
                        .stroke(routeHaloColor, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: displayCoordinates)
                        .stroke(routeLineColor, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                }

                ForEach(Array(checkpointCoordinates.enumerated()), id: \.offset) { index, coordinate in
                    Annotation("", coordinate: coordinate, anchor: .center) {
                        checkpointMarker(index: index, total: checkpointCoordinates.count)
                    }
                }
            }
            .mapStyle(mapLayer.mapStyle)
            .environment(\.colorScheme, mapLayer.colorScheme)
            .id(mapLayer)
            .mapControlVisibility(.hidden)
            .ignoresSafeArea()

            LinearGradient(
                colors: [Color.black.opacity(0.78), Color.black.opacity(0.30), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 210)
            .frame(maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)

            LinearGradient(
                colors: [.clear, Color.black.opacity(0.64)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 220)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.black.opacity(0.42))
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(CardPressStyle(scale: 0.94))
                    .accessibilityLabel("关闭")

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
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.black.opacity(0.42))
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("地图图层")
                    .accessibilityValue(mapLayer.title)
                }
                .padding(.horizontal, 15)
                .padding(.top, 7)

                Text(route.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    // 全屏地图顶部只有一行预算：长名最多折两行，再多就截断，
                    // 否则会把返回按钮和底部「返回路线详情」挤出可视区
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                    .padding(.top, 26)
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 1)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("返回路线详情")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: 200, height: 48)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(SolidPressStyle())

                Text("双指缩放，拖动地图")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.56))
                    .padding(.top, 14)
                    .padding(.bottom, 24)
                    .allowsHitTesting(false)
            }
        }
        .statusBarHidden()
        .task {
            await loadRoadRoute()
        }
        .onAppear {
            let fallback = checkpointCoordinates
            guard fallback.count >= 2 else { return }
            camera = .region(fittedRegion(for: fallback))
        }
    }

    private func checkpointMarker(index: Int, total: Int) -> some View {
        let isStart = index == 0
        let isEnd = index == total - 1
        let background: Color = isStart
            ? Theme.success
            : (isEnd ? .white : .black.opacity(0.88))
        let foreground: Color = isStart ? .white : (isEnd ? .black : .white)
        let label = isStart ? "起" : (isEnd ? "终" : "\(index + 1)")
        let spoken = isStart ? "起点" : (isEnd ? "终点" : "第 \(index + 1) 个途经点")
        return Text(label)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(foreground)
            .frame(width: 24, height: 24)
            .background(background)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
    }

    /// 全览优先使用真实道路算路，失败时退回途经点连线，保证页面始终可用。
    private func loadRoadRoute() async {
        let points = checkpointWGS
        guard points.count >= 2 else { return }

        let simplified = await RoadRouteService.route(through: points)
        guard !Task.isCancelled, simplified.count >= 2 else { return }
        await MainActor.run {
            roadCoordinates = simplified
            camera = .region(fittedRegion(for: simplified))
        }
    }

    private func fittedRegion(for coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let lats = coordinates.map(\.latitude)
        let lngs = coordinates.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLng = lngs.min(), let maxLng = lngs.max() else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737),
                                      span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08))
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                            longitude: (minLng + maxLng) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.7, 0.012),
                                    longitudeDelta: max((maxLng - minLng) * 1.7, 0.012))
        return MKCoordinateRegion(center: center, span: span)
    }
}

// MARK: - 加载骨架屏

struct RouteSkeletonList: View {
    var dark = false

    var body: some View {
        let block = dark ? Theme.darkCard : Theme.lightField
        let line = dark ? Theme.darkMeta.opacity(0.18) : Theme.cardStroke
        return ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { _ in
                    // 与真实路线卡同构：16:9 全宽地图/封面，标题与元信息悬浮在右下。
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .fill(block)

                        VStack(alignment: .trailing, spacing: 7) {
                            line
                                .frame(width: 124, height: 14)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                            line
                                .frame(width: 164, height: 10)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        }
                        .padding(.trailing, 16)
                        .padding(.bottom, 16)
                    }
                    .frame(height: 120)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 120)
        }
        .scrollDisabled(true)
        .background(Color.white)
        .accessibilityHidden(true)
    }
}


/// 路线列表卡：路线页与「我的收藏」共用，避免两处视觉和压暗逻辑各写一遍。
struct RouteListCard: View {
    let route: Route
    let checkpoints: [Checkpoint]
    let subtitle: String
    let accessibilityLabel: String
    let isFavorite: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.white

            RouteThumbnailView(route: route, checkpoints: checkpoints)

            // 浅色地图/封面统一往右侧渐隐到白色，让深色文字始终有稳定的承托。
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0), location: 0.26),
                    .init(color: .white.opacity(0.72), location: 0.54),
                    .init(color: .white.opacity(0.96), location: 0.76),
                    .init(color: .white, location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .allowsHitTesting(false)

            VStack(alignment: .trailing, spacing: 3) {
                Text(route.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                // 选路线时"在哪、多远"是决策信息，保留一行副标题
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .padding(.trailing, 16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 120)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .overlay(alignment: .topTrailing) {
            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.92))
                    .clipShape(Circle())
                    .shadow(color: Color.black.opacity(0.10), radius: 4, y: 1)
                    .padding(10)
                    .accessibilityHidden(true)
            }
        }
    }
}


// MARK: - 路线缩略图（上传封面 / 赛道轨迹）

/// 列表与出发页共用：后台上传封面优先；没有封面时使用浅色真实地图快照。
/// 地图尚未返回时只画浅色底和真实打卡点轨迹，不再使用深色示意图。
struct RouteThumbnailView: View {
    let route: Route
    let checkpoints: [Checkpoint]
    /// 文字浮在右侧时给赛道留出左半屏；文字在图片下方时赛道居中
    var reservesTextArea: Bool = true
    /// 出发页把路线名和元信息压在卡片底部时，把赛道整体上移，
    /// 避免起终点标记落进渐变与文字区域。
    var reservesBottomArea: Bool = false
    var loadsRemoteImage: Bool = true
    @AppStorage(WellwayMapLayer.storageKey)
    private var mapLayerRawValue = WellwayMapLayer.standard.rawValue

    /// 后台上传的封面：下载完成后必须写回状态，否则首帧渲染不会刷新
    @State private var coverImage: UIImage?
    /// 没有封面时用真实地图快照，而不是深色赛道示意图。
    @State private var mapImage: UIImage?

    private var mapLayer: WellwayMapLayer {
        WellwayMapLayer(rawValue: mapLayerRawValue) ?? .standard
    }

    private var remoteURL: URL? {
        // map_url 是整页导出的旧路线图：铺满会把两端裁掉，也会盖住起终点标记。
        // 这类路线直接画打卡点轨迹，卡片才算「赛道缩略图」，和赛历风格一致。
        guard loadsRemoteImage, !invertsMapImage else { return nil }
        return route.displayImageURL
    }

    private var downloadedCover: UIImage? {
        if let coverImage { return coverImage }
        guard let remoteURL else { return nil }
        return RouteCoverPhotoLoader.shared.cached(remoteURL)
    }

    /// 老路线的 map_url 是白底黑线的路线图；反色后与深色赛道卡统一。
    private var invertsMapImage: Bool {
        let cover = route.coverImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let map = route.mapUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return cover.isEmpty && !map.isEmpty
    }

    private var unitPoints: [CGPoint] {
        trackUnitPoints(checkpoints.sorted { $0.seq < $1.seq })
    }

    private var trackWGS: [CLLocationCoordinate2D] {
        checkpoints
            .sorted { $0.seq < $1.seq }
            .compactMap { $0.wgsCoordinate }
    }

    private func mapTaskKey(_ size: CGSize) -> String {
        let rounded = trackWGS.map {
            "\(Int(($0.latitude * 100_000).rounded())):\(Int(($0.longitude * 100_000).rounded()))"
        }.joined(separator: ",")
        return "\(mapLayer.rawValue)-\(Int(size.width.rounded()))x\(Int(size.height.rounded()))-\(rounded)"
    }

    private func trackRect(in size: CGSize) -> CGRect {
        if reservesTextArea {
            return CGRect(
                x: size.width * 0.075,
                y: size.height * 0.18,
                width: size.width * 0.50,
                height: size.height * 0.64
            )
        }
        if reservesBottomArea {
            return CGRect(
                x: size.width * 0.12,
                y: size.height * 0.06,
                width: size.width * 0.76,
                height: size.height * 0.45
            )
        }
        return CGRect(
            x: size.width * 0.12,
            y: size.height * 0.16,
            width: size.width * 0.76,
            height: size.height * 0.68
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let rect = trackRect(in: size)

            ZStack {
                mapLayer.usesLightBasemap ? Theme.bandBackground : Theme.darkBackground

                if let mapImage {
                    Image(uiImage: mapImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    // 地图/封面都还没回来时先给浅色底 + 深色轨迹，
                    // 占位本身是完整的设计，不会出现一块黑。
                    TrackPreview(
                        unitPoints: unitPoints,
                        trackRect: rect,
                        startDot: CGPoint(x: rect.minX, y: rect.maxY),
                        endDot: CGPoint(x: rect.maxX, y: rect.minY),
                        dotSize: max(13, size.height * 0.12),
                        trackColor: mapLayer.usesLightBasemap ? Theme.textPrimary : .white,
                        startColor: Theme.success,
                        endColor: mapLayer.usesLightBasemap ? Theme.textPrimary : .white
                    )
                }

                if let downloadedCover {
                    Image(uiImage: downloadedCover)
                        .resizable()
                        .scaledToFill()
                }
            }
            .task(id: mapTaskKey(size)) {
                guard downloadedCover == nil, trackWGS.count >= 2 else { return }
                let road = await RoadRouteService.route(through: trackWGS)
                guard !Task.isCancelled else { return }
                mapImage = await RouteSnapshotRenderer.render(
                    track: road,
                    size: size,
                    layer: mapLayer
                )
            }
        }
        .clipped()
        .task(id: remoteURL) {
            guard let remoteURL else { return }
            let image: UIImage?
            if let cached = RouteCoverPhotoLoader.shared.cached(remoteURL) {
                image = cached
            } else {
                image = await RouteCoverPhotoLoader.shared.image(for: remoteURL)
            }
            guard let image else { return }
            coverImage = image
        }
    }
}

/// 路线卡地图底图：真实 MapKit 快照 + 深色轨迹，浅色底保证卡片永远不是黑的。
private enum RouteSnapshotRenderer {
    private static let cache = NSCache<NSString, UIImage>()

    static func render(
        track: [CLLocationCoordinate2D],
        size: CGSize,
        layer: WellwayMapLayer
    ) async -> UIImage? {
        guard track.count >= 2, size.width >= 24, size.height >= 24 else { return nil }
        let lats = track.map(\.latitude)
        let lngs = track.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLng = lngs.min(), let maxLng = lngs.max() else { return nil }

        let key = cacheKey(track: track, size: size, layer: layer)
        if let hit = cache.object(forKey: key) { return hit }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLng + maxLng) / 2
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max((maxLat - minLat) * 1.36, 0.008),
            longitudeDelta: max((maxLng - minLng) * 1.36, 0.008)
        )

        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: center, span: span)
        options.size = size
        options.scale = max(UIScreen.main.scale, 2)
        options.preferredConfiguration = layer.mapConfiguration
        options.traitCollection = UITraitCollection(userInterfaceStyle: layer.interfaceStyle)
        options.showsBuildings = false
        options.pointOfInterestFilter = .excludingAll

        guard let snapshot = try? await withCheckedThrowingContinuation({ (continuation: CheckedContinuation<MKMapSnapshotter.Snapshot, Error>) in
            MKMapSnapshotter(options: options).start(with: .global(qos: .userInitiated)) { snap, error in
                if let snap {
                    continuation.resume(returning: snap)
                } else {
                    continuation.resume(throwing: error ?? URLError(.unknown))
                }
            }
        }) else { return nil }

        let points = track.map { snapshot.point(for: $0) }
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            snapshot.image.draw(in: CGRect(origin: .zero, size: size))
            guard let start = points.first, let end = points.last else { return }

            let path = UIBezierPath()
            path.move(to: start)
            for point in points.dropFirst() { path.addLine(to: point) }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round

            let haloColor = layer.usesLightBasemap
                ? UIColor.white.withAlphaComponent(0.92)
                : UIColor.black.withAlphaComponent(0.62)
            let lineColor = layer.usesLightBasemap
                ? UIColor(white: 0.10, alpha: 0.92)
                : UIColor.white.withAlphaComponent(0.95)
            let ringColor = layer.usesLightBasemap
                ? UIColor.white
                : UIColor.black.withAlphaComponent(0.62)

            haloColor.setStroke()
            path.lineWidth = 6
            path.stroke()
            lineColor.setStroke()
            path.lineWidth = 2.6
            path.stroke()

            drawDot(start, color: UIColor(red: 0.98, green: 0.16, blue: 0.32, alpha: 1), radius: 4.5, ringColor: ringColor)
            drawDot(end, color: layer.usesLightBasemap ? UIColor(white: 0.10, alpha: 1) : .white, radius: 3.8, ringColor: ringColor)
        }
        cache.setObject(image, forKey: key)
        return image
    }

    private static func cacheKey(
        track: [CLLocationCoordinate2D],
        size: CGSize,
        layer: WellwayMapLayer
    ) -> NSString {
        var hasher = Hasher()
        hasher.combine(layer.rawValue)
        hasher.combine(Int(size.width.rounded()))
        hasher.combine(Int(size.height.rounded()))
        hasher.combine(track.count)
        for point in track {
            hasher.combine(Int64((point.latitude * 1_000_000).rounded()))
            hasher.combine(Int64((point.longitude * 1_000_000).rounded()))
        }
        return "snapshot-\(hasher.finalize())" as NSString
    }

    private static func drawDot(_ point: CGPoint, color: UIColor, radius: CGFloat, ringColor: UIColor) {
        ringColor.setFill()
        UIBezierPath(ovalIn: CGRect(x: point.x - radius - 1.6, y: point.y - radius - 1.6,
                                    width: (radius + 1.6) * 2, height: (radius + 1.6) * 2)).fill()
        color.setFill()
        UIBezierPath(ovalIn: CGRect(x: point.x - radius, y: point.y - radius,
                                    width: radius * 2, height: radius * 2)).fill()
    }
}

