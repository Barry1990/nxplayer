import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// 在线刮削候选（手动纠错时可直接选用）。
class MusicScrapeCandidate {
  final String source;
  final String title;
  final String? artist;
  final String? album;
  final int? year;
  final int? durationMs;
  final String? coverUrl;
  final String? coverReferer;
  final String? lyricRaw;
  final String? translationRaw;
  final double score;

  const MusicScrapeCandidate({
    required this.source,
    required this.title,
    this.artist,
    this.album,
    this.year,
    this.durationMs,
    this.coverUrl,
    this.coverReferer,
    this.lyricRaw,
    this.translationRaw,
    required this.score,
  });

  bool get hasSyncedLyric {
    final raw = lyricRaw;
    if (raw == null || raw.trim().isEmpty) return false;
    return RegExp(r'\[\d{1,3}:\d{1,2}').hasMatch(raw);
  }

  bool get hasLyric => lyricRaw != null && lyricRaw!.trim().isNotEmpty;

  bool get hasCover => coverUrl != null && coverUrl!.trim().isNotEmpty;
}

/// 一次刮削的合并结果（按候选优先级合并歌词、封面与元数据）。
class MusicScrapeResult {
  final bool matched;
  final double confidence;
  final String? title;
  final String? artist;
  final String? album;
  final int? year;
  final String? source;
  final String? lyricRaw;
  final String? translationRaw;
  final bool lyricSynced;
  final String? coverUrl;
  final String? coverReferer;

  const MusicScrapeResult({
    this.matched = false,
    this.confidence = 0,
    this.title,
    this.artist,
    this.album,
    this.year,
    this.source,
    this.lyricRaw,
    this.translationRaw,
    this.lyricSynced = false,
    this.coverUrl,
    this.coverReferer,
  });

  static const MusicScrapeResult empty = MusicScrapeResult();

  bool get hasLyric => lyricRaw != null && lyricRaw!.trim().isNotEmpty;

  bool get hasCover => coverUrl != null && coverUrl!.trim().isNotEmpty;

  bool get hasMeta =>
      (title?.trim().isNotEmpty ?? false) ||
      (artist?.trim().isNotEmpty ?? false) ||
      (album?.trim().isNotEmpty ?? false) ||
      year != null;
}

String _normalizeText(String raw) {
  final lower = raw.toLowerCase();
  final buf = StringBuffer();
  for (final rune in lower.runes) {
    final isAsciiAlphaNum =
        (rune >= 0x30 && rune <= 0x39) || (rune >= 0x61 && rune <= 0x7a);
    final isCjk = (rune >= 0x4e00 && rune <= 0x9fff);
    final isKana = (rune >= 0x3040 && rune <= 0x30ff);
    final isHangul = (rune >= 0xac00 && rune <= 0xd7af);
    if (isAsciiAlphaNum || isCjk || isKana || isHangul) {
      buf.writeCharCode(rune);
    } else {
      buf.write(' ');
    }
  }
  return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

double _bigramDice(String a, String b) {
  final sa = a.replaceAll(' ', '');
  final sb = b.replaceAll(' ', '');
  if (sa.isEmpty || sb.isEmpty) return 0;
  if (sa == sb) return 1;
  if (sa.length < 2 || sb.length < 2) return 0;
  final counts = <String, int>{};
  for (var i = 0; i < sa.length - 1; i++) {
    final gram = sa.substring(i, i + 2);
    counts[gram] = (counts[gram] ?? 0) + 1;
  }
  var overlap = 0;
  for (var i = 0; i < sb.length - 1; i++) {
    final gram = sb.substring(i, i + 2);
    final current = counts[gram] ?? 0;
    if (current > 0) {
      overlap += 1;
      counts[gram] = current - 1;
    }
  }
  return 2 * overlap / ((sa.length - 1) + (sb.length - 1));
}

double _similarity(String a, String b) {
  final na = _normalizeText(a);
  final nb = _normalizeText(b);
  if (na.isEmpty || nb.isEmpty) return 0;
  if (na == nb) return 1;
  if (na.length >= 2 && nb.length >= 2 && (na.contains(nb) || nb.contains(na))) {
    return 0.85;
  }
  return _bigramDice(na, nb);
}

bool _isUnknownArtist(String? artist) {
  final a = artist?.trim() ?? '';
  if (a.isEmpty) return true;
  const unknowns = {'未知歌手', '未知', 'unknown', 'unknown artist', 'va', 'various artists'};
  return unknowns.contains(a.toLowerCase());
}

double _scoreCandidate({
  required String title,
  required String artist,
  int? durationMs,
  required String candidateTitle,
  String? candidateArtist,
  int? candidateDurationMs,
  String? source,
}) {
  final titleScore = _similarity(title, candidateTitle);
  if (titleScore < 0.2) return 0;
  final artistScore = _isUnknownArtist(artist)
      ? 0.6
      : _similarity(artist, candidateArtist ?? '');
  var score = 0.62 * titleScore + 0.23 * artistScore;
  if (durationMs != null &&
      durationMs > 0 &&
      candidateDurationMs != null &&
      candidateDurationMs > 0) {
    final diff = (durationMs - candidateDurationMs).abs();
    if (diff <= 2000) {
      score += 0.15;
    } else if (diff <= 5000) {
      score += 0.09;
    } else if (diff <= 15000) {
      score += 0.02;
    } else {
      score -= 0.12;
    }
  } else {
    score += 0.04;
  }
  // 歌词源额外补偿：LRCLIB 仅提供歌词，标题/歌手匹配度高时也应可用
  if (source == 'lrclib' && titleScore >= 0.85) {
    score += 0.05;
  }
  return score.clamp(0.0, 1.0);
}

String _htmlUnescape(String input) {
  var out = input.replaceAllMapped(
    RegExp(r'&#x([0-9a-fA-F]+);'),
    (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
  );
  out = out.replaceAllMapped(
    RegExp(r'&#(\d+);'),
    (m) => String.fromCharCode(int.parse(m.group(1)!)),
  );
  return out
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}

const String _browserUa =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

/// 音乐元数据/歌词/封面刮削：网易云 + QQ 音乐 + LRCLIB。
class MusicScraper {
  final Dio _dio;

  MusicScraper({Dio? dio})
      : _dio =
            dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
                headers: const {'Accept': 'application/json, text/plain, */*'},
              ),
            );

  static const double matchThreshold = 0.55;

  /// 搜索并返回按匹配度排序的候选列表（每个源最多 1 个候选，附带歌词/封面）。
  Future<List<MusicScrapeCandidate>> search({
    required String title,
    String? artist,
    String? album,
    int? durationMs,
    bool enableNetease = true,
    bool enableQq = true,
    bool enableLrclib = true,
    bool needLyric = true,
    bool needCover = true,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return const [];
    final cleanArtist = (artist ?? '').trim();
    final candidates = <MusicScrapeCandidate>[];

    final tasks = <Future<void>>[];
    if (enableNetease) {
      tasks.add(
        _searchNetease(
          title: cleanTitle,
          artist: cleanArtist,
          album: album,
          durationMs: durationMs,
          needLyric: needLyric,
        ).then((c) {
          if (c != null) candidates.add(c);
        }).catchError((_) {}),
      );
    }
    if (enableQq) {
      tasks.add(
        _searchQq(
          title: cleanTitle,
          artist: cleanArtist,
          durationMs: durationMs,
          needLyric: needLyric,
          needCover: needCover,
        ).then((c) {
          if (c != null) candidates.add(c);
        }).catchError((_) {}),
      );
    }
    if (enableLrclib) {
      tasks.add(
        _searchLrclib(
          title: cleanTitle,
          artist: cleanArtist,
          durationMs: durationMs,
        ).then((c) {
          if (c != null) candidates.add(c);
        }).catchError((_) {}),
      );
    }
    await Future.wait(tasks);
    // 同步歌词优先，其次匹配度
    candidates.sort((a, b) {
      final bySynced = (b.hasSyncedLyric ? 1 : 0).compareTo(
        a.hasSyncedLyric ? 1 : 0,
      );
      if (bySynced != 0) return bySynced;
      return b.score.compareTo(a.score);
    });
    return candidates;
  }

  /// 自动刮削：返回合并后的最佳结果。
  Future<MusicScrapeResult> scrape({
    required String title,
    String? artist,
    String? album,
    int? durationMs,
    bool enableNetease = true,
    bool enableQq = true,
    bool enableLrclib = true,
    bool needLyric = true,
    bool needCover = true,
  }) async {
    final candidates = await search(
      title: title,
      artist: artist,
      album: album,
      durationMs: durationMs,
      enableNetease: enableNetease,
      enableQq: enableQq,
      enableLrclib: enableLrclib,
      needLyric: needLyric,
      needCover: needCover,
    );
    return mergeCandidates(candidates, needLyric: needLyric, needCover: needCover);
  }

  /// 合并候选：主候选提供元数据，缺失的歌词/封面从后续候选补齐。
  MusicScrapeResult mergeCandidates(
    List<MusicScrapeCandidate> candidates, {
    bool needLyric = true,
    bool needCover = true,
  }) {
    final usable = candidates
        .where((c) => c.score >= matchThreshold)
        .toList();
    if (usable.isEmpty) return MusicScrapeResult.empty;
    final primary = usable.first;
    String? lyricRaw;
    String? translationRaw;
    String? coverUrl;
    String? coverReferer;
    bool lyricSynced = false;
    if (needLyric) {
      // 优先同步歌词，其次纯文本歌词
      final synced = usable.where((c) => c.hasSyncedLyric);
      final withLyric = synced.isNotEmpty
          ? synced.first
          : usable.where((c) => c.hasLyric).firstOrNull;
      if (withLyric != null) {
        lyricRaw = withLyric.lyricRaw;
        translationRaw = withLyric.translationRaw;
        lyricSynced = withLyric.hasSyncedLyric;
      }
    }
    if (needCover) {
      final withCover = usable.where((c) => c.hasCover).firstOrNull;
      if (withCover != null) {
        coverUrl = withCover.coverUrl;
        coverReferer = withCover.coverReferer;
      }
    }
    return MusicScrapeResult(
      matched: true,
      confidence: primary.score,
      title: primary.title,
      artist: primary.artist,
      album: primary.album,
      year: primary.year,
      source: primary.source,
      lyricRaw: lyricRaw,
      translationRaw: translationRaw,
      lyricSynced: lyricSynced,
      coverUrl: coverUrl,
      coverReferer: coverReferer,
    );
  }

  /// 下载封面图片（限制 5MB）。
  Future<Uint8List?> downloadCover(String url, {String? referer}) async {
    if (url.trim().isEmpty) return null;
    try {
      final response = await _dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          maxRedirects: 5,
          validateStatus: (s) => s != null && s >= 200 && s < 300,
          headers: {
            'User-Agent': _browserUa,
            'Accept': 'image/*,*/*',
            if (referer != null && referer.isNotEmpty) 'Referer': referer,
          },
        ),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        return null;
      }
      return Uint8List.fromList(bytes);
    } catch (_) {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // 网易云音乐
  // -------------------------------------------------------------------------

  Future<MusicScrapeCandidate?> _searchNetease({
    required String title,
    required String artist,
    String? album,
    int? durationMs,
    required bool needLyric,
  }) async {
    final keyword = _isUnknownArtist(artist) ? title : '$title $artist';
    final response = await _dio.get<dynamic>(
      'https://music.163.com/api/search/get/web',
      queryParameters: {
        's': keyword,
        'type': 1,
        'offset': 0,
        'total': true,
        'limit': 10,
      },
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          'User-Agent': _browserUa,
          'Referer': 'https://music.163.com/',
        },
      ),
    );
    final decoded = jsonDecode(response.data as String? ?? '');
    if (decoded is! Map) return null;
    final result = decoded['result'];
    if (result is! Map) return null;
    final songs = result['songs'];
    if (songs is! List) return null;

    MusicScrapeCandidate? best;
    int? bestSongId;
    for (final raw in songs) {
      if (raw is! Map) continue;
      final name = raw['name'] as String? ?? '';
      if (name.isEmpty) continue;
      final artistsRaw = raw['artists'];
      final artistNames = <String>[];
      if (artistsRaw is List) {
        for (final a in artistsRaw) {
          if (a is Map && a['name'] is String) {
            artistNames.add(a['name'] as String);
          }
        }
      }
      final albumRaw = raw['album'];
      String? albumName;
      String? picUrl;
      if (albumRaw is Map) {
        albumName = albumRaw['name'] as String?;
        picUrl = albumRaw['picUrl'] as String?;
        final picId = albumRaw['picId'];
        if ((picUrl == null || picUrl.isEmpty) &&
            picId is num &&
            picId > 0) {
          picUrl = 'https://p1.music.126.net/${albumRaw['picId']}.jpg';
        }
      }
      final duration = (raw['duration'] as num?)?.toInt();
      final score = _scoreCandidate(
        title: title,
        artist: artist,
        durationMs: durationMs,
        candidateTitle: name,
        candidateArtist: artistNames.join(' / '),
        candidateDurationMs: duration,
        source: 'netease',
      );
      if (best != null && score <= best.score) continue;
      best = MusicScrapeCandidate(
        source: 'netease',
        title: name,
        artist: artistNames.isEmpty ? null : artistNames.join(' / '),
        album: albumName,
        durationMs: duration,
        coverUrl: (picUrl != null && picUrl.isNotEmpty)
            ? _neteaseCoverUrl(picUrl)
            : null,
        coverReferer: 'https://music.163.com/',
        score: score,
      );
      bestSongId = (raw['id'] as num?)?.toInt();
    }
    if (best == null) return null;
    if (!needLyric || bestSongId == null || best.score < matchThreshold) {
      return best;
    }
    final lyric = await _fetchNeteaseLyric(bestSongId);
    if (lyric == null) return best;
    return MusicScrapeCandidate(
      source: best.source,
      title: best.title,
      artist: best.artist,
      album: best.album,
      durationMs: best.durationMs,
      coverUrl: best.coverUrl,
      coverReferer: best.coverReferer,
      lyricRaw: lyric.$1,
      translationRaw: lyric.$2,
      score: best.score,
    );
  }

  String _neteaseCoverUrl(String raw) {
    if (raw.contains('126.net')) {
      return raw.contains('?') ? '$raw&param=500y500' : '$raw?param=500y500';
    }
    return raw;
  }

  Future<(String, String?)?> _fetchNeteaseLyric(int songId) async {
    try {
      final response = await _dio.get<dynamic>(
        'https://music.163.com/api/song/lyric',
        queryParameters: {'id': songId, 'lv': 1, 'kv': 1, 'tv': -1},
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'User-Agent': _browserUa,
            'Referer': 'https://music.163.com/',
          },
        ),
      );
      final decoded = jsonDecode(response.data as String? ?? '');
      if (decoded is! Map) return null;
      final lrc = decoded['lrc'];
      final lyric = lrc is Map ? (lrc['lyric'] as String? ?? '') : '';
      if (lyric.trim().isEmpty) return null;
      String? translation;
      final tlyric = decoded['tlyric'];
      if (tlyric is Map) {
        final raw = tlyric['lyric'] as String? ?? '';
        if (raw.trim().isNotEmpty) translation = raw;
      }
      return (lyric, translation);
    } catch (_) {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // QQ 音乐
  // -------------------------------------------------------------------------

  Future<MusicScrapeCandidate?> _searchQq({
    required String title,
    required String artist,
    int? durationMs,
    required bool needLyric,
    required bool needCover,
  }) async {
    final keyword = _isUnknownArtist(artist) ? title : '$title $artist';
    final response = await _dio.get<dynamic>(
      'https://c.y.qq.com/soso/fcgi-bin/client_search_cp',
      queryParameters: {
        'w': keyword,
        'p': 1,
        'n': 10,
        'format': 'json',
        'new_json': 1,
      },
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          'User-Agent': _browserUa,
          'Referer': 'https://y.qq.com/',
        },
      ),
    );
    final body = (response.data as String? ?? '').trim();
    if (body.isEmpty) return null;
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final data = decoded['data'];
    if (data is! Map) return null;
    final song = data['song'];
    if (song is! Map) return null;
    final list = song['list'];
    if (list is! List) return null;

    MusicScrapeCandidate? best;
    String? bestMid;
    for (final raw in list) {
      if (raw is! Map) continue;
      final name =
          (raw['title'] as String?) ?? (raw['name'] as String?) ?? '';
      if (name.isEmpty) continue;
      final singerRaw = raw['singer'];
      final singers = <String>[];
      if (singerRaw is List) {
        for (final s in singerRaw) {
          if (s is Map && s['name'] is String) {
            singers.add(s['name'] as String);
          }
        }
      }
      final albumRaw = raw['album'];
      String? albumName;
      String? albumMid;
      if (albumRaw is Map) {
        albumName = albumRaw['name'] as String?;
        albumMid = albumRaw['mid'] as String?;
      }
      final interval = (raw['interval'] as num?)?.toInt();
      final durationMsCandidate = interval != null && interval > 0
          ? interval * 1000
          : null;
      final score = _scoreCandidate(
        title: title,
        artist: artist,
        durationMs: durationMs,
        candidateTitle: name,
        candidateArtist: singers.join(' / '),
        candidateDurationMs: durationMsCandidate,
        source: 'qq',
      );
      if (best != null && score <= best.score) continue;
      best = MusicScrapeCandidate(
        source: 'qq',
        title: name,
        artist: singers.isEmpty ? null : singers.join(' / '),
        album: albumName,
        durationMs: durationMsCandidate,
        coverUrl: (needCover && albumMid != null && albumMid.isNotEmpty)
            ? 'https://y.gtimg.cn/music/photo_new/T002R500x500M000$albumMid.jpg'
            : null,
        coverReferer: 'https://y.qq.com/',
        score: score,
      );
      bestMid = raw['mid'] as String?;
    }
    if (best == null) return null;
    if (!needLyric || bestMid == null || bestMid.isEmpty || best.score < matchThreshold) {
      return best;
    }
    final lyric = await _fetchQqLyric(bestMid);
    if (lyric == null) return best;
    return MusicScrapeCandidate(
      source: best.source,
      title: best.title,
      artist: best.artist,
      album: best.album,
      durationMs: best.durationMs,
      coverUrl: best.coverUrl,
      coverReferer: best.coverReferer,
      lyricRaw: lyric.$1,
      translationRaw: lyric.$2,
      score: best.score,
    );
  }

  Future<(String, String?)?> _fetchQqLyric(String mid) async {
    try {
      final response = await _dio.get<dynamic>(
        'https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg',
        queryParameters: {
          'songmid': mid,
          'format': 'json',
          'nobase64': 1,
        },
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'User-Agent': _browserUa,
            'Referer': 'https://y.qq.com/',
          },
        ),
      );
      final body = (response.data as String? ?? '').trim();
      if (body.isEmpty) return null;
      Map<String, dynamic>? decoded;
      try {
        final raw = jsonDecode(body);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {
        // 部分响应带 jsonp 包装
      }
      if (decoded == null) {
        final start = body.indexOf('{');
        final end = body.lastIndexOf('}');
        if (start < 0 || end <= start) return null;
        final raw = jsonDecode(body.substring(start, end + 1));
        if (raw is! Map<String, dynamic>) return null;
        decoded = raw;
      }
      final lyric = _htmlUnescape(decoded['lyric'] as String? ?? '').trim();
      if (lyric.isEmpty || lyric == '此歌曲为没有填词的纯音乐，请您欣赏') {
        return null;
      }
      final transRaw = _htmlUnescape(decoded['trans'] as String? ?? '').trim();
      return (lyric, transRaw.isEmpty ? null : transRaw);
    } catch (_) {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // LRCLIB
  // -------------------------------------------------------------------------

  Future<MusicScrapeCandidate?> _searchLrclib({
    required String title,
    required String artist,
    int? durationMs,
  }) async {
    final response = await _dio.get<dynamic>(
      'https://lrclib.net/api/search',
      queryParameters: {
        'track_name': title,
        if (!_isUnknownArtist(artist)) 'artist_name': artist,
      },
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          'User-Agent': 'nxplayer/1.0 (https://github.com/nxplayer)',
          'Accept': 'application/json',
        },
      ),
    );
    final decoded = jsonDecode(response.data as String? ?? '');
    if (decoded is! List) return null;
    MusicScrapeCandidate? best;
    for (final raw in decoded) {
      if (raw is! Map) continue;
      final trackName = raw['trackName'] as String? ?? '';
      if (trackName.isEmpty) continue;
      final artistName = raw['artistName'] as String?;
      final albumName = raw['albumName'] as String?;
      final duration = (raw['duration'] as num?)?.toDouble();
      final candidateDurationMs =
          duration != null && duration > 0 ? (duration * 1000).round() : null;
      final synced = raw['syncedLyrics'] as String?;
      final plain = raw['plainLyrics'] as String?;
      final lyricRaw = (synced != null && synced.trim().isNotEmpty)
          ? synced
          : (plain != null && plain.trim().isNotEmpty ? plain : null);
      if (lyricRaw == null) continue;
      final score = _scoreCandidate(
        title: title,
        artist: artist,
        durationMs: durationMs,
        candidateTitle: trackName,
        candidateArtist: artistName,
        candidateDurationMs: candidateDurationMs,
        source: 'lrclib',
      );
      if (best != null && score <= best.score) continue;
      best = MusicScrapeCandidate(
        source: 'lrclib',
        title: trackName,
        artist: artistName,
        album: albumName,
        durationMs: candidateDurationMs,
        lyricRaw: lyricRaw,
        score: score,
      );
    }
    return best;
  }
}
