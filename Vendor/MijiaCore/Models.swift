import Foundation

public struct Session: Codable, Equatable, Sendable {
    public var userId: String
    public var ssecurity: String
    public var serviceToken: String
    public var region: String
    public var cUserId: String?
    public init(userId: String, ssecurity: String, serviceToken: String, region: String, cUserId: String? = nil) {
        self.userId = userId; self.ssecurity = ssecurity; self.serviceToken = serviceToken; self.region = region; self.cUserId = cUserId
    }
}

public struct Room: Codable, Hashable, Sendable { public var id: String; public var name: String; public var dids: [String] }
public struct Home: Codable, Hashable, Identifiable, Sendable {
    public var id: String; public var name: String; public var ownerId: String; public var rooms: [Room]
    public init(id: String, name: String, ownerId: String, rooms: [Room]) { self.id = id; self.name = name; self.ownerId = ownerId; self.rooms = rooms }
}

public enum DeviceCategory: String, Codable, CaseIterable, Sendable {
    case ac, plug, light, fan, heater, dehumidifier, humidifier, vacuum, sensor, tv, camera, speaker, kitchen, printer, purifier, other
    /// 空气净化器 / 新风机（purifier 是净水器）
    case airPurifier = "air-purifier"
    /// 小屋里画在房间美术里的家电：窗帘、冰箱、洗衣机 / 干衣机、热水器
    case curtain, fridge, washer
    case waterHeater = "water-heater"
    public static func guess(_ model: String) -> DeviceCategory {
        let m = model.lowercased()
        func has(_ s: String...) -> Bool { s.contains { m.contains($0) } }
        if has("printer") { return .printer }
        if has("curtain") { return .curtain }
        if has("fridge", "refrigerator") { return .fridge }
        if has("dishwasher") { return .kitchen }
        if has("washer", "dryer", ".wash.") && !has("hairdryer") { return .washer }
        if has("waterheater", "water_heater", "gasheater") { return .waterHeater }
        if has("airpurifier", ".airp.", "air_purifier", "airfresh") { return .airPurifier }
        if has(".ysj.", "waterpuri", "water_purifier", ".wp.") { return .purifier }
        if has("acpartner", "aircondition", ".ac.", "airc") { return .ac }
        if has("vacuum", "roborock", "sweeper", ".robot.") { return .vacuum }
        if has("humidifier", "jsq") && !has("dehumid", "derh") { return .humidifier }
        if has("heater") { return .heater }
        if has("derh", "dehumid") { return .dehumidifier }
        if has(".fan.") { return .fan }
        if has("plug", "switch", "outlet") { return .plug }
        if has("light", "lamp", "bulb", "ceiling") { return .light }
        if has("sensor", "motion", "flood", "magnet", "weather") { return .sensor }
        if has(".tv.") { return .tv }
        if has("camera", "cateye") { return .camera }
        if has("speaker") { return .speaker }
        if has("cooker", "ihcooker", "juicer", "mfcp", "kettle") { return .kitchen }
        return .other
    }
}

public struct Device: Codable, Hashable, Identifiable, Sendable {
    public var did: String
    public var name: String
    public var model: String
    public var ip: String?
    public var token: String?
    public var isOnline: Bool
    public var homeId: String
    public var homeName: String
    public var roomName: String?
    /// 米家房间 id（小屋配置用它当 key，房间改名后不丢）
    public var roomId: String?
    public var lastOnline: Date?
    public var id: String { did }
    public var category: DeviceCategory { DeviceCategory.guess(model) }
    public var isBLE: Bool { did.hasPrefix("blt.") }
    public init(did: String, name: String, model: String, ip: String? = nil, token: String? = nil, isOnline: Bool = true,
                homeId: String = "", homeName: String = "", roomName: String? = nil, roomId: String? = nil, lastOnline: Date? = nil) {
        self.did = did; self.name = name; self.model = model; self.ip = ip; self.token = token; self.isOnline = isOnline
        self.homeId = homeId; self.homeName = homeName; self.roomName = roomName; self.roomId = roomId; self.lastOnline = lastOnline
    }
}
