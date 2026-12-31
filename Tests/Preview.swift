import AppKit
import SwiftUI

@main struct Preview {
    // Export synthetic screenshots with only pixel, palette and color-space chunks.
    private static func pngForDocs(_ bitmap: Data) -> Data {
        var result = Data(bitmap.prefix(8))
        var cursor = 8
        let allowed = Set(["IHDR", "PLTE", "tRNS", "sRGB", "gAMA", "cHRM", "IDAT", "IEND"])
        while cursor + 12 <= bitmap.count {
            let count = bitmap[cursor..<(cursor+4)].reduce(0) { $0 * 256 + Int($1) }
            let end = cursor + 12 + count
            precondition(end <= bitmap.count)
            let name = String(decoding: bitmap[(cursor+4)..<(cursor+8)], as: UTF8.self)
            if allowed.contains(name) { result.append(bitmap[cursor..<end]) }
            cursor = end
        }
        precondition(cursor == bitmap.count)
        return result
    }

    @MainActor static func render<V: View>(_ content: V, to file: String, width: CGFloat, height: CGFloat, dark: Bool = false) throws {
        let area = NSRect(x: 0, y: 0, width: width, height: height)
        let win = NSWindow(contentRect: area, styleMask: [.borderless], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: content.frame(width:width, height:height).environment(\.colorScheme, dark ? .dark : .light))
        win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        win.isReleasedWhenClosed = false
        win.contentView = view
        win.setContentSize(area.size)
        win.setFrameOrigin(NSPoint(x: -8000,y: -8000))
        win.orderBack(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.22))
        view.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(width),pixelsHigh:Int(height),
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        rep.size = area.size
        view.cacheDisplay(in: area, to: rep)
        let data = rep.representation(using:.png, properties: [:])!
        try pngForDocs(data).write(to: URL(fileURLWithPath: ".build/" + file + ".png"))
        win.orderOut(nil)
        win.close()
    }

    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let hub = Hub()
        try render(Dashboard(hub:hub), to:"welcome", width:904, height:696)
        try render(MiLogin(hub:hub), to:"login-preview", width:388, height:500)
        hub.connected = true
        hub.region = "cn"
        let items = [("落地灯","light","客厅"),("恒湿加湿器","humidifier","主卧"),("小爱音箱","speaker","客厅"),
                     ("智能路由器","other","书房"),("净水器","purifier","厨房"),("智能台灯","light","书房"),
                     ("空气净化器","air-purifier","客厅"),("扫地机器人","vacuum","客厅"),("家用打印机","printer","书房")]
        hub.devices = items.enumerated().map { i, item in
            Device(id:"demo-\(i)",original:item.0,home:i < 6 ? "样例之家" : "演示公寓",room:item.2,model:"test.router",category:item.1,name:item.0,
                   online:i < 8,hidden:i == 8,permitted:i < 5,favorite:i == 0 || i == 2)
        }
        let t = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 + 9 * 3600 + 15 * 60
        hub.cars = [Vehicle(id:"demo-car", original:"演示车辆",state:"休眠",charging:"未接电源",name:"演示车辆", battery:78,limit:85,power:0,
                            remaining:nil,inside:19.5,outside:15,locked:true,sentry:false,ac:false,chargeTime:t,climateTime:t-300,
                            vehicleTime:t,error:nil)]
        hub.acceptListStatus("local", stamp: t-100, error: "HTTP 426")
        hub.acceptListStatus("local", stamp: t-100, error: nil)
        precondition(hub.warning == "HTTP 426")  // same stale list is not a recovery
        hub.acceptListStatus("local", stamp: t, error: nil)
        precondition(hub.warning == nil && hub.savedTime == t)
        hub.acceptListStatus("local", stamp: t, error: "HTTP 426")
        hub.acceptListStatus("cloud", stamp: t, error: nil)
        precondition(hub.warning == nil && hub.listSource == "cloud")
        hub.acceptListStatus("local", stamp: t, error: nil)
        hub.miTime = t + 700
        hub.showHidden = false
        precondition(hub.filtered.count == 8 && hub.quickDevices.count == 2)
        hub.navigate(.home("样例之家"))
        precondition(hub.filtered.count == 6)
        hub.room = "客厅"
        precondition(hub.filtered.count == 2)
        hub.query = "音箱"
        precondition(hub.filtered.count == 1)
        hub.navigate(.favorites)
        precondition(hub.filtered.count == 2)
        hub.navigate(.overview)
        precondition(hub.query.isEmpty && hub.room.isEmpty)
        try render(Dashboard(hub:hub), to:"overview", width:936, height:814)
        try render(Dashboard(hub:hub), to:"overview-dark", width:936, height:814, dark:true)
        try render(QuickPanel(hub:hub,open:{_,_ in}),to:"quick",width:342,height:381)
        hub.warning = "米家云刷新失败（HTTP 426），在线状态来自本机清单。"
        try render(Dashboard(hub:hub),to:"compact",width:825,height:590,dark:true)
        hub.warning = nil
        hub.navigate(.car)
        try render(Dashboard(hub:hub),to:"garage",width:920,height:815)
        hub.navigate(.settings)
        try render(Dashboard(hub:hub),to:"settings",width:900,height:760)
        print("界面检查通过")
    }
}
