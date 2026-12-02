import Foundation
import IOKit

struct Battery: Encodable {
    let percent: Int?
    let pluggedIn: Bool?
    let charging: Bool?
    let celsius: Double?
    let netBatteryWatts: Double?
    let cycles: Int?
    let inputWatts: Double?
    let systemWatts: Double?
    let maximumMAh: Int?
    let designMAh: Int?
    let minutesToFull: Int?
    let voltage: Double?
    let currentAmps: Double?

    var healthPercent: Double? {
        guard let maximumMAh, let designMAh, maximumMAh > 0, designMAh > 0 else { return nil }
        return 100 * Double(maximumMAh) / Double(designMAh)
    }

    static func read() -> Battery? {
        guard let system = devices("AppleSmartBattery").first else { return nil }
        // Newer multi-pack Macs expose temperatures on a separate registry service.
        let packs = devices("AppleSmartBatteryPack")
        let temperatures = (packs + [system]).compactMap { device -> Double? in
            let nested = device["BatteryData"] as? [String: Any]
            let raw = device["Temperature"] as? NSNumber ?? nested?["Temperature"] as? NSNumber
            guard let raw else { return nil }
            let value = raw.doubleValue / 100
            return (-20...85).contains(value) ? value : nil
        }
        let current = system["CurrentCapacity"] as? NSNumber
        let full = system["MaxCapacity"] as? NSNumber
        var percent: Int?
        if let current, let full, full.doubleValue > 0 {
            let value = Int((100 * current.doubleValue / full.doubleValue).rounded())
            if (0...100).contains(value) { percent = value }
        }
        let telemetry = system["PowerTelemetryData"] as? [String: Any]
        let watts = (telemetry?["BatteryPower"] as? NSNumber).map { Double($0.int64Value) / 1000 }
        let data = system["BatteryData"] as? [String: Any]
        func measuredPower(_ key: String) -> Double? {
            guard let raw = telemetry?[key] as? NSNumber else { return nil }
            let watts = Double(raw.int64Value) / 1000
            return (0..<500).contains(watts) ? watts : nil
        }
        let minutes = (system["AvgTimeToFull"] as? NSNumber)?.intValue
        return Battery(percent: percent, pluggedIn: system["ExternalConnected"] as? Bool,
                       charging: system["IsCharging"] as? Bool, celsius: temperatures.max(),
                       netBatteryWatts: watts.flatMap { abs($0) < 500 ? $0 : nil },
                       cycles: (system["CycleCount"] as? NSNumber)?.intValue,
                       inputWatts: measuredPower("SystemPowerIn"), systemWatts: measuredPower("SystemLoad"),
                       maximumMAh: (data?["FullChargeCapacity"] as? NSNumber)?.intValue,
                       designMAh: (data?["DesignCapacity"] as? NSNumber)?.intValue,
                       minutesToFull: minutes.flatMap { (1..<1440).contains($0) ? $0 : nil },
                       voltage: (system["Voltage"] as? NSNumber).flatMap {
                           (1...30000).contains($0.intValue) ? $0.doubleValue / 1000 : nil
                       },
                       currentAmps: (system["InstantAmperage"] as? NSNumber).flatMap {
                           let milliamps = $0.int64Value
                           return (-30000...30000).contains(milliamps) ? Double(milliamps) / 1000 : nil
                       })
    }

    static func devices(_ name: String) -> [[String: Any]] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [[String: Any]] = []
        while true {
            let device = IOIteratorNext(iterator)
            guard device != 0 else { break }
            defer { IOObjectRelease(device) }
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(device, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let properties = props?.takeRetainedValue() as? [String: Any] {
                result.append(properties)
            }
        }
        return result
    }
}
