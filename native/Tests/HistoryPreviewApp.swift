#if SAFE_CLEAN_UI_PREVIEW
import SwiftUI

@main
struct HistoryPreviewApp: App {
    @StateObject private var model: ScanModel
    @State private var lightMode = false
    @State private var screen = "history"
    init() {
        let model = ScanModel()
        let fixtures: [(String, OperationState, Int64, String?)] = [
            ("Browser/Cache/streaming-buffer-2026-12-04.data", .trashed, 152_043_520, nil),
            ("Developer/Compiler/BuildCache-index.db", .restored, 32_768_000, nil),
            ("ApplicationWithAnExtremelyLongBundleIdentifier/Logs/session-report-with-a-long-name.log", .prepared, 8_192_000,
             "Interrupted operation requires manual inspection"),
            ("Archive/Cache/unavailable-resource.bin", .failed, 4096, "Permission denied")
        ]
        model.operations = fixtures.enumerated().map { index, fixture in
            let source = FileSnapshot(path: "/UI-Preview/Library/Caches/" + fixture.0,
                root: "/UI-Preview/Library/Caches", device: 0, inode: UInt64(index + 1), size: fixture.2,
                modifiedSeconds: 0, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
            return FileOperation(id: UUID(), createdAt: Date().addingTimeInterval(-Double(index) * 3600),
                source: source, state: fixture.1, message: fixture.3)
        }
        _model = StateObject(wrappedValue: model)
    }
    var body: some Scene {
        WindowGroup("History UI Preview") {
            VStack(spacing: 0) {
                HStack {
                    Label("只读界面验收", systemImage: "testtube.2")
                    Spacer()
                    Picker("页面", selection: $screen) {
                        Text("历史").tag("history")
                        Text("全部完成").tag("success")
                        Text("部分完成").tag("partial")
                    }.pickerStyle(.segmented).frame(width: 270)
                    Toggle("浅色外观", isOn: $lightMode).toggleStyle(.switch).controlSize(.small)
                }.padding(.horizontal, 24).padding(.vertical, 12)
                Divider()
                if screen == "history" {
                    OperationHistoryView(model: model)
                } else {
                    ActionReportView(report: ActionReport(moved: ["/UI-Preview/completed.data"],
                        failures: screen == "success" ? [] : [
                            ActionFailure(path: "/UI-Preview/Library/Caches/updated-resource.data",
                                          reason: PlanError.changedFile.errorDescription ?? "Changed"),
                            ActionFailure(path: "/UI-Preview/Library/Caches/restricted/cache.db",
                                          reason: "没有访问权限，文件未完成处理。")
                        ]))
                }
            }.preferredColorScheme(lightMode ? .light : .dark)
        }
    }
}
#endif
