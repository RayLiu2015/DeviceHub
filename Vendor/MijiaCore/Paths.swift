import Foundation

// Only public MIoT model specifications live here. Private records are stored by Qiju.
enum Paths {
    static var support: URL {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DeviceHub-Open/MiHome")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return base
    }
    static var specs: URL {
        let base = support.appendingPathComponent("specs")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return base
    }
}
