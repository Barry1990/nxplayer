import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// 章节 XHTML → 可序列化块模型。
///
/// 纯函数，可在 isolate 中运行，结果可直接通过 SendPort 传递。
/// 每块结构：
/// - 文本块：`{'type': 'paragraph'|'heading'|'quote'|'bullet'|'pre', 'level'?: 1..6, 'spans': [...]}`
/// - 分隔线：`{'type': 'hr'}`
/// - 图片：`{'type': 'image', 'src': 本地绝对路径}`
/// span 结构：`{'t': 文本, 'b'?: 粗体, 'i'?: 斜体, 'u'?: 下划线, 's'?: 删除线, 'm'?: 等宽, 'l'?: 链接}`
List<Map<String, dynamic>> parseChapterBlocks(String html, String baseDir) {
  final fragment = html_parser.parseFragment(html);
  final blocks = <Map<String, dynamic>>[];
  var spans = <Map<String, dynamic>>[];
  var currentType = 'paragraph';
  int? currentLevel;

  const blockTags = {
    'p',
    'div',
    'section',
    'article',
    'main',
    'header',
    'footer',
    'aside',
    'figure',
    'figcaption',
    'center',
    'body',
    'table',
    'tbody',
    'thead',
    'ul',
    'ol',
    'dl',
    'dt',
    'dd',
  };
  const skipTags = {
    'script',
    'style',
    'head',
    'title',
    'svg',
    'noscript',
    'meta',
    'link',
  };
  const headingLevels = {
    'h1': 1,
    'h2': 2,
    'h3': 3,
    'h4': 4,
    'h5': 5,
    'h6': 6,
  };

  void flush() {
    final cleaned = _trimSpans(spans);
    spans = <Map<String, dynamic>>[];
    if (cleaned.isEmpty) return;
    blocks.add({
      'type': currentType,
      'level': ?currentLevel,
      'spans': cleaned,
    });
  }

  void addText(String text, _InlineStyle style, {bool pre = false}) {
    if (text.isEmpty) return;
    if (pre) {
      final t = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      if (t.isNotEmpty) spans.add(style.toSpan(t));
      return;
    }
    var t = text
        .replaceAll('\r\n', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('\t', ' ')
        .replaceAll(RegExp(r' {2,}'), ' ');
    if (t.trim().isEmpty) {
      if (spans.isNotEmpty && t.isNotEmpty) {
        spans.add(const {'t': ' '});
      }
      return;
    }
    // 保留跨 span 边界处的单空格
    if (t.startsWith(' ') && spans.isEmpty) t = t.substring(1);
    spans.add(style.toSpan(t));
  }

  void walk(dom.Node node, _InlineStyle style, {bool pre = false}) {
    if (node is dom.Text) {
      addText(node.text, style, pre: pre);
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName?.toLowerCase() ?? '';
    if (skipTags.contains(tag)) return;

    if (tag == 'br') {
      spans.add(style.toSpan('\n'));
      return;
    }
    if (tag == 'img' || tag == 'image') {
      final src = node.attributes['src'] ??
          node.attributes['xlink:href'] ??
          node.attributes['href'];
      final resolved = _resolveLocalImage(src, baseDir);
      if (resolved != null) {
        flush();
        blocks.add({'type': 'image', 'src': resolved});
      }
      return;
    }
    if (tag == 'hr') {
      flush();
      blocks.add(const {'type': 'hr'});
      return;
    }

    final headingLevel = headingLevels[tag];
    if (headingLevel != null) {
      flush();
      final prevType = currentType;
      final prevLevel = currentLevel;
      currentType = 'heading';
      currentLevel = headingLevel;
      for (final child in node.nodes) {
        walk(child, style.copyWith(bold: true), pre: pre);
      }
      flush();
      currentType = prevType;
      currentLevel = prevLevel;
      return;
    }
    if (tag == 'blockquote') {
      flush();
      final prevType = currentType;
      final prevLevel = currentLevel;
      currentType = 'quote';
      currentLevel = null;
      for (final child in node.nodes) {
        walk(child, style, pre: pre);
      }
      flush();
      currentType = prevType;
      currentLevel = prevLevel;
      return;
    }
    if (tag == 'li') {
      flush();
      final prevType = currentType;
      currentType = 'bullet';
      for (final child in node.nodes) {
        walk(child, style, pre: pre);
      }
      flush();
      currentType = prevType;
      return;
    }
    if (tag == 'pre') {
      flush();
      final prevType = currentType;
      currentType = 'pre';
      for (final child in node.nodes) {
        walk(child, style.copyWith(mono: true), pre: true);
      }
      flush();
      currentType = prevType;
      return;
    }
    if (tag == 'tr') {
      flush();
      final cells = node.children
          .where((e) => const {'td', 'th'}.contains(e.localName?.toLowerCase()))
          .toList();
      for (var i = 0; i < cells.length; i++) {
        final cellStyle = cells[i].localName?.toLowerCase() == 'th'
            ? style.copyWith(bold: true)
            : style;
        for (final child in cells[i].nodes) {
          walk(child, cellStyle, pre: pre);
        }
        if (i < cells.length - 1) {
          spans.add(style.toSpan('  |  '));
        }
      }
      flush();
      return;
    }
    if (blockTags.contains(tag)) {
      flush();
      for (final child in node.nodes) {
        walk(child, style, pre: pre);
      }
      flush();
      return;
    }

    // 行内元素
    var childStyle = style;
    switch (tag) {
      case 'b':
      case 'strong':
        childStyle = style.copyWith(bold: true);
      case 'i':
      case 'em':
      case 'cite':
        childStyle = style.copyWith(italic: true);
      case 'u':
      case 'ins':
        childStyle = style.copyWith(underline: true);
      case 's':
      case 'strike':
      case 'del':
        childStyle = style.copyWith(strike: true);
      case 'code':
      case 'kbd':
      case 'tt':
      case 'samp':
        childStyle = style.copyWith(mono: true);
      case 'a':
        childStyle = style.copyWith(link: true);
      case 'span':
      case 'font':
        childStyle = _applyInlineStyleAttr(style, node.attributes['style']);
      default:
        break;
    }
    for (final child in node.nodes) {
      walk(child, childStyle, pre: pre);
    }
  }

  for (final child in fragment.nodes) {
    walk(child, const _InlineStyle());
  }
  flush();
  return blocks;
}

class _InlineStyle {
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final bool mono;
  final bool link;

  const _InlineStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.mono = false,
    this.link = false,
  });

  _InlineStyle copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strike,
    bool? mono,
    bool? link,
  }) {
    return _InlineStyle(
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      strike: strike ?? this.strike,
      mono: mono ?? this.mono,
      link: link ?? this.link,
    );
  }

  Map<String, dynamic> toSpan(String text) {
    return {
      't': text,
      if (bold) 'b': true,
      if (italic) 'i': true,
      if (underline) 'u': true,
      if (strike) 's': true,
      if (mono) 'm': true,
      if (link) 'l': true,
    };
  }
}

_InlineStyle _applyInlineStyleAttr(_InlineStyle base, String? style) {
  if (style == null || style.isEmpty) return base;
  final lower = style.toLowerCase();
  var result = base;
  if (lower.contains('font-weight') &&
      (lower.contains('bold') ||
          RegExp(r'font-weight\s*:\s*[6-9]00').hasMatch(lower))) {
    result = result.copyWith(bold: true);
  }
  if (lower.contains('font-style') && lower.contains('italic')) {
    result = result.copyWith(italic: true);
  }
  if (lower.contains('text-decoration-line') && lower.contains('underline') ||
      RegExp(r'text-decoration\s*:\s*[^;]*underline').hasMatch(lower)) {
    result = result.copyWith(underline: true);
  }
  if (lower.contains('line-through')) {
    result = result.copyWith(strike: true);
  }
  return result;
}

String? _resolveLocalImage(String? src, String baseDir) {
  if (src == null) return null;
  final trimmed = src.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.contains(':')) return null;
  final sep = Platform.pathSeparator;
  final rel = trimmed
      .replaceAll('\\', '/')
      .split('/')
      .where((s) => s.isNotEmpty && s != '.' && s != '..')
      .join(sep);
  if (rel.isEmpty) return null;
  final path = baseDir.endsWith(sep)
      ? '$baseDir$rel'
      : '$baseDir$sep$rel';
  if (File(path).existsSync()) return path;
  return null;
}

List<Map<String, dynamic>> _trimSpans(List<Map<String, dynamic>> input) {
  final list = <Map<String, dynamic>>[];
  for (final span in input) {
    final text = span['t'] as String? ?? '';
    if (text.isEmpty) continue;
    list.add({...span});
  }
  while (list.isNotEmpty) {
    final first = list.first;
    final text = (first['t'] as String?) ?? '';
    final trimmed = text.replaceFirst(RegExp(r'^[\s\u00A0]+'), '');
    if (trimmed.isEmpty) {
      list.removeAt(0);
    } else {
      first['t'] = trimmed;
      break;
    }
  }
  while (list.isNotEmpty) {
    final last = list.last;
    final text = (last['t'] as String?) ?? '';
    final trimmed = text.replaceFirst(RegExp(r'[\s\u00A0]+$'), '');
    if (trimmed.isEmpty) {
      list.removeLast();
    } else {
      last['t'] = trimmed;
      break;
    }
  }
  return list;
}
