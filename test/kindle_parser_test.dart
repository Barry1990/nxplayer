import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/data/ebooks/kindle_book_parser.dart';
import 'package:nxplayer/domain/ebooks/ebook_models.dart';

// ---------------------------------------------------------------------------
// 合成 MOBI / KF8 测试夹具（真实 PDB 字节流）
// ---------------------------------------------------------------------------

/// 组装 PDB 容器（BOOKMOBI 类型）。
Uint8List _buildPdb(List<List<int>> records) {
  const headerSize = 78;
  const entrySize = 8;
  const gap = 2;
  final recordListEnd = headerSize + records.length * entrySize;

  final offsets = <int>[];
  var cursor = recordListEnd + gap;
  for (final r in records) {
    offsets.add(cursor);
    cursor += r.length;
  }

  final out = Uint8List(cursor);
  final view = ByteData.sublistView(out);
  const name = 'synthetic';
  out.setRange(0, name.length, name.codeUnits);
  view.setUint16(32, 0);
  view.setUint16(34, 0);
  for (var i = 0; i < 4; i++) {
    out[60 + i] = 'BOOK'.codeUnitAt(i);
    out[64 + i] = 'MOBI'.codeUnitAt(i);
  }
  view.setUint32(68, 0xFF);
  view.setUint16(76, records.length);

  for (var i = 0; i < records.length; i++) {
    final base = headerSize + i * entrySize;
    view.setUint32(base, offsets[i]);
    out[base + 7] = (i + 1) & 0xFF;
    out.setRange(offsets[i], offsets[i] + records[i].length, records[i]);
  }
  return out;
}

Uint8List _buildExth(List<(int, List<int>)> records) {
  var bodyLen = 0;
  for (final r in records) {
    bodyLen += 8 + r.$2.length;
  }
  final out = Uint8List(12 + bodyLen);
  final view = ByteData.sublistView(out);
  out.setRange(0, 4, 'EXTH'.codeUnits);
  view.setUint32(4, out.length);
  view.setUint32(8, records.length);
  var cursor = 12;
  for (final (type, data) in records) {
    view.setUint32(cursor, type);
    view.setUint32(cursor + 4, 8 + data.length);
    out.setRange(cursor + 8, cursor + 8 + data.length, data);
    cursor += 8 + data.length;
  }
  return out;
}

Uint8List _buildRecord0({
  required int fileVersion,
  int compression = 1, // 1 = 不压缩
  int textRecordCount = 1,
  int textLength = 0,
  List<(int, List<int>)> exth = const [],
  String fullName = '',
  int firstImageIndex = 0xFFFFFFFF,
  int? fdstRecord,
  int mobiHeaderLength = 232,
}) {
  final exthBlock = exth.isEmpty ? Uint8List(0) : _buildExth(exth);
  final nameBytes = fullName.codeUnits;
  final nameOffset = 16 + mobiHeaderLength + exthBlock.length;

  final out = Uint8List(nameOffset + nameBytes.length);
  final view = ByteData.sublistView(out);

  // PalmDOC header
  view.setUint16(0, compression);
  view.setUint32(4, textLength);
  view.setUint16(8, textRecordCount);
  view.setUint16(10, 4096);
  view.setUint16(12, 0); // 无加密

  // MOBI header
  out.setRange(16, 20, 'MOBI'.codeUnits);
  view.setUint32(20, mobiHeaderLength);

  void writeU32(int relOffset, int value) {
    if (relOffset + 4 > mobiHeaderLength) return;
    view.setUint32(16 + relOffset, value);
  }

  writeU32(8, 2); // mobi type: book
  writeU32(12, 65001); // text encoding: UTF-8
  writeU32(16, 0xABCDEF); // unique id
  writeU32(20, fileVersion);
  writeU32(64, 0xFFFFFFFF); // firstNonBookIndex: unset
  writeU32(68, nameBytes.isEmpty ? 0 : nameOffset);
  writeU32(72, nameBytes.length);
  writeU32(92, firstImageIndex);
  writeU32(112, exthBlock.isEmpty ? 0 : 0x40); // EXTH 标志
  writeU32(152, 0xFFFFFFFF); // drmOffset
  writeU32(156, 0xFFFFFFFF); // drmCount
  if (fdstRecord != null) writeU32(176, fdstRecord);

  if (exthBlock.isNotEmpty) {
    out.setRange(16 + mobiHeaderLength, nameOffset, exthBlock);
  }
  if (nameBytes.isNotEmpty) {
    out.setRange(nameOffset, out.length, nameBytes);
  }
  return out;
}

Uint8List _buildFdst(List<(int, int)> ranges) {
  final out = Uint8List(12 + ranges.length * 8);
  final view = ByteData.sublistView(out);
  out.setRange(0, 4, 'FDST'.codeUnits);
  view.setUint32(4, 12);
  view.setUint32(8, ranges.length);
  for (var i = 0; i < ranges.length; i++) {
    view.setUint32(12 + i * 8, ranges[i].$1);
    view.setUint32(12 + i * 8 + 4, ranges[i].$2);
  }
  return out;
}

/// 最小 PNG 头部（含 IHDR 宽高）+ 零填充至 4096 字节，
/// 足以通过图片格式嗅探与尺寸解析（解析器要求页面图片不少于 2048 字节）。
List<int> _pngRecord({required int width, required int height}) {
  final out = Uint8List(4096);
  const magic = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  out.setRange(0, magic.length, magic);
  final view = ByteData.sublistView(out);
  view.setUint32(8, 13); // IHDR 长度
  out.setRange(12, 16, 'IHDR'.codeUnits);
  view.setUint32(16, width);
  view.setUint32(20, height);
  return out;
}

List<int> _u32(int value) {
  final data = ByteData(4)..setUint32(0, value);
  return data.buffer.asUint8List().toList();
}

/// EXTH 类型常量（与 kindle_unpack 保持一致）
const _exthAuthor = 100;
const _exthCoverOffset = 201;
const _exthThumbnailOffset = 202;
const _exthUpdatedTitle = 503;

void main() {
  group('kindle token helpers', () {
    test('resolveKindleEmbedIndex is 1-based base32', () {
      expect(resolveKindleEmbedIndex('1'), 0);
      expect(resolveKindleEmbedIndex('2'), 1);
      expect(resolveKindleEmbedIndex('A'), 9);
      expect(resolveKindleEmbedIndex('10'), 31);
      expect(resolveKindleEmbedIndex('  3 '), 2);
      expect(resolveKindleEmbedIndex('0'), isNull);
      expect(resolveKindleEmbedIndex('-1'), isNull);
      expect(resolveKindleEmbedIndex(''), isNull);
      expect(resolveKindleEmbedIndex('xyz'), isNull);
    });

    test('resolveKindleFlowIndex is 0-based base32', () {
      expect(resolveKindleFlowIndex('0'), 0);
      expect(resolveKindleFlowIndex('1'), 1);
      expect(resolveKindleFlowIndex('A'), 10);
      expect(resolveKindleFlowIndex(' 10 '), 32);
      expect(resolveKindleFlowIndex('-1'), isNull);
      expect(resolveKindleFlowIndex(''), isNull);
    });

    test('decodeEbookText decodes UTF-8 and falls back to latin1', () {
      expect(decodeEbookText(Uint8List.fromList(utf8.encode('你好 world'))), '你好 world');
      expect(decodeEbookText(Uint8List.fromList([0xFF, 0xFE, 0x41])), 'ÿþA');
    });
  });

  group('visibleText / decodeHtmlEntities', () {
    test('strips head/script/style/comments and collapses whitespace', () {
      const html = '''
<html><head><title>隐藏</title><style>p{color:red}</style></head>
<body>
  <!-- 注释 -->
  <h1>第一章&nbsp;开始</h1>
  <script>alert('x')</script>
  <p>Hello &amp;   world</p>
</body></html>''';
      expect(visibleText(html), '第一章 开始 Hello & world');
      expect(htmlToPlainText('<p>a  b</p>'), 'a b');
    });

    test('decodes named and numeric entities and keeps unknown ones', () {
      expect(decodeHtmlEntities('&lt;tag&gt; &amp; &quot;q&quot; &apos;a&apos;'),
          '<tag> & "q" \'a\'');
      expect(decodeHtmlEntities('&#65;&#x42;&#X43;'), 'ABC');
      expect(decodeHtmlEntities('&mdash;&hellip;&ldquo;x&rdquo;'), '—…“x”');
      expect(decodeHtmlEntities('&unknown; &; &#0;'), '&unknown; &; &#0;');
    });
  });

  group('KindleBookParser.extract — 合成 MOBI7 漫画', () {
    late Directory workDir;

    setUp(() {
      workDir = Directory.systemTemp.createTempSync('nxmobi_comic_');
    });

    tearDown(() {
      if (workDir.existsSync()) workDir.deleteSync(recursive: true);
    });

    test('提取漫画页面、尺寸与封面', () {
      const html =
          '<html><body><img recindex="00001"/><img recindex="00002"/></body></html>';
      final htmlBytes = utf8.encode(html);
      final pdb = _buildPdb([
        _buildRecord0(
          fileVersion: 6,
          textLength: htmlBytes.length,
          firstImageIndex: 2,
          exth: [
            (_exthUpdatedTitle, utf8.encode('Synthetic Comic')),
            (_exthAuthor, utf8.encode('Ada Lovelace')),
            (_exthCoverOffset, _u32(0)),
          ],
          fullName: 'Synthetic Comic',
        ),
        htmlBytes,
        _pngRecord(width: 800, height: 1200),
        _pngRecord(width: 600, height: 1500),
      ]);
      final source = File('${workDir.path}/comic.mobi')
        ..writeAsBytesSync(pdb);
      final outDir = Directory('${workDir.path}/out');

      final manifest = KindleBookParser.extract(
        sourcePath: source.path,
        outputDir: outDir.path,
        bookId: 'bk_comic',
        fingerprint: '1:2',
        fallbackTitle: 'comic.mobi',
      );

      expect(manifest.kind, BookKind.comic);
      expect(manifest.title, 'Synthetic Comic');
      expect(manifest.author, 'Ada Lovelace');
      expect(manifest.bookId, 'bk_comic');
      expect(manifest.fingerprint, '1:2');
      expect(manifest.pages, ['img/img_00000.png', 'img/img_00001.png']);
      expect(manifest.coverFile, 'img/img_00000.png');
      expect(manifest.pageWidths, [800, 600]);
      expect(manifest.pageHeights, [1200, 1500]);
      expect(manifest.pageHeightRatio(0), 1.5);
      expect(manifest.pageHeightRatio(1), 2.5);
      for (final rel in manifest.pages) {
        final file = File('${outDir.path}/$rel');
        expect(file.existsSync(), isTrue, reason: '$rel should be written');
        expect(file.lengthSync(), greaterThanOrEqualTo(2048));
      }
      final cover = File('${outDir.path}/${manifest.coverFile}');
      expect(cover.existsSync(), isTrue);
    });

    test('EXTH 202 缩略图不计入漫画页面', () {
      const html =
          '<html><body><img recindex="00001"/><img recindex="00002"/></body></html>';
      final htmlBytes = utf8.encode(html);
      final pdb = _buildPdb([
        _buildRecord0(
          fileVersion: 6,
          textLength: htmlBytes.length,
          firstImageIndex: 2,
          exth: [
            (_exthUpdatedTitle, utf8.encode('Thumb Book')),
            (_exthCoverOffset, _u32(0)),
            (_exthThumbnailOffset, _u32(1)),
          ],
          fullName: 'Thumb Book',
        ),
        htmlBytes,
        _pngRecord(width: 800, height: 1200),
        _pngRecord(width: 200, height: 300),
      ]);
      final source = File('${workDir.path}/thumb.mobi')
        ..writeAsBytesSync(pdb);
      final outDir = Directory('${workDir.path}/out');

      final manifest = KindleBookParser.extract(
        sourcePath: source.path,
        outputDir: outDir.path,
        bookId: 'bk_thumb',
        fingerprint: '1:2',
      );

      expect(manifest.kind, BookKind.comic);
      expect(manifest.pages, ['img/img_00000.png']);
      expect(manifest.pageWidths, [800]);
      expect(manifest.pageHeights, [1200]);
    });
  });

  group('KindleBookParser.extract — 合成 MOBI7 文字书', () {
    late Directory workDir;

    setUp(() {
      workDir = Directory.systemTemp.createTempSync('nxmobi_text_');
    });

    tearDown(() {
      if (workDir.existsSync()) workDir.deleteSync(recursive: true);
    });

    test('按标题切分章节并写出章节文件', () {
      const html = '<html><head><title>测试小说</title></head><body>'
          '<h1>第一章 启程</h1>'
          '<p>这是第一章的正文内容，用来验证章节切分逻辑是否正确。</p>'
          '<h1>第二章 归途</h1>'
          '<p>这是第二章的正文内容，故事在这里继续展开。</p>'
          '</body></html>';
      final htmlBytes = utf8.encode(html);
      final pdb = _buildPdb([
        _buildRecord0(
          fileVersion: 6,
          textLength: htmlBytes.length,
          exth: [
            (_exthUpdatedTitle, utf8.encode('测试小说')),
            (_exthAuthor, utf8.encode('佚名')),
          ],
          fullName: 'Novel',
        ),
        htmlBytes,
      ]);
      final source = File('${workDir.path}/novel.mobi')
        ..writeAsBytesSync(pdb);
      final outDir = Directory('${workDir.path}/out');

      final manifest = KindleBookParser.extract(
        sourcePath: source.path,
        outputDir: outDir.path,
        bookId: 'bk_text',
        fingerprint: '9:9',
      );

      expect(manifest.kind, BookKind.text);
      expect(manifest.title, '测试小说');
      expect(manifest.author, '佚名');
      expect(manifest.pages, isEmpty);
      expect(manifest.chapters.map((c) => c.title).toList(),
          ['第一章 启程', '第二章 归途']);
      expect(manifest.chapters.map((c) => c.file).toList(), [
        'text/chapter_0001.html',
        'text/chapter_0002.html',
      ]);
      final first = File('${outDir.path}/${manifest.chapters[0].file}');
      expect(first.existsSync(), isTrue);
      expect(first.readAsStringSync(), contains('第一章的正文内容'));
      expect(manifest.coverFile, isNull);
    });

    test('标题回退到 fallbackTitle 并跳过无内容图片', () {
      const html = '<html><body><h1>Only</h1><p>short story body text here</p></body></html>';
      final htmlBytes = utf8.encode(html);
      final pdb = _buildPdb([
        _buildRecord0(
          fileVersion: 6,
          textLength: htmlBytes.length,
          fullName: '',
        ),
        htmlBytes,
      ]);
      final source = File('${workDir.path}/fallback.mobi')
        ..writeAsBytesSync(pdb);
      final outDir = Directory('${workDir.path}/out');

      final manifest = KindleBookParser.extract(
        sourcePath: source.path,
        outputDir: outDir.path,
        bookId: 'bk_fb',
        fingerprint: '0:0',
        fallbackTitle: '我的书名.mobi',
      );

      expect(manifest.kind, BookKind.text);
      expect(manifest.title, '我的书名');
      expect(manifest.chapters, hasLength(1));
      expect(manifest.chapters.single.title, 'Only');
    });
  });

  group('KindleBookParser.extract — 合成 KF8（无 skeleton 表）', () {
    late Directory workDir;

    setUp(() {
      workDir = Directory.systemTemp.createTempSync('nxmobi_kf8_');
    });

    tearDown(() {
      if (workDir.existsSync()) workDir.deleteSync(recursive: true);
    });

    test('走 flows 分支生成章节', () {
      const body = '<p>This is a reasonably long paragraph of text that '
          'exceeds one hundred characters so that the first-part cover '
          'heuristic does not discard it during extraction.</p>';
      const html = '<html><head><title>KF8 Chapter</title></head>'
          '<body><h1>Chapter One</h1>$body</body></html>';
      final htmlBytes = utf8.encode(html);
      final pdb = _buildPdb([
        _buildRecord0(
          fileVersion: 8,
          textLength: htmlBytes.length,
          fdstRecord: 2,
          exth: [
            (_exthUpdatedTitle, utf8.encode('KF8 Novel')),
          ],
          fullName: 'KF8 Novel',
        ),
        htmlBytes,
        _buildFdst([(0, htmlBytes.length)]),
      ]);
      final source = File('${workDir.path}/kf8.azw3')
        ..writeAsBytesSync(pdb);
      final outDir = Directory('${workDir.path}/out');

      final manifest = KindleBookParser.extract(
        sourcePath: source.path,
        outputDir: outDir.path,
        bookId: 'bk_kf8',
        fingerprint: '3:4',
      );

      expect(manifest.kind, BookKind.text);
      expect(manifest.title, 'KF8 Novel');
      expect(manifest.chapters, isNotEmpty);
      expect(manifest.chapters.first.title, 'Chapter One');
      final file = File('${outDir.path}/${manifest.chapters.first.file}');
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), contains('reasonably long paragraph'));
    });
  });

  group('KindleBookParser.extract — 组合文件（MOBI7 + KF8）', () {
    late Directory workDir;

    setUp(() {
      workDir = Directory.systemTemp.createTempSync('nxmobi_combo_');
    });

    tearDown(() {
      if (workDir.existsSync()) workDir.deleteSync(recursive: true);
    });

    test('KF8 段相对记录索引与 MOBI7 图片块回退', () {
      const m7Html =
          '<html><body><p>mobi7 only text</p><img recindex="00001"/></body></html>';
      const kf8Html = '<html><head><title>Combo</title></head><body>'
          '<p><img src="kindle:embed:0001?mime=image/png"/>'
          '<img src="kindle:embed:0002?mime=image/png"/></p></body></html>';
      final m7Bytes = utf8.encode(m7Html);
      final kf8Bytes = utf8.encode(kf8Html);
      final kf8Fdst = _buildFdst([(0, kf8Bytes.length)]);

      final pdb = _buildPdb([
        _buildRecord0(
          fileVersion: 5,
          textLength: m7Bytes.length,
          firstImageIndex: 2,
          exth: [
            (_exthUpdatedTitle, utf8.encode('Mobi7 Side')),
            (121, _u32(5)), // kf8 boundary record -> 组合文件
          ],
          fullName: 'Mobi7 Side',
        ),
        m7Bytes,
        _pngRecord(width: 800, height: 1200),
        _pngRecord(width: 600, height: 1500),
        'BOUNDARY'.codeUnits,
        // KF8 段：record 0 在 PDB 索引 5；fdstRecord=2（段内相对）
        _buildRecord0(
          fileVersion: 8,
          textLength: kf8Bytes.length,
          firstImageIndex: 2,
          fdstRecord: 2,
          exth: [
            (_exthUpdatedTitle, utf8.encode('Combo Comic')),
            (_exthAuthor, utf8.encode('Combo Author')),
            (122, utf8.encode('true')),
            (_exthCoverOffset, _u32(0)),
          ],
          fullName: 'Combo Comic',
        ),
        kf8Bytes,
        kf8Fdst,
      ]);
      final source = File('${workDir.path}/combo.mobi')
        ..writeAsBytesSync(pdb);
      final outDir = Directory('${workDir.path}/out');

      final manifest = KindleBookParser.extract(
        sourcePath: source.path,
        outputDir: outDir.path,
        bookId: 'bk_combo',
        fingerprint: '5:6',
      );

      expect(manifest.kind, BookKind.comic);
      expect(manifest.title, 'Combo Comic');
      expect(manifest.author, 'Combo Author');
      expect(manifest.pages, ['img/img_00000.png', 'img/img_00001.png']);
      expect(manifest.coverFile, 'img/img_00000.png');
      expect(manifest.pageWidths, [800, 600]);
      expect(manifest.pageHeights, [1200, 1500]);
      final cover = File('${outDir.path}/${manifest.coverFile}');
      expect(cover.existsSync(), isTrue);
    });

    test('KF8 段损坏时回退到 MOBI7 段', () {
      const m7Html =
          '<html><body><p><img recindex="00001"/><img recindex="00002"/></p></body></html>';
      final m7Bytes = utf8.encode(m7Html);
      final pdb = _buildPdb([
        _buildRecord0(
          fileVersion: 5,
          textLength: m7Bytes.length,
          firstImageIndex: 2,
          exth: [
            (_exthUpdatedTitle, utf8.encode('Fallback Mobi7')),
            (121, _u32(5)),
          ],
          fullName: 'Fallback Mobi7',
        ),
        m7Bytes,
        _pngRecord(width: 700, height: 1000),
        _pngRecord(width: 650, height: 950),
        'BOUNDARY'.codeUnits,
        // KF8 段 fdstRecord 指向段内越界位置 -> 解析失败后回退MOBI7
        _buildRecord0(
          fileVersion: 8,
          textLength: 10,
          firstImageIndex: 2,
          fdstRecord: 9,
          fullName: 'Broken KF8',
        ),
        utf8.encode('short'),
      ]);
      final source = File('${workDir.path}/broken.mobi')
        ..writeAsBytesSync(pdb);
      final outDir = Directory('${workDir.path}/out');

      final manifest = KindleBookParser.extract(
        sourcePath: source.path,
        outputDir: outDir.path,
        bookId: 'bk_broken',
        fingerprint: '7:8',
      );

      expect(manifest.kind, BookKind.comic);
      expect(manifest.title, 'Fallback Mobi7');
      expect(manifest.pages, ['img/img_00000.png', 'img/img_00001.png']);
      expect(manifest.pageWidths, [700, 650]);
      expect(manifest.pageHeights, [1000, 950]);
    });
  });
}
