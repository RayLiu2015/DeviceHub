// This executable uses only generated fixtures, an in-memory keychain and a private temporary directory.
import Foundation
import MijiaCore

private final class MemoryKeychain: MiSecrets {
    var saved: Data?
    var reject = false
    func read() throws -> Data? { saved }
    func replace(_ data: Data?) throws {
        if reject { throw MiIssue.keychain }
        saved = data
    }
}

private func state(_ on: Bool, writable: Bool = true, legacy: Bool = false) -> DeviceState {
    let properties = [
        SpecProperty(siid: 2, iid: 1, type: "on", description: "Power", format: "bool",
                     access: writable ? ["read","write"] : ["read"], unit: nil, range: nil, options: nil),
        SpecProperty(siid: 2, iid: 2, type: "brightness", description: "Brightness", format: "uint8",
                     access: ["read","write"], unit: "percentage", range: [10,100,5], options: nil),
        SpecProperty(siid: 2, iid: 3, type: "password", description: "never show", format: "string",
                     access: ["read","write"], unit: nil, range: nil, options: nil),
        SpecProperty(siid: 2, iid: 5, type: "pin-passcode", description: "never request", format: "uint32",
                     access: ["read"], unit: nil, range: nil, options: nil),
        SpecProperty(siid: 2, iid: 4, type: "reset", description: "Reset", format: "bool",
                     access: ["read","write"], unit: nil, range: nil, options: nil)
    ]
    let svc = SpecService(iid: 2, type: "light", description: "Test", properties: properties, actions: [])
    return DeviceState(values: ["2.1": .bool(on), "2.2": .int(40), "2.3": .string("private"), "2.4": .bool(false), "2.5": .int(1234)],
                       spec: DeviceSpec(type: "synthetic", description: "", services: [svc]), legacy: legacy, source: "lan")
}

private final class Light: MiTransport {
    var on = false
    var sends = 0
    var reads = 0
    var fail = false
    var ignore = false
    func read(_ d: MiDevice, session: Session) async throws -> DeviceState {
        reads += 1
        return state(on)
    }
    func send(_ d: MiDevice, session: Session, source: String, property p: SpecProperty, value: PropValue) async throws {
        precondition(p.key == "2.1" && source == "lan" && value == .bool(true))
        sends += 1
        if fail { throw MiIOError.timeout }
        if !ignore { on = true }
    }
}

@main struct MiCoreTests {
    static func reject(_ name: String, _ op: () throws -> Void) {
        do { try op(); fatalError("expected failure: \(name)") } catch {}
    }
    static func check(_ condition: @autoclosure () throws -> Bool, _ name: String) throws {
        guard try condition() else { fatalError("failed: \(name)") }
    }
    static func verifyRoutes() async throws {
        let timeout = URLError(.timedOut)
        let examples: [(String, MiRecord, Bool, Error, Bool)] = [
            ("/v2/homeroom/gethome", [:], true, timeout, true),
            ("/v2/home/home_device_list", [:], true, timeout, true),
            ("/miotspec/prop/get", [:], true, timeout, true),
            ("/home/rpc/test", ["method": "get_prop"], true, timeout, true),
            ("/home/rpc/test", ["method": "set_power"], true, timeout, false),
            ("/miotspec/prop/set", [:], true, timeout, false),
            ("/miotspec/action", [:], true, timeout, false),
            ("/longPolling/loginUrl", [:], true, timeout, false),
            ("/miotspec/prop/get", [:], false, timeout, false),
            ("/miotspec/prop/get", [:], true, CloudError.authExpired, false),
            ("/miotspec/prop/get", [:], true, CloudError.http(426), false),
            ("/miotspec/prop/get", [:], true, CloudError.http(503), false),
            ("/miotspec/prop/get", [:], true, URLError(.cannotConnectToHost), false),
            ("/miotspec/prop/get", [:], true, URLError(.notConnectedToInternet), false),
            ("/miotspec/prop/get", [:], true, URLError(.serverCertificateUntrusted), false)
        ]
        for (path, body, enabled, failure, shouldRetry) in examples {
            var attempts: [Bool] = []
            do {
                let _: Bool = try await CloudReadRoute.run(path: path, parameters: body, optIn: enabled) { direct in
                    attempts.append(direct)
                    if !direct { throw failure }
                    return true
                }
                precondition(shouldRetry)
            } catch { precondition(!shouldRetry) }
            precondition(attempts == (shouldRetry ? [false,true] : [false]))
        }
        var attempts: [Bool] = []
        do {
            let _: Bool = try await CloudReadRoute.run(path: "/miotspec/prop/get", parameters: [:], optIn: true) { direct in
                attempts.append(direct)
                throw timeout
            }
            fatalError("retry returned success after two failures")
        } catch {}
        precondition(attempts == [false,true])
        attempts = []
        let _: Bool = try await CloudReadRoute.run(path: "/miotspec/prop/get", parameters: [:], optIn: true) { direct in
            attempts.append(direct)
            return true
        }
        precondition(attempts == [false])
        print("米家云读取路径测试通过 · 默认系统连接，授权且超时才直连一次")
    }

    static func main() async throws {
        try await verifyRoutes()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Qiju-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = MemoryKeychain()
        let vault = MiVault(root: root, secrets: keys)
        let a = Session(userId: "account-A", ssecurity: "dummy", serviceToken: "private", region: "cn")
        let b = Session(userId: "account-B", ssecurity: "dummy", serviceToken: "private-2", region: "cn")
        let device = MiDevice(did: "synthetic-0", name: "Test light", model: "example.light", ip: "192.0.2.1",
                              token: "private-token", homeId: "home-A", homeName: "Example", roomName: "Desk")
        let id = miID(device.did)
        precondition(id == "mi-dae67da4e165")
        reject("logged out") { _ = try vault.snapshot() }
        let loggedOut = try await MiBridge.request("account", [:], vault: vault) as! MiRecord
        precondition(loggedOut["connected"] as? Bool == false)
        try vault.login(a, devices: [device])
        let first = try vault.snapshot()
        try check(first.credential.session == a && first.inventory.writable.isEmpty, "first login read only")
        let file = root.appendingPathComponent(first.credential.generation.uuidString + ".sealed")
        let sealed = try Data(contentsOf: file)
        try check(sealed.range(of: Data(device.did.utf8)) == nil && sealed.range(of: Data("private-token".utf8)) == nil, "sealed cache")
        try check((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600, "private file")
        try check((try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? NSNumber)?.intValue == 0o700, "private folder")
        let list = try await MiBridge.request("list_devices", ["refresh": false], vault: vault)
        let exposed = String(decoding: try JSONSerialization.data(withJSONObject: list), as: UTF8.self)
        precondition(exposed.contains(id))
        for field in ["192.0.2.1", "synthetic-0", "private", "account-A", "serviceToken", "ssecurity", "home-A"] {
            precondition(!exposed.contains(field))
        }
        let testSpec = state(false).spec!
        precondition(testSpec.statusProperties.map(\.key) == ["2.1", "2.2", "2.4"])
        let networkSpec = DeviceSpec(type: "router", description: "", services: testSpec.services)
        precondition(networkSpec.statusProperties.isEmpty)
        let props = MiBridge.properties(state(false))
        precondition(props.count == 3 && props.filter { $0["writable"] as? Bool == true }.count == 2)
        try check(!String(decoding: try JSONSerialization.data(withJSONObject: props), as: UTF8.self).contains("private"), "no string values")
        precondition(!MiIssue.explain(CloudError.api("secret")).contains("secret"))
        precondition(MiIssue.explain(CloudError.http(426)).contains("426"))
        precondition(MiIssue.explain(CloudError.http(426)).contains("栖居"))
        let stamp = first.inventory.updated.timeIntervalSince1970
        let args: MiRecord = ["device": id, "confirmed": true, "expected": 0, "name": "light.on", "property": "2.1",
                              "value": true, "savedTime": stamp]
        let request = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: args)) as! MiRecord
        let lamp = Light()
        do {
            _ = try await MiBridge.write(request, id: id, vault: vault, transport: lamp)
            fatalError("no grant")
        } catch MiIssue.forbidden {}
        try check(lamp.sends == 0 && lamp.reads == 0, "no traffic without permission")
        do {
            _ = try await MiBridge.request("permission", request, vault: vault)
            fatalError("permission via cli")
        } catch MiIssue.invalid {}
        reject("wrong account timestamp") { try vault.permission(id: id, enabled: true, updated: 1) }
        reject("unlisted") { try vault.permission(id: "mi-000000000000", enabled: true, updated: stamp) }
        try vault.permission(id: id, enabled: true, updated: stamp)
        try check(try vault.snapshot().inventory.writable == [id], "explicit grant")
        for (field, bad) in [("confirmed", false), ("confirmed", 1), ("expected", true), ("expected", 1), ("name", "lock.unlock"),
                             ("property", "2.4"), ("value", 1), ("value", "true"), ("value", false)] as [(String, Any)] {
            var wrong = request
            wrong[field] = bad
            reject("invalid \(field)") { _ = try MiBridge.validate(wrong, state: state(false)) }
        }
        reject("property is now readonly") { _ = try MiBridge.validate(request, state: state(false, writable: false)) }
        reject("legacy") { _ = try MiBridge.validate(request, state: state(false, legacy: true)) }
        var numeric: MiRecord = ["name": "light.brightness", "value": 45, "property": "2.2", "confirmed": true, "expected": 40]
        _ = try MiBridge.validate(numeric, state: state(false))
        for bad in [5, 41, 105, true, "40", 45.5] as [Any] {
            numeric["value"] = bad
            reject("invalid brightness") { _ = try MiBridge.validate(numeric, state: state(false)) }
        }
        let result = try await MiBridge.write(request, id: id, vault: vault, transport: lamp)
        try check(result["verified"] as? Bool == true && lamp.sends == 1 && lamp.reads == 2, "single write with readback")
        do {
            _ = try await MiBridge.write(request, id: id, vault: vault, transport: lamp)
            fatalError("stale write")
        } catch MiIssue.stale {}
        try check(lamp.sends == 1, "stale was never sent")
        for ignore in [true, false] {
            let testLamp = Light()
            testLamp.ignore = ignore
            testLamp.fail = !ignore
            do {
                _ = try await MiBridge.write(request, id: id, vault: vault, transport: testLamp)
                fatalError("reported unverified success")
            } catch MiIssue.unconfirmed {}
            try check(testLamp.sends == 1 && testLamp.reads == (ignore ? 3 : 1), "no duplicate send")
        }
        let fd = try vault.mutationLock()
        reject("cannot revoke mid-write") { try vault.permission(id: id, enabled: false, updated: stamp) }
        reject("cannot log out mid-write") { try vault.logout() }
        close(fd)
        let refreshed = try vault.refresh(first, devices: [device])
        try check(refreshed.inventory.writable == [id], "grant survives parallel list refresh")
        reject("stale refresh") { _ = try vault.refresh(first, devices: []) }
        var reassigned = device
        reassigned.homeId = "home-B"
        try check(refreshed.inventory.replacing([reassigned]).writable.isEmpty, "moved device resets grant")
        try check(refreshed.inventory.replacing([]).writable.isEmpty, "removed device resets grant")
        keys.reject = true
        reject("keychain write failure") { try vault.login(b, devices: []) }
        try check(try vault.snapshot().credential.generation == first.credential.generation, "failed replacement preserves old session")
        keys.reject = false
        try vault.login(a, devices: [device])
        try check(!FileManager.default.fileExists(atPath: file.path), "old encrypted file removed")
        try check(try vault.snapshot().inventory.writable == [id], "same user keeps explicit grant")
        try vault.login(b, devices: [device])
        let switched = try vault.snapshot()
        try check(switched.inventory.writable.isEmpty, "new user no grants")
        reject("old refresh may not repopulate another account") { _ = try vault.refresh(refreshed, devices: []) }
        try vault.permission(id: id, enabled: true, updated: switched.inventory.updated.timeIntervalSince1970)
        try vault.permission(id: id, enabled: false, updated: switched.inventory.updated.timeIntervalSince1970)
        try check(try vault.snapshot().inventory.writable.isEmpty, "revoke")
        var region = b
        region.region = "sg"
        try vault.permission(id: id, enabled: true, updated: switched.inventory.updated.timeIntervalSince1970)
        try vault.login(region, devices: [device])
        let foreign = try vault.snapshot()
        try check(foreign.inventory.writable.isEmpty, "region change no grants")
        let corrupted = root.appendingPathComponent(foreign.credential.generation.uuidString + ".sealed")
        try Data("invalid".utf8).write(to: corrupted)
        reject("cannot decode damaged cache") { _ = try vault.snapshot() }
        try vault.login(b, devices: [device])
        try check(try vault.snapshot().inventory.writable.isEmpty, "reauth after damaged cache")
        try vault.logout()
        try check(keys.saved == nil, "logout clears credentials")
        try check(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".sealed") }.isEmpty, "encrypted cache removed")
        reject("logged out during refresh") { _ = try vault.refresh(first, devices: [device]) }
        print("栖居米家核心测试通过 · 独立账号、清单加密、授权、撤销、单次写入和读回")
    }
}
