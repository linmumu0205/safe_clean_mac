import SwiftUI
import AppKit

struct SelectedFilesView: View {
    @ObservedObject var model: ScanModel
    let files: [FileSnapshot]
    let revision: UUID
    @Environment(\.dismiss) private var dismiss

    private var valid: Bool {
        revision == model.policyRevision && !model.planBusy && !model.running &&
        !BatchWindowRegistry.shared.terminationPending &&
        !model.storageBlocked && model.policyError.isEmpty && files == model.selectedFiles
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("完整已选清单").font(.title2)
            Text("包含跨区域和被搜索条件隐藏的全部 \(files.count) 项；请关闭相关应用后再确认。")
            List(files, id: \.path) { file in
                HStack {
                    Text(file.path).font(.caption).textSelection(.enabled).help(file.path)
                    Spacer()
                    Text(DesktopStyle.bytes(file.size)).monospacedDigit()
                }
            }
            if !valid { Text("结果或选择已改变，请返回后重新查看清单。").foregroundStyle(.orange) }
            Text("移入废纸篓不立即释放空间。不永久删除；恢复不会覆盖原路径的新文件。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("返回检查") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("继续确认（\(files.count) 项）") { confirmMove() }.buttonStyle(.borderedProminent).disabled(!valid || files.isEmpty)
            }
        }.padding(24).frame(width: 820, height: 560)
    }

    private func confirmMove() {
        guard valid else { return }
        let alert = NSAlert()
        alert.messageText = "确认将完整清单中的全部 \(files.count) 项移入废纸篓？"
        alert.informativeText = "每个文件仍将核验身份、范围和忽略规则；本操作不会清空废纸篓。Return 返回检查，确认移动需要明确点击。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "返回检查").keyEquivalent = "\r"
        let move = alert.addButton(withTitle: "确认移入废纸篓")
        move.hasDestructiveAction = true
        move.keyEquivalent = ""
        guard alert.runCancellableModal() == .alertSecondButtonReturn, valid else { return }
        model.clean(files)
        dismiss()
    }
}
