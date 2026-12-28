# 0.7.0（build 9）本地验收

2026-12-27 至 2026-12-28，Apple Silicon，macOS 15.5（24F74）。本次验证了本地构建、隔离交互、旧版数据夹具升级、只读挂载与副本完整性。未安装到 Applications，未启动会接管用户数据的完整应用。本文只记录本地验收，发布状态以 [GitHub Releases](https://github.com/linmumu0205/safe_clean_mac/releases) 为准。

## 问题与修复

[原生窗口前测](VALIDATION_WINDOW_INTERACTIONS.md) 记录了非编辑态 Esc 失效、关闭和最小化偶发不可用、全屏快捷键无响应等问题。复测时单独最小化再恢复也能触发菜单变灰。临时诊断观察到：事件指向可见的浏览窗口，但应用处于非激活状态，系统没有键盘焦点窗口。该现象不能证明所有失焦都由应用或测试端单独造成。

- 用 `NSWindowController` 持有当前浏览窗口。侧栏返回时先请求正常激活，等系统完成取消最小化后再设置焦点。关闭和最小化时仅在没有其他窗口接管输入的情况下回到所属主窗口。
- 键盘命令限定在收到该事件的可见、当前键盘焦点窗口。区分文本编辑、输入法组词、普通浏览、全屏过渡和确认面板；长按不重复执行本地命令。关闭经过 `performClose`，不绕过文件操作保护。
- 恢复警告和停止提示默认选择不改变文件的响应。真实清理仍需显式选择、预检、最终确认和执行时复核。临时诊断已移除。

## 窗口交互

使用独立标识的 `SAFE_CLEAN_UI_PREVIEW` 合成数据预览，操作原生窗口并读取菜单、焦点、选择数量和画面尺寸。以下是最终预览的复测结果，不是对发行包的真实文件操作。

| 场景 | 实测结果 |
| --- | --- |
| 候选文件信息与 Esc | 第一次收起详情，第二次关闭浏览窗口，主窗口仍为 50 项 |
| 七个浏览页面 | 各页 Command+F 可聚焦搜索；退出编辑后 Esc 可回主窗口 |
| 清理审查返回 | 嵌套明细 Esc 回审查，Return 返回修改；File > Close 可用，Command+W 关闭后仍为 50 项 |
| 最小化恢复 | 全屏往返后 Command+M、侧栏返回、Command+W 通过；重新打开再连续两轮，Close 均可用。另在第二页恢复后仍为第 51–100 项，已选 51 项 |
| 列表与编辑器 | Command+A / Z：50 → 5,125 → 50。搜索词 Emoticons → WebKit → 撤销恢复，清理选择不变。页码输入 2 后 Esc 还原 1，重新输入 2 回车跳页 |
| Shift 连选与撤销 | 第二页第 1 行至第 4 行，全局 51 → 54 → 51 |
| 取消预检 | 重新预检时 Command+Shift+. 显示“已取消预检，未移动文件” |
| 模拟刷新 | 扫描范围、已存计划和历史页 Command+R 计数分别 1 → 2、3 → 4、5 → 6；未读取本机记录 |
| 恢复核对 | 警告 Return 和 Esc 均返回核对，核对页 Esc 保留历史内的 1 项恢复选择 |
| 执行与退出 | 模拟执行中 Command+W、模拟恢复中 Command+Q 均弹停止保护；分别按 Return、Esc 后维持原模拟任务 |
| 其他 | 模拟结果页 Return 返回应用分组；Command+, 打开设置、Command+W 关闭。空闲退出后核对所有专用预览实例已停止 |

使用 **Control+Command+F** 进入并退出全屏，进入后核对 View 菜单显示 Exit Full Screen。尺寸为截图像素，非布局点数。系统绿色按钮和独立缩放的前测结果另见上方前测记录，未把缩放计为全屏。

| 窗口 | 切换前 | 全屏 | 退出后 |
| --- | --- | --- | --- |
| 主窗口（含预览工具栏） | 1920 × 1540 | 2940 × 1840 | 1920 × 1540 |
| 候选文件 | 1960 × 1396 | 2940 × 1840 | 1960 × 1396 |
| 扫描范围、忽略列表、已存扫描计划、扫描覆盖详情 | 1600 × 1176 | 2940 × 1840 | 1600 × 1176 |
| 历史与恢复、批次明细 | 1840 × 1276 | 2940 × 1840 | 1840 × 1276 |

## 自动化与升级

在具备完整 Git 历史和 Apple Command Line Tools 的项目根目录运行。窗口测试需要图形会话；文件相关测试只使用专门创建的临时夹具。

| 命令 | 本地结果 |
| --- | --- |
| `bash scripts/test-native.sh` | 14 组 PASS：扫描与范围、风险、预检、移动与恢复、持久化、并发、异常中断、升级及身份检查 |
| `bash scripts/test-model.sh` | 6 组 PASS：跨页选择、撤销、旧查询拒绝、取消、策略变化、退出等待等 |
| `bash scripts/test-model.sh --windows` | 6 组 PASS：按键与输入法分流、忽略后台及重复事件、原生标题栏、两轮最小化恢复、审查保护、关闭保留选择 |
| `bash scripts/build-ui-preview.sh` | 独立预览构建及签名检查通过；检查了浅色、深色紧凑候选列表和历史窗口的合成截图 |

0.6.0 夹具写入器从提交 `4e1b0be` 编译。验证正常接管、备份后、数据库登记后、提交兼容标记前三个中断点及重试，检查旧计划、忽略、偏好、历史、恢复内容和降级阻断。读取代次 3、SQLite 版本 1，最低写入 build 更新为 9。保留早期版本兼容回归。

## 安装包核验

```bash
bash scripts/build-macos.sh --preview
xcrun swift -module-cache-path dist/module-cache scripts/verify-icons.swift "$PWD"
SAFE_CLEAN_EXPECTED_VERSION=0.7.0 SAFE_CLEAN_EXPECTED_BUILD=9 \
  bash scripts/verify-dmg.sh dist/SafeCleanMac-0.7.0-preview-arm64.dmg "$(mktemp -d "$PWD/dist/check-070.XXXXXX")"
(cd dist && shasum -a 256 -c SafeCleanMac-0.7.0-preview-arm64.dmg.sha256)
(cd packages/v0.7.0 && shasum -a 256 -c SafeCleanMac-0.7.0-preview-arm64.dmg.sha256)
```

- [DMG](packages/v0.7.0/SafeCleanMac-0.7.0-preview-arm64.dmg) 与 [SHA-256 文件](packages/v0.7.0/SafeCleanMac-0.7.0-preview-arm64.dmg.sha256)：3,024,851 字节的映像，SHA-256 为 `896df15911d7af25bfd1d7cb228d892ca68a9f9bc735304ebe5fe45b579a1e24`。项目副本与本次构建逐字节相同。
- 映像校验、只读挂载、Applications 快捷方式、plist、10 种图标规格、应用签名完整性均通过。挂载内容与独立复制的应用及构建目录应用一致，映像已卸载。
- 版本 0.7.0、构建 9、架构 arm64，Mach-O 最低系统版本 13.0，Bundle ID 为 `com.linmumu0205.safecleanmac`。签名为 ad hoc。

## 未覆盖范围

未测试真实用户数据迁移、真实已安装应用覆盖、网络下载后的 Gatekeeper、其他 macOS 版本、Intel、物理 Fn+F、多显示器或全部输入法。测试不等于开发者签名、公证、远程 CI 或公开发布。首次使用完整版请先阅读[升级说明](UPGRADE.md)，备份重要文件，并从小批量开始。
