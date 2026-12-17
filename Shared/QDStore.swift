import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

public enum QDStoreError: LocalizedError {
    case appGroupUnavailable
    case invalidProfiles
    case writeFailed

    public var errorDescription: String? {
        switch self {
        case .appGroupUnavailable:
            return "App Group 不可用，无法与小组件共享数据"
        case .invalidProfiles:
            return "配置校验失败"
        case .writeFailed:
            return "写入配置失败"
        }
    }
}

public enum QDStore {
    public static let appGroupID = "group.com.ahao.quotadeck"
    public static let configFileName = "quotas.json"
    public static let cacheDirectoryName = "widget-cache"
    private static let lock = NSLock()

    // MARK: Locations

    public static func containerURL() -> URL? {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return url
        }
        // TrollStore / 未配置 App Group 的兜底：platform 权限下可读写公共目录。
        // 普通沙盒环境两者都不可写时会返回 nil，界面会明确报错，不会静默写到小组件读不到的位置。
        let candidates = [
            "/var/mobile/Library/Application Support/QuotaDeck",
            "/var/mobile/Library/QuotaDeck",
        ]
        for path in candidates {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                let probe = url.appendingPathComponent(".probe")
                try Data("ok".utf8).write(to: probe, options: [.atomic])
                try? FileManager.default.removeItem(at: probe)
                return url
            } catch {
                continue
            }
        }
        return nil
    }

    public static func configURL() -> URL? {
        containerURL()?.appendingPathComponent(configFileName, isDirectory: false)
    }

    public static func cacheDirectory() -> URL? {
        containerURL()?.appendingPathComponent(cacheDirectoryName, isDirectory: true)
    }

    private static func cacheURL(for id: String) -> URL? {
        cacheDirectory()?.appendingPathComponent("\(id).json", isDirectory: false)
    }

    // MARK: Config

    public static func readConfig() -> QDConfig {
        guard let url = configURL(),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(QDConfig.self, from: data) else {
            return QDConfig(version: 1, updatedAt: 0, profiles: QDDefaults.all())
        }
        return normalizedConfig(decoded)
    }

    private static func normalizedConfig(_ config: QDConfig) -> QDConfig {
        var result: [QDProfile] = []
        for (index, id) in QDSlot.ids.enumerated() {
            if let found = config.profiles.first(where: { $0.id == id }) {
                result.append(QDValidate.sanitized(found, existing: nil))
            } else {
                result.append(QDDefaults.profile(index))
            }
        }
        return QDConfig(version: 1, updatedAt: config.updatedAt, profiles: result)
    }

    /// Configuration merged with per-slot network cache. Automatic profiles
    /// only show cached values when the cache belongs to the same source
    /// fingerprint; stale values from an old endpoint are never shown.
    public static func profiles() -> [QDProfile] {
        let config = readConfig()
        return config.profiles.map { profile in
            guard profile.isAutomatic else { return profile }
            guard let cache = readCache(profile.id),
                  cache.fingerprint == fingerprint(profile) else {
                var clean = profile
                clean.value = 0
                clean.total = 0
                clean.expire = 0
                clean.lastSuccess = 0
                clean.lastAttempt = 0
                clean.lastError = ""
                return clean
            }
            var merged = profile
            merged.value = cache.value
            merged.total = cache.total
            merged.expire = cache.expire
            merged.lastSuccess = cache.lastSuccess
            merged.lastAttempt = cache.lastAttempt
            merged.lastError = cache.lastError
            return merged
        }
    }

    public static func writeDefaultsIfNeeded() -> Bool {
        if let url = configURL(), FileManager.default.fileExists(atPath: url.path) { return true }
        return (try? save(QDDefaults.all())) != nil
    }

    /// Only the main app calls this. Returns the sanitized profiles that were
    /// actually persisted or throws instead of writing somewhere the widget
    /// extension cannot read.
    @discardableResult
    public static func save(_ input: [QDProfile]) throws -> [QDProfile] {
        lock.lock()
        defer { lock.unlock() }
        guard let container = containerURL(), let url = configURL() else {
            throw QDStoreError.appGroupUnavailable
        }
        do {
            try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        } catch {
            throw QDStoreError.writeFailed
        }
        let existing = readConfig()
        var sanitized: [QDProfile] = []
        for (index, id) in QDSlot.ids.enumerated() {
            let incoming = input.first(where: { $0.id == id }) ?? existing.profiles.first(where: { $0.id == id }) ?? QDDefaults.profile(index)
            var value = incoming
            value.id = id
            if value.source == QDSource.subscription.rawValue {
                value.unit = "GB"
            }
            let old = existing.profiles.first(where: { $0.id == id })
            var cleaned = QDValidate.sanitized(value, existing: old)
            cleaned.id = id
            if cleaned.source == "manual" && cleaned.lastError != "" {
                cleaned.lastError = ""
            }
            sanitized.append(cleaned)
        }
        let config = QDConfig(version: 1, updatedAt: Date().timeIntervalSince1970, profiles: sanitized)
        guard let data = try? JSONEncoder().encode(config) else { throw QDStoreError.invalidProfiles }
        do {
            try data.write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
        } catch {
            throw QDStoreError.writeFailed
        }
        reloadWidgets()
        return sanitized
    }

    // MARK: Fingerprints

    public static func fingerprint(_ profile: QDProfile) -> String {
        let canonical: String
        switch profile.source {
        case QDSource.subscription.rawValue:
            canonical = ["subscription", profile.endpoint].joined(separator: "\u{1F}")
        case QDSource.json.rawValue:
            let headerPart = profile.headers
                .map { "\($0.key.lowercased())=\($0.value)" }
                .sorted()
                .joined(separator: "\u{1E}")
            canonical = ["json", profile.endpoint, headerPart,
                         profile.valuePath, profile.totalPath, profile.expirePath]
                .joined(separator: "\u{1F}")
        default:
            canonical = ["manual", profile.id].joined(separator: "\u{1F}")
        }
        let digest = QDFingerprint.hex(canonical)
        return digest
    }

    // MARK: Cache

    public static func readCache(_ id: String) -> QDCacheEntry? {
        guard let url = cacheURL(for: id), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(QDCacheEntry.self, from: data)
    }

    private static func writeCache(_ entry: QDCacheEntry, id: String) {
        guard let dir = cacheDirectory(), let url = cacheURL(for: id) else { return }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(entry)
            try data.write(to: url, options: [.atomic])
        } catch {
            // The next refresh will retry; the timeline still uses the config.
        }
    }

    // MARK: Network refresh

    /// Update automatic profiles concurrently. The completion runs once, on an
    /// arbitrary queue, after all requests settle or the global deadline hits.
    /// This never writes quotas.json; results go to per-slot cache files.
    public static func refresh(_ input: [QDProfile], force: Bool = true,
                               completion: @escaping ([QDProfile]) -> Void) {
        let started = Date()
        let deadline: TimeInterval = 20
        var working = input
        let now = Date().timeIntervalSince1970
        var targets: [Int] = []
        for (index, profile) in working.enumerated() {
            guard profile.isAutomatic, profile.isValidAutomatic else { continue }
            if !force, profile.lastAttempt > 0,
               now - profile.lastAttempt < 90 {
                continue
            }
            targets.append(index)
        }
        guard !targets.isEmpty else {
            completion(working)
            return
        }
        let group = DispatchGroup()
        let resultLock = NSLock()
        for index in targets {
            group.enter()
            let profile = working[index]
            fetch(profile: profile, deadline: deadline - Date().timeIntervalSince(started)) { outcome in
                resultLock.lock()
                switch outcome {
                case .success(let result):
                    working[index].value = result.value
                    working[index].total = result.total
                    working[index].expire = result.expire
                    working[index].lastSuccess = Date().timeIntervalSince1970
                    working[index].lastAttempt = working[index].lastSuccess
                    working[index].lastError = ""
                case .failure(let message):
                    working[index].lastAttempt = Date().timeIntervalSince1970
                    working[index].lastError = message
                }
                let updated = working[index]
                resultLock.unlock()
                writeCache(QDCacheEntry(fingerprint: fingerprint(updated),
                                        value: updated.value,
                                        total: updated.total,
                                        expire: updated.expire,
                                        lastSuccess: updated.lastSuccess,
                                        lastAttempt: updated.lastAttempt,
                                        lastError: updated.lastError),
                           id: updated.id)
                group.leave()
            }
        }
        let globalDeadline = DispatchTime.now() + deadline
        var finished = false
        let completionLock = NSLock()
        let finish: () -> Void = {
            completionLock.lock()
            if finished {
                completionLock.unlock()
                return
            }
            finished = true
            completionLock.unlock()
            resultLock.lock()
            let snapshot = working
            resultLock.unlock()
            completion(snapshot)
        }
        group.notify(queue: .global(qos: .utility), execute: finish)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: globalDeadline) {
            finish()
        }
    }

    private struct FetchSuccess {
        var value: Double
        var total: Double
        var expire: Double
    }

    private enum FetchOutcome {
        case success(FetchSuccess)
        case failure(String)
    }

    private static let clashUserAgents = [
        "clash-verge/v1.5.11",
        "ClashforWindows/0.19.23",
        "Stash/2.4.0",
    ]

    private static func fetch(profile: QDProfile, deadline: TimeInterval,
                              completion: @escaping (FetchOutcome) -> Void) {
        guard profile.isValidAutomatic else {
            completion(.failure("需要 HTTPS 链接"))
            return
        }
        switch profile.source {
        case QDSource.subscription.rawValue:
            fetchSubscription(profile: profile, deadline: deadline, completion: completion)
        case QDSource.json.rawValue:
            fetchJSON(profile: profile, deadline: deadline, completion: completion)
        default:
            completion(.failure("手动数据无需联网"))
        }
    }

    private static func fetchSubscription(profile: QDProfile, deadline: TimeInterval,
                                          completion: @escaping (FetchOutcome) -> Void) {
        var agents = clashUserAgents
        agents.append("")
        requestSequentially(profile: profile, agents: agents, deadline: deadline) { outcome in
            completion(outcome)
        }
    }

    private static func requestSequentially(profile: QDProfile, agents: [String],
                                            deadline: TimeInterval,
                                            completion: @escaping (FetchOutcome) -> Void) {
        guard !agents.isEmpty else {
            completion(.failure("订阅未返回额度信息"))
            return
        }
        let agent = agents[0]
        let remainingAgents = Array(agents.dropFirst())
        request(profile: profile, userAgent: agent, deadline: deadline,
                allowSubscriptionBody: true) { outcome in
            if case .failure(let message) = outcome,
               message == "订阅未返回额度信息", !remainingAgents.isEmpty {
                requestSequentially(profile: profile, agents: remainingAgents,
                                    deadline: deadline, completion: completion)
                return
            }
            completion(outcome)
        }
    }

    private static func fetchJSON(profile: QDProfile, deadline: TimeInterval,
                                  completion: @escaping (FetchOutcome) -> Void) {
        request(profile: profile, userAgent: "", deadline: deadline,
                allowSubscriptionBody: false) { outcome in
            completion(outcome)
        }
    }

    private static func request(profile: QDProfile, userAgent: String, deadline: TimeInterval,
                                allowSubscriptionBody: Bool,
                                completion: @escaping (FetchOutcome) -> Void) {
        let remaining = max(2, min(12, deadline))
        guard let url = URL(string: profile.endpoint),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            completion(.failure("需要 HTTPS 链接"))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = remaining
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if !userAgent.isEmpty {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        for (key, value) in profile.headers {
            let lower = key.lowercased()
            if lower == "host" || lower == "content-length" { continue }
            request.setValue(value, forHTTPHeaderField: key)
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = remaining
        config.timeoutIntervalForResource = remaining
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        session.dataTask(with: request) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            if let error = error as? URLError {
                if error.code == .timedOut {
                    completion(.failure("请求超时"))
                } else if error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                    completion(.failure("网络不可用"))
                } else if error.code == .secureConnectionFailed || error.code == .serverCertificateUntrusted {
                    completion(.failure("TLS 证书校验失败"))
                } else {
                    completion(.failure("网络请求失败"))
                }
                return
            }
            if error != nil {
                completion(.failure("网络请求失败"))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure("服务器响应异常"))
                return
            }
            guard (200...299).contains(http.statusCode) else {
                completion(.failure("服务器返回 HTTP \(http.statusCode)"))
                return
            }
            if let length = http.value(forHTTPHeaderField: "Content-Length"),
               let size = Double(length), size > 2_000_000 {
                completion(.failure("响应内容过大"))
                return
            }
            if let data = data, data.count > 2_000_000 {
                completion(.failure("响应内容过大"))
                return
            }
            if profile.source == QDSource.subscription.rawValue {
                // Layer 1: standard subscription-userinfo header.
                if let raw = headerValue(http, name: "subscription-userinfo"),
                   let quota = QDSubscription.parseUserInfo(raw) {
                    let usedGiB = (quota.upload + quota.download) / 1_073_741_824
                    let totalGiB = quota.total / 1_073_741_824
                    let remainingGiB = quota.total > 0 ? max(0, totalGiB - usedGiB) : usedGiB
                    completion(.success(FetchSuccess(value: remainingGiB,
                                                     total: quota.total > 0 ? totalGiB : 0,
                                                     expire: quota.expire > 0 ? quota.expire : 0)))
                    return
                }
                // Layer 2/3: base64 or plain subscription body carrying STATUS.
                if allowSubscriptionBody, let data = data,
                   let body = String(data: data, encoding: .utf8),
                   let quota = QDSubscription.statusFromBody(body) {
                    let usedGiB = (quota.upload + quota.download) / 1_073_741_824
                    let totalGiB = quota.total / 1_073_741_824
                    let remainingGiB = quota.total > 0 ? max(0, totalGiB - usedGiB) : usedGiB
                    completion(.success(FetchSuccess(value: remainingGiB,
                                                     total: quota.total > 0 ? totalGiB : 0,
                                                     expire: quota.expire > 0 ? quota.expire : 0)))
                    return
                }
                completion(.failure("订阅未返回额度信息"))
                return
            }
            // Generic JSON API source.
            guard let data = data, !data.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: data) else {
                completion(.failure("返回内容不是有效 JSON"))
                return
            }
            guard let value = QDJSONPath.double(in: object, path: profile.valuePath) else {
                completion(.failure("未找到数据路径"))
                return
            }
            guard value.isFinite, value >= 0 else {
                completion(.failure("数据值无效"))
                return
            }
            var total = 0.0
            if !profile.totalPath.isEmpty,
               let parsed = QDJSONPath.double(in: object, path: profile.totalPath),
               parsed.isFinite, parsed >= 0 {
                total = parsed
            }
            var expire = 0.0
            if !profile.expirePath.isEmpty,
               let parsed = QDJSONPath.date(in: object, path: profile.expirePath) {
                expire = parsed
            }
            var finalValue = value
            if total > 0 && finalValue > total { finalValue = total }
            completion(.success(FetchSuccess(value: finalValue, total: total, expire: expire)))
        }.resume()
    }

    private static func headerValue(_ response: HTTPURLResponse, name: String) -> String? {
        for (key, value) in response.allHeaderFields {
            if String(describing: key).lowercased() == name.lowercased() {
                return String(describing: value)
            }
        }
        return nil
    }

    // MARK: Widget reload

    public static func reloadWidgets() {
        #if canImport(WidgetKit)
        if #available(iOS 14.0, *) {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }
}

// MARK: - Objective-C bridge for the UIKit app

@objc(QDService)
public final class QDService: NSObject {
    @objc public static func reloadWidgets() {
        QDStore.reloadWidgets()
    }

    @objc public static func defaultProfiles() -> [[String: Any]] {
        QDDefaults.all().map { $0.dictionary() }
    }

    @objc public static func effectiveProfiles() -> [[String: Any]] {
        QDStore.profiles().map { $0.dictionary() }
    }

    @objc public static func storedProfiles() -> [[String: Any]] {
        QDStore.readConfig().profiles.map { $0.dictionary() }
    }

    @objc public static func saveProfiles(_ dictionaries: [[String: Any]]) -> String? {
        let decoder = JSONDecoder()
        var decoded: [QDProfile] = []
        for dict in dictionaries {
            guard JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let profile = try? decoder.decode(QDProfile.self, from: data) else {
                return "配置格式无效"
            }
            decoded.append(profile)
        }
        do {
            _ = try QDStore.save(decoded)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @objc public static func refresh(withCompletion completion: @escaping (String) -> Void) {
        let profiles = QDStore.profiles()
        QDStore.refresh(profiles, force: true) { updated in
            QDStore.reloadWidgets()
            let failed = updated.filter { $0.isAutomatic && !$0.lastError.isEmpty }.count
            let succeeded = updated.filter { $0.isAutomatic && $0.lastError.isEmpty && $0.lastSuccess > 0 }.count
            var pieces: [String] = []
            if succeeded > 0 { pieces.append("\(succeeded) 张已更新") }
            if failed > 0 { pieces.append("\(failed) 张失败") }
            pieces.append("手动卡片保留填写值")
            completion(pieces.joined(separator: "，"))
        }
    }
}
