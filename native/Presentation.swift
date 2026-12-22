import SwiftUI
import AppKit

enum AppAppearance: String, CaseIterable {
    case system, light, dark
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var symbol: String {
        switch self {
        case .system: return "display"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }
    var style: NSAppearance.Name? {
        switch self {
        case .system: return nil
        case .light: return .aqua
        case .dark: return .darkAqua
        }
    }
}

struct AppearancePicker: View {
    @AppStorage("ui.appearance") private var appearance = AppAppearance.system
    var body: some View {
        Picker("外观", selection: $appearance) {
            ForEach(AppAppearance.allCases, id: \.self) { item in
                Label(item.title, systemImage: item.symbol).tag(item)
            }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 215)
            .help("所有窗口的外观：跟随系统、浅色或深色")
            .onAppear { apply(appearance) }
            .onChange(of: appearance) { apply($0) }
    }
    private func apply(_ value: AppAppearance) {
        if NSApp.appearance?.name != value.style {
            NSApp.appearance = value.style.flatMap { NSAppearance(named: $0) }
        }
    }
}

struct ReviewSettingsView: View {
    @AppStorage("review.grouped") private var grouped = true
    @AppStorage("review.sort") private var sort = "size"
    @AppStorage("review.pageSize") private var pageSize = 50
    var body: some View {
        Form {
            Section("显示") {
                LabeledContent("外观") { AppearancePicker() }
                Toggle("按本页目录分组", isOn: $grouped)
                Picker("文件排序", selection: $sort) {
                    Text("大小优先").tag("size")
                    Text("名称顺序").tag("name")
                }
                Picker("每页文件", selection: $pageSize) {
                    ForEach([50, 100, 200], id: \.self) { Text("\($0) 项").tag($0) }
                }
            }
            Text("只记住显示偏好。文件选择和个人内容授权不会保存为默认设置。")
                .font(.callout).foregroundStyle(.secondary)
        }.formStyle(.grouped).frame(width: 430, height: 315).tint(DesktopStyle.accent)
    }
}

enum ScanCategory: String, CaseIterable, Identifiable {
    case all = "全部"
    case cache = "缓存"
    case logs = "日志"
    case developer = "开发工具"
    var id: String { rawValue }

    static func classify(_ path: String) -> ScanCategory {
        if path.contains("/Developer/") { return .developer }
        if path.contains("/Logs") || path.contains("CrashReporter") { return .logs }
        return .cache
    }
}

enum DesktopStyle {
    @MainActor static func announce(_ text: String) {
        guard !text.isEmpty, let window = NSApp?.keyWindow else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        #if SAFE_CLEAN_UI_PREVIEW
        print("AX announcement requested:", text)
        #endif
    }
    static func operationReason(_ message: String) -> String {
        switch message {
        case "Interrupted operation requires manual inspection": return "记录已中断，需要人工核对文件位置。"
        case "Recovered completed restoration": return "已核对：文件恢复完成。"
        case "Recovered interrupted trash operation": return "已核对：文件位于废纸篓。"
        case "Permission denied": return "访问权限不足。"
        default: return message
        }
    }
    static let appIcon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") else { return nil }
        return NSImage(contentsOf: url)
    }()
    private static let applicationNames = NSCache<NSString, NSString>()
    static let accent = Color(nsColor: NSColor(name: NSColor.Name("SafeCleanAccent")) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.32, green: 0.80, blue: 0.71, alpha: 1)
            : NSColor(srgbRed: 0.04, green: 0.47, blue: 0.43, alpha: 1)
    })
    static func bytes(_ value: Int64) -> String {
        value == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
    static func name(_ path: String) -> String {
        switch path {
        case "Library/Caches": return "应用缓存"
        case "Library/Logs": return "应用日志"
        case "Library/Application Support/CrashReporter": return "崩溃报告"
        case "Library/Developer/Xcode/DerivedData": return "Xcode 构建缓存"
        case "Library/Developer/CoreSimulator/Caches": return "模拟器缓存"
        default:
            let parts = path.split(separator: "/")
            if parts.count > 2 && parts[1] == "Containers" {
                let identifier = String(parts[2])
                if let cached = applicationNames.object(forKey: identifier as NSString) { return cached as String }
                var name = identifier
                if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
                    let display = FileManager.default.displayName(atPath: app.path)
                    name = display.hasSuffix(".app") ? String(display.dropLast(4)) : display
                }
                applicationNames.setObject(name as NSString, forKey: identifier as NSString)
                return name
            }
            return path
        }
    }
    static func symbol(_ path: String) -> String {
        switch ScanCategory.classify(path) {
        case .developer: return "hammer"
        case .logs: return "doc.text"
        default: return path.contains("Containers") ? "app.dashed" : "internaldrive"
        }
    }
}

struct MetricView: View {
    let label: String
    let value: String
    let symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(label, systemImage: symbol).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BlankState: View {
    let title: String
    let symbol: String
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 36, weight: .light))
                .foregroundStyle(DesktopStyle.accent)
            Text(title).font(.headline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
