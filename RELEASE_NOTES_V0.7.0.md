# Safe Clean Mac 0.7.0 Preview 1（build 9）

适用于 Apple Silicon、macOS 13 或以上。此测试包使用 ad hoc 签名，未经 Developer ID 签名及 Apple 公证，不是稳定正式版。

## 浏览和操作

- **原生窗口**：候选文件、扫描范围、忽略列表、历史与恢复、已存扫描计划、扫描覆盖详情和批次明细使用系统标题栏。每个主窗口复用一个浏览窗口，支持调整大小、最小化和全屏。
- **返回原处**：最小化后点击主窗口侧栏的“返回…”继续浏览，保留查询、页码和勾选。关闭候选文件窗口仍保留全局清理选择，但重新扫描或载入计划会替换结果并清空选择。
- **减少列表干扰**：文件行改用信息按钮，宽窗口并排显示详情，窄窗口切换为详情视图。详情覆盖列表时暂停批选。底部分开显示匹配结果、页码和跨页选择。
- **快捷键**：`Command+F` 搜索，`Command+M` 最小化，`Control+Command+F` 切换全屏，`Command+W` 关闭。扫描范围、已存计划和历史支持 `Command+R`；历史刷新会清空恢复勾选和批次筛选。
- **分层退出**：`Esc` 优先处理编辑或审查；退出编辑后，先收起文件详情，再关闭浏览窗口。搜索和页码编辑时，`Command+A` 和 `Command+Z` 只处理文本。

## 清理与升级

清理和恢复仍需明确确认。选中不等于移动；“用途待核对”项会随选择进入待移入清单，可能含个人内容的分组默认保留。确认前请核对范围、路径和备份。移入废纸篓不代表立即释放空间。

**只想试用界面**：运行 `bash scripts/build-ui-preview.sh`，打开 `dist/Safe Clean UI Preview.app`。该版本仅使用合成数据，不接管真实记录。

**升级前**：先备份重要文件，结束旧版任务，退出全部旧版实例，保留操作记录和废纸篓。DMG 中的完整应用首次启动即可接管现有数据。读取代次仍为 3，数据库版本仍为 1；接管后最低写入构建号为 9，不支持退回 0.6.0 写入。详见[升级指南](https://github.com/linmumu0205/safe_clean_mac/blob/v0.7.0-preview.1/UPGRADE.md)。

## 安装包

[DMG](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.7.0-preview.1/SafeCleanMac-0.7.0-preview-arm64.dmg)（3,024,851 字节） · [校验文件](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.7.0-preview.1/SafeCleanMac-0.7.0-preview-arm64.dmg.sha256) · [仓库副本](https://github.com/linmumu0205/safe_clean_mac/tree/v0.7.0-preview.1/packages/v0.7.0)

SHA-256：`896df15911d7af25bfd1d7cb228d892ca68a9f9bc735304ebe5fe45b579a1e24`

将 DMG 和同名校验文件放在同一目录，在该目录执行：

```bash
shasum -a 256 -c SafeCleanMac-0.7.0-preview-arm64.dmg.sha256
```

显示 `OK` 后打开 DMG，将应用拖入“应用程序”，推出映像后再打开应用。若遇到系统拦截，请保留提示，不要关闭系统安全保护。

[桌面使用说明](https://github.com/linmumu0205/safe_clean_mac/blob/v0.7.0-preview.1/README_DESKTOP.md) · [本地验收及限制](https://github.com/linmumu0205/safe_clean_mac/blob/v0.7.0-preview.1/VALIDATION_V0.7.0.md)
