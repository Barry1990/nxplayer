import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/music/audio_cache_manager.dart';
import '../../data/music/baidu_music_source.dart';
import '../../data/music/music_catalog_store.dart';
import '../../domain/models/cloud_library.dart';
import '../../domain/models/server_config.dart';
import '../../domain/music/music_models.dart';
import '../../domain/music/music_path_parser.dart';
import '../../domain/music/music_source.dart';
import '../app_providers.dart';

// ---------------------------------------------------------------------------
// 基础依赖
// ---------------------------------------------------------------------------

final musicCatalogStoreProvider = Provider<MusicCatalogStore>((ref) {
  return MusicCatalogStore();
});

/// 当前活跃服务器的音乐来源（支持百度网盘与 Emby）。
final activeMusicSourceProvider = Provider<MusicSource?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null || !server.isAuthenticated) return null;
  return createMusicSource(
    server: server,
    tokenStore: ref.watch(baiduTokenStoreProvider),
    oauth: ref.watch(baiduOAuthProvider),
  );
});

/// 按服务器复用 AudioCacheManager（保证内存索引与节流定时器不丢失）。
class MusicCacheRegistry {
  final MusicCatalogStore store;
  final Map<String, AudioCacheManager> _managers = {};

  MusicCacheRegistry({required this.store});

  AudioCacheManager forServer(String serverId) {
    return _managers.putIfAbsent(
      serverId,
      () => AudioCacheManager(serverId: serverId, store: store),
    );
  }

  Iterable<String> get serverIds => _managers.keys;
}

final musicCacheRegistryProvider = Provider<MusicCacheRegistry>((ref) {
  return MusicCacheRegistry(store: ref.watch(musicCatalogStoreProvider));
});

final musicAudioCacheProvider = Provider.family<AudioCacheManager, String>((
  ref,
  serverId,
) {
  return ref.watch(musicCacheRegistryProvider).forServer(serverId);
});

// ---------------------------------------------------------------------------
// 设置
// ---------------------------------------------------------------------------

class MusicSettingsNotifier extends Notifier<MusicSettings> {
  @override
  MusicSettings build() {
    final raw = ref.watch(localStorageProvider).loadMusicSettingsRaw();
    if (raw == null || raw.isEmpty) return MusicSettings.defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return MusicSettings.fromJson(decoded);
      }
    } catch (_) {
      // 损坏设置回退默认值
    }
    return MusicSettings.defaults;
  }

  Future<void> update(MusicSettings Function(MusicSettings) transform) async {
    final next = transform(state);
    state = next;
    await ref
        .read(localStorageProvider)
        .saveMusicSettingsRaw(jsonEncode(next.toJson()));
  }
}

final musicSettingsProvider =
    NotifierProvider<MusicSettingsNotifier, MusicSettings>(
      MusicSettingsNotifier.new,
    );

// ---------------------------------------------------------------------------
// 音乐库状态
// ---------------------------------------------------------------------------

/// 扫描结果为空时的引导信息（未配置音乐目录 / 目录内没有音频）。
class MusicScanHint {
  final String message;

  /// 是否需要先去「服务器 → 媒体库」补充或调整目录。
  final bool needsLibrarySetup;

  const MusicScanHint({required this.message, this.needsLibrarySetup = false});
}

class MusicLibraryState {
  final String? serverId;
  final MusicCatalogCache catalog;
  final MusicUserData userData;
  final bool scanning;
  final int scannedCount;
  final String? scanError;
  final MusicScanHint? scanHint;

  const MusicLibraryState({
    this.serverId,
    this.catalog = MusicCatalogCache.empty,
    this.userData = MusicUserData.empty,
    this.scanning = false,
    this.scannedCount = 0,
    this.scanError,
    this.scanHint,
  });

  static const empty = MusicLibraryState();

  List<MusicTrack> get tracks => catalog.tracks;

  int get scannedAtMs => catalog.scannedAtMs;

  bool get isEmpty => catalog.tracks.isEmpty;

  bool get hasServer => serverId != null;

  MusicTrack? trackById(String id) {
    for (final t in catalog.tracks) {
      if (t.id == id) return t;
    }
    return null;
  }

  List<MusicTrack> tracksByIds(Iterable<String> ids) {
    final map = {for (final t in catalog.tracks) t.id: t};
    final result = <MusicTrack>[];
    for (final id in ids) {
      final t = map[id];
      if (t != null) result.add(t);
    }
    return result;
  }

  MusicLibraryState copyWith({
    String? serverId,
    MusicCatalogCache? catalog,
    MusicUserData? userData,
    bool? scanning,
    int? scannedCount,
    String? scanError,
    bool clearScanError = false,
    MusicScanHint? scanHint,
    bool clearScanHint = false,
  }) {
    return MusicLibraryState(
      serverId: serverId ?? this.serverId,
      catalog: catalog ?? this.catalog,
      userData: userData ?? this.userData,
      scanning: scanning ?? this.scanning,
      scannedCount: scannedCount ?? this.scannedCount,
      scanError: clearScanError ? null : (scanError ?? this.scanError),
      scanHint: clearScanHint ? null : (scanHint ?? this.scanHint),
    );
  }
}

class MusicScanOutcome {
  final int totalTracks;
  final List<String> roots;
  final MusicScanHint? hint;

  const MusicScanOutcome({
    required this.totalTracks,
    required this.roots,
    this.hint,
  });
}

class MusicLibraryNotifier extends Notifier<MusicLibraryState> {
  bool _scanRunning = false;
  Timer? _catalogSaveTimer;
  bool _catalogDirty = false;
  Timer? _userDataSaveTimer;
  bool _userDataDirty = false;

  // 用于 dispose 时同步落盘的值（dispose 后不能再读 state）
  String? _flushServerId;
  MusicCatalogCache _flushCatalog = MusicCatalogCache.empty;
  MusicUserData _flushUserData = MusicUserData.empty;

  @override
  MusicLibraryState build() {
    final server = ref.watch(activeServerProvider);
    ref.onDispose(_flushOnDispose);
    if (server == null) {
      _flushServerId = null;
      _flushCatalog = MusicCatalogCache.empty;
      _flushUserData = MusicUserData.empty;
      return const MusicLibraryState();
    }
    final store = ref.watch(musicCatalogStoreProvider);
    final catalog = store.loadCatalog(server.id);
    final userData = store.loadUserData(server.id);
    _flushServerId = server.id;
    _flushCatalog = catalog;
    _flushUserData = userData;
    return MusicLibraryState(
      serverId: server.id,
      catalog: catalog,
      userData: userData,
    );
  }

  MusicCatalogStore get _store => ref.read(musicCatalogStoreProvider);

  void _remember() {
    _flushServerId = state.serverId;
    _flushCatalog = state.catalog;
    _flushUserData = state.userData;
  }

  void _flushOnDispose() {
    final sid = _flushServerId;
    if (sid == null) return;
    final store = _store;
    if (_catalogDirty) {
      _catalogDirty = false;
      unawaited(store.saveCatalog(sid, _flushCatalog));
    }
    if (_userDataDirty) {
      _userDataDirty = false;
      unawaited(store.saveUserData(sid, _flushUserData));
    }
  }

  void _setState(MusicLibraryState next) {
    state = next;
    _remember();
  }

  // -------------------------------------------------------------------------
  // 扫描
  // -------------------------------------------------------------------------

  /// 音乐扫描根目录：Emby 直接扫描全部音乐库；网盘已配置媒体库时只扫描音乐/混合库。
  List<String> resolveMusicRoots(ServerConfig server) {
    if (server.type == ServerType.emby) {
      return const ['/'];
    }
    final libraries = ref.read(localStorageProvider).loadCloudLibraries(server.id);
    if (libraries.isNotEmpty) {
      return normalizeCloudRootPaths(
        mediaLibraryRoots(libraries, CloudMediaType.music),
      );
    }
    return normalizeCloudRootPaths(server.authorizedPaths);
  }

  /// 音乐根目录为空时的引导信息（null 表示根目录正常）。
  MusicScanHint? _rootsHint(ServerConfig server) {
    if (server.type == ServerType.emby) {
      return null;
    }
    final libraries = ref
        .read(localStorageProvider)
        .loadCloudLibraries(server.id);
    if (libraries.isNotEmpty) {
      final musicRoots = normalizeCloudRootPaths(
        mediaLibraryRoots(libraries, CloudMediaType.music),
      );
      if (musicRoots.isEmpty) {
        return const MusicScanHint(
          message: '还没有配置音乐目录：请在「服务器 → 媒体库」中把存放音乐的目录设为「音乐」或「混合」类型',
          needsLibrarySetup: true,
        );
      }
      return null;
    }
    if (normalizeCloudRootPaths(server.authorizedPaths).isEmpty) {
      return const MusicScanHint(
        message: '网盘还没有授权任何目录：请重新授权后再扫描音乐',
        needsLibrarySetup: true,
      );
    }
    return null;
  }

  /// 扫描指定服务器的音频文件并更新本地目录（保留未变化文件的元数据）。
  Future<MusicScanOutcome> scanServer(
    ServerConfig server, {
    void Function(int scanned)? onProgress,
  }) async {
    final source = createMusicSource(
      server: server,
      tokenStore: ref.read(baiduTokenStoreProvider),
      oauth: ref.read(baiduOAuthProvider),
    );
    if (source == null) {
      return const MusicScanOutcome(totalTracks: 0, roots: []);
    }
    final isActive = ref.read(activeServerProvider)?.id == server.id;
    final roots = resolveMusicRoots(server);
    if (roots.isEmpty) {
      // 未配置音乐目录：保留已有目录，不误清空，但给出明确引导
      final current = server.id == state.serverId
          ? state.tracks.length
          : _store.loadCatalog(server.id).tracks.length;
      final hint = _rootsHint(server);
      if (isActive) {
        _setState(
          state.copyWith(
            scanning: false,
            clearScanError: true,
            clearScanHint: hint == null,
            scanHint: hint,
          ),
        );
      }
      return MusicScanOutcome(totalTracks: current, roots: const [], hint: hint);
    }

    if (isActive) {
      _setState(
        state.copyWith(scanning: true, scannedCount: 0, clearScanError: true),
      );
    }
    try {
      final seen = <int>{};
      final files = <MusicCloudFile>[];
      final fileRoots = <String>[];
      for (final root in roots) {
        var start = 0;
        while (true) {
          final page = await source.scanAudioPage(
            root: root,
            start: start,
            limit: 1000,
          );
          for (final f in page.files) {
            if (f.isDir) continue;
            if (!isSupportedAudioFileName(f.name)) continue;
            if (seen.add(f.fsId)) {
              files.add(f);
              fileRoots.add(root);
            }
          }
          onProgress?.call(files.length);
          if (isActive && ref.read(activeServerProvider)?.id == server.id) {
            _setState(state.copyWith(scannedCount: files.length));
          }
          if (!page.hasMore || page.nextStart <= start) break;
          start = page.nextStart;
        }
      }

      final old = _store.loadCatalog(server.id);
      final oldById = {for (final t in old.tracks) t.id: t};
      final tracks = <MusicTrack>[];
      for (var i = 0; i < files.length; i++) {
        final f = files[i];
        final root = fileRoots[i];
        final id = MusicTrack.buildId(f.fsId);
        final format = (audioExtensionOf(f.name) ?? 'mp3').toUpperCase();
        final prev = oldById[id];
        if (prev != null &&
            prev.size == f.size &&
            prev.mtime == f.mtime &&
            prev.path == f.path) {
          tracks.add(
            prev.copyWith(name: f.name, root: root, format: format),
          );
          continue;
        }
        final parsed = parseMusicPath(path: f.path, root: root, fileName: f.name);
        tracks.add(
          MusicTrack(
            id: id,
            serverId: server.id,
            fsId: f.fsId,
            name: f.name,
            path: f.path,
            root: root,
            size: f.size,
            mtime: f.mtime,
            format: format,
            title: parsed.title,
            artist: parsed.artist,
            album: parsed.album,
            trackNo: parsed.trackNo,
            discNo: parsed.discNo,
          ),
        );
      }
      tracks.sort((a, b) {
        final byPath = a.path.toLowerCase().compareTo(b.path.toLowerCase());
        if (byPath != 0) return byPath;
        return a.fsId.compareTo(b.fsId);
      });

      final cache = MusicCatalogCache(
        scannedAtMs: DateTime.now().millisecondsSinceEpoch,
        roots: roots,
        tracks: tracks,
      );
      await _store.saveCatalog(server.id, cache);

      final emptyHint = tracks.isEmpty
          ? const MusicScanHint(
              message: '已配置的音乐目录中没有找到音频文件（支持 MP3 / FLAC / WAV 等）',
            )
          : null;

      if (ref.read(activeServerProvider)?.id == server.id) {
        _catalogDirty = false;
        _catalogSaveTimer?.cancel();
        _catalogSaveTimer = null;
        _setState(
          state.copyWith(
            catalog: cache,
            scanning: false,
            scannedCount: tracks.length,
            clearScanError: true,
            clearScanHint: emptyHint == null,
            scanHint: emptyHint,
          ),
        );
      }
      return MusicScanOutcome(
        totalTracks: tracks.length,
        roots: roots,
        hint: emptyHint,
      );
    } catch (e) {
      if (ref.read(activeServerProvider)?.id == server.id) {
        _setState(state.copyWith(scanning: false, scanError: '$e'));
      }
      rethrow;
    }
  }

  /// 音乐页手动刷新（返回扫描结果，便于界面提示未配置目录等情况）
  Future<MusicScanOutcome?> rescan() async {
    if (_scanRunning) return null;
    final server = ref.read(activeServerProvider);
    if (server == null) return null;
    _scanRunning = true;
    try {
      return await scanServer(server);
    } finally {
      _scanRunning = false;
    }
  }

  // -------------------------------------------------------------------------
  // 目录元数据更新（标签/刮削/手动纠错）
  // -------------------------------------------------------------------------

  void applyTrackUpdate(MusicTrack track) {
    applyTrackUpdates([track]);
  }

  void applyTrackUpdates(List<MusicTrack> updates) {
    final serverId = state.serverId;
    if (serverId == null || updates.isEmpty) return;
    final map = <String, MusicTrack>{
      for (final u in updates)
        if (u.serverId == serverId) u.id: u,
    };
    if (map.isEmpty) return;
    var changed = 0;
    final nextTracks = [
      for (final t in state.tracks)
        if (map[t.id] != null && map[t.id] != t) (() {
          changed += 1;
          return map[t.id]!;
        })() else t,
    ];
    if (changed == 0) return;
    final nextCatalog = MusicCatalogCache(
      scannedAtMs: state.catalog.scannedAtMs,
      roots: state.catalog.roots,
      tracks: nextTracks,
    );
    _setState(state.copyWith(catalog: nextCatalog));
    _scheduleCatalogSave();
  }

  void _scheduleCatalogSave() {
    _catalogDirty = true;
    _catalogSaveTimer ??= Timer(const Duration(milliseconds: 800), () {
      _catalogSaveTimer = null;
      unawaited(flushCatalog());
    });
  }

  Future<void> flushCatalog() async {
    _catalogSaveTimer?.cancel();
    _catalogSaveTimer = null;
    if (!_catalogDirty) return;
    final sid = state.serverId;
    if (sid == null) {
      _catalogDirty = false;
      return;
    }
    _catalogDirty = false;
    await _store.saveCatalog(sid, state.catalog);
  }

  // -------------------------------------------------------------------------
  // 用户数据（喜欢/歌单/最近播放/队列快照）
  // -------------------------------------------------------------------------

  void _updateUserData(
    MusicUserData Function(MusicUserData) transform, {
    bool immediate = false,
  }) {
    if (state.serverId == null) return;
    final next = transform(state.userData);
    _setState(state.copyWith(userData: next));
    _userDataDirty = true;
    if (immediate) {
      unawaited(flushUserData());
    } else {
      _userDataSaveTimer ??= Timer(const Duration(milliseconds: 500), () {
        _userDataSaveTimer = null;
        unawaited(flushUserData());
      });
    }
  }

  Future<void> flushUserData() async {
    _userDataSaveTimer?.cancel();
    _userDataSaveTimer = null;
    if (!_userDataDirty) return;
    final sid = state.serverId;
    if (sid == null) {
      _userDataDirty = false;
      return;
    }
    _userDataDirty = false;
    await _store.saveUserData(sid, state.userData);
  }

  Future<void> toggleFavorite(String trackId) async {
    _updateUserData((d) {
      final next = {...d.favoriteIds};
      if (!next.remove(trackId)) next.add(trackId);
      return d.copyWith(favoriteIds: next);
    });
  }

  Future<void> setFavorite(String trackId, bool favorite) async {
    _updateUserData((d) {
      final next = {...d.favoriteIds};
      if (favorite) {
        next.add(trackId);
      } else {
        next.remove(trackId);
      }
      return d.copyWith(favoriteIds: next);
    });
  }

  String _newPlaylistId() =>
      'pl_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  Future<MusicPlaylist?> createPlaylist(
    String name, {
    List<String> trackIds = const [],
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || state.serverId == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final playlist = MusicPlaylist(
      id: _newPlaylistId(),
      name: trimmed,
      trackIds: [...trackIds],
      createdAtMs: now,
      updatedAtMs: now,
    );
    _updateUserData(
      (d) => d.copyWith(playlists: [...d.playlists, playlist]),
      immediate: true,
    );
    return playlist;
  }

  Future<void> renamePlaylist(String playlistId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _updateUserData((d) {
      return d.copyWith(
        playlists: [
          for (final p in d.playlists)
            p.id == playlistId
                ? p.copyWith(name: trimmed, updatedAtMs: now)
                : p,
        ],
      );
    });
  }

  Future<void> deletePlaylist(String playlistId) async {
    _updateUserData(
      (d) => d.copyWith(
        playlists: d.playlists.where((p) => p.id != playlistId).toList(),
      ),
      immediate: true,
    );
  }

  Future<void> addToPlaylist(String playlistId, List<String> trackIds) async {
    if (trackIds.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _updateUserData((d) {
      return d.copyWith(
        playlists: [
          for (final p in d.playlists)
            if (p.id == playlistId)
              p.copyWith(
                trackIds: [
                  ...p.trackIds,
                  ...trackIds.where((id) => !p.trackIds.contains(id)),
                ],
                updatedAtMs: now,
              )
            else
              p,
        ],
      );
    });
  }

  Future<void> removeFromPlaylist(String playlistId, String trackId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _updateUserData((d) {
      return d.copyWith(
        playlists: [
          for (final p in d.playlists)
            if (p.id == playlistId)
              p.copyWith(
                trackIds: p.trackIds.where((id) => id != trackId).toList(),
                updatedAtMs: now,
              )
            else
              p,
        ],
      );
    });
  }

  Future<void> recordPlayed(String trackId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _updateUserData((d) {
      final recent = [
        trackId,
        ...d.recentIds.where((id) => id != trackId),
      ];
      if (recent.length > 100) recent.removeRange(100, recent.length);
      final counts = {...d.playCounts};
      counts[trackId] = (counts[trackId] ?? 0) + 1;
      final lastPlayed = {...d.lastPlayedAtMs};
      lastPlayed[trackId] = now;
      return d.copyWith(
        recentIds: recent,
        playCounts: counts,
        lastPlayedAtMs: lastPlayed,
      );
    });
  }

  Future<void> setPinnedCache(String trackId, bool pinned) async {
    _updateUserData((d) {
      final next = {...d.pinnedCacheIds};
      if (pinned) {
        next.add(trackId);
      } else {
        next.remove(trackId);
      }
      return d.copyWith(pinnedCacheIds: next);
    });
  }

  Future<void> saveQueueSnapshot({
    required List<String> queueIds,
    String? currentTrackId,
    required int positionMs,
    required bool shuffle,
    required MusicRepeatMode repeat,
    bool immediate = false,
  }) async {
    _updateUserData(
      (d) => d.copyWith(
        queueIds: queueIds,
        currentTrackId: currentTrackId,
        clearCurrentTrack: currentTrackId == null,
        positionMs: positionMs,
        shuffle: shuffle,
        repeat: repeat,
      ),
      immediate: immediate,
    );
  }
}

final musicLibraryProvider =
    NotifierProvider<MusicLibraryNotifier, MusicLibraryState>(
      MusicLibraryNotifier.new,
    );

// ---------------------------------------------------------------------------
// 派生视图
// ---------------------------------------------------------------------------

final musicTrackLookupProvider = Provider<Map<String, MusicTrack>>((ref) {
  final library = ref.watch(musicLibraryProvider);
  return {for (final t in library.tracks) t.id: t};
});

final musicAlbumsProvider = Provider<List<MusicAlbum>>((ref) {
  final library = ref.watch(musicLibraryProvider);
  return buildMusicAlbums(library.tracks);
});

final musicArtistsProvider = Provider<List<MusicArtist>>((ref) {
  final library = ref.watch(musicLibraryProvider);
  final albums = ref.watch(musicAlbumsProvider);
  return buildMusicArtists(library.tracks, albums);
});

final musicFavoritesProvider = Provider<List<MusicTrack>>((ref) {
  final library = ref.watch(musicLibraryProvider);
  return library.tracksByIds(library.userData.favoriteIds);
});

final musicRecentProvider = Provider<List<MusicTrack>>((ref) {
  final library = ref.watch(musicLibraryProvider);
  return library.tracksByIds(library.userData.recentIds);
});
