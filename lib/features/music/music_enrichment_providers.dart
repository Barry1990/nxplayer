import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/music/audio_tag_reader.dart';
import '../../data/music/baidu_music_source.dart';
import '../../data/music/music_catalog_store.dart';
import '../../data/music/music_scraper.dart';
import '../../domain/models/server_config.dart';
import '../../domain/music/lyric_parser.dart';
import '../../domain/music/music_models.dart';
import '../../domain/music/music_source.dart';
import '../app_providers.dart';
import 'music_library_providers.dart';

final musicScraperProvider = Provider<MusicScraper>((ref) => MusicScraper());

class MusicEnrichmentStatus {
  final bool running;
  final int total;
  final int done;
  final int matched;
  final int failed;
  final String? currentTitle;
  final String? error;
  final bool lastCompleted;

  const MusicEnrichmentStatus({
    this.running = false,
    this.total = 0,
    this.done = 0,
    this.matched = 0,
    this.failed = 0,
    this.currentTitle,
    this.error,
    this.lastCompleted = false,
  });

  static const idle = MusicEnrichmentStatus();

  double get progress => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);
}

/// 音乐元数据补全管线：
/// 1. 内嵌标签（MP3/FLAC/WAV/M4A）
/// 2. 同目录同名 .lrc 与封面图片
/// 3. 在线刮削（网易云 / QQ 音乐 / LRCLIB）
/// 4. 网盘文件元信息补全时长/码率
class MusicEnrichmentNotifier extends Notifier<MusicEnrichmentStatus> {
  static const int _notFoundRetryMs = 7 * 24 * 60 * 60 * 1000;

  bool _running = false;
  final Map<String, Future<List<MusicCloudFile>>> _siblingCache = {};

  MusicScraper get _scraper => ref.read(musicScraperProvider);
  MusicCatalogStore get _store => ref.read(musicCatalogStoreProvider);

  @override
  MusicEnrichmentStatus build() {
    ref.listen(activeServerProvider, (previous, next) {
      if (previous?.id != next?.id && !_running) {
        state = MusicEnrichmentStatus.idle;
      }
    });
    return MusicEnrichmentStatus.idle;
  }

  /// 后台补全当前服务器的音乐元数据（自动跳过无需处理的曲目）。
  Future<void> ensureEnriched({bool force = false}) async {
    if (_running) return;
    final server = ref.read(activeServerProvider);
    if (server == null || !server.isAuthenticated) return;
    final library = ref.read(musicLibraryProvider);
    if (library.serverId != server.id || library.tracks.isEmpty) return;
    final source = createMusicSource(
      server: server,
      tokenStore: ref.read(baiduTokenStoreProvider),
      oauth: ref.read(baiduOAuthProvider),
    );
    if (source == null) return;

    final settings = ref.read(musicSettingsProvider);
    final store = _store;
    final now = DateTime.now().millisecondsSinceEpoch;
    final pending = [
      for (final t in library.tracks)
        if (_needsWork(t, settings, store, server.id, now, force)) t,
    ];
    if (pending.isEmpty) return;

    _running = true;
    state = MusicEnrichmentStatus(running: true, total: pending.length);
    var done = 0;
    var matched = 0;
    var failed = 0;
    try {
      for (final track in pending) {
        if (ref.read(activeServerProvider)?.id != server.id) break;
        state = MusicEnrichmentStatus(
          running: true,
          total: pending.length,
          done: done,
          matched: matched,
          failed: failed,
          currentTitle: track.displayTitle,
        );
        try {
          final updated = await _processTrack(
            serverId: server.id,
            source: source,
            track: track,
            settings: settings,
            force: force,
          );
          ref.read(musicLibraryProvider.notifier).applyTrackUpdate(updated);
          if (updated.scrapeSource != null &&
              updated.scrapeSource != track.scrapeSource) {
            matched += 1;
          } else if (updated.lyricSource != null &&
              updated.lyricSource != track.lyricSource) {
            matched += 1;
          }
        } catch (_) {
          failed += 1;
        }
        done += 1;
        if (ref.read(activeServerProvider)?.id == server.id) {
          state = MusicEnrichmentStatus(
            running: true,
            total: pending.length,
            done: done,
            matched: matched,
            failed: failed,
            currentTitle: track.displayTitle,
          );
        }
      }
      if (ref.read(activeServerProvider)?.id == server.id) {
        await _backfillDurations(serverId: server.id, source: source);
        await ref.read(musicLibraryProvider.notifier).flushCatalog();
      }
      if (ref.read(activeServerProvider)?.id == server.id) {
        state = MusicEnrichmentStatus(
          running: false,
          total: pending.length,
          done: done,
          matched: matched,
          failed: failed,
          lastCompleted: true,
        );
      }
    } catch (e) {
      if (ref.read(activeServerProvider)?.id == server.id) {
        state = MusicEnrichmentStatus(
          running: false,
          total: pending.length,
          done: done,
          matched: matched,
          failed: failed,
          error: '$e',
          lastCompleted: true,
        );
      }
    } finally {
      _running = false;
      _siblingCache.clear();
    }
  }

  /// 全量重新刮削（忽略已刮削/未找到缓存，保留手动纠错字段）。
  Future<void> rescanAll() async {
    if (_running) return;
    await ensureEnriched(force: true);
  }

  /// 单曲补全/重新刮削。
  Future<void> enrichTrack(MusicTrack track, {bool force = true}) async {
    final server = _serverFor(track.serverId);
    if (server == null) return;
    final source = createMusicSource(
      server: server,
      tokenStore: ref.read(baiduTokenStoreProvider),
      oauth: ref.read(baiduOAuthProvider),
    );
    if (source == null) return;
    final settings = ref.read(musicSettingsProvider);
    try {
      final updated = await _processTrack(
        serverId: server.id,
        source: source,
        track: track,
        settings: settings,
        force: force,
      );
      ref.read(musicLibraryProvider.notifier).applyTrackUpdate(updated);
      await ref.read(musicLibraryProvider.notifier).flushCatalog();
    } finally {
      _siblingCache.clear();
    }
  }

  bool _needsWork(
    MusicTrack track,
    MusicSettings settings,
    MusicCatalogStore store,
    String serverId,
    int now,
    bool force,
  ) {
    if (force) return true;
    if (!track.tagsProbed || !track.siblingChecked) return true;
    if (track.durationMs == null) return true;
    final hasLyricFile = store.hasLyric(serverId, track.fsId);
    if (hasLyricFile && track.lyricSource == null) return true;
    final hasCoverFile =
        track.coverSource != null ||
        store.hasCover(serverId, MusicCatalogStore.albumCoverKey(track));
    if (track.coverSource == null && hasCoverFile) return true;
    if (!settings.scrapeEnabled) return false;
    final scrapeNotFound =
        track.scrapeNotFoundAtMs != null &&
        now - track.scrapeNotFoundAtMs! < _notFoundRetryMs;
    final needMeta =
        !track.manualOverride &&
        !track.hasCoreMetadata &&
        track.scrapeSource == null &&
        !scrapeNotFound;
    final needLyric =
        track.lyricSource == null &&
        !hasLyricFile &&
        (track.lyricNotFoundAtMs == null ||
            now - track.lyricNotFoundAtMs! >= _notFoundRetryMs);
    final needCover =
        track.coverSource == null && !hasCoverFile && !scrapeNotFound;
    return needMeta || needLyric || needCover;
  }

  Future<MusicTrack> _processTrack({
    required String serverId,
    required MusicSource source,
    required MusicTrack track,
    required MusicSettings settings,
    required bool force,
  }) async {
    final store = _store;
    final now = DateTime.now().millisecondsSinceEpoch;
    var updated = track;

    // ---- 1) 内嵌标签 ----
    if (force || !updated.tagsProbed) {
      final reader = AudioTagReader(
        source: source,
        fsId: updated.fsId,
        format: updated.format,
        fileSize: updated.size,
      );
      final tags = await reader.read();
      updated = _applyTags(updated, tags);
      updated = updated.copyWith(tagsProbed: true);

      final coverBytes = tags.coverBytes;
      if (coverBytes != null &&
          coverBytes.isNotEmpty &&
          updated.coverSource != 'manual') {
        final key = MusicCatalogStore.albumCoverKey(updated);
        await store.saveCover(serverId, key, coverBytes);
        updated = updated.copyWith(coverSource: 'embedded');
      }

      final rawLyric = tags.lyrics?.trim();
      if (rawLyric != null &&
          rawLyric.isNotEmpty &&
          updated.lyricSource != 'manual') {
        final parsed = parseLrc(rawLyric, source: 'embedded');
        if (!parsed.isEmpty) {
          await store.saveLyric(serverId, updated.fsId, parsed);
          updated = updated.copyWith(lyricSource: 'embedded', lyricNotFoundAtMs: 0);
        }
      }
    }

    // ---- 2) 同目录同名 .lrc 与封面图片 ----
    if (force || !updated.siblingChecked) {
      try {
        final siblings = await _listDirCached(serverId, source, updated.parentDir);
        final stem = stripAudioExtension(updated.name).toLowerCase();
        var hasLyric =
            updated.lyricSource != null ||
            store.hasLyric(serverId, updated.fsId);
        final images = <MusicCloudFile>[];
        for (final f in siblings) {
          if (f.isDir) continue;
          final lower = f.name.toLowerCase();
          if (lower == '$stem.lrc') {
            if (hasLyric) continue;
            final raw = await _fetchText(source, f);
            if (raw != null && raw.trim().isNotEmpty) {
              final parsed = parseLrc(raw, source: 'sibling');
              if (!parsed.isEmpty) {
                await store.saveLyric(serverId, updated.fsId, parsed);
                updated = updated.copyWith(
                  lyricSource: 'sibling',
                  lyricNotFoundAtMs: 0,
                );
                hasLyric = true;
              }
            }
          } else if (_isImageFile(lower)) {
            images.add(f);
          }
        }
        final coverAllowed =
            updated.coverSource == null || updated.coverSource == 'sibling';
        if (coverAllowed && images.isNotEmpty) {
          MusicCloudFile? chosen;
          for (final f in images) {
            if (stripAudioExtension(f.name).toLowerCase() == stem) {
              chosen = f;
              break;
            }
          }
          if (chosen == null) {
            for (final name in const [
              'cover',
              'folder',
              'front',
              'album',
              'albumart',
              'thumb',
            ]) {
              for (final f in images) {
                if (stripAudioExtension(f.name).toLowerCase() == name) {
                  chosen = f;
                  break;
                }
              }
              if (chosen != null) break;
            }
          }
          if (chosen != null) {
            try {
              final bytes = await source.fetchBytes(
                chosen.fsId,
                maxBytes: 8 * 1024 * 1024,
              );
              if (bytes.isNotEmpty && bytes.length <= 8 * 1024 * 1024) {
                final key = MusicCatalogStore.albumCoverKey(updated);
                await store.saveCover(serverId, key, bytes);
                updated = updated.copyWith(coverSource: 'sibling');
              }
            } catch (_) {
              // 封面读取失败忽略
            }
          }
        }
        updated = updated.copyWith(siblingChecked: true);
      } catch (_) {
        // 目录读取失败：保持 siblingChecked=false 以便下次重试
      }
    }

    // ---- 3) 在线刮削 ----
    if (settings.scrapeEnabled) {
      final hasLyric =
          updated.lyricSource != null ||
          store.hasLyric(serverId, updated.fsId);
      final hasCover =
          updated.coverSource != null ||
          store.hasCover(serverId, MusicCatalogStore.albumCoverKey(updated));
      final scrapeNotFound =
          !force &&
          updated.scrapeNotFoundAtMs != null &&
          now - updated.scrapeNotFoundAtMs! < _notFoundRetryMs;
      final lyricNotFound =
          !force &&
          updated.lyricNotFoundAtMs != null &&
          now - updated.lyricNotFoundAtMs! < _notFoundRetryMs;
      final needMeta =
          !updated.manualOverride &&
          !updated.hasCoreMetadata &&
          !scrapeNotFound;
      final needLyric = !hasLyric && !lyricNotFound;
      final needCover = !hasCover && !scrapeNotFound;

      if (needMeta || needLyric || needCover) {
        var result = MusicScrapeResult.empty;
        try {
          result = await _scraper.scrape(
            title: updated.displayTitle,
            artist: updated.hasKnownArtist ? updated.artist : null,
            album: updated.hasKnownAlbum ? updated.album : null,
            durationMs: updated.durationMs,
            enableNetease: settings.sourceNetease,
            enableQq: settings.sourceQq,
            enableLrclib: settings.sourceLrclib,
            needLyric: needLyric,
            needCover: needCover,
          );
        } catch (_) {
          // 网络异常：不写入未找到标记，下次重试
        }
        if (result.matched) {
          if (!updated.manualOverride) {
            updated = updated.copyWith(
              title: _nonEmpty(result.title) ?? updated.title,
              artist: _nonEmpty(result.artist) ?? updated.artist,
              album: _nonEmpty(result.album) ?? updated.album,
              year: result.year ?? updated.year,
            );
          }
          if (needLyric) {
            final rawLyric = result.lyricRaw?.trim();
            if (result.hasLyric && rawLyric != null && rawLyric.isNotEmpty) {
              final parsed = parseLrc(
                rawLyric,
                translationRaw: result.translationRaw,
                source: result.source ?? 'scrape',
              );
              if (!parsed.isEmpty) {
                await store.saveLyric(serverId, updated.fsId, parsed);
                updated = updated.copyWith(
                  lyricSource: result.source ?? 'scrape',
                  lyricNotFoundAtMs: 0,
                );
              } else {
                updated = updated.copyWith(lyricNotFoundAtMs: now);
              }
            } else {
              updated = updated.copyWith(lyricNotFoundAtMs: now);
            }
          }
          if (needCover && result.hasCover) {
            final coverUrl = result.coverUrl;
            if (coverUrl != null) {
              final bytes = await _scraper.downloadCover(
                coverUrl,
                referer: result.coverReferer,
              );
              if (bytes != null && bytes.isNotEmpty) {
                final key = MusicCatalogStore.albumCoverKey(updated);
                await store.saveCover(serverId, key, bytes);
                updated = updated.copyWith(coverSource: result.source ?? 'scrape');
              }
            }
          }
          updated = updated.copyWith(
            scrapeSource: result.source ?? 'scrape',
            matchConfidence: result.confidence,
            scrapeNotFoundAtMs: 0,
          );
        } else {
          updated = updated.copyWith(
            scrapeNotFoundAtMs: now,
            lyricNotFoundAtMs: needLyric ? now : updated.lyricNotFoundAtMs,
          );
        }
      }
    }

    // ---- 4) 标记已存在的本地歌词/封面 ----
    if (updated.lyricSource == null &&
        store.hasLyric(serverId, updated.fsId)) {
      updated = updated.copyWith(lyricSource: 'local');
    }
    if (updated.coverSource == null &&
        store.hasCover(serverId, MusicCatalogStore.albumCoverKey(updated))) {
      updated = updated.copyWith(coverSource: 'local');
    }
    return updated;
  }

  MusicTrack _applyTags(MusicTrack track, AudioTagData tags) {
    final tech = track.copyWith(
      durationMs: tags.durationMs ?? track.durationMs,
      bitrate: tags.bitrate ?? track.bitrate,
      sampleRate: tags.sampleRate ?? track.sampleRate,
      bitDepth: tags.bitDepth ?? track.bitDepth,
      channels: tags.channels ?? track.channels,
    );
    if (track.manualOverride) return tech;
    return tech.copyWith(
      title: _nonEmpty(tags.title) ?? track.title,
      artist: _nonEmpty(tags.artist) ?? track.artist,
      albumArtist: _nonEmpty(tags.albumArtist) ?? track.albumArtist,
      album: _nonEmpty(tags.album) ?? track.album,
      trackNo: tags.trackNo ?? track.trackNo,
      discNo: tags.discNo ?? track.discNo,
      year: tags.year ?? track.year,
      genre: _nonEmpty(tags.genre) ?? track.genre,
    );
  }

  Future<List<MusicCloudFile>> _listDirCached(
    String serverId,
    MusicSource source,
    String dir,
  ) {
    final key = '$serverId|$dir';
    if (_siblingCache.length > 256) _siblingCache.clear();
    return _siblingCache.putIfAbsent(key, () => source.listDir(dir));
  }

  Future<String?> _fetchText(MusicSource source, MusicCloudFile file) async {
    try {
      final bytes = await source.fetchBytes(file.fsId, maxBytes: 1024 * 1024);
      if (bytes.isEmpty) return null;
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  static bool _isImageFile(String lowerName) {
    return lowerName.endsWith('.jpg') ||
        lowerName.endsWith('.jpeg') ||
        lowerName.endsWith('.png') ||
        lowerName.endsWith('.webp');
  }

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _backfillDurations({
    required String serverId,
    required MusicSource source,
  }) async {
    final library = ref.read(musicLibraryProvider);
    if (library.serverId != serverId) return;
    final missing = [
      for (final t in library.tracks)
        if (t.durationMs == null) t,
    ];
    if (missing.isEmpty) return;
    const chunkSize = 100;
    final updates = <MusicTrack>[];
    for (var i = 0; i < missing.length; i += chunkSize) {
      if (ref.read(activeServerProvider)?.id != serverId) break;
      final chunk = missing.sublist(
        i,
        i + chunkSize > missing.length ? missing.length : i + chunkSize,
      );
      Map<int, MusicFileMetaInfo> metas;
      try {
        metas = await source.probeFileMetas([for (final t in chunk) t.fsId]);
      } catch (_) {
        continue;
      }
      for (final t in chunk) {
        final meta = metas[t.fsId];
        if (meta == null) continue;
        if (meta.durationMs == null && meta.bitrate == null) continue;
        updates.add(
          t.copyWith(
            durationMs: meta.durationMs ?? t.durationMs,
            bitrate: meta.bitrate ?? t.bitrate,
          ),
        );
      }
    }
    if (updates.isNotEmpty) {
      ref.read(musicLibraryProvider.notifier).applyTrackUpdates(updates);
    }
  }

  // -------------------------------------------------------------------------
  // 手动纠错
  // -------------------------------------------------------------------------

  ServerConfig? _serverFor(String serverId) {
    for (final s in ref.read(serverListProvider)) {
      if (s.id == serverId) return s;
    }
    return null;
  }

  /// 手动搜索候选（使用当前刮削源设置）。
  Future<List<MusicScrapeCandidate>> searchCandidates(
    MusicTrack track, {
    String? titleOverride,
    String? artistOverride,
  }) async {
    final settings = ref.read(musicSettingsProvider);
    final title = _nonEmpty(titleOverride) ?? track.displayTitle;
    final artist =
        _nonEmpty(artistOverride) ??
        (track.hasKnownArtist ? track.artist : null);
    return _scraper.search(
      title: title,
      artist: artist,
      album: track.hasKnownAlbum ? track.album : null,
      durationMs: track.durationMs,
      enableNetease: settings.sourceNetease,
      enableQq: settings.sourceQq,
      enableLrclib: settings.sourceLrclib,
    );
  }

  /// 应用手动选择的刮削候选（标记 manualOverride，后续自动刮削不再覆盖）。
  Future<void> applyCandidate(
    MusicTrack track,
    MusicScrapeCandidate candidate,
  ) async {
    final store = _store;
    final oldKey = MusicCatalogStore.albumCoverKey(track);
    var updated = track.copyWith(
      title: _nonEmpty(candidate.title) ?? track.title,
      artist: _nonEmpty(candidate.artist) ?? track.artist,
      album: _nonEmpty(candidate.album) ?? track.album,
      year: candidate.year ?? track.year,
      manualOverride: true,
      scrapeSource: candidate.source,
      matchConfidence: candidate.score,
      scrapeNotFoundAtMs: 0,
    );
    final newKey = MusicCatalogStore.albumCoverKey(updated);
    if (oldKey != newKey) {
      await _copyCoverIfExists(store, track.serverId, oldKey, newKey);
    }
    if (candidate.hasLyric) {
      final raw = candidate.lyricRaw!.trim();
      final parsed = parseLrc(
        raw,
        translationRaw: candidate.translationRaw,
        source: candidate.source,
      );
      if (!parsed.isEmpty) {
        await store.saveLyric(track.serverId, track.fsId, parsed);
        updated = updated.copyWith(
          lyricSource: candidate.source,
          lyricNotFoundAtMs: 0,
        );
      }
    }
    if (candidate.hasCover) {
      final bytes = await _scraper.downloadCover(
        candidate.coverUrl!,
        referer: candidate.coverReferer,
      );
      if (bytes != null && bytes.isNotEmpty) {
        await store.saveCover(track.serverId, newKey, bytes);
        updated = updated.copyWith(coverSource: candidate.source);
      }
    }
    ref.read(musicLibraryProvider.notifier).applyTrackUpdate(updated);
    await ref.read(musicLibraryProvider.notifier).flushCatalog();
  }

  /// 保存手动编辑的元数据。
  Future<void> saveManualEdit(
    MusicTrack track, {
    required String title,
    required String artist,
    required String album,
    required String albumArtist,
    int? trackNo,
    int? discNo,
    int? year,
    String? genre,
  }) async {
    final store = _store;
    final oldKey = MusicCatalogStore.albumCoverKey(track);
    final updated = track.copyWith(
      title: title.trim(),
      artist: artist.trim(),
      album: album.trim(),
      albumArtist: albumArtist.trim(),
      trackNo: trackNo ?? track.trackNo,
      discNo: discNo ?? track.discNo,
      year: year ?? track.year,
      genre: genre?.trim() ?? track.genre,
      manualOverride: true,
    );
    final newKey = MusicCatalogStore.albumCoverKey(updated);
    if (oldKey != newKey) {
      await _copyCoverIfExists(store, track.serverId, oldKey, newKey);
    }
    ref.read(musicLibraryProvider.notifier).applyTrackUpdate(updated);
    await ref.read(musicLibraryProvider.notifier).flushCatalog();
  }

  /// 手动设置歌词（LRC 文本或纯文本）。
  Future<bool> setLyric(
    MusicTrack track,
    String raw, {
    String? source,
  }) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final parsed = parseLrc(trimmed, source: source ?? 'manual');
    if (parsed.isEmpty) return false;
    final store = _store;
    await store.saveLyric(track.serverId, track.fsId, parsed);
    final updated = track.copyWith(
      lyricSource: source ?? 'manual',
      lyricNotFoundAtMs: 0,
    );
    ref.read(musicLibraryProvider.notifier).applyTrackUpdate(updated);
    await ref.read(musicLibraryProvider.notifier).flushCatalog();
    return true;
  }

  /// 清除歌词（并延迟自动重新刮削）。
  Future<void> clearLyric(MusicTrack track) async {
    final store = _store;
    await store.deleteLyric(track.serverId, track.fsId);
    final updated = track.copyWith(
      clearLyricSource: true,
      lyricNotFoundAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    ref.read(musicLibraryProvider.notifier).applyTrackUpdate(updated);
    await ref.read(musicLibraryProvider.notifier).flushCatalog();
  }

  Future<void> _copyCoverIfExists(
    MusicCatalogStore store,
    String serverId,
    String oldKey,
    String newKey,
  ) async {
    if (oldKey == newKey) return;
    if (store.hasCover(serverId, newKey)) return;
    final oldPath = store.coverPath(serverId, oldKey);
    if (oldPath == null) return;
    try {
      final bytes = await File(oldPath).readAsBytes();
      if (bytes.isNotEmpty) {
        await store.saveCover(serverId, newKey, bytes);
      }
    } catch (_) {
      // 忽略复制失败
    }
  }
}

final musicEnrichmentProvider =
    NotifierProvider<MusicEnrichmentNotifier, MusicEnrichmentStatus>(
      MusicEnrichmentNotifier.new,
    );
