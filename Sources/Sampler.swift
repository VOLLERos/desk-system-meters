import Foundation
import IOKit
import SystemConfiguration

struct Traffic: Encodable {
    var received, sent: UInt64
    var receiveRate, sendRate: Double?
}

struct ProcessRow: Encodable {
    let name: String
    let percent: Double
    let resident: UInt64
    let pid: Int32
    let footprint: UInt64?
    let readRate, writeRate: Double?
}

struct AppMemory: Encodable {
    let name: String
    var bytes: UInt64
    var processCount: Int
}

struct Memory: Encodable {
    var total = ProcessInfo.processInfo.physicalMemory
    var used, wired, compressed, swap, swapTotal: UInt64?
    var pressure, pressurePercent: Int32?
}

struct Sample: Encodable {
    var timestamp = Date().timeIntervalSince1970
    var elapsed: Double?
    var user, system, gpu, renderer, tiler: Double?
    var cpu: Double? { if let user, let system { return user + system }; return nil }
    var cores = [Double]()
    var memory = Memory()
    var disks = [String: Traffic]()
    var interfaces = [String: Traffic]()
    var primary: String?
    var volumeTotal, volumeFree, volumeAvailable: Int64?
    var cpuTemp, gpuTemp: Double?
    var componentTemps = [String: Double]()
    var bootSeconds: Double?
    var fans = [String: Double]()
    var fanMaximums = [String: Double]()
    var fastestFan: String? { fans.keys.sorted().max { fans[$0, default: 0] < fans[$1, default: 0] } }
    var fastestFanFraction: Double? {
        guard let id = fastestFan, let rpm = fans[id], let maximum = fanMaximums[id], maximum > 0 else { return nil }
        return rpm / maximum
    }
    var battery: Battery?
    var topCPU = [ProcessRow]()
    var topDisk = [ProcessRow]()
    var topRAM = [ProcessRow]()
    var topMemoryApps = [AppMemory]()
    var load = [Double]()
    var uptime = ProcessInfo.processInfo.systemUptime
}

private struct ProcessTime {
    let birth, ticks, resident, read, written: UInt64
    let name: String
    let footprint: UInt64?
    var appPath: String?
}

private final class Counters {
    var net = [String: Traffic]()
    var tasks = [Int32: ProcessTime]()
    init(previous: [Int32: ProcessTime]) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        enumerate_interfaces({ name, input, output, ctx in
            guard let name, let ctx else { return }
            Unmanaged<Counters>.fromOpaque(ctx).takeUnretainedValue().net[String(cString: name)] =
                Traffic(received: input, sent: output)
        }, context)
        enumerate_processes({ pid, birth, name, ticks, resident, footprint, read, written, ctx in
            guard let name, let ctx else { return }
            Unmanaged<Counters>.fromOpaque(ctx).takeUnretainedValue().tasks[pid] =
                ProcessTime(birth: birth, ticks: ticks, resident: resident, read: read, written: written, name: String(cString: name),
                            footprint: footprint == .max ? nil : footprint, appPath: nil)
        }, context)
        for (pid, task) in tasks {
            if let old = previous[pid], old.birth == task.birth {
                tasks[pid]?.appPath = old.appPath
                continue
            }
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let executable = String(cString: path)
            if let bundle = executable.range(of: ".app/Contents/") {
                tasks[pid]?.appPath = String(executable[..<bundle.lowerBound]) + ".app"
            }
        }
    }
}

private func forDevices(_ service: String, _ body: (io_service_t) -> Void) {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(service), &iterator) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(iterator) }
    while true {
        let device = IOIteratorNext(iterator)
        guard device != 0 else { break }
        body(device)
        IOObjectRelease(device)
    }
}

private func property(_ device: io_service_t, _ name: String) -> Any? {
    IORegistryEntryCreateCFProperty(device, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

private func physicalDisks() -> [String: Traffic] {
    var result = [String: Traffic]()
    forDevices("IOMedia") { media in
        guard property(media, "Whole") as? Bool == true, let name = property(media, "BSD Name") as? String else { return }
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(media, kIOServicePlane, &parent) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(parent) }
        guard IOObjectConformsTo(parent, "IOBlockStorageDriver") != 0,
              let stats = property(parent, "Statistics") as? [String: NSNumber],
              let read = stats["Bytes (Read)"], let write = stats["Bytes (Write)"] else { return }
        result[name] = Traffic(received: read.uint64Value, sent: write.uint64Value)
    }
    return result
}

private func delta(_ current: [String: Traffic], _ previous: [String: Traffic], seconds: Double?) -> [String: Traffic] {
    var result = current
    guard let seconds, seconds > 0 else { return result }
    for (key, next) in current {
        guard let old = previous[key], next.received >= old.received, next.sent >= old.sent else { continue }
        result[key]?.receiveRate = Double(next.received - old.received) / seconds
        result[key]?.sendRate = Double(next.sent - old.sent) / seconds
    }
    return result
}

private let hostPort = mach_host_self()

private func coreTicks() -> [[UInt32]] {
    var n: natural_t = 0, count: mach_msg_type_number_t = 0
    var info: processor_info_array_t?
    guard host_processor_info(hostPort, PROCESSOR_CPU_LOAD_INFO, &n, &info, &count) == KERN_SUCCESS, let info else { return [] }
    defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), UInt(count) * UInt(MemoryLayout<integer_t>.stride)) }
    return (0..<Int(n)).map { core in
        (0..<Int(CPU_STATE_MAX)).map { UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + $0]) }
    }
}

private func memory() -> Memory {
    var m = Memory(), vm = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / 4)
    let status = withUnsafeMutablePointer(to: &vm) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(hostPort, HOST_VM_INFO64, $0, &count) }
    }
    if status == KERN_SUCCESS {
        let pages = Int64(vm.active_count) + Int64(vm.inactive_count) + Int64(vm.speculative_count)
            + Int64(vm.wire_count) + Int64(vm.compressor_page_count) - Int64(vm.purgeable_count) - Int64(vm.external_page_count)
        m.used = UInt64(max(0, pages)) * UInt64(vm_page_size)
        m.wired = UInt64(vm.wire_count) * UInt64(vm_page_size)
        m.compressed = UInt64(vm.compressor_page_count) * UInt64(vm_page_size)
    }
    var pressure: Int32 = 0, size = MemoryLayout<Int32>.size
    if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0) == 0 { m.pressure = pressure }
    size = MemoryLayout<Int32>.size
    var level: Int32 = 0
    if sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0, (0...100).contains(level) { m.pressurePercent = 100 - level }
    var swap = xsw_usage()
    size = MemoryLayout.size(ofValue: swap)
    if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
        m.swap = swap.xsu_used
        m.swapTotal = swap.xsu_total
    }
    return m
}

final class Sampler {
    private let nanosPerTick: Double = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(scale.numer) / Double(scale.denom)
    }()
    private var lastTime: Double?
    private var lastWall: Double?
    private var volumeReadAt = -Double.infinity
    private var purgeableCapacity: Int64?
    private var lastTicks = [[UInt32]]()
    private var lastTasks = [Int32: ProcessTime]()
    private var lastNetwork = [String: Traffic](), lastDisks = [String: Traffic]()
    private let sc = SCDynamicStoreCreate(nil, "系统仪表" as CFString, nil, nil)
    private let boot: Double? = {
        var t = timeval(), size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &t, &size, nil, 0) == 0 else { return nil }
        return Double(t.tv_sec)
    }()
    private let cpuKeys: [String], gpuKeys: [String]

    init() {
        var length = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &length, nil, 0)
        var brand = [CChar](repeating: 0, count: max(1, length))
        sysctlbyname("machdep.cpu.brand_string", &brand, &length, nil, 0)
        let isM5 = String(cString: brand).contains("M5")
        func available(_ keys: [String]) -> [String] {
            keys.filter { SMC.shared.getValue($0).map { (1...125).contains($0) } == true }
        }
        cpuKeys = isM5 ? available("Tp00 Tp04 Tp08 Tp0C Tp0G Tp0K Tp0O Tp0R Tp0U Tp0X Tp0a Tp0d Tp0g Tp0j Tp0m Tp0p Tp0u Tp0y".components(separatedBy: " ")) : []
        gpuKeys = isM5 ? available("Tg0U Tg0X Tg0d Tg0g Tg0j Tg1Y Tg1c Tg1g".components(separatedBy: " ")) : []
    }

    func read() -> Sample {
        let time = ProcessInfo.processInfo.systemUptime
        var s = Sample()
        let elapsed = lastTime.map { time - $0 }.flatMap { (0.01...60).contains($0) ? $0 : nil }
        let wallInterval = lastWall.map { s.timestamp - $0 }
        let continuous = elapsed.flatMap { interval in wallInterval.map { abs($0 - interval) < 2 } == true ? interval : nil }
        lastWall = s.timestamp
        s.elapsed = continuous
        s.bootSeconds = boot.map { s.timestamp - $0 }
        let ticks = coreTicks()
        if continuous != nil && ticks.count == lastTicks.count {
            var user = 0.0, system = 0.0, total = 0.0
            for (new, old) in zip(ticks, lastTicks) {
                let d = zip(new, old).map { Double($0 &- $1) }
                let u = d[Int(CPU_STATE_USER)] + d[Int(CPU_STATE_NICE)], k = d[Int(CPU_STATE_SYSTEM)], sum = d.reduce(0,+)
                s.cores.append(sum == 0 ? 0 : 100 * (u + k) / sum)
                user += u; system += k; total += sum
            }
            if total > 0 { s.user = 100 * user / total; s.system = 100 * system / total }
        }
        lastTime = time; lastTicks = ticks
        let c = Counters(previous: lastTasks), disks = physicalDisks()
        s.interfaces = delta(c.net, lastNetwork, seconds: continuous)
        s.disks = delta(disks, lastDisks, seconds: continuous)
        lastNetwork = c.net; lastDisks = disks
        if let sc {
            for family in ["IPv4", "IPv6"] {
                if let state = SCDynamicStoreCopyValue(sc, "State:/Network/Global/\(family)" as CFString) as? [String: Any],
                   let name = state["PrimaryInterface"] as? String {
                    s.primary = name; break
                }
            }
        }
        if let elapsed = continuous {
            let rows = c.tasks.compactMap { pid, p -> ProcessRow? in
                guard let old = lastTasks[pid], old.birth == p.birth, p.ticks >= old.ticks else { return nil }
                func rate(_ new: UInt64, _ previous: UInt64) -> Double? {
                    guard new != .max, previous != .max, new >= previous else { return nil }
                    return Double(new - previous) / elapsed
                }
                let percent = Double(p.ticks - old.ticks) * nanosPerTick / 1e9 / elapsed * 100 / Double(max(1, ticks.count))
                return ProcessRow(name: p.name, percent: percent, resident: p.resident, pid: pid, footprint: p.footprint,
                                  readRate: rate(p.read, old.read), writeRate: rate(p.written, old.written))
            }
            s.topRAM = Array(rows.filter { $0.footprint != nil }.sorted { ($0.footprint ?? 0) > ($1.footprint ?? 0) }.prefix(5))
            s.topCPU = Array(rows.sorted { $0.percent > $1.percent }.prefix(5))
            let io = rows.filter { ($0.readRate ?? 0) + ($0.writeRate ?? 0) > 0 }
            s.topDisk = Array(io.sorted { ($0.readRate ?? 0) + ($0.writeRate ?? 0) > ($1.readRate ?? 0) + ($1.writeRate ?? 0) }.prefix(5))
        }
        var apps = [String: AppMemory]()
        for (pid, task) in c.tasks {
            guard let bytes = task.footprint else { continue }
            let key = task.appPath ?? "pid:\(pid)"
            let name = task.appPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? task.name
            var app = apps[key] ?? AppMemory(name: name, bytes: 0, processCount: 0)
            app.bytes += bytes
            app.processCount += 1
            apps[key] = app
        }
        s.topMemoryApps = Array(apps.values.sorted { $0.bytes > $1.bytes }.prefix(5))
        lastTasks = c.tasks
        s.memory = memory()
        let fs = try? FileManager.default.attributesOfFileSystem(forPath: "/System/Volumes/Data")
        s.volumeFree = (fs?[.systemFreeSize] as? NSNumber)?.int64Value
        s.volumeTotal = (fs?[.systemSize] as? NSNumber)?.int64Value
        if time - volumeReadAt >= 30 {
            let url = URL(fileURLWithPath:"/System/Volumes/Data")
            purgeableCapacity = try? url.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            volumeReadAt = time
        }
        s.volumeAvailable = purgeableCapacity
        forDevices("IOAccelerator") { gpu in
            guard let stats = property(gpu, "PerformanceStatistics") as? [String: Any] else { return }
            func percent(_ key: String) -> Double? { (stats[key] as? NSNumber)?.doubleValue.flatMapPercent }
            if let value = percent("Device Utilization %") ?? percent("GPU Activity(%)") {
                s.gpu = value; s.renderer = percent("Renderer Utilization %"); s.tiler = percent("Tiler Utilization %")
            }
        }
        func hottest(_ keys: [String]) -> Double? {
            keys.compactMap { SMC.shared.getValue($0) }.filter { (1...125).contains($0) }.max()
        }
        s.cpuTemp = hottest(cpuKeys); s.gpuTemp = hottest(gpuKeys)
        s.componentTemps["SSD"] = hottest(["TH0x"])
        #if arch(arm64)
        s.componentTemps["Thunderbolt 左"] = hottest(["TaLT"])
        s.componentTemps["Thunderbolt 右"] = hottest(["TaRT"])
        #else
        s.componentTemps["Thunderbolt 左"] = hottest(["TTLD"])
        s.componentTemps["Thunderbolt 右"] = hottest(["TTRD"])
        #endif
        let count = SMC.shared.getValue("FNum").flatMap { (0...9).contains($0) ? Int($0) : nil } ?? 0
        for i in 0..<count {
            if let maximum = SMC.shared.getValue("F\(i)Mx"), (1..<20000).contains(maximum) {
                s.fanMaximums["F\(i)"] = maximum
            }
            if let rpm = SMC.shared.getValue("F\(i)Ac"), (0..<20000).contains(rpm) { s.fans["F\(i)"] = rpm }
        }
        s.battery = Battery.read()
        var averages = [Double](repeating: 0, count: 3)
        if getloadavg(&averages, 3) == 3 { s.load = averages }
        return s
    }
}

private extension Double {
    var flatMapPercent: Double? { (0...100).contains(self) ? self : nil }
}
