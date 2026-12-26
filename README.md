# 照片快传 · iOS 版（Swift / SwiftUI）

和 Android 版功能对齐：UDP 8766 自动发现电脑 → 扫码/手动配对 → PhotoKit 按拍摄日期分组勾选 →
上传（SHA‑256 校验、失败自动重试 3 次、`/api/has` 断点续传：电脑已有的跳过不重传）→
全部成功后走系统删除确认（原图进「最近删除」可恢复）或保留原图。

- 纯 Swift/SwiftUI，无第三方依赖；最低 iOS 16（iPhone 15 / iOS 18 没问题）。
- Xcode 工程用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 的 `project.yml` 生成（不提交 .xcodeproj）。
- 电脑端 `server.py` 需要 v1.2+（`/api/has` 接口；旧版也兼容，只是会退回「照常上传 + 电脑判重」）。

## 目录

```
project.yml                  XcodeGen 工程描述（bundle id: com.photorelay.app）
PhotoRelay/
  PhotoRelayApp.swift        入口
  Models.swift               PhotoItem / DateGroup / JobResult / fmtBytes
  AppState.swift             连接流程：上次 token 直连 → UDP 发现 → 配对 → 扫码/手动
  Net.swift                  ping / pair / has / upload（URLSession + 进度回调）、SHA-256
  Discovery.swift            UDP 8766 广播发现（BSD socket）
  PhotoLibrary.swift         PhotoKit：按日期分组、缩略图、导出原文件、删除（系统确认）
  UploadManager.swift        上传队列：导出→哈希→/api/has→上传重试→删除确认
  Views.swift                SetupView / GalleryView / JobView
  ScannerView.swift          AVFoundation 二维码扫描
  Assets.xcassets/AppIcon    App 图标（tools/make_ios_icon.py 生成）
tools/make_ios_icon.py       纯标准库生成 1024 图标
.github/workflows/ios.yml    GitHub Actions：macOS runner 云编译未签名 PhotoRelay.ipa
```

## 出包流程（没有 Mac）

1. 仓库推到 GitHub（public / private 都行）。
2. Actions 里 workflow「Build iOS IPA」自动跑（或手动 Run workflow）。
3. 跑完在该次运行页面底部 **Artifacts → PhotoRelay-ipa** 下载，解压得到 `PhotoRelay.ipa`。
4. Windows 上用 [Sideloadly](https://sideloadly.io/) 装到 iPhone：
   - 电脑装好 iTunes（微软商店版即可）/ Apple Devices，USB 连 iPhone；
   - Sideloadly 拖入 `PhotoRelay.ipa`，Apple ID 填你的免费 Apple ID；
   - 输入 Apple ID 密码（开了双重认证会提示输入手机收到的验证码；也可用 App 专用密码）；
   - 开始 → 首次要在 iPhone「设置 → 通用 → VPN 与设备管理」信任你的开发者证书。
5. 免费 Apple ID 的限制：签名 **7 天过期**（过期 App 打不开，用 Sideloadly 重新装一遍即可，不丢数据）；
   同时最多 3 个自签 App。

## iOS 上的注意点

- 第一次打开要允许「本地网络」（自动发现电脑用）、「照片」（读取/删除原图）、「相机」（扫码）。
- **上传期间请让 App 停在前台**（会自动保持屏幕常亮）。iOS 切后台约 30 秒后挂起 App，传输会中断；
  中断没关系——重新选同一批再传，已上传成功的会走 `/api/has` 跳过不重传，从没传完的那张继续。
- 删除原图：`PHPhotoLibrary` 的删除一定会弹出系统确认框，点允许后进「最近删除」，30 天内可在相册恢复。
- iCloud 照片：导出时会自动从 iCloud 下载（`isNetworkAccessAllowed = true`），没网/没下载完该张会报读取失败。

## 自己在 Mac 上编译（可选）

```bash
brew install xcodegen
xcodegen generate
open PhotoRelay.xcodeproj       # 选真机 + 你的 Apple ID 团队，Run
```