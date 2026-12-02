import Foundation

struct Rates: Codable {
    let first, second: Double?
}

struct TrendPoint: Codable {
    let timestamp: Double
    let elapsed: Double?
    let user, system, gpu, memory, temperature, battery: Double?
    let disk: Rates
    let primary: String?
    let networks: [String: Rates]

    init(_ sample: Sample) {
        timestamp = sample.timestamp; elapsed = sample.elapsed
        user = sample.user; system = sample.system; gpu = sample.gpu
        memory = sample.memory.used.map { 100 * Double($0) / Double(sample.memory.total) }
        temperature = sample.cpuTemp; battery = sample.battery?.percent.map(Double.init)
        primary = sample.primary
        networks = sample.interfaces.mapValues { Rates(first:$0.receiveRate,second:$0.sendRate) }
        let r = deviceRates(sample)
        disk = Rates(first:r.0,second:r.1)
    }
    func values(_ meter: Meter, interface: String) -> (Double?, Double?) {
        switch meter {
        case .cpu: return (user,system)
        case .gpu: return (gpu,nil)
        case .memory: return (memory,nil)
        case .disk: return (disk.first,disk.second)
        case .network:
            let key = interface.isEmpty ? primary : interface
            let rate = key.flatMap { networks[$0] }
            return (rate?.first,rate?.second)
        case .sensors: return (temperature,nil)
        case .battery: return (battery,nil)
        case .clock: return (nil,nil)
        }
    }
}

func deviceRates(_ sample: Sample) -> (Double?,Double?) {
    let rows = sample.disks.values
    guard !rows.isEmpty, rows.allSatisfy({ $0.receiveRate != nil && $0.sendRate != nil }) else { return (nil,nil) }
    return (rows.compactMap(\.receiveRate).reduce(0,+), rows.compactMap(\.sendRate).reduce(0,+))
}

struct AlertRecord: Codable {
    let date: Date
    let message: String
}

struct Archive: Codable {
    var history: [TrendPoint]
    var alerts: [AlertRecord]
}

final class HistoryFile {
    static var defaultURL: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("系统仪表/history.plist")
    }
    let url: URL
    private let queue = DispatchQueue(label:"\(Bundle.main.bundleIdentifier ?? "dev.desk.system-meters").history",qos:.utility)
    init(url: URL) { self.url = url }
    func load() -> Archive? {
        guard let data = try? Data(contentsOf:url), let a = try? PropertyListDecoder().decode(Archive.self,from:data) else { return nil }
        let now = Date().timeIntervalSince1970
        return Archive(history:Array(a.history.filter { $0.timestamp >= now-900 && $0.timestamp <= now }.suffix(901)),
                       alerts:Array(a.alerts.prefix(10)))
    }
    func save(_ data: Archive, wait: Bool) {
        queue.async {
            do {
                let bytes = try PropertyListEncoder().encode(data)
                try FileManager.default.createDirectory(at:self.url.deletingLastPathComponent(),withIntermediateDirectories:true)
                try bytes.write(to:self.url,options:.atomic)
            } catch { NSLog("无法保存仪表历史（%@）",error.localizedDescription) }
        }
        if wait { queue.sync {} }
    }
}
