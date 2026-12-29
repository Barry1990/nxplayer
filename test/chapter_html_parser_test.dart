import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/data/ebooks/chapter_html_parser.dart';

String _textOf(Map<String, dynamic> block) {
  final spans = (block['spans'] as List?) ?? const [];
  return spans
      .map((s) => ((s as Map)['t'] as String?) ?? '')
      .join();
}

List<Map<String, dynamic>> _spansOf(Map<String, dynamic> block) {
  final spans = (block['spans'] as List?) ?? const [];
  return spans.cast<Map<String, dynamic>>();
}

void main() {
  group('parseChapterBlocks — 结构', () {
    test('headings keep level and are forced bold', () {
      final blocks = parseChapterBlocks(
        '<h1>第一章</h1><h3>小节</h3>',
        Directory.systemTemp.path,
      );
      expect(blocks, hasLength(2));
      expect(blocks[0]['type'], 'heading');
      expect(blocks[0]['level'], 1);
      expect(_textOf(blocks[0]), '第一章');
      expect(_spansOf(blocks[0]).single['b'], true);
      expect(blocks[1]['level'], 3);
      expect(blocks[1]['type'], 'heading');
    });

    test('paragraphs split on block tags and trim surrounding whitespace', () {
      final blocks = parseChapterBlocks(
        '<div><p>  第一段  </p><p>第二段</p></div>',
        Directory.systemTemp.path,
      );
      expect(blocks.map((b) => b['type']).toList(), ['paragraph', 'paragraph']);
      expect(_textOf(blocks[0]), '第一段');
      expect(_textOf(blocks[1]), '第二段');
    });

    test('blockquote, list items and horizontal rules', () {
      final blocks = parseChapterBlocks(
        '<blockquote>引用内容</blockquote>'
        '<ul><li>条目一</li><li>条目二</li></ul>'
        '<hr/>',
        Directory.systemTemp.path,
      );
      expect(blocks.map((b) => b['type']).toList(),
          ['quote', 'bullet', 'bullet', 'hr']);
      expect(_textOf(blocks[0]), '引用内容');
      expect(_textOf(blocks[1]), '条目一');
      expect(_textOf(blocks[2]), '条目二');
      expect(blocks[3].containsKey('spans'), isFalse);
    });

    test('pre keeps newlines and uses monospace flag', () {
      final blocks = parseChapterBlocks(
        '<pre>line1\n  line2</pre>',
        Directory.systemTemp.path,
      );
      expect(blocks, hasLength(1));
      expect(blocks.single['type'], 'pre');
      final span = _spansOf(blocks.single).single;
      expect(span['t'], 'line1\n  line2');
      expect(span['m'], true);
    });

    test('table row cells are joined with separator and th is bold', () {
      final blocks = parseChapterBlocks(
        '<table><tr><th>名称</th><td>数值</td></tr></table>',
        Directory.systemTemp.path,
      );
      expect(blocks, hasLength(1));
      expect(blocks.single['type'], 'paragraph');
      expect(_textOf(blocks.single), '名称  |  数值');
      final spans = _spansOf(blocks.single);
      expect(spans.first['b'], true);
      expect(spans.last['b'], isNull);
    });

    test('br becomes a newline span inside the paragraph', () {
      final blocks = parseChapterBlocks(
        '<p>上行<br>下行</p>',
        Directory.systemTemp.path,
      );
      expect(blocks, hasLength(1));
      expect(_textOf(blocks.single), '上行\n下行');
    });
  });

  group('parseChapterBlocks — 行内样式', () {
    test('maps semantic tags to span flags', () {
      final blocks = parseChapterBlocks(
        '<p>'
        '<b>bold</b>'
        '<i>ital</i>'
        '<u>under</u>'
        '<s>strike</s>'
        '<code>mono</code>'
        '<a href="https://example.com">link</a>'
        '</p>',
        Directory.systemTemp.path,
      );
      final spans = _spansOf(blocks.single);
      Map<String, dynamic> spanFor(String t) =>
          spans.firstWhere((s) => s['t'] == t);
      expect(spanFor('bold')['b'], true);
      expect(spanFor('ital')['i'], true);
      expect(spanFor('under')['u'], true);
      expect(spanFor('strike')['s'], true);
      expect(spanFor('mono')['m'], true);
      expect(spanFor('link')['l'], true);
    });

    test('nested inline styles combine', () {
      final blocks = parseChapterBlocks(
        '<p><strong><em>both</em></strong></p>',
        Directory.systemTemp.path,
      );
      final span = _spansOf(blocks.single).single;
      expect(span['t'], 'both');
      expect(span['b'], true);
      expect(span['i'], true);
    });

    test('inline style attribute sets bold/italic/underline/strike', () {
      final blocks = parseChapterBlocks(
        '<p><span style="font-weight: 700; font-style: italic; '
        'text-decoration: underline line-through;">styled</span></p>',
        Directory.systemTemp.path,
      );
      final span = _spansOf(blocks.single).single;
      expect(span['t'], 'styled');
      expect(span['b'], true);
      expect(span['i'], true);
      expect(span['u'], true);
      expect(span['s'], true);
    });

    test('whitespace is normalized across text nodes', () {
      final blocks = parseChapterBlocks(
        '<p>  Hello \n\t  world  </p>',
        Directory.systemTemp.path,
      );
      expect(_textOf(blocks.single), 'Hello world');
    });
  });

  group('parseChapterBlocks — 过滤与图片', () {
    test('script/style/head are skipped entirely', () {
      final blocks = parseChapterBlocks(
        '<head><title>T</title></head>'
        '<p>前<script>evil()</script>中<style>.x{color:red}</style>后</p>',
        Directory.systemTemp.path,
      );
      expect(blocks, hasLength(1));
      expect(_textOf(blocks.single), '前中后');
    });

    test('empty input and whitespace-only input produce no blocks', () {
      final base = Directory.systemTemp.path;
      expect(parseChapterBlocks('', base), isEmpty);
      expect(parseChapterBlocks('   \n  <p>  </p>', base), isEmpty);
    });

    test('images resolve only when the local file exists', () {
      final root = Directory.systemTemp.createTempSync('nxhtml_');
      addTearDown(() => root.deleteSync(recursive: true));
      final bookDir = Directory('${root.path}/book')..createSync();
      final imgDir = Directory('${bookDir.path}/img')..createSync();
      File('${imgDir.path}/pic.png').writeAsBytesSync([1, 2, 3]);
      File('${root.path}/secret.png').writeAsBytesSync([4, 5, 6]);

      final blocks = parseChapterBlocks(
        '<p>前文</p>'
        '<img src="img/pic.png">'
        '<img src="https://example.com/remote.png">'
        '<img src="img/missing.png">'
        '<img src="../secret.png">'
        '<img href="img/pic.png">',
        bookDir.path,
      );

      final images = blocks.where((b) => b['type'] == 'image').toList();
      expect(images, hasLength(2));
      for (final img in images) {
        expect(img['src'], '${imgDir.path}/pic.png');
        expect(File(img['src'] as String).existsSync(), isTrue);
      }
      expect(blocks.first['type'], 'paragraph');
      expect(_textOf(blocks.first), '前文');
    });

    test('image flushing closes the preceding paragraph', () {
      final root = Directory.systemTemp.createTempSync('nxhtml2_');
      addTearDown(() => root.deleteSync(recursive: true));
      File('${root.path}/a.png').writeAsBytesSync([1]);

      final blocks = parseChapterBlocks(
        '<p>段落一<img src="a.png">段落二</p>',
        root.path,
      );
      expect(blocks.map((b) => b['type']).toList(),
          ['paragraph', 'image', 'paragraph']);
      expect(_textOf(blocks[0]), '段落一');
      expect(_textOf(blocks[2]), '段落二');
    });
  });
}
