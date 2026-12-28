import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/local_storage.dart';
import '../data/baidupan/baidu_config.dart';
import '../data/baidupan/baidu_oauth.dart';
import '../data/baidupan/baidu_pan_provider.dart';
import '../data/baidupan/baidu_token_store.dart';
import '../data/emby/emby_provider.dart';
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
    for (final server in removed) {
      if (server.type == ServerType.baiduPan) {
        try {
          await ref.read(baiduTokenStoreProvider).delete(server.id);
        } catch (_) {
          // 安全存储异常不阻塞删除
        }
        await storage.clearBaiduCache(server.id);
        await storage.clearBaiduProgress(server.id);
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

final mediaServerProvider = Provider<MediaServerProvider?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null || !server.isAuthenticated) return null;
  final deviceId = ref.watch(deviceIdProvider);

  switch (server.type) {
    case ServerType.emby:
      return EmbyProvider(config: server, deviceId: deviceId);
    case ServerType.baiduPan:
      return createBaiduPanProvider(
        config: server,
        storage: ref.watch(localStorageProvider),
        tokenStore: ref.watch(baiduTokenStoreProvider),
        oauth: ref.watch(baiduOAuthProvider),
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

  return HomeFeedData(
    resumeItems: resumeItems,
    libraries: libraries,
    latestByLibrary: Map.fromEntries(latestEntries),
  );
});

final itemDetailProvider =
    FutureProvider.family<MediaItem, String>((ref, itemId) async {
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) {
    throw StateError('尚未连接媒体服务器');
  }
  return provider.getItemDetail(itemId);
});

final seasonsProvider =
    FutureProvider.family<List<MediaItem>, String>((ref, seriesId) async {
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) return [];
  return provider.getSeasons(seriesId);
});

final episodesProvider = FutureProvider.family<List<MediaItem>,
    ({String seriesId, String? seasonId})>((ref, args) async {
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) return [];
  return provider.getEpisodes(
    seriesId: args.seriesId,
    seasonId: args.seasonId,
  );
});

final similarItemsProvider =
    FutureProvider.family<List<MediaItem>, String>((ref, itemId) async {
  final provider = ref.watch(mediaServerProvider);
  if (provider == null) return [];
  return provider.getSimilarItems(itemId, limit: 12);
});
