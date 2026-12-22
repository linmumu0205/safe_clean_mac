# Safe Clean Mac 0.6.0（build 8）本地验收

2026-12-22，Apple Silicon，macOS 15.5，Apple Swift 6.1.2。
本页记录 `v0.6.0-preview.1` 的本地验收，独立于远程 CI 和 GitHub 发布状态。仅使用合成数据和专门创建的可丢弃夹具，
未扫描、清理真实用户数据，也未安装或替换 Applications 中的应用。

## 自动化检查

- `bash scripts/test-native.sh`：通过。覆盖选择范围、分组授权、未知用途默认纳入、
  个人内容默认排除、规则过期、文件替换、日志权限、未决冲突、停止、中断与恢复。
  集成测试在独立模拟废纸篓中移动两项并逐字节验证恢复；未授权的模拟图片和无关文件保持不变。
- 从历史源码编译 0.2、0.3、0.4.1 及 0.5.0 写入器。0.5.0 基线为 `8e95335`，
  已验证正常接管、备份后／数据库迁移后／标记提交前三处中断、历史恢复、降级拒绝、
  build 7 已接管的空操作库丢失时阻断。不是对已安装的应用进行覆盖升级。
- `bash scripts/test-model.sh`：通过。含同名不同父目录、整页 50 个用途待核对文件、
  搜索与页码、范围选择与撤销、旧查询与策略失效、单独纳入个人内容分组、快速切换授权、
  过期预检、取消与模拟阻断、仅个人内容的空执行清单，以及多窗口退出保护。
- `dist/ModelTests --query-perf`：内存合成数据，3 次各连续提交 20 条搜索，每轮仅执行最后一条。
  包含 200 ms 防抖，末次输入至结果中位数约 231 ms（1 万项）、351 ms（10 万项）。
  这不是磁盘扫描速度、完整界面帧率或全选预检耗时。
- `git diff --check`、构建与测试脚本语法、Info.plist、版本号与运行时一致性检查通过。

## 原生隔离窗口

通过 `bash scripts/build-ui-preview.sh` 构建，使用独立 Bundle ID 和只读模拟数据。
通过原生窗口操作和辅助功能树检查：

- 第一页混合 50 项可全选；Command+A 选中 5,125 项，Command+Z 回到 50 项。
  系统、浅色和深色切换不改变选择，按文件及按目录均可使用。
- 选中 50 项时默认将移入 49 项、保留 1 项；本次纳入后变为 50 项，返回重开后恢复默认保留。
  模拟阻断时不允许执行。预览构建始终禁用真实移入。
- 修正 Shift 修饰键取值后，首行至第五行连选得到 5 项并显示半选。
  第二页 50 项均为用途待核对，全选后全局 55 项；取消本页后全局仍为 5 项。
  分组明细列出原始路径。审查页 Return 与 Escape 均返回修改。
- 窗口测试使用过模拟预检，不能替代生产系统权限、真实文件占用和实际移入的验证。
  未做 VoiceOver 语音、各系统版本或所有窗口尺寸的完整验收。

## 安装包

- `bash scripts/build-macos.sh --preview`：生成 `dist/SafeCleanMac-0.6.0-preview-arm64.dmg`（2,913,268 字节）。
- SHA-256：`b875bf38493338ab0132f1c38cf05fbaa09cbde7c939b0379d675178ad5f68cd`。
- `(cd dist && shasum -a 256 -c SafeCleanMac-0.6.0-preview-arm64.dmg.sha256)`：通过。
- `xcrun swift -module-cache-path dist/module-cache scripts/verify-icons.swift "$PWD"`：10 种图标规格通过。
- `SAFE_CLEAN_EXPECTED_VERSION=0.6.0 SAFE_CLEAN_EXPECTED_BUILD=8 bash scripts/verify-dmg.sh dist/SafeCleanMac-0.6.0-preview-arm64.dmg dist/validation-v060/install`：
  只读挂载，版本、应用签名完整性、Applications 快捷方式、独立副本和差异检查通过，已卸载。
  复测时请使用新的空目录，脚本不会覆盖已有副本。

未验证：Developer ID 签名与 Apple 公证、Intel、旧系统和干净机器安装、物理断电、
全部外部并发文件变化。本轮本地验收没有操作真实系统废纸篓。
文件用途仅由路径和规则推断，不能保证都能恢复或重建。
