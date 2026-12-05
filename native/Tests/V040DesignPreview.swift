#if SAFE_CLEAN_UI_PREVIEW
import SwiftUI

struct V040DesignPreview: View {
    @State private var page = "扫描"
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Label("0.4.0 布局预览 · 合成数据，不执行文件操作", systemImage: "testtube.2").font(.caption)
            Picker("阶段", selection: $page) {
                Text("扫描").tag("扫描"); Text("已选确认").tag("已选确认"); Text("批次执行").tag("批次执行")
            }.pickerStyle(.segmented).frame(width: 440)
            Text(page == "扫描" ? "空间扫描" : page == "已选确认" ? "完整已选清单" : "正在处理本批次").font(.largeTitle.weight(.semibold))
            if page == "扫描" {
                HStack { MetricView(label: "候选逻辑大小", value: "240 MB", symbol: "internaldrive"); MetricView(label: "候选文件", value: "12", symbol: "doc") }
                Label("完成 8 · 忽略 3 · 受限 1 · 未完成 2    查看详情", systemImage: "info.circle").padding(12).background(DesktopStyle.accent.opacity(0.08))
                Text("按应用／按区域      分类                                       搜索应用或区域").foregroundStyle(.secondary)
                Divider()
                Text("示例编辑器                                    180 MB · 8 项")
                Text("开发工具                                        60 MB · 4 项")
            } else if page == "已选确认" {
                Text("全部 12 项 · 240 MB · 当前筛选隐藏的 4 项也在清单中")
                Text("以下原始路径仅用于布局验收").foregroundStyle(.secondary)
                ForEach(0..<4) { index in Text("/UI-Preview/Library/Caches/Fixture/resource-\(index).data").font(.callout) }
                Label("移入废纸篓不立即释放空间，不自动恢复或永久删除。", systemImage: "info.circle")
            } else {
                Text("当前阶段：核验文件").font(.headline)
                ProgressView(value: 326, total: 1200)
                Text("已处理 326 / 1,200 项")
                Text("成功 320 · 跳过 4 · 失败 2 · 未处理 873 · 执行中 1 · 需核对 0")
                Text("/UI-Preview/Library/Caches/Fixture/current.data").font(.caption).foregroundStyle(.secondary)
                Text("停止只阻止后续文件，当前文件完成核对后收尾。").foregroundStyle(.secondary)
            }
            Spacer()
            Divider()
            HStack {
                Text(page == "扫描" ? "已选 12 项，共 240 MB，其中 4 项不在当前筛选中" : "仅供布局检查 · 未接入执行器").font(.callout)
                Spacer()
                Button(page == "扫描" ? "查看已选清单" : page == "已选确认" ? "确认移入废纸篓（12 项）" : "停止后续处理") {}
                    .disabled(true)
            }
        }.padding(28).frame(minWidth: 1000, minHeight: 620).tint(DesktopStyle.accent)
    }
}
#endif
