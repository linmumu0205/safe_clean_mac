import SwiftUI
import AppKit

extension ScanModel {
    var activePaths: Set<String> { candidateIndex.paths }

    func title(for area: AreaResult) -> String {
        guard area.id.hasPrefix("application:") else { return DesktopStyle.name(area.id) }
        let identifier = String(area.id.dropFirst("application:".count))
        return area.candidates.first.flatMap { candidateIndex.contexts[$0.path]?.owner?.name }
            ?? catalog[identifier]?.name ?? (identifier == "unknown" ? "归属未确认" : identifier)
    }

    func refreshCandidates() {
        guard !previewOnly, !running, !planBusy else { return }
        planBusy = true
        Task {
            do {
                if !storageReady {
                    let report = try await Task.detached { try UpgradeCoordinator.application.prepare() }.value
                    storageReady = true
                    upgradeError = ""
                    upgradeStatus = report.resumed ? "已核验备份并完成中断升级" :
                        (report.backup == nil ? "数据兼容检查通过" : "数据兼容检查通过 · 升级前记录已备份")
                }
                try CompatibilityGuard.check(PlanStore.application.directory.deletingLastPathComponent())
                if !batchHistoryLoaded { try await loadBatchHistory() }
                await updateCandidates()
            } catch { failUpgrade(error.localizedDescription) }
            planBusy = false
        }
    }

    func failUpgrade(_ message: String) {
        storageReady = false
        upgradeError = message
        upgradeStatus = "数据兼容检查未通过"
        selectedPaths.removeAll()
    }

    func updateCandidates() async {
        let raw = rawResults
        let previousCatalog = catalog
        do {
            let (filtered, index, policy, apps, excluded) = try await Task.detached {
                let home = FileManager.default.homeDirectoryForCurrentUser
                let policy = try IgnoreStore.application.load()
                let excluded = try ScanPreferences(defaults: .standard).validatedExcludedAreas()
                var apps = previousCatalog.isEmpty ? ApplicationCatalog.discover() : previousCatalog
                for id in policy.applicationIDs where apps[id] == nil {
                    apps[id] = AppIdentity(id: id, name: id, appPath: nil)
                }
                let current = CandidatePolicy(ignores: policy, excludedAreas: excluded, home: home, catalog: apps)
                let filtered = current.filter(raw)
                return (filtered, CandidateIndex.build(results: filtered, home: home, catalog: apps), policy, apps, excluded)
            }.value
            results = filtered
            candidateIndex = index
            ignorePolicy = policy
            catalog = apps
            excludedAreas = excluded
            selectedPaths.formIntersection(activePaths)
            policyError = ""
        } catch {
            policyError = error.localizedDescription
            selectedPaths.removeAll()
        }
        policyRevision = UUID()
    }

    func changeIgnore(_ change: @escaping (inout IgnorePolicy) throws -> Void) {
        guard !running, !planBusy, !storageBlocked, policyError.isEmpty else { return }
        #if SAFE_CLEAN_UI_PREVIEW
        do {
            var updated = ignorePolicy
            try change(&updated)
            try updated.validate()
            ignorePolicy = updated
            let home = URL(fileURLWithPath: "/UI-Preview")
            results = CandidatePolicy(ignores: ignorePolicy, excludedAreas: excludedAreas, home: home, catalog: catalog).filter(rawResults)
            candidateIndex = CandidateIndex.build(results: results, home: home, catalog: catalog)
            selectedPaths.formIntersection(activePaths)
            policyRevision = UUID()
            planStatus = "验收夹具：仅更新内存，未写入配置或操作文件。"
        } catch { policyError = error.localizedDescription }
        return
        #else
        guard !previewOnly, !running, !planBusy, policyError.isEmpty else { return }
        planBusy = true
        Task {
            do {
                try await Task.detached { try IgnoreStore.application.update(change) }.value
                await updateCandidates()
                planStatus = "忽略规则已更新，受保护选择已清除。恢复忽略后，未保留的结果需重新扫描。"
            } catch { policyError = error.localizedDescription; selectedPaths.removeAll() }
            planBusy = false
        }
        #endif
    }

    func ignoreApplication(_ owner: AppIdentity) {
        changeIgnore { $0.applicationIDs.insert(owner.id) }
    }

    func ignoreParent(of file: FileSnapshot) {
        changeIgnore { try $0.addDirectory(URL(fileURLWithPath: file.path).deletingLastPathComponent(),
                                          root: URL(fileURLWithPath: file.root)) }
    }
}
