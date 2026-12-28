#if SAFE_CLEAN_UI_PREVIEW
import SwiftUI

@main
struct HistoryPreviewApp: App {
    @NSApplicationDelegateAdaptor(SafeCleanAppDelegate.self) private var delegate
    @StateObject private var model: ScanModel
    @State private var large = false
    @State private var screen = "applications"
    init() {
        let model = ScanModel()
        let fixtures: [(String, OperationState, Int64, String?)] = [
            ("Browser/Cache/streaming-buffer-2026-12-04.data", .trashed, 152_043_520, nil),
            ("Developer/Compiler/BuildCache-index.db", .restored, 32_768_000, nil),
            ("ApplicationWithAnExtremelyLongBundleIdentifier/Logs/session-report-with-a-long-name.log", .prepared, 8_192_000,
             "Interrupted operation requires manual inspection"),
            ("Browser/Cache/occupied.jpg", .trashed, 2048, nil),
            ("Browser/Cache/missing.jpg", .trashed, 2048, nil),
            ("Browser/Cache/permission.data", .trashed, 2048, nil),
            ("Archive/Cache/unavailable-resource.bin", .failed, 4096, "Permission denied")
        ]
        model.operations = fixtures.enumerated().map { index, fixture in
            let source = FileSnapshot(path: "/UI-Preview/Library/Caches/" + fixture.0,
                root: "/UI-Preview/Library/Caches", device: 0, inode: UInt64(index + 1), size: fixture.2,
                modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
            return FileOperation(id: UUID(), createdAt: Date().addingTimeInterval(-Double(index) * 3600),
                source: source, state: fixture.1, message: fixture.3)
        }
        for (op, status) in zip(model.operations, [RestoreEligibility.ready, .restored, .uncertain, .occupied, .missing, .denied, .untouched]) {
            model.eligibility[op.id] = status
        }
        let home = URL(fileURLWithPath: "/UI-Preview")
        model.excludedAreas = []
        model.catalog = ["com.fixture.editor": AppIdentity(id: "com.fixture.editor", name: "示例编辑器 · 很长的应用名称用于布局验收", appPath: nil)]
        let groups: [(String, [String])] = [
            ("Library/Caches", ["com.fixture.editor/Cache/recording.mp4.tmp", "unknown/content.data"]),
            ("Library/Logs", ["com.fixture.editor/logs/report.log"]),
            ("Library/Developer/Xcode/DerivedData", ["Fixture/build.data"])
        ]
        var previewResults: [AreaResult] = []
        for (root, names) in groups {
            var row = AreaResult(id: root, path: home.appendingPathComponent(root).path)
            row.candidates = names.enumerated().map { index, name in
                FileSnapshot(path: home.appendingPathComponent(root + "/" + name).path,
                    root: row.path, device: 0, inode: UInt64(index), size: 42_000_000,
                    modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
            }
            if root == "Library/Caches" {
                for i in 0..<5123 {
                    let directory = ["Cache", "Temp", "WebKit", "Emoticons"][i % 4]
                    let file = FileSnapshot(path: row.path + "/com.fixture.editor/\(directory)/pagination-resource-\(i).data", root: row.path,
                        device: 0, inode: UInt64(i + 100), size: Int64(100_000 + i),
                        modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
                    row.candidates.append(file)
                }
            }
            row.eligible = row.candidates.count; row.examined = row.candidates.count
            row.bytes = row.candidates.reduce(0) { $0 + $1.size }
            row.incomplete = root == "Library/Logs"
            previewResults.append(row)
        }
        model.results = previewResults
        model.availableAreas = previewResults.map { ScanArea(id: $0.id, url: URL(fileURLWithPath: $0.path)) }
        model.savedPlans = [30, 60, 90].map { days in
            PlanSummary(schemaVersion: 1, id: UUID(), createdAt: Date().addingTimeInterval(Double(-days * 3600)),
                        days: days, partial: days == 60)
        }
        model.rawResults = model.results
        model.coverage = model.results.map {
            CoverageEntry(id: $0.id, path: $0.path, status: $0.incomplete ? .partial : .completed,
                          reason: $0.incomplete ? "合成的枚举受限夹具，未扫描部分大小未知" : "")
        } + [CoverageEntry(id: "container-discovery", path: "/UI-Preview/Library/Containers",
                          status: .discoveryFailed, reason: "合成的权限不足夹具，未发现区域数量未知", discovery: true)]
        model.candidateIndex = CandidateIndex.build(results: model.results, home: home, catalog: model.catalog)
        model.current = "只读合成夹具 · 不操作真实文件"
        model.upgradeStatus = "验收夹具 · 数据兼容检查通过"
        _model = StateObject(wrappedValue: model)
    }
    var body: some Scene {
        WindowGroup("Safe Clean UI Preview") {
            VStack(spacing: 0) {
                HStack {
                    Label("只读界面验收", systemImage: "testtube.2")
                    Spacer()
                    Picker("页面", selection: $screen) {
                        Text("批次").tag("batch")
                        Text("应用分组").tag("applications")
                        Text("配置错误").tag("error")
                        Text("升级阻断").tag("upgrade")
                        Text("历史").tag("history")
                        Text("全部完成").tag("success")
                        Text("部分完成").tag("partial")
                    }.pickerStyle(.segmented).frame(width: 580)
                    Toggle("大字", isOn: $large).toggleStyle(.switch).controlSize(.small)
                    AppearancePicker()
                }.padding(.horizontal, 24).padding(.vertical, 12)
                Divider()
                if screen == "batch" {
                    BatchFixturePreview()
                } else if screen == "applications" || screen == "error" || screen == "upgrade" {
                    MainView(model: model)
                } else if screen == "history" {
                    OperationHistoryView(model: model).environment(\.closeWorkspace, { screen = "applications" })
                } else {
                    ActionReportView(report: ActionReport(moved: ["/UI-Preview/completed.data"],
                        failures: screen == "success" ? [] : [
                            ActionFailure(path: "/UI-Preview/Library/Caches/updated-resource.data",
                                          reason: PlanError.changedFile.errorDescription ?? "Changed"),
                            ActionFailure(path: "/UI-Preview/Library/Caches/restricted/cache.db",
                                          reason: "没有访问权限，文件未完成处理。")
                        ]), onDone: { screen = "applications" })
                }
            }.font(large ? .system(size: 17) : .body)
                .onChange(of: screen) { value in
                    model.policyError = value == "error" ? IgnoreError.corrupt.localizedDescription : ""
                    model.upgradeError = value == "upgrade" ? UpgradeError.incompatible.localizedDescription : ""
                }
        }
        Settings { ReviewSettingsView() }
    }
}
#endif
