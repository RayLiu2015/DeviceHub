import SwiftUI

private struct Plan {
    let prop: Property
    let value: String
    var description: String {
        let after = prop.control == "bool" ? (value == "on" ? "开启" : "关闭") : value + (prop.unit ?? "")
        return prop.label + "   " + prop.text + "  →  " + after
    }
}

private struct NumericControl: View {
    let prop: Property
    let limits: [Int]
    let original: Int
    let apply: (String) -> Void
    @State private var candidate: Int?
    var body: some View {
        let value = Binding(get: { candidate ?? original }, set: { candidate = $0 })
        HStack(spacing: 12) {
            Text("\(limits[0])").font(.caption).foregroundStyle(Color.muted)
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                   in: Double(limits[0])...Double(limits[1]), step: Double(limits[2])) { Text(prop.label) }
                .labelsHidden()
            Text("\(limits[1])").font(.caption).foregroundStyle(Color.muted)
            Stepper("\(value.wrappedValue)\(prop.unit ?? "")", value: value, in: limits[0]...limits[1], step: limits[2])
                .fixedSize()
            Button("设置") { apply(String(value.wrappedValue)) }.disabled(value.wrappedValue == original)
        }
    }
}

struct DetailView: View {
    @ObservedObject var hub: Hub
    let device: Device
    @Environment(\.dismiss) private var dismiss
    @State private var result: Response?
    @State private var warning: String?
    @State private var notice: String?
    @State private var busy = false
    @State private var sending = false
    @State private var plan: Plan?
    @State private var revision = 0
    @State private var askPermission = false
    private var allowed: Bool { hub.devices.first { $0.id == device.id }?.permitted ?? device.permitted }

    private var displayName: String { hub.devices.first(where: { $0.id == device.id })?.name ?? device.name }
    private var adjustable: [Property] { result?.properties?.filter { $0.control != nil } ?? [] }
    private var others: [Property] { result?.properties?.filter { $0.control == nil } ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                DeviceBadge(device: device, size: 48)
                VStack(alignment: .leading, spacing: 5) {
                    Text(displayName).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                    Text(device.home + " · " + device.room + "  ·  " + (device.online ? "清单在线" : "清单离线"))
                        .foregroundStyle(Color.muted).font(.system(size: 12))
                }
                Spacer()
                AliasButton(hub: hub, id: device.id, original: device.original, name: displayName)
                    .disabled(sending)
                if device.online {
                    IconButton("arrow.clockwise", "重新读取") { reload() }.disabled(busy || sending)
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).disabled(sending)
            }.padding(21)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let notice { Note(text: notice, color: .jade) }
                    if let warning {
                        Note(text: warning)
                        if warning.contains("426") || warning.contains("扫码") {
                            Button("重新登录米家") {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { hub.showLogin = true }
                            }
                        }
                    }
                    if (result != nil && result?.canControl == true) || allowed {
                        HStack(spacing: 10) {
                            Label(allowed ? "允许栖居、CLI 和 MCP 控制" : "仅允许读取状态",
                                  systemImage: allowed ? "checkmark.shield.fill" : "lock.shield")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(allowed ? Color.jade : .muted)
                            Spacer()
                            Button(allowed ? "改为只读" : "允许控制…") { askPermission = true }
                                .disabled(busy || sending || hub.loadingMi || hub.updating.contains(device.id))
                        }.padding(13).panel(radius: 12)
                        .alert(allowed ? "将「\(displayName)」改为只读？" : "允许栖居控制「\(displayName)」？", isPresented: $askPermission) {
                            Button("取消", role: .cancel) {}
                            Button(allowed ? "改为只读" : "允许控制") {
                                do {
                                    try hub.allow(device, enabled: !allowed)
                                    if device.online { reload() }
                                } catch { warning = MiIssue.explain(error) }
                            }
                        } message: {
                            Text(device.home + " · " + device.room + "\n" + (allowed ? "同时关闭栖居窗口、命令行和 MCP 的控制权限。" : "授权后，栖居窗口、本机 qiju 和米家 MCP 可修改该设备支持的控制项。授权本身不会改变设备状态。"))
                        }
                    }
                    if !device.online {
                        Note(text: "这台设备在米家清单中离线。请核对供电和网络，刷新清单后再试。")
                    } else if busy || sending {
                        ProgressView(sending ? "正在发送并读回确认…" : "正在读取设备状态…")
                            .controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 26)
                    } else if result != nil {
                        Text((result?.via ?? "米家") + (result?.directRetry == true ? " · 直连重试" : "") + " · 读取于 " + timeText(result?.time, full: true))
                            .font(.caption).foregroundStyle(Color.muted)
                        if !adjustable.isEmpty {
                            Text("设备控制").font(.headline)
                            VStack(spacing: 16) {
                                ForEach(adjustable) { prop in
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack {
                                            Text(prop.label).fontWeight(.medium)
                                            Spacer()
                                            Text(prop.text).foregroundStyle(Color.muted)
                                            if prop.control == "bool" {
                                                Button(prop.current == 1 ? "关闭" : "开启") {
                                                    plan = Plan(prop: prop, value: prop.current == 1 ? "off" : "on")
                                                }
                                            }
                                        }
                                        if let limits = prop.limits, limits.count == 3, let value = prop.current {
                                            NumericControl(prop: prop, limits: limits, original: value) {
                                                plan = Plan(prop: prop, value: $0)
                                            }.id(revision)
                                        }
                                    }
                                }
                            }.padding(16).panel()
                        } else if result?.canControl != true {
                            Note(text: "这台设备目前只提供状态查询。", color: .muted)
                        }
                        if !others.isEmpty {
                            Text("设备状态").font(.headline)
                            VStack(spacing: 0) {
                                ForEach(others) { prop in
                                    HStack {
                                        Text(prop.label).foregroundStyle(Color.muted).help(prop.name)
                                        Spacer()
                                        Text(prop.text).fontWeight(.medium)
                                    }.padding(.vertical, 10)
                                    if prop.id != others.last?.id { Divider() }
                                }
                            }.padding(.horizontal, 16).padding(.vertical, 4).panel()
                        } else if adjustable.isEmpty { Text("没有可显示的属性。").foregroundStyle(Color.muted) }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("型号  " + device.model).font(.system(size: 12)).foregroundStyle(Color.muted).textSelection(.enabled)
                        CopyCommand(command: "qiju get " + device.id)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
        }.frame(width: 500, height: 530).background(Color.paper).foregroundStyle(Color.ink).tint(Color.jade)
            .onAppear { if device.online { reload() } }
            .interactiveDismissDisabled(sending)
            .alert("确认调整「\(displayName)」？", isPresented: Binding(get: { plan != nil }, set: { if !$0 { plan = nil } }), presenting: plan) { pending in
                Button("取消",role: .cancel) {}
                Button("确认执行") { send(pending) }
            } message: { pending in Text(device.home + " · " + device.room + "\n" + pending.description) }
    }

    private func reload(keepNotice: Bool = false) {
        guard !busy && !sending else { return }
        busy = true
        result = nil
        warning = nil
        if !keepNotice { notice = nil }
        Task {
            defer { busy = false }
            do {
                result = try await Bridge.run(["get", device.id])
                hub.remember(result)
                revision += 1
            } catch { warning = error.localizedDescription; hub.recent.removeValue(forKey: device.id) }
        }
    }
    private func send(_ pending: Plan) {
        guard !sending, let expected = pending.prop.current else { return }
        sending = true
        notice = nil; warning = nil
        Task {
            do {
                let r = try await Bridge.run(["set", device.id, pending.prop.name, pending.value, "--expect", String(expected), "--apply"])
                guard r.applied == true || r.unchanged == true else { throw HubError(message: "未能确认修改，请先读取设备状态。") }
                notice = r.applied == true ? "已读回确认 · " + pending.description : "设备已处于目标状态。"
                sending = false
                reload(keepNotice: true)
            } catch {
                warning = error.localizedDescription
                hub.recent.removeValue(forKey: device.id)
                result = nil
                sending = false
            }
        }
    }
}

struct CopyCommand: View {
    let command: String
    @State private var copied = false
    var body: some View {
        HStack {
            Text(command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            Spacer()
            IconButton(copied ? "checkmark" : "doc.on.doc", "复制命令") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
            }
        }.padding(.horizontal, 10).padding(.vertical, 3).background(Color.rail, in: RoundedRectangle(cornerRadius: 9))
    }
}

struct LocalNetworkHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("局域网访问由「系统设置 → 隐私与安全 → 本地网络」管理。若列表中没有栖居，可点「＋」添加正式版应用。")
                .font(.system(size: 12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            Button("打开隐私与安全设置") {
                guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") else { return }
                NSWorkspace.shared.open(url)
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var hub: Hub
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            group("米家", "house") {
                MiAccountPanel(hub: hub)
                Divider()
                LocalNetworkHelp()
            }
            group("特斯拉", "car") { FleetSettings(hub: hub) }
            group("命令行与 MCP", "terminal") {
                Text("使用 qiju mcp 连接本地 MCP 客户端。菜单栏、命令行和 MCP 共用登录、收藏、别名和权限。设备设置默认只预览。")
                CopyCommand(command: "qiju login")
                CopyCommand(command: "qiju status")
                CopyCommand(command: "qiju list --online --json")
                CopyCommand(command: "qiju car")
                CopyCommand(command: "qiju set --help")
            }
            HStack {
                Text("栖居  " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")).font(.caption).foregroundStyle(Color.muted)
                Spacer()
                Button("退出栖居") { NSApp.terminate(nil) }
            }
        }
    }
    func group<V: View>(_ title: String, _ icon: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(Color.ink)
            content().fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18).panel()
    }
}

struct AliasButton: View {
    @ObservedObject var hub: Hub
    let id, original, name: String
    @State private var opened = false
    @State private var draft = ""
    @State private var busy = false
    @State private var issue: String?
    var body: some View {
        IconButton("pencil", "编辑本机别名") {
            issue = nil
            draft = name == original ? "" : name
            opened.toggle()
        }.popover(isPresented: $opened, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("本机别名").font(.headline)
                Text("原名 · " + original).font(.system(size: 12)).lineLimit(2).foregroundStyle(Color.muted)
                TextField("留空恢复原名", text: $draft).textFieldStyle(.roundedBorder)
                    .onSubmit { save() }
                Text("只在栖居、qiju 和 MCP 中显示，最多 32 个字符。").font(.caption).foregroundStyle(Color.muted)
                if let issue { Note(text: issue) }
                HStack {
                    Button("恢复原名") { draft = ""; save() }.disabled(name == original)
                    Spacer()
                    Button("取消") { opened = false }
                    Button("保存") { save() }.buttonStyle(.borderedProminent).disabled(draft.count > 32)
                }
            }.padding(16).frame(width: 315).disabled(busy).tint(Color.jade)
        }
    }
    private func save() {
        guard !busy else { return }
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await Bridge.run(["alias", id, value.isEmpty || value == original ? "--clear" : value])
                hub.syncLocalNames()
                opened = false
            } catch { issue = error.localizedDescription }
        }
    }
}
