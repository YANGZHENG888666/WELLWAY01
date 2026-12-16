import SwiftUI

/// 设计稿全页画廊：把 Figma 全部页面 1:1 静态还原，供验收与后续逐页接入逻辑
struct DesignGalleryView: View {
    private let screens = DesignGallery.allScreens

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(screens) { screen in
                        NavigationLink {
                            DesignScreenPreview(screen: screen)
                        } label: {
                            VStack(spacing: 6) {
                                Image(uiImage: screen.image)
                                    .resizable()
                                    .aspectRatio(375 / 812, contentMode: .fit)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                            .stroke(Theme.cardStroke, lineWidth: 1)
                                    )
                                Text(screen.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.black)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0xf7/255, green: 0xf7/255, blue: 0xf8/255))
            .navigationTitle("设计稿页面")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// 全屏 1:1 预览(等宽缩放适配屏幕)
struct DesignScreenPreview: View {
    let screen: DesignScreen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image(uiImage: screen.image)
                .resizable()
                .aspectRatio(375 / 812, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .padding(12)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(screen.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
        }
    }
}

/// 旧版单页组件清单。保留为内部对照，`-components` 现在进入下方的新目录页。
private struct LegacyComponentGalleryView: View {
    @State private var chipIndex = 0
    @State private var segment = "全部"
    @State private var checkboxOn = true
    @State private var radioIndex = 0
    @State private var expanded = true
    @State private var showDialog = false
    @State private var showSheet = false
    @State private var showFullScreen = false
    @State private var showBanner = true
    @State private var query = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    section("操作") {
                        card {
                            VStack(spacing: 8) {
                                Button("主行动") {}
                                    .buttonStyle(WellwayButtonStyle(.primary))
                                Button("次行动") {}
                                    .buttonStyle(WellwayButtonStyle(.secondary))
                                Button("文字行动") {}
                                    .buttonStyle(WellwayButtonStyle(.tertiary, size: .medium))
                                Button("危险行动") {}
                                    .buttonStyle(WellwayButtonStyle(.destructive, size: .medium))
                                Button("不可用") {}
                                    .buttonStyle(WellwayButtonStyle(.secondary, size: .medium))
                                    .disabled(true)
                            }
                        }
                    }

                    section("输入与控制") {
                        card {
                            VStack(spacing: 14) {
                                TextField("搜索路线、地点", text: $query)
                                    .font(.system(size: 14))
                                    .textFieldStyle(.plain)
                                    .wellwaySearchFieldStyle()

                                HStack {
                                    DesignSegmentedControl(options: ["全部", "同向", "对向"], selection: $segment)
                                    Spacer(minLength: 0)
                                }

                                WellwayCheckbox(isOn: $checkboxOn, title: "参与附近骑行动态", subtitle: "只上报区域与在线状态，不公开精确位置")
                                WellwayRadio(isOn: Binding(
                                    get: { radioIndex == 0 },
                                    set: { if $0 { radioIndex = 0 } }
                                ), title: "最短路线")
                                WellwayRadio(isOn: Binding(
                                    get: { radioIndex == 1 },
                                    set: { if $0 { radioIndex = 1 } }
                                ), title: "少红绿灯")
                            }
                        }
                    }

                    section("筛选 Chip") {
                        HStack(spacing: 8) {
                            ForEach(Array(["全部", "近郊", "城区"].enumerated()), id: \.offset) { index, title in
                                WellwayChip(title: title, isSelected: chipIndex == index) {
                                    withAnimation(Motion.chip) { chipIndex = index }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }

                    section("数据展示") {
                        card {
                            VStack(alignment: .leading, spacing: 16) {
                                WellwayProgressBar(value: 0.62)
                                HStack(spacing: 8) {
                                    WellwayStatusPill(text: "进行中", kind: .accent)
                                    WellwayStatusPill(text: "已完成", kind: .positive)
                                    WellwayStatusPill(text: "注意", kind: .warning)
                                    Spacer(minLength: 0)
                                }
                                WellwayKeyValueRow(label: "本次里程", value: "42.1 km")
                                WellwayKeyValueRow(label: "平均速度", value: "38 km/h")
                            }
                        }
                    }

                    section("数据与表格") {
                        WellwayTable(
                            columns: ["路段", "里程", "均速"],
                            rows: [
                                ["城区段", "8.4 km", "26"],
                                ["山路", "21.7 km", "41"],
                                ["返程", "12.0 km", "35"]
                            ]
                        )
                    }

                    section("反馈与状态") {
                        card {
                            VStack(spacing: 12) {
                                if showBanner {
                                    WellwayBanner(
                                        kind: .warning,
                                        title: "山区路段有阵风",
                                        message: "出发前检查护具与胎压。",
                                        onDismiss: {
                                            withAnimation(Motion.banner) { showBanner = false }
                                        }
                                    )
                                }
                                WellwaySnackbar(text: "路线已添加到出发页", icon: "checkmark")
                                Button("打开弹窗") { showDialog = true }
                                    .buttonStyle(WellwayButtonStyle(.secondary, size: .medium))
                                Button("打开底部 Sheet") { showSheet = true }
                                    .buttonStyle(WellwayButtonStyle(.tertiary, size: .medium))
                                Button("打开全屏模态框") { showFullScreen = true }
                                    .buttonStyle(WellwayButtonStyle(.tertiary, size: .medium))
                            }
                        }
                    }

                    section("界面元素") {
                        card {
                            VStack(spacing: 4) {
                                WellwayListItem(
                                    title: "导航偏好",
                                    subtitle: "少走高速、避开拥堵",
                                    showsChevron: true
                                )
                                WellwayListItem(
                                    title: "隐私与位置",
                                    subtitle: "仅骑行中上报区域状态",
                                    compact: true,
                                    showsChevron: true
                                )
                            }
                        }
                    }

                    section("导航") {
                        card {
                            VStack(spacing: 4) {
                                NavigationLink {
                                    GalleryNavigationDestination()
                                } label: {
                                    WellwayListItem(
                                        title: "进入二级页面",
                                        subtitle: "系统返回手势与导航栏保持一致",
                                        showsChevron: true
                                    )
                                }
                                .buttonStyle(.plain)

                                Button {
                                    showFullScreen = true
                                } label: {
                                    WellwayListItem(
                                        title: "全屏流程",
                                        subtitle: "用关闭按钮结束，不展示返回箭头",
                                        showsChevron: true
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    section("展开与折叠") {
                        card {
                            WellwayAccordion(
                                title: "本次行程信息",
                                subtitle: "08:10 出发 · 预计 1 小时 20 分",
                                isExpanded: $expanded
                            ) {
                                VStack(spacing: 4) {
                                    WellwayKeyValueRow(label: "剩余里程", value: "18.6 km")
                                    WellwayKeyValueRow(label: "途经", value: "3 个打卡点")
                                }
                            }
                        }
                    }

                    section("定位点") {
                        HStack(spacing: 20) {
                            VStack(spacing: 8) {
                                WellwayLocationPuck(mode: .consumer)
                                Text("Consumer")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            VStack(spacing: 8) {
                                WellwayLocationPuck(mode: .navigation, heading: 32, size: .small)
                                Text("Navigation")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .background(Theme.darkBackground)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
                    }
                }
                .padding(16)
                .padding(.bottom, 40)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("组件规范")
            .navigationBarTitleDisplayMode(.inline)
        }
        .wellwayDialog(
            isPresented: $showDialog,
            title: "关注这位骑手？",
            message: "关注后，下次在路线上偶遇会收到提醒。",
            buttons: [
                WellwayDialogButton(title: "继续关注", role: .primary, action: {}),
                WellwayDialogButton(title: "我再想想", role: .plain, action: {})
            ]
        )
        .sheet(isPresented: $showSheet) {
            VStack(alignment: .leading, spacing: 16) {
                Text("底部 Sheet")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("用于路线筛选、行程详情等需要覆盖部分地图的次级流程。")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
                Button("完成") { showSheet = false }
                    .buttonStyle(WellwayButtonStyle(.primary))
            }
            .padding(20)
            .presentationDetents([.medium])
            .presentationCornerRadius(Radius.sheet)
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $showFullScreen) {
            GalleryFullScreenFlow {
                showFullScreen = false
            }
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            content()
        }
    }

    @ViewBuilder
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .stroke(Theme.cardStroke, lineWidth: 1)
            }
    }
}

// MARK: - 组件目录

private enum GalleryCategory: String, CaseIterable, Identifiable {
    case actions = "操作"
    case inputs = "输入与控制"
    case data = "数据展示"
    case feedback = "反馈与状态"
    case elements = "界面元素"
    case navigation = "导航"
    case tables = "数据与表格"

    var id: String { rawValue }

    var symbolName: String? {
        switch self {
        case .actions: return "hand.tap"
        case .inputs: return "slider.horizontal.3"
        case .data: return "chart.bar.xaxis"
        case .feedback: return "bell.badge"
        case .elements: return "rectangle.stack"
        case .navigation: return nil
        case .tables: return "tablecells"
        }
    }

    var summary: String {
        switch self {
        case .actions:
            return "语义、尺寸与按压反馈。"
        case .inputs:
            return "搜索、筛选和二元选择。"
        case .data:
            return "进度、状态、指标与定位点。"
        case .feedback:
            return "提示、浮层与阻塞决策。"
        case .elements:
            return "卡片、列表、空态、Sheet 与全屏流程。"
        case .navigation:
            return "层级跳转与覆盖式流程。"
        case .tables:
            return "紧凑、可扫描的表格数据。"
        }
    }

    var componentCount: Int {
        switch self {
        case .actions: return 4
        case .inputs: return 6
        case .data: return 4
        case .feedback: return 4
        case .elements: return 5
        case .navigation: return 4
        case .tables: return 2
        }
    }
}

private struct GalleryCatalogEntry: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String?
    let category: GalleryCategory?

    var isLocked: Bool { category == nil }
}

struct ComponentGalleryView: View {
    private let entries: [GalleryCatalogEntry] = [
        GalleryCatalogEntry(
            id: "tracking",
            title: "状态与跟踪",
            subtitle: "定位、实时状态与轨迹跟踪 · 规范整理中",
            icon: "scope",
            category: nil
        ),
        GalleryCatalogEntry(
            id: "actions",
            title: "操作",
            subtitle: "按钮、图标按钮与主次行动层级",
            icon: GalleryCategory.actions.symbolName,
            category: .actions
        ),
        GalleryCatalogEntry(
            id: "inputs",
            title: "输入与控制",
            subtitle: "搜索、分段、Chip、选择与展开控件",
            icon: GalleryCategory.inputs.symbolName,
            category: .inputs
        ),
        GalleryCatalogEntry(
            id: "data",
            title: "数据展示",
            subtitle: "进度、状态、指标与地图定位点",
            icon: GalleryCategory.data.symbolName,
            category: .data
        ),
        GalleryCatalogEntry(
            id: "feedback",
            title: "反馈与状态",
            subtitle: "Banner、Snackbar、Dialog 与失败重试",
            icon: GalleryCategory.feedback.symbolName,
            category: .feedback
        ),
        GalleryCatalogEntry(
            id: "elements",
            title: "界面元素",
            subtitle: "卡片、列表、空态、Sheet 与全屏模态",
            icon: GalleryCategory.elements.symbolName,
            category: .elements
        ),
        GalleryCatalogEntry(
            id: "navigation",
            title: "导航",
            subtitle: "层级跳转、返回手势与覆盖式流程",
            icon: GalleryCategory.navigation.symbolName,
            category: .navigation
        ),
        GalleryCatalogEntry(
            id: "tables",
            title: "数据与表格",
            subtitle: "紧凑表头、行数据与对齐规则",
            icon: GalleryCategory.tables.symbolName,
            category: .tables
        )
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("WELLWAY 组件库")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                        Text("按语义查找组件，进入分类查看可交互预览。")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, WellwayLayout.pageMargin)
                    .padding(.top, 4)

                    VStack(spacing: 10) {
                        ForEach(entries) { entry in
                            if let category = entry.category {
                                NavigationLink {
                                    ComponentCategoryView(initial: category)
                                } label: {
                                    GalleryCatalogRow(entry: entry)
                                }
                                .buttonStyle(CardPressStyle(scale: 0.985))
                            } else {
                                GalleryCatalogRow(entry: entry)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityHint("该分类仍在整理，暂不可进入")
                            }
                        }
                    }
                    .padding(.horizontal, WellwayLayout.pageMargin)

                    Text("组件尺寸、圆角、颜色与动效均来自同一套 Theme / Radius / Motion 令牌。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                        .padding(.horizontal, WellwayLayout.pageMargin)
                        .padding(.top, 2)
                }
                .padding(.bottom, 40)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("组件")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}

@ViewBuilder
private func galleryIcon(_ symbolName: String?, size: CGFloat, weight: Font.Weight = .semibold) -> some View {
    if let symbolName = symbolName {
        Image(systemName: symbolName)
            .font(.system(size: size, weight: weight))
    } else {
        WellwayNavArrow()
            .frame(width: size + 1, height: size)
    }
}

private struct GalleryCatalogRow: View {
    let entry: GalleryCatalogEntry

    var body: some View {
        HStack(spacing: 14) {
            galleryIcon(entry.icon, size: 18, weight: .medium)
                .foregroundStyle(entry.isLocked ? Theme.textTertiary : Theme.textPrimary)
                .frame(width: 44, height: 44)
                .background(entry.isLocked ? Theme.bandBackground : Theme.lightField)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(entry.isLocked ? Theme.textTertiary : Theme.textPrimary)
                Text(entry.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if entry.isLocked {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("锁定")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Theme.bandBackground)
                .clipShape(Capsule())
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.chevron)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 76)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
        .opacity(entry.isLocked ? 0.68 : 1)
    }
}

private struct ComponentCategoryView: View {
    @State private var selection: GalleryCategory

    init(initial: GalleryCategory) {
        _selection = State(initialValue: initial)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GalleryCategoryTabs(selection: $selection)

                VStack(alignment: .leading, spacing: 4) {
                    Text(selection.rawValue)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(selection.summary)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, WellwayLayout.pageMargin)

                GalleryCategoryContent(category: selection)
            }
            .padding(.top, 4)
            .padding(.bottom, 40)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("组件")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GalleryCategoryTabs: View {
    @Binding var selection: GalleryCategory

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(GalleryCategory.allCases) { category in
                    let selected = category == selection
                    Button {
                        withAnimation(Motion.chip) { selection = category }
                    } label: {
                        HStack(spacing: 6) {
                            galleryIcon(category.symbolName, size: 11)
                            Text(category.rawValue)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(selected ? Color.white : Theme.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(selected ? Theme.textPrimary : Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay {
                            if !selected {
                                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                    .stroke(Theme.cardStroke, lineWidth: 1)
                            }
                        }
                    }
                    .buttonStyle(CardPressStyle(scale: 0.96))
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, WellwayLayout.pageMargin)
        }
    }
}

private struct GalleryCategoryContent: View {
    let category: GalleryCategory

    @ViewBuilder
    var body: some View {
        switch category {
        case .actions: GalleryActionsGrid()
        case .inputs: GalleryInputsGrid()
        case .data: GalleryDataGrid()
        case .feedback: GalleryFeedbackGrid()
        case .elements: GalleryElementsGrid()
        case .navigation: GalleryNavigationGrid()
        case .tables: GalleryTablesGrid()
        }
    }
}

private enum GalleryMetrics {
    static let columns = [
        GridItem(.adaptive(minimum: 280), spacing: 12)
    ]
}

private struct GalleryGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: GalleryMetrics.columns, spacing: 12) {
            content()
        }
        .padding(.horizontal, WellwayLayout.pageMargin)
    }
}

private struct GalleryPreviewCard<Content: View>: View {
    let title: String
    let caption: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
                .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132, alignment: .center)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.bandBackground)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(caption)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.card)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        }
    }
}

// MARK: - 操作

private struct GalleryActionsGrid: View {
    @State private var didTap = false

    var body: some View {
        GalleryGrid {
            GalleryPreviewCard(title: "主次行动", caption: "黑底白字仅给一屏唯一重动作") {
                VStack(spacing: 8) {
                    Button(didTap ? "已开始" : "开始骑行") {
                        withAnimation(Motion.quick) { didTap.toggle() }
                    }
                    .buttonStyle(WellwayButtonStyle(.primary, size: .medium))
                    Button("查看路线") {}
                        .buttonStyle(WellwayButtonStyle(.secondary, size: .medium))
                }
            }

            GalleryPreviewCard(title: "尺寸层级", caption: "52 / 44 / 36 / 28pt，统一 12pt 圆角") {
                VStack(spacing: 7) {
                    Text("52")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(Theme.textPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    Text("44")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Theme.lightField)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    Text("36")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(Theme.lightField)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
            }

            GalleryPreviewCard(title: "图标按钮", caption: "视觉 44pt，命中区扩到 48pt") {
                HStack(spacing: 12) {
                    Button {} label: { Image(systemName: "location.fill") }
                        .buttonStyle(WellwayIconButtonStyle(surface: .light))
                    Button {} label: { Image(systemName: "square.and.arrow.up") }
                        .buttonStyle(WellwayIconButtonStyle(surface: .solidWhite))
                }
            }

            GalleryPreviewCard(title: "行动状态", caption: "危险动作和不可用状态都有明确外观") {
                VStack(spacing: 8) {
                    Button("删除记录") {}
                        .buttonStyle(WellwayButtonStyle(.destructive, size: .medium))
                    Button("不可用") {}
                        .buttonStyle(WellwayButtonStyle(.secondary, size: .medium))
                        .disabled(true)
                }
            }
        }
    }
}

// MARK: - 输入与控制

private struct GalleryInputsGrid: View {
    @State private var query = ""
    @State private var segment = "全部"
    @State private var chipIndex = 0
    @State private var checkboxOn = true
    @State private var radioIndex = 0
    @State private var expanded = true
    @State private var autoMatch = true

    var body: some View {
        GalleryGrid {
            GalleryPreviewCard(title: "搜索", caption: "44pt 高，浅灰填充，12pt 圆角") {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    TextField("搜索路线、地点", text: $query)
                        .font(.system(size: 13))
                        .textFieldStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity)
                .wellwaySearchFieldStyle()
            }

            GalleryPreviewCard(title: "分段控件", caption: "36pt 轨道，30pt 黑色选中片") {
                DesignSegmentedControl(options: ["全部", "同向", "对向"], selection: $segment)
                    .scaleEffect(0.92)
            }

            GalleryPreviewCard(title: "筛选 Chip", caption: "36pt 高，选中反色，不只靠颜色表意") {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(Array(["全部", "近郊", "城区"].enumerated()), id: \.offset) { index, title in
                            WellwayChip(title: title, isSelected: chipIndex == index) {
                                withAnimation(Motion.chip) { chipIndex = index }
                            }
                        }
                    }
                    .scaleEffect(0.88)
                }
            }

            GalleryPreviewCard(title: "复选与单选", caption: "22pt 标记，整行 48pt 触控") {
                VStack(spacing: 0) {
                    WellwayCheckbox(isOn: $checkboxOn, title: "参与附近动态")
                    WellwayRadio(isOn: Binding(
                        get: { radioIndex == 0 },
                        set: { if $0 { radioIndex = 0 } }
                    ), title: "最短路线")
                }
                .scaleEffect(0.88)
            }

            GalleryPreviewCard(title: "展开 / 折叠", caption: "标题行最低 56pt，chevron 旋转") {
                WellwayAccordion(
                    title: "本次行程",
                    subtitle: "08:10 出发",
                    isExpanded: $expanded
                ) {
                    WellwayKeyValueRow(label: "剩余", value: "18.6 km")
                }
                .scaleEffect(0.9)
            }

            GalleryPreviewCard(title: "Switch", caption: "二元状态，改动立即生效") {
                Toggle(isOn: $autoMatch) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动匹配")
                            .font(.system(size: 14, weight: .medium))
                        Text("仅骑行中生效")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .tint(Theme.textPrimary)
            }
        }
    }
}

// MARK: - 数据展示

private struct GalleryDataGrid: View {
    var body: some View {
        GalleryGrid {
            GalleryPreviewCard(title: "进度条", caption: "6pt Capsule，单一语义色") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("62%")
                            .font(NumericType.display(24))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer(minLength: 4)
                        Text("24.8 km")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    WellwayProgressBar(value: 0.62)
                }
            }

            GalleryPreviewCard(title: "状态胶囊", caption: "12pt semibold，24pt 高，10% 语义色底") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        WellwayStatusPill(text: "进行中", kind: .accent)
                        WellwayStatusPill(text: "已完成", kind: .positive)
                    }
                    HStack(spacing: 6) {
                        WellwayStatusPill(text: "注意", kind: .warning)
                        WellwayStatusPill(text: "失败", kind: .negative)
                    }
                }
                .scaleEffect(0.9)
            }

            GalleryPreviewCard(title: "键值行", caption: "最小 40pt 高，标签与值明确分层") {
                VStack(spacing: 0) {
                    WellwayKeyValueRow(label: "本次里程", value: "42.1 km")
                    WellwayKeyValueRow(label: "平均速度", value: "38 km/h")
                    WellwayKeyValueRow(label: "骑行时间", value: "1 小时 12 分")
                }
                .scaleEffect(0.9)
            }

            GalleryPreviewCard(title: "定位点", caption: "Consumer 44 / Navigation 36·54·72") {
                HStack(spacing: 18) {
                    WellwayLocationPuck(mode: .consumer, heading: 18)
                    WellwayLocationPuck(mode: .navigation, heading: 32, size: .small)
                }
                .frame(maxWidth: .infinity, minHeight: 112)
                .background(Theme.darkBackground)
                .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
        }
    }
}

// MARK: - 反馈与状态

private struct GalleryFeedbackGrid: View {
    @State private var showBanner = true
    @State private var showDialog = false

    var body: some View {
        GalleryGrid {
            GalleryPreviewCard(title: "Banner", caption: "常驻内容流，可关闭、只带一个动作") {
                Group {
                    if showBanner {
                        WellwayBanner(
                            kind: .warning,
                            title: "山区路段有阵风",
                            message: "出发前检查护具。",
                            onDismiss: {
                                withAnimation(Motion.banner) { showBanner = false }
                            }
                        )
                    } else {
                        Button("恢复提示") {
                            withAnimation(Motion.banner) { showBanner = true }
                        }
                        .buttonStyle(WellwayButtonStyle(.secondary, size: .small))
                    }
                }
                .scaleEffect(0.9)
            }

            GalleryPreviewCard(title: "Snackbar", caption: "浮在内容上，短暂反馈，不占文档流") {
                WellwaySnackbar(text: "路线已添加到出发页")
                    .scaleEffect(0.9)
            }

            GalleryPreviewCard(title: "Dialog", caption: "阻塞决策，最多两个明确出口") {
                Button {
                    showDialog = true
                } label: {
                    VStack(spacing: 8) {
                        Text("关注这位骑手？")
                            .font(.system(size: 14, weight: .semibold))
                        HStack(spacing: 6) {
                            Text("继续关注")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(Theme.textPrimary)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("我再想想")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(Theme.lightField)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .padding(12)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .stroke(Theme.cardStroke, lineWidth: 1)
                    }
                }
                .buttonStyle(CardPressStyle(scale: 0.97))
            }

            GalleryPreviewCard(title: "Inline Refresh", caption: "有旧数据时非阻塞提示，并保留重试") {
                InlineRefreshNotice(message: "刷新失败，正在显示上次数据") {}
                    .scaleEffect(0.84)
            }
        }
        .wellwayDialog(
            isPresented: $showDialog,
            title: "关注这位骑手？",
            message: "关注后，下次在路线上偶遇会收到提醒。",
            buttons: [
                WellwayDialogButton(title: "继续关注", role: .primary, action: {}),
                WellwayDialogButton(title: "我再想想", role: .plain, action: {})
            ]
        )
    }
}

// MARK: - 界面元素

private struct GalleryElementsGrid: View {
    @State private var showSheet = false
    @State private var showFullScreen = false

    var body: some View {
        GalleryGrid {
            GalleryPreviewCard(title: "内容卡", caption: "媒体 24pt 圆角，内容 12pt 圆角") {
                VStack(spacing: 0) {
                    Image("MapCardPoster")
                        .resizable()
                        .scaledToFill()
                        .frame(height: 62)
                        .frame(maxWidth: .infinity)
                        .clipped()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("山野环线")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        HStack(spacing: 5) {
                            Text("收藏")
                                .font(.system(size: 9, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                                .background(Theme.lightField)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("现在出发 →")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                                .background(Theme.textPrimary)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(8)
                }
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .stroke(Theme.cardStroke, lineWidth: 1)
                }
            }

            GalleryPreviewCard(title: "全屏模态框", caption: "关闭按钮结束，不展示返回箭头") {
                Button {
                    showFullScreen = true
                } label: {
                    GalleryPhoneMock(mode: .fullScreen)
                }
                .buttonStyle(CardPressStyle(scale: 0.97))
            }

            GalleryPreviewCard(title: "底部 Sheet", caption: "覆盖部分地图，拖拽指示器常驻") {
                Button {
                    showSheet = true
                } label: {
                    GalleryPhoneMock(mode: .sheet)
                }
                .buttonStyle(CardPressStyle(scale: 0.97))
            }

            GalleryPreviewCard(title: "列表行", caption: "标准 64 / 紧凑 48，chevron 只表示下一级") {
                VStack(spacing: 0) {
                    WellwayListItem(
                        title: "导航偏好",
                        subtitle: "少走高速、避开拥堵",
                        compact: true,
                        showsChevron: true
                    )
                    WellwayListItem(
                        title: "隐私与位置",
                        subtitle: "仅骑行中上报区域",
                        compact: true,
                        showsChevron: true
                    )
                }
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }

            GalleryPreviewCard(title: "空态", caption: "说法 + 一个明确下一步，不只告知“没有”") {
                DesignEmptyState(
                    icon: "point.topleft.down.curvedto.point.bottomright.up",
                    title: "还没有路线",
                    message: "选择一条路线后开始骑行。",
                    actionTitle: "选择路线",
                    action: {}
                )
                .scaleEffect(0.72)
            }
        }
        .sheet(isPresented: $showSheet) {
            VStack(alignment: .leading, spacing: 16) {
                Text("分享本次行程")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("用于路线筛选、行程详情等需要覆盖部分地图的次级流程。")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
                Button("完成") { showSheet = false }
                    .buttonStyle(WellwayButtonStyle(.primary))
            }
            .padding(20)
            .presentationDetents([.medium])
            .presentationCornerRadius(Radius.sheet)
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $showFullScreen) {
            GalleryFullScreenFlow { showFullScreen = false }
        }
    }
}

private enum GalleryPhoneMode {
    case fullScreen
    case sheet
}

private struct GalleryPhoneMock: View {
    let mode: GalleryPhoneMode

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.textPrimary)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.background)
                .padding(3)

            VStack(spacing: 0) {
                HStack {
                    Text(mode == .fullScreen ? "行程详情" : "地图")
                        .font(.system(size: 7, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                    Image(systemName: "xmark")
                        .font(.system(size: 6, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)

                Spacer(minLength: 0)

                if mode == .sheet {
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule()
                            .fill(Theme.chevron)
                            .frame(width: 18, height: 2)
                        Text("分享本次行程")
                            .font(.system(size: 8, weight: .semibold))
                        Text("生成路线长图")
                            .font(.system(size: 6))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
                    .background(Theme.card)
                    .clipShape(UnevenRoundedRectangle(
                        topLeadingRadius: 10,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 10,
                        style: .continuous
                    ))
                } else {
                    VStack(spacing: 5) {
                        Circle()
                            .fill(Theme.lightField)
                            .frame(width: 20, height: 20)
                            .overlay {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(Theme.textPrimary)
                            }
                        Text("骑行已完成")
                            .font(.system(size: 8, weight: .semibold))
                        Text("42.1 km")
                            .font(NumericType.display(10))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(width: 80, height: 116)
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }
}

// MARK: - 导航

private struct GalleryNavigationGrid: View {
    @State private var showFullScreen = false
    @State private var showSheet = false

    var body: some View {
        GalleryGrid {
            GalleryPreviewCard(title: "层级跳转", caption: "整行可点，chevron 只用于进入下一级") {
                NavigationLink {
                    GalleryNavigationDestination()
                } label: {
                    WellwayListItem(
                        title: "进入二级页面",
                        subtitle: "返回手势与导航栏一致",
                        showsChevron: true,
                        leading: {
                            Image(systemName: "arrow.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: 28, height: 28)
                                .background(Theme.lightField)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        },
                        trailing: { EmptyView() }
                    )
                }
                .buttonStyle(RowPressStyle())
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .scaleEffect(0.9)
            }

            GalleryPreviewCard(title: "全屏流程", caption: "不可被部分覆盖的流程，用关闭按钮结束") {
                Button("打开全屏流程") { showFullScreen = true }
                    .buttonStyle(WellwayButtonStyle(.secondary, size: .small))
            }

            GalleryPreviewCard(title: "底部 Sheet", caption: "次级流程，保留地图上下文") {
                Button("打开底部 Sheet") { showSheet = true }
                    .buttonStyle(WellwayButtonStyle(.secondary, size: .small))
            }

            GalleryPreviewCard(title: "导航栏", caption: "标题 17 semibold，返回动作固定左侧") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text("路线详情")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text("正文从标题下方开始")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .sheet(isPresented: $showSheet) {
            VStack(alignment: .leading, spacing: 16) {
                Text("路线筛选")
                    .font(.system(size: 20, weight: .bold))
                Text("覆盖地图底部，保留当前页面上下文。")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
                Button("完成") { showSheet = false }
                    .buttonStyle(WellwayButtonStyle(.primary))
            }
            .padding(20)
            .presentationDetents([.medium])
            .presentationCornerRadius(Radius.sheet)
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $showFullScreen) {
            GalleryFullScreenFlow { showFullScreen = false }
        }
    }
}

// MARK: - 数据与表格

private struct GalleryTablesGrid: View {
    var body: some View {
        GalleryGrid {
            GalleryPreviewCard(title: "基础表格", caption: "11pt 表头，40pt 行高，正文 13pt") {
                WellwayTable(
                    columns: ["路段", "均速"],
                    rows: [
                        ["城区段", "26"],
                        ["山路", "41"],
                        ["返程", "35"]
                    ]
                )
                .scaleEffect(0.86)
            }

            GalleryPreviewCard(title: "数据对齐", caption: "数值右对齐并使用等宽数字") {
                VStack(spacing: 0) {
                    WellwayKeyValueRow(label: "1 月", value: "328 km")
                    WellwayKeyValueRow(label: "2 月", value: "412 km")
                    WellwayKeyValueRow(label: "3 月", value: "286 km")
                }
                .padding(.horizontal, 6)
            }
        }
    }
}

private struct GalleryNavigationDestination: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("二级页面")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
            Text("导航栏、返回手势和页面背景由同一套导航容器负责。")
                .font(.system(size: 15))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(WellwayLayout.pageMargin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("导航")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GalleryFullScreenFlow: View {
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(WellwayIconButtonStyle(surface: .light))
                .accessibilityLabel("关闭")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, WellwayLayout.pageMargin)
            .padding(.top, 8)

            Spacer(minLength: 0)
            VStack(spacing: 10) {
                Text("全屏模态框")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("用于骑行总结、地图回看等不可被部分覆盖的流程。")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            Spacer(minLength: 0)

            Button("完成", action: onClose)
                .buttonStyle(WellwayButtonStyle(.primary))
                .padding(.horizontal, WellwayLayout.pageMargin)
                .padding(.bottom, 12)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// 设计稿页面清单(从 Resources/DesignScreens 加载，mapping.json 提供中文名)
struct DesignScreen: Identifiable {
    let id: String
    let name: String
    var image: UIImage {
        guard let url = bundleURL(id, ext: "png") else {
            debugLog("image url nil:", id)
            return UIImage()
        }
        guard let img = UIImage(contentsOfFile: url.path) else {
            debugLog("UIImage load failed:", id, "path:", url.path)
            return UIImage()
        }
        return img
    }
}

/// 兼容两种打包方式：DesignScreens 子目录 或 展平到 Bundle 根目录
private func bundleURL(_ name: String, ext: String) -> URL? {
    if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "DesignScreens") {
        return url
    }
    return Bundle.main.url(forResource: name, withExtension: ext)
}

private func debugLog(_ items: Any...) {
    let msg = "[DesignGallery] " + items.map { String(describing: $0) }.joined(separator: " ")
    #if DEBUG
    print(msg)
    #endif
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    let logURL = docs.appendingPathComponent("gallery_debug.log")
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile()
        h.write((msg + "\n").data(using: .utf8)!)
        try? h.close()
    } else {
        try? (msg + "\n").data(using: .utf8)?.write(to: logURL)
    }
}

enum DesignGallery {
    static let allScreens: [DesignScreen] = {
        let url = bundleURL("mapping", ext: "json")
        debugLog("mapping url:", url as Any)
        guard let url, let data = try? Data(contentsOf: url) else {
            debugLog("mapping data load failed, bundle path:", Bundle.main.bundlePath)
            return []
        }
        debugLog("mapping data bytes:", data.count)
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let map = obj as? [String: String] else {
            debugLog("mapping JSON parse failed")
            return []
        }
        debugLog("mapping entries:", map.count)
        return map.sorted { $0.key < $1.key }.map { key, name in
            DesignScreen(id: (key as NSString).deletingPathExtension, name: name)
        }
    }()
}
