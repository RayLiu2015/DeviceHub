import Foundation
import CryptoKit

// Read-only Fleet API. No web app credentials, refresh tokens or configurable hosts.
enum FleetRegion: String, Codable, CaseIterable {
    case cn, na, eu

    var origin: String {
        switch self {
        case .cn: return "https://fleet-api.prd.cn.vn.cloud.tesla.cn"
        case .na: return "https://fleet-api.prd.na.vn.cloud.tesla.com"
        case .eu: return "https://fleet-api.prd.eu.vn.cloud.tesla.com"
        }
    }
    var title: String {
        switch self {
        case .cn: return "中国大陆"
        case .na: return "北美及其他亚太地区"
        case .eu: return "欧洲、中东和非洲"
        }
    }
}

struct FleetAccess: Codable {
    let region: FleetRegion
    let token: String

    var isValid: Bool {
        (16...16384).contains(token.utf8.count)
            && token.utf8.allSatisfy { (33...126).contains($0) }
    }
}

enum FleetIssue: Error {
    case unavailable, invalid, unauthorized, forbidden, unknownCar, ambiguous, offline, network
    case missingCache, unsupported, rateLimited, unexpected, billing

    var message: String {
        switch self {
        case .unavailable: return "无法读取车辆授权，请解锁钥匙串或在设置中重新接入。"
        case .invalid: return "请只填写 Fleet API 访问令牌，检查地区和令牌格式。"
        case .unauthorized: return "车辆授权无效或已过期，请在「接入与设置」更新访问令牌。"
        case .forbidden: return "没有车辆读取权限，请核对授权范围和地区。"
        case .unknownCar: return "未找到这辆车，请先用 qiju car 核对车辆短 ID。"
        case .ambiguous: return "在线查询仅限一辆车，请用 --id 指定车辆短 ID。"
        case .offline: return "车辆未在线，已跳过在线查询。可去掉 --live 查看缓存。"
        case .network: return "车辆查询未完成，请检查网络或授权地区。"
        case .missingCache: return "车辆暂无可用的上报缓存。"
        case .unsupported: return "车辆暂不支持读取上报缓存。"
        case .rateLimited: return "车辆查询过于频繁，请稍后再试。"
        case .unexpected: return "车辆返回的数据不完整，请稍后重试。"
        case .billing: return "请在 Tesla 开发者后台核对 Fleet API 计费设置。"
        }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct FleetQuery: Codable {
    let id: String?
    let live: Bool
}

// Decode only the three display groups. Raw responses, free-form names, VINs and routes
// are never handed to the UI, the CLI, a cache or an MCP client.
struct FleetSnapshot: Codable {
    struct Charge: Codable {
        let battery_level, charge_limit_soc, charger_power, time_to_full_charge, timestamp: Double?
        private(set) var charging_state: String?
        mutating func sanitize() {
            if let charging_state, !["Charging", "Complete", "Disconnected", "Stopped", "Starting", "NoPower"].contains(charging_state) {
                self.charging_state = nil
            }
        }
    }
    struct Climate: Codable {
        let is_climate_on: Bool?
        let inside_temp, outside_temp, timestamp: Double?
    }
    struct VehicleState: Codable {
        let locked, sentry_mode: Bool?
        let timestamp: Double?
    }
    var charge_state: Charge?
    let climate_state: Climate?
    let vehicle_state: VehicleState?
}

struct FleetItem: Encodable {
    let id: String
    let state: String
    let data: FleetSnapshot?
    let error: String?
}

struct FleetReply: Encodable {
    let configured: Bool
    let items: [FleetItem]
}

private struct FleetEnvelope<T: Decodable>: Decodable { let response: T }

struct FleetReader {
    private struct Entry: Decodable {
        let vin: String
        let state: String?
        var id: String {
            "car-" + SHA256.hash(data: Data(vin.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        }
    }
    typealias Transport = (URLRequest) async throws -> (Data, Int)

    private static func fetch(_ request: URLRequest) async throws -> (Data, Int) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 18
        let client = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (body, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, response.url == request.url else { throw FleetIssue.network }
        return (body, http.statusCode)
    }

    private let access: FleetAccess
    private let send: Transport
    init(access: FleetAccess, send: Transport? = nil) {
        self.access = access
        self.send = send ?? Self.fetch
    }

    private func read<T: Decodable>(_ suffix: String = "", cache: Bool = false) async throws -> T {
        guard access.isValid, let url = URL(string: access.region.origin + "/api/1/vehicles" + suffix)
        else { throw FleetIssue.invalid }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 14)
        request.httpMethod = "GET"
        request.setValue("Bearer " + access.token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let result: (Data, Int)
        do { result = try await send(request) } catch { throw FleetIssue.network }
        switch result.1 {
        case 200: break
        case 401: throw FleetIssue.unauthorized
        case 402: throw FleetIssue.billing
        case 403: throw FleetIssue.forbidden
        case 404 where cache: throw FleetIssue.missingCache
        case 412 where cache: throw FleetIssue.unsupported
        case 429: throw FleetIssue.rateLimited
        default: throw FleetIssue.network
        }
        guard result.0.count <= 4 * 1024 * 1024,
              let envelope = try? JSONDecoder().decode(FleetEnvelope<T>.self, from: result.0)
        else { throw FleetIssue.unexpected }
        return envelope.response
    }

    func query(_ options: FleetQuery) async throws -> FleetReply {
        if let id = options.id, id.count != 16 || id.range(of: "^car-[0-9a-f]{12}$", options: .regularExpression) == nil {
            throw FleetIssue.unknownCar
        }
        let vehicles: [Entry] = try await read()
        guard vehicles.allSatisfy({ $0.vin.utf8.count == 17 && $0.vin.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil }),
              Set(vehicles.map(\.id)).count == vehicles.count else { throw FleetIssue.unexpected }
        let selected = vehicles.filter { options.id == nil || options.id == $0.id }
        if options.id != nil && selected.isEmpty { throw FleetIssue.unknownCar }
        if options.live && selected.count != 1 { throw selected.isEmpty ? FleetIssue.unknownCar : FleetIssue.ambiguous }
        var result: [FleetItem] = []
        for car in selected {
            let state: String = ["online", "asleep", "offline"].first(where: { $0 == (car.state ?? "") }) ?? "unknown"
            if options.live && state != "online" { throw FleetIssue.offline }
            let path = options.live
                ? "vehicle_data?endpoints=charge_state%3Bclimate_state%3Bvehicle_state"
                : "vehicle_data_cached"
            do {
                var snapshot: FleetSnapshot = try await read("/" + car.vin + "/" + path, cache: !options.live)
                guard snapshot.charge_state != nil || snapshot.climate_state != nil || snapshot.vehicle_state != nil
                else { throw FleetIssue.unexpected }
                snapshot.charge_state?.sanitize()
                result.append(FleetItem(id: car.id, state: state, data: snapshot, error: nil))
            } catch let e as FleetIssue {
                switch e {
                case .unauthorized, .forbidden, .billing, .rateLimited: throw e
                default: result.append(FleetItem(id: car.id, state: state, data: nil, error: e.message))
                }
            }
        }
        return FleetReply(configured: true, items: result)
    }
}
