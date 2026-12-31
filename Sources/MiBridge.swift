import Foundation
import MijiaCore

enum MiBridge {
    static var production: Bool { Bundle.main.bundleIdentifier == "org.devicehub.qiju" }
    static let preference = "miReadDirectOnTimeout"
    static var retryOnTimeout: Bool { production && UserDefaults.standard.bool(forKey: preference) }

    static func discover(_ session: Session) async throws -> (devices: [MiDevice], directRetry: Bool) {
        guard xiaomiRegions.contains(where: { $0.id == session.region }) else { throw MiIssue.invalid }
        let cloud = XiaomiCloud(session: session, directOnReadTimeout: retryOnTimeout)
        let homes = try await cloud.homes()
        var visited = Set<String>()
        let unique = homes.filter { visited.insert($0.id).inserted }
        guard unique.allSatisfy({ !$0.id.isEmpty }) else { throw CloudError.badResponse }
        var seen = Set<String>()
        var devices: [MiDevice] = []
        // Load at most two homes together. Preserve server order and commit only complete results.
        for index in stride(from: 0, to: unique.count, by: 2) {
            try Task.checkCancellation()
            async let first = cloud.devices(in: unique[index])
            let other = index + 1 < unique.count ? try await cloud.devices(in: unique[index+1]) : []
            for d in try await first + other {
                guard !d.did.isEmpty else { throw CloudError.badResponse }
                if seen.insert(d.did).inserted { devices.append(d) }
            }
        }
        guard Set(devices.map { miID($0.did) }).count == devices.count else { throw MiIssue.changed }
        return (devices, cloud.usedDirectRetry)
    }

    static func info(_ d: MiDevice, inventory: MiInventory) -> MiRecord {
        let id = miID(d.did)
        let hidden = !d.isOnline
        return ["did": id, "name": d.name.isEmpty || d.name.contains(d.did) ? "米家设备" : d.name,
                "home": d.homeName, "room": d.roomName ?? "", "model": d.model, "online": d.isOnline,
                "category": d.category.rawValue, "hidden": hidden, "agent_writable": inventory.writable.contains(id)]
    }
    static func summary(_ snapshot: MiSnapshot) -> MiRecord {
        let inventory = snapshot.inventory
        return ["connected": true, "region": snapshot.credential.session.region,
                "directOnReadTimeout": retryOnTimeout, "deviceCount": inventory.devices.count, "homeCount": Set(inventory.devices.map(\.homeId)).count,
                "allowedCount": inventory.writable.count, "savedTime": inventory.updated.timeIntervalSince1970]
    }

    static func canLAN(_ d: MiDevice) -> Bool {
        guard let ip = d.ip, d.token?.count == 32 else { return false }
        return HomeNetwork.evaluate(deviceIPs: [ip]) == true
    }
    static func read(_ d: MiDevice, session: Session, allowDirect: Bool = false) async throws -> DeviceState {
        guard d.isOnline else { throw MiIssue.offline }
        // Resolve the spec once before transport selection. A catalog outage is independent of login.
        if !Controller.isLegacyAC(d.model) {
            let spec: DeviceSpec?
            do { spec = try await SpecStore.shared.spec(for: d.model) }
            catch { throw MiIssue.specification }
            guard let spec, !spec.statusProperties.isEmpty else { throw MiIssue.unsupported }
        }
        if canLAN(d), let state = try? await Controller(cloud: nil, lanTimeout: 1.1).readState(d), !state.values.isEmpty {
            return state
        }
        // Do not attempt a second LAN read on timeout or contact a local IP on a different network.
        var remote = d
        remote.ip = nil
        remote.token = nil
        let cloud = XiaomiCloud(session: session, directOnReadTimeout: allowDirect)
        var state = try await Controller(cloud: cloud).readState(remote)
        state.usedDirectRetry = cloud.usedDirectRetry
        guard !state.values.isEmpty else { throw MiIssue.unsupported }
        return state
    }

    static let boolNames: Set<String> = ["light.on", "humidifier.on", "air-purifier.on", "fan.on", "speaker.mute"]
    static let numberNames: Set<String> = ["light.brightness", "light.color-temperature", "humidifier.target-humidity"]

    static func limits(_ p: SpecProperty) -> [Int]? {
        guard p.format.range(of: #"^u?int(8|16|32|64)$"#, options: .regularExpression) != nil,
              p.options?.isEmpty != false, let numbers = p.range, numbers.count == 3 else { return nil }
        let r = numbers.compactMap { Int(exactly: $0) }
        guard r.count == 3, 0 <= r[0], r[0] < r[1], r[1] <= 20000, r[2] > 0, r[2] <= r[1]-r[0] else { return nil }
        return r
    }
    static func controllable(_ p: SpecProperty, name: String, current: PropValue) -> Bool {
        guard p.siid > 1, p.iid > 0, p.readable, p.writable else { return false }
        if boolNames.contains(name), p.format == "bool", case .bool = current { return true }
        if numberNames.contains(name), let r = limits(p), case .int(let n) = current {
            return r[0] <= n && n <= r[1]
        }
        return false
    }

    static func properties(_ state: DeviceState) -> [MiRecord] {
        if state.legacy {
            return Controller.legacyProps.compactMap { key in
                guard let val = state.values[key], val.doubleValue != nil || key == "power" else { return nil }
                let value: Any
                switch val {
                case .string(let raw) where key == "power" && ["on", "off"].contains(raw): value = raw == "on"
                case .bool, .int, .double: value = val.any
                default: return nil
                }
                return ["name": "air-conditioner." + key, "key": key, "writable": false, "value": value, "description": key]
            }
        }
        var result: [MiRecord] = []
        var keys = Set<String>()
        guard let spec = state.spec else { return [] }
        let visible = Set(spec.statusProperties)
        for svc in spec.controlServices {
            for p in svc.properties where visible.contains(p) {
                guard let val = state.values[p.key], keys.insert(p.key).inserted else { continue }
                switch val { case .bool, .int: break; case .double(let x) where x.isFinite: break; default: continue }
                let name = svc.name + "." + p.name
                var row: MiRecord = ["name": name, "key": p.key, "format": p.format, "description": p.description,
                                     "value": val.any, "writable": controllable(p, name: name, current: val)]
                if let r = limits(p) { row["range"] = r }
                if let unit = p.unit { row["unit"] = unit }
                if let options = p.options {
                    row["options"] = options.map { ["value": $0.value, "description": $0.description] as MiRecord }
                }
                result.append(row)
            }
        }
        return result
    }

    static func validate(_ args: MiRecord, state: DeviceState) throws -> (SpecProperty, PropValue) {
        guard !state.legacy, PropValue(args["confirmed"]) == .bool(true), let spec = state.spec,
              let key = args["property"] as? String, let name = args["name"] as? String,
              let current = state.values[key], case .int(let expected) = PropValue(args["expected"])
        else { throw MiIssue.forbidden }
        let matches = spec.controlServices.flatMap { svc in
            svc.properties.filter { $0.key == key }.map { (svc.name + "." + $0.name, $0) }
        }
        guard matches.count == 1, let (actual, p) = matches.first, name == actual,
              controllable(p, name: name, current: current) else { throw MiIssue.forbidden }
        let value = PropValue(args["value"])
        guard current.doubleValue == Double(expected), current != value else { throw MiIssue.stale }
        switch (current, value) {
        case (.bool, .bool): break
        case (.int, .int(let n)):
            guard let r = limits(p), r[0] <= n, n <= r[1], (n-r[0]) % r[2] == 0 else { throw MiIssue.invalid }
        default: throw MiIssue.invalid
        }
        return (p, value)
    }

    static func write(_ args: MiRecord, id: String, vault: MiVault, transport: any MiTransport = MiLive()) async throws -> MiRecord {
        let fd = try vault.mutationLock()
        defer { close(fd) }
        let snapshot = try vault.snapshot()
        let inventory = snapshot.inventory
        guard inventory.writable.contains(id), PropValue(args["confirmed"]) == .bool(true),
              let stamp = args["savedTime"] as? Double,
              abs(stamp - inventory.updated.timeIntervalSince1970) < 0.001 else { throw MiIssue.forbidden }
        let d = try inventory.match(id)
        let session = snapshot.credential.session
        let state = try await transport.read(d, session: session)
        let (p, value) = try validate(args, state: state)
        // A write keeps its lock until read-back. A failed acknowledgement never triggers another send.
        do {
            try await transport.send(d, session: session, source: state.source, property: p, value: value)
            for delay in [500_000_000, 1_000_000_000] as [UInt64] {
                try await Task.sleep(nanoseconds: delay)
                guard let reported = try? await transport.read(d, session: session),
                      reported.values[p.key] == value, !reported.legacy else { continue }
                let matches = reported.spec?.controlServices.flatMap { service in
                    service.properties.filter { $0.key == p.key }.map { service.name + "." + $0.name }
                }
                if matches == [args["name"] as? String ?? ""] { return ["verified": true] }
            }
        } catch { throw MiIssue.unconfirmed }
        throw MiIssue.unconfirmed
    }

    static func request(_ method: String, _ params: MiRecord, vault: MiVault) async throws -> Any {
        guard ["account", "list_devices", "get_device_state", "set_property"].contains(method) else { throw MiIssue.invalid }
        let id = params["device"] as? String ?? ""
        if method == "set_property" { return try await write(params, id: id, vault: vault) }
        var snapshot: MiSnapshot
        do { snapshot = try vault.snapshot() }
        catch MiIssue.disconnected where method == "account" { return ["connected": false] }
        if method == "account" { return summary(snapshot) }
        if method == "list_devices" {
            var directRetry = false
            if PropValue(params["refresh"]) == .bool(true) {
                let fresh = try await discover(snapshot.credential.session)
                directRetry = fresh.directRetry
                snapshot = try vault.refresh(snapshot, devices: fresh.devices)
            }
            var result = summary(snapshot)
            result["directRetry"] = directRetry
            result["devices"] = snapshot.inventory.devices.map { info($0, inventory: snapshot.inventory) }
            return result
        }
        let d = try snapshot.inventory.match(id)
        let state = try await read(d, session: snapshot.credential.session, allowDirect: retryOnTimeout)
        let latest = try vault.snapshot()
        guard latest.credential.generation == snapshot.credential.generation,
              latest.inventory.updated == snapshot.inventory.updated else { throw MiIssue.changed }
        var result = info(d, inventory: latest.inventory)
        result["properties"] = properties(state)
        result["source"] = state.source
        result["directRetry"] = state.usedDirectRetry
        guard !(result["properties"] as? [MiRecord] ?? []).isEmpty else { throw MiIssue.unsupported }
        return result
    }

    static func serve() async {
        var out: MiRecord
        do {
            guard production else { throw MiIssue.invalid }
            let input = FileHandle.standardInput.readData(ofLength: 8193)
            guard input.count <= 8192, let payload = try JSONSerialization.jsonObject(with: input) as? MiRecord,
                  let method = payload["method"] as? String, let args = payload["params"] as? MiRecord
            else { throw MiIssue.invalid }
            out = ["result": try await request(method, args, vault: .shared)]
        } catch {
            out = ["error": MiIssue.explain(error)]
            if case MiIssue.disconnected = error { out["code"] = "disconnected" }
        }
        let encoded = try? JSONSerialization.data(withJSONObject: out)
        FileHandle.standardOutput.write(encoded ?? Data(#"{"error":"无法读取米家结果。"}"#.utf8))
    }
}

protocol MiTransport {
    func read(_ d: MiDevice, session: Session) async throws -> DeviceState
    func send(_ d: MiDevice, session: Session, source: String, property p: SpecProperty, value: PropValue) async throws
}

struct MiLive: MiTransport {
    func read(_ d: MiDevice, session: Session) async throws -> DeviceState {
        try await MiBridge.read(d, session: session)
    }
    func send(_ d: MiDevice, session: Session, source: String, property p: SpecProperty, value: PropValue) async throws {
        if source == "lan", MiBridge.canLAN(d), let ip = d.ip, let token = d.token {
            let client = try MiIODevice(ip: ip, tokenHex: token)
            try await client.setProperty(siid: p.siid, piid: p.iid, value: value)
        } else if source == "cloud" {
            try await XiaomiCloud(session: session).setProp(did: d.did, siid: p.siid, piid: p.iid, value: value.any)
        } else { throw MiIssue.forbidden }
    }
}
