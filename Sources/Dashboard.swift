import SwiftUI

extension View {
    func panel(radius: CGFloat = 16) -> some View {
        self.background(Color.tile, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Color.line.opacity(0.72), lineWidth: 0.8))
    }
    func flat() -> some View { self.buttonStyle(.plain) }
}

struct IconButton: View {
    let icon, help: String
    let action: () -> Void
    @State private var hover = false
    init(_ icon: String, _ title: String, action: @escaping () -> Void) {
        self.icon = icon; help = title; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30).foregroundStyle(hover ? Color.jade : .muted)
                .background(hover ? Color.jade.opacity(0.12) : Color.clear, in: Circle())
                .contentShape(Circle())
        }.flat().onHover { hover = $0 }.help(help).accessibilityLabel(help)
    }
}

struct RefreshButton: View {
    @ObservedObject var hub: Hub
    var body: some View {
        Group {
            if hub.loading {
                ProgressView().controlSize(.small).frame(width: 30, height: 30)
                    .help("正在读取设备与车辆…")
            } else {
                IconButton("arrow.clockwise", "刷新设备清单和车辆缓存  ⌘R") { hub.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}

struct Note: View {
    var text: String
    var color: Color = .ochre
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "info.circle")
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12)).foregroundStyle(color).padding(.vertical, 9).padding(.horizontal, 12)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct SideBar: View {
    @ObservedObject var hub: Hub
    @State private var hover: Page?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 11) {
                Mark().frame(width: 35, height: 35)
                Text("栖居").font(.system(size: 21, weight: .semibold)).tracking(2).foregroundStyle(Color.ink)
            }.padding(.horizontal, 12).padding(.bottom, 23)
            item(.overview, "square.grid.2x2.fill")
            item(.favorites, "star.fill", hub.devices.filter(\.favorite).count)
            item(.car, "car.fill", hub.cars.count)
            Text("家庭").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.muted)
                .padding(.top, 24).padding(.bottom, 4).padding(.leading, 13)
            ForEach(hub.homes, id: \.self) { h in
                item(.home(h), "house.fill", hub.shown.filter { $0.home == h }.count)
            }
            if hub.homes.isEmpty && hub.loadingMi { ProgressView().controlSize(.small).padding() }
            Spacer(minLength: 8)
            item(.settings, "slider.horizontal.3")
            Divider().padding(.horizontal, 8).padding(.vertical, 8)
            HStack {
                Circle().fill(hub.miError == nil && hub.carError == nil && hub.warning == nil && !hub.oldList ? Color.jade : .ochre)
                    .frame(width: 6, height: 6)
                Text(hub.loading ? "正在读取…" : !hub.connected ? "尚未登录米家" : hub.miTime.map { "清单读取 " + timeText($0) } ?? "等待接入")
                    .font(.system(size: 11)).foregroundStyle(Color.muted).lineLimit(1)
                Spacer()
                IconButton("power", "退出栖居") { NSApp.terminate(nil) }
            }.padding(.leading, 13).padding(.trailing, 4)
        }.padding(.horizontal, 13).padding(.bottom, 12).padding(.top, 30)
        .frame(width: 184).background(Color.rail)
    }
    func item(_ page: Page, _ icon: String, _ count: Int? = nil) -> some View {
        let active = hub.page == page
        return Button { hub.navigate(page) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18).font(.system(size: 14, weight: .medium))
                Text(page.title).lineLimit(1).font(.system(size: 14, weight: active ? .semibold : .regular))
                Spacer(minLength: 2)
                if let count { Text("\(count)").font(.system(size: 12)).monospacedDigit().opacity(0.8) }
            }.padding(.horizontal, 12).frame(height: 39)
            .foregroundStyle(active ? Color.jade : Color.ink)
            .background(Color.jade.opacity(active ? 0.13 : hover == page ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }.flat().onHover { hover = $0 ? page : nil }
    }
}

struct Dashboard: View {
    @ObservedObject var hub: Hub
    @FocusState private var searching: Bool
    var showSearch: Bool { hub.page != .car && hub.page != .settings }
    var subtitle: String {
        switch hub.page {
        case .overview: "\(hub.homes.count) 个家庭  ·  \(hub.onlineCount) 台在线  ·  \(hub.cars.count) 辆车"
        case .home: "\(hub.rooms.count) 个房间  ·  \(hub.base.filter(\.online).count) 台在线"
        case .car: "特斯拉  ·  只读接入"
        case .favorites: "收藏的设备优先显示在菜单栏"
        case .settings: "管理连接方式和显示偏好"
        }
    }
    var body: some View {
        HStack(spacing: 0) {
            SideBar(hub: hub)
            Divider().opacity(0.4)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(hub.page.title).font(.system(size: 26, weight: .bold)).foregroundStyle(Color.ink)
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    if showSearch {
                        HStack(spacing: 7) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
                            TextField("搜索设备或房间", text: $hub.query).textFieldStyle(.plain)
                                .focused($searching).onExitCommand { hub.query = ""; searching = false }
                            if !hub.query.isEmpty {
                                Button { hub.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.muted) }.flat()
                            } else { Text("⌘F").font(.system(size: 11)).foregroundStyle(Color.muted) }
                        }.padding(.horizontal, 11).frame(width: 185, height: 33).panel(radius: 11)
                    }
                    IconButton("menubar.rectangle", "打开菜单栏速览  ⇧⌘M") {
                        NotificationCenter.default.post(name: .showQuickPanel, object: nil)
                    }.keyboardShortcut("m", modifiers: [.command,.shift]).padding(2).panel(radius: 12)
                    RefreshButton(hub: hub).padding(2).panel(radius: 12)
                }.padding(.horizontal, 26).padding(.top, 24).padding(.bottom, 20)
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        if hub.page == .settings {
                            SettingsView(hub: hub)
                        } else {
                            if hub.page == .car || (hub.page == .overview && hub.query.isEmpty) {
                                if let err = hub.carError { Note(text: err + (hub.cars.isEmpty ? "" : " 以下为上一次查询结果。")) }
                                if hub.cars.isEmpty {
                                    if hub.loadingCar { LoadingTile(title: "正在读取车辆上报…").frame(height: 154) }
                                    else if hub.carError == nil && hub.fleetConfigured { Note(text: "未找到已授权的特斯拉车辆。") }
                                    else if hub.carError == nil && hub.page == .car {
                                        Button("接入特斯拉 Fleet API…") { hub.navigate(.settings) }
                                    }
                                } else {
                                    ForEach(hub.cars) { car in
                                        if hub.page == .car {
                                            CarDetails(hub: hub, car: car)
                                        } else {
                                            Button { hub.navigate(.car) } label: { Hero(car: car, more: true) }.flat()
                                                .help("查看车辆状态和上报时间")
                                        }
                                    }
                                }
                            }
                            if showSearch { DeviceGrid(hub: hub) }
                        }
                    }.padding(.horizontal, 26).padding(.bottom, 26).frame(maxWidth: .infinity, alignment: .leading)
                }.id(hub.page)
            }
        }.background(Color.paper).foregroundStyle(Color.ink).tint(Color.jade)
        .frame(minWidth: 825, minHeight: 590)
        .background(Button("") { if showSearch { searching = true } }.keyboardShortcut("f").hidden())
        .sheet(isPresented: $hub.showLogin) { MiLogin(hub: hub) }
        .sheet(item: $hub.selected) { device in DetailView(hub: hub, device: device) }
        .alert("栖居", isPresented: Binding(get: { hub.alert != nil }, set: { if !$0 { hub.alert = nil } })) {
            Button("好") { hub.alert = nil }
        } message: { Text(hub.alert ?? "") }
    }
}

struct LoadingTile: View {
    let title: String
    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(title).foregroundStyle(Color.muted)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }
}

struct DeviceGrid: View {
    @ObservedObject var hub: Hub
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 9) {
                Text("设备").font(.system(size: 18, weight: .semibold))
                Text("\(hub.filtered.count)").foregroundStyle(Color.muted).font(.system(size: 14))
                Spacer()
                if hub.connected {
                    Text(hub.listLabel).font(.caption).foregroundStyle(hub.oldList ? Color.ochre : .muted)
                    Menu {
                        Toggle("仅在线", isOn: $hub.onlineOnly)
                        Toggle("显示离线设备", isOn: $hub.showHidden)
                    } label: {
                        Label("筛选", systemImage: hub.onlineOnly || hub.showHidden ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }.menuStyle(.borderlessButton).fixedSize()
                }
            }
            if let err = hub.miError ?? hub.warning {
                Note(text: err + (hub.miError != nil && !hub.devices.isEmpty ? " 以下为上次读取的清单。" : ""))
            }
            if hub.connected, let error = hub.warning ?? hub.miError, error.contains("登录") || error.contains("426") {
                Button("重新登录米家") { hub.showLogin = true }
            }
            if hub.oldList && hub.warning == nil && hub.miError == nil {
                Note(text: "清单已超过一天，在线状态可能有变化。点击右上角刷新可重试米家云同步。")
            }
            if !hub.rooms.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach([""] + hub.rooms, id: \.self) { room in
                            let active = hub.room == room
                            Button { hub.room = room } label: {
                                Text(room.isEmpty ? "全部房间" : room)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(active ? Color.tile : Color.muted)
                                    .padding(.horizontal, 13).frame(height: 29)
                                    .background(active ? Color.jade : Color.rail, in: Capsule())
                                    .contentShape(Capsule())
                            }.flat()
                        }
                    }
                }
            }
            if hub.filtered.isEmpty {
                if hub.loadingMi { LoadingTile(title: "正在读取米家设备…").frame(height: 130) }
                else if !hub.connected { LoginInvitation(hub: hub) }
                else if hub.devices.isEmpty {
                    VStack(spacing: 10) {
                        Text("这个地区还没有可显示的设备。").foregroundStyle(Color.muted)
                        Button("检查登录地区") { hub.showLogin = true }
                    }.frame(maxWidth: .infinity).padding(25).panel()
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: hub.page == .favorites ? "star" : "magnifyingglass").font(.title2)
                        Text(hub.page == .favorites && hub.base.isEmpty ? "点击设备卡片上的星标，添加到收藏。" : "没有符合条件的设备。")
                        if hub.base.isEmpty && hub.page == .favorites {
                            Button("去总览") { hub.navigate(.overview) }
                        } else {
                            Button("清除筛选并显示离线设备") { hub.clearFilter(); hub.showHidden = true }
                        }
                    }.foregroundStyle(Color.muted).frame(maxWidth: .infinity).padding(25).panel()
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 184), spacing: 12)], spacing: 12) {
                    ForEach(hub.filtered) { device in
                        DeviceTile(hub: hub, device: device)
                    }
                }
            }
        }
    }
}

struct DeviceBadge: View {
    let device: Device
    var size: CGFloat = 38
    var body: some View {
        let (symbol, color) = device.artwork
        let hue = device.online ? color : Color.muted
        Image(systemName: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "switch.2" : symbol)
            .font(.system(size: size * 0.49, weight: .medium)).foregroundStyle(hue)
            .frame(width: size, height: size).background(hue.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.33))
    }
}

struct DeviceTile: View {
    @ObservedObject var hub: Hub
    let device: Device
    @State private var hover = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button { hub.selected = device } label: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 9) {
                        DeviceBadge(device: device)
                        HStack(spacing: 4) {
                            Circle().fill(device.online ? Color.jade : Color.muted).frame(width: 5, height: 5)
                            Text(device.online ? "在线" : "离线")
                        }.font(.system(size: 11)).foregroundStyle(device.online ? Color.jade : Color.muted)
                        Spacer()
                    }
                    Text(device.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).padding(.top, 12)
                    if let reading = hub.recent[device.id] {
                        Text(reading).font(.system(size: 11)).foregroundStyle(Color.jade).lineLimit(1).padding(.top, 4)
                    }
                    HStack(spacing: 5) {
                        Text("\(device.home) · \(device.room)").lineLimit(1)
                        if device.permitted { Image(systemName: "checkmark.shield").help("已允许栖居控制") }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                    }.foregroundStyle(Color.muted).font(.system(size: 12)).padding(.top, 4)
                }.padding(14).contentShape(Rectangle())
            }.flat().help(device.name + " · 查看详情")
            Button { hub.toggleFavorite(device) } label: {
                if hub.updating.contains(device.id) {
                    ProgressView().controlSize(.small).frame(width: 32, height: 32)
                } else {
                    Image(systemName: device.favorite ? "star.fill" : "star")
                        .font(.system(size: 14)).foregroundStyle(device.favorite ? Color.ochre : Color.muted.opacity(0.65))
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
            }.flat().disabled(hub.loadingMi || hub.updating.contains(device.id))
                .help(device.favorite ? "取消收藏" : "收藏到菜单栏").padding(7)
        }
        .panel(radius: 15)
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.jade.opacity(hover ? 0.5 : 0), lineWidth: 1).allowsHitTesting(false))
        .onHover { hover = $0 }
    }
}
