import Foundation

enum SolarDay {
    case times(Date,Date), polarDay, polarNight
}

// IANA zone.tab lists a representative location per time zone, without device location access.
enum Sun {
    private static let places: [String:(Double,Double)] = {
        guard let table = try? String(contentsOfFile:"/usr/share/zoneinfo/zone.tab",encoding:.utf8) else { return [:] }
        var result = [String:(Double,Double)]()
        for line in table.split(separator:"\n") where !line.hasPrefix("#") {
            let fields = line.split(separator:"\t")
            guard fields.count >= 3 else { continue }
            let digits = fields[1]
            guard let split = digits.dropFirst().firstIndex(where:{ $0 == "+" || $0 == "-" }) else { continue }
            func degrees(_ s: Substring, width: Int) -> Double? {
                let n = s.dropFirst()
                guard n.count == width + 2 || n.count == width + 4,
                      let d = Double(n.prefix(width)), let m = Double(n.dropFirst(width).prefix(2)) else { return nil }
                let seconds = Double(n.dropFirst(width + 2)) ?? 0
                return (s.first == "-" ? -1 : 1) * (d + m / 60 + seconds / 3600)
            }
            if let lat = degrees(digits[..<split],width:2), let lon = degrees(digits[split...],width:3) {
                result[String(fields[2])] = (lat,lon)
            }
        }
        return result
    }()

    static func day(_ date: Date, zone: TimeZone) -> SolarDay? {
        guard let (lat,lon) = places[zone.identifier] else { return nil }
        var local = Calendar(identifier:.gregorian)
        local.timeZone = zone
        var utc = Calendar(identifier:.gregorian)
        utc.timeZone = TimeZone(secondsFromGMT:0)!
        guard let base = utc.date(from:local.dateComponents([.year,.month,.day],from:date)),
              let n = utc.ordinality(of:.day,in:.year,for:base), let days = utc.range(of:.day,in:.year,for:base)?.count else { return nil }
        let gamma = 2 * Double.pi / Double(days) * Double(n - 1)
        let eq = 229.18 * (0.000075 + 0.001868*cos(gamma) - 0.032077*sin(gamma) - 0.014615*cos(2*gamma) - 0.040849*sin(2*gamma))
        let dec = 0.006918 - 0.399912*cos(gamma) + 0.070257*sin(gamma) - 0.006758*cos(2*gamma)
            + 0.000907*sin(2*gamma) - 0.002697*cos(3*gamma) + 0.00148*sin(3*gamma)
        let rad = Double.pi / 180
        let cosH = cos(90.833*rad)/(cos(lat*rad)*cos(dec)) - tan(lat*rad)*tan(dec)
        if cosH > 1 { return .polarNight }
        if cosH < -1 { return .polarDay }
        let half = acos(cosH)/rad * 4
        var noon = base.addingTimeInterval((720 - 4*lon - eq)*60)
        // The political date can differ from the geographic date across the date line.
        if !local.isDate(noon,inSameDayAs:date) { noon.addTimeInterval(noon < date ? 86400 : -86400) }
        return .times(noon.addingTimeInterval(-half*60),noon.addingTimeInterval(half*60))
    }

    static func display(_ date: Date, zone: TimeZone) -> String {
        let format = DateFormatter(); format.timeZone = zone; format.dateFormat = "HH:mm"
        return format.string(from:date.addingTimeInterval(30))
    }
}
