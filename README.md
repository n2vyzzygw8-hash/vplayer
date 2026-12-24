# VPlayer（影音播放）— 一个「只要视频源就能用」的 iOS 播放器

不需要会员、不需要登录、不需要片源库。打开 App → 粘贴一个视频地址（`.m3u8` 直播流 / `.mp4` / `.mov`）→ 直接播。
也可以导入 `#EXTM3U` 格式的频道列表，自动变成可点选的频道清单。

本仓库只包含播放器代码，**不含任何片源**，请自己准备有权访问的地址。

---

## 一、功能

| 模块 | 说明 |
| --- | --- |
| 单地址播放 | 粘贴 m3u8 / mp4 / mov 直接播放，支持 HLS 直播 |
| 频道列表 | 导入 m3u / m3u8 列表，解析成频道清单，点一下换台 |
| 历史记录 | 自动保存最近 60 条，左滑删除，重复地址去重 |
| 播放控制 | 系统原生播放器：播放暂停、拖动进度、全屏横屏、AirPlay、画中画 |
| 倍速 | 0.5 / 0.75 / 1 / 1.25 / 1.5 / 2 |
| 错误提示 | 加载超时、播放中断会在屏幕底部提示原因，不弹窗打断 |
| 网络 | 已允许 http 明文地址与局域网访问（自用播放器常见需求） |

技术栈：SwiftUI + AVKit（`VideoPlayer`）+ AVFoundation，零第三方依赖，所以构建不需要联网拉包。

---

## 二、拿到 IPA 的完整步骤（不需要 Mac）

### 1. 建仓库

在 GitHub 上新建一个空仓库（Public 才有免费 macOS 构建额度），把本目录所有文件推上去：

```bash
git init
git add .
git commit -m "init VPlayer"
git branch -M main
git remote add origin https://github.com/<你的账号>/vplayer.git
git push -u origin main
```

注意 `.github/workflows/build.yml` 必须一起推上去（这是构建脚本）。

### 2. 等自动构建

推上去后打开仓库的 **Actions** 标签，会看到 `Build unsigned IPA` 在跑，大约 3–6 分钟。也可以点 `Run workflow` 手动触发。

跑完后进入那次运行记录，页面底部的 **Artifacts** 里下载 `VPlayer-unsigned-ipa`，解压得到 `VPlayer-unsigned.ipa`。

> 这个 IPA 是**未签名**的，不能直接装，下一步在你的电脑上签。

### 3. 在 Windows 上签名并安装

1. 下载安装 [Sideloadly](https://sideloadly.io/)（Windows / macOS 都有）
2. iPhone 用数据线连电脑，手机上点「信任此电脑」
3. Sideloadly 界面里：`IPA` 选刚下载的文件，`Apple ID` 填你自己的（免费账号即可）
4. 点 `Start`，输入 Apple ID 密码（如需双重验证，按提示输验证码）
5. 装完后手机上：**设置 → 通用 → VPN与设备管理 → 开发者 App**，信任你的 Apple ID 证书
6. **设置 → 隐私与安全性 → 开发者模式**，打开，手机会重启一次（iOS 16 以上必须）

回桌面就能看到「影音播放」了。

### 4. 关于 7 天限制（免费 Apple ID）

- 免费账号签的应用 **7 天后失效**，图标还在但点开闪退，回 Sideloadly 重新 Start 一次即可，**App 内的历史和频道列表不会丢**（覆盖安装保留数据）
- 同时最多 3 个自签应用
- 想彻底摆脱：加入 Apple Developer Program（99 美元/年），签名有效期变 1 年

---

## 三、目录结构

```
VPlayer/
├── project.yml                      # XcodeGen 工程描述（生成 .xcodeproj）
├── Sources/
│   ├── VPlayerApp.swift             # App 入口
│   ├── AppStore.swift               # 历史 / 频道列表的持久化
│   ├── HomeView.swift               # 首页：输入地址、历史、频道
│   ├── ImportView.swift             # 导入 m3u 列表
│   ├── PlaylistParser.swift         # #EXTINF 解析
│   └── PlayerScreen.swift           # 播放页（AVKit + 倍速 + 错误提示）
├── Resources/Assets.xcassets/       # App 图标
└── .github/workflows/build.yml      # GitHub Actions 构建并打包未签名 IPA
```

工程文件是 `project.yml`，用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成 `.xcodeproj`，好处是配置文件可读、不会因为版本差异打不开。构建脚本里 `brew install xcodegen && xcodegen generate` 就是这一步。

---

## 四、想改点东西

| 需求 | 改哪里 |
| --- | --- |
| 换 App 名字 | `project.yml` 里 `CFBundleDisplayName` |
| 换 Bundle ID（签名冲突时） | `project.yml` 里 `PRODUCT_BUNDLE_IDENTIFIER`，随便改成 `com.你的名字.vplayer` |
| 换图标 | 替换 `Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`（必须 1024×1024） |
| 支持最低系统版本 | `project.yml` 里两处 `deploymentTarget: iOS: "16.0"` |
| 加播放记忆（续播） | `PlayerScreen.swift` 里用 `AVPlayerItem` 的 `currentTime()` 存 UserDefaults |
| 加自定义播放器界面 | 把 `VideoPlayer` 换成 `AVPlayerLayer` + 自己的控制条 |

改完 push，Actions 会自动重新构建。

---

## 五、已知限制

- 播放能力取决于 iOS 自带解码器：HLS、H.264、HEVC、mp4、mov 没问题；MKV、AVI、RMVB 这类容器**不支持**（要支持得集成 VLCKit 或 FFmpeg，体积和构建复杂度会大幅上升）
- 加密的 HLS（DRM / FairPlay）无法播放
- 只做单流播放，不做多源聚合、下载缓存
- 自签应用不能上架 App Store；如果你有开发者账号想上架，还需要去掉 `NSAllowsArbitraryLoads` 并处理审核对「无内容播放器」的要求
