# Safe Clean Mac 0.6.0 Preview 1（build 8）

Apple Silicon，macOS 13 或以上。使用 ad hoc 签名，不是 Developer ID 签名或 Apple 公证的稳定版。

**与 0.5.0 不同：全选也会将“用途待核对”的文件纳入移入范围。** 请在最终确认前检查“将移入”数量和路径。

## 从多选到确认

- 全选本页与选择全部匹配不再跳过待核对文件。手动勾选不会弹出逐项确认框。
- 默认按本页的直接父目录聚合，可展开、切换文件列表，或在目录菜单中跨页选择匹配文件。
  分组仅改变展示，不会移动整个目录或递归添加未选中的文件。
- 列表支持 Shift 连选、Command+A 选择全部匹配、Command+Z 撤销上一次选择。
  文本框编辑时快捷键仍处理文本。全局清空有独立提示。
- 主窗口和文件面板均可切换跟随系统、浅色、深色。设置可调整排序、分组和每页项数。
- “审查已选”自动预检，显示跨应用、跨页和搜索外的所有已选分组。可查看明细、
  取消或重试预检。请先核对“将移入”的数量，再点击一次“确认移入废纸篓”。

## 升级前请注意

**用途待核对**的文件会随选择纳入移入范围，不能确认用途或没有备份时请先取消选择。
**可能含个人内容**的分组默认保留，按应用、父目录和风险单独勾选“本次纳入”后
自动重新预检。退出审查不记住授权。规则不读取内容，不能识别所有个人文件。

退出全部旧版本并备份重要文件。0.6.0 接管数据后不支持降级写入。
保留废纸篓和操作记录以便恢复。移入废纸篓不等于立即释放空间。

仅试用界面时，运行 `bash scripts/build-ui-preview.sh` 并打开 `dist/Safe Clean UI Preview.app`。

## 安装与校验

下载附件中的 DMG 和同名 `.sha256` 文件，或使用[仓库内的同版副本](https://github.com/linmumu0205/safe_clean_mac/tree/v0.6.0-preview.1/packages/v0.6.0)。

- 文件：`SafeCleanMac-0.6.0-preview-arm64.dmg`（2,913,268 字节）
- SHA-256：`b875bf38493338ab0132f1c38cf05fbaa09cbde7c939b0379d675178ad5f68cd`

在下载目录执行：

```bash
shasum -a 256 -c SafeCleanMac-0.6.0-preview-arm64.dmg.sha256
```

显示 `OK` 后打开 DMG，将应用拖入 Applications。遇到系统拦截时不要关闭系统安全保护。
详见[升级指南](https://github.com/linmumu0205/safe_clean_mac/blob/v0.6.0-preview.1/UPGRADE.md)和[本地验收](https://github.com/linmumu0205/safe_clean_mac/blob/v0.6.0-preview.1/VALIDATION_V0.6.0.md)。
