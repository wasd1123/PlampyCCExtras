# PlampyCCExtras

为 PlampyCC 补上两个原版没有的功能。**不修改原 PlampyCC.dylib**，
原图标美化逻辑完全不受影响；本插件以独立 dylib 注入 SpringBoard。

## 功能

1. **定位 (CCLocation) 图标替换**
   - PlampyCC 的模块→图标映射是编译期硬编码的，原版没有定位模块，
     所以只放 `Location.png` 资源不会生效。
   - 本插件 hook `CCUIButtonModuleView` / `CCUIRoundButton` 的 `layoutSubviews`，
     检测到定位模块（moduleIdentifier 含 `location`）时，
     把图标替换为 PlampyCC 自带的 `Location.png`。

2. **链接模块 1*4 布局**
   - 与 控制中心美化(CCBeautyAll) 的「链接模块布局设置 1*4」效果一致。
   - hook `CCUIModuleSettingsManager` 的 `moduleLayoutSizeForOrientation:`，
     对连接模块（moduleIdentifier 含 `connectivity`）返回 1 行 × 4 列的尺寸。

## 偏好设置

写入 `com.misakaproject.plampyCC`（与 PlampyCC 同一域），键名以 `kCce` 开头，
与原插件键互不冲突：

| 键 | 类型 | 含义 |
|---|---|---|
| `kCceEnabled` | bool | 附加功能总开关 |
| `kCceConnectivityLayoutEnabled` | bool | 链接模块 1*4 布局开关 |
| `kCceConnectivityLayoutMode` | string | 布局模式 `1x2`/`1x3`/`1x4`/`2x2` |

这些开关已加入合并包 `PlampyCC.bundle/Root.plist` 的「附加功能」分组，
在 PlampyCC 设置里即可切换。

## 编译

**方式 A：GitHub Actions（推荐，无需本地环境）**
把本目录推送到 GitHub 仓库，`.github/workflows/build.yml` 会用
macOS runner + theos 自动编译，产物在 Artifacts 里下载：
`com.misakaproject.plampyccextras_1.0.3_iphoneos-arm.deb`。

**方式 B：本地 macOS + theos**

```sh
export THEOS=/opt/theos
# 首次: git clone --recursive https://github.com/theos/theos.git /opt/theos
make package
# 产物: packages/com.misakaproject.plampyccextras_1.0.3_iphoneos-arm.deb
```

## 安装

1. 先安装合并包 `plampycc_merged.deb`（含设置项 + 定位图标资源）。
2. 再安装本插件 `com.misakaproject.plampyccextras_..._iphoneos-arm.deb`。
3. 注销/重启 SpringBoard 生效。

## 说明

- `moduleIdentifier` 字段名在不同 iOS 版本可能不同，代码里做了
  `moduleIdentifier` / `identifier` / `bundleIdentifier` / `module.bundleIdentifier` 多级兜底。
- 若定位模块在某个 iOS 版本不是 `CCUIButtonModuleView`，
  可在 `Tweak.xm` 里按实际类名追加 `%hook`。
- 布局尺寸约定：`moduleLayoutSizeForOrientation:` 返回 `CGSize(列数, 行数)`，
  所以 `1x4` = `CGSizeMake(4, 1)`。如效果相反，把 `CGSizeMake(cols, rows)` 对调即可。
