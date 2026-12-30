import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/storage/hls_key_store.dart';
import '../core/storage/local_storage.dart';
import '../data/baidupan/baidu_config.dart';
import '../data/baidupan/baidu_oauth.dart';
import '../data/baidupan/baidu_pan_provider.dart';
import '../data/baidupan/baidu_token_store.dart';
import '../data/baidupan/local_hls_proxy.dart';
import '../data/ebooks/book_cache_manager.dart';
import '../data/emby/emby_provider.dart';
import '../data/music/music_catalog_store.dart';
import '../data/scraping/scrape_store.dart';
import '../data/scraping/tmdb_config.dart';
import '../domain/models/media_item.dart';
import '../domain/models/player_settings.dart';
import '../domain/models/server_config.dart';
import '../domain/providers/media_server_provider.dart';

final localStorageProvider = Provider<LocalStorage>((ref) {
  throw UnimplementedError('localStorageProvider must be overridden in main()');
});

final deviceIdProvider = Provider<String>((ref) {
  return ref.watch(localStorageProvider).getOrCreateDeviceId();
});

/// 运行时读取应用版本号，与 pubspec.yaml 保持单一来源。
final appVersionProvider = FutureProvider<String>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    if (info.version.isEmpty) return '1.0.0';
    return info.buildNumber.isNotEmpty
        ? '${info.version} (${info.buildNumber})'
        : info.version;
  } catch (_) {
    return '1.0.0';
  }
});

class ServerListNotifier extends Notifier<List<ServerConfig>> {
  @override
  List<ServerConfig> build() {
    return ref.watch(localStorageProvider).loadServers();
  }

  Future<void> upsertServer(ServerConfig server) async {
    final current = [...state];
    final idx = current.indexWhere((s) => s.id == server.id);
    if (idx >= 0) {
      current[idx] = server;
    } else {
      current.add(server);
    }
    state = current;
    await ref.read(localStorageProvider).saveServers(current);
  }

  Future<void> removeServer(String serverId) async {
    final removed = state.where((s) => s.id == serverId).toList();
    final updated = state.where((s) => s.id != serverId).toList();
    state = updated;
    await ref.read(localStorageProvider).saveServers(updated);

    // 清理百度网盘令牌与本地缓存/进度
    final storage = ref.read(localStorageProvider);
    final cacheManager = BookCacheManager();
    for (final server in removed) {
      if (server.type == ServerType.baiduPan) {
        try {
          await ref.read(baiduTokenStoreProvider).delete(server.id);
        } catch (_) {
          // 安全存储异常不阻塞删除
        }
        await storage.clearBaiduCache(server.id);
        await storage.clearBaiduProgress(server.id);
        await storage.clearScrapeCache(server.id);
        await storage.clearCloudLibraries(server.id);
      }
      // 清理该服务器的电子书书架目录、阅读进度与本地解析缓存
      await storage.clearEbookCatalog(server.id);
      await storage.clearEbookProgress(server.id);
      try {
        await cacheManager.deleteServer(server.id);
      } catch (_) {
        // 缓存目录清理失败不阻塞删除
      }
      // 清理该服务器的音乐目录、歌词/封面与音频缓存
      try {
        await MusicCatalogStore().deleteServer(server.id);
      } catch (_) {
        // 音乐缓存清理失败不阻塞删除
      }
    }

    final activeId = ref.read(activeServerIdProvider);
    if (activeId == serverId) {
      final fallbackId = updated.isNotEmpty ? updated.first.id : null;
      await ref.read(activeServerIdProvider.notifier).selectServer(fallbackId);
    }
  }
}

final serverListProvider =
    NotifierProvider<ServerListNotifier, List<ServerConfig>>(
  ServerListNotifier.new,
);

class ActiveServerIdNotifier extends Notifier<String?> {
  @override
  String? build() {
    final storage = ref.watch(localStorageProvider);
    final servers = storage.loadServers();
    final savedId = storage.loadActiveServerId();
    if (savedId != null && servers.any((s) => s.id == savedId)) {
      return savedId;
    }
    return servers.isNotEmpty ? servers.first.id : null;
  }

  Future<void> selectServer(String? id) async {
    state = id;
    await ref.read(localStorageProvider).saveActiveServerId(id);
  }
}

final activeServerIdProvider =
    NotifierProvider<ActiveServerIdNotifier, String?>(
  ActiveServerIdNotifier.new,
);

final activeServerProvider = Provider<ServerConfig?>((ref) {
  final servers = ref.watch(serverListProvider);
  final activeId = ref.watch(activeServerIdProvider);
  if (servers.isEmpty) return null;
  if (activeId == null) return servers.first;
  return servers.firstWhere(
    (s) => s.id == activeId,
    orElse: () => servers.first,
  );
});

final baiduConfigProvider = Provider<BaiduConfig>((ref) {
  return BaiduConfig.fromEnv;
});

final baiduTokenStoreProvider = Provider<BaiduTokenStore>((ref) {
  return BaiduTokenStore();
});

final baiduOAuthProvider = Provider<BaiduOAuthService>((ref) {
  return BaiduOAuthService(config: ref.watch(baiduConfigProvider));
});

// ---------------------------------------------------------------------------
// TMDB 刮削配置与状态
// ---------------------------------------------------------------------------

class TmdbSettingsNotifier extends Notifier<TmdbSettings> {
  @override
  TmdbSettings build() {
    final raw = ref.watch(localStorageProvider).loadTmdbSettingsRaw();
    if (raw == null || raw.isEmpty) return const TmdbSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return TmdbSettings.fromJson(decoded);
    } catch (_) {
      // 损坏的设置忽略，回退到构建期配置
    }
    return const TmdbSettings();
  }

  Future<void> update({
    String? apiKey,
    String? apiBase,
    String? imageBase,
  }) async {
    final next = TmdbSettings(
      apiKey: apiKey ?? state.apiKey,
      apiBase: apiBase ?? state.apiBase,
      imageBase: imageBase ?? state.imageBase,
    );
    state = next;
    await ref
        .read(localStorageProvider)
        .saveTmdbSettingsRaw(jsonEncode(next.toJson()));
  }
}

final tmdbSettingsProvider =
    NotifierProvider<TmdbSettingsNotifier, TmdbSettings>(
  TmdbSettingsNotifier.new,
);

final tmdbConfigProvider = Provider<TmdbConfig>((ref) {
  final settings = ref.watch(tmdbSettingsProvider);
  return TmdbConfig.resolve(settings: settings);
});

/// 刮削缓存版本号：后台刮削有更新时递增，驱动 feed/详情刷新。
class ScrapeRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final scrapeRevisionProvider =
    NotifierProvider<ScrapeRevisionNotifier, int>(ScrapeRevisionNotifier.new);

/// 云盘媒体库目录配置版本号：配置变更后递增，驱动服务器卡片摘要刷新。
class CloudLibraryRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final cloudLibraryRevisionProvider =
    NotifierProvider<CloudLibraryRevisionNotifier, int>(
  CloudLibraryRevisionNotifier.new,
);

class ScrapeStatus {
  final bool running;
  final int total;
  final int done;
  final int matched;
  final int notFound;
  final int failed;
  final String? currentTitle;
  final String? error;
  final bool lastRunCompleted;

  const ScrapeStatus({
    this.running = false,
    this.total = 0,
    this.done = 0,
    this.matched = 0,
    this.notFound = 0,
    this.failed = 0,
    this.currentTitle,
    this.error,
    this.lastRunCompleted = false,
  });

  static const idle = ScrapeStatus();
}

/// 后台刮削控制器：自动触发待刮削项，并暴露进度供设置页展示。
class ScrapeStatusNotifier extends Notifier<ScrapeStatus> {
  static const Duration _autoRunCooldown = Duration(minutes: 5);

  bool _running = false;
  String _lastConfigSignature = '';
  DateTime? _lastAutoRunFinishedAt;

  @override
  ScrapeStatus build() => ScrapeStatus.idle;

  Future<void> ensureScraped({bool force = false}) async {
    if (_running) return;
    final config = ref.read(tmdbConfigProvider);
    if (!config.isConfigured) return;
    final provider = ref.read(mediaServerProvider);
    if (provider is! BaiduPanProvider) return;

    final signature = '${provider.config.id}|${config.apiKey}|${config.apiBase}';
    if (signature != _lastConfigSignature) {
      _lastConfigSignature = signature;
      _lastAutoRunFinishedAt = null;
      state = ScrapeStatus.idle;
    }
    if (!provider.hasPendingScrape(force: force)) return;
    // 上一次自动运行有失败或鉴权错误时，不因首页刷新而立即重复重试
    if (!force &&
        state.lastRunCompleted &&
        (state.error != null || state.failed > 0)) {
      return;
    }
    // 自动刮削冷却：避免缺集等边界条件下 scrape -> bump -> homeFeedProvider -> 再次自动刮削 的死循环
    if (!force &&
        _lastAutoRunFinishedAt != null &&
        DateTime.now().difference(_lastAutoRunFinishedAt!) < _autoRunCooldown) {
      return;
    }

    _running = true;
    state = const ScrapeStatus(running: true);
    try {
      final summary = await provider.scrapePending(
        force: force,
        onProgress: (p) {
          state = ScrapeStatus(
            running: true,
            total: p.total,
            done: p.done,
            matched: p.matched,
            notFound: p.notFound,
            failed: p.failed,
            currentTitle: p.currentTitle,
          );
        },
      );
      if (!force) {
        _lastAutoRunFinishedAt = DateTime.now();
      }
      state = ScrapeStatus(
        running: false,
        total: summary.total,
        done: summary.total - summary.failed,
        matched: summary.matched,
        notFound: summary.notFound,
        failed: summary.failed,
        error: summary.error,
        lastRunCompleted: true,
      );
    } catch (e) {
      if (!force) {
        _lastAutoRunFinishedAt = DateTime.now();
      }
      state = ScrapeStatus(
        running: false,
        error: '$e',
        lastRunCompleted: true,
      );
    } finally {
      _running = false;
    }
  }
}

final scrapeStatusProvider =
    NotifierProvider<ScrapeStatusNotifier, ScrapeStatus>(
  ScrapeStatusNotifier.new,
);

final hlsKeyStoreProvider = Provider<HlsKeyStore>((ref) {
  return HlsKeyStore();
});

final localHlsProxyProvider = Provider<LocalHlsProxy>((ref) {
  final proxy = LocalHlsProxy();
  ref.onDispose(() {
    unawaited(proxy.dispose());
  });
  return proxy;
});

final mediaServerProvider = Provider<MediaServerProvider?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null || !server.isAuthenticated) return null;
  final deviceId = ref.watch(deviceIdProvider);

  switch (server.type) {
    case ServerType.emby:
      return EmbyProvider(config: server, deviceId: deviceId);
    case ServerType.baiduPan:
      final storage = ref.watch(localStorageProvider);
      return createBaiduPanProvider(
        config: server,
        storage: storage,
        tokenStore: ref.watch(baiduTokenStoreProvider),
        oauth: ref.watch(baiduOAuthProvider),
        tmdbConfig: ref.watch(tmdbConfigProvider),
        scrapeStore: ScrapeStore(storage: storage, serverId: server.id),
        onScrapeChanged: () => ref.read(scrapeRevisionProvider.notifier).bump(),
        hlsProxy: ref.watch(localHlsProxyProvider),
        hlsKeyStore: ref.watch(hlsKeyStoreProvider),
      );
    case ServerType.jellyfin:
    case ServerType.plex:
    case ServerType.webdav:
    case ServerType.smb:
      // 预留多源扩展点，当前版本先使用 Emby 跑通全流程
      return null;
  }
});

class PlayerSettingsNotifier extends Notifier<PlayerSettings> {
  @override
  PlayerSettings build() {
    return ref.watch(localStorageProvider).loadPlayerSettings();
  }

  Future<void> updateHwDecMode(HwDecMode mode) async {
    final updated = state.copyWith(hwDecMode: mode);
    state = updated;
    await ref.read(localStorageProvider).savePlayerSettings(updated);
  }

  Future<void> updateCacheSizeMb(int cacheSizeMb) async {
    final updated = state.copyWith(cacheSizeMb: cacheSizeMb);
    state = updated;
    await ref.read(localStorageProvider).savePlayerSettings(updated);
  }

  Future<void> updateDefaultSpeed(double speed) async {
    final updated = state.copyWith(defaultSpeed: speed);
    state = updated;
    await ref.read(localStorageProvider).savePlayerSettings(updated);
  }
}

final playerSettingsProvider =
    NotifierProvider<PlayerSettingsNotifier, PlayerSettings>(
  PlayerSettingsNotifier.new,
);

/// 首页数据模型
class HomeFeedData {
  final List<MediaItem> resumeItems;
  final List<MediaLibrary> libraries;
  final Map<String, List<MediaItem>> latestByLibrary;

  const HomeFeedData({
    required this.resumeItems,
    required this.libraries,
    required this.latestByLibrary,
  });
}

final homeFeedProvider = FutureProvider<HomeFeedData?>((ref) async {
  ref.watch(scrapeRevisionProvider);
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) return null;

  final results = await Future.wait([
    provider.getResumeItems(limit: 16),
    provider.getLibraries(),
  ]);

  final resumeItems = results[0] as List<MediaItem>;
  final libraries = results[1] as List<MediaLibrary>;

  final latestEntries = await Future.wait(
    libraries.map((lib) async {
      try {
        final items = await provider.getLatestItems(libraryId: lib.id, limit: 16);
        return MapEntry(lib.id, items);
      } catch (_) {
        return MapEntry(lib.id, const <MediaItem>[]);
      }
    }),
  );

  // 有 TMDB 配置时自动在后台刮削待处理条目，完成后通过 revision 刷新
  if (provider is BaiduPanProvider &&
      ref.read(tmdbConfigProvider).isConfigured) {
    final controller = ref.read(scrapeStatusProvider.notifier);
    Future<void>.microtask(() {
      unawaited(controller.ensureScraped());
    });
  }

  return HomeFeedData(
    resumeItems: resumeItems,
    libraries: libraries,
    latestByLibrary: Map.fromEntries(latestEntries),
  );
});

final itemDetailProvider =
    FutureProvider.family<MediaItem, String>((ref, itemId) async {
  ref.watch(scrapeRevisionProvider);
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) {
    throw StateError('尚未连接媒体服务器');
  }
  return provider.getItemDetail(itemId);
});

final seasonsProvider =
    FutureProvider.family<List<MediaItem>, String>((ref, seriesId) async {
  ref.watch(scrapeRevisionProvider);
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) return [];
  return provider.getSeasons(seriesId);
});

final episodesProvider = FutureProvider.family<List<MediaItem>,
    ({String seriesId, String? seasonId})>((ref, args) async {
  ref.watch(scrapeRevisionProvider);
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) return [];
  return provider.getEpisodes(
    seriesId: args.seriesId,
    seasonId: args.seasonId,
  );
});

final similarItemsProvider =
    FutureProvider.family<List<MediaItem>, String>((ref, itemId) async {
  ref.watch(scrapeRevisionProvider);
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) return [];
  return provider.getSimilarItems(itemId, limit: 12);
});
