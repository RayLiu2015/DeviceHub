import SwiftUI

enum FleetBridge {
    private static let vault = LocalKeychain(service: "org.devicehub.qiju.Fleet", label: "栖居 · Fleet 只读授权")

    // Only the app's explicit settings action can replace the credential.
    @MainActor static func save(_ access: FleetAccess?) throws {
        guard MiBridge.production else { throw FleetIssue.unavailable }
        if let access, !access.isValid { throw FleetIssue.invalid }
        try vault.replace(try access.map { try JSONEncoder().encode($0) })
    }

    static func serve() async {
        let response: Data
        do {
            guard MiBridge.production else { throw FleetIssue.unavailable }
            let input = FileHandle.standardInput.readData(ofLength: 513)
            guard input.count <= 512,
                  let query = try? JSONDecoder().decode(FleetQuery.self, from: input) else { throw FleetIssue.invalid }
            let reply: FleetReply
            if let data = try vault.read() {
                let access = try JSONDecoder().decode(FleetAccess.self, from: data)
                reply = try await FleetReader(access: access).query(query)
            } else {
                reply = FleetReply(configured: false, items: [])
            }
            response = try JSONEncoder().encode(reply)
        } catch {
            let failure = (error as? FleetIssue) ?? .unavailable
            response = (try? JSONEncoder().encode(["error": failure.message])) ?? Data()
        }
        FileHandle.standardOutput.write(response)
    }
}

struct FleetSettings: View {
    @ObservedObject var hub: Hub
    @State private var edit = false
    @State private var confirmRemoval = false
    @State private var region = FleetRegion.cn
    @State private var token = ""
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("可选。默认读取最近上报的电量、空调和车锁状态。不会请求位置、唤醒或控制车辆。")
            if let err = issue ?? hub.carError ?? hub.cars.first?.error { Note(text: err) }
            HStack {
                Button(hub.fleetConfigured ? "更新授权…" : "接入 Fleet API…") {
                    issue = nil
                    token = ""
                    edit = true
                }
                if hub.fleetConfigured {
                    Button("查看车库") { hub.navigate(.car) }
                }
                if hub.fleetConfigured || hub.carError != nil {
                    Button("移除授权…", role: .destructive) { confirmRemoval = true }
                }
            }
            .disabled(hub.loadingCar || !MiBridge.production)
        }
        .confirmationDialog("从本机钥匙串移除特斯拉访问令牌？", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("移除本机授权", role: .destructive) { update(nil) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("不影响米家或 Tesla 账户中的其他授权。需要撤回应用授权时，请使用 Tesla 账户管理。")
        }
        .sheet(isPresented: $edit, onDismiss: { token = ""; issue = nil }) {
            VStack(alignment: .leading, spacing: 14) {
                Text("接入特斯拉").font(.title2.bold())
                Text("使用你自己申请的 Fleet API 应用和车辆信息读取权限。仅填写访问令牌。请勿使用账户密码、客户端密钥或刷新令牌。")
                Picker("车辆地区", selection: $region) {
                    ForEach(FleetRegion.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                SecureField("Access Token", text: $token).textFieldStyle(.roundedBorder).privacySensitive()
                Text("保存后会向所选地区的 Tesla 接口读取车辆。令牌仅保存在本机钥匙串，过期后需更新。调用可能产生 Fleet API 费用。")
                    .font(.callout).foregroundStyle(.secondary)
                if let issue { Text(issue).foregroundStyle(.red) }
                HStack {
                    Link("Tesla 授权文档", destination: URL(string: "https://developer.tesla.com/docs/fleet-api/authentication/third-party-tokens")!)
                    Spacer()
                    Button("取消") { edit = false }.keyboardShortcut(.cancelAction)
                    Button("保存并读取") {
                        update(FleetAccess(region: region, token: token.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }.disabled(hub.loadingCar || token.isEmpty)
                }
            }.padding(24).frame(width: 445)
        }
    }

    private func update(_ access: FleetAccess?) {
        guard !hub.loadingCar else { return }
        do {
            try FleetBridge.save(access)
            token = ""
            issue = nil
            edit = false
            hub.cars = []
            hub.liveIDs.removeAll()
            hub.fleetConfigured = access != nil
            hub.carTime = nil
            hub.carError = nil
            if access != nil { hub.loadCars() }
        } catch {
            issue = (error as? FleetIssue)?.message ?? "无法更新本机钥匙串，请解锁后重试。"
        }
    }
}
