# Safe Clean Mac

[English quick start](README_EN.md)

<img src="native/Assets/AppIcon-deep-sea.png" width="128" alt="Safe Clean Mac 图标">

一个以谨慎、透明、可复核为原则的 macOS 本地清理工具。
当前主要使用方式是原生 SwiftUI 桌面应用：扫描已知缓存与日志区域，查看明细，
手动选择并通过预检、最终确认后移入系统废纸篓，可从“历史与恢复”核对和原位恢复。

> **当前预发布版：0.7.0 Preview 1（build 9）** · [GitHub 预发布页](https://github.com/linmumu0205/safe_clean_mac/releases/tag/v0.7.0-preview.1) · [下载与安装](#下载与安装) · [变更说明](RELEASE_NOTES_V0.7.0.md)
>
> 支持 Apple Silicon，要求 macOS 13 或以上。不需要 Python 或 Web 服务。
> 安装包使用 ad hoc 签名，尚未获得 Developer ID 签名与 Apple 公证。
> 不承诺绝对不会误删；缓存目录和年龄阈值不能证明文件一定可以清理。

**0.7.0 的主要变化**：候选文件、扫描范围、忽略列表、历史与恢复、已存计划、
覆盖详情和批次明细改用原生浏览窗口。可用左上角的系统按钮关闭、最小化或全屏，
也可以从主窗口侧栏返回最小化的页面。文件说明改为详情栏，按 `Esc` 先收起详情。
关闭文件列表不清空本次扫描的全局选择，也不移动文件。[查看窗口操作与快捷键](README_DESKTOP.md#浏览窗口与快捷键)。

仍支持整页多选、目录分组、跨页选择、撤销和深浅外观切换。进入审查时自动预检，
集中确认一次。**选中的“用途待核对”文件会纳入执行范围**；可能含个人内容的分组
默认保留，需在审查页主动纳入。恢复也须单独核对和确认。

**升级前**请先阅读 [升级与降级限制](UPGRADE.md)，备份重要文件、退出全部旧版后再替换应用。
首次启动完整版即可接管旧数据，接管后不支持再用 0.6.0 写入。

## 下载与安装

### 0.7.0 Preview 1（Apple Silicon）

[下载 DMG](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.7.0-preview.1/SafeCleanMac-0.7.0-preview-arm64.dmg) · [下载 SHA-256 校验文件](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.7.0-preview.1/SafeCleanMac-0.7.0-preview-arm64.dmg.sha256) · [仓库副本](packages/v0.7.0/) · [验收记录](VALIDATION_V0.7.0.md)

将两个文件下载到同一目录，在该目录执行以下命令，显示 `OK` 后再打开 DMG：

```bash
shasum -a 256 -c SafeCleanMac-0.7.0-preview-arm64.dmg.sha256
```

该 DMG 的 SHA-256 为 `896df15911d7af25bfd1d7cb228d892ca68a9f9bc735304ebe5fe45b579a1e24`。
只想体验界面时，可运行 `bash scripts/build-ui-preview.sh`，打开 `dist/Safe Clean UI Preview.app`。
该独立预览使用合成数据，不接管现有数据。**DMG 中的应用不是只读预览。**

### 0.6.0 Preview 1（历史版本，Apple Silicon）

- [下载 DMG](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.6.0-preview.1/SafeCleanMac-0.6.0-preview-arm64.dmg) · [下载 SHA-256 文件](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.6.0-preview.1/SafeCleanMac-0.6.0-preview-arm64.dmg.sha256) · [仓库内的同版副本](packages/v0.6.0/)
- SHA-256：`b875bf38493338ab0132f1c38cf05fbaa09cbde7c939b0379d675178ad5f68cd`
- 在终端进入下载目录，核对两个同名文件后再打开 DMG：

```bash
shasum -a 256 -c SafeCleanMac-0.6.0-preview-arm64.dmg.sha256
```

显示 `OK` 表示文件与校验值一致，不代表已经过 Apple 公证。[查看 0.6.0 本地验收记录](VALIDATION_V0.6.0.md)。

### 0.5.0 测试包（Apple Silicon，旧版操作流程）

- [下载 0.5.0 DMG](https://github.com/linmumu0205/safe_clean_mac/raw/refs/heads/main/packages/v0.5.0/SafeCleanMac-0.5.0-preview-arm64.dmg) · [下载校验文件](https://github.com/linmumu0205/safe_clean_mac/raw/refs/heads/main/packages/v0.5.0/SafeCleanMac-0.5.0-preview-arm64.dmg.sha256)
- [仓库安装包与校验文件](packages/v0.5.0/) · [GitHub 预发布列表](https://github.com/linmumu0205/safe_clean_mac/releases)（查找 `v0.5.0-preview.1`）
- SHA-256：`e320e70b0ce5b20ce57b1ef23a5d6e3bf44804db73e2ae683521aaaaf38c3dbc`

### 历史版本与安装说明

- [0.4.1 Apple Silicon DMG](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.4.1-preview.1/SafeCleanMac-0.4.1-preview-arm64.dmg)
- [0.4.1 SHA-256 校验文件](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.4.1-preview.1/SafeCleanMac-0.4.1-preview-arm64.dmg.sha256)
- [0.4.1 Release 与版本说明](https://github.com/linmumu0205/safe_clean_mac/releases/tag/v0.4.1-preview.1)
- [0.4.0 历史预发布与安装包](https://github.com/linmumu0205/safe_clean_mac/releases/tag/v0.4.0-preview.1)

历史包仍保存在 `packages/v0.4.0/` 和 `packages/v0.4.1/`。也可以先审查源码，
运行 `bash scripts/build-macos.sh --preview` 本机构建，产物位于 `dist/`。
历史 Release 附件与仓库保留副本为同一验收包，均未经过 Apple 公证。
历史标签分别为 `v0.4.0-preview.1` 和 `v0.4.1-preview.1`，各自指向对应版本的源代码提交。

### 安装与校验

1. 打开 DMG，将 `Safe Clean Mac.app` 拖入 `Applications`。
2. 推出磁盘映像，从“应用程序”打开 Safe Clean Mac。
3. 桌面版无需启动终端服务，也不需要 `sudo`。

网络下载的未公证应用可能被 Gatekeeper 拦截。本机签名完整性检查通过不等于
通过 Apple 安全审核。请保留拦截信息，不要关闭 Gatekeeper 或批量移除隔离属性。
如不接受测试包的分发限制，可先审查源码，再按下方说明本机构建。

0.2.0 旧发布资产保留供核对；其二进制不认识新的兼容标记，不要降级后继续清理。
0.3.0 的旧预发布资产仍在 [历史 Release](https://github.com/linmumu0205/safe_clean_mac/releases/tag/v0.3.0-preview.1) 中保留。

## 使用方式

### 0.7.0 如何选择

| 文件提示 | 批量选择 | 需要注意 |
| --- | --- | --- |
| 构建派生数据 | 可选入 | 可能需要重新构建 |
| 日志与排障 | 可选入 | 移除会减少排障证据 |
| 用途待核对 | 可选入，默认纳入审查后的移入范围 | 可能无法重建，请核对用途和备份 |
| 需额外关注 | 可选入，默认不移入 | 可能含个人内容，按分组勾选“本次纳入”后重新预检 |

规则不读取文件内容，年龄、扩展名和应用归属都不能证明可删除。0.5.0 下载包仍按
[旧版说明](RELEASE_NOTES_V0.5.0.md)跳过后两类批选。以下流程自 0.6.0 起适用。

- “全选本页”覆盖本页匹配的全部文件，包括折叠项；“选择全部匹配”覆盖当前应用或区域搜索结果的所有页。
- 目录复选框只作用于本页同一直接父目录的文件。目录菜单可跨页选择该目录的匹配项，不递归选择其他子目录。
- 列表中 `Shift` 点选连续文件；`Command+A` 选择全部匹配，`Command+Z` 撤销上次选择。编辑搜索或页码时保留文本快捷键。
- 搜索、翻页不清空选择。外观可跟随系统或固定为浅色、深色；“设置”中可以调整分组、排序和每页 50/100/200 项。分页仍为内存展示。

### 桌面基本流程

1. **核对范围**：打开“扫描范围”，按分类或名称检查区域，排除不想处理的项目。
   设置会保留，旧扫描结果也不能绕过当前排除设置执行清理。
2. **开始扫描**：选择 30、60 或 90 天阈值，点击“开始扫描”。扫描只读取文件信息。
3. **观察进度**：扫描在后台工作队列进行；点击“停止”可查看部分结果。
   访问失败或中断会标记为不完整，不能将其理解为完整磁盘统计。
4. **审查文件**：通过分类、搜索和排序定位区域，点击区域查看明细。
   文件默认不勾选；核对路径、用途、数量和大小，再分批选择。
5. **预检与确认**：点击“审查已选”后自动预检。查看跨应用、跨页和筛选外的分组，按需查看明细。
   关闭相关应用后可重新预检；未匹配到进程不代表文件未被占用。出现阻断请先排查。
   核对“将移入”和“本次保留”的数量，点击“确认移入废纸篓”即开始执行，不会再逐项弹窗。
6. **核对与恢复**：从“历史与恢复”按批次或路径筛选，勾选可恢复项，点击“审查恢复”，
   复核筛选外选择后再确认。原位置冲突不覆盖；来源缺失、父目录变化或证据不明时请保留记录并核对备份。

### 如何阅读批次结果

| 项目 | 含义 |
| --- | --- |
| 成功 | 已确认移入废纸篓，不代表空间已释放 |
| 跳过 | 文件变化、规则限制等原因阻止处理，详见逐项原因 |
| 失败 | 已确认的失败结果，不等于所有异常都能确定未移动 |
| 未处理 | 尚未启动处理，不计入成功或失败 |
| 执行中 | 当前正在核验、移动或提交日志的文件 |
| 需核对 | 日志或结果证据不完整，不能推断为成功或失败 |

“已处理”只统计成功、跳过和失败。点击“逐项结果与关联日志”核对原路径和操作 ID；
历史批次可从“历史与恢复”的“查看批次结果”打开，不会自动重试。

### 停止、退出与恢复

- “停止扫描”结束本轮扫描并保留部分结果，未扫描范围不会伪装为已完成。
- “停止后续处理”不打断当前文件的移动或日志提交；等待当前文件收尾后，不再启动下一项。
- 停止不是撤销。“停止后续恢复”也只在文件间生效，不撤销已经完成的恢复。
- 清理或恢复中关闭窗口或退出时，可继续查看，或选择停止后等待安全收尾再关闭。
- Return 在最终确认中返回检查，Escape 安全取消；不会作为直接清理快捷键。
- 异常结束后只核对日志，不自动续跑、重试或恢复；遇到“需核对”不要直接重复清理。

### 0.4.0：覆盖、查询和安全批次

- 覆盖摘要与详情区分完成、忽略、受限、未完成、缺失及未知；无法访问不等于零字节。
- Containers 发现失败时明确说明未知区域数量，不将部分结果外推为磁盘总量。
- 文件路径搜索采用约 200ms 防抖，可取消排序、筛选工作，按结果修订缓存排序索引。
- 查询更新期间保留上一份结果，但旧列表只读；全局已选不因搜索、排序或分组被清空。
- 全部选择先经过完整清单与最终确认，生成固定批次 ID，逐项显示成功、跳过、失败、
  未处理、执行中和需核对。没有剩余时间估算或自动重试。
- “停止后续处理”等待当前文件的安全边界；停止不是撤销，不恢复已移动文件。
- 清理中关闭窗口或退出会要求“继续查看／停止后关闭或退出”，不静默后台清理。
- 重启会核对中断记录，不自动续跑。在“历史与恢复”的“查看批次结果”中查看批次详情。
- 仍为内存候选模型，0.4.1 提供每页 50/100/200 项展示分页，不是数据库分页；大规模候选仍会占用内存。

0.4.0 历史详情：[实现与性能验收](VALIDATION_V0.4.0.md)、[UI 实测记录](UI_ACCEPTANCE_V0.4.0.md)、
[本地测试版变更说明](RELEASE_NOTES_V0.4.0.md)。

### 保留：应用归属、说明和忽略

- 在“按应用 / 按区域”间切换，同一应用跨区域聚合，保留原路径和选择状态。
- 未识别内容进入“归属未确认”，不推断为无用残留；应用图标采用统一回退图标。
- 点击文件右侧的信息按钮，核对完整路径、归属依据、置信度、候选规则和处理影响。
- 点击“以后忽略此应用”或“忽略所在子目录”，立即限制当前选择和旧计划。
- 在侧栏“忽略列表”查看、搜索和移除规则。恢复忽略不会自动选中文件，
  尚未保留的候选需重新扫描。
- 配置读取失败会阻止清理，不会静默清空忽略设置；历史恢复不受忽略规则阻断。

### 保存与继续扫描计划

- “保存当前计划”仅保存路径和元数据，不执行清理。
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
使用 `Compatibility.json`、`UpgradePending.json` 和 `Backups/` 管理接管状态。
0.4.0 在 `Operations/Batches/<批次 UUID>/` 保存冻结选择、摘要和逐项结果；
这些记录包含本地路径，不是文件内容备份，不要删除以绕过核对。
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
当前测试 DMG 仅面向 Apple Silicon，Intel 尚未经过真实机器运行验收。

要构建此预发布版，请使用标签 `v0.7.0-preview.1`。升级测试会读取 0.6.0 等历史提交，需要完整 Git 历史，
不要使用浅克隆或源码压缩包。

```bash
bash scripts/test-native.sh
bash scripts/test-model.sh
bash scripts/build-macos.sh --preview
```

输出：

```text
dist/Safe Clean Mac.app
dist/SafeCleanMac-0.7.0-preview-arm64.dmg
dist/SafeCleanMac-0.7.0-preview-arm64.dmg.sha256
```

其他检查：

```bash
# 检查图标尺寸、透明边距，生成浅/深背景效果对照图
xcrun swift -module-cache-path dist/module-cache scripts/verify-icons.swift "$PWD"

# 只读挂载 DMG，验证包结构和应用签名完整性，完成后卸载
SAFE_CLEAN_EXPECTED_VERSION=0.7.0 SAFE_CLEAN_EXPECTED_BUILD=9 \
  bash scripts/verify-dmg.sh dist/SafeCleanMac-0.7.0-preview-arm64.dmg
(cd dist && shasum -a 256 -c SafeCleanMac-0.7.0-preview-arm64.dmg.sha256)

# 需要图形会话：原生窗口生命周期、快捷键隔离和合成布局
bash scripts/test-model.sh --windows

# 可选性能对照（会在 dist 下短暂创建 1 万和 10 万个空夹具文件）
bash scripts/benchmark-v050.sh

# 独立界面预览：合成记录，不执行真实清理
bash scripts/build-ui-preview.sh
```

本版经核验的 DMG 与校验文件位于 `packages/v0.7.0/`。自行重新构建的映像
应使用该次构建在 `dist/` 生成的校验文件，不应混用不同构建的摘要。
`dist/` 不提交，不上传构建缓存、日志、临时夹具
或个人操作记录。历史 GitHub Release 资产保留；新建标签或 Release 需要另行授权。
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

- [0.7.0 变更说明](RELEASE_NOTES_V0.7.0.md)
- [0.7.0 窗口、快捷键、升级和打包验收](VALIDATION_V0.7.0.md)
- [0.6.0 变更说明](RELEASE_NOTES_V0.6.0.md)
- [0.6.0 本地验收](VALIDATION_V0.6.0.md)
- [0.5.0 界面和交互约定](UI_SPEC_V0.5.0.md)
- [0.5.0 测试与打包验收](VALIDATION_V0.5.0.md)
- [0.5.0 变更说明](RELEASE_NOTES_V0.5.0.md)
- [0.4.1 测试与打包验收](VALIDATION_V0.4.1.md)
- [0.4.1 变更说明](RELEASE_NOTES_V0.4.1.md)
- [分页与整体 UI 检查](UI_REVIEW_PAGINATION.md)
- [桌面使用详情](README_DESKTOP.md)
- [升级、迁移备份和降级限制](UPGRADE.md)
- [原生架构、测试与发布限制](native/README.md)
- [命令行使用说明](README_SAFE_MAC_CLEAN.md)
- [Web 使用说明](README_SAFE_MAC_CLEAN_WEB.md)
- [图标来源与适配说明](native/Assets/README.md)
- [0.4.0 实现、安全与性能验收](VALIDATION_V0.4.0.md)
- [0.4.0 UI 实测记录](UI_ACCEPTANCE_V0.4.0.md)
- [0.4.0 变更说明](RELEASE_NOTES_V0.4.0.md)

## 文档与推送约定

欢迎提交真实问题及改进，参见 [贡献与问题反馈指南](CONTRIBUTING.md)。

每次推送前同步核对本 README 的版本/构建号、功能与使用步骤、安装包路径、摘要、
升级限制和测试状态；相关约定记录在 [AGENTS.md](AGENTS.md)。
README、源码和安装包应属于同一次版本交付。只有远程分支和文件验证成功后，才能报告
“已推送”；提交或上传受阻时，必须明确说明仍只有本地更新。

## License

[MIT License](LICENSE)。
