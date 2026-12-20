#if SAFE_CLEAN_UI_PREVIEW
import SwiftUI

struct V050DesignPreview: View {
    @State private var stage = "预检"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("状态", selection: $stage) {
                ForEach(["预检", "阻断", "恢复", "冲突"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented).frame(width: 360)
            Text("0.5.0 · 隔离设计预览").font(.title)
            Label(stage == "阻断" ? "规则变化，请返回更新" : stage == "冲突" ? "目标已占用，不能覆盖" :
                  stage == "恢复" ? "核对原位置与废纸篓来源" : "1 项可能包含个人内容，需逐项核对",
                  systemImage: "info.circle")
            List(0..<8, id: \.self) { i in
                HStack {
                    Text("/UI-Preview/Fixture/file-\(i)").font(.body)
                    Spacer()
                    Text(i == 0 ? "需额外关注" : "日志记录")
                }
            }
            Text("仅演示布局，不移动文件。实际交互见应用分组与历史。")
        }.padding(24).frame(minWidth: 1040, minHeight: 650)
    }
}
#endif
