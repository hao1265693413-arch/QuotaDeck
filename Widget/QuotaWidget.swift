import WidgetKit
import SwiftUI
import Foundation

// MARK: - Entry

struct QDEntry: TimelineEntry {
    let date: Date
    let profiles: [QDProfile]

    func profile(_ index: Int) -> QDProfile? {
        guard index >= 0, index < profiles.count else { return nil }
        return profiles[index]
    }
}

// MARK: - Helpers

enum QDFormat {
    static func number(_ value: Double, unit: String) -> String {
        let decimals: Int
        if unit == "元" { decimals = value < 10000 ? 2 : 0 }
        else if value >= 100 { decimals = 1 }
        else { decimals = 2 }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = decimals
        f.minimumFractionDigits = 0
        return f.string(from: NSNumber(value: value)) ?? "0"
    }

    static func status(_ p: QDProfile) -> String {
        if p.source == "manual" {
            return p.lastSuccess > 0 ? "手动 · \(shortDate(p.lastSuccess))" : "手动 · 未填写"
        }
        if p.endpoint.isEmpty { return "未设置链接" }
        if !p.lastError.isEmpty && p.lastSuccess <= 0 { return "更新失败" }
        if p.lastError.isEmpty && p.lastSuccess > 0 { return "\(shortDate(p.lastSuccess)) 更新" }
        if p.lastSuccess > 0 { return "离线缓存 · \(shortDate(p.lastSuccess))" }
        return "尚未更新"
    }

    static func sourceLabel(_ p: QDProfile) -> String {
        switch p.source {
        case "subscription": return "订阅额度"
        case "json": return "API 数据"
        default: return "手动数据"
        }
    }

    static func shortDate(_ timestamp: Double) -> String {
        let date = Date(timeIntervalSince1970: timestamp)
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd HH:mm"
        return f.string(from: date)
    }

    static func expiry(_ timestamp: Double) -> String {
        guard timestamp > 0 else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970: timestamp))
    }

    static func daysLeft(_ timestamp: Double) -> Int? {
        guard timestamp > 0 else { return nil }
        let days = Int(ceil((timestamp - Date().timeIntervalSince1970) / 86_400))
        return days
    }
}

extension Color {
    init(qdHex: String, fallback: Color) {
        let cleaned = QDColor.normalizedHex(qdHex, fallback: "#000000")
        var raw = cleaned.replacingOccurrences(of: "#", with: "")
        if raw.count == 8 { raw = String(raw.prefix(6)) }
        guard raw.count == 6, let value = UInt64(raw, radix: 16) else {
            self = fallback
            return
        }
        self = Color(.sRGB,
                     red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255,
                     opacity: 1)
    }
}

enum QDTheme {
    static func accent(_ p: QDProfile) -> Color { Color(qdHex: p.safeAccent, fallback: Color(red: 0.21, green: 0.84, blue: 0.63)) }
    static func background(_ p: QDProfile) -> Color { Color(qdHex: p.safeBackground, fallback: Color(red: 0.067, green: 0.094, blue: 0.153)) }
    static func symbol(_ p: QDProfile) -> String {
        if p.source == "subscription" { return "shield.lefthalf.filled" }
        if p.source == "json" { return "network" }
        switch p.unit {
        case "元": return "yensign.circle"
        case "GB", "MB", "TB": return "antenna.radiowaves.left.and.right"
        default: return "square.stack.3d.up"
        }
    }
}

// MARK: - Progress

struct QDProgressBar: View {
    let progress: Double
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(accent)
                    .frame(width: max(2, geo.size.width * CGFloat(max(0, min(1, progress)))))
            }
        }
        .frame(height: 5)
    }
}

// MARK: - Card

struct QDCardView: View {
    let profile: QDProfile
    @Environment(\.widgetFamily) private var family: WidgetFamily

    private var accent: Color { QDTheme.accent(profile) }
    private var background: Color { QDTheme.background(profile) }
    private var isSmall: Bool { family == .systemSmall }
    private var isLarge: Bool { family == .systemLarge }

    private var valueText: String {
        if profile.isUnlimited {
            return profile.displayMode == "used" ? QDFormat.number(profile.value, unit: profile.unit) : "不限量"
        }
        if profile.total <= 0 && profile.value <= 0 && profile.source == "manual" {
            return "--"
        }
        return QDFormat.number(profile.primaryValue, unit: profile.unit)
    }

    private var valueUnit: String {
        if profile.isUnlimited { return profile.displayMode == "used" ? profile.unit : "" }
        if profile.total <= 0 && profile.value <= 0 && profile.source == "manual" { return "" }
        return profile.unit
    }

    private var caption: String {
        if profile.isUnlimited {
            return profile.displayMode == "used" ? "已用流量" : "无总额度限制"
        }
        if profile.displayMode == "used" { return "已使用" }
        return profile.unit == "元" ? "可用余额" : "剩余"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isSmall ? 6 : 8) {
            header
            Spacer(minLength: 2)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(valueText)
                    .font(.system(size: isSmall ? 30 : (isLarge ? 42 : 36), weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundColor(.white)
                if !valueUnit.isEmpty {
                    Text(valueUnit)
                        .font(.system(size: isSmall ? 13 : 15, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.62))
                }
            }
            Text(caption)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.55))
            if profile.showProgress && profile.total > 0 {
                QDProgressBar(progress: profile.progress, accent: accent)
                    .padding(.top, 1)
                if !isSmall {
                    HStack {
                        Text("共 \(QDFormat.number(profile.total, unit: profile.unit)) \(profile.unit)")
                        Spacer()
                        Text("\(Int((profile.progress * 100).rounded()))%")
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))
                }
            }
            if isLarge { detailLines }
            footer
        }
        .padding(isSmall ? 14 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(background)
        .widgetURL(URL(string: "quotadeck://edit/\(profile.id)"))
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: QDTheme.symbol(profile))
                .font(.system(size: isSmall ? 11 : 12, weight: .semibold))
                .foregroundColor(accent)
            Text(profile.displayName)
                .font(.system(size: isSmall ? 12 : 13, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(1)
            Spacer(minLength: 0)
            if !isSmall && !profile.isAutomatic {
                Text("手填")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.22))
                    .foregroundColor(accent)
                    .clipShape(Capsule())
            }
        }
    }

    private var detailLines: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !profile.subtitle.isEmpty {
                Text(profile.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                    .lineLimit(1)
            }
            HStack(spacing: 10) {
                Label(QDFormat.sourceLabel(profile), systemImage: "arrow.triangle.2.circlepath")
                if let days = QDFormat.daysLeft(profile.expire), days >= 0 {
                    Label("剩 \(days) 天", systemImage: "calendar")
                }
            }
            .font(.system(size: 10.5))
            .foregroundColor(.white.opacity(0.45))
        }
    }

    private var footer: some View {
        Text(QDFormat.status(profile))
            .font(.system(size: 9.5, weight: .medium))
            .foregroundColor(profile.lastError.isEmpty ? Color.white.opacity(0.4) : accent.opacity(0.85))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

// MARK: - Dashboard

struct QDDashboardView: View {
    let profiles: [QDProfile]
    @Environment(\.widgetFamily) private var family: WidgetFamily

    private var visible: [QDProfile] {
        family == .systemLarge ? Array(profiles.prefix(6)) : Array(profiles.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(red: 0.21, green: 0.84, blue: 0.63))
                Text("额度总览")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                Spacer()
                Text("共 \(profiles.count) 张")
                    .font(.system(size: 9.5))
                    .foregroundColor(.white.opacity(0.4))
            }
            ForEach(visible) { p in
                row(p)
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.055, green: 0.075, blue: 0.11))
        .widgetURL(URL(string: "quotadeck://dashboard"))
    }

    private func row(_ p: QDProfile) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(QDTheme.accent(p))
                .frame(width: 3, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.displayName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                    .lineLimit(1)
                Text(QDFormat.status(p))
                    .font(.system(size: 8.5))
                    .foregroundColor(.white.opacity(0.4))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(p.isUnlimited ? "不限量" : QDFormat.number(p.primaryValue, unit: p.unit))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !p.isUnlimited {
                    Text(p.unit)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.white.opacity(0.5))
                }
            }
        }
    }
}

// MARK: - Provider

struct QDProvider: TimelineProvider {
    let slot: Int          // -1 表示总览

    func placeholder(in context: Context) -> QDEntry {
        QDEntry(date: Date(), profiles: QDDefaults.all())
    }

    func getSnapshot(in context: Context, completion: @escaping (QDEntry) -> Void) {
        completion(QDEntry(date: Date(), profiles: QDStore.profiles()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QDEntry>) -> Void) {
        let all = QDStore.profiles()
        let focus: QDProfile? = (slot >= 0 && slot < all.count) ? all[slot] : nil
        let now = Date().timeIntervalSince1970

        func needsRefresh(_ p: QDProfile) -> Bool {
            guard p.isAutomatic, p.isValidAutomatic else { return false }
            let interval = TimeInterval(max(15, min(360, p.refreshMinutes)) * 60)
            return p.lastAttempt <= 0 || now - p.lastAttempt >= interval - 30
        }

        let targets: [QDProfile]
        if let focus = focus {
            targets = needsRefresh(focus) ? [focus] : []
        } else {
            targets = all.filter { needsRefresh($0) }
        }
        let minutes = max(15, min(360, focus?.refreshMinutes ?? all.map { $0.refreshMinutes }.max() ?? 30))
        let next = Date().addingTimeInterval(TimeInterval(minutes) * 60)

        if targets.isEmpty {
            completion(Timeline(entries: [QDEntry(date: Date(), profiles: all)], policy: .after(next)))
            return
        }
        QDStore.refresh(targets, force: true) { updated in
            var merged = all
            for item in updated {
                if let index = merged.firstIndex(where: { $0.id == item.id }) {
                    merged[index] = item
                }
            }
            completion(Timeline(entries: [QDEntry(date: Date(), profiles: merged)], policy: .after(next)))
        }
    }
}

// MARK: - Widgets

private func QDMakeCardConfiguration(slot: Int) -> some WidgetConfiguration {
    StaticConfiguration(kind: "QD.slot\(slot + 1)",
                        provider: QDProvider(slot: slot)) { entry in
        QDCardView(profile: entry.profile(slot) ?? QDDefaults.profile(slot))
    }
    .configurationDisplayName("卡片 \(slot + 1)")
    .description("可自定义标题、数据来源、单位与配色的额度卡片。")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
}

struct QDCardWidget1: Widget {
    var body: some WidgetConfiguration { QDMakeCardConfiguration(slot: 0) }
}

struct QDCardWidget2: Widget {
    var body: some WidgetConfiguration { QDMakeCardConfiguration(slot: 1) }
}

struct QDCardWidget3: Widget {
    var body: some WidgetConfiguration { QDMakeCardConfiguration(slot: 2) }
}

struct QDCardWidget4: Widget {
    var body: some WidgetConfiguration { QDMakeCardConfiguration(slot: 3) }
}

struct QDCardWidget5: Widget {
    var body: some WidgetConfiguration { QDMakeCardConfiguration(slot: 4) }
}

struct QDCardWidget6: Widget {
    var body: some WidgetConfiguration { QDMakeCardConfiguration(slot: 5) }
}

struct QDDashboardWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QD.dashboard",
                            provider: QDProvider(slot: -1)) { entry in
            QDDashboardView(profiles: entry.profiles)
        }
        .configurationDisplayName("额度总览")
        .description("一屏查看全部额度卡片。")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

@main
struct QDWidgetBundle: WidgetBundle {
    @WidgetBundleBuilder
    var body: some Widget {
        QDCardWidget1()
        QDCardWidget2()
        QDCardWidget3()
        QDCardWidget4()
        QDCardWidget5()
        QDCardWidget6()
        QDDashboardWidget()
    }
}
