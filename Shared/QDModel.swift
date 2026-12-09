import Foundation

// MARK: - Model

public enum QDSource: String, Codable {
    case manual
    case subscription
    case json
}

public struct QDProfile: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var source: String
    public var endpoint: String
    public var headers: [String: String]
    public var value: Double
    public var total: Double
    public var unit: String
    public var valuePath: String
    public var totalPath: String
    public var expirePath: String
    public var expire: Double
    public var accent: String
    public var background: String
    public var subtitle: String
    public var showProgress: Bool
    public var refreshMinutes: Int
    public var lastSuccess: Double
    public var lastAttempt: Double
    public var lastError: String
    public var displayMode: String

    public init(id: String,
                title: String,
                source: String = "manual",
                endpoint: String = "",
                headers: [String: String] = [:],
                value: Double = 0,
                total: Double = 0,
                unit: String = "GB",
                valuePath: String = "data.remaining",
                totalPath: String = "data.total",
                expirePath: String = "",
                expire: Double = 0,
                accent: String = "#35D7A0",
                background: String = "#111827",
                subtitle: String = "",
                showProgress: Bool = true,
                refreshMinutes: Int = 30,
                lastSuccess: Double = 0,
                lastAttempt: Double = 0,
                lastError: String = "",
                displayMode: String = "remaining") {
        self.id = id
        self.title = title
        self.source = source
        self.endpoint = endpoint
        self.headers = headers
        self.value = value
        self.total = total
        self.unit = unit
        self.valuePath = valuePath
        self.totalPath = totalPath
        self.expirePath = expirePath
        self.expire = expire
        self.accent = accent
        self.background = background
        self.subtitle = subtitle
        self.showProgress = showProgress
        self.refreshMinutes = refreshMinutes
        self.lastSuccess = lastSuccess
        self.lastAttempt = lastAttempt
        self.lastError = lastError
        self.displayMode = displayMode
    }

    public var isValidAutomatic: Bool {
        source != QDSource.manual.rawValue && endpoint.lowercased().hasPrefix("https://")
    }

    public var isAutomatic: Bool {
        source != QDSource.manual.rawValue
    }

    public var displayName: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "未命名" : t
    }

    public var safeAccent: String { QDColor.normalizedHex(accent, fallback: "#35D7A0") }
    public var safeBackground: String { QDColor.normalizedHex(background, fallback: "#111827") }

    public var usedValue: Double {
        guard total > 0 else { return 0 }
        return max(0, min(total, total - value))
    }

    public var progress: Double {
        guard total > 0 else { return 0 }
        return max(0, min(1, (total - value) / total))
    }

    /// True only for a subscription without a quota cap. A manual profile with
    /// total == 0 means "not filled in", not "unlimited".
    public var isUnlimited: Bool {
        source == QDSource.subscription.rawValue && total <= 0
    }

    public var primaryValue: Double {
        displayMode == "used" ? usedValue : value
    }

    public func dictionary() -> [String: Any] {
        [
            "id": id, "title": title, "source": source, "endpoint": endpoint,
            "headers": headers, "value": value, "total": total, "unit": unit,
            "valuePath": valuePath, "totalPath": totalPath, "expirePath": expirePath,
            "expire": expire, "accent": accent, "background": background,
            "subtitle": subtitle, "showProgress": showProgress,
            "refreshMinutes": refreshMinutes, "lastSuccess": lastSuccess,
            "lastAttempt": lastAttempt, "lastError": lastError, "displayMode": displayMode,
        ]
    }
}

public struct QDConfig: Codable {
    public var version: Int
    public var updatedAt: Double
    public var profiles: [QDProfile]

    public init(version: Int = 1, updatedAt: Double = 0, profiles: [QDProfile]) {
        self.version = version
        self.updatedAt = updatedAt
        self.profiles = profiles
    }
}

public struct QDCacheEntry: Codable {
    public var fingerprint: String
    public var value: Double
    public var total: Double
    public var expire: Double
    public var lastSuccess: Double
    public var lastAttempt: Double
    public var lastError: String
}

public enum QDSlot {
    public static let ids = ["slot1", "slot2", "slot3", "slot4", "slot5", "slot6"]
}

// MARK: - Defaults

public enum QDDefaults {
    public static func profile(_ index: Int) -> QDProfile {
        let id = QDSlot.ids[max(0, min(5, index))]
        let baseTitle: String
        switch index {
        case 0: baseTitle = "VPN 剩余"
        case 1: baseTitle = "手机流量"
        case 2: baseTitle = "话费余额"
        default: baseTitle = "自定义 \(index + 1)"
        }
        let isReserved = index < 3
        return QDProfile(
            id: id,
            title: baseTitle,
            subtitle: isReserved ? "点开编辑数据来源" : "未设置",
            unit: index == 2 ? "元" : "GB",
            refreshMinutes: index == 0 ? 30 : 60
        )
    }

    public static func all() -> [QDProfile] {
        (0..<6).map { profile($0) }
    }
}

// MARK: - Validation

public enum QDValidate {
    public static func sanitized(_ input: QDProfile, existing: QDProfile?) -> QDProfile {
        var p = input
        p.title = String(p.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        p.subtitle = String(p.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        p.unit = String(p.unit.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
        if p.unit.isEmpty { p.unit = "GB" }
        if !["manual", "subscription", "json"].contains(p.source) { p.source = "manual" }
        if !["remaining", "used"].contains(p.displayMode) { p.displayMode = "remaining" }
        p.refreshMinutes = max(15, min(360, p.refreshMinutes))
        if !p.value.isFinite || p.value < 0 { p.value = 0 }
        if !p.total.isFinite || p.total < 0 { p.total = 0 }
        if !p.expire.isFinite || p.expire < 0 { p.expire = 0 }
        if p.value > 1e15 { p.value = 0 }
        if p.total > 1e15 { p.total = 0 }
        if p.expire > 4_102_444_800 { p.expire = 0 } // 2100-01-01
        p.accent = QDColor.normalizedHex(p.accent, fallback: "#35D7A0")
        p.background = QDColor.normalizedHex(p.background, fallback: "#111827")
        p.headers = p.headers.reduce(into: [String: String]()) { result, pair in
            let key = pair.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty && key.count <= 80 && value.count <= 2048 { result[key] = value }
        }
        if !p.valuePath.isEmpty {
            p.valuePath = String(p.valuePath.prefix(160))
        }
        if !p.totalPath.isEmpty {
            p.totalPath = String(p.totalPath.prefix(160))
        }
        if !p.expirePath.isEmpty {
            p.expirePath = String(p.expirePath.prefix(160))
        }
        if p.source != "manual" {
            p.endpoint = p.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.endpoint.isEmpty && !p.endpoint.lowercased().hasPrefix("https://") {
                p.endpoint = ""
            }
            if p.valuePath.isEmpty { p.valuePath = "data.remaining" }
            if p.totalPath.isEmpty { p.totalPath = "data.total" }
        }
        if p.source == "manual" {
            p.headers = [:]
            p.endpoint = ""
        }
        if let old = existing, QDStore.fingerprint(p) != QDStore.fingerprint(old) {
            // The data source changed: never present an old number as current.
            p.value = 0
            p.total = 0
            p.expire = 0
            p.lastSuccess = 0
            p.lastAttempt = 0
            p.lastError = ""
        }
        return p
    }
}

public enum QDColor {
    public static func normalizedHex(_ raw: String, fallback: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !s.hasPrefix("#") { s = "#" + s }
        let chars = Array(s.dropFirst())
        let allowed = CharacterSet(charactersIn: "0123456789ABCDEF")
        guard (chars.count == 6 || chars.count == 8),
              chars.allSatisfy({ $0.unicodeScalars.allSatisfy(allowed.contains) }) else {
            return fallback
        }
        return s
    }
}

// MARK: - JSON path

public enum QDJSONPath {
    public static func value(in object: Any, path: String) -> Any? {
        let cleaned = path.replacingOccurrences(of: "[", with: ".").replacingOccurrences(of: "]", with: "")
        let parts = cleaned.split(separator: ".").map(String.init).filter { !$0.isEmpty }
        if parts.isEmpty { return object }
        var current: Any = object
        for part in parts {
            if let dict = current as? [String: Any] {
                guard let next = dict[part] else { return nil }
                current = next
            } else if let array = current as? [Any], let index = Int(part), index >= 0, index < array.count {
                current = array[index]
            } else {
                return nil
            }
        }
        return current
    }

    public static func double(in object: Any, path: String) -> Double? {
        guard !path.isEmpty, let raw = value(in: object, path: path) else { return nil }
        if let number = raw as? NSNumber {
            let d = number.doubleValue
            return d.isFinite ? d : nil
        }
        if let string = raw as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let d = Double(trimmed), d.isFinite { return d }
        }
        return nil
    }

    public static func date(in object: Any, path: String) -> Double? {
        guard !path.isEmpty, let raw = value(in: object, path: path) else { return nil }
        if let number = raw as? NSNumber {
            let d = number.doubleValue
            if d > 10_000_000_000 { return d / 1000 } // milliseconds
            if d > 0 { return d }
            return nil
        }
        if let string = raw as? String {
            let f = ISO8601DateFormatter()
            if let date = f.date(from: string) { return date.timeIntervalSince1970 }
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(secondsFromGMT: 0)
            df.dateFormat = "yyyy-MM-dd"
            if let date = df.date(from: string) { return date.timeIntervalSince1970 }
        }
        return nil
    }
}

// MARK: - Subscription helpers

public enum QDSubscription {
    public struct Quota {
        public var upload: Double
        public var download: Double
        public var total: Double
        public var expire: Double
    }

    public static func parseUserInfo(_ raw: String) -> Quota? {
        var fields: [String: String] = [:]
        for piece in raw.replacingOccurrences(of: ",", with: ";").split(separator: ";") {
            let pair = piece.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { continue }
            fields[pair[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] =
                pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let up = Double(fields["upload"] ?? ""),
              let down = Double(fields["download"] ?? ""),
              let total = Double(fields["total"] ?? "") else { return nil }
        let expire = Double(fields["expire"] ?? "") ?? 0
        guard up.isFinite, down.isFinite, total.isFinite, expire.isFinite else { return nil }
        return Quota(upload: max(0, up), download: max(0, down), total: max(0, total), expire: max(0, expire))
    }

    /// V2Board / Xboard style status line, e.g.
    /// STATUS=🚀↑:0.48GB,↓:24.16GB,TOT:100GB💡Expires:2026-12-25
    public static func parseStatusLine(_ raw: String) -> Quota? {
        guard let statusRange = raw.range(of: "STATUS=", options: .caseInsensitive) else { return nil }
        let line = String(raw[statusRange.upperBound...]).split(separator: "\n").first.map(String.init) ?? ""
        guard let total = bytes(after: "TOT", in: line), total > 0 else { return nil }
        let up = bytes(after: "↑", in: line) ?? 0
        let down = bytes(after: "↓", in: line) ?? 0
        let expire = date(after: "Expires", in: line)
        return Quota(upload: up, download: down, total: total, expire: expire)
    }

    /// Decode a base64 subscription body if it contains a STATUS line.
    public static func statusFromBody(_ body: String) -> Quota? {
        if let direct = parseStatusLine(body) { return direct }
        let compact = body.components(separatedBy: .whitespacesAndNewlines).joined()
        guard compact.count > 8,
              let data = Data(base64Encoded: compact, options: [.ignoreUnknownCharacters]),
              let decoded = String(data: data, encoding: .utf8) else { return nil }
        return parseStatusLine(decoded)
    }

    private static func bytes(after marker: String, in line: String) -> Double? {
        guard let range = line.range(of: marker) else { return nil }
        let tail = String(line[range.upperBound...])
        let pattern = "[:：]?\\s*([0-9]+(?:\\.[0-9]+)?)\\s*(B|KB|MB|GB|TB)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
              match.numberOfRanges >= 3,
              let numberRange = Range(match.range(at: 1), in: tail),
              let unitRange = Range(match.range(at: 2), in: tail),
              let number = Double(tail[numberRange]) else { return nil }
        let unit = tail[unitRange].uppercased()
        let multiplier: Double
        switch unit {
        case "TB": multiplier = 1_099_511_627_776
        case "GB": multiplier = 1_073_741_824
        case "MB": multiplier = 1_048_576
        case "KB": multiplier = 1024
        default: multiplier = 1
        }
        return number * multiplier
    }

    private static func date(after marker: String, in line: String) -> Double {
        guard let range = line.range(of: marker) else { return 0 }
        let tail = String(line[range.upperBound...])
        let pattern = "[:：]?\\s*([0-9]{4}-[0-9]{2}-[0-9]{2})"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
              let dateRange = Range(match.range(at: 1), in: tail) else { return 0 }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.date(from: tail[dateRange] + " 23:59:59")?.timeIntervalSince1970 ?? 0
    }
}
