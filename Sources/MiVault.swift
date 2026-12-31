import Foundation
import Security
import CryptoKit
import MijiaCore

typealias MiDevice = MijiaCore.Device
typealias MiRecord = [String: Any]

enum MiIssue: Error {
    case disconnected, keychain, storage, specification, changed, busy, unsupported, stale, forbidden, offline, invalid, unconfirmed

    static func explain(_ error: Error) -> String {
        switch error {
        case MiIssue.disconnected, CloudError.notLoggedIn: return "尚未登录米家。请在栖居扫码，或运行 qiju login。"
        case MiIssue.keychain: return "无法访问栖居的登录钥匙串，请解锁 Mac 后重试。"
        case MiIssue.storage: return "无法读取或保存栖居的设备清单，请查看磁盘权限或重新登录。"
        case MiIssue.changed: return "账号或设备清单已变化，请刷新后重试。"
        case MiIssue.busy: return "有操作正在进行，完成后请重试。"
        case MiIssue.specification: return "暂时无法下载该型号的公开规格，请检查系统网络后重试。米家登录不受影响。"
        case MiIssue.unsupported: return "这台设备暂未提供可读的米家属性。"
        case MiIssue.stale: return "设备状态已改变，请刷新后重新确认。"
        case MiIssue.forbidden: return "此操作未获允许。请核对栖居设备详情中的控制权限和可写属性。"
        case MiIssue.offline: return "设备已离线，请刷新设备清单。"
        case MiIssue.invalid: return "请求无效，请检查设备和属性。"
        case MiIssue.unconfirmed: return "未能确认写入结果，请重新读取设备状态，避免重复发送。"
        case CloudError.http(426): return "米家云返回 HTTP 426。请在栖居重新扫码登录，若仍失败请检查米家服务。"
        case CloudError.http(let status): return "米家服务暂时不可用（HTTP \(status)），请稍后重试。"
        case CloudError.authExpired, CloudError.noServiceToken: return "米家登录已失效，请在栖居重新扫码登录。"
        case CloudError.loginTimeout: return "二维码已过期，请点击刷新。"
        case CloudError.badResponse: return "米家服务返回的内容不完整，请稍后重试。"
        case let failure where CloudReadRoute.timeout(failure): return "米家网络请求超时，请检查网络或代理后重试。"
        case let failure as URLError where failure.code == .cannotConnectToHost: return "无法连接米家服务，请检查网络或代理后重试。"
        case let failure as URLError where failure.code == .notConnectedToInternet: return "本机网络已断开，请联网后再试。"
        case let failure where (failure as NSError).domain == "kCFErrorDomainCFNetwork" && [306,310].contains((failure as NSError).code):
            return "米家代理连接失败，请检查网络后再试。"
        case is URLError: return "网络连接失败，请检查网络后再试。"
        case is MiIOError: return "设备暂时无法响应，请检查设备和本地网络权限。"
        default: return "米家请求未完成，请检查地区、手机确认和网络后重试。"
        }
    }
}

func miID(_ did: String) -> String {
    "mi-" + SHA256.hash(data: Data(did.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
}

protocol MiSecrets {
    func read() throws -> Data?
    func replace(_ data: Data?) throws
}

// No shared access group, syncing, or fallback to other applications' credentials.
struct LocalKeychain: MiSecrets {
    let service: String
    let label: String
    private var query: MiRecord {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "owner",
         kSecAttrSynchronizable as String: false]
    }
    func read() throws -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var saved: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &saved)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = saved as? Data else { throw MiIssue.keychain }
        return bytes
    }
    func replace(_ data: Data?) throws {
        guard let data else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw MiIssue.keychain }
            return
        }
        let changes: MiRecord = [kSecValueData as String: data, kSecAttrLabel as String: label]
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(changes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw MiIssue.keychain }
    }
}

struct MiCredential: Codable {
    var session: Session
    var generation = UUID()
    var key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
}

struct MiInventory: Codable {
    var devices: [MiDevice]
    var updated = Date()
    var writable: Set<String> = []

    func match(_ id: String) throws -> MiDevice {
        let found = devices.filter { miID($0.did) == id }
        guard found.count == 1, let device = found.first else { throw MiIssue.changed }
        return device
    }

    func replacing(_ fresh: [MiDevice]) -> MiInventory {
        // Keep grants only for the same device, model and home.
        let kept = fresh.compactMap { next -> String? in
            let id = miID(next.did)
            guard writable.contains(id), let prior = try? match(id),
                  prior.did == next.did, prior.model == next.model, prior.homeId == next.homeId else { return nil }
            return id
        }
        return MiInventory(devices: fresh, writable: Set(kept))
    }
}

struct MiSnapshot {
    let credential: MiCredential
    var inventory: MiInventory
}

struct MiVault {
    let root: URL
    let secrets: any MiSecrets
    static let shared = MiVault(root: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/DeviceHub-Open/MiHome"), secrets: LocalKeychain(service: "org.devicehub.qiju.MiHome", label: "栖居 · 米家登录"))

    private func path(_ login: MiCredential) -> URL {
        root.appendingPathComponent(login.generation.uuidString + ".sealed")
    }

    // Metadata is private too. The only cross-process marker is the modification time of an empty file.
    var changeMarker: URL { root.appendingPathComponent("changed") }
    private func publishChange() { try? Data().write(to: changeMarker, options: .atomic) }

    private func lock(_ name: String, wait: Bool = true) throws -> Int32 {
        do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { throw MiIssue.storage }
        let fd = open(root.appendingPathComponent(name).path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw MiIssue.storage }
        guard flock(fd, LOCK_EX | (wait ? 0 : LOCK_NB)) == 0 else { close(fd); throw MiIssue.busy }
        return fd
    }
    private func locked<T>(_ block: () throws -> T) throws -> T {
        let fd = try lock("inventory.lock")
        defer { close(fd) }
        return try block()
    }
    // A device write, account replacement, refresh commit and permission change may not interleave.
    func mutationLock() throws -> Int32 { try lock("mutation.lock", wait: false) }

    private func current() throws -> MiCredential? {
        guard let bytes = try secrets.read() else { return nil }
        guard let login = try? JSONDecoder().decode(MiCredential.self, from: bytes), login.key.count == 32
        else { throw MiIssue.keychain }
        return login
    }
    private func decrypt(_ login: MiCredential) throws -> MiSnapshot {
        do {
            let data = try Data(contentsOf: path(login))
            let box = try AES.GCM.SealedBox(combined: data)
            let clear = try AES.GCM.open(box, using: SymmetricKey(data: login.key))
            let inventory = try JSONDecoder().decode(MiInventory.self, from: clear)
            return MiSnapshot(credential: login, inventory: inventory)
        } catch { throw MiIssue.storage }
    }
    private func save(_ next: MiSnapshot) throws {
        do {
            let bytes = try JSONEncoder().encode(next.inventory)
            let box = try AES.GCM.seal(bytes, using: SymmetricKey(data: next.credential.key))
            guard let sealed = box.combined else { throw MiIssue.storage }
            let file = path(next.credential)
            try sealed.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { throw MiIssue.storage }
    }

    func snapshot() throws -> MiSnapshot {
        try locked {
            guard let login = try current() else { throw MiIssue.disconnected }
            return try decrypt(login)
        }
    }

    func login(_ session: Session, devices: [MiDevice]) throws {
        let fd = try mutationLock()
        defer { close(fd) }
        try locked {
            try Task.checkCancellation()
            let old = try current()
            var inventory = MiInventory(devices: devices)
            if let old, old.session.userId == session.userId, old.session.region == session.region,
               let previous = try? decrypt(old) {
                inventory = previous.inventory.replacing(devices)
            }
            let next = MiSnapshot(credential: MiCredential(session: session), inventory: inventory)
            do {
                try save(next)
                try Task.checkCancellation()
                try secrets.replace(try JSONEncoder().encode(next.credential))
            } catch {
                try? FileManager.default.removeItem(at: path(next.credential))
                throw error
            }
            if let old { try? FileManager.default.removeItem(at: path(old)) }
            publishChange()
        }
    }
    func logout() throws {
        let fd = try mutationLock()
        defer { close(fd) }
        try locked {
            guard let login = try current() else { return }
            try secrets.replace(nil)
            try? FileManager.default.removeItem(at: path(login))
            publishChange()
        }
    }

    private func edit(_ change: (MiCredential, inout MiInventory) throws -> Void) throws -> MiSnapshot {
        let fd = try mutationLock()
        defer { close(fd) }
        return try locked {
            guard let login = try current() else { throw MiIssue.disconnected }
            var next = try decrypt(login)
            try change(login, &next.inventory)
            try save(next)
            publishChange()
            return next
        }
    }
    func refresh(_ old: MiSnapshot, devices: [MiDevice]) throws -> MiSnapshot {
        try edit { login, inventory in
            guard login.generation == old.credential.generation, inventory.updated == old.inventory.updated
            else { throw MiIssue.changed }
            inventory = inventory.replacing(devices)
        }
    }
    // Only invoked from the signed app's confirmation UI. No bridge method grants access.
    func permission(id: String, enabled: Bool, updated: Double) throws {
        _ = try edit { _, inventory in
            guard abs(inventory.updated.timeIntervalSince1970 - updated) < 0.001 else { throw MiIssue.changed }
            _ = try inventory.match(id)
            if enabled { inventory.writable.insert(id) } else { inventory.writable.remove(id) }
        }
    }
}
