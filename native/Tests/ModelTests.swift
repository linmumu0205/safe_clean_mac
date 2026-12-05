import Foundation

@main
struct ModelTests {
    @MainActor static func main() {
        let model = ScanModel()
        precondition(model.previewOnly, "Model tests must not enable real file operations")
        let home = URL(fileURLWithPath: "/UI-Preview")
        let owner = AppIdentity(id: "com.fixture.editor", name: "Fixture", appPath: nil)
        model.catalog = [owner.id: owner]
        model.excludedAreas = []
        var area = AreaResult(id: "Library/Caches", path: "/UI-Preview/Library/Caches")
        area.candidates = ["com.fixture.editor/cache/a", "unknown/b"].map {
            FileSnapshot(path: area.path + "/" + $0, root: area.path, device: 0, inode: 0, size: 10,
                         modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
        }
        area.eligible = 2; area.bytes = 20
        model.rawResults = [area]; model.results = [area]
        model.candidateIndex = CandidateIndex.build(results: [area], home: home, catalog: model.catalog)
        model.selectedPaths = Set(area.candidates.map(\.path))
        model.ignoreApplication(owner)
        precondition(model.results[0].eligible == 1 && model.selectedPaths == [area.candidates[1].path])
        precondition(model.candidateIndex.groups.count == 1 && model.bytes == 10)
        let previousGroup = CandidateIndex.build(results: [area], home: home, catalog: model.catalog).groups.first { $0.id == "application:" + owner.id }!
        precondition(model.title(for: previousGroup) == owner.name, "An ignored group keeps its known title")
        model.changeIgnore { $0.applicationIDs.remove(owner.id) }
        precondition(model.bytes == 20 && model.selectedPaths == [area.candidates[1].path], "Unignore must not select files")
        model.policyError = IgnoreError.corrupt.localizedDescription
        model.ignoreApplication(owner)
        precondition(model.ignorePolicy.applicationIDs.isEmpty, "Error state prevents policy changes")
        model.clean(area.candidates)
        precondition(!model.planBusy && model.actionReport == nil, "Preview never runs file operations")
        model.policyError = ""
        model.selectedPaths = Set(area.candidates.map(\.path))
        model.failUpgrade(UpgradeError.incompatible.localizedDescription)
        precondition(model.storageBlocked && model.selectedPaths.isEmpty)
        model.ignoreApplication(owner)
        precondition(model.ignorePolicy.applicationIDs.isEmpty, "Upgrade failure prevents config mutations")
        model.clean(area.candidates)
        precondition(!model.planBusy && model.actionReport == nil)
        print("PASS: isolated model selection pruning, count updates, unignore, corruption guard and no mutation")
    }
}
