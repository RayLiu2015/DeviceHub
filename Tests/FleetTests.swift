// Uses in-memory requests and generated identifiers only. No live accounts or network.
import Foundation

@main struct FleetTests {
    static func main() async throws {
        var calls = [URLRequest]()
        let vin = String(repeating: "Z", count: 17)
        let other = String(repeating: "Y", count: 17)
        let secret = "test-only-" + String(repeating: "x", count: 25)
        var inventory = [["vin": vin, "state": "asleep", "display_name": "private fixture"]]
        var status = 200
        var broken = false
        var snapshot: [String:Any] = [
            "charge_state": ["battery_level":0, "charging_state":"Stopped", "timestamp":1_500_000],
            "climate_state": ["inside_temp":18.5, "is_climate_on":false],
            "vehicle_state": ["locked":false, "sentry_mode":true],
            "drive_state": ["latitude":23, "longitude":22],
            "vin":vin, "location_data":["address":"sample-only"]
        ]
        func reader(_ region: FleetRegion = .cn, token: String? = nil) -> FleetReader {
            FleetReader(access: FleetAccess(region: region, token: token ?? secret)) { request in
                calls.append(request)
                guard let url = request.url else { fatalError() }
                precondition(url.absoluteString.hasPrefix(region.origin + "/api/1/vehicles"))
                precondition(url.scheme == "https" && request.httpMethod == "GET" && request.httpBody == nil)
                precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + secret)
                precondition(!url.absoluteString.contains(secret) && !url.absoluteString.contains("location"))
                if url.path == "/api/1/vehicles" {
                    return (try JSONSerialization.data(withJSONObject:["response":inventory]),200)
                }
                if broken { return (Data("invalid".utf8),200) }
                return (try JSONSerialization.data(withJSONObject:["response":snapshot]),status)
            }
        }
        let cache = FleetQuery(id:nil,live:false)
        let live = FleetQuery(id:nil,live:true)
        func reject(_ want: FleetIssue, _ input: FleetQuery, _ token: String? = nil) async {
            do { _ = try await reader(token:token).query(input); fatalError("Unexpected success") }
            catch let e as FleetIssue { precondition(e.message == want.message) }
            catch { fatalError("An unfiltered error escaped") }
        }
        await reject(.invalid, cache, "line\nbreak")
        await reject(.invalid, cache, secret + "\ninvalid")
        await reject(.unknownCar, FleetQuery(id:vin,live:false))
        precondition(calls.isEmpty)
        for region in FleetRegion.allCases {
            let result = try await reader(region).query(cache)
            let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
            for value in [vin,secret,"location","drive_state","latitude","longitude","address","private fixture"] {
                precondition(!encoded.contains(value))
            }
            let item = result.items[0]
            precondition(item.id.hasPrefix("car-") && item.id.count == 16)
            precondition(item.data?.charge_state?.battery_level == 0 && item.data?.vehicle_state?.locked == false)
            precondition(item.data?.climate_state?.is_climate_on == false && item.data?.charge_state?.timestamp == 1_500_000)
            precondition(calls.count == 2 && calls.last?.url?.lastPathComponent == "vehicle_data_cached")
            calls.removeAll()
        }
        await reject(.offline,live)
        precondition(calls.count == 1)
        calls.removeAll()
        inventory.append(["vin":other,"state":"online"])
        await reject(.ambiguous,live)
        precondition(calls.count == 1)
        let selected = try await reader().query(cache).items[1].id
        calls.removeAll()
        let one = try await reader().query(FleetQuery(id:selected,live:true))
        precondition(one.items.count == 1 && calls.count == 2)
        precondition(calls.last?.url?.path == "/api/1/vehicles/" + other + "/vehicle_data")
        precondition(calls.last?.url?.query?.removingPercentEncoding == "endpoints=charge_state;climate_state;vehicle_state")
        await reject(.unknownCar,FleetQuery(id:"car-000000000000",live:false))
        inventory = [inventory[0]]
        for (http, issue) in [(401,FleetIssue.unauthorized),(403,.forbidden),(429,.rateLimited),(402,.billing)] {
            status = http
            await reject(issue,cache)
        }
        for (http, issue) in [(404,FleetIssue.missingCache),(412,.unsupported),(302,.network),(500,.network)] {
            status = http
            calls.removeAll()
            let result = try await reader().query(cache)
            precondition(result.items.first?.error == issue.message && calls.count == 2)
            precondition(calls.last?.url?.lastPathComponent == "vehicle_data_cached")
        }
        status = 200
        broken = true
        let invalid = try await reader().query(cache)
        precondition(invalid.items.first?.error == FleetIssue.unexpected.message)
        broken = false
        snapshot["charge_state"] = ["charging_state":secret]
        let sanitized = try await reader().query(cache)
        precondition(sanitized.items.first?.data?.charge_state?.charging_state == nil)
        inventory.append(inventory[0])
        await reject(.unexpected,cache)
        inventory = [["vin":"invalid/path","state":"online"]]
        await reject(.unexpected,cache)
        print("Fleet 只读测试通过 · 三个地区、缓存、休眠、选择车辆、异常、敏感字段过滤")
    }
}
