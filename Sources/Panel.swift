import SwiftUI
import AppKit

private let blue = Color(red: 0.02, green: 0.47, blue: 1)
private let pink = Color(red: 0.98, green: 0.28, blue: 0.59)

private struct Tile<Content: View>: View {
    let name: String, detail: String
    let content: Content
    init(_ name: String, _ detail: String = "", @ViewBuilder _ content: () -> Content) {
        self.name = name; self.detail = detail; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(name).foregroundStyle(blue).fontWeight(.medium)
                Spacer(); Text(detail).monospacedDigit()
            }
            content
        }.padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.black.opacity(0.11)))
    }
}

private struct Row: View {
    let label: String, value: String
    init(_ label: String, _ value: String) { self.label = label; self.value = value }
    var body: some View {
        HStack { Text(label).lineLimit(1).truncationMode(.middle); Spacer(); Text(value).monospacedDigit() }
    }
}

private struct Plot: View {
    @ObservedObject var model: Model
    let meter: Meter
    var body: some View {
        let now = model.sample?.timestamp ?? 0
        let span = Double(model.range)
        let points = model.history.filter { $0.timestamp >= now - span }.map { ($0, $0.values(meter,interface:model.options.interface)) }
        let mirrored = meter == .disk || meter == .network
        Canvas { g, size in
            let ceiling = [Meter.network,.disk,.sensors].contains(meter) ?
                max(1, points.map { max($0.1.0 ?? 0, $0.1.1 ?? 0) }.max() ?? 1) : 100
            for (sample, pair) in points {
                guard let first = pair.0 else { continue }
                let x = size.width * (1 - (now - sample.timestamp) / span)
                let w = min(size.width, size.width * min(sample.elapsed ?? 1, Double(model.options.seconds) * 1.5) / span)
                if mirrored {
                    let mid = size.height / 2
                    let up = (meter == .disk ? first : pair.1 ?? 0) / ceiling * mid
                    let down = (meter == .disk ? pair.1 ?? 0 : first) / ceiling * mid
                    g.fill(Path(CGRect(x:x-w,y:mid-up,width:max(1,w-1),height:up)),with:.color(pink))
                    g.fill(Path(CGRect(x:x-w,y:mid,width:max(1,w-1),height:down)),with:.color(blue))
                    continue
                }
                var base = size.height
                for (v, color) in [(first, blue), (pair.1 ?? 0, pink)] {
                    let h = size.height * max(0, min(1, v / ceiling))
                    base -= h
                    g.fill(Path(CGRect(x: x-w, y: base, width: max(1,w-0.6), height: h)), with: .color(color))
                }
            }
        }.frame(height: mirrored ? 73 : 57).clipped().accessibilityLabel("最近 \(model.range) 秒的历史曲线")
    }
}

private struct Gauge: View {
    let label: String, text: String, fraction: Double?
    var color = blue
    var body: some View {
        VStack(spacing: 1) {
            ZStack {
                Circle().stroke(.gray.opacity(0.28), lineWidth: 3)
                if let fraction {
                    Circle().trim(from: 0,to: min(1,max(0,fraction))).stroke(color,lineWidth: 3).rotationEffect(.degrees(-90))
                }
                Text(text).font(.system(size: 10, weight: .medium)).monospacedDigit()
            }.frame(width: 41,height: 41)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}

struct MeterPanel: View {
    @ObservedObject var model: Model
    let meter: Meter
    @State private var groupByApp = true
    let select: (Meter) -> Void
    let settings: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            if let s = model.sample {
                if meter == .clock { clock(s) }
                else {
                    if meter == .disk {
                        Tile("启动数据卷",model.value(.disk,s)) {
                            Row("可用（含可回收）",sizeText(s.volumeAvailable, .decimal))
                            Row("当前空闲",sizeText(s.volumeFree, .decimal)); Row("容量",sizeText(s.volumeTotal, .decimal))
                        }
                    }
                    if meter == .memory {
                        Tile("物理内存",sizeText(s.memory.total, .memory)) {
                            HStack {
                                let pressure = s.memory.pressurePercent.map(Double.init)
                                let used = model.graph(.memory,s).0
                                Gauge(label:"压力",text:pct(pressure),fraction:pressure.map { $0/100 })
                                Gauge(label:"已用",text:pct(used),fraction:used.map { $0/100 })
                            }
                        }
                    }
                    if meter == .battery {
                        Tile("电池", s.battery?.pluggedIn.map { $0 ? "接电" : "电池供电" } ?? "—") {
                            HStack {
                                let charge = s.battery?.percent.map(Double.init)
                                let health = s.battery?.healthPercent
                                Gauge(label:"电量", text:pct(charge), fraction:charge.map { $0 / 100 })
                                Gauge(label:"健康度", text:pct(health), fraction:health.map { $0 / 100 }, color:pink)
                            }
                        }
                    }
                    if meter == .sensors {
                        Tile("传感器") {
                            HStack {
                                Gauge(label:"CPU",text:model.temperature(s.cpuTemp),fraction:s.cpuTemp.map { $0/100 })
                                Gauge(label:"GPU",text:model.temperature(s.gpuTemp),fraction:s.gpuTemp.map { $0/100 })
                                let rpm = s.fastestFan.flatMap { s.fans[$0] }
                                Gauge(label:"风扇 RPM",text:rpm.map { String(format:"%.0f",$0) } ?? "—",
                                      fraction:s.fastestFanFraction)
                            }
                        }
                    }
                    Tile(chartHeader, chartValue(s)) {
                        if meter == .network || meter == .disk {
                            let disk = model.diskRates(s), net = model.network(s)
                            HStack {
                                VStack { Text(model.speed(meter == .disk ? disk.0 : net?.sendRate,net:meter == .network)).font(.headline)
                                    Text(meter == .disk ? "● 读" : "● 上传").foregroundStyle(pink) }.frame(maxWidth:.infinity)
                                VStack { Text(model.speed(meter == .disk ? disk.1 : net?.receiveRate,net:meter == .network)).font(.headline)
                                    Text(meter == .disk ? "● 写" : "● 下载").foregroundStyle(blue) }.frame(maxWidth:.infinity)
                            }
                        }
                        Plot(model:model,meter:meter)
                        HStack {
                            Menu {
                                ForEach([60,300,900],id: \.self) { t in Button("最近 \(t/60) 分钟") { model.range = t } }
                            } label: { Text("近 \(model.range/60) 分钟") }
                            .menuStyle(.borderlessButton).fixedSize()
                            Spacer()
                            Text(legend(s)).foregroundStyle(.secondary).lineLimit(1)
                        }.font(.system(size: 10))
                    }
                    switch meter {
                    case .cpu:
                        Tile("核心负载", "\(s.cores.count) 核") {
                            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3),count:8),spacing:4) {
                                ForEach(Array(s.cores.enumerated()),id: \.offset) { idx, v in
                                    ZStack { Circle().stroke(.gray.opacity(0.24),lineWidth: 2.5)
                                        Circle().trim(from: 0,to: v/100).stroke(blue,lineWidth: 2.5).rotationEffect(.degrees(-90))
                                    }.frame(width:19,height:19).help("核心 \(idx+1) · \(pct(v))")
                                }
                            }
                        }
                        Tile("进程 CPU 占用", "整机百分比") {
                            if s.topCPU.isEmpty { Text("等候下一次采样").foregroundStyle(.secondary) }
                            ForEach(s.topCPU, id: \.pid) { p in Row(p.name, String(format: "%.1f%%", p.percent)) }
                        }
                        gpu(s)
                        Tile("平均负载量",s.load.map { String(format: "%.2f",$0) }.joined(separator: "   ")) {}
                        Tile("电脑开启时间",s.bootSeconds.map { "\(Int($0)/86400)天 \(Int($0)/3600%24)小时 \(Int($0)/60%60)分钟" } ?? "—") {}
                    case .gpu: gpu(s)
                    case .memory:
                        Tile("内存分布") {
                            Row("已用",sizeText(s.memory.used, .memory)); Row("联动内存",sizeText(s.memory.wired, .memory))
                            Row("压缩器占用",sizeText(s.memory.compressed, .memory)); Row("交换已用 / 总量",sizeText(s.memory.swap, .memory) + " / " + sizeText(s.memory.swapTotal, .memory))
                            Row("内存压力",[1:"正常",2:"警告",4:"严重"][s.memory.pressure ?? 0] ?? "—")
                        }
                        Tile("内存占用", "物理占用") {
                            Picker("按什么排名", selection: $groupByApp) {
                                Text("按应用").tag(true)
                                Text("按进程").tag(false)
                            }.pickerStyle(.segmented).labelsHidden()
                            if groupByApp ? s.topMemoryApps.isEmpty : s.topRAM.isEmpty { Text("等候可读取的进程") }
                            if groupByApp {
                                ForEach(Array(s.topMemoryApps.enumerated()), id: \.offset) { _, app in
                                    Row(app.name, sizeText(app.bytes, .memory))
                                        .help("合计 \(app.processCount) 个可读取的进程")
                                }
                            } else {
                                ForEach(s.topRAM, id: \.pid) { p in
                                    Row(p.name, sizeText(p.footprint, .memory)).help("PID \(p.pid)")
                                }
                            }
                        }
                    case .disk:
                        Tile("物理设备") {
                            if s.disks.isEmpty { Text("尚无设备读数") }
                            ForEach(s.disks.keys.sorted(),id: \.self) { name in
                                let t = s.disks[name]
                                Row(name,"读 \(model.speed(t?.receiveRate)) · 写 \(model.speed(t?.sendRate))")
                            }
                        }
                        Tile("进程","读 / 写") {
                            if s.topDisk.isEmpty { Text("此间隔未读到进程 I/O") }
                            ForEach(Array(s.topDisk.enumerated()),id: \.offset) { _, p in
                                Row(p.name,"\(model.speed(p.readRate,compact:true)) / \(model.speed(p.writeRate,compact:true))")
                            }
                        }
                    case .network:
                        Tile("网络接口",model.interface(s) ?? "未连接") {
                            Picker("接口",selection: $model.options.interface) {
                                Text("自动（默认路由）").tag("")
                                ForEach(s.interfaces.keys.sorted(),id: \.self) { Text($0).tag($0) }
                            }
                            let t = model.network(s)
                            Row("下载",model.speed(t?.receiveRate,net: true)); Row("上传",model.speed(t?.sendRate,net: true))
                            Row("累计接收",sizeText(t?.received, .decimal)); Row("累计发送",sizeText(t?.sent, .decimal))
                        }
                    case .sensors:
                        Tile("温度") {
                            Row("CPU 核心最高",model.temperature(s.cpuTemp)); Row("GPU 最高",model.temperature(s.gpuTemp))
                            ForEach(s.componentTemps.keys.sorted(),id: \.self) { Row($0,model.temperature(s.componentTemps[$0])) }
                            Row("电池",model.temperature(s.battery?.celsius))
                        }
                        Tile("功率") {
                            Row("系统总功率",s.battery?.systemWatts.map { String(format:"%.1f W",$0) } ?? "—")
                        }
                        Tile("风扇") {
                            if s.fans.isEmpty { Text("此设备未报告风扇读数") }
                            ForEach(s.fans.keys.sorted(),id: \.self) { name in Row(name,String(format: "%.0f RPM",s.fans[name] ?? 0)) }
                        }
                    case .battery:
                        Tile("充电与功率") {
                            Row("状态",s.battery?.charging.map { $0 ? "充电中" : "未充电" } ?? "—")
                            if s.battery?.charging == true, let minutes = s.battery?.minutesToFull {
                                Row("预计充满", "\(minutes / 60) 小时 \(minutes % 60) 分钟")
                            }
                            Row("输入功率",s.battery?.inputWatts.map { String(format: "%.2f W",$0) } ?? "—")
                            Row("电池净功率",s.battery?.netBatteryWatts.map { String(format: "%+.2f W",$0) } ?? "—")
                            Row("系统负载",s.battery?.systemWatts.map { String(format: "%.2f W",$0) } ?? "—")
                            Row("温度",model.temperature(s.battery?.celsius)); Row("循环次数",s.battery?.cycles.map(String.init) ?? "—")
                        }
                    case .clock: EmptyView()
                    }
                }
                if meter == .cpu, let event = model.alerts.first {
                    Tile("最近 CPU 提醒",event.date.formatted(date: .omitted,time: .standard)) { Text(event.message) }
                }
            } else { ProgressView("正在读取系统") }
            HStack(spacing: 0) {
                ForEach(Meter.allCases) { item in
                    Button { select(item) } label: {
                        Image(systemName: item.icon).foregroundStyle(item == meter ? blue : .secondary)
                            .frame(maxWidth: .infinity,minHeight: 24)
                    }.buttonStyle(.plain).help(item.title).accessibilityLabel(item.title)
                }
                Divider().frame(height: 13)
                Button(action: settings) { Image(systemName: "gearshape").frame(width: 24,height: 24) }
                    .buttonStyle(.plain).help("设置").accessibilityLabel("设置")
            }
        }.font(.system(size: 12)).foregroundStyle(.black.opacity(0.86)).padding(8)
            .frame(width: [.cpu,.gpu,.memory].contains(meter) ? 272 : 300).background(Color(white: 0.985)).environment(\.colorScheme,.light)
    }

    private var chartHeader: String {
        switch meter {
        case .cpu: "CPU"; case .network: "网络速率"; case .disk: "磁盘活动"
        case .sensors: "CPU 温度"; case .memory: "已用内存"; default: meter.title
        }
    }
    private func chartValue(_ s: Sample) -> String {
        switch meter {
        case .cpu, .sensors: return model.temperature(s.cpuTemp)
        case .disk: return s.disks.keys.sorted().joined(separator:", ")
        case .network: return model.interface(s) ?? "—"
        case .memory: return sizeText(s.memory.used, .memory)
        default: return model.value(meter,s)
        }
    }
    private func legend(_ s: Sample) -> String {
        switch meter {
        case .cpu: "用户 \(pct(s.user)) · 系统 \(pct(s.system))"
        case .network: "蓝 下载 · 粉 上传"
        case .disk: "粉 读 · 蓝 写"
        case .memory: "已用 / 物理内存"
        case .battery: "电量"
        case .sensors: "CPU 核心最高温"
        default: "设备占用率"
        }
    }
    private func gpu(_ s: Sample) -> some View {
        Tile("GPU",model.temperature(s.gpuTemp)) {
            HStack {
                Gauge(label:"设备",text:pct(s.gpu),fraction:s.gpu.map { $0/100 })
                Gauge(label:"渲染",text:pct(s.renderer),fraction:s.renderer.map { $0/100 })
                Gauge(label:"分块",text:pct(s.tiler),fraction:s.tiler.map { $0/100 })
            }
        }
    }
    private func clock(_ s: Sample) -> some View {
        VStack(spacing: 6) {
            Tile("本地时间",TimeZone.autoupdatingCurrent.identifier) {
                Text(model.clock(s)).font(.system(size: 32,weight:.medium)).monospacedDigit()
                Text(Date(timeIntervalSince1970:s.timestamp).formatted(date:.complete,time:.omitted))
            }
            Tile("世界时钟") {
                let z = TimeZone(identifier:model.options.zone) ?? TimeZone(secondsFromGMT:0)!
                Row(z.identifier,model.clock(s,zone:z)); Row("夏令时",z.isDaylightSavingTime() ? "使用中" : "未使用")
            }
            Tile("日出日落",TimeZone.autoupdatingCurrent.identifier) {
                let zone = TimeZone.autoupdatingCurrent
                switch Sun.day(Date(timeIntervalSince1970:s.timestamp),zone:zone) {
                case .times(let rise, let set):
                    Row("日出",Sun.display(rise,zone:zone)); Row("日落",Sun.display(set,zone:zone))
                    Text("按本地时区代表城市估算").font(.caption).foregroundStyle(.secondary)
                case .polarDay: Text("极昼")
                case .polarNight: Text("极夜")
                case nil: Text("系统时区缺少代表城市坐标")
                }
            }
            Tile("天气") {
                Text("面板未接入天气数据源。")
                Button("打开系统天气") { NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Weather.app")) }
            }
        }
    }
}
