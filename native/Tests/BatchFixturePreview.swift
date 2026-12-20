#if SAFE_CLEAN_UI_PREVIEW
import SwiftUI

struct BatchFixturePreview: View {
    @StateObject private var model = ScanModel()
    @State private var scenario = "全部成功"
    private let scenarios = ["全部成功", "部分失败", "全部跳过", "已停止", "中断需核对", "准备失败", "执行中", "恢复中"]
    var body: some View {
        VStack {
            Picker("批次夹具", selection: $scenario) {
                ForEach(scenarios, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented).padding()
            MainView(model: model)
        }.onAppear { configure() }.onChange(of: scenario) { _ in configure() }
    }
    private func configure() {
        model.batchError = ""
        model.restoringBatch = scenario == "恢复中"
        model.batchActive = scenario == "执行中" || model.restoringBatch
        model.planBusy = model.batchActive
        model.batchStopping = false
        model.batchProgress = nil
        model.batchReport = nil
        if scenario == "准备失败" {
            model.batchError = "批次准备失败，未开始文件移动：合成的磁盘空间不足夹具"
            return
        }
        let states: [BatchItemState]
        let state: BatchState
        switch scenario {
        case "全部成功": states = [.moved, .moved, .moved, .moved]; state = .completed
        case "部分失败": states = [.moved, .skipped, .failed, .moved]; state = .partial
        case "全部跳过": states = [.skipped, .skipped, .skipped, .skipped]; state = .partial
        case "已停止": states = [.moved, .pending, .pending, .pending]; state = .stopped
        case "中断需核对": states = [.moved, .attention, .pending, .pending]; state = .interrupted
        default: states = [.moved, .inFlight, .pending, .pending]; state = .running
        }
        let files = states.indices.map { i in
            let source = FileSnapshot(path: "/UI-Preview/Library/Caches/示例编辑器/长路径目录/\(String(repeating: "resource-", count: 12))\(i).data",
                root: "/UI-Preview/Library/Caches", device: 0, inode: UInt64(i), size: 42_000_000,
                modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
            return BatchFile(id: UUID(), source: source, trash: model.restoringBatch ? source : nil)
        }
        let manifest = BatchManifest(formatVersion: model.restoringBatch ? 2 : 1, id: UUID(), createdAt: Date(), files: files)
        var counts = BatchCounts()
        let outcomes = states.enumerated().map { index, state in
            counts.add(state)
            return BatchOutcome(id: files[index].id, state: state, reason: state == .failed ? "合成的权限不足夹具" : "")
        }
        model.batchReport = BatchReport(manifest: manifest, header: BatchHeader(id: manifest.id, state: state), outcomes: outcomes, counts: counts)
        model.batchProgress = BatchProgress(id: manifest.id, counts: counts,
            stage: model.batchActive ? .validating : .finished, path: model.batchActive ? files[1].source.path : "")
        model.upgradeStatus = "只读合成夹具，不执行文件移动"
    }
}
#endif
