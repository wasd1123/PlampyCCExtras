# PlampyCCExtras

把 `com.wasd1123.ccbeautyall_5.2.0-14_iphoneos-arm64.deb`（控制中心美化 CCBeautyAll）中
「链接模块布局设置 2x3 / 1x4」的真实效果移植到搬运工源的 PlampyCC。
**不修改原 PlampyCC.dylib**，以独立 dylib 注入 SpringBoard。

## 逆向来源与实现

从 `kongzhimeihua.dylib` 反汇编确认，CCBeautyAll 的链接模块布局由以下三处 hook 实现：

| Hook | 原逻辑 |
|---|---|
| `-[CCUIModuleSettingsManager moduleSettingsForModuleIdentifier:prototypeSize:]` | 当 `moduleIdentifier == "com.apple.control-center.ConnectivityModule"` 且 `ccbConnectivityLayoutEnabled == YES` 时，返回 `[[CCUIModuleSettings alloc] initWithPortraitLayoutSize:size landscapeLayoutSize:size]`，`size = (mode == 0) ? CGSizeMake(2,3) : CGSizeMake(4,1)` |
| `-[CCUIConnectivityModuleViewController numOfColsCompressed]` | 开关打开时 `mode == 0 ? 2 : [modeString integerValue]`（`"1x4"` → 1，`"2x3"` → 2） |
| `-[CCUIConnectivityModuleViewController numOfRowsCompressed]` | 开关打开时 `mode == 0 ? 3 : 1` |

`modeString` 来自 `ccbConnectivityLayoutMode`（`"1x4"` / `"2x3"`），
`[modeString integerValue]` 即 1 / 2；`1x4` 对应 4 列 × 1 行。

## 偏好设置

主域：`com.misakaproject.plampyCC`（与 PlampyCC 设置面板一致）

| 键 | 类型 | 含义 |
|---|---|---|
| `kLinkModuleLayoutEnabled` | bool | 「链接模块布局设置」开关 |
| `kLinkModuleLayoutMode` | string | `2x3` / `1x4` 分段选择 |

兼容旧键 `kCceConnectivityLayoutEnabled` / `kCceConnectivityLayoutMode`，
以及 CCBeautyAll 原域 `com.binglan.binglankzmh` 的
`ccbConnectivityLayoutEnabled` / `ccbConnectivityLayoutMode`。

`Preferences/LinkModule.plist` 是在原 PlampyCC 合并包设置页基础上补齐
「2x3 / 1x4」`PSSegmentCell` 的完整页面，CI 会自动覆盖到
`PlampyCC.bundle/LinkModule.plist`。

## 编译（GitHub Actions）

推送到 `main` 或手动触发 workflow，macOS runner + Theos 自动编译并产出两个 deb：

- `com.misakaproject.plampyccextras_1.0.5-1+debug_iphoneos-arm64.deb`（独立附加插件）
- `plampycc_merged_1.0.5_iphoneos-arm64.deb`（搬运工源 PlampyCC 1.0.2 + 新设置页 + 本 hook，推荐安装）

打 `v*` tag 会自动创建 Release 并附两个 deb。

本地 macOS + Theos：

```sh
export THEOS=/opt/theos
git clone --recursive https://github.com/theos/theos.git /opt/theos
make package
```

## 安装

推荐直接安装合并包 `plampycc_merged_1.0.5_iphoneos-arm64.deb`，
然后到「设置 → PlampyCC → 链接模块设置项」打开「链接模块布局设置」并选择 `1x4`，
注销/重启 SpringBoard 生效。
