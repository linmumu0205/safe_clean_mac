import Foundation

struct AppIdentity: Sendable, Equatable {
    let id: String
    let name: String
    let appPath: String?
}

struct CandidateExplanation: Sendable {
    let ruleID: String
    let version = 1
    let purpose: String
    let impact: String
    let scope: String
    var recommendation: String { "先关闭相关应用并核对用途；年龄与归属不能证明文件可安全清理。" }
    func eligibility(days: Int) -> String { "位于\(scope)，修改时间早于本次 \(days) 天阈值；执行前仍需核验。" }
}

struct CandidateContext: Sendable {
    let owner: AppIdentity?
    let evidence: String
    let confidence: String
    let explanation: CandidateExplanation
    var risk: ReviewRisk = .unknown
}

enum CandidateRules {
    static func context(_ file: FileSnapshot, home: URL, catalog: [String: AppIdentity]) -> CandidateContext {
        let relativeRoot = String(file.root.dropFirst(home.path.count + 1))
        let tail = String(file.path.dropFirst(file.root.count + 1)).split(separator: "/").map(String.init)
        var owner: AppIdentity?
        var evidence = "信息不足：未匹配明确的应用归属；不是无用残留的判定。"
        var confidence = "归属未确认"
        var rule: CandidateExplanation
        switch relativeRoot {
        case "Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches":
            owner = catalog["com.apple.dt.Xcode"] ?? AppIdentity(id: "com.apple.dt.Xcode", name: "Xcode / 开发工具", appPath: nil)
            evidence = "精确匹配内置开发者目录规则，不代表发现已安装应用。"
            confidence = "明确目录规则"
            rule = CandidateExplanation(ruleID: relativeRoot.hasSuffix("DerivedData") ? "xcode-derived" : "simulator-cache",
                purpose: "开发工具构建派生数据或模拟器缓存", impact: "可能需要重新构建或生成缓存，下次开发操作可能变慢。", scope: "已支持的开发者缓存区域")
        case "Library/Logs", "Library/Application Support/CrashReporter":
            rule = CandidateExplanation(ruleID: relativeRoot.hasSuffix("CrashReporter") ? "crash-report" : "user-log",
                purpose: "日志或崩溃排障记录", impact: "移除后可能减少历史排障证据；仍在调查的问题应保留记录。", scope: "已支持的日志区域")
        default:
            rule = CandidateExplanation(ruleID: "user-cache", purpose: "用户应用缓存",
                impact: "相关内容可能需要重新下载或生成，下次启动可能变慢。", scope: "已支持的用户缓存区域")
        }
        let components = relativeRoot.split(separator: "/").map(String.init)
        if components.count == 6, Array(components.prefix(2)) == ["Library", "Containers"],
           Array(components.suffix(3)) == ["Data", "Library", "Caches"] {
            let id = components[2]
            // A container identifies a namespace, not proof that its app is still installed.
            if id.contains("."), !id.contains(" ") {
                owner = catalog[id] ?? AppIdentity(id: id, name: id, appPath: nil)
                evidence = "容器路径中的明确标识：\(id)。未找到应用不代表残留可删除。"
                confidence = catalog[id] == nil ? "明确容器标识 · 未确认安装" : "容器标识与应用元数据匹配"
                rule = CandidateExplanation(ruleID: "container-cache", purpose: "独立应用容器缓存",
                    impact: "缓存可能重建或重新下载；容器标识不能证明文件可删除。", scope: "已支持的容器缓存区域")
            }
        } else if owner == nil, ["Library/Caches", "Library/Logs"].contains(relativeRoot),
                  tail.count >= 2, let app = catalog[tail[0]] {
            owner = app
            evidence = "一级子目录与已核对 Bundle ID 完全一致：\(app.id)。"
            confidence = "精确标识匹配"
        }
        if !file.root.hasPrefix(home.path + "/") {
            owner = nil; evidence = "不在当前用户已识别区域，解释不授予操作权限。"; confidence = "归属未确认"
        }
        return CandidateContext(owner: owner, evidence: evidence, confidence: confidence, explanation: rule)
    }
}

enum ReviewRisk: String, CaseIterable, Sendable {
    case derived = "构建派生数据", log = "日志与排障", unknown = "用途待核对", personal = "需额外关注"
    static let version = 1
    var manual: Bool { self == .unknown || self == .personal }
    var hint: String {
        switch self {
        case .derived: return "命中开发工具目录，可能需要重新构建。"
        case .log: return "命中日志区域，移除会减少排障证据。"
        case .unknown: return "无法确认用途或能否重建；请先在 Finder 核对并备份。"
        case .personal: return "名称或路径有媒体、文档等线索，可能包含个人内容；请先核对原件和备份。"
        }
    }
    private static let signals: Set<Substring> = [
        "jpg", "jpeg", "png", "heic", "gif", "mp4", "mov", "m4v", "mp3", "m4a", "wav", "pdf",
        "doc", "docx", "xlsx", "pptx", "zip", "sqlite", "db", "media", "attachments", "photos", "messages"
    ]
    static func classify(_ file: FileSnapshot, rule: String?) -> Self {
        classify(relative: file.path.dropFirst(file.root.count + 1), rule: rule)
    }

    static func classify(relative: Substring, rule: String?) -> Self {
        // A compound suffix is only a reason for extra caution, never proof of content.
        let suffix = relative.lowercased()
        if suffix.split(whereSeparator: { $0 == "/" || $0 == "." || $0 == "_" }).contains(where: signals.contains) {
            return .personal
        }
        switch rule {
        case "xcode-derived", "simulator-cache": return .derived
        case "user-log", "crash-report": return .log
        default: return .unknown
        }
    }
}

struct CandidateIndex: Sendable {
    var bulkPaths: Set<String> = []
    func riskFor(_ file: FileSnapshot) -> ReviewRisk { contexts[file.path]?.risk ?? .unknown }
    let contexts: [String: CandidateContext]
    let groups: [AreaResult]
    var categoryGroups: [String: [AreaResult]] = [:]
    var filesByPath: [String: FileSnapshot] = [:]
    var paths: Set<String> = []

    static func build(results: [AreaResult], home: URL, catalog: [String: AppIdentity]) -> CandidateIndex {
        let capacity = results.reduce(0) { $0 + $1.candidates.count }
        var bulk = Set<String>()
        var contexts: [String: CandidateContext] = [:]
        var snapshots: [String: FileSnapshot] = [:]
        var groups: [String: AreaResult] = [:]
        var groupedCategories: [String: [String: AreaResult]] = [:]
        var contextCache: [String: CandidateContext] = [:]
        snapshots.reserveCapacity(capacity)
        contexts.reserveCapacity(capacity)
        for area in results {
            let prefixLength = area.path.count + 1
            for file in area.candidates where contexts[file.path] == nil {
                let relative = file.path.dropFirst(file.root == area.path ? prefixLength : file.root.count + 1)
                let firstDirectory = String(relative.prefix(while: { $0 != "/" }))
                let cacheKey = file.root + "|" + firstDirectory
                var context: CandidateContext
                if let cached = contextCache[cacheKey] { context = cached }
                else {
                    context = CandidateRules.context(file, home: home, catalog: catalog)
                    contextCache[cacheKey] = context
                }
                let risk = ReviewRisk.classify(relative: relative, rule: context.explanation.ruleID)
                context.risk = risk
                if !risk.manual { bulk.insert(file.path) }
                contexts[file.path] = context
                snapshots[file.path] = file
                let id = context.owner.map { "application:" + $0.id } ?? "application:unknown"
                // Mutate through the dictionary accessor to avoid copying growing arrays per file.
                groups[id, default: AreaResult(id: id, path: "")].candidates.append(file)
                groups[id]!.eligible += 1
                groups[id]!.examined += 1
                groups[id]!.bytes += file.size
                groups[id]!.incomplete = groups[id]!.incomplete || area.incomplete
                let category = file.root.contains("/Developer/") ? "开发工具" :
                    (file.root.hasSuffix("/Logs") || file.root.hasSuffix("/CrashReporter") ? "日志" : "缓存")
                groupedCategories[category, default: [:]][id, default: AreaResult(id: id, path: "")].candidates.append(file)
                groupedCategories[category]![id]!.eligible += 1
                groupedCategories[category]![id]!.bytes += file.size
                groupedCategories[category]![id]!.incomplete = groupedCategories[category]![id]!.incomplete || area.incomplete
            }
        }
        let sorted = groups.values.map { group -> AreaResult in
            var row = group
            row.sourceRoots = Set(group.candidates.map(\.root)).sorted()
            row.sourceRootCount = row.sourceRoots.count
            return row
        }.sorted {
            $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes
        }
        var categories: [String: [AreaResult]] = [:]
        for (category, dictionary) in groupedCategories {
            var rows: [AreaResult] = []
            for group in dictionary.values {
                var row = group
                row.examined = row.eligible
                row.sourceRoots = Set(row.candidates.map(\.root)).sorted()
                row.sourceRootCount = row.sourceRoots.count
                rows.append(row)
            }
            rows.sort { lhs, rhs in
                if lhs.bytes == rhs.bytes { return lhs.id < rhs.id }
                return lhs.bytes > rhs.bytes
            }
            categories[category] = rows
        }
        return CandidateIndex(bulkPaths: bulk, contexts: contexts, groups: sorted, categoryGroups: categories,
                              filesByPath: snapshots, paths: Set(snapshots.keys))
    }
}
