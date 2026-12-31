import AppKit
import SwiftUI

extension Notification.Name {
    static let showQuickPanel = Notification.Name("showDeviceHubQuickPanel")
}

struct QuickPanel: View {
    @ObservedObject var hub: Hub
    let open: (Page, Device?) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Mark().frame(width: 26,height: 26)
                Text("栖居").font(.system(size: 16,weight: .semibold))
                Spacer()
                RefreshButton(hub: hub)
                IconButton("slider.horizontal.3", "接入与设置") { open(.settings, nil) }
                IconButton("power", "退出栖居") { NSApp.terminate(nil) }
            }
            if let car = hub.cars.first {
                Button { open(.car, nil) } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Label(car.name, systemImage: "car.fill").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Text(number(car.battery, "%")).font(.system(size: 20, weight: .semibold,design: .rounded))
                        }
                        HStack {
                            Text(car.lockLabel)
                            Spacer()
                            Text(car.charging)
                            Spacer()
                            Text(car.climateLabel)
                        }.font(.system(size: 12,weight: .medium))
                        HStack {
                            Text(car.error != nil || hub.carError != nil ? "读取异常，点此查看" : "上报于 " + timeText(car.oldest, full: true))
                            Spacer()
                            Image(systemName: "chevron.right")
                        }.font(.system(size: 11)).foregroundStyle(Color.muted)
                    }.padding(14).background(Color.jade.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
                }.flat()
            } else if hub.loadingCar {
                LoadingTile(title: "正在读取车辆…").frame(height: 64)
            } else if let error = hub.carError { Note(text: error) }
            HStack {
                Text(hub.devices.contains(where: { $0.favorite }) ? "我的收藏" : "设备速览").font(.system(size: 13,weight: .semibold))
                Spacer()
                Text(hub.miError != nil || hub.warning != nil ? "米家刷新失败" : hub.listLabel)
                    .font(.system(size: 11)).foregroundStyle(Color.muted)
            }
            if !hub.connected && !hub.loadingMi {
                Button { open(.overview, nil); hub.showLogin = true } label: {
                    Label("扫码登录米家", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity).padding(.vertical, 14).panel(radius: 12)
                }.flat()
            } else if hub.quickDevices.isEmpty {
                Text(hub.loadingMi ? "正在读取米家…" : "暂无可显示设备").font(.caption).foregroundStyle(Color.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(hub.quickDevices) { d in
                        Button { open(.overview, d) } label: {
                            HStack(spacing: 10) {
                                DeviceBadge(device: d,size: 31)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.name).lineLimit(1).font(.system(size: 13,weight: .medium))
                                    Text(d.home + " · " + d.room).font(.system(size: 11)).foregroundStyle(Color.muted)
                                }
                                Spacer()
                                Circle().fill(d.online ? Color.jade : .muted).frame(width: 5,height: 5)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.muted)
                            }.padding(.vertical, 6).padding(.horizontal, 10).contentShape(Rectangle())
                        }.flat().help("查看设备或调整设置")
                    }
                }.padding(.vertical, 4).panel(radius: 14)
            }
            Button { open(.overview,nil) } label: {
                HStack {
                    Text("打开管理窗口")
                    Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold))
                }.frame(maxWidth: .infinity).frame(height: 35).background(Color.jade, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(Color.tile).fontWeight(.medium)
            }.flat()
        }.padding(16).frame(width: 342).background(Color.paper).foregroundStyle(Color.ink).tint(Color.jade)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let hub = Hub()
    var window: NSWindow!
    let popover = NSPopover()
    var item: NSStatusItem!
    private var pendingLogin = false
    private var observers: [DispatchSourceFileSystemObject] = []

    // Show changes made by qiju immediately, without polling the network or reading private device files.
    private func observeLocalChanges() {
        guard MiBridge.production else { return }
        let folder = MiVault.shared.root
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for url in [folder, folder.deletingLastPathComponent()] {
            let fd = Darwin.open(url.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.hub.syncFavorites()
                self.hub.syncLocalNames()
                if !self.hub.showLogin && self.hub.inventoryChanged() {
                    self.hub.loadDevices(cloud: false)
                }
            }
            source.resume()
            observers.append(source)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        observers.forEach { $0.cancel() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.absoluteString == "qiju-devicehub://login" }) else { return }
        if window == nil { pendingLogin = true; return }
        present(.overview, nil)
        if hub.selected == nil { hub.showLogin = true }
        else { hub.alert = "请先完成当前设备操作，再打开米家登录。" }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(statusClick), name: .showQuickPanel, object: nil)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = statusIcon()
            button.toolTip = "栖居 · 家庭与车辆"
            button.target = self; button.action = #selector(statusClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: QuickPanel(hub: hub) { [weak self] page, d in
            self?.present(page, d)
        })
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 904, height: 696),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "栖居"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Color.paper)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        let host = NSHostingView(rootView: Dashboard(hub: hub))
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.contentMinSize = NSSize(width: 825, height: 590)
        window.setContentSize(NSSize(width: 904,height: min(696,(NSScreen.main?.visibleFrame.height ?? 800)-50)))
        window.center()
        window.setFrameAutosaveName("DeviceHubMainWindow")
        present(.overview, nil)
        observeLocalChanges()
        hub.refresh(cloud: false)
        if pendingLogin { hub.showLogin = true }
    }

    private func installMenu() {
        let menu = NSMenu()
        let app = NSMenu()
        let open = app.addItem(withTitle: "打开栖居", action: #selector(showWindow), keyEquivalent: "0")
        open.target = self
        let settings = app.addItem(withTitle: "接入与设置…", action: #selector(settings), keyEquivalent: ",")
        settings.target = self
        app.addItem(.separator())
        app.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "退出栖居", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(); menu.addItem(appItem); appItem.submenu = app
        let edit = NSMenu(title: "编辑")
        for (title,selector,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let editItem = NSMenuItem(); menu.addItem(editItem); editItem.submenu = edit
        NSApp.mainMenu = menu
    }

    private func statusIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 19), flipped: false) { _ in
            for mult in [CGFloat(1), -1] {
                func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: 10+mult*x,y:y) }
                let path = NSBezierPath()
                path.move(to: point(1.6,16.8)); path.line(to:point(8,13.9))
                path.line(to:point(8,2)); path.line(to:point(1.6,4.9)); path.close()
                path.lineJoinStyle = .round; path.lineWidth = 1.6
                NSColor.black.setStroke(); path.stroke()
            }
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 13.4,y: 8,width: 1.9,height: 1.9)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "栖居"
        return image
    }

    @objc func statusClick() {
        if popover.isShown { popover.close(); return }
        guard let button = item.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "打开栖居", action: #selector(showWindow), keyEquivalent: "").target = self
            menu.addItem(withTitle: "接入与设置", action: #selector(settings), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "退出栖居", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY-3), in: button)
            return
        }
        syncIfNeeded()
        if let view = popover.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            let size = view.fittingSize
            if size.width > 0 && size.height > 0 { popover.contentSize = size }
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
    private func syncIfNeeded() {
        hub.syncFavorites()
        hub.syncLocalNames()
        let now = Date().timeIntervalSince1970
        if hub.inventoryChanged() || now - (hub.miTime ?? 0) > 60 { hub.loadDevices(cloud: false) }
        if now - (hub.carTime ?? 0) > 900 { hub.loadCars() }
    }
    @objc func settings() { present(.settings,nil) }
    @objc func showWindow() { present(.overview,nil) }
    func present(_ page: Page, _ device: Device?) {
        guard window != nil else { return }
        popover.close()
        if hub.selected == nil && !hub.showLogin {
            hub.navigate(page)
            if let device { hub.selected = device }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func windowDidBecomeKey(_ notification: Notification) { syncIfNeeded() }
}

#if !UI_TEST
@main struct DeviceHub {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "--mi-bridge" {
            Task.detached { await MiBridge.serve(); exit(0) }
            dispatchMain()
        }
        if CommandLine.arguments.dropFirst().first == "--fleet-bridge" {
            Task.detached { await FleetBridge.serve(); exit(0) }
            dispatchMain()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
