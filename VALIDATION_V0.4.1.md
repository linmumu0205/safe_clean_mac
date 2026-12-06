# 0.4.1 测试版验收（build 6）

日期：2026-12-06；macOS 15.5 arm64。原打包推送阶段不创建标签或 Release；之后经单独
授权补建 `v0.4.1-preview.1` 预发布，附件为同一验收包，未重新构建或变更原摘要。

## 版本与兼容

- AppDataVersion、Info.plist、CI 校验参数：0.4.1 / 6。
- 读取代次 2、数据库 schema 1、逐文件 payload schema 1、批次 format 1 不变。
- build 5 兼容标记与批次接管夹具：备份后更新到当前构建，保留批次结果，阻止旧构建写入。
- 原 0.2 / 0.3 发布代码 writer、升级中断、备份与恢复回归继续保留。
- UI 不改变扫描白名单、年龄规则、身份核验、逐文件持久化和系统废纸篓操作协议。

## 验证项目

命令及日志位于 `dist/validation-v041/`，不上传运行日志或临时夹具。

- `bash scripts/test-native.sh`：核心、锁、策略、身份、SQLite、备份/升级、批次与进程中断回归。
- `bash scripts/test-model.sh`：选择、分页、50/100/200、末页/空页、查询取消、错误/重试、全窗口退出等待。
- `bash scripts/build-macos.sh --preview`：测试包构建，版本独立，不覆盖旧版 DMG。
- `SAFE_CLEAN_EXPECTED_VERSION=0.4.1 SAFE_CLEAN_EXPECTED_BUILD=6 bash scripts/verify-dmg.sh ...`：
  只读挂载，核对版本、构建、签名、图标、Applications 快捷方式及独立复制一致性，自动卸载。
- `scripts/verify-icons.swift`：图标各尺寸、透明边距校验。
- `git diff --check` 与包 SHA-256 核验。

界面实际操作记录见 `UI_REVIEW_PAGINATION.md`：深浅色、分页与页码输入、跨页选择、
筛选外提示、确认页、按钮大小与禁用态、覆盖详情及批次反馈。仅使用隔离预览和合成记录。

上述核心、模型、构建、只读挂载、独立复制一致性和图标检查均通过；挂载结束已自动卸载。
未安装到用户 Applications，没有清理真实用户文件。本轮未将本地验证冒充远程 CI 通过。

最终 DMG 为 `SafeCleanMac-0.4.1-preview-arm64.dmg`，SHA-256：

```text
d22a07d64af5c82c93bc03ca91a376a2c3613c40e99caceddeb5f914973c47ba
```

仓库分发副本与本地包一致，随附校验文件验证通过。
日志：`core.txt`、`model.txt`、`build.txt`、`package.txt`、`icons.txt`。

## 分发与限制

代码与 DMG、校验文件通过仓库 `packages/v0.4.1/` 提供；保留 `packages/v0.4.0/`。
未 Developer ID 签名或公证，不是稳定正式版。候选仍全量驻留内存，不声称为存储分页。
未新增 Intel、旧系统、干净机器或物理断电验收；本轮没有操作真实用户扫描结果。
