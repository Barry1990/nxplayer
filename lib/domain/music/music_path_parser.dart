import '../models/cloud_library.dart';
import 'music_models.dart';

/// 从网盘路径与文件名推断出的音乐元数据（无内嵌标签时兜底）。
class ParsedMusicPath {
  final String title;
  final String? artist;
  final String? album;
  final int? trackNo;
  final int? discNo;

  const ParsedMusicPath({
    required this.title,
    this.artist,
    this.album,
    this.trackNo,
    this.discNo,
  });

  @override
  String toString() =>
      'ParsedMusicPath(title: $title, artist: $artist, album: $album, '
      'trackNo: $trackNo, discNo: $discNo)';
}

final RegExp _discDirRe = RegExp(
  r'^(?:cd|disc|disk)\s*(\d{1,2})$',
  caseSensitive: false,
);

final RegExp _discPrefixRe = RegExp(
  r'^(?:cd|disc|disk)\s*(\d{1,2})(?:[\s._\-]+|$)',
  caseSensitive: false,
);

final RegExp _trackPrefixRe = RegExp(
  r'^(\d{1,3})([\s.\-_、)）]+)(.+)$',
);

final RegExp _cjkRe = RegExp(r'[\u4e00-\u9fff]');

String _cleanText(String raw) {
  var text = raw
      .replaceAll('_', ' ')
      .replaceAll(RegExp(r'[（(]\s*[)）]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // 去掉首尾的装饰性符号
  text = text.replaceAll(RegExp(r'^[\s\-–—·.]+|[\s\-–—·]+$'), '').trim();
  return text;
}

String? _splitArtistTitle(String part, {required bool allowSingleDash}) {
  final separators = <String>[' - ', ' – ', ' — ', ' － ', ' —', '–'];
  for (final sep in separators) {
    final idx = part.indexOf(sep);
    if (idx > 0 && idx < part.length - sep.length) {
      final left = _cleanText(part.substring(0, idx));
      final right = _cleanText(part.substring(idx + sep.length));
      if (left.isNotEmpty && right.isNotEmpty && left.length <= 48) {
        return '$left\n$right';
      }
    }
  }
  if (allowSingleDash) {
    final idx = part.indexOf('-');
    if (idx > 0 && idx < part.length - 1) {
      final left = _cleanText(part.substring(0, idx));
      final right = _cleanText(part.substring(idx + 1));
      if (left.isNotEmpty &&
          right.isNotEmpty &&
          left.length <= 32 &&
          (_cjkRe.hasMatch(left) || _cjkRe.hasMatch(right))) {
        return '$left\n$right';
      }
    }
  }
  return null;
}

/// 解析音乐文件路径，返回推断出的标题/歌手/专辑/曲号/碟号。
///
/// 支持常见结构：`/音乐/歌手/专辑/01 - 歌名.flac`、`/音乐/歌手 - 歌名.mp3`、
/// `/音乐/专辑/01. 歌名.flac`、多碟 `CD1/Disc 2` 子目录等；目录结构不固定时
/// 尽量从「最靠近文件的层级」取歌手与专辑。
ParsedMusicPath parseMusicPath({
  required String path,
  required String root,
  required String fileName,
}) {
  final base = _cleanText(stripAudioExtension(fileName));
  var working = base;
  int? trackNo;
  int? discNo;

  // 1) 文件名中的碟号前缀（如 "CD1 - 01. xxx"）
  final discPrefix = _discPrefixRe.firstMatch(working);
  if (discPrefix != null) {
    final rest = working.substring(discPrefix.end).trim();
    if (rest.isNotEmpty) {
      discNo = int.tryParse(discPrefix.group(1)!);
      working = rest;
    }
  }

  // 2) 文件名中的曲号前缀（01 - / 01. / 1_ / 01 ）；纯空格分隔要求前导 0 避免误伤 "7 Years"
  final trackMatch = _trackPrefixRe.firstMatch(working);
  if (trackMatch != null) {
    final digits = trackMatch.group(1)!;
    final separator = trackMatch.group(2)!;
    final rest = _cleanText(trackMatch.group(3)!);
    final sepIsSpace = separator.trim().isEmpty;
    final acceptable = !sepIsSpace ||
        digits.startsWith('0') ||
        digits.length >= 2;
    if (acceptable && rest.isNotEmpty) {
      final n = int.tryParse(digits);
      if (n != null && n > 0 && n <= 999) {
        trackNo = n;
        working = rest;
      }
    }
  }

  // 3) 文件名中的「歌手 - 歌名」
  String? artist;
  String title = working;
  final split = _splitArtistTitle(working, allowSingleDash: true);
  if (split != null) {
    final parts = split.split('\n');
    artist = parts[0];
    title = parts[1];
  }
  title = _cleanText(title);
  if (title.isEmpty) title = base;

  // 4) 目录层级：剥离根目录，丢弃碟号目录
  final normalizedPath = normalizeCloudPath(path);
  final normalizedRoot = normalizeCloudPath(root);
  var parentDir = musicParentDir(normalizedPath);
  var relative = parentDir;
  if (normalizedRoot != '/') {
    if (relative == normalizedRoot) {
      relative = '';
    } else if (relative.startsWith('$normalizedRoot/')) {
      relative = relative.substring(normalizedRoot.length + 1);
    } else if (relative.startsWith('/')) {
      relative = relative.substring(1);
    }
  } else if (relative.startsWith('/')) {
    relative = relative.substring(1);
  }
  final dirs = relative
      .split('/')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  while (dirs.isNotEmpty) {
    final discMatch = _discDirRe.firstMatch(dirs.last);
    if (discMatch == null) break;
    discNo ??= int.tryParse(discMatch.group(1)!);
    dirs.removeLast();
  }

  String? album;
  if (dirs.isNotEmpty) {
    album = _cleanText(dirs.last);
    if (album.isEmpty) album = null;
  }
  if (dirs.length >= 2) {
    final dirArtist = _cleanText(dirs[dirs.length - 2]);
    final cleanedDirArtist = dirArtist.replaceFirst(
      RegExp(r'^(?:cd|disc|disk)\s*\d+$', caseSensitive: false),
      '',
    ).trim();
    if (artist == null &&
        cleanedDirArtist.isNotEmpty &&
        !RegExp(r'^\d+$').hasMatch(cleanedDirArtist)) {
      artist = cleanedDirArtist;
    }
  }

  return ParsedMusicPath(
    title: title,
    artist: artist,
    album: album,
    trackNo: trackNo,
    discNo: discNo,
  );
}
