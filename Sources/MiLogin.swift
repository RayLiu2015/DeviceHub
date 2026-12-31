import SwiftUI
import MijiaCore

struct MiLogin: View {
    @ObservedObject var hub: Hub
    @State private var region: String
    @State private var request = UUID()
    @State private var image: NSImage?
    @State private var failure: String?
    @State private var loading = true
    @State private var syncing = false
    @State private var expiry: Date?
    @State private var confirmed: Session?

    init(hub: Hub) {
        self.hub = hub
        _region = State(initialValue: hub.region ?? "cn")
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Mark().frame(width: 39, height: 39)
                VStack(alignment: .leading, spacing: 5) {
                    Text(hub.connected ? "重新登录米家" : "登录米家").font(.system(size: 21, weight: .semibold))
                    Text("在手机米家 App 中扫码并确认").font(.system(size: 13)).foregroundStyle(Color.muted)
                }
                Spacer()
                IconButton("xmark", "取消登录") { cancel() }.disabled(syncing)
                    .keyboardShortcut(.cancelAction)
            }
            Divider()
            HStack {
                Text("账号地区").foregroundStyle(Color.muted)
                Spacer()
                Picker("账号地区", selection: $region) {
                    ForEach(xiaomiRegions, id: \.id) { item in Text(item.name).tag(item.id) }
                }.labelsHidden().frame(width: 142).disabled(syncing)
                .onChange(of: region) { _,_ in reset() }
            }
            ZStack {
                RoundedRectangle(cornerRadius: 17).fill(image == nil ? Color.tile : .white)
                if let image {
                    Image(nsImage: image).interpolation(.none).resizable().scaledToFit().padding(10)
                        .accessibilityLabel("米家登录二维码").privacySensitive()
                } else if let failure {
                    VStack(spacing: 13) {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 30)).foregroundStyle(Color.ochre)
                        Text(failure).multilineTextAlignment(.center).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        Button(confirmed == nil ? "刷新二维码" : "重试同步") { request = UUID() }
                            .buttonStyle(.borderedProminent)
                    }.padding(15)
                } else {
                    VStack(spacing: 15) {
                        ProgressView().controlSize(.regular)
                        Text(syncing ? "正在同步家庭和设备…" : "正在获取二维码…").font(.system(size: 13))
                    }.foregroundStyle(Color.muted)
                }
            }.frame(width: 234, height: 234)
                .overlay(RoundedRectangle(cornerRadius: 17).stroke(Color.muted.opacity(0.14), lineWidth: 1))
            HStack(spacing: 8) {
                if image != nil, let expiry {
                    Circle().fill(Color.jade).frame(width: 6, height: 6)
                    Text("等待手机确认").font(.system(size: 13, weight: .medium))
                    Text(timerInterval: Date()...max(Date().addingTimeInterval(0.1), expiry), countsDown: true)
                        .monospacedDigit().font(.system(size: 12)).foregroundStyle(Color.muted).frame(width: 40)
                } else {
                    Text(syncing ? "已收到手机确认" : confirmed != nil ? "已确认，等待同步" : loading ? "连接小米账号服务" : "登录尚未完成")
                        .font(.system(size: 13)).foregroundStyle(Color.muted)
                }
                Spacer()
                Button(confirmed == nil ? "换一张" : "重新扫码") { reset() }.disabled(syncing || loading)
                    .buttonStyle(.link)
            }
            Divider()
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lock.shield").foregroundStyle(Color.jade)
                Text(hub.connected ? "同步成功后替换本机登录。切换账号或地区后，设备控制权限将重置。" : "地区需与手机米家一致。登录凭证保存在本机钥匙串，设备默认只读。")
                    .font(.system(size: 12)).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(24).frame(width: 388).background(Color.paper).foregroundStyle(Color.ink).tint(Color.jade)
            .interactiveDismissDisabled(syncing)
            .task(id: request) { await begin(request) }
            .onDisappear { image = nil; confirmed = nil }
    }

    private func reset() {
        image = nil; failure = nil; confirmed = nil; loading = true
        request = UUID()
    }
    private func cancel() {
        image = nil
        confirmed = nil
        hub.showLogin = false
    }

    @MainActor private func begin(_ ticketID: UUID) async {
        #if UI_TEST
        image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: "合成预览")
        expiry = Date().addingTimeInterval(300)
        loading = false
        #else
        guard MiBridge.production else { failure = "演示环境不连接真实账号。"; loading = false; return }
        loading = true; failure = nil
        var renewals = 0
        while !Task.isCancelled && request == ticketID && hub.showLogin {
            do {
                if confirmed == nil {
                    let login = QRLogin()
                    let ticket = try await login.start()
                    let data = try await login.image(ticket)
                    try Task.checkCancellation()
                    guard request == ticketID, hub.showLogin else { return }
                    guard let code = NSImage(data: data), code.isValid else { throw CloudError.badResponse }
                    expiry = Date().addingTimeInterval(ticket.timeout)
                    image = code
                    loading = false
                    let session = try await login.wait(ticket, region: region)
                    try Task.checkCancellation()
                    guard request == ticketID, hub.showLogin else { return }
                    confirmed = session
                }
                guard let session = confirmed else { throw MiIssue.invalid }
                image = nil
                syncing = true
                let result = try await MiBridge.discover(session)
                try Task.checkCancellation()
                guard request == ticketID, hub.showLogin else { return }
                try MiVault.shared.login(session, devices: result.devices)
                confirmed = nil
                hub.loginCompleted(region: session.region)
                return
            } catch {
                guard !Task.isCancelled, request == ticketID, hub.showLogin else { return }
                image = nil
                syncing = false
                if case CloudError.loginTimeout = error, renewals < 2 {
                    renewals += 1; loading = true
                    continue
                }
                loading = false
                if case CloudError.authExpired = error { confirmed = nil }
                failure = MiIssue.explain(error)
                return
            }
        }
        #endif
    }
}

struct LoginInvitation: View {
    @ObservedObject var hub: Hub
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "qrcode.viewfinder").font(.system(size: 30, weight: .regular))
                .foregroundStyle(Color.jade).frame(width: 58,height: 58)
                .background(Color.jade.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 6) {
                Text("把家里的设备接入栖居").font(.system(size: 16, weight: .semibold))
                Text("用手机米家扫码，同步家庭、房间和设备。").font(.system(size: 12)).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("登录米家") { hub.showLogin = true }.buttonStyle(.borderedProminent).controlSize(.large)
        }.padding(20).panel()
    }
}

struct MiAccountPanel: View {
    @ObservedObject var hub: Hub
    @State private var confirmLogout = false
    @AppStorage(MiBridge.preference) private var directOnTimeout = false
    var body: some View {
        if hub.connected {
            HStack {
                Label("已登录 · " + (xiaomiRegions.first { $0.id == hub.region }?.name ?? "米家"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.jade).fontWeight(.medium)
                Spacer()
                Button("重新扫码") { hub.showLogin = true }.disabled(hub.loadingMi)
                Button("退出登录") { confirmLogout = true }.disabled(hub.loadingMi)
            }.alert("退出米家登录？", isPresented: $confirmLogout) {
                Button("取消", role: .cancel) {}
                Button("退出登录", role: .destructive) { hub.logout() }
            } message: { Text("移除栖居的米家登录、设备清单和控制权限。保留本机收藏、别名与特斯拉授权。") }
            HStack {
                Text("\(hub.homes.count) 个家庭，\(hub.devices.count) 台设备，\(hub.devices.filter(\.permitted).count) 台允许控制")
                Spacer()
                Button("同步米家云") { hub.loadDevices(cloud: true) }.disabled(hub.loadingMi)
            }
            if let stamp = hub.savedTime {
                Label("上次同步于 " + timeText(stamp, full: true), systemImage: "clock").font(.caption)
                    .foregroundStyle(hub.oldList ? Color.ochre : .muted)
            }
            Toggle("显示离线设备", isOn: $hub.showHidden).toggleStyle(.switch).controlSize(.small)
            Text("在设备详情中逐台允许控制。窗口、qiju 和 MCP 共用权限，执行前会核对属性和当前值。")
            ForEach(hub.devices.filter(\.permitted)) { d in
                HStack {
                    Label(d.name, systemImage: "checkmark.shield").lineLimit(1)
                    Text(d.room).foregroundStyle(Color.muted)
                    Spacer()
                    Button("管理") { hub.selected = d }
                }
            }
        } else {
            Button("扫码登录米家") { hub.showLogin = true }.buttonStyle(.borderedProminent)
            Text("登录后可查看家庭、房间和设备。凭证只保存在这台 Mac 的钥匙串中。")
        }
        if let error = hub.miError ?? hub.warning { Note(text: error) }
        Divider()
        Toggle("米家云读取超时时直连重试一次", isOn: $directOnTimeout)
            .toggleStyle(.switch).controlSize(.small).disabled(!MiBridge.production)
        Text("先使用系统网络。开启后，仅家庭、设备清单和状态查询超时才直连小米，可能显示当前网络出口 IP。登录和写入保持原连接。")
            .font(.system(size: 12)).foregroundStyle(Color.muted)
    }
}
