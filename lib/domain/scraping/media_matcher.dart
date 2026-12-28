import 'dart:math' as math;

/// TMDB 搜索结果候选条目（领域层精简模型）。
class ScrapeCandidate {
  final int id;
  final String title;
  final String? originalTitle;
  final int? year;
  final double popularity;
  final String? posterPath;
  final String? backdropPath;
  final double? voteAverage;

  const ScrapeCandidate({
    required this.id,
    required this.title,
    this.originalTitle,
    this.year,
    this.popularity = 0,
    this.posterPath,
    this.backdropPath,
    this.voteAverage,
  });
}

/// 自动匹配阈值：综合得分达到该值才采纳。
const double kAutoMatchThreshold = 0.68;

/// 标题归一化：小写、去变音符、去除标点、压缩空白。
String normalizeTitle(String input) {
  var text = input.toLowerCase();
  text = _stripDiacritics(text);
  text = text.replaceAll('&', ' and ');
  // 非字母数字、非 CJK 统一视为分隔符
  text = text.replaceAll(
    RegExp(r"[^a-z0-9\u4e00-\u9fff]+"),
    ' ',
  );
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _stripDiacritics(String text) {
  const map = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
    'ñ': 'n', 'ç': 'c', 'ý': 'y', 'ÿ': 'y',
  };
  final buffer = StringBuffer();
  for (final ch in text.split('')) {
    buffer.write(map[ch] ?? ch);
  }
  return buffer.toString();
}

/// 计算两个标题的相似度（0~1），兼顾英文词序与中文无空格标题。
double titleSimilarity(String query, ScrapeCandidate candidate) {
  final normalizedQuery = normalizeTitle(query);
  if (normalizedQuery.isEmpty) return 0;
  final variants = <String>{normalizedQuery};
  if (normalizedQuery.startsWith('the ')) {
    variants.add(normalizedQuery.substring(4));
  }
  final candidateTitles = <String>[
    candidate.title,
    if (candidate.originalTitle != null && candidate.originalTitle!.isNotEmpty)
      candidate.originalTitle!,
  ];
  var best = 0.0;
  for (final raw in candidateTitles) {
    final normalizedCandidate = normalizeTitle(raw);
    if (normalizedCandidate.isEmpty) continue;
    final candidateVariants = <String>{normalizedCandidate};
    if (normalizedCandidate.startsWith('the ')) {
      candidateVariants.add(normalizedCandidate.substring(4));
    }
    for (final a in variants) {
      for (final b in candidateVariants) {
        final sim = _pairSimilarity(a, b);
        if (sim > best) best = sim;
      }
    }
  }
  return best;
}

double _pairSimilarity(String a, String b) {
  if (a == b) return 1.0;
  if (a.isEmpty || b.isEmpty) return 0;
  var best = 0.0;

  // 1) 包含关系（如 "The Lion King" 与 "The Lion King 1½"）
  if (a.contains(b) || b.contains(a)) {
    final shorter = math.min(a.length, b.length);
    final longer = math.max(a.length, b.length);
    final ratio = shorter / longer;
    if (ratio >= 0.45) {
      best = math.max(best, 0.72 + 0.22 * ratio);
    }
  }

  // 2) 词级 Dice 系数（英文标题效果最佳）
  final tokensA = a.split(' ');
  final tokensB = b.split(' ');
  best = math.max(best, _dice(tokensA, tokensB));

  // 3) 字符二元组 Dice（适配中文等无空格标题）
  if (_containsCjk(a) || _containsCjk(b)) {
    best = math.max(best, _dice(_bigrams(a), _bigrams(b)));
  }

  // 4) 编辑距离相似度兜底
  final maxLen = math.max(a.length, b.length);
  if (maxLen > 0) {
    final lev = 1.0 - _levenshtein(a, b) / maxLen;
    best = math.max(best, lev);
  }
  return best.clamp(0.0, 1.0);
}

bool _containsCjk(String text) {
  return RegExp(r'[\u4e00-\u9fff]').hasMatch(text);
}

List<String> _bigrams(String text) {
  final clean = text.replaceAll(' ', '');
  if (clean.length <= 1) return [clean];
  final result = <String>[];
  for (var i = 0; i < clean.length - 1; i++) {
    result.add(clean.substring(i, i + 2));
  }
  return result;
}

double _dice(List<String> a, List<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final counts = <String, int>{};
  for (final token in a) {
    counts[token] = (counts[token] ?? 0) + 1;
  }
  var intersection = 0;
  for (final token in b) {
    final c = counts[token] ?? 0;
    if (c > 0) {
      intersection++;
      counts[token] = c - 1;
    }
  }
  return 2 * intersection / (a.length + b.length);
}

int _levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  var curr = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    curr[0] = i;
    final ca = a.codeUnitAt(i - 1);
    for (var j = 1; j <= b.length; j++) {
      final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
      final minValue = math.min(
        math.min(curr[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + cost,
      );
      curr[j] = minValue;
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}

/// 候选综合评分：标题相似度 + 年份加权 + 热度微调。
double scoreCandidate({
  required String query,
  int? year,
  required ScrapeCandidate candidate,
}) {
  var score = titleSimilarity(query, candidate);
  if (year != null && candidate.year != null) {
    final diff = (year - candidate.year!).abs();
    if (diff == 0) {
      score += 0.16;
    } else if (diff == 1) {
      score += 0.05;
    } else {
      score -= 0.35;
    }
  }
  if (candidate.popularity.isFinite && candidate.popularity > 0) {
    final bonus = (math.log(candidate.popularity + 1) / math.ln10).clamp(0, 3) *
        0.01;
    score += bonus;
  }
  return score.clamp(0.0, 1.0);
}

/// 从候选列表中选出最佳匹配，未达阈值返回 null。
({ScrapeCandidate candidate, double score})? pickBestCandidate({
  required String query,
  int? year,
  required List<ScrapeCandidate> candidates,
  double threshold = kAutoMatchThreshold,
}) {
  ScrapeCandidate? best;
  var bestScore = 0.0;
  for (final candidate in candidates) {
    final score = scoreCandidate(query: query, year: year, candidate: candidate);
    if (score > bestScore ||
        (score == bestScore && best != null && candidate.popularity > best.popularity)) {
      best = candidate;
      bestScore = score;
    }
  }
  if (best == null || bestScore < threshold) return null;
  return (candidate: best, score: bestScore);
}

/// 从 `1994-06-15` 形式的日期中提取年份。
int? yearFromDate(String? date) {
  if (date == null || date.length < 4) return null;
  return int.tryParse(date.substring(0, 4));
}
