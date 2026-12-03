import Foundation
import Observation

/// 用户从 P房/路线页加入出发页的一条路线。
/// 出发页现在是一个可管理的路线池：同一路线只保留一项，重复添加会更新检查点并置顶。
struct DepartDraftItem: Identifiable, Codable, Hashable {
    let route: Route
    let checkpoints: [Checkpoint]

    var id: Int { route.id }
}

/// 「选择目的地」暂存：把路线带到出发 Tab(第三个 tab)。
/// 数据落在本机，App 重启后仍能保留用户已挑选的路线。
@MainActor
@Observable
final class DepartDraft {
    static let shared = DepartDraft()

    private static let storageKey = "wellway.departDraft.items.v2"

    private(set) var items: [DepartDraftItem] = []
    /// 最近一次添加的路线，用于出发页滚到对应卡片。
    private(set) var lastAddedId: Int?

    private init() {
        load()
    }

    var isEmpty: Bool { items.isEmpty }
    var count: Int { items.count }

    func item(for routeId: Int) -> DepartDraftItem? {
        items.first { $0.route.id == routeId }
    }

    func checkpoints(for routeId: Int) -> [Checkpoint] {
        item(for: routeId)?.checkpoints ?? []
    }

    /// 最近添加的路线移到最前；同路线重复添加时更新检查点，
    /// 避免详情页坐标刷新后出发页仍用旧数据。
    func add(route: Route, checkpoints: [Checkpoint]) {
        let newItem = DepartDraftItem(
            route: route,
            checkpoints: checkpoints.sorted { $0.seq < $1.seq }
        )
        items.removeAll { $0.route.id == route.id }
        items.insert(newItem, at: 0)
        lastAddedId = route.id
        persist()
    }

    func remove(id: Int) {
        items.removeAll { $0.route.id == id }
        if lastAddedId == id {
            lastAddedId = items.first?.route.id
        }
        persist()
    }

    func removeAll() {
        items.removeAll()
        lastAddedId = nil
        persist()
    }

    /// 后台刷新路线信息时同步元数据，但不改变用户排序与当前选择。
    func refreshMetadata(_ updated: [Route]) {
        guard !items.isEmpty, !updated.isEmpty else { return }
        let byId = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        var changed = false
        items = items.map { item in
            guard let latest = byId[item.route.id], latest != item.route else { return item }
            changed = true
            return DepartDraftItem(route: latest, checkpoints: item.checkpoints)
        }
        if changed { persist() }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey) else { return }
        guard let decoded = try? JSONDecoder().decode([DepartDraftItem].self, from: data) else { return }
        var seen = Set<Int>()
        items = decoded.filter { seen.insert($0.route.id).inserted }
        lastAddedId = items.first?.route.id
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}
