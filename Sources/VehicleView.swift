import SwiftUI

struct Hero: View {
    let car: Vehicle
    var more = false
    var body: some View {
        ZStack {
            Landscape()
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(car.name).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                        Text(car.state).font(.system(size: 11, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.jade.opacity(0.11), in: Capsule()).foregroundStyle(Color.jade)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(number(car.battery)).font(.system(size: 41, weight: .semibold, design: .rounded))
                        Text("%").font(.system(size: 20, weight: .medium, design: .rounded))
                        Text(car.charging).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.ink.opacity(0.78)).padding(.leading, 7)
                    }.lineLimit(1)
                    if let battery = car.battery {
                        GeometryReader { g in
                            Capsule().fill(Color.ink.opacity(0.09)).overlay(alignment: .leading) {
                                Capsule().fill(battery <= 15 ? Color.ochre : Color.jade)
                                    .frame(width: g.size.width * min(1, max(0, battery/100)))
                            }
                        }.frame(width: 168,height: 5)
                    }
                    HStack(spacing: 14) {
                        Label(car.lockLabel, systemImage: car.locked == true ? "lock.fill" : car.locked == false ? "lock.open.fill" : "questionmark.circle")
                            .foregroundStyle(car.locked == false ? Color.ochre : Color.ink)
                        Label(car.climateLabel, systemImage: "fan")
                    }.font(.system(size: 12.5, weight: .medium)).padding(.top, 7)
                    Text(car.error == nil ? "上报于 " + timeText(car.oldest, full: true) : "状态暂时不可用")
                        .foregroundStyle(Color.ink.opacity(0.69)).font(.system(size: 11)).padding(.top, 1)
                }.frame(maxWidth: 246, alignment: .leading)
                Spacer(minLength: 0)
                if more {
                    Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 28).background(.thinMaterial, in: Circle())
                }
            }.padding(.leading, 24).padding(.trailing, 16).padding(.vertical, 17)
        }.frame(maxWidth: .infinity).frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 20)).contentShape(RoundedRectangle(cornerRadius: 20))
    }
}

struct CarDetails: View {
    @ObservedObject var hub: Hub
    let car: Vehicle
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Hero(car: car)
            if let error = car.error { Note(text: error) }
            HStack {
                Text(hub.liveIDs.contains(car.id) ? "上次在线查询" : "最近上报的缓存")
                    .font(.system(size: 14, weight: .medium))
                Spacer()
                AliasButton(hub: hub, id: car.id, original: car.original, name: car.name)
                Button { hub.loadCars() } label: { Label("读取缓存", systemImage: "arrow.clockwise") }
                    .disabled(hub.loadingCar)
                Button { hub.loadCars(live: car.id) } label: { Label("在线查询", systemImage: "bolt.horizontal.circle") }
                    .disabled(hub.loadingCar).help("先确认车辆在线，休眠时跳过，不发送唤醒指令")
            }
            Text("各项上报时间可能不同。在线查询仅在车辆在线时读取，不主动唤醒车辆。")
                .font(.system(size: 12)).foregroundStyle(Color.muted)
            metrics("电池与充电", "battery.75percent", car.chargeTime, [
                ("电量", number(car.battery, "%")), ("充电上限", number(car.limit, "%")),
                ("功率", number(car.power, " kW")), ("预计剩余", number(car.remaining, " 小时"))
            ])
            metrics("车内环境", "fan", car.climateTime, [
                ("空调", car.ac.map { $0 ? "开启" : "关闭" } ?? "—"),
                ("车内温度", number(car.inside, " °C")), ("车外温度", number(car.outside, " °C"))
            ])
            metrics("车辆安全", "lock.shield", car.vehicleTime, [
                ("车锁", car.lockLabel), ("哨兵模式", car.sentry.map { $0 ? "开启" : "关闭" } ?? "—")
            ])
            CopyCommand(command: "qiju car --id " + car.id)
        }
    }
    func metrics(_ name: String, _ icon: String, _ time: Double?, _ pairs: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(name, systemImage: icon).font(.system(size: 14,weight: .semibold))
                Spacer()
                Text("上报于 " + timeText(time, full: true)).font(.system(size: 11.5)).foregroundStyle(Color.muted)
            }
            HStack {
                ForEach(pairs, id: \.0) { pair in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pair.0).font(.system(size: 12)).foregroundStyle(Color.muted)
                        Text(pair.1).font(.system(size: 16,weight: .medium)).monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(18).panel()
    }
}
