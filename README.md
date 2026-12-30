# nxplayer

> 跨平台一体化个人媒体播放器（Flutter + libmpv / media_kit）：影视（Emby + 百度网盘 + TMDB 刮削）、电子书与漫画（`.mobi` / `.azw3`）、音乐（流式播放 + 边听边缓存 + 歌词/封面刮削）。

nxplayer 采用「一套 Flutter 代码覆盖多端 + 客户端原生硬解码」方案，以统一的深色影院级 UI 整合 Emby 直连硬解、百度网盘多模态媒体库（影视 / 电子书 / 音乐）、TMDB 自动刮削、本地书架阅读与流式音乐播放，并在架构层预留多源（Jellyfin / Plex / WebDAV / SMB / Emby 音乐库）与多播放内核扩展能力。

---

## 功能特性

### 媒体服务器与云盘

- **Emby 接入**：URL 规范化（自动补全 `http://`、兼容反代子路径）、`X-Emby-Authorization` 统一鉴权头、`AuthenticateByName` 登录、Direct Play 零转码直连播放与两级降级（`PlaybackInfo` → `Item` 详情 → 拼接直链）
- **HLS 索引规范化**：针对缺少 `#EXT-X-PLAYLIST-TYPE:VOD` / `#EXT-X-ENDLIST` 的 `.m3u8` 源在客户端注入并临时落盘，修复无法任意 Seek 的问题，并自动选择最高码率变体
- **外挂字幕与进度回传**：解析 Emby 外挂字幕列表并生成直链（`subrip` → `srt`）；起播 / 每 15 秒 / 停止时回传会话进度
- **百度网盘接入**：OAuth 目录授权（`show_dir=1` + 系统浏览器 + 本地回环回调），令牌写入 `flutter_secure_storage` 并支持自动刷新；按媒体库目录类型（影视 / 电子书 / 音乐 / 混合）定向扫描，避免全盘递归
- **多源管理**：服务器列表支持添加 / 编辑 / 删除 / 切换与连接状态可视化；百度网盘支持目录绑定管理与扫描进度面板

### 影视浏览与刮削

- **首页**：自动轮播 Hero 头图（透明 Logo/标题、评分/年份/时长元信息、规格徽章、`继续播放` + `详情` 按钮）、继续观看卡片、媒体库入口、骨架屏加载
- **媒体库 / 搜索 / 详情**：响应式 3 列海报网格、分页加载与排序弹层；全局防抖搜索（兼容影视与音乐结果）；详情页支持头图回退、简介、演职员、季/集切换与相关推荐
- **TMDB 自动刮削**：支持电影与剧集（标题归一化相似度 + 年份加权），自动补全海报、背景图、Logo、简介、评分、演职员与分集标题/剧照；支持 v3 API Key 与 v4 Read Access Token，可自定义 API / 图片域名反代

### 视频播放器

- **硬解模式**：硬件解码（直出 `auto-safe`）/ 硬件解码（兼容拷贝 `auto-copy-safe`）/ 软件解码（`no`）
- **沉浸式全屏与手势**：隐藏系统栏 + `wakelock_plus` 防息屏；移动端支持左右滑动精细 Seek、右侧上下滑动音量、长按 2.0x 快进
- **控制层与面板**：3 秒自动隐藏、画面比例循环、解码信息 HUD（硬解状态、编码、分辨率、帧率、码率等）、选集 / 字幕 / 音轨 / 倍速面板、敏感信息过滤的错误卡片与重试
- **桌面快捷键**：见下方操作表

### 电子书与漫画阅读

- **书架**：绑定「电子书」或「混合」类型目录，定向扫描 `.mobi` / `.azw` / `.prc` / `.azw3`，支持筛选（漫画 / 文字书）、封面与进度展示、本地缓存管理
- **解析与渲染**：基于 `kindle_unpack` 与自研 `KindleBookParser` / `ChapterHtmlParser`，自动区分图片漫画与文字电子书
- **文字阅读器**：自定义 XHTML 块级排版、主题配色 / 字号 / 行距 / 衬线设置、目录跳转、章节进度记忆与文本选择
- **漫画阅读器**：基于 `photo_view` 与 `PageFlipGallery`，支持缩放平移、横向翻页（含日漫右到左）、双页、纵向连续滚动、页码滑块与缩略图跳页

### 音乐播放器

- **网盘音频流式播放**：基于 `categorylist`（`category=2`）分页扫描 MP3 / FLAC / WAV / M4A / OGG / APE 等格式，配合 `LocalAudioProxy` 本地 Range 代理转发并处理 dlink 过期重试
- **边听边缓存**：`AudioCacheManager` 按连续前缀落盘缓存（支持离线回放与重启复用），可配置容量上限与 LRU 淘汰
- **元数据与歌词**：Range 探测文件内嵌标签 / 封面 / 歌词优先，按需懒加载同目录 `.lrc` / 封面，缺失字段自动走在线刮削链（网易云 → QQ 音乐 → LRCLIB），支持手动匹配纠错
- **完整听歌体验**：歌曲 / 专辑 / 歌手浏览、专辑与歌手详情、我喜欢 / 最近播放 / 已缓存 / 自定义歌单、全屏正在播放（封面 + 逐行高亮/点击跳转/翻译歌词）、全局迷你播放条、队列管理、随机/循环与音乐设置页
- **后台媒体控制**：集成 `audio_service` + `audio_session`，配置 Android 前台服务/通知权限与 iOS `UIBackgroundModes: audio`

### UI 与设置体系

- **深色影院主题**：背景 `#07090E`、主色 `#FF7A2F`、金色点缀 `#FBBF24`，统一毛玻璃控件与骨架屏/空态组件
- **自适应导航**：移动端底部 5 标签导航（首页 / 书架 / 音乐 / 服务器 / 设置），桌面端侧边栏；`/search` 为独立搜索路由，`/music/now`、`/reader/:id`、`/player/:id` 等为根级沉浸页面
- **设置子页面**：已拆分为「播放设置 / 阅读设置 / 音乐设置 / 刮削与元数据 / 关于」独立子页

---

## 支持平台

| 平台 | 状态 | 说明 |
| :--- | :--- | :--- |
| Android | ✅ 已验证 | 真机完整验证（Emby / 百度网盘 / TMDB 刮削 / 电子书阅读 / 音乐流式与后台播放） |
| iOS | 🧩 工程已配置 | 已配置 ATS 允许 HTTP 明文、VideoToolbox 硬解与 `UIBackgroundModes: audio`，待真机回归 |
| macOS | 🧩 工程已配置 | 已配置网络客户端权限、VideoToolbox 硬解，待在 Xcode 验证 |
| Windows | 🧩 工程已配置 | D3D11VA / DXVA2 自动选择，需在 Windows 环境构建验证 |
| Linux / Web | ❌ 未支持 | 当前工程未包含对应平台目录 |

---

## 技术栈

| 层级 | 选型 | 说明 |
| :--- | :--- | :--- |
| 跨平台框架 | Flutter（Dart SDK `^3.14.4`） | 一套代码覆盖 Android / iOS / Windows / macOS |
| 播放内核 | `media_kit` + `media_kit_video` + `media_kit_libs_video` | libmpv + FFmpeg，四端原生硬解、libass 字幕、音频流播放 |
| 后台音频 | `audio_service` + `audio_session` | 系统媒体会话、通知栏/锁屏控制、音频焦点管理 |
| 状态管理 | `flutter_riverpod` 3.x | 强类型 Provider，管理多源、播放、阅读、音乐与刮削状态 |
| 路由导航 | `go_router` 18.x | `StatefulShellRoute` 五分支导航 + 独立沉浸式路由 |
| 网络请求 | `dio` 5.x | 统一拦截器、认证头、Range 流与超时降级 |
| 存储与安全 | `shared_preferences` / `flutter_secure_storage` / `path_provider` | 配置与索引、百度 OAuth 令牌安全存储、书籍/音频缓存目录 |
| 电子书解析 | `kindle_unpack` / `html` / `photo_view` | MOBI/AZW3 解包、XHTML 块解析、漫画缩放浏览 |
| 图片与工具 | `cached_network_image` / `url_launcher` / `wakelock_plus` / `uuid` | 图片缓存、浏览器授权跳转、防息屏、设备标识 |

---

## 项目结构

```text
lib/
├── main.dart                          # 启动入口：系统栏、MediaKit、LocalStorage、AudioService 初始化
├── core/
│   ├── storage/local_storage.dart     # 服务器、设备 ID、播放/阅读/音乐设置、搜索记录持久化
│   ├── theme/app_theme.dart           # 深色影院主题与 SystemUiOverlayStyle
│   └── utils/formatters.dart          # 时长、码率、文件大小、Ticks 转换
├── domain/
│   ├── baidupan/media_name_parser.dart# 影视文件名解析（标题/年份/季集/技术标签）
│   ├── ebooks/                        # 电子书模型、文档结构、云盘电子书源抽象
│   ├── models/                        # ServerConfig / CloudLibrary / MediaItem / PlaybackInfo / 设置模型
│   ├── music/                         # 音乐模型、路径解析、LRC 歌词解析、MusicSource 抽象
│   ├── player/player_engine.dart      # 播放引擎抽象接口（EngineTrack / DecoderStats）
│   ├── providers/media_server_provider.dart # 媒体服务器抽象接口
│   └── scraping/                      # 刮削条目模型与标题匹配打分
├── data/
│   ├── baidupan/                      # 百度 OAuth、Token 管理/安全存储、Client、Provider、电子书源
│   ├── cloud/cloud_ebook_source_factory.dart # 云盘电子书源工厂
│   ├── ebooks/                        # Kindle 解包解析、XHTML 块解析、书架服务、书籍缓存
│   ├── emby/emby_provider.dart        # Emby API 实现：鉴权、浏览、播放信息、进度回传
│   ├── music/                         # 百度音乐源、标签读取、本地 Range 代理、缓存、刮削、后台控制
│   ├── player_mpv/                    # media_kit 实现与 HLS 索引规范化
│   └── scraping/                      # TMDB 客户端、配置、刮削编排与缓存
└── features/
    ├── app_providers.dart             # Riverpod 全局 Provider
    ├── router.dart                    # go_router 五分支导航与自适应主壳
    ├── baidu/                         # 授权弹层、目录媒体库绑定管理、扫描进度面板
    ├── detail/                        # 电影/剧集详情
    ├── ebooks/                        # 书架、阅读器宿主、文字阅读器、漫画阅读器、翻页画廊
    ├── home/                          # 首页 Hero、继续观看、媒体库入口
    ├── library/                       # 媒体库网格、分页、排序弹层
    ├── music/                         # 音乐首页、详情/列表、正在播放、迷你条、队列、歌曲信息、设置
    ├── player/                        # 视频硬解播放页
    ├── search/                        # 全局搜索（影视 + 音乐）
    ├── servers/                       # 服务器与云盘管理
    ├── settings/                      # 设置主页及播放/阅读/刮削/关于子页
    └── widgets/                       # 毛玻璃控件、海报/续播卡片、横向列表、骨架屏

test/                                  # 15 个测试文件，179 项单元测试与 Widget 测试
```

---

## 凭证注入（百度网盘与 TMDB）

百度网盘 `BAIDU_APP_KEY` / `BAIDU_SECRET_KEY` / `BAIDU_REDIRECT_URI` 与 `TMDB_API_KEY` 在编译期通过 `--dart-define` 读取（默认文件 `.secrets.local.json` 已在 `.gitignore` 中忽略，**不会入库**）。

推荐使用 `--dart-define-from-file` 一次性注入：

```bash
# 运行
flutter run --dart-define-from-file=.secrets.local.json

# 构建 debug APK 并安装
flutter build apk --debug --dart-define-from-file=.secrets.local.json
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell monkey -p com.nxplayer.nxplayer -c android.intent.category.LAUNCHER 1
```

> **Android Studio 提示**：在 **Run → Edit Configurations → `main.dart` → Additional run args** 中填入 `--dart-define-from-file=.secrets.local.json`，否则直接点 Run 编出的安装包会提示「未注入百度网盘应用凭证」。  
> `TMDB_API_KEY` 也可在 App 内 **设置 → 刮削与元数据** 中运行时配置（优先于构建期注入）。

---

## 快速开始

### 环境要求

- Flutter SDK（Dart `^3.14.4`）
- Android SDK / Xcode / Visual Studio（按目标平台准备）
- 可访问的 Emby 服务器（`http://<host>:8096`）和/或百度网盘开放平台个人应用凭证

### 常用命令

```bash
flutter pub get

# 运行（带凭证注入）
flutter run --dart-define-from-file=.secrets.local.json

# 发布包
flutter build apk --release --dart-define-from-file=.secrets.local.json

# 代码质量与测试
flutter analyze
flutter test
```

### 平台配置要点

| 平台 | 硬解后端 (`hwdec`) | 已配置项 |
| :--- | :--- | :--- |
| Android | `mediacodec` / `mediacodec-copy` | `INTERNET`、`WAKE_LOCK`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK`、`POST_NOTIFICATIONS`、`usesCleartextTraffic="true"`、`AudioService`、`MediaButtonReceiver` |
| iOS | `videotoolbox` | `NSAppTransportSecurity` 允许明文 HTTP、`UIBackgroundModes: audio` |
| macOS | `videotoolbox` | `com.apple.security.network.client` 等 entitlements |
| Windows | `d3d11va` / `dxva2` | 默认允许局域网访问 |

> 设置页可切换硬解模式：`auto-safe`（直出，推荐）/ `auto-copy-safe`（兼容拷贝，适配花屏/绿屏设备）/ `no`（软件解码兜底）。  
> 网络预读缓存默认 64 MB，可选 32 / 64 / 128 / 256 MB；默认倍速可选 0.5x / 0.75x / 1.0x / 1.25x / 1.5x / 2.0x。

---

## 播放器操作

### 桌面快捷键

| 按键 | 功能 |
| :--- | :--- |
| `Space` / `K` | 播放 / 暂停 |
| `←` / `→` | 快退 / 快进 10 秒（按住 `Shift` 为 30 秒） |
| `↑` / `↓` | 音量 ±5% |
| `M` | 静音切换 |
| `C` | 循环画面比例 |
| `I` | 显示 / 隐藏解码信息 HUD |
| `A` / `S` | 打开音轨 / 字幕面板 |
| `N` / `P` | 下一集 / 上一集 |
| `Esc` | 退出播放 |

### 移动端手势

| 手势 | 功能 |
| :--- | :--- |
| 点击画面 | 显示 / 隐藏控制层（播放中 3 秒自动隐藏） |
| 左右滑动 | 精细 Seek（横跨全屏约 120 秒） |
| 右半屏上下滑动 | 调节音量 |
| 长按画面 | 2.0x 快进，松开恢复原倍速 |

---

## 测试与质量基线

```bash
flutter analyze
flutter test
```

当前共 **179 项测试**（15 个文件），全部通过：

- **基础与 Emby**：`test/models_test.dart` (5)、`test/emby_provider_test.dart` (15)、`test/hls_manifest_normalizer_test.dart` (5)、`test/widget_test.dart` (2)
- **百度网盘与刮削**：`test/baidu_pan_test.dart` (23)、`test/cloud_library_test.dart` (8)、`test/baidu_library_sheet_test.dart` (3)、`test/scraping_test.dart` (22)
- **电子书与漫画**：`test/ebook_models_test.dart` (26)、`test/kindle_parser_test.dart` (12)、`test/chapter_html_parser_test.dart` (14)、`test/ebook_library_service_test.dart` (7)、`test/page_flip_gallery_test.dart` (5)
- **音乐与设置**：`test/music_test.dart` (28)、`test/settings_page_test.dart` (4)

质量基线：`flutter analyze` 当前 **0 errors / 0 warnings**（仅 42 条 info 提示：39 条 `package:flutter/material.dart` 弃用提示、2 条 `cacheExtent` 弃用提示、1 条 `prefer_initializing_formals`）。

---

## 设计规范速览

| Token | 值 | 用途 |
| :--- | :--- | :--- |
| `background` | `#07090E` | 页面背景 |
| `surface` / `surfaceHigh` / `surfaceHighest` | `#11141C` / `#1A1F2B` / `#232938` | 卡片 / 弹层 / 浮层 |
| `primary` / `primarySoft` | `#FF7A2F` / `#FF9A5C` | 主操作、选中态、进度条 |
| `accentGold` | `#FBBF24` | 评分、提醒 |
| `textPrimary` / `textSecondary` / `textTertiary` | `#F5F7FA` / `#8E95A5` / `#646B7D` | 文本层级 |
| `border` / `borderStrong` | `rgba(255,255,255,0.08)` / `0.14` | 描边 |
| `danger` / `success` | `#EF4444` / `#22C55E` | 错误 / 成功状态 |

---

## 已知限制与路线图

- 影视数据源当前支持 Emby 与百度网盘；Jellyfin / Plex / WebDAV / SMB 为预留扩展点
- 音乐数据源当前仅支持百度网盘；`EmbyMusicSource`（Emby 音乐库）待接入
- Android 已真机验证；iOS / macOS / Windows 工程已配置但尚未在对应真机完成回归
- 视频播放尚缺屏幕亮度手势、横竖屏自动切换、片头片尾跳过、TV/遥控器导航
- 电子书当前支持 `.mobi` / `.azw` / `.prc` / `.azw3`，后续可扩展 EPUB / PDF

更详细的阶段规划、技术决策与进度见 [计划.md](计划.md)。
