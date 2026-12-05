# Safe Clean Mac

<img src="native/Assets/AppIcon-deep-sea.png" width="128" alt="Safe Clean Mac 图标">

一个以谨慎、透明、可复核为原则的 macOS 本地清理工具。
当前主要使用方式是原生 SwiftUI 桌面应用：扫描已知缓存与日志区域，查看明细，
手动勾选后移入系统废纸篓，并通过操作历史逐项恢复。

> **当前源码为 0.3.0 桌面测试版，不是稳定正式版。**
> 支持 Apple Silicon，要求 macOS 13 或以上。不需要 Python 或 Web 服务。
> 安装包使用 ad hoc 签名，尚未获得 Developer ID 签名与 Apple 公证。
> 不承诺绝对不会误删；缓存目录和年龄阈值不能证明文件一定可以清理。

当前预发布版本为 **0.3.0（build 4）**，已加入启动数据兼容检查与迁移前备份。
从旧版升级请先阅读 [升级与降级限制](UPGRADE.md)，退出全部旧版后再替换应用。
已发布的旧二进制不认识新版兼容标记，暂不支持降级后继续清理。

## 下载与安装

前往 [0.3.0 预发布页面](https://github.com/linmumu0205/safe_clean_mac/releases/tag/v0.3.0-preview.1)，
下载 Apple Silicon 测试包：

- `SafeCleanMac-0.3.0-preview-arm64.dmg`
- 对应的 `.dmg.sha256` 校验文件（建议核对）

1. 打开 DMG，将 `Safe Clean Mac.app` 拖入 `Applications`。
2. 推出磁盘映像，从“应用程序”打开 Safe Clean Mac。
3. 桌面版无需启动终端服务，也不需要 `sudo`。

网络下载的未公证应用可能被 Gatekeeper 拦截。本机签名完整性检查通过不等于
通过 Apple 安全审核。请保留拦截信息，不要关闭 Gatekeeper 或批量移除隔离属性。
如不接受测试包的分发限制，可先审查源码，再按下方说明本机构建。

0.2.0 旧发布资产保留供核对；其二进制不认识新的兼容标记，不要降级后继续清理。

在终端进入下载目录检查文件完整性：

```bash
shasum -a 256 -c SafeCleanMac-0.3.0-preview-arm64.dmg.sha256
```

显示 `OK` 表示与发布摘要一致，不代表软件已经过 Apple 公证。

## 使用方式

1. **核对范围**：打开“扫描范围”，按分类或名称检查区域，排除不想处理的项目。
   设置会保留，旧扫描结果也不能绕过当前排除设置执行清理。
2. **开始扫描**：选择 30、60 或 90 天阈值，点击“开始扫描”。扫描只读取文件信息。
3. **观察进度**：扫描在后台工作队列进行；点击“停止”可查看部分结果。
   访问失败或中断会标记为不完整，不能将其理解为完整磁盘统计。
4. **审查文件**：通过分类、搜索和排序定位区域，点击区域查看明细。
   文件默认不勾选；核对路径、用途、数量和大小，再分批选择。
5. **确认清理**：先关闭相关应用，首次只选择少量确认可清理的缓存。
   确认“移入废纸篓”后，结果页会显示成功项和逐项失败原因，并更新候选统计。
6. **必要时恢复**：在“操作历史”筛选可恢复项目并逐个恢复。
   原路径已有文件或校验不一致时会拒绝恢复，不覆盖已有内容。

### 0.3.0 新增：应用归属、说明和忽略

- 在“按应用 / 按区域”间切换，同一应用跨区域聚合，保留原路径和选择状态。
- 未识别内容进入“归属未确认”，不推断为无用残留；应用图标采用统一回退图标。
- 点击文件旁“说明与操作”，核对归属依据、置信度、候选规则和处理影响。
- 点击“以后忽略此应用”或“忽略所在子目录”，立即限制当前选择和旧计划。
- 在侧栏“忽略列表”查看、搜索和移除规则。恢复忽略不会自动选中文件，
  尚未保留的候选需重新扫描。
- 配置读取失败会阻止清理，不会静默清空忽略设置；历史恢复不受忽略规则阻断。

### 保存与继续扫描计划

- “保存扫描计划”仅保存路径和元数据，不执行清理。
- 在侧栏“浏览已存计划”选择记录，点击“核验并载入”。
- 应用按当前范围、年龄和文件身份重新核验，变化或不符合条件的文件会跳过。
- 载入后仍需手动选择并确认，保存计划不等于授权自动清理。

### 退出与数据位置

使用菜单“退出”或 `Command+Q` 关闭应用，没有需要另行停止的常驻 Web 服务。
记录仅保存在本机：

```text
~/Library/Application Support/Safe Clean Mac/
├── Plans/        扫描计划（包含本地路径和元数据）
└── Operations/   操作记录与恢复核对数据库
```

0.3.0 另使用同目录的 `IgnoreRules.json` 保存应用和子目录忽略配置。
原有区域排除仍保存在应用偏好中，升级不会主动清空。
build 4 另使用 `Compatibility.json`、`UpgradePending.json` 和 `Backups/` 管理接管状态。
备份只有配置和操作记录，不包含被清理文件；不能通过覆盖旧记录替代文件恢复。

不要将个人记录提交到公开仓库。仍需恢复文件时，请保留操作记录和废纸篓内容。
卸载应用不会自动清空废纸篓或删除这些记录。

## 扫描范围与安全边界

自动发现当前用户下存在的已知区域，不扫描整块磁盘：

| 区域 | 用途 |
| --- | --- |
| `~/Library/Caches` | 用户应用缓存 |
| `~/Library/Logs` | 用户日志 |
| `~/Library/Application Support/CrashReporter` | 崩溃报告 |
| `~/Library/Developer/Xcode/DerivedData` | Xcode 构建派生数据 |
| `~/Library/Developer/CoreSimulator/Caches` | 模拟器缓存 |
| `~/Library/Containers/*/Data/Library/Caches` | 已发现的应用容器缓存 |

- 不以桌面、文稿、下载、照片图库等个人目录为清理目标。
- 跳过符号链接；清理前核对文件身份与元数据，拒绝已变化或重定向的文件。
- 明确确认后才移入废纸篓，不永久删除、不自动清空废纸篓。
- **移入废纸篓不会立即释放空间**；逻辑大小不等于 APFS 实际可回收空间。
- 日志支持进程中断后的状态核对，但不保证覆盖所有并发文件变化或断电场景。
- 恢复依赖记录、废纸篓内容和权限仍然有效，不能代替备份。
- Xcode 派生数据等被清理后，相关软件可能需要重新构建或生成缓存。

工作电脑建议先备份重要数据，首次小批量验证。遇到权限错误，不要通过 root
运行、放宽权限或关闭系统保护强行清理。

## 从源码构建

要求 Apple Silicon Mac、macOS 13+ 和可用的 Apple Command Line Tools（`xcrun`）。
当前发布 DMG 仅面向 Apple Silicon，Intel 尚未经过真实机器运行验收。

```bash
git clone git@github.com:linmumu0205/safe_clean_mac.git
cd safe_clean_mac
bash scripts/test-native.sh
bash scripts/test-model.sh
bash scripts/build-macos.sh --preview
```

输出：

```text
dist/Safe Clean Mac.app
dist/SafeCleanMac-0.3.0-preview-arm64.dmg
dist/SafeCleanMac-0.3.0-preview-arm64.dmg.sha256
```

其他检查：

```bash
# 检查图标尺寸、透明边距，生成浅/深背景效果对照图
xcrun swift -module-cache-path dist/module-cache scripts/verify-icons.swift "$PWD"

# 只读挂载 DMG，验证包结构和应用签名完整性，完成后卸载
bash scripts/verify-dmg.sh dist/SafeCleanMac-0.3.0-preview-arm64.dmg

# 临时 10,000 文件基准（固定已发布源码基线，不改动工作树）
bash scripts/benchmark-native.sh
```

源码、构建脚本、测试与图标纳入 Git；生成的 App、DMG 和校验文件通过
GitHub Release 分发，`dist/` 不提交，避免二进制历史让源码仓库膨胀。
正式签名、公证配置和已知限制见 [原生开发说明](native/README.md)。

## 旧版 Web 与命令行

旧工具与原生应用独立，不共享同一套操作历史和恢复流程。
初次使用优先选择桌面版，无需同时启动以下工具。

```bash
# Web 版：浏览器打开 http://127.0.0.1:8765
python3 safe_clean_web.py
# 在启动服务的终端按 Control+C 停止

# 命令行版：默认只预览，不执行清理
./safe_mac_clean.sh
./safe_mac_clean.sh --profile focused
```

## 详细文档

- [桌面使用详情](README_DESKTOP.md)
- [升级、迁移备份和降级限制](UPGRADE.md)
- [原生架构、测试与发布限制](native/README.md)
- [命令行使用说明](README_SAFE_MAC_CLEAN.md)
- [Web 使用说明](README_SAFE_MAC_CLEAN_WEB.md)
- [图标来源与适配说明](native/Assets/README.md)

## License

[MIT License](LICENSE)。
