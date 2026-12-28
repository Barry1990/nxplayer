# nxplayer

> 对标 Infuse / VidHub 的跨平台 Emby 播放器：Flutter 客户端 + libmpv（media_kit）原生硬解直连播放。

nxplayer 采用「一套 Flutter 代码 + 客户端硬解」方案，完整跑通 Emby 的浏览、搜索、详情与 Direct Play（直连零转码）播放，并在客户端实现硬件解码、内封/外挂字幕、多音轨切换、断点续播与进度回传。架构层通过抽象接口预留多源（Jellyfin / Plex / WebDAV / SMB）与多播放内核扩展能力。

---

## 功能特性

### 媒体服务器

- **Emby 接入**：URL 规范化（自动补全 `http://`、兼容反代子路径）、`X-Emby-Authorization` 统一鉴权头、`AuthenticateByName` 登录
- **多服务器管理**：添加 / 编辑 / 删除 / 切换，当前连接状态可视化
- **直连播放**：`POST /Items/{itemId}/PlaybackInfo` 获取 Direct Play 直链，libmpv 直接拉流硬解，服务端零转码；接口超时/异常时自动降级（读取 Item 详情 → 拼接直链）
- **HLS 索引规范化**：针对缺少 `#EXT-X-PLAYLIST-TYPE:VOD` / `#EXT-X-ENDLIST` 的 `.m3u8` 源在客户端注入并临时落盘，修复无法任意 Seek 的问题，并自动选择最高码率变体
- **外挂字幕**：解析 Emby 外挂字幕列表并生成直链（`subrip` → `srt` 归一化）
- **播放进度**：起播 / 每 15 秒 / 停止时回传会话进度，支持断点续播

### 浏览与发现

- **首页**：自动轮播 Hero 头图（透明 Logo/标题、评分/年份/时长元信息、1080P/HEVC 等规格徽章、`继续播放` + `详情` 按钮）、继续观看卡片（剩余时长、进度条）、媒体库入口、骨架屏加载
- **媒体库**：响应式海报网格（移动端 3 列）、分页加载、排序（底部弹层，选中态高亮）、空态/加载态
- **搜索**：350ms 防抖全局搜索、最近搜索本地记录（可单项删除/清空）、结果网格、空态提示
- **详情页**：头图 + 海报回退、剧情简介、演职人员横向列表、规格徽章、剧集选季/选集（已播标记、进度）、相关推荐

### 播放器

- **硬解模式**：硬件解码（直出 `auto-safe`）/ 硬件解码（兼容拷贝 `auto-copy-safe`）/ 软件解码（`no`），设置页可切换
- **沉浸式全屏**：进入播放页自动隐藏系统栏 + `wakelock_plus` 防息屏，退出恢复
- **移动端手势**：左右滑动精细 Seek（全屏约 120 秒）、右侧上下滑动调节音量、长按 2.0x 快进（松开恢复）
- **控制层**：3 秒自动隐藏、进度条拖拽、10 秒快退/快进、上一集/下一集、画面比例循环（自适应 / 填充 / 16:9 / 4:3）、解码信息 HUD（硬解状态、封装格式、可跳转、分辨率、帧率、码率等）
- **面板**：选集（分集剧照、当前集高亮与播放指示、已播标记）、字幕（内封/关闭/Emby 外挂，默认轨道自动高亮）、音轨（默认轨道自动高亮）、倍速（0.5x–2.0x）
- **异常处理**：缓冲中提示、错误友好化（过滤 URL 与 `api_key` 等敏感参数）+ 返回/重试按钮
- **桌面快捷键**（见下表）

### UI 设计体系

- 深色影院主题：背景 `#07090E`、主色 `#FF7A2F`、金色点缀 `#FBBF24`，统一圆角/描边/字级
- 毛玻璃控件 `GlassSurface` / `GlassPillButton` / `GlassIconButton`，底部导航为毛玻璃通栏
- 移动端 / 桌面端自适应布局（移动端底部导航，桌面端侧边栏；桌面内容限宽居中）
- 图片加载统一走 `cached_network_image` 并附带尺寸裁剪参数；背景图加载失败时自动回退到海报
- 骨架屏 `ShimmerBox` / `HomeSkeleton` / `PosterGridSkeleton` 与统一空态组件 `EmptyStateView`

---

## 支持平台

| 平台 | 状态 | 说明 |
| :--- | :--- | :--- |
| Android | ✅ 已验证 | 真机完整验证通过（浏览 / 搜索 / 详情 / 直连硬解播放 / 字幕音轨切换） |
| iOS | 🧩 工程已配置 | 已配置 ATS 允许 HTTP 明文、VideoToolbox 硬解，待在 Xcode 真机验证 |
| macOS | 🧩 工程已配置 | 已配置网络客户端权限、VideoToolbox 硬解，待在 Xcode 验证 |
| Windows | 🧩 工程已配置 | D3D11VA / DXVA2 自动选择，需在 Windows 环境构建验证 |
| Linux / Web | ❌ 未支持 | 当前工程未包含对应平台目录 |

---

## 技术栈

| 层级 | 选型 | 说明 |
| :--- | :--- | :--- |
| 跨平台框架 | Flutter（Dart SDK `^3.14.4`） | 一套代码覆盖 Android / iOS / Windows / macOS |
| 播放内核 | `media_kit` + `media_kit_video` + `media_kit_libs_video` | libmpv + FFmpeg，四端原生硬解、libass 字幕、网络预读缓冲 |
| 状态管理 | `flutter_riverpod` 3.x | 强类型 Provider，管理服务器列表、播放设置、媒体数据 |
| 路由导航 | `go_router` 18.x | `StatefulShellRoute` 四分支底部导航 + 二级路由 |
| 网络请求 | `dio` 5.x | 统一拦截器注入 Emby 认证头、超时与降级处理 |
| 本地持久化 | `shared_preferences` | 服务器配置、激活服务器、设备 ID、播放器设置、最近搜索 |
| 图片缓存 | `cached_network_image` | 海报 / 背景图缓存与尺寸裁剪 |
| 防息屏 | `wakelock_plus` | 播放期间保持屏幕常亮 |
| 设备标识 | `uuid` | 生成持久化 `DeviceId`，保持 Emby 会话稳定 |

> 业务层通过 `PlayerEngine` 抽象隔离 `media_kit`，未来可替换为原生内核（如 AVPlayer / KSPlayer）而不影响 UI 与服务器逻辑。

---

## 项目结构

```text
lib/
├── main.dart                          # 启动入口：系统栏、MediaKit、LocalStorage 初始化
├── core/
│   ├── storage/local_storage.dart     # 服务器、设备 ID、播放设置、最近搜索持久化
│   ├── theme/app_theme.dart           # 深色影院主题与 SystemUiOverlayStyle
│   └── utils/formatters.dart          # 时长、码率、文件大小、Ticks 转换
├── domain/
│   ├── models/
│   │   ├── server_config.dart         # 服务器类型与配置（Emby 及预留类型）
│   │   ├── media_item.dart            # 媒体库/电影/剧集/季/集模型
│   │   ├── playback_info.dart         # 播放地址、媒体源、音轨、字幕轨
│   │   └── player_settings.dart       # 硬解模式、缓存大小、默认倍速
│   ├── providers/media_server_provider.dart  # 媒体服务器抽象接口
│   └── player/player_engine.dart      # 播放引擎抽象接口（EngineTrack / DecoderStats）
├── data/
│   ├── emby/emby_provider.dart        # Emby API 实现：鉴权、浏览、播放信息、进度回传
│   └── player_mpv/
│       ├── mpv_player_engine.dart     # media_kit / libmpv 实现
│       └── hls_manifest_normalizer.dart # HLS 索引规范化与变体选择
└── features/
    ├── app_providers.dart             # Riverpod 全局 Provider（服务器、设置、媒体服务器实例）
    ├── router.dart                    # go_router 路由与响应式主壳（底部导航 / 侧边栏）
    ├── home/home_page.dart            # 首页 Hero、继续观看、媒体库入口
    ├── library/library_page.dart      # 媒体库网格、分页、排序弹层
    ├── search/search_page.dart        # 防抖搜索、最近搜索、结果网格
    ├── detail/item_detail_page.dart   # 详情、季/集、演职员、相关推荐
    ├── player/player_page.dart        # 播放页：控制层、手势、面板、HUD、进度回传
    ├── servers/server_list_page.dart  # 服务器列表与添加弹层
    ├── settings/settings_page.dart    # 硬解、缓存、默认倍速、服务器入口
    └── widgets/
        ├── glass_surface.dart         # 毛玻璃容器/胶囊按钮/圆形图标按钮
        ├── poster_card.dart           # PosterCard / ResumeCard（含海报回退）
        ├── horizontal_carousel.dart   # 横向滚动列表
        └── skeleton.dart              # 骨架屏与 EmptyStateView

test/                                  # 单元测试（模型、EmbyProvider、HLS 规范化、格式化工具）
```

### 核心抽象

1. **`MediaServerProvider`**：`authenticate`、`getLibraries`、`getResumeItems`、`getLatestItems`、`getItems`、`searchItems`、`getSimilarItems`、`getItemDetail`、`getSeasons`、`getEpisodes`、`getPlaybackInfo`、`reportPlaybackStart/Progress/Stopped`。
2. **`PlayerEngine`**：打开流、播放/暂停、Seek、倍速、音量、释放；切换内封音轨/字幕与加载外挂字幕；暴露播放状态、缓冲、位置等 Stream 以及 `DecoderStats`（`hwdec-current`、编码、分辨率、帧率、码率、可跳转状态）。

### 数据流

```text
UI (ConsumerWidget)
  └─ ref.watch(app_providers)
       ├─ activeServerProvider → serverListProvider + activeServerIdProvider + LocalStorage
       ├─ mediaServerProvider  → EmbyProvider（Dio + X-Emby-Authorization）
       └─ playerSettingsProvider → LocalStorage
PlayerPage → PlayerEngine (MpvPlayerEngine) → media_kit → libmpv / FFmpeg
```

---

## Emby 直连播放流程

1. **URL 规范化**：去除末尾 `/`，兼容 `http://ip:8096` 与 `https://domain.com/emby` 子路径反代。
2. **统一认证头**：
   ```text
   X-Emby-Authorization: MediaBrowser Client="nxplayer", Device="<Platform>", DeviceId="<UUID>", Version="<Version>", Token="<Token>"
   ```
3. **登录鉴权**：`POST /Users/AuthenticateByName`。
4. **获取播放信息**：`POST /Items/{itemId}/PlaybackInfo`，携带直连优先的 `DeviceProfile`（`EnableDirectPlay / EnableDirectStream / EnableTranscoding`）。
   - 失败时降级：`GET /Users/{userId}/Items/{itemId}` 读取 `MediaSources`；仍失败则直接拼接直链交给 libmpv。
5. **直链构造**：`/Videos/{itemId}/stream?static=true&MediaSourceId={sourceId}&api_key={token}`（HLS 片源优先 `TranscodingUrl`，并经 `HlsManifestNormalizer` 规范化后播放）。
6. **外挂字幕**：`/Videos/{itemId}/{mediaSourceId}/Subtitles/{index}/Stream.{codec}?api_key={token}`。
7. **进度回传**：
   - 起播：`POST /Sessions/Playing`
   - 播放中（每 15 秒）：`POST /Sessions/Playing/Progress`
   - 停止/退出：`POST /Sessions/Playing/Stopped`
8. **图片裁剪**：海报附加 `?maxWidth=400&quality=85`，背景图附加 `?maxWidth=1280&quality=85`。

---

## 百度网盘与 TMDB 刮削

### 百度网盘媒体源

- 通过 OAuth 目录授权（`show_dir=1`）只扫描用户选定的目录，令牌存入安全存储，过期自动刷新。
- 目录扫描结果与播放进度缓存在本地（`nxplayer_baidu_cache_<serverId>` / `nxplayer_baidu_progress_<serverId>`），首页/媒体库/搜索/详情/播放器复用统一 `MediaServerProvider` 抽象。
- 文件名解析（`lib/domain/baidupan/media_name_parser.dart`）提取标题、年份、季集与技术标签，电影与剧集自动分组。
- 播放时按批获取 `dlink` 直链，携带 `User-Agent: pan.baidu.com` 与 Range 请求，支持 SVIP 加速。

### TMDB 刮削

- 支持电影 + 剧集：搜索匹配（归一化标题相似度 + 年份加权，阈值 0.68）→ 详情 → 演职员 → 季/集信息，自动落到海报、背景图、Logo、简介、标签、评分、类型、演职员与分集标题/剧照。
- 认证支持 v3 API Key（查询参数）或 v4 Read Access Token（`Authorization: Bearer`）；可在 **设置 → 刮削与元数据** 中填写，也可通过 `--dart-define=TMDB_API_KEY=...` 注入。
- 默认接口域名为 `https://api.tmdb.org/3`（国内移动网络可直连），图片域名 `https://image.tmdb.org/t/p`；两者均可在设置页改为自定义反代（`TMDB_API_BASE` / `TMDB_IMAGE_BASE` 或运行时覆盖）。
- 刮削结果按媒体源缓存在本地（`nxplayer_scrape_cache_<serverId>`），匹配结果有效期 30 天，未识别条目 7 天后自动重试；首页加载后自动后台刮削，完成后自动刷新首页/详情/选集/相似推荐。
- 设置页提供：配置 Key、重新刮削全部、自定义域名、清除刮削缓存。

```bash
# 从 .secrets.local.json 注入百度与 TMDB 凭证（文件不入库）
flutter build apk --debug \
  --dart-define=BAIDU_APP_KEY=... \
  --dart-define=BAIDU_SECRET_KEY=... \
  --dart-define=BAIDU_REDIRECT_URI=http://127.0.0.1:18080/baidu/callback \
  --dart-define=TMDB_API_KEY=...
```

---

## 快速开始

### 环境要求

- Flutter SDK（Dart `^3.14.4`）
- Android SDK / Xcode / Visual Studio（按目标平台准备）
- 可访问的 Emby 服务器（`http://<host>:8096`）

### 安装与运行

```bash
flutter pub get

# 运行（连接真机或模拟器）
flutter run

# Android 真机调试包
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell monkey -p com.nxplayer.nxplayer -c android.intent.category.LAUNCHER 1

# 发布包
flutter build apk --release

# 代码质量与测试
flutter analyze
flutter test
```

### 平台配置要点

| 平台 | 硬解后端 (`hwdec`) | 已配置项 |
| :--- | :--- | :--- |
| Android | `mediacodec` / `mediacodec-copy` | `INTERNET` 权限、`usesCleartextTraffic="true"` |
| iOS | `videotoolbox` | `NSAppTransportSecurity` 允许明文 HTTP |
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

## 测试

```bash
flutter test
```

当前共 27 项测试，全部通过。覆盖范围：

- `test/models_test.dart`：`ServerConfig` / `PlayerSettings` JSON 往返、范围钳制、`MediaItem.shouldResume`
- `test/emby_provider_test.dart`：URL 规范化、认证头、直链与外挂字幕 URL 构造、JSON 解析、`PlaybackInfo` 降级链路
- `test/hls_manifest_normalizer_test.dart`：HLS 识别、VOD/ENDLIST 注入、相对路径与 `api_key` 补全、最高码率变体选择
- `test/widget_test.dart`：时长 / 码率等格式化工具

质量基线：`flutter analyze` 当前 0 errors、0 warnings（仅保留 Flutter SDK 关于 `material.dart` 导入的 14 条 `deprecated_member_use` info 提示）。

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

- 当前仅实现 Emby 数据源；Jellyfin / Plex / WebDAV / SMB 为预留扩展点
- Android 已真机验证；iOS / macOS / Windows 工程已配置但尚未在对应真机完成回归
- 尚未集成系统媒体控制中心、屏幕亮度手势、TV/遥控器导航
- 临时认证 Token 仍存储于 `shared_preferences`，后续计划升级 `flutter_secure_storage`

更详细的阶段规划与进度见 [计划.md](计划.md)。
