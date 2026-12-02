import SwiftUI

enum Meter: String, CaseIterable, Codable, Identifiable {
    case cpu, gpu, memory, disk, network, sensors, battery, clock
    var id: Self { self }
    var title: String {
        switch self {
        case .cpu: "CPU 与 GPU"; case .gpu: "GPU"; case .memory: "内存"; case .disk: "磁盘"
        case .network: "网络"; case .sensors: "传感器"; case .battery: "电源"; case .clock: "时间与天气"
        }
    }
    var label: String {
        switch self {
        case .cpu: "CPU"; case .gpu: "GPU"; case .memory: "内存"; case .disk: "SSD"
        case .network: "网络"; case .sensors: "温度"; case .battery: "电池"; case .clock: "时间"
        }
    }
    var icon: String {
        switch self {
        case .cpu: "cpu"; case .gpu: "square.3.layers.3d"; case .memory: "memorychip"; case .disk: "internaldrive"
        case .network: "arrow.up.arrow.down"; case .sensors: "fan"; case .battery: "bolt.fill"; case .clock: "clock"
        }
    }
}

enum SensorDisplay: String, Codable, CaseIterable {
    case cpu, gpu, battery, fan
    var title: String {
        switch self {
        case .cpu: "CPU 温度"; case .gpu: "GPU 温度"; case .battery: "电池温度"; case .fan: "最高风扇转速"
        }
    }
}

struct Options: Codable {
    var order = Meter.allCases
    var hidden: Set<Meter> = [.gpu, .battery, .clock]
    var seconds = 2
    var sensorReadout: SensorDisplay?
    var fahrenheit = false
    var bits = false
    var interface = ""
    var zone = ""
    var alert = true
    var threshold = 85
    var hold = 8
}

struct Threshold {
    private var since: TimeInterval?
    private(set) var active = false
    mutating func update(value: Double?, now: Double, limit: Int, hold: Int) -> Bool {
        guard let value, value >= Double(limit) else { since = nil; active = false; return false }
        let start = since ?? now
        since = start
        guard !active && now - start >= Double(hold) else { return false }
        active = true
        return true
    }
}

final class Model: ObservableObject {
    static let prefsKey = "settings.v1"
    @Published var options: Options {
        didSet {
            if let data = try? JSONEncoder().encode(options) { defaults.set(data, forKey: Self.prefsKey) }
            if options.threshold != oldValue.threshold || options.hold != oldValue.hold || options.alert != oldValue.alert { rule = Threshold() }
            changed?()
        }
    }
    @Published private(set) var sample: Sample?
    @Published private(set) var alerts = [AlertRecord]()
    @Published var range = 60
    var history = [TrendPoint]()
    private let archive: HistoryFile
    private var lastSave = 0.0
    var rule = Threshold()
    var changed: (() -> Void)?
    private let previouslyUsed: Bool
    private let defaults: UserDefaults
    private let worker = DispatchQueue(label: "\(Bundle.main.bundleIdentifier ?? "dev.desk.system-meters").sample", qos: .utility)
    private lazy var sampler = Sampler()
    private var timer: Timer?
    private var pending = false

    init(defaults: UserDefaults = .standard, historyURL: URL = HistoryFile.defaultURL) {
        archive = HistoryFile(url:historyURL)
        self.defaults = defaults
        previouslyUsed = defaults.object(forKey: Self.prefsKey) != nil || FileManager.default.fileExists(atPath: historyURL.path)
        let stored = defaults.data(forKey: Self.prefsKey).flatMap { try? JSONDecoder().decode(Options.self, from: $0) }
        var initial = stored ?? Options()
        var seen = Set<Meter>()
        initial.order = (initial.order + Meter.allCases).filter { seen.insert($0).inserted }
        if ![1,2,5,10].contains(initial.seconds) { initial.seconds = 2 }
        options = initial
        if let saved = archive.load() { history = saved.history; alerts = saved.alerts }
    }

    func shouldShowSettingsOnLaunch() -> Bool {
        let key = "hasLaunched"
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        return !previouslyUsed
    }

    func alertMeter(in visible: [Meter]) -> Meter? {
        guard rule.active else { return nil }
        return visible.contains(.cpu) ? .cpu : visible.first
    }

    func start() {
        timer?.invalidate()
        timer = Timer(timeInterval: TimeInterval(options.seconds), repeats: true) { [weak self] _ in self?.tick() }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        tick()
    }

    private func tick() {
        guard !pending else { return }
        pending = true
        worker.async {
            let next = self.sampler.read()
            DispatchQueue.main.async {
                self.pending = false
                if let last = self.history.last, next.timestamp - last.timestamp > Double(self.options.seconds) * 2.5 { self.rule = Threshold() }
                if self.rule.update(value: self.options.alert ? next.cpu : nil, now: next.uptime, limit: self.options.threshold, hold: self.options.hold) {
                    self.alerts.insert(AlertRecord(date:Date(),message:"CPU 超过 \(self.options.threshold)% 已持续 \(self.options.hold) 秒"), at: 0)
                    self.alerts = Array(self.alerts.prefix(10))
                }
                self.history.removeAll { $0.timestamp < next.timestamp - 900 }
                self.history.append(TrendPoint(next))
                if next.timestamp - self.lastSave >= 30 { self.save(); self.lastSave = next.timestamp }
                self.sample = next
                self.changed?()
            }
        }
    }

    func save(wait: Bool = false) { archive.save(Archive(history:history,alerts:alerts),wait:wait) }

    func interface(_ s: Sample) -> String? { options.interface.isEmpty ? s.primary : options.interface }
    func network(_ s: Sample) -> Traffic? { interface(s).flatMap { s.interfaces[$0] } }
    func diskRates(_ s: Sample) -> (Double?, Double?) {
        deviceRates(s)
    }
    func graph(_ meter: Meter, _ s: Sample) -> (Double?, Double?) {
        switch meter {
        case .cpu: return (s.user,s.system)
        case .gpu: return (s.gpu,nil)
        case .memory: return (s.memory.used.map { 100 * Double($0) / Double(s.memory.total) },nil)
        case .disk: return diskRates(s)
        case .network: let n = network(s); return (n?.receiveRate,n?.sendRate)
        case .sensors: return (s.cpuTemp,nil)
        case .battery: return (s.battery?.percent.map(Double.init),nil)
        case .clock: return (nil,nil)
        }
    }
    func temperature(_ t: Double?) -> String {
        t.map { String(format: "%.0f°%@", options.fahrenheit ? $0 * 1.8 + 32 : $0, options.fahrenheit ? "F" : "C") } ?? "—"
    }
    func speed(_ v: Double?, net: Bool = false, compact: Bool = false) -> String {
        guard var n = v else { return "—" }
        let bits = net && options.bits
        if bits { n *= 8 }
        guard n.isFinite, n >= 0 else { return "—" }
        let units = ["","k","M","G","T","P","E"]
        var scale = 0
        while n >= 1000 && scale < units.count - 1 { n /= 1000; scale += 1 }
        let unit = units[scale]
        let suffix = compact ? (scale == 0 ? (bits ? "b" : "B") : unit) : unit + (bits ? "bit/s" : "B/s")
        if compact && n >= 1000 { return "≥1Z" }
        return String(format: scale > 0 && n < 10 ? "%.1f%@" : "%.0f%@", n, suffix)
    }
    func clock(_ s: Sample, zone: TimeZone = .autoupdatingCurrent) -> String {
        let f = DateFormatter(); f.timeZone = zone; f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: s.timestamp))
    }
    func value(_ m: Meter, _ s: Sample?) -> String {
        guard let s else { return "—" }
        switch m {
        case .cpu: return pct(s.cpu)
        case .gpu: return pct(s.gpu)
        case .memory: return pct(s.memory.pressurePercent.map(Double.init))
        case .disk:
            guard let free = s.volumeAvailable ?? s.volumeFree, let total = s.volumeTotal, total > 0 else { return "—" }
            return pct(100 * (1 - Double(free) / Double(total)))
        case .network: return speed(network(s)?.receiveRate,net: true, compact: true)
        case .sensors:
            switch options.sensorReadout ?? .cpu {
            case .cpu: return temperature(s.cpuTemp)
            case .gpu: return temperature(s.gpuTemp)
            case .battery: return temperature(s.battery?.celsius)
            case .fan: return s.fans.values.max().map { String(format:"%.0f",$0) } ?? "—"
            }
        case .battery: return pct(s.battery?.percent.map(Double.init))
        case .clock: return clock(s)
        }
    }
}
func pct(_ x: Double?) -> String { x.map { String(format: "%.0f%%", $0) } ?? "—" }
enum CapacityScale: Int {
    case memory = 1024
    case decimal = 1000
}

func sizeText<T: BinaryInteger>(_ bytes: T?, _ scale: CapacityScale) -> String {
    guard let bytes else { return "—" }
    let base = Double(scale.rawValue)
    var value = Double(bytes)
    var unit = "B"
    for largerUnit in ["KB", "MB", "GB", "TB"] where value >= base {
        value /= base
        unit = largerUnit
    }
    return String(format: unit == "B" ? "%.0f %@" : "%.2f %@", value, unit)
}
