import SwiftUI
import AppKit

struct Device: Codable, Identifiable, Hashable {
    let id, original, home, room, model, category: String
    var name: String
    let online, hidden: Bool
    var permitted: Bool
    var favorite: Bool

    var artwork: (String, Color) {
        switch category {
        case "light": return ("lamp.desk.fill", .ochre)
        case "purifier": return ("drop.fill", .ocean)
        case "air-purifier": return ("wind", .jade)
        case "speaker": return ("hifispeaker.fill", .iris)
        case "tv": return ("tv", .iris)
        case "sensor": return ("thermometer.medium", .ochre)
        case "humidifier": return ("humidifier.and.droplets.fill", .ocean)
        case "vacuum": return ("fan.fill", .jade)
        case "printer": return ("printer.fill", .iris)
        case "heater": return ("heater.vertical.fill", .ochre)
        default:
            if model.contains("router") || model.contains("repeater") { return ("wifi.router.fill", .jade) }
            if model.contains("scales") { return ("scalemass.fill", .iris) }
            if model.contains("toothbrush") { return ("mouth", .ocean) }
            return ("switch.2", .jade)
        }
    }
}

struct Property: Codable, Identifiable, Hashable {
    let key, name, label, text: String
    let control: String?
    let current: Int?
    let limits: [Int]?
    let unit: String?
    var id: String { key + name }
}

struct Vehicle: Codable, Identifiable, Hashable {
    let id, original, state, charging: String
    var name: String
    let battery, limit, power, remaining, inside, outside: Double?
    let locked, sentry, ac: Bool?
    let chargeTime, climateTime, vehicleTime: Double?
    let error: String?

    var lockLabel: String { locked.map { $0 ? "已上锁" : "未上锁" } ?? "车锁未知" }
    var climateLabel: String { ac.map { $0 ? "空调开启" : "空调关闭" } ?? "空调未知" }
    var oldest: Double? { [vehicleTime, chargeTime, climateTime].compactMap { $0 }.min() }
}

struct Response: Decodable {
    let error, warning, listSource, source, region, code: String?
    let connected, canControl, directRetry: Bool?
    let listTime, savedTime, time: Double?
    let via: String?
    let devices: [Device]?
    let cars: [Vehicle]?
    let fleetConfigured: Bool?
    let device: Device?
    let properties: [Property]?
    let applied, unchanged: Bool?
}

func number(_ n: Double?, _ unit: String = "") -> String {
    guard let n else { return "—" }
    return n.formatted(.number.precision(.fractionLength(0...1))) + unit
}

func timeText(_ time: Double?, full: Bool = false) -> String {
    guard let time else { return "时间未知" }
    let date = Date(timeIntervalSince1970: time)
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    if !Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) { f.dateFormat = "yyyy-MM-dd HH:mm" }
    else if full || !Calendar.current.isDateInToday(date) { f.dateFormat = "M月d日 HH:mm" }
    else { f.dateFormat = "HH:mm" }
    return f.string(from: date)
}

enum Page: Hashable {
    case overview, favorites, car, home(String), settings
    var title: String {
        switch self {
        case .overview: "总览"
        case .favorites: "我的收藏"
        case .car: "车库"
        case .home(let home): home
        case .settings: "接入与设置"
        }
    }
}

struct HubError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum Bridge {
    static func run(_ args: [String]) async throws -> Response {
        try await Task.detached(priority: .userInitiated) {
            guard let executable = Bundle.main.url(forResource: "qiju", withExtension: nil) else {
                throw HubError(message: "未找到栖居命令行，请重新安装。")
            }
            let process = Process()
            let pipe = Pipe()
            process.executableURL = executable
            process.arguments = args + ["--json"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { throw HubError(message: "无法启动本机接入工具。") }
            let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 85, execute: deadline)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            deadline.cancel()
            guard let result = try? JSONDecoder().decode(Response.self, from: data) else {
                throw HubError(message: "读取超时或接入环境不可用。请检查米家和特斯拉的本机接入。")
            }
            if let error = result.error, !(args.first == "list" && result.code == "disconnected") { throw HubError(message: error) }
            return result
        }.value
    }
}

@MainActor final class Hub: ObservableObject {
    @Published var page: Page = .overview
    @Published var devices: [Device] = []
    @Published var cars: [Vehicle] = []
    @Published var loadingMi = false
    @Published var connected = false
    @Published var region: String?
    @Published var showLogin = false
    private var inventoryRequest = UUID()
    private var lastChange: Date?
    @Published var loadingCar = false
    @Published var fleetConfigured = false
    @Published var miError: String?
    @Published var carError: String?
    @Published var warning: String?
    @Published var alert: String?
    @Published var selected: Device?
    @Published var miTime: Double?
    @Published var savedTime: Double?
    @Published var recent: [String: String] = [:]
    var listLabel: String {
        if !connected { return loadingMi ? "正在读取…" : "未登录" }
        return (listSource == "cloud" ? (directRetry ? "米家云 · 直连重试" : "米家云") : "本机清单") + " · " + timeText(savedTime)
    }
    var oldList: Bool { connected && listSource == "local" && Date().timeIntervalSince1970 - (savedTime ?? 0) > 3600 * 24 }
    func remember(_ result: Response?) {
        guard let result, let device = result.device, let props = result.properties else { return }
        let priority = ["environment.relative-humidity", "light.on", "speaker.volume", "humidifier.on",
                        "water-purifier.tds-out", "environment.temperature", "air-purifier.on", "fan.on"]
        let chosen = priority.compactMap { name in props.first { $0.name == name } }.first
        if let p = chosen { recent[device.id] = p.label + " " + p.text + " · " + timeText(result.time) }
    }
    func syncLocalNames() {
        guard MiBridge.production else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DeviceHub-Open/aliases.json")
        guard let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String:String].self, from: data) else { return }
        for i in devices.indices {
            let name = names[devices[i].id] ?? devices[i].original
            if name != devices[i].name { devices[i].name = name }
        }
        for i in cars.indices {
            let name = names[cars[i].id] ?? cars[i].original
            if name != cars[i].name { cars[i].name = name }
        }
    }
    func syncFavorites() {
        guard MiBridge.production else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/DeviceHub-Open/favorites.json")
        guard !devices.isEmpty, let data = try? Data(contentsOf: url),
              let ids = try? JSONDecoder().decode(Set<String>.self, from: data) else { return }
        if devices.contains(where: { $0.favorite != ids.contains($0.id) }) {
            devices = devices.map { d in var next = d; next.favorite = ids.contains(d.id); return next }
            if !rooms.contains(room) { room = "" }
        }
    }
    @Published var carTime: Double?
    @Published var listSource = "local"
    @Published var directRetry = false
    @Published var liveIDs: Set<String> = []
    @Published var updating: Set<String> = []
    @Published var room = ""
    @Published var query = ""
    @Published var showHidden = UserDefaults.standard.bool(forKey: "includeHidden") {
        didSet { UserDefaults.standard.set(showHidden, forKey: "includeHidden") }
    }
    @Published var onlineOnly = false
    var loading: Bool { loadingMi || loadingCar }
    var homes: [String] {
        var seen = Set<String>()
        return devices.map(\.home).filter { seen.insert($0).inserted }
    }
    var shown: [Device] { devices.filter { showHidden || !$0.hidden || $0.favorite } }
    var base: [Device] {
        switch page {
        case .home(let home): return shown.filter { $0.home == home }
        case .favorites: return shown.filter(\.favorite)
        default: return shown
        }
    }
    var rooms: [String] { Array(Set(base.map(\.room))).sorted() }
    var filtered: [Device] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.filter { d in
            (room.isEmpty || d.room == room) && (!onlineOnly || d.online) &&
            (text.isEmpty || [d.name, d.original, d.room, d.home, d.id, d.model].contains { $0.localizedCaseInsensitiveContains(text) })
        }.sorted { ($0.favorite ? 0 : 1, $0.online ? 0 : 1) < ($1.favorite ? 0 : 1, $1.online ? 0 : 1) }
    }
    var onlineCount: Int { shown.filter(\.online).count }
    var quickDevices: [Device] {
        let favorites = devices.filter(\.favorite)
        return Array((favorites.isEmpty ? shown.filter(\.online) : favorites).prefix(5))
    }
    func navigate(_ dest: Page) {
        page = dest
        clearFilter()
    }
    func clearFilter() {
        query = ""
        room = ""
        onlineOnly = false
    }
    func refresh(cloud: Bool = true) {
        loadDevices(cloud: cloud)
        loadCars()
    }
    private func marker() -> Date? {
        guard MiBridge.production else { return nil }
        return try? MiVault.shared.changeMarker.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
    func inventoryChanged() -> Bool { marker() != lastChange }

    private func resetAccount() {
        inventoryRequest = UUID()
        loadingMi = false
        selected = nil
        connected = false
        region = nil
        devices = []
        recent = [:]
        savedTime = nil
        miError = nil
        warning = nil
        miTime = Date().timeIntervalSince1970
        lastChange = marker()
        if case .home = page { navigate(.overview) }
        clearFilter()
    }
    func loginCompleted(region: String) {
        resetAccount()
        self.region = region
        connected = true
        showLogin = false
        navigate(.overview)
        loadDevices(cloud: false, afterLogin: true)
    }
    func logout() {
        guard MiBridge.production else { return }
        do {
            try MiVault.shared.logout()
            resetAccount()
        } catch { alert = MiIssue.explain(error) }
    }
    func allow(_ device: Device, enabled: Bool) throws {
        guard MiBridge.production, let stamp = savedTime, let i = devices.firstIndex(where: { $0.id == device.id })
        else { throw MiIssue.changed }
        try MiVault.shared.permission(id: device.id, enabled: enabled, updated: stamp)
        devices[i].permitted = enabled
        lastChange = marker()
    }

    func acceptListStatus(_ source: String, stamp: Double?, error: String?) {
        let renewed = (stamp ?? 0) > (savedTime ?? 0)
        if source == "cloud" || renewed || error != nil { warning = error }
        listSource = source
        savedTime = stamp
        miError = nil
    }

    func loadDevices(cloud: Bool, afterLogin: Bool = false) {
        guard !loadingMi else { return }
        loadingMi = true
        let job = UUID()
        inventoryRequest = job
        Task {
            defer { if inventoryRequest == job { loadingMi = false } }
            do {
                let r = try await Bridge.run(["list", "--all"] + (cloud ? ["--refresh"] : []))
                guard job == inventoryRequest else { return }
                if r.code == "disconnected" { resetAccount(); return }
                connected = true
                region = r.region
                directRetry = r.directRetry == true
                lastChange = marker()
                devices = r.devices ?? []
                acceptListStatus(afterLogin ? "cloud" : (r.listSource ?? "local"), stamp: r.savedTime, error: r.warning)
                miTime = r.listTime
                syncFavorites()
                syncLocalNames()
                recent = recent.filter { id, _ in devices.contains(where: { $0.id == id && $0.online }) }
                if case .home(let h) = page, !homes.contains(h) { navigate(.overview) }
                if !rooms.contains(room) { room = "" }
            } catch { if job == inventoryRequest { miError = error.localizedDescription } }
        }
    }
    func loadCars(live: String? = nil) {
        guard !loadingCar else { return }
        loadingCar = true
        Task {
            defer { loadingCar = false }
            do {
                let r = try await Bridge.run(["car"] + (live.map { ["--live", "--id", $0] } ?? []))
                fleetConfigured = r.fleetConfigured == true
                let records = r.cars ?? []
                if let live, let first = records.first, let index = cars.firstIndex(where: { $0.id == live }) {
                    if let error = first.error { throw HubError(message: error) }
                    cars[index] = first; liveIDs.insert(live)
                } else { cars = records; liveIDs.removeAll() }
                syncLocalNames()
                carTime = Date().timeIntervalSince1970
                carError = nil
            } catch { carError = error.localizedDescription }
        }
    }
    func toggleFavorite(_ d: Device) {
        guard !updating.contains(d.id), !loadingMi else { return }
        updating.insert(d.id)
        Task {
            defer { updating.remove(d.id) }
            do {
                let r = try await Bridge.run(["favorite", d.id, d.favorite ? "off" : "on"])
                if let record = r.device, let i = devices.firstIndex(where: { $0.id == d.id }) { devices[i] = record }
                if !rooms.contains(room) { room = "" }
            } catch { alert = error.localizedDescription }
        }
    }
}
