import Foundation
let args = CommandLine.arguments
let domain = args[2], store = UserDefaults(suiteName:domain)!
let model = Model(defaults:store,historyURL:URL(fileURLWithPath:args[3]))
func check(_ condition: Bool, _ text: String) {
    guard condition else { fputs("FAIL \(text)\n",stderr); exit(1) }
    print("PASS \(text)")
}
switch args[1] {
case "write":
    check(model.options.hidden.contains(.battery), "新配置默认隐藏顶栏电池")
    check(store.object(forKey: Model.prefsKey) == nil, "仅载入设置不写回偏好")
    check(model.speed(999_999_999, net: true, compact: true) == "1000M" &&
          model.speed(1e12, net: true, compact: true) == "1.0T" &&
          model.speed(1e22, net: true, compact: true) == "≥1Z", "网速进位与大数均能放入固定读数格")
    check(sizeText(48 * 1024 * 1024 * 1024, .memory) == "48.00 GB" &&
          sizeText(3_276_800, .memory) == "3.12 MB", "48 GiB 物理内存与小交换区均按 1024 换算")
    check(sizeText(1_000_000_000, .decimal) == "1.00 GB" &&
          sizeText(1_000_000_000, .memory) == "953.67 MB", "同一字节数按磁盘和内存口径分别换算")
    check(sizeText(0, .memory) == "0 B" && sizeText(1023, .memory) == "1023 B" &&
          sizeText(1024, .memory) == "1.00 KB" && sizeText(1<<20, .memory) == "1.00 MB" &&
          sizeText(1<<30, .memory) == "1.00 GB" && sizeText(nil as UInt64?, .memory) == "—",
          "零、缺测与 KB / MB / GB 边界")
    var fanSample = Sample()
    fanSample.fans = ["F0": 1600, "F1": 3000]
    fanSample.fanMaximums = ["F0": 8000, "F1": 6000]
    check(fanSample.fastestFanFraction == 0.5, "风扇进度用同一只风扇的当前值和上限")
    fanSample.fanMaximums.removeValue(forKey:"F1")
    check(fanSample.fastestFanFraction == nil, "缺少对应风扇上限时不猜进度")
    check(model.shouldShowSettingsOnLaunch() && !model.shouldShowSettingsOnLaunch(), "仅首次启动打开设置")
    let migrated = UserDefaults(suiteName:domain + ".migration")!
    defer { migrated.removePersistentDomain(forName: domain + ".migration") }
    migrated.set(try JSONEncoder().encode(Options()), forKey:Model.prefsKey)
    check(!Model(defaults:migrated, historyURL:URL(fileURLWithPath:args[3])).shouldShowSettingsOnLaunch(), "旧设置升级后静默启动")
    check(model.alertMeter(in:[.memory,.cpu]) == nil, "未触发告警时指标不带三角")

    model.options.order = [.network,.clock,.gpu,.cpu,.memory,.disk,.battery,.sensors]
    model.options.hidden = [.cpu,.disk]
    model.options.sensorReadout = .fan
    model.options.fahrenheit = true; model.options.bits = true; model.options.seconds = 1
    model.options.interface = "lo0"; model.options.zone = "America/New_York"
    model.options.alert = true; model.options.threshold = 1; model.options.hold = 2
    model.start()
    let yes = Process()
    yes.executableURL = URL(fileURLWithPath:"/usr/bin/yes"); yes.standardOutput = FileHandle.nullDevice
    try yes.run()
    RunLoop.current.run(until:Date().addingTimeInterval(6.5))
    yes.terminate(); yes.waitUntilExit()
    check(model.sample?.cpu != nil && model.history.count >= 5, "真实采样产生历史")
    check(model.alerts.count == 1 && model.rule.active, "CPU 连续超过 1% 两秒，多次采样只触发一次")
    check(model.alertMeter(in:[.memory,.cpu]) == .cpu && model.alertMeter(in:[.disk,.battery]) == .disk &&
          model.alertMeter(in:[]) == nil, "CPU 调序仍标 CPU，隐藏则标首项，全隐藏不标")
    var rule = Threshold()
    let series: [(Double,Double?)] = [(0,80),(1,10),(2,90),(3,90),(4,90),(5,90),(6,nil),(7,90),(9,90)]
    let times = series.compactMap { t,v in rule.update(value:v,now:t,limit:75,hold:2) ? t : nil }
    check(times == [4,9], "短尖峰、持续超标、缺测解除、再次超标")
    model.save(wait:true)
    store.synchronize()
case "read":
    let o = model.options
    check(o.order == [.network,.clock,.gpu,.cpu,.memory,.disk,.battery,.sensors] && o.hidden == [.cpu,.disk], "新进程读回顺序与开关")
    check(o.sensorReadout == .fan && o.fahrenheit && o.bits && o.seconds == 1 && o.interface == "lo0", "新进程读回风扇菜单项、温度、速率单位、接口与采样间隔")
    check(o.threshold == 1 && o.hold == 2 && o.zone == "America/New_York", "新进程读回阈值与时区")
    check(model.history.count >= 5 && model.alerts.count == 1, "重开读回真实曲线与单条提醒")
    let tokyo = TimeZone(identifier:"Asia/Tokyo")!
    let date = ISO8601DateFormatter().date(from:"2026-11-30T03:00:00Z")!
    guard case let .times(rise,set) = Sun.day(date,zone:tokyo) else { exit(2) }
    let expectedRise = ISO8601DateFormatter().date(from:"2026-11-29T21:31:00Z")!
    let expectedSet = ISO8601DateFormatter().date(from:"2026-11-30T07:28:00Z")!
    check(abs(rise.timeIntervalSince(expectedRise)) < 180 && abs(set.timeIntervalSince(expectedSet)) < 180,
          "东京日出 \(Sun.display(rise,zone:tokyo))、日落 \(Sun.display(set,zone:tokyo)) 与日本国立天文台相差三分钟内")
    let zone = TimeZone(identifier:o.zone)!
    let winter = Date(timeIntervalSince1970:1768478400)
    let summer = Date(timeIntervalSince1970:1784116800)
    check(zone.secondsFromGMT(for:winter) == -18000 && zone.secondsFromGMT(for:summer) == -14400, "纽约冬夏两天使用系统时区规则")
default: exit(2)
}
