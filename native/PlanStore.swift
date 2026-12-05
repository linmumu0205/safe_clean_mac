import Foundation
import Darwin

struct CleaningPlan: Codable, Identifiable, Sendable {
    let schemaVersion: Int
    let id: UUID
    let createdAt: Date
    let days: Int
    let partial: Bool
    let files: [FileSnapshot]
    let coverage: [CoverageEntry]?

    init(days: Int, results: [AreaResult], interrupted: Bool = false, coverage: [CoverageEntry]? = nil) {
        schemaVersion = 1
        id = UUID()
        createdAt = Date()
        self.days = days
        partial = interrupted || results.contains { $0.incomplete } || (coverage?.contains {
            [.pending, .scanning, .denied, .redirected, .discoveryFailed, .partial, .cancelled, .unknown].contains($0.status)
        } ?? false)
        files = results.flatMap { $0.candidates }
        self.coverage = coverage
    }

    func verify() -> PlanVerification {
        var valid = 0
        var rejected: [String] = []
        for file in files {
            do { try file.revalidate(); valid += 1 }
            catch { rejected.append(file.path) }
        }
        return PlanVerification(valid: valid, rejected: rejected)
    }

    func review(allowedAreas: [ScanArea], permits: (FileSnapshot) -> Bool = { _ in true }) -> PlanReview {
        var byRoot: [String: ScanArea] = [:]
        for area in allowedAreas { byRoot[area.url.standardizedFileURL.path] = area }
        var groups: [String: [FileSnapshot]] = [:]
        var skipped = 0
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400).timeIntervalSince1970
        for file in files {
            let modified = Double(file.modifiedSeconds) + Double(file.modifiedNanos) / 1_000_000_000
            guard let area = byRoot[file.root], permits(file), modified < cutoff, (try? file.revalidate()) != nil else {
                skipped += 1
                continue
            }
            groups[area.id, default: []].append(file)
        }
        let results = allowedAreas.compactMap { area -> AreaResult? in
            guard let files = groups[area.id] else { return nil }
            var result = AreaResult(id: area.id, path: area.url.path)
            result.examined = files.count
            result.eligible = files.count
            result.bytes = files.reduce(0) { $0 + $1.size }
            result.incomplete = partial
            result.candidates = files
            return result
        }
        return PlanReview(areas: results.sorted { $0.bytes > $1.bytes }, skipped: skipped)
    }
}

struct PlanReview: Sendable {
    let areas: [AreaResult]
    let skipped: Int
}

struct PlanSummary: Decodable, Identifiable, Sendable {
    let schemaVersion: Int
    let id: UUID
    let createdAt: Date
    let days: Int
    let partial: Bool
}

struct PlanVerification: Sendable {
    let valid: Int
    let rejected: [String]
}

struct PlanStore: Sendable {
    let directory: URL

    static var application: PlanStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return PlanStore(directory: base.appendingPathComponent("Safe Clean Mac/Plans"))
    }

    func save(_ plan: CleaningPlan) throws -> URL {
        let base = directory.deletingLastPathComponent()
        try CompatibilityGuard.check(base)
        let lease = try OperationLease(directory: base.appendingPathComponent("Operations"))
        defer { withExtendedLifetime(lease) {} }
        try CompatibilityGuard.check(base)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path
        else { throw PlanError.redirectedPath }
        let destination = directory.appendingPathComponent(plan.id.uuidString + ".json")
        let data = try JSONEncoder().encode(plan)
        let staging = directory.appendingPathComponent("." + UUID().uuidString + ".pending")
        defer { try? fm.removeItem(at: staging) }
        try data.write(to: staging, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
        // A same-directory hard link publishes complete bytes and fails if the ID exists.
        guard link(staging.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return destination
    }

    func load(id: UUID) throws -> CleaningPlan {
        try CompatibilityGuard.check(directory.deletingLastPathComponent())
        let source = directory.appendingPathComponent(id.uuidString + ".json")
        guard source.standardizedFileURL.path == source.resolvingSymlinksInPath().path
        else { throw PlanError.redirectedPath }
        let plan = try JSONDecoder().decode(CleaningPlan.self, from: Data(contentsOf: source))
        guard plan.schemaVersion == 1, plan.id == id, plan.days >= 30,
              Set(plan.files.map { $0.path }).count == plan.files.count
        else { throw CocoaError(.fileReadCorruptFile) }
        return plan
    }

    func recent() throws -> [CleaningPlan] {
        try CompatibilityGuard.check(directory.deletingLastPathComponent())
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { url in
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent)
                else { throw CocoaError(.fileReadCorruptFile) }
                return try load(id: id)
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func summaries() throws -> [PlanSummary] {
        try CompatibilityGuard.check(directory.deletingLastPathComponent())
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { url in
                guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw PlanError.redirectedPath }
                let summary = try JSONDecoder().decode(PlanSummary.self, from: Data(contentsOf: url, options: .mappedIfSafe))
                guard summary.schemaVersion == 1, summary.days >= 30,
                      UUID(uuidString: url.deletingPathExtension().lastPathComponent) == summary.id
                else { throw CocoaError(.fileReadCorruptFile) }
                return summary
            }.sorted { $0.createdAt > $1.createdAt }
    }
}
