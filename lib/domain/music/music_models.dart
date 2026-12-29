import 'dart:convert';

/// 支持的音频文件扩展名（小写，不含点）。
const Set<String> kSupportedAudioExtensions = {
  'mp3',
  'flac',
  'wav',
  'm4a',
  'aac',
  'ogg',
  'opus',
  'wma',
  'ape',
  'aiff',
  'aif',
  'alac',
  'dsf',
  'dff',
  'wave',
};

String? audioExtensionOf(String fileName) {
  final lower = fileName.toLowerCase();
  final dot = lower.lastIndexOf('.');
  if (dot <= 0 || dot == lower.length - 1) return null;
  final ext = lower.substring(dot + 1);
  return kSupportedAudioExtensions.contains(ext) ? ext : null;
}

bool isSupportedAudioFileName(String fileName) =>
    audioExtensionOf(fileName) != null;

String stripAudioExtension(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot <= 0) return fileName;
  return fileName.substring(0, dot);
}

/// 从网盘路径取所在目录（根目录返回 `/`）。
String musicParentDir(String path) {
  final normalized = path.trim();
  final idx = normalized.lastIndexOf('/');
  if (idx <= 0) return '/';
  return normalized.substring(0, idx);
}

String _normalizeKeyPart(String value) {
  return value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\s_\-]+'), ' ')
      .replaceAll(RegExp(r'[\[\]（）()【】《》<>]'), '')
      .trim();
}

/// 专辑分组键：有专辑标签时按「专辑艺人 + 专辑名」归一化，否则按所在目录分组。
String musicAlbumKey({
  required String path,
  String? album,
  String? albumArtist,
  String? artist,
}) {
  final albumName = album?.trim() ?? '';
  if (albumName.isNotEmpty) {
    final owner = (albumArtist?.trim().isNotEmpty ?? false)
        ? albumArtist!.trim()
        : (artist?.trim() ?? '');
    final prefix = _normalizeKeyPart(owner.isEmpty ? '未知歌手' : owner);
    return 'al:$prefix|${_normalizeKeyPart(albumName)}';
  }
  return 'dir:${musicParentDir(path).toLowerCase()}';
}

String musicAlbumDisplayFallback(String path) {
  final dir = musicParentDir(path);
  if (dir == '/' || dir.isEmpty) return '未知专辑';
  final name = dir.substring(dir.lastIndexOf('/') + 1).trim();
  return name.isEmpty ? '未知专辑' : name;
}

/// 音乐曲目（网盘音频文件 + 标签/刮削元数据）。
class MusicTrack {
  final String id;

  /// 所属网盘服务器 ID（与 ServerConfig.id 一致）。
  final String serverId;
  final int fsId;
  final String name;
  final String path;
  final String root;
  final int size;
  final int mtime;

  /// 大写扩展名，如 FLAC / MP3 / WAV。
  final String format;

  // ---- 元数据（内嵌 / 路径推断 / 刮削 / 手动） ----
  final String? title;
  final String? artist;
  final String? albumArtist;
  final String? album;
  final int? trackNo;
  final int? discNo;
  final int? year;
  final String? genre;
  final int? durationMs;
  final int? bitrate;
  final int? sampleRate;
  final int? bitDepth;
  final int? channels;

  // ---- 来源与状态标记 ----
  final bool tagsProbed;
  final bool siblingChecked;
  final String? lyricSource;
  final String? coverSource;
  final String? scrapeSource;
  final double? matchConfidence;
  final int? scrapeNotFoundAtMs;
  final int? lyricNotFoundAtMs;
  final bool manualOverride;

  const MusicTrack({
    required this.id,
    required this.serverId,
    required this.fsId,
    required this.name,
    required this.path,
    required this.root,
    required this.size,
    required this.mtime,
    required this.format,
    this.title,
    this.artist,
    this.albumArtist,
    this.album,
    this.trackNo,
    this.discNo,
    this.year,
    this.genre,
    this.durationMs,
    this.bitrate,
    this.sampleRate,
    this.bitDepth,
    this.channels,
    this.tagsProbed = false,
    this.siblingChecked = false,
    this.lyricSource,
    this.coverSource,
    this.scrapeSource,
    this.matchConfidence,
    this.scrapeNotFoundAtMs,
    this.lyricNotFoundAtMs,
    this.manualOverride = false,
  });

  static String buildId(int fsId) => 'mt_$fsId';

  String get displayTitle {
    final t = title?.trim();
    if (t != null && t.isNotEmpty) return t;
    return stripAudioExtension(name).trim();
  }

  String get displayArtist {
    final a = artist?.trim();
    return (a == null || a.isEmpty) ? '未知歌手' : a;
  }

  String get displayAlbum {
    final a = album?.trim();
    if (a != null && a.isNotEmpty) return a;
    return musicAlbumDisplayFallback(path);
  }

  String get albumKey => musicAlbumKey(
    path: path,
    album: album,
    albumArtist: albumArtist,
    artist: artist,
  );

  String get parentDir => musicParentDir(path);

  bool get hasKnownArtist => (artist?.trim().isNotEmpty ?? false);

  bool get hasKnownAlbum => (album?.trim().isNotEmpty ?? false);

  /// 内嵌/刮削得到的元数据是否足够完整（标题、歌手、专辑）。
  bool get hasCoreMetadata => hasKnownArtist && hasKnownAlbum;

  Duration? get duration =>
      durationMs != null && durationMs! > 0 ? Duration(milliseconds: durationMs!) : null;

  /// 音质徽章文案。
  String get qualityLabel {
    final fmt = format.toUpperCase();
    final hiRes = (bitDepth != null && bitDepth! >= 24) ||
        (sampleRate != null && sampleRate! >= 96000);
    if (fmt == 'FLAC' && hiRes) return 'Hi-Res';
    if (fmt == 'MP3') {
      final kbps = (bitrate != null && bitrate! > 0)
          ? (bitrate! ~/ 1000)
          : null;
      if (kbps != null && kbps >= 320) return 'MP3 320K';
      return 'MP3';
    }
    if (fmt == 'WAV' || fmt == 'WAVE') {
      if (hiRes) return 'Hi-Res WAV';
      return 'WAV';
    }
    if (fmt == 'M4A' || fmt == 'AAC') return 'AAC';
    return fmt;
  }

  void _writeMeta(Map<String, dynamic> map) {
    if (title != null) map['title'] = title;
    if (artist != null) map['artist'] = artist;
    if (albumArtist != null) map['albumArtist'] = albumArtist;
    if (album != null) map['album'] = album;
    if (trackNo != null) map['trackNo'] = trackNo;
    if (discNo != null) map['discNo'] = discNo;
    if (year != null) map['year'] = year;
    if (genre != null) map['genre'] = genre;
    if (durationMs != null) map['durationMs'] = durationMs;
    if (bitrate != null) map['bitrate'] = bitrate;
    if (sampleRate != null) map['sampleRate'] = sampleRate;
    if (bitDepth != null) map['bitDepth'] = bitDepth;
    if (channels != null) map['channels'] = channels;
    if (tagsProbed) map['tagsProbed'] = true;
    if (siblingChecked) map['siblingChecked'] = true;
    if (lyricSource != null) map['lyricSource'] = lyricSource;
    if (coverSource != null) map['coverSource'] = coverSource;
    if (scrapeSource != null) map['scrapeSource'] = scrapeSource;
    if (matchConfidence != null) map['matchConfidence'] = matchConfidence;
    if (scrapeNotFoundAtMs != null) {
      map['scrapeNotFoundAtMs'] = scrapeNotFoundAtMs;
    }
    if (lyricNotFoundAtMs != null) {
      map['lyricNotFoundAtMs'] = lyricNotFoundAtMs;
    }
    if (manualOverride) map['manualOverride'] = true;
  }

  static MusicTrack _read(
    String id,
    String serverId,
    int fsId,
    String name,
    String path,
    String root,
    int size,
    int mtime,
    String format,
    Map<String, dynamic> json,
  ) {
    return MusicTrack(
      id: id,
      serverId: serverId,
      fsId: fsId,
      name: name,
      path: path,
      root: root,
      size: size,
      mtime: mtime,
      format: format,
      title: json['title'] as String?,
      artist: json['artist'] as String?,
      albumArtist: json['albumArtist'] as String?,
      album: json['album'] as String?,
      trackNo: (json['trackNo'] as num?)?.toInt(),
      discNo: (json['discNo'] as num?)?.toInt(),
      year: (json['year'] as num?)?.toInt(),
      genre: json['genre'] as String?,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      bitrate: (json['bitrate'] as num?)?.toInt(),
      sampleRate: (json['sampleRate'] as num?)?.toInt(),
      bitDepth: (json['bitDepth'] as num?)?.toInt(),
      channels: (json['channels'] as num?)?.toInt(),
      tagsProbed: json['tagsProbed'] == true,
      siblingChecked: json['siblingChecked'] == true,
      lyricSource: json['lyricSource'] as String?,
      coverSource: json['coverSource'] as String?,
      scrapeSource: json['scrapeSource'] as String?,
      matchConfidence: (json['matchConfidence'] as num?)?.toDouble(),
      scrapeNotFoundAtMs: (json['scrapeNotFoundAtMs'] as num?)?.toInt(),
      lyricNotFoundAtMs: (json['lyricNotFoundAtMs'] as num?)?.toInt(),
      manualOverride: json['manualOverride'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'id': id,
      'serverId': serverId,
      'fsId': fsId,
      'name': name,
      'path': path,
      'root': root,
      'size': size,
      'mtime': mtime,
      'format': format,
    };
    _writeMeta(map);
    return map;
  }

  factory MusicTrack.fromJson(Map<String, dynamic> json) {
    return _read(
      json['id'] as String? ?? '',
      json['serverId'] as String? ?? '',
      (json['fsId'] as num?)?.toInt() ?? 0,
      json['name'] as String? ?? '',
      json['path'] as String? ?? '',
      json['root'] as String? ?? '',
      (json['size'] as num?)?.toInt() ?? 0,
      (json['mtime'] as num?)?.toInt() ?? 0,
      json['format'] as String? ?? 'MP3',
      json,
    );
  }

  MusicTrack copyWith({
    String? id,
    String? serverId,
    int? fsId,
    String? name,
    String? path,
    String? root,
    int? size,
    int? mtime,
    String? format,
    String? title,
    String? artist,
    String? albumArtist,
    String? album,
    int? trackNo,
    int? discNo,
    int? year,
    String? genre,
    int? durationMs,
    int? bitrate,
    int? sampleRate,
    int? bitDepth,
    int? channels,
    bool? tagsProbed,
    bool? siblingChecked,
    String? lyricSource,
    String? coverSource,
    String? scrapeSource,
    double? matchConfidence,
    int? scrapeNotFoundAtMs,
    int? lyricNotFoundAtMs,
    bool? manualOverride,
    bool clearLyricSource = false,
    bool clearCoverSource = false,
    bool clearScrapeSource = false,
    bool clearScrapeNotFound = false,
  }) {
    return MusicTrack(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      fsId: fsId ?? this.fsId,
      name: name ?? this.name,
      path: path ?? this.path,
      root: root ?? this.root,
      size: size ?? this.size,
      mtime: mtime ?? this.mtime,
      format: format ?? this.format,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      albumArtist: albumArtist ?? this.albumArtist,
      album: album ?? this.album,
      trackNo: trackNo ?? this.trackNo,
      discNo: discNo ?? this.discNo,
      year: year ?? this.year,
      genre: genre ?? this.genre,
      durationMs: durationMs ?? this.durationMs,
      bitrate: bitrate ?? this.bitrate,
      sampleRate: sampleRate ?? this.sampleRate,
      bitDepth: bitDepth ?? this.bitDepth,
      channels: channels ?? this.channels,
      tagsProbed: tagsProbed ?? this.tagsProbed,
      siblingChecked: siblingChecked ?? this.siblingChecked,
      lyricSource: clearLyricSource ? null : (lyricSource ?? this.lyricSource),
      coverSource: clearCoverSource ? null : (coverSource ?? this.coverSource),
      scrapeSource: clearScrapeSource
          ? null
          : (scrapeSource ?? this.scrapeSource),
      matchConfidence: matchConfidence ?? this.matchConfidence,
      scrapeNotFoundAtMs: clearScrapeNotFound
          ? null
          : (scrapeNotFoundAtMs ?? this.scrapeNotFoundAtMs),
      lyricNotFoundAtMs: lyricNotFoundAtMs ?? this.lyricNotFoundAtMs,
      manualOverride: manualOverride ?? this.manualOverride,
    );
  }
}

/// 专辑（由曲目聚合的视图模型）。
class MusicAlbum {
  final String key;
  final String title;
  final String artist;
  final int? year;
  final List<MusicTrack> tracks;

  const MusicAlbum({
    required this.key,
    required this.title,
    required this.artist,
    this.year,
    required this.tracks,
  });

  MusicTrack? get coverTrack => tracks.isNotEmpty ? tracks.first : null;

  Duration get totalDuration => tracks.fold(
    Duration.zero,
    (sum, t) => sum + (t.duration ?? Duration.zero),
  );

  bool get hasKnownArtist => artist.isNotEmpty && artist != '未知歌手';
}

/// 歌手（由曲目聚合的视图模型）。
class MusicArtist {
  final String name;
  final List<MusicTrack> tracks;
  final List<MusicAlbum> albums;

  const MusicArtist({
    required this.name,
    required this.tracks,
    required this.albums,
  });
}

class MusicPlaylist {
  final String id;
  final String name;
  final List<String> trackIds;
  final int createdAtMs;
  final int updatedAtMs;

  const MusicPlaylist({
    required this.id,
    required this.name,
    required this.trackIds,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  MusicPlaylist copyWith({
    String? name,
    List<String>? trackIds,
    int? updatedAtMs,
  }) {
    return MusicPlaylist(
      id: id,
      name: name ?? this.name,
      trackIds: trackIds ?? this.trackIds,
      createdAtMs: createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'trackIds': trackIds,
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
  };

  factory MusicPlaylist.fromJson(Map<String, dynamic> json) {
    return MusicPlaylist(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '未命名歌单',
      trackIds: (json['trackIds'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

enum MusicRepeatMode {
  off('顺序播放'),
  all('列表循环'),
  one('单曲循环');

  const MusicRepeatMode(this.label);

  final String label;

  static MusicRepeatMode fromName(String? value) {
    for (final mode in MusicRepeatMode.values) {
      if (mode.name == value) return mode;
    }
    return MusicRepeatMode.all;
  }
}

/// 音乐用户数据：喜欢、歌单、最近播放、播放次数与播放队列快照。
class MusicUserData {
  final Set<String> favoriteIds;
  final List<MusicPlaylist> playlists;

  /// trackId -> 最近播放时间（毫秒时间戳）
  final Map<String, int> lastPlayedAtMs;

  /// trackId -> 播放次数
  final Map<String, int> playCounts;

  /// 最近播放（新的在前）
  final List<String> recentIds;

  /// 固定保留缓存（不参与 LRU 淘汰）
  final Set<String> pinnedCacheIds;

  // ---- 播放队列快照 ----
  final List<String> queueIds;
  final String? currentTrackId;
  final int positionMs;
  final bool shuffle;
  final MusicRepeatMode repeat;

  const MusicUserData({
    this.favoriteIds = const {},
    this.playlists = const [],
    this.lastPlayedAtMs = const {},
    this.playCounts = const {},
    this.recentIds = const [],
    this.pinnedCacheIds = const {},
    this.queueIds = const [],
    this.currentTrackId,
    this.positionMs = 0,
    this.shuffle = false,
    this.repeat = MusicRepeatMode.all,
  });

  static const MusicUserData empty = MusicUserData();

  MusicUserData copyWith({
    Set<String>? favoriteIds,
    List<MusicPlaylist>? playlists,
    Map<String, int>? lastPlayedAtMs,
    Map<String, int>? playCounts,
    List<String>? recentIds,
    Set<String>? pinnedCacheIds,
    List<String>? queueIds,
    String? currentTrackId,
    int? positionMs,
    bool? shuffle,
    MusicRepeatMode? repeat,
    bool clearCurrentTrack = false,
  }) {
    return MusicUserData(
      favoriteIds: favoriteIds ?? this.favoriteIds,
      playlists: playlists ?? this.playlists,
      lastPlayedAtMs: lastPlayedAtMs ?? this.lastPlayedAtMs,
      playCounts: playCounts ?? this.playCounts,
      recentIds: recentIds ?? this.recentIds,
      pinnedCacheIds: pinnedCacheIds ?? this.pinnedCacheIds,
      queueIds: queueIds ?? this.queueIds,
      currentTrackId: clearCurrentTrack
          ? null
          : (currentTrackId ?? this.currentTrackId),
      positionMs: positionMs ?? this.positionMs,
      shuffle: shuffle ?? this.shuffle,
      repeat: repeat ?? this.repeat,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'favoriteIds': favoriteIds.toList(),
    'playlists': playlists.map((e) => e.toJson()).toList(),
    'lastPlayedAtMs': lastPlayedAtMs,
    'playCounts': playCounts,
    'recentIds': recentIds,
    'pinnedCacheIds': pinnedCacheIds.toList(),
    'queueIds': queueIds,
    if (currentTrackId != null) 'currentTrackId': currentTrackId,
    'positionMs': positionMs,
    'shuffle': shuffle,
    'repeat': repeat.name,
  };

  factory MusicUserData.fromJson(Map<String, dynamic> json) {
    Set<String> stringSet(Object? raw) =>
        (raw as List<dynamic>? ?? const []).whereType<String>().toSet();
    List<String> stringList(Object? raw) =>
        (raw as List<dynamic>? ?? const []).whereType<String>().toList();
    final playlists = (json['playlists'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(MusicPlaylist.fromJson)
        .where((p) => p.id.isNotEmpty)
        .toList();
    final lastPlayed = <String, int>{};
    final rawLast = json['lastPlayedAtMs'];
    if (rawLast is Map) {
      rawLast.forEach((key, value) {
        if (key is String && value is num) {
          lastPlayed[key] = value.toInt();
        }
      });
    }
    final playCounts = <String, int>{};
    final rawCounts = json['playCounts'];
    if (rawCounts is Map) {
      rawCounts.forEach((key, value) {
        if (key is String && value is num) {
          playCounts[key] = value.toInt();
        }
      });
    }
    return MusicUserData(
      favoriteIds: stringSet(json['favoriteIds']),
      playlists: playlists,
      lastPlayedAtMs: lastPlayed,
      playCounts: playCounts,
      recentIds: stringList(json['recentIds']),
      pinnedCacheIds: stringSet(json['pinnedCacheIds']),
      queueIds: stringList(json['queueIds']),
      currentTrackId: json['currentTrackId'] as String?,
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      shuffle: json['shuffle'] == true,
      repeat: MusicRepeatMode.fromName(json['repeat'] as String?),
    );
  }
}

/// 音乐设置（全局持久化）。
class MusicSettings {
  final bool cacheOnPlay;
  final int cacheMaxBytes;
  final bool scrapeEnabled;
  final bool sourceNetease;
  final bool sourceQq;
  final bool sourceLrclib;
  final double lyricFontSize;
  final int lyricOffsetMs;

  const MusicSettings({
    this.cacheOnPlay = true,
    this.cacheMaxBytes = 1024 * 1024 * 1024,
    this.scrapeEnabled = true,
    this.sourceNetease = true,
    this.sourceQq = true,
    this.sourceLrclib = true,
    this.lyricFontSize = 20,
    this.lyricOffsetMs = 0,
  });

  static const MusicSettings defaults = MusicSettings();

  MusicSettings copyWith({
    bool? cacheOnPlay,
    int? cacheMaxBytes,
    bool? scrapeEnabled,
    bool? sourceNetease,
    bool? sourceQq,
    bool? sourceLrclib,
    double? lyricFontSize,
    int? lyricOffsetMs,
  }) {
    return MusicSettings(
      cacheOnPlay: cacheOnPlay ?? this.cacheOnPlay,
      cacheMaxBytes: cacheMaxBytes ?? this.cacheMaxBytes,
      scrapeEnabled: scrapeEnabled ?? this.scrapeEnabled,
      sourceNetease: sourceNetease ?? this.sourceNetease,
      sourceQq: sourceQq ?? this.sourceQq,
      sourceLrclib: sourceLrclib ?? this.sourceLrclib,
      lyricFontSize: lyricFontSize ?? this.lyricFontSize,
      lyricOffsetMs: lyricOffsetMs ?? this.lyricOffsetMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'cacheOnPlay': cacheOnPlay,
    'cacheMaxBytes': cacheMaxBytes,
    'scrapeEnabled': scrapeEnabled,
    'sourceNetease': sourceNetease,
    'sourceQq': sourceQq,
    'sourceLrclib': sourceLrclib,
    'lyricFontSize': lyricFontSize,
    'lyricOffsetMs': lyricOffsetMs,
  };

  factory MusicSettings.fromJson(Map<String, dynamic> json) {
    final maxBytes = (json['cacheMaxBytes'] as num?)?.toInt();
    return MusicSettings(
      cacheOnPlay: json['cacheOnPlay'] != false,
      cacheMaxBytes: maxBytes ?? defaults.cacheMaxBytes,
      scrapeEnabled: json['scrapeEnabled'] != false,
      sourceNetease: json['sourceNetease'] != false,
      sourceQq: json['sourceQq'] != false,
      sourceLrclib: json['sourceLrclib'] != false,
      lyricFontSize: (json['lyricFontSize'] as num?)?.toDouble() ?? 20,
      lyricOffsetMs: (json['lyricOffsetMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 播放队列快照（独立持久化，避免位置更新频繁触发音乐库状态刷新）。
class MusicPlaybackSnapshot {
  final List<String> queueIds;
  final String? currentTrackId;
  final int positionMs;
  final bool shuffle;
  final MusicRepeatMode repeat;

  const MusicPlaybackSnapshot({
    this.queueIds = const [],
    this.currentTrackId,
    this.positionMs = 0,
    this.shuffle = false,
    this.repeat = MusicRepeatMode.all,
  });

  static const MusicPlaybackSnapshot empty = MusicPlaybackSnapshot();

  Map<String, dynamic> toJson() => {
    'version': 1,
    'queueIds': queueIds,
    if (currentTrackId != null) 'currentTrackId': currentTrackId,
    'positionMs': positionMs,
    'shuffle': shuffle,
    'repeat': repeat.name,
  };

  factory MusicPlaybackSnapshot.fromJson(Map<String, dynamic> json) {
    return MusicPlaybackSnapshot(
      queueIds: (json['queueIds'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      currentTrackId: json['currentTrackId'] as String?,
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      shuffle: json['shuffle'] == true,
      repeat: MusicRepeatMode.fromName(json['repeat'] as String?),
    );
  }
}

/// 音乐目录缓存（按服务器分文件持久化）。
class MusicCatalogCache {
  static const int currentVersion = 1;

  final int scannedAtMs;
  final List<String> roots;
  final List<MusicTrack> tracks;

  const MusicCatalogCache({
    required this.scannedAtMs,
    required this.roots,
    required this.tracks,
  });

  static const MusicCatalogCache empty =
      MusicCatalogCache(scannedAtMs: 0, roots: [], tracks: []);

  bool get isEmpty => tracks.isEmpty;

  Map<String, dynamic> toJson() => {
    'version': currentVersion,
    'scannedAtMs': scannedAtMs,
    'roots': roots,
    'tracks': tracks.map((e) => e.toJson()).toList(),
  };

  factory MusicCatalogCache.fromJson(Map<String, dynamic> json) {
    final tracks = (json['tracks'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(MusicTrack.fromJson)
        .where((t) => t.fsId != 0 && t.id.isNotEmpty)
        .toList();
    return MusicCatalogCache(
      scannedAtMs: (json['scannedAtMs'] as num?)?.toInt() ?? 0,
      roots: (json['roots'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      tracks: tracks,
    );
  }

  String encode() => jsonEncode(toJson());
}

/// 从曲目列表聚合专辑。
List<MusicAlbum> buildMusicAlbums(Iterable<MusicTrack> tracks) {
  final groups = <String, List<MusicTrack>>{};
  for (final track in tracks) {
    groups.putIfAbsent(track.albumKey, () => <MusicTrack>[]).add(track);
  }
  final albums = <MusicAlbum>[];
  groups.forEach((key, list) {
    final sorted = [...list]..sort(compareMusicTracksInAlbum);
    final first = sorted.first;
    String artist = '';
    for (final t in sorted) {
      final candidate = (t.albumArtist?.trim().isNotEmpty ?? false)
          ? t.albumArtist!.trim()
          : ((t.artist?.trim().isNotEmpty ?? false) ? t.artist!.trim() : '');
      if (candidate.isNotEmpty) {
        artist = candidate;
        break;
      }
    }
    int? year;
    for (final t in sorted) {
      if (t.year != null && t.year! > 0) {
        year = t.year;
        break;
      }
    }
    albums.add(
      MusicAlbum(
        key: key,
        title: first.displayAlbum,
        artist: artist.isEmpty ? '未知歌手' : artist,
        year: year,
        tracks: sorted,
      ),
    );
  });
  albums.sort((a, b) {
    final an = a.title.toLowerCase();
    final bn = b.title.toLowerCase();
    return an.compareTo(bn);
  });
  return albums;
}

int compareMusicTracksInAlbum(MusicTrack a, MusicTrack b) {
  final byDisc = (a.discNo ?? 1).compareTo(b.discNo ?? 1);
  if (byDisc != 0) return byDisc;
  final at = a.trackNo;
  final bt = b.trackNo;
  if (at != null && bt != null && at != bt) return at.compareTo(bt);
  if (at != null && bt == null) return -1;
  if (at == null && bt != null) return 1;
  return a.displayTitle
      .toLowerCase()
      .compareTo(b.displayTitle.toLowerCase());
}

/// 从曲目列表聚合歌手。
List<MusicArtist> buildMusicArtists(
  Iterable<MusicTrack> tracks,
  List<MusicAlbum> albums,
) {
  final groups = <String, List<MusicTrack>>{};
  for (final track in tracks) {
    final name = track.displayArtist;
    groups.putIfAbsent(name, () => <MusicTrack>[]).add(track);
  }
  final artists = <MusicArtist>[];
  groups.forEach((name, list) {
    final albumMap = <String, MusicAlbum>{};
    for (final album in albums) {
      if (album.artist == name ||
          album.tracks.any((t) => t.displayArtist == name)) {
        albumMap[album.key] = album;
      }
    }
    artists.add(
      MusicArtist(
        name: name,
        tracks: list,
        albums: albumMap.values.toList(),
      ),
    );
  });
  artists.sort((a, b) {
    if (a.name == '未知歌手' && b.name != '未知歌手') return 1;
    if (b.name == '未知歌手' && a.name != '未知歌手') return -1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return artists;
}
