import Foundation

public struct ValueOption: Codable, Hashable, Sendable { public let value: Int; public let description: String
    public init(value: Int, description: String) { self.value = value; self.description = description } }

public func urnName(_ t: String) -> String { let p = t.split(separator: ":"); return p.count > 3 ? String(p[3]) : t }

public struct SpecProperty: Codable, Hashable, Sendable {
    public let siid: Int, iid: Int
    public let type: String, description: String, format: String
    public let access: [String]
    public let unit: String?
    public let range: [Double]?
    public let options: [ValueOption]?
    public var name: String { urnName(type) }
    public var key: String { "\(siid).\(iid)" }
    public var readable: Bool { access.contains("read") }
    public var writable: Bool { access.contains("write") }
    public var isNumber: Bool { format != "bool" && format != "string" }
    public init(siid: Int, iid: Int, type: String, description: String, format: String, access: [String], unit: String?, range: [Double]?, options: [ValueOption]?) {
        self.siid = siid; self.iid = iid; self.type = type; self.description = description; self.format = format
        self.access = access; self.unit = unit; self.range = range; self.options = options
    }
}
public struct SpecAction: Codable, Hashable, Sendable {
    public let siid: Int, iid: Int
    public let type: String, description: String
    public let inputs: [Int]
    public var name: String { urnName(type) }
    public var key: String { "\(siid).\(iid)" }
}
public struct SpecService: Codable, Hashable, Sendable {
    public let iid: Int
    public let type: String, description: String
    public let properties: [SpecProperty]
    public let actions: [SpecAction]
    public var name: String { urnName(type) }
    public func prop(_ name: String) -> SpecProperty? { properties.first { $0.name == name } }
    public init(iid: Int, type: String, description: String, properties: [SpecProperty], actions: [SpecAction]) {
        self.iid = iid; self.type = type; self.description = description; self.properties = properties; self.actions = actions
    }
}
public struct DeviceSpec: Codable, Hashable, Sendable {
    public let type: String, description: String
    public let services: [SpecService]
    public var name: String { urnName(type) }
    public init(type: String, description: String, services: [SpecService]) { self.type = type; self.description = description; self.services = services }
    public var controlServices: [SpecService] { services.filter { $0.iid != 1 } }
    /// Qiju never asks the device for string properties such as Wi-Fi or account information.
    public var statusProperties: [SpecProperty] {
        let numeric: Set<String> = ["bool", "int8", "int16", "int32", "int64", "uint8", "uint16", "uint32", "uint64", "float", "double"]
        let routerStatus: Set<String> = ["download-speed", "upload-speed", "connected-device-number", "status", "fault", "rssi", "online-time"]
        return controlServices.flatMap { service in
            service.properties.filter { p in
                guard p.readable, numeric.contains(p.format) else { return false }
                if name == "router" || name == "repeater" {
                    return service.name == "router" && routerStatus.contains(p.name)
                }
                let field = p.name.lowercased()
                return !["password", "token", "secret", "ssid", "username", "address", "passcode", "private-key"].contains(where: field.contains)
            }
        }
    }
    public func prop(named n: String) -> SpecProperty? { controlServices.lazy.compactMap { $0.prop(n) }.first }
    public func prop(key: String) -> SpecProperty? { services.flatMap(\.properties).first { $0.key == key } }
    public func action(key: String) -> SpecAction? { services.flatMap(\.actions).first { $0.key == key } }
    public func action(named n: String) -> SpecAction? { services.flatMap(\.actions).first { $0.name == n } }
    /// 主开关：第一个可写的 on 属性
    public var mainOnProperty: SpecProperty? { controlServices.lazy.compactMap { $0.prop("on") }.first { $0.writable && $0.format == "bool" } }

    public static func parse(_ obj: [String: Any]) -> DeviceSpec {
        let services = (obj["services"] as? [[String: Any]] ?? []).map { s -> SpecService in
            let siid = s["iid"] as? Int ?? 0
            let props = (s["properties"] as? [[String: Any]] ?? []).map { p in
                SpecProperty(siid: siid, iid: p["iid"] as? Int ?? 0, type: p["type"] as? String ?? "",
                             description: p["description"] as? String ?? "", format: p["format"] as? String ?? "",
                             access: p["access"] as? [String] ?? [], unit: p["unit"] as? String,
                             range: (p["value-range"] as? [NSNumber])?.map(\.doubleValue),
                             options: (p["value-list"] as? [[String: Any]])?.map {
                                ValueOption(value: ($0["value"] as? NSNumber)?.intValue ?? 0, description: $0["description"] as? String ?? "") })
            }
            let acts = (s["actions"] as? [[String: Any]] ?? []).map { a in
                SpecAction(siid: siid, iid: a["iid"] as? Int ?? 0, type: a["type"] as? String ?? "",
                           description: a["description"] as? String ?? "", inputs: a["in"] as? [Int] ?? [])
            }
            return SpecService(iid: siid, type: s["type"] as? String ?? "", description: s["description"] as? String ?? "", properties: props, actions: acts)
        }
        return DeviceSpec(type: obj["type"] as? String ?? "", description: obj["description"] as? String ?? "", services: services)
    }
}

/// 从 miot-spec.org 拉取并缓存设备规格（可变状态都由 lock 保护）
public final class SpecStore: @unchecked Sendable {
    public static let shared = SpecStore()
    // Public model metadata follows the system route, without account credentials or cookies.
    private static let http: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        return URLSession(configuration: config)
    }()
    private var mem: [String: DeviceSpec] = [:]
    /// 正在下载的规格：同型号的多台设备同时打开时只下载一次
    private var inflight: [String: Task<DeviceSpec?, Error>] = [:]
    private var indexTask: Task<[String: String], Error>?
    private let lock = NSLock()

    public func spec(for model: String) async throws -> DeviceSpec? {
        guard model.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]{0,159}$"#, options: .regularExpression) != nil else { return nil }
        if let s = lock.withLock({ mem[model] }) { return s }
        let file = Paths.specs.appendingPathComponent(model + ".json")
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(DeviceSpec.self, from: d), !s.services.isEmpty {
            lock.withLock { mem[model] = s }; return s
        }
        let task: Task<DeviceSpec?, Error> = lock.withLock {
            if let t = inflight[model] { return t }
            let t = Task { try await self.download(model, to: file) }
            inflight[model] = t; return t
        }
        defer { lock.withLock { inflight[model] = nil } }
        return try await task.value
    }

    private func download(_ model: String, to file: URL) async throws -> DeviceSpec? {
        guard let urn = try await index()[model] else { return nil }
        var c = URLComponents(string: "https://miot-spec.org/miot-spec-v2/instance")!
        c.queryItems = [URLQueryItem(name: "type", value: urn)]
        guard let url = c.url else { throw CloudError.badResponse }
        let (d, r) = try await Self.http.data(from: url)
        if let code = (r as? HTTPURLResponse)?.statusCode, code != 200 { throw CloudError.http(code) }
        guard let obj = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let s = DeviceSpec.parse(obj)
        // 出错时服务器也可能返回 200 + 一段错误 JSON：没有任何服务的规格不缓存，下次再试
        guard s.type == urn, !s.services.isEmpty else { throw CloudError.badResponse }
        try? JSONEncoder().encode(s).write(to: file, options: .atomic)
        lock.withLock { mem[model] = s }
        return s
    }

    private func index() async throws -> [String: String] {
        let task: Task<[String: String], Error> = lock.withLock {
            if let t = indexTask { return t }
            let t = Task { try await Self.loadIndex() }
            indexTask = t; return t
        }
        do { return try await task.value } catch { lock.withLock { indexTask = nil }; throw error }
    }

    private static func loadIndex() async throws -> [String: String] {
        let index = SpecIndexCache(location: Paths.support.appendingPathComponent("model-types.plist"))
        return try await index.resolve(download: fetchModelTypes)
    }

    private static func fetchModelTypes() async throws -> [String: String] {
        let (d, r) = try await http.data(from: URL(string: "https://miot-spec.org/miot-spec-v2/instances?status=all")!)
        if let code = (r as? HTTPURLResponse)?.statusCode, code != 200 { throw CloudError.http(code) }
        let obj = try JSONSerialization.jsonObject(with: d) as? [String: Any] ?? [:]
        var best: [String: (String, Int, Bool)] = [:]
        for i in obj["instances"] as? [[String: Any]] ?? [] {
            guard let m = i["model"] as? String, let t = i["type"] as? String else { continue }
            let v = i["version"] as? Int ?? 0, rel = (i["status"] as? String) == "released"
            if let b = best[m], (b.2 && !rel) || (b.2 == rel && b.1 >= v) { continue }
            best[m] = (t, v, rel)
        }
        let idx = best.mapValues { $0.0 }
        // 空索引不写盘，否则 7 天内所有设备都找不到规格
        guard !idx.isEmpty else { throw CloudError.badResponse }
        return idx
    }
}
