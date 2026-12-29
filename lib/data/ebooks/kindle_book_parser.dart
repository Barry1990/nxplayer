import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:kindle_unpack/kindle_unpack.dart';

import '../../domain/ebooks/book_document.dart';
import '../../domain/ebooks/ebook_models.dart';

/// 纯 Dart 的 MOBI / AZW3 解包器（可在 isolate 中运行）。
///
/// 输入是整个电子书文件路径，输出书籍目录下的解析产物：
/// - 漫画：逐页图片（pages 按阅读顺序）
/// - 文字书：按章拆分的本地 HTML（图片引用已改写为本地路径）
/// - 封面与元信息
abstract final class KindleBookParser {
  static BookManifest extract({
    required String sourcePath,
    required String outputDir,
    required String bookId,
    required String fingerprint,
    String fallbackTitle = '',
  }) {
    final bytes = File(sourcePath).readAsBytesSync();
    final book = _ParsedBook.parse(bytes);

    final outDir = Directory(outputDir);
    if (!outDir.existsSync()) outDir.createSync(recursive: true);

    final flows = <int, FlowSection>{
      if (book.flows != null)
        for (final f in book.flows!.flows) f.index: f,
    };
    final imageByBlock = <int, ExtractedImage>{
      for (final img in book.images.all) img.blockIndex: img,
    };
    final store = _ImageStore(outDir: outputDir, images: imageByBlock);
    final thumbnailBlock = book.images.thumbnailBlockIndex;
    final coverBlock = book.images.cover?.blockIndex;

    final partHtmls = [
      for (final p in book.parts) decodeEbookText(p.bytes),
    ];

    String? resolveFlowEmbedToken(String token) {
      final idx = resolveKindleFlowIndex(token);
      if (idx == null) return null;
      final flow = flows[idx];
      if (flow == null || flow.kind != FlowKind.svg) return null;
      final text = decodeEbookText(flow.bytes);
      final m = RegExp(r'kindle:embed:([0-9A-Va-v]+)').firstMatch(text);
      return m?.group(1);
    }

    int? resolveFlowImageBlock(String token) {
      final embedToken = resolveFlowEmbedToken(token);
      if (embedToken == null) return null;
      return resolveKindleEmbedIndex(embedToken);
    }

    String rewriteRefs(String html) {
      final attrRe = RegExp(
        r'''((?:src|href)\s*=\s*)(["'])(kindle:(embed|flow):[^"']+)\2''',
        caseSensitive: false,
      );
      var out = html.replaceAllMapped(attrRe, (m) {
        final uri = m.group(3)!;
        final kind = m.group(4)!.toLowerCase();
        final token = uri.substring(uri.lastIndexOf(':') + 1).split('?').first.trim();
        int? block;
        if (kind == 'embed') {
          block = resolveKindleEmbedIndex(token);
        } else {
          block = resolveFlowImageBlock(token);
        }
        if (block == null) return '';
        final rel = store.ensure(block);
        if (rel == null) return '';
        return '${m.group(1)}${m.group(2)}$rel${m.group(2)}';
      });

      // MOBI7: <img recindex="00005">，recindex 为 1 起始的图片序号
      final recRe = RegExp(
        r'''recindex\s*=\s*["']?(\d+)["']?''',
        caseSensitive: false,
      );
      out = out.replaceAllMapped(recRe, (m) {
        final rec = int.tryParse(m.group(1)!);
        if (rec == null) return '';
        final rel = store.ensure(rec - 1);
        if (rel == null) return '';
        return 'src="$rel"';
      });
      return out;
    }

    final refRe = RegExp(
      r'''(?:src|href)\s*=\s*["']kindle:(embed|flow):([^"']+)["']|recindex\s*=\s*["']?(\d+)''',
      caseSensitive: false,
    );

    List<int> collectImageBlocks(String html) {
      final blocks = <int>[];
      for (final m in refRe.allMatches(html)) {
        int? block;
        if (m.group(1) != null) {
          final kind = m.group(1)!.toLowerCase();
          final token = m.group(2)!.split('?').first.trim();
          block = kind == 'embed'
              ? resolveKindleEmbedIndex(token)
              : resolveFlowImageBlock(token);
        } else if (m.group(3) != null) {
          final rec = int.tryParse(m.group(3)!);
          if (rec != null) block = rec - 1;
        }
        if (block != null && block >= 0) blocks.add(block);
      }
      return blocks;
    }

    // -----------------------------------------------------------------------
    // 图片序列与漫画判定
    // -----------------------------------------------------------------------
    final seq = <int>[];
    final seqSeen = <int>{};
    for (final html in partHtmls) {
      for (final b in collectImageBlocks(html)) {
        if (b == thumbnailBlock) continue;
        final img = imageByBlock[b];
        if (img == null || img.format == ImageFormat.svg) continue;
        if (img.data.length < 2048) continue;
        if (seqSeen.add(b)) seq.add(b);
      }
    }

    var comicBlocks = seq;
    if (comicBlocks.isEmpty) {
      final all = book.images.all
          .where(
            (img) =>
                img.format != ImageFormat.svg &&
                img.blockIndex != thumbnailBlock &&
                img.data.length >= 2048,
          )
          .toList()
        ..sort((a, b) => a.blockIndex.compareTo(b.blockIndex));
      comicBlocks = all.map((e) => e.blockIndex).toList();
    }

    var textChars = 0;
    for (final html in partHtmls) {
      textChars += visibleText(html).length;
    }
    final fixedLayout = _isFixedLayout(book.exth);
    final avgTextPerImage =
        comicBlocks.isEmpty ? double.infinity : textChars / comicBlocks.length;
    final isComic = comicBlocks.isNotEmpty &&
        ((fixedLayout && avgTextPerImage < 800) ||
            (comicBlocks.length >= 2 && avgTextPerImage < 120) ||
            (comicBlocks.length == 1 && textChars < 300));

    // -----------------------------------------------------------------------
    // 元信息
    // -----------------------------------------------------------------------
    final exth = book.exth;
    var title = (exth?.title ?? '').trim();
    if (title.isEmpty) title = book.title.trim();
    if (title.isEmpty) title = _stripExtension(fallbackTitle);
    title = _normalizeSpace(decodeHtmlEntities(title));
    final authors = (exth?.authors ?? const <String>[])
        .map((a) => _normalizeSpace(a))
        .where((a) => a.isNotEmpty)
        .toList();
    final author = authors.isEmpty ? null : authors.join(' / ');
    final publisher = _nullIfBlank(exth?.publisher);
    final rawDescription = exth?.description;
    final description = rawDescription == null
        ? null
        : _trimDescription(visibleText(rawDescription));

    String? buildCover() {
      if (coverBlock != null) {
        final rel = store.ensure(coverBlock);
        if (rel != null) return rel;
      }
      return null;
    }

    if (isComic) {
      final pageRels = <String>[];
      for (final b in comicBlocks) {
        final rel = store.ensure(b);
        if (rel != null) pageRels.add(rel);
      }
      final sizes = [for (final rel in pageRels) store.sizeOf(rel)];
      final coverRel = buildCover() ?? (pageRels.isNotEmpty ? pageRels.first : null);
      return BookManifest(
        bookId: bookId,
        fingerprint: fingerprint,
        title: title,
        author: author,
        publisher: publisher,
        description: description,
        kind: BookKind.comic,
        pages: pageRels,
        pageWidths: [for (final s in sizes) s?.width ?? 0],
        pageHeights: [for (final s in sizes) s?.height ?? 0],
        coverFile: coverRel,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    }

    // -----------------------------------------------------------------------
    // 文字书：拆分章节
    // -----------------------------------------------------------------------
    final drafts = <_ChapterDraft>[];

    if (book.flows != null) {
      // KF8 / AZW3：每个 skeleton 是一个独立的 XHTML 文档
      for (var i = 0; i < partHtmls.length; i++) {
        final raw = partHtmls[i];
        final headingTitle = _extractHeadingText(raw);
        final docTitle = _extractTitleTag(raw);
        final body = _extractBody(raw);
        if (body.trim().isEmpty) continue;
        final clean = _cleanHtml(body);
        final rewritten = rewriteRefs(clean);
        final text = visibleText(rewritten);
        final hasImg = rewritten.contains('<img') || rewritten.contains('<image');
        if (text.isEmpty && !hasImg) continue;

        // 跳过纯封面页
        if (i == 0 && text.length < 100) {
          final blocks = collectImageBlocks(body);
          if (blocks.length <= 1 &&
              (blocks.isEmpty || blocks.first == coverBlock)) {
            continue;
          }
        }

        var chapterTitle = headingTitle ?? docTitle ?? '';
        if (chapterTitle.toLowerCase() == 'cover' ||
            chapterTitle.toLowerCase() == 'titlepage') {
          chapterTitle = '';
        }
        if (chapterTitle.isEmpty && drafts.isNotEmpty && text.length < 220) {
          drafts.last.body = '${drafts.last.body}\n$rewritten';
          continue;
        }
        drafts.add(
          _ChapterDraft(
            title: chapterTitle.isEmpty
                ? '第 ${drafts.length + 1} 节'
                : _normalizeSpace(decodeHtmlEntities(chapterTitle)),
            body: rewritten,
          ),
        );
      }
    } else if (partHtmls.isNotEmpty) {
      // MOBI7：单一大 HTML，按标题或段落切分章节
      final raw = partHtmls.first;
      final body = _extractBody(raw);
      final rewrittenAll = rewriteRefs(_cleanHtml(body));

      final headingMatches = RegExp(
        r'<h[1-3]\b[^>]*>',
        caseSensitive: false,
      ).allMatches(rewrittenAll).toList();

      if (headingMatches.length >= 2) {
        for (var i = 0; i < headingMatches.length; i++) {
          final start = headingMatches[i].start;
          if (i == 0 && start > 0) {
            final pre = rewrittenAll.substring(0, start);
            if (visibleText(pre).length > 20 || pre.contains('<img')) {
              drafts.add(
                _ChapterDraft(
                  title: _extractTitleTag(raw) ?? '序章',
                  body: pre,
                ),
              );
            }
          }
          final end = i + 1 < headingMatches.length
              ? headingMatches[i + 1].start
              : rewrittenAll.length;
          final frag = rewrittenAll.substring(start, end);
          if (visibleText(frag).isEmpty && !frag.contains('<img')) continue;
          final t = _extractFirstHeading(frag);
          drafts.add(
            _ChapterDraft(
              title: (t == null || t.isEmpty)
                  ? '第 ${drafts.length + 1} 节'
                  : _normalizeSpace(decodeHtmlEntities(t)),
              body: frag,
            ),
          );
        }
      } else {
        const chunkSize = 14000;
        var cursor = 0;
        while (cursor < rewrittenAll.length) {
          var end = (cursor + chunkSize).clamp(0, rewrittenAll.length);
          if (end < rewrittenAll.length) {
            final pClose = rewrittenAll.lastIndexOf('</p>', end);
            if (pClose > cursor + 2000) {
              end = pClose + 4;
            } else {
              // 避免切断标签
              final lt = rewrittenAll.lastIndexOf('<', end);
              final gt = rewrittenAll.lastIndexOf('>', end);
              if (lt > gt) {
                final nextGt = rewrittenAll.indexOf('>', end);
                if (nextGt >= 0) end = nextGt + 1;
              }
            }
          }
          final frag = rewrittenAll.substring(cursor, end);
          if (visibleText(frag).isNotEmpty || frag.contains('<img')) {
            final t = _extractFirstHeading(frag);
            drafts.add(
              _ChapterDraft(
                title: (t == null || t.isEmpty)
                    ? '第 ${drafts.length + 1} 节'
                    : _normalizeSpace(decodeHtmlEntities(t)),
                body: frag,
              ),
            );
          }
          cursor = end;
        }
      }
    }

    if (drafts.isEmpty) {
      if (comicBlocks.isNotEmpty) {
        final pageRels = <String>[];
        for (final b in comicBlocks) {
          final rel = store.ensure(b);
          if (rel != null) pageRels.add(rel);
        }
        final sizes = [for (final rel in pageRels) store.sizeOf(rel)];
        final coverRel =
            buildCover() ?? (pageRels.isNotEmpty ? pageRels.first : null);
        return BookManifest(
          bookId: bookId,
          fingerprint: fingerprint,
          title: title,
          author: author,
          publisher: publisher,
          description: description,
          kind: BookKind.comic,
          pages: pageRels,
          pageWidths: [for (final s in sizes) s?.width ?? 0],
          pageHeights: [for (final s in sizes) s?.height ?? 0],
          coverFile: coverRel,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        );
      }
      throw const FormatException('未能从该 MOBI/AZW3 文件中解析出可阅读内容');
    }

    final textDir = Directory(
      '$outputDir${Platform.pathSeparator}text',
    )..createSync(recursive: true);
    final chapters = <BookChapter>[];
    for (var i = 0; i < drafts.length; i++) {
      final name = 'chapter_${(i + 1).toString().padLeft(4, '0')}.html';
      final file = File('${textDir.path}${Platform.pathSeparator}$name');
      file.writeAsStringSync(
        '<div class="chapter">${drafts[i].body}</div>',
        flush: true,
      );
      chapters.add(BookChapter(title: drafts[i].title, file: 'text/$name'));
    }

    return BookManifest(
      bookId: bookId,
      fingerprint: fingerprint,
      title: title,
      author: author,
      publisher: publisher,
      description: description,
      kind: BookKind.text,
      pages: const [],
      chapters: chapters,
      coverFile: buildCover(),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

/// 解析结果（替代 kindle_unpack 的 KindleBook）。
///
/// 组合文件（MOBI7 + KF8）中 KF8 段的文本、FDST、INDX、图片块索引都是相对该段
/// 起点的，而 kindle_unpack 的 `decompressBookText` / `SkeletonTable.parse` 直接
/// 按记录编号访问 PDB，会读错记录导致解压失败。这里按段重建 PdbFile 视图，
/// 并在 KF8 段解析失败时回退到 MOBI7 段。
class _ParsedBook {
  _ParsedBook({
    required this.parts,
    required this.images,
    required this.flows,
    required this.exth,
    required this.title,
  });

  final List<XhtmlPart> parts;
  final BookImages images;
  final BookFlows? flows;
  final ExthHeader? exth;
  final String title;

  static _ParsedBook parse(Uint8List bytes) {
    final pdb = PdbFile.parse(bytes);
    final kf = KindleFile.inspect(pdb);
    final kf8 = kf.kf8;
    if (kf8 != null) {
      try {
        return _parseSection(pdb, kf, kf8);
      } catch (e, st) {
        final mobi7 = kf.mobi7;
        if (mobi7 == null) rethrow;
        try {
          return _parseSection(pdb, kf, mobi7);
        } catch (_) {
          Error.throwWithStackTrace(e, st);
        }
      }
    }
    return _parseSection(pdb, kf, kf.mobi7!);
  }

  static _ParsedBook _parseSection(
    PdbFile pdb,
    KindleFile kf,
    KindleSection section,
  ) {
    // 段内视图：使相对记录索引（文本记录 1..N、FDST、INDX、图片块）直接可用。
    final sectionPdb = section.recordOffset == 0
        ? pdb
        : PdbFile(
            header: pdb.header,
            records: pdb.records.sublist(section.recordOffset),
          );

    final rawML = decompressBookText(
      pdb: sectionPdb,
      palmDoc: section.palmDoc,
      mobi: section.mobi,
    );

    final isKf8 = section.mobi.fileVersion >= 8;
    BookFlows? flows;
    List<XhtmlPart> parts;
    if (isKf8) {
      final fdstIdx = section.mobi.fdstRecord;
      Uint8List? fdstData;
      if (fdstIdx != null && fdstIdx != MobiHeader.unset && fdstIdx >= 0) {
        if (fdstIdx < sectionPdb.records.length) {
          fdstData = sectionPdb.records[fdstIdx].data;
        } else if (fdstIdx < pdb.records.length) {
          // 少数文件头部记录索引为绝对编号，回退到原始 PDB。
          fdstData = pdb.records[fdstIdx].data;
        }
      }
      if (fdstData == null) {
        throw const FormatException('KF8 缺少 FDST 表');
      }
      final fdst = FdstTable.parse(fdstData);
      flows = BookFlows.split(rawML, fdst);
      final primary = flows.primaryHtml;
      if (primary == null) {
        throw const FormatException('KF8 缺少主 HTML flow');
      }
      parts = _splitXhtml(section, sectionPdb, pdb, primary.bytes);
    } else {
      parts = [XhtmlPart(fileNumber: 0, bytes: rawML)];
    }

    var images = BookImages.extract(
      pdb: sectionPdb,
      mobi: section.mobi,
      exth: section.exth,
    );
    // 组合文件的图片通常放在 MOBI7 段，KF8 段的图片块为空。
    if (images.all.isEmpty && section.recordOffset != 0 && kf.mobi7 != null) {
      final mobi7 = kf.mobi7!;
      images = BookImages.extract(
        pdb: pdb,
        mobi: mobi7.mobi,
        exth: mobi7.exth,
      );
    }

    final exth = section.exth;
    var title = exth?.title ?? '';
    if (title.trim().isEmpty) {
      try {
        title = section.mobi.fullName(sectionPdb.records[0].data);
      } catch (_) {
        title = '';
      }
    }

    return _ParsedBook(
      parts: parts,
      images: images,
      flows: flows,
      exth: exth,
      title: title,
    );
  }

  static List<XhtmlPart> _splitXhtml(
    KindleSection section,
    PdbFile sectionPdb,
    PdbFile pdb,
    Uint8List primaryFlow,
  ) {
    List<XhtmlPart> split(PdbFile source) {
      final skeletons = SkeletonTable.parse(source, section.mobi);
      final fragments = FragmentTable.parse(source, section.mobi);
      return XhtmlSplitter.split(
        primaryFlow: primaryFlow,
        skeletons: skeletons,
        fragments: fragments,
      );
    }

    try {
      return split(sectionPdb);
    } catch (_) {
      if (section.recordOffset != 0) {
        try {
          return split(pdb);
        } catch (_) {
          // fall through to monolithic part
        }
      }
    }
    // 没有可用的 skeleton/fragment 表时退化为单个文档，至少保留正文。
    return [XhtmlPart(fileNumber: 0, bytes: primaryFlow)];
  }
}

class _ChapterDraft {
  final String title;
  String body;

  _ChapterDraft({required this.title, required this.body});
}

class _ImageSize {
  final int width;
  final int height;

  const _ImageSize(this.width, this.height);
}

class _ImageStore {
  final String outDir;
  final Map<int, ExtractedImage> images;
  final Map<int, String> _relByBlock = {};
  final Map<String, _ImageSize> _sizeByRel = {};

  _ImageStore({required this.outDir, required this.images});

  _ImageSize? sizeOf(String rel) => _sizeByRel[rel];

  String? ensure(int block) {
    final existing = _relByBlock[block];
    if (existing != null) return existing;
    final img = images[block];
    if (img == null || img.format == ImageFormat.svg) return null;
    final indexName = block.toString().padLeft(5, '0');
    final rel = 'img/img_$indexName.${img.format.extension}';
    final imgDir = Directory('$outDir${Platform.pathSeparator}img');
    if (!imgDir.existsSync()) imgDir.createSync(recursive: true);
    File(
      '${imgDir.path}${Platform.pathSeparator}img_$indexName.${img.format.extension}',
    ).writeAsBytesSync(img.data);
    final size = _readImageSize(img.data);
    if (size != null) _sizeByRel[rel] = size;
    _relByBlock[block] = rel;
    return rel;
  }
}

/// 从常见图片头部解析像素尺寸（PNG / GIF / JPEG / BMP / WebP）
_ImageSize? _readImageSize(Uint8List b) {
  if (b.length < 16) return null;
  // PNG
  if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
    if (b.length < 24) return null;
    final bd = ByteData.sublistView(b);
    return _ImageSize(bd.getUint32(16), bd.getUint32(20));
  }
  // GIF
  if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
    final w = b[6] | (b[7] << 8);
    final h = b[8] | (b[9] << 8);
    if (w > 0 && h > 0) return _ImageSize(w, h);
    return null;
  }
  // JPEG
  if (b[0] == 0xFF && b[1] == 0xD8) {
    var i = 2;
    while (i + 9 < b.length) {
      if (b[i] != 0xFF) {
        i++;
        continue;
      }
      final marker = b[i + 1];
      if (marker == 0xFF) {
        i++;
        continue;
      }
      if (marker == 0xD8 || marker == 0x01 ||
          (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2;
        continue;
      }
      if (marker == 0xD9 || marker == 0xDA) break;
      final len = (b[i + 2] << 8) | b[i + 3];
      if (len < 2) break;
      final isSof = (marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF);
      if (isSof) {
        final h = (b[i + 5] << 8) | b[i + 6];
        final w = (b[i + 7] << 8) | b[i + 8];
        if (w > 0 && h > 0) return _ImageSize(w, h);
        return null;
      }
      i += 2 + len;
    }
    return null;
  }
  // BMP
  if (b[0] == 0x42 && b[1] == 0x4D) {
    final bd = ByteData.sublistView(b);
    final w = bd.getInt32(18, Endian.little).abs();
    final h = bd.getInt32(22, Endian.little).abs();
    if (w > 0 && h > 0) return _ImageSize(w, h);
  }
  return null;
}

// ---------------------------------------------------------------------------
// 纯函数辅助（便于单元测试）
// ---------------------------------------------------------------------------

/// `kindle:embed:XXXX` 的 XXXX 是 1 起始的 base32 图片序号
int? resolveKindleEmbedIndex(String token) {
  final value = int.tryParse(token.trim(), radix: 32);
  if (value == null || value <= 0) return null;
  return value - 1;
}

/// `kindle:flow:XXXX` 的 XXXX 是 0 起始的 base32 flow 序号
int? resolveKindleFlowIndex(String token) {
  final value = int.tryParse(token.trim(), radix: 32);
  if (value == null || value < 0) return null;
  return value;
}

String decodeEbookText(Uint8List bytes) {
  try {
    return utf8.decode(bytes);
  } catch (_) {
    return latin1.decode(bytes);
  }
}

bool _isFixedLayout(ExthHeader? exth) {
  if (exth == null) return false;
  final v = exth.rawValue(122);
  if (v != null && v.isNotEmpty) {
    final s = String.fromCharCodes(v);
    if (s.contains('true')) return true;
    if (v.length == 4 && ByteData.sublistView(v).getUint32(0) != 0) return true;
  }
  final bookType = (exth.stringValue(123) ?? '').toLowerCase();
  if (bookType.contains('comic')) return true;
  return false;
}

String htmlToPlainText(String html) => visibleText(html);

String visibleText(String html) {
  var s = html;
  s = s.replaceAll(RegExp(r'<head\b[\s\S]*?</head>', caseSensitive: false), ' ');
  s = s.replaceAll(
    RegExp(r'<script\b[\s\S]*?</script>', caseSensitive: false),
    ' ',
  );
  s = s.replaceAll(
    RegExp(r'<style\b[\s\S]*?</style>', caseSensitive: false),
    ' ',
  );
  s = s.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
  s = s.replaceAll(RegExp(r'<[^>]*>'), ' ');
  s = decodeHtmlEntities(s);
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String decodeHtmlEntities(String input) {
  return input.replaceAllMapped(
    RegExp(r'&(#(?:[xX])?[0-9a-fA-F]+|[a-zA-Z]+);'),
    (m) {
      final token = m.group(1)!;
      if (token.startsWith('#x') || token.startsWith('#X')) {
        final v = int.tryParse(token.substring(2), radix: 16);
        if (v != null && v > 0) return String.fromCharCode(v);
      } else if (token.startsWith('#')) {
        final v = int.tryParse(token.substring(1));
        if (v != null && v > 0) return String.fromCharCode(v);
      }
      switch (token) {
        case 'amp':
          return '&';
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'quot':
          return '"';
        case 'apos':
          return "'";
        case 'nbsp':
          return ' ';
        case 'mdash':
          return '—';
        case 'ndash':
          return '–';
        case 'hellip':
          return '…';
        case 'ldquo':
          return '“';
        case 'rdquo':
          return '”';
        case 'lsquo':
          return '‘';
        case 'rsquo':
          return '’';
        case 'copy':
          return '©';
        case 'reg':
          return '®';
        case 'trade':
          return '™';
        case 'eacute':
          return 'é';
        case 'egrave':
          return 'è';
        case 'euml':
          return 'ë';
        case 'aacute':
          return 'á';
        case 'oacute':
          return 'ó';
        case 'uacute':
          return 'ú';
        case 'ntilde':
          return 'ñ';
        case 'ccedil':
          return 'ç';
        case 'uuml':
          return 'ü';
        case 'ouml':
          return 'ö';
        case 'auml':
          return 'ä';
        case 'szlig':
          return 'ß';
      }
      return m.group(0)!;
    },
  );
}

String _extractBody(String html) {
  final m = RegExp(
    r'<body\b[^>]*>([\s\S]*?)</body\s*>',
    caseSensitive: false,
  ).firstMatch(html);
  if (m != null) return m.group(1)!;
  final start = RegExp(r'<body\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (start != null) return html.substring(start.end);
  return html;
}

String _cleanHtml(String html) {
  var s = html;
  s = s.replaceAll(RegExp(r'<\?xml[\s\S]*?\?>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<!DOCTYPE[^>]*>', caseSensitive: false), '');
  s = s.replaceAll(
    RegExp(r'<script\b[\s\S]*?</script>', caseSensitive: false),
    '',
  );
  s = s.replaceAll(
    RegExp(r'<style\b[\s\S]*?</style>', caseSensitive: false),
    '',
  );
  s = s.replaceAll(RegExp(r'<link\b[^>]*>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<meta\b[^>]*>', caseSensitive: false), '');
  s = s.replaceAll(
    RegExp(r'<mbp:pagebreak\b[^>]*/?>(?:</mbp:pagebreak>)?', caseSensitive: false),
    '',
  );
  return s.trim();
}

String? _extractTitleTag(String html) {
  final m = RegExp(
    r'<title\b[^>]*>([\s\S]*?)</title\s*>',
    caseSensitive: false,
  ).firstMatch(html);
  if (m == null) return null;
  final text = _normalizeSpace(decodeHtmlEntities(visibleText(m.group(1)!)));
  return text.isEmpty ? null : text;
}

String? _extractHeadingText(String html) {
  final m = RegExp(
    r'<h[1-3]\b[^>]*>([\s\S]*?)</h[1-3]\s*>',
    caseSensitive: false,
  ).firstMatch(html);
  if (m == null) return null;
  final text = _normalizeSpace(decodeHtmlEntities(visibleText(m.group(1)!)));
  return text.isEmpty ? null : text;
}

String? _extractFirstHeading(String html) {
  final m = RegExp(
    r'<h[1-6]\b[^>]*>([\s\S]*?)</h[1-6]\s*>',
    caseSensitive: false,
  ).firstMatch(html);
  if (m == null) return null;
  final text = _normalizeSpace(decodeHtmlEntities(visibleText(m.group(1)!)));
  return text.isEmpty ? null : text;
}

String _normalizeSpace(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

String? _nullIfBlank(String? s) {
  if (s == null) return null;
  final t = _normalizeSpace(s);
  return t.isEmpty ? null : t;
}

String _trimDescription(String s) {
  final t = _normalizeSpace(s);
  if (t.length <= 600) return t;
  return '${t.substring(0, 600)}…';
}

String _stripExtension(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot <= 0) return fileName;
  return fileName.substring(0, dot);
}
