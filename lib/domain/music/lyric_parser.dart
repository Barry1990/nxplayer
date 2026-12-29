import 'dart:convert';

/// 一行歌词（带可选翻译）。
class LyricLine {
  final Duration time;
  final String text;
  final String? translation;

  const LyricLine({required this.time, required this.text, this.translation});

  LyricLine copyWith({String? text, String? translation, bool clearTranslation = false}) {
    return LyricLine(
      time: time,
      text: text ?? this.text,
      translation: clearTranslation ? null : (translation ?? this.translation),
    );
  }

  Map<String, dynamic> toJson() => {
    'timeMs': time.inMilliseconds,
    'text': text,
    if (translation != null) 'translation': translation,
  };

  factory LyricLine.fromJson(Map<String, dynamic> json) {
    return LyricLine(
      time: Duration(milliseconds: (json['timeMs'] as num?)?.toInt() ?? 0),
      text: json['text'] as String? ?? '',
      translation: json['translation'] as String?,
    );
  }
}

/// 解析后的歌词：同步歌词（lines 非空）或纯文本歌词。
class MusicLyric {
  final List<LyricLine> lines;
  final String? plainText;
  final String? source;
  final String? raw;
  final String? translationRaw;

  const MusicLyric({
    this.lines = const [],
    this.plainText,
    this.source,
    this.raw,
    this.translationRaw,
  });

  static const MusicLyric empty = MusicLyric();

  bool get isEmpty =>
      lines.isEmpty && (plainText == null || plainText!.trim().isEmpty);

  bool get isSynced => lines.isNotEmpty;

  /// 当前播放时间对应的歌词行下标（无同步歌词或早于第一行返回 -1）。
  int lineIndexAt(Duration position) {
    if (lines.isEmpty) return -1;
    final ms = position.inMilliseconds;
    if (ms < lines.first.time.inMilliseconds) return -1;
    var lo = 0;
    var hi = lines.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (lines[mid].time.inMilliseconds <= ms) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  MusicLyric copyWithOffset(int offsetMs) {
    if (offsetMs == 0 || lines.isEmpty) return this;
    return MusicLyric(
      lines: [
        for (final line in lines)
          LyricLine(
            time: line.time + Duration(milliseconds: offsetMs),
            text: line.text,
            translation: line.translation,
          ),
      ],
      plainText: plainText,
      source: source,
      raw: raw,
      translationRaw: translationRaw,
    );
  }

  Map<String, dynamic> toJson() => {
    'lines': lines.map((e) => e.toJson()).toList(),
    if (plainText != null) 'plainText': plainText,
    if (source != null) 'source': source,
    if (raw != null) 'raw': raw,
    if (translationRaw != null) 'translationRaw': translationRaw,
  };

  factory MusicLyric.fromJson(Map<String, dynamic> json) {
    return MusicLyric(
      lines: (json['lines'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(LyricLine.fromJson)
          .toList(),
      plainText: json['plainText'] as String?,
      source: json['source'] as String?,
      raw: json['raw'] as String?,
      translationRaw: json['translationRaw'] as String?,
    );
  }

  String encode() => jsonEncode(toJson());

  factory MusicLyric.decode(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) return MusicLyric.empty;
    return MusicLyric.fromJson(decoded);
  }
}

final RegExp _timestampRe = RegExp(
  r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]',
);

final RegExp _offsetRe = RegExp(r'\[offset:\s*([+-]?\d+)\]', caseSensitive: false);

final RegExp _metaTagRe = RegExp(r'^\[[a-zA-Z#]+:.*\]$');

int _parseTimestampMs(RegExpMatch m) {
  final minutes = int.tryParse(m.group(1) ?? '') ?? 0;
  final seconds = int.tryParse(m.group(2) ?? '') ?? 0;
  final fracRaw = m.group(3);
  var millis = 0;
  if (fracRaw != null && fracRaw.isNotEmpty) {
    if (fracRaw.length == 1) {
      millis = int.parse(fracRaw) * 100;
    } else if (fracRaw.length == 2) {
      millis = int.parse(fracRaw) * 10;
    } else {
      millis = int.parse(fracRaw.substring(0, 3));
    }
  }
  return minutes * 60 * 1000 + seconds * 1000 + millis;
}

class _RawLine {
  final int timeMs;
  final String text;

  const _RawLine(this.timeMs, this.text);
}

Map<int, String> _parseTimedRaw(String raw) {
  final result = <int, String>{};
  final lines = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  for (final line in lines) {
    final matches = _timestampRe.allMatches(line).toList();
    if (matches.isEmpty) continue;
    final text = line.replaceAll(_timestampRe, '').trim();
    if (text.isEmpty) continue;
    for (final m in matches) {
      final ms = _parseTimestampMs(m);
      final existing = result[ms];
      if (existing == null || existing.isEmpty) {
        result[ms] = text;
      }
    }
  }
  return result;
}

String _stripMetaLines(String raw) {
  final out = <String>[];
  for (final line in raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (_metaTagRe.hasMatch(trimmed)) continue;
    out.add(trimmed);
  }
  return out.join('\n');
}

/// 解析 LRC 同步歌词，可选合并翻译歌词（按时间戳对齐）。
///
/// 支持一行多时间戳、`[offset:]`、`[mm:ss.xx]` 与纯文本降级。
MusicLyric parseLrc(
  String raw, {
  String? translationRaw,
  String? source,
}) {
  final text = raw.replaceFirst('\uFEFF', '');
  final map = _parseTimedRaw(text);
  if (map.isEmpty) {
    final plain = _stripMetaLines(text);
    if (plain.isEmpty) return MusicLyric.empty;
    return MusicLyric(
      plainText: plain,
      source: source,
      raw: text,
      translationRaw: translationRaw,
    );
  }

  final offsetMatch = _offsetRe.firstMatch(text);
  var offsetMs = 0;
  if (offsetMatch != null) {
    offsetMs = int.tryParse(offsetMatch.group(1) ?? '') ?? 0;
  }

  final translationMap = translationRaw != null && translationRaw.trim().isNotEmpty
      ? _parseTimedRaw(translationRaw.replaceFirst('\uFEFF', ''))
      : const <int, String>{};
  // 翻译时间戳可能相差几毫秒，允许 ±30ms 对齐
  String? findTranslation(int timeMs) {
    if (translationMap.isEmpty) return null;
    final exact = translationMap[timeMs];
    if (exact != null) return exact;
    for (var delta = 1; delta <= 30; delta++) {
      final after = translationMap[timeMs + delta];
      if (after != null) return after;
      final before = translationMap[timeMs - delta];
      if (before != null) return before;
    }
    return null;
  }

  final rawLines = <_RawLine>[];
  map.forEach((ms, text) {
    rawLines.add(_RawLine(ms, text));
  });
  rawLines.sort((a, b) => a.timeMs.compareTo(b.timeMs));

  final lines = <LyricLine>[];
  for (final item in rawLines) {
    // 正 offset 表示歌词整体提前
    final adjusted = item.timeMs - offsetMs;
    final time = adjusted < 0 ? Duration.zero : Duration(milliseconds: adjusted);
    lines.add(
      LyricLine(
        time: time,
        text: item.text,
        translation: findTranslation(item.timeMs),
      ),
    );
  }
  return MusicLyric(
    lines: lines,
    source: source,
    raw: text,
    translationRaw: translationRaw,
  );
}

/// 从原始 LRC 中提取标题/歌手/专辑元信息（刮削参考）。
Map<String, String> parseLrcMeta(String raw) {
  final result = <String, String>{};
  final re = RegExp(r'^\[(ti|ar|al|by):(.*)\]$', caseSensitive: false);
  for (final line in raw.split('\n')) {
    final m = re.firstMatch(line.trim());
    if (m == null) continue;
    final value = m.group(2)?.trim() ?? '';
    if (value.isNotEmpty) result[m.group(1)!.toLowerCase()] = value;
  }
  return result;
}
