# PlampyCCExtras 1.0.15

把 CCBeautyAll 5.2.0-14（`kongzhimeihua.dylib`）的「链接模块布局 2x3 / 1x4」完整移植到 PlampyCC。

## 实现（与 CCBeautyAll 反汇编逐项对齐）

1. `-[CCUIModuleSettingsManager moduleSettingsForModuleIdentifier:prototypeSize:]`
   当 identifier == `com.apple.control-center.ConnectivityModule` 且开关打开时返回
   `[[CCUIModuleSettings alloc] initWithPortraitLayoutSize:(a,b) landscapeLayoutSize:(a,b)]`：
   2x3 -> (2,3)，1x4 -> (4,1)。（该 size 是 2 个 64 位整数，不是 CGSize(double)。）
2. `CCUIConnectivityModuleViewController`：hook `viewWillLayoutSubviews` 重排按钮网格；
   合成 `numOfColsCompressed`（1x4 -> 5，2x3 -> 2）与 `numOfRowsCompressed`（1x4 -> 1，2x3 -> 3）。
3. `CCUIConnectivityAirDropViewController`：hook `buttonTapped:`，折叠状态下点击展开模块。

## 偏好（com.misakaproject.plampyCC）

| 键 | 类型 | 说明 |
|---|---|---|
| `ccbConnectivityLayoutEnabled` | Bool | 链接模块布局开关 |
| `ccbConnectivityLayoutMode` | String/Number | `0` = 2x3，`1` = 1x4（未设置默认 1） |

兼容旧键 `kLinkModuleLayout*` / `kCceConnectivityLayout*`。设置页在 Root.plist 直接显示开关与 2x3/1x4 分段。

## 构建

GitHub Actions（macos-latest + Theos）自动编译并产出：
- `com.misakaproject.plampyccextras_1.0.15_iphoneos-arm64.deb`
- `plampycc_merged_1.0.15_iphoneos-arm64.deb`（原版 PlampyCC 1.0.2 + 新 Root.plist + 本 hook，直接安装即用）

诊断日志：`/var/mobile/Library/Preferences/plcconn_extras.log`
