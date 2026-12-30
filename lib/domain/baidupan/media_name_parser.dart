import '../models/media_item.dart';

/// 从网盘视频文件名解析出的结构化信息。
class ParsedMediaName {
  final String title;
  final int? year;
  final int? season;
  final int? episode;
  final MediaTechInfo techInfo;

  const ParsedMediaName({
    required this.title,
    this.year,
    this.season,
    this.episode,
    required this.techInfo,
  });

  bool get isEpisode => episode != null;

  @override
  String toString() {
    return 'ParsedMediaName(title: $title, year: $year, season: $season, '
        'episode: $episode, tech: ${techInfo.badges})';
  }
}

const Set<String> _videoExtensions = {
  'mp4',
  'mkv',
  'avi',
  'mov',
  'wmv',
  'flv',
  'ts',
  'm2ts',
  'mts',
  'webm',
  'rmvb',
  'rm',
  'mpg',
  'mpeg',
  'm4v',
  '3gp',
  'f4v',
  'vob',
  'm3u8',
  'strm',
};

/// 解析视频文件名（不含目录）。
ParsedMediaName parseMediaName(String filename) {
  final rawName = filename.trim();
  final ext = _extractExtension(rawName);
  final base = _stripExtension(rawName);
  final lower = base.toLowerCase();
  final techInfo = _extractTechInfo(base, lower, ext);

  var working = base;
  int? season;
  int? episode;
  // 集数标记之前的部分才是剧名；标记之后通常是分集标题/发布标签。
  String? titlePrefix;
  void captureTitlePrefix(String source, int markerStart) {
    if (titlePrefix != null || markerStart <= 0) return;
    final prefix = source.substring(0, markerStart);
    final probe = _stripAsciiBrackets(prefix).replaceAll(_techTokenRe, ' ');
    if (!RegExp(r'[A-Za-z\u4e00-\u9fff]').hasMatch(probe)) return;
    titlePrefix = prefix;
  }

  // 1) S01E02 / S1.E2 / S01E02E03（多集取第一集）
  final sxeRe = RegExp(r'[Ss](\d{1,2})[\s._-]*[Ee][Pp]?(\d{1,4})');
  final sxe = sxeRe.firstMatch(working);
  if (sxe != null) {
    captureTitlePrefix(working, sxe.start);
    season = int.tryParse(sxe.group(1)!);
    episode = int.tryParse(sxe.group(2)!);
    working = working.replaceRange(sxe.start, sxe.end, ' ');
  }

  // 2) 第N季 / 第N集（支持中文数字）
  final cnRe = RegExp(r'第\s*([0-9]+|[零〇一二两三四五六七八九十百]+)\s*([季部集话話回期])');
  for (final m in cnRe.allMatches(working).toList()) {
    final value = _parseNumber(m.group(1)!);
    if (value == null) continue;
    captureTitlePrefix(working, m.start);
    final unit = m.group(2)!;
    if (unit == '季' || unit == '部') {
      season ??= value;
    } else {
      episode ??= value;
    }
  }
  working = working.replaceAll(cnRe, ' ');

  // 3) Season 1
  final seasonRe = RegExp(r'[Ss]eason[\s._-]*(\d{1,2})');
  final seasonMatch = seasonRe.firstMatch(working);
  if (seasonMatch != null) {
    captureTitlePrefix(working, seasonMatch.start);
    season ??= int.tryParse(seasonMatch.group(1)!);
    working = working.replaceAll(seasonRe, ' ');
  }

  // 4) 单独 S01
  if (season == null) {
    final sRe = RegExp(r'(?:^|[\s._\-\[\(])[Ss](\d{1,2})(?=$|[\s._\-\]\)]|\.)');
    final sMatch = sRe.firstMatch(working);
    if (sMatch != null) {
      captureTitlePrefix(working, sMatch.start);
      season = int.tryParse(sMatch.group(1)!);
      working = working.replaceAll(sRe, ' ');
    }
  }

  // 5) EP01 / E01
  if (episode == null) {
    final epRe = RegExp(
      r'(?:^|[\s._\-\[\(])(?:EP|Ep|ep|E)[\s._-]?(\d{1,4})(?=$|[\s._\-\]\)])',
    );
    final epMatch = epRe.firstMatch(working);
    if (epMatch != null) {
      captureTitlePrefix(working, epMatch.start);
      episode = int.tryParse(epMatch.group(1)!);
      working = working.replaceAll(epRe, ' ');
    }
  }

  // 6) 动画常见 " - 03 "
  if (episode == null) {
    final animeDashRe = RegExp(
      r'[\s._]*[-–—]\s*(\d{1,3})(?:v\d)?(?=$|[\s._\-\[\(])',
    );
    final m = animeDashRe.firstMatch(working);
    if (m != null) {
      captureTitlePrefix(working, m.start);
      episode = int.tryParse(m.group(1)!);
      working = working.replaceRange(m.start, m.end, ' ');
    }
  }

  // 7) 方括号集数 [01]
  if (episode == null) {
    final bracketRe = RegExp(r'\[(\d{1,3})(?:v\d)?\]');
    for (final m in bracketRe.allMatches(working)) {
      final value = int.tryParse(m.group(1)!);
      if (value == null) continue;
      if (const {264, 265, 480, 576, 720}.contains(value)) continue;
      captureTitlePrefix(working, m.start);
      episode = value;
      working = working.replaceRange(m.start, m.end, ' ');
      break;
    }
  }

  // 8) 末尾数字 "Show 02"（要求两位数，避免误伤续集片名）
  if (episode == null) {
    final tailRe = RegExp(r'(?:^|[\s._\-])(\d{1,3})(?:v\d)?\s*$');
    final m = tailRe.firstMatch(working);
    if (m != null) {
      final rawDigits = m.group(1)!;
      final value = int.tryParse(rawDigits);
      if (value != null &&
          value > 0 &&
          (rawDigits.length >= 2 || rawDigits.startsWith('0'))) {
        captureTitlePrefix(working, m.start);
        episode = value;
        working = working.replaceRange(m.start, m.end, ' ');
      }
    }
  }

  // 年份：在去除集数标记后的文本上查找，排除分辨率 1920x1080 之类
  int? year;
  final yearRe = RegExp(r'(?:19|20)\d{2}');
  final maxYear = DateTime.now().year + 1;
  for (final m in yearRe.allMatches(working)) {
    final value = int.tryParse(m.group(0)!) ?? 0;
    if (value < 1900 || value > maxYear) continue;
    final before = m.start > 0 ? working[m.start - 1] : '';
    final after = m.end < working.length ? working[m.end] : '';
    if (_isDigitOrX(before) || _isDigitOrX(after)) continue;
    year = value;
    break;
  }

  var title = titlePrefix ?? working;
  if (year != null) {
    title = title.replaceAllMapped(
      RegExp('(^|[^0-9])$year(?=[^0-9]|\$)'),
      (m) => '${m.group(1)} ',
    );
  }
  title = title.replaceAllMapped(_techTokenRe, (m) {
    final matched = m.group(0)!;
    final first = matched[0];
    // 保留开括号，避免 "(2160p ... 发布组)" 被拆成残缺的半括号导致整组无法清除
    return (first == '(' || first == '[') ? first : ' ';
  });
  title = title.replaceAll(_cnTechTokenRe, ' ');
  title = _stripAsciiBrackets(title);
  // 去除末尾残留的发布组后缀 "-GROUP"
  title = title.replaceAll(RegExp(r'\s-[A-Za-z0-9@.]{2,}\s*$'), ' ');
  title = title.replaceAll(RegExp(r'[._]+'), ' ');
  title = title.replaceAll(RegExp(r'[\[\]【】()（）]'), ' ');
  title = title.replaceAll(RegExp(r'\s+'), ' ');
  title = title.trim();
  title = title.replaceAll(RegExp(r'^[\s\-–—~·:：,，/|]+'), '');
  title = title.replaceAll(RegExp(r'[\s\-–—~·:：,，/|]+$'), '');
  title = title.replaceAll(RegExp(r'\s+'), ' ').trim();

  if (title.isEmpty) {
    title = base.replaceAll(RegExp(r'[._]+'), ' ');
    title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
  if (title.isEmpty) title = rawName;

  return ParsedMediaName(
    title: title,
    year: year,
    season: season,
    episode: episode,
    techInfo: techInfo,
  );
}

/// 中文数字转整数（支持一 ~ 九百九十九）。
int? chineseNumeralToInt(String raw) {
  const digits = {
    '零': 0,
    '〇': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  if (raw.isEmpty) return null;
  var total = 0;
  var current = 0;
  for (final ch in raw.split('')) {
    if (digits.containsKey(ch)) {
      current = digits[ch]!;
    } else if (ch == '十') {
      total += (current == 0 ? 1 : current) * 10;
      current = 0;
    } else if (ch == '百') {
      total += (current == 0 ? 1 : current) * 100;
      current = 0;
    } else {
      return null;
    }
  }
  return total + current;
}

int? _parseNumber(String raw) {
  final ascii = int.tryParse(raw);
  if (ascii != null) return ascii;
  return chineseNumeralToInt(raw);
}

bool _isDigitOrX(String ch) {
  if (ch.isEmpty) return false;
  if (ch == 'x' || ch == 'X' || ch == '×' || ch == '*') return true;
  return ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;
}

String _extractExtension(String filename) {
  final idx = filename.lastIndexOf('.');
  if (idx <= 0 || idx >= filename.length - 1) return '';
  final ext = filename.substring(idx + 1).toLowerCase();
  if (!RegExp(r'^[a-z0-9]+$').hasMatch(ext) || ext.length > 5) return '';
  return ext;
}

String _stripExtension(String filename) {
  final ext = _extractExtension(filename);
  if (ext.isEmpty) return filename;
  return filename.substring(0, filename.length - ext.length - 1);
}

bool _isVideoExtension(String ext) => _videoExtensions.contains(ext.toLowerCase());

/// 判断文件扩展名是否为常见视频格式（未列出的扩展名由网盘 category 兜底）。
bool isSupportedVideoExtension(String filename) {
  return _isVideoExtension(_extractExtension(filename));
}

bool _hasToken(String lower, String pattern) {
  return RegExp(
    '(?:^|[^a-z0-9])(?:$pattern)(?=[^a-z0-9]|\$)',
    caseSensitive: false,
  ).hasMatch(lower);
}

MediaTechInfo _extractTechInfo(String base, String lower, String ext) {
  String? resolution;

  final dim = RegExp(r'(\d{3,4})\s*[x×]\s*(\d{3,4})').firstMatch(lower);
  if (dim != null) {
    resolution = _resolutionFromHeight(int.tryParse(dim.group(2)!) ?? 0);
  }
  resolution ??= () {
    if (_hasToken(lower, r'8k|4320p')) return '8K';
    if (_hasToken(lower, r'4k|2160p|uhd')) return '4K';
    if (_hasToken(lower, r'1440p')) return '1440P';
    if (_hasToken(lower, r'1080p|1080i|fhd')) return '1080P';
    if (_hasToken(lower, r'720p')) return '720P';
    if (_hasToken(lower, r'480p|576p')) return '480P';
    return null;
  }();

  String? dynamicRange;
  if (_hasToken(lower, r'dolby[ ._-]?vision|dovi') ||
      base.contains('杜比视界')) {
    dynamicRange = '杜比视界';
  } else if (_hasToken(lower, r'hdr10\+')) {
    dynamicRange = 'HDR10+';
  } else if (_hasToken(lower, r'hdr10')) {
    dynamicRange = 'HDR10';
  } else if (_hasToken(lower, r'hdr|hlg')) {
    dynamicRange = 'HDR';
  }

  String? videoCodec;
  if (_hasToken(lower, r'hevc|h[ .]?265|x265')) {
    videoCodec = 'H.265';
  } else if (_hasToken(lower, r'avc|h[ .]?264|x264')) {
    videoCodec = 'H.264';
  } else if (_hasToken(lower, r'av1')) {
    videoCodec = 'AV1';
  } else if (_hasToken(lower, r'vp9')) {
    videoCodec = 'VP9';
  }

  String? audioLabel;
  if (_hasToken(lower, r'atmos') || base.contains('杜比全景声')) {
    audioLabel = 'Atmos';
  } else if (_hasToken(lower, r'truehd')) {
    audioLabel = 'TrueHD';
  } else if (_hasToken(lower, r'dts[- ]?hd(?:[ ._-]?ma)?')) {
    audioLabel = 'DTS-HD';
  } else if (_hasToken(lower, r'dts')) {
    audioLabel = 'DTS';
  } else if (_hasToken(lower, r'ddp(?:[ .]?[57]\.[01])?|eac3|dd\+')) {
    audioLabel = 'DDP';
  } else if (_hasToken(lower, r'ac3|dd5[ .]?1')) {
    audioLabel = 'AC-3';
  } else if (_hasToken(lower, r'aac(?:[ .]?[57]\.[01])?')) {
    audioLabel = 'AAC';
  } else if (_hasToken(lower, r'flac')) {
    audioLabel = 'FLAC';
  }

  int? bitrate;
  final bitrateMatch =
      RegExp(r'(\d{1,3}(?:\.\d+)?)\s*mbps', caseSensitive: false)
          .firstMatch(lower);
  if (bitrateMatch != null) {
    final mbps = double.tryParse(bitrateMatch.group(1)!);
    if (mbps != null && mbps > 0) {
      bitrate = (mbps * 1000000).round();
    }
  }

  return MediaTechInfo(
    resolution: resolution,
    dynamicRange: dynamicRange,
    videoCodec: videoCodec,
    audioLabel: audioLabel,
    container: ext.isEmpty ? null : ext.toUpperCase(),
    bitrate: bitrate,
  );
}

String? _resolutionFromHeight(int height) {
  if (height >= 4000) return '8K';
  if (height >= 1800) return '4K';
  if (height >= 1300) return '1440P';
  if (height >= 900) return '1080P';
  if (height >= 680) return '720P';
  if (height >= 400) return '480P';
  return null;
}

final RegExp _techTokenRe = RegExp(
  r'(?:^|[\s._\-\[\(])(?:'
  r'4k|8k|uhd|fhd|'
  r'4320p|2160p|1440p|1080p|1080i|720p|576p|480p|'
  r'hdr10\+?|hdr|hlg|dovi|dolby[ ._-]?vision|'
  r'hevc|h[ .]?265|x265|h[ .]?264|x264|avc|av1|vp9|'
  r'atmos|truehd|dts[- ]?hd(?:[ ._-]?ma)?|dts|ddp(?:[ .]?[57]\.[01])?|dd5[ .]?1|eac3|ac3|aac(?:[ .]?[57]\.[01])?|flac|opus|'
  r'web[- .]?dl|webrip|blu[- ]?ray|bluray|bdrip|brrip|hdtv|dvdrip|remux|hdrip|'
  r'10bit|8bit|60fps|50fps|24fps|proper|repack'
  r')(?=$|[\s._\-\]\)])',
  caseSensitive: false,
);

final RegExp _cnTechTokenRe = RegExp(
  r'中文字幕|中英字幕|中英双字|双语字幕|特效字幕|中字|双语|国语|粤语|国粤双语|'
  r'杜比视界|杜比全景声|蓝光原盘|蓝光|高清|超清|原盘|高码|全集',
);

/// 移除纯 ASCII 的方括号/圆括号标签（发行组、分辨率、编码等），保留含中文的括号标题。
String _stripAsciiBrackets(String input) {
  final re = RegExp(r'\[[^\[\]]*\]|【[^【】]*】|\([^()]*\)|（[^（）]*）');
  return input.replaceAllMapped(re, (m) {
    final inner = m.group(0)!;
    final hasCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(inner);
    return hasCjk ? inner : ' ';
  });
}
