import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/data/baidupan/baidu_config.dart';
import 'package:nxplayer/data/baidupan/baidu_oauth.dart';
import 'package:nxplayer/data/baidupan/baidu_token_store.dart';
import 'package:nxplayer/data/cloud/cloud_ebook_source_factory.dart';
import 'package:nxplayer/data/ebooks/ebook_library_service.dart';
import 'package:nxplayer/domain/ebooks/book_document.dart';
import 'package:nxplayer/domain/ebooks/ebook_models.dart';
import 'package:nxplayer/domain/models/reader_settings.dart';
import 'package:nxplayer/domain/models/server_config.dart';

void main() {
  group('EbookFormat', () {
    test('detects supported extensions case-insensitively', () {
      expect(EbookFormat.fromFileName('漫画.mobi'), EbookFormat.mobi);
      expect(EbookFormat.fromFileName('BOOK.MOBI'), EbookFormat.mobi);
      expect(EbookFormat.fromFileName('book.azw'), EbookFormat.mobi);
      expect(EbookFormat.fromFileName('book.prc'), EbookFormat.mobi);
      expect(EbookFormat.fromFileName('book.AZW3'), EbookFormat.azw3);
    });

    test('rejects unrelated files', () {
      expect(EbookFormat.fromFileName('movie.mp4'), isNull);
      expect(EbookFormat.fromFileName('mobi'), isNull);
      expect(EbookFormat.fromFileName('.mobi'), isNull);
      expect(EbookFormat.fromFileName('book.epub'), isNull);
    });

    test('fromName falls back to mobi for unknown values', () {
      expect(EbookFormat.fromName('azw3'), EbookFormat.azw3);
      expect(EbookFormat.fromName('mobi'), EbookFormat.mobi);
      expect(EbookFormat.fromName('pdf'), EbookFormat.mobi);
      expect(EbookFormat.fromName(null), EbookFormat.mobi);
    });
  });

  group('BookKind', () {
    test('parses names and rejects unknown', () {
      expect(BookKind.fromName('comic'), BookKind.comic);
      expect(BookKind.fromName('text'), BookKind.text);
      expect(BookKind.fromName('pdf'), isNull);
      expect(BookKind.fromName(null), isNull);
      expect(BookKind.comic.label, '漫画');
      expect(BookKind.text.label, '电子书');
    });
  });

  group('ebookEntryId', () {
    test('is deterministic and URL path safe', () {
      final id = ebookEntryId('srv/1?x', 'fs/2?y');
      expect(id, startsWith('bk_'));
      expect(id, isNot(contains('/')));
      expect(id, isNot(contains('?')));
      expect(id, isNot(contains('=')));
      expect(id, isNot(contains('+')));
      expect(id, ebookEntryId('srv/1?x', 'fs/2?y'));
    });

    test('distinguishes server and remote ids', () {
      final a = ebookEntryId('s1', '100');
      final b = ebookEntryId('s2', '100');
      final c = ebookEntryId('s1', '101');
      expect(a, isNot(equals(b)));
      expect(a, isNot(equals(c)));
    });
  });

  group('EbookEntry', () {
    final entry = EbookEntry(
      id: 'bk_1',
      serverId: 'srv-1',
      remoteId: '12345',
      name: '海贼王 第1卷.mobi',
      path: '/漫画/海贼王 第1卷.mobi',
      format: EbookFormat.mobi,
      size: 1024 * 1024,
      mtime: 1700000000000,
      root: '/漫画',
      coverFile: 'img/img_00000.png',
      title: '海贼王',
      author: '尾田荣一郎',
      pageCount: 200,
      kind: BookKind.comic,
    );

    test('JSON round-trip preserves all metadata', () {
      final decoded = EbookEntry.fromJson(entry.toJson());
      expect(decoded, equals(entry));
      expect(decoded.displayTitle, '海贼王');
      expect(decoded.displayAuthor, '尾田荣一郎');
    });

    test('displayTitle strips extension and displayAuthor falls back to format',
        () {
      final bare = EbookEntry(
        id: 'bk_2',
        serverId: 'srv-1',
        remoteId: '2',
        name: 'Solo Leveling.azw3',
        path: '/Solo Leveling.azw3',
        format: EbookFormat.azw3,
        size: 10,
        mtime: 5,
        root: '/',
      );
      expect(bare.displayTitle, 'Solo Leveling');
      expect(bare.displayAuthor, 'AZW3');
    });

    test('copyWith updates metadata and can clear cover', () {
      final updated = entry.copyWith(title: '新标题', pageCount: 300);
      expect(updated.title, '新标题');
      expect(updated.pageCount, 300);
      expect(updated.id, entry.id);
      expect(updated.coverFile, entry.coverFile);
      final cleared = updated.copyWith(clearCover: true);
      expect(cleared.coverFile, isNull);
    });
  });

  group('EbookProgress', () {
    test('JSON round-trip', () {
      const p = EbookProgress(
        page: 42,
        chapter: 3,
        chapterFraction: 0.25,
        fraction: 0.31,
        finished: false,
        updatedAtMs: 1700000000000,
      );
      final decoded = EbookProgress.fromJson(p.toJson());
      expect(decoded.page, 42);
      expect(decoded.chapter, 3);
      expect(decoded.chapterFraction, 0.25);
      expect(decoded.fraction, 0.31);
      expect(decoded.finished, isFalse);
      expect(decoded.updatedAtMs, 1700000000000);
    });

    test('tolerates missing fields', () {
      final decoded = EbookProgress.fromJson(const {});
      expect(decoded.page, 0);
      expect(decoded.finished, isFalse);
      expect(decoded.fraction, 0);
    });
  });

  group('EbookCatalogCache', () {
    test('encode/fromJson round-trip filters entries without id', () {
      final cache = EbookCatalogCache(
        scannedAtMs: 123,
        roots: const ['/漫画', '/小说'],
        entries: [
          EbookEntry(
            id: ebookEntryId('s', '1'),
            serverId: 's',
            remoteId: '1',
            name: 'a.mobi',
            path: '/a.mobi',
            format: EbookFormat.mobi,
            size: 1,
            mtime: 2,
            root: '/',
          ),
        ],
      );
      final decoded = EbookCatalogCache.fromJson(
        jsonDecode(cache.encode()) as Map<String, dynamic>,
      );
      expect(decoded.scannedAtMs, 123);
      expect(decoded.roots, ['/漫画', '/小说']);
      expect(decoded.entries, equals(cache.entries));
      expect(decoded.isEmpty, isFalse);
    });

    test('fromJson skips malformed/non-map entries', () {
      final decoded = EbookCatalogCache.fromJson({
        'scannedAtMs': 1,
        'roots': ['/', 3],
        'entries': [
          {'id': ''},
          {'id': 'bk_ok', 'name': 'x.azw3', 'format': 'azw3'},
          'garbage',
        ],
      });
      expect(decoded.roots, ['/']);
      expect(decoded.entries, hasLength(1));
      expect(decoded.entries.single.id, 'bk_ok');
      expect(decoded.entries.single.format, EbookFormat.azw3);
    });
  });

  group('BookManifest', () {
    test('JSON round-trip with page dimensions and chapters', () {
      const manifest = BookManifest(
        bookId: 'bk_1',
        fingerprint: '100:200',
        title: '测试漫画',
        author: '作者',
        publisher: '出版社',
        description: '简介',
        kind: BookKind.comic,
        pages: ['img/img_00000.png', 'img/img_00001.png'],
        pageWidths: [800, 600],
        pageHeights: [1200, 900],
        coverFile: 'img/img_00000.png',
        createdAtMs: 99,
      );
      final decoded = BookManifest.fromJson(
        jsonDecode(jsonEncode(manifest.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.bookId, 'bk_1');
      expect(decoded.fingerprint, '100:200');
      expect(decoded.title, '测试漫画');
      expect(decoded.author, '作者');
      expect(decoded.publisher, '出版社');
      expect(decoded.description, '简介');
      expect(decoded.kind, BookKind.comic);
      expect(decoded.pages, manifest.pages);
      expect(decoded.pageWidths, [800, 600]);
      expect(decoded.pageHeights, [1200, 900]);
      expect(decoded.coverFile, 'img/img_00000.png');
      expect(decoded.createdAtMs, 99);
    });

    test('JSON round-trip with chapters', () {
      const manifest = BookManifest(
        bookId: 'bk_2',
        fingerprint: '1:2',
        title: '小说',
        kind: BookKind.text,
        chapters: [
          BookChapter(title: '第一章', file: 'text/chapter_0001.html'),
          BookChapter(title: '第二章', file: 'text/chapter_0002.html'),
        ],
        createdAtMs: 5,
      );
      final decoded = BookManifest.fromJson(manifest.toJson());
      expect(decoded.kind, BookKind.text);
      expect(decoded.chapters, hasLength(2));
      expect(decoded.chapters.first.title, '第一章');
      expect(decoded.chapters.last.file, 'text/chapter_0002.html');
      expect(decoded.pageWidths, isEmpty);
    });

    test('pageHeightRatio uses stored dimensions and falls back to 1.42', () {
      const manifest = BookManifest(
        bookId: 'b',
        fingerprint: 'f',
        title: 't',
        kind: BookKind.comic,
        pages: ['a', 'b', 'c', 'd'],
        pageWidths: [800, 600, 0],
        pageHeights: [1200, 900, 500],
        createdAtMs: 0,
      );
      expect(manifest.pageHeightRatio(0), 1.5);
      expect(manifest.pageHeightRatio(1), 1.5);
      expect(manifest.pageHeightRatio(2), 1.42);
      expect(manifest.pageHeightRatio(3), 1.42);
      expect(manifest.pageHeightRatio(-1), 1.42);
    });
  });

  group('BookDocument', () {
    test('resolve joins relative paths and keeps absolute paths', () {
      final doc = BookDocument(
        manifest: const BookManifest(
          bookId: 'b',
          fingerprint: 'f',
          title: 't',
          kind: BookKind.comic,
          pages: ['img/img_00000.png'],
          coverFile: 'img/img_00000.png',
          createdAtMs: 0,
        ),
        directory: '/tmp/cache/book',
      );
      expect(doc.pageFile(0).path, '/tmp/cache/book/img/img_00000.png');
      expect(doc.resolve('/abs/file'), '/abs/file');
      expect(doc.resolve('C:/weird/file'), 'C:/weird/file');
      expect(doc.coverFile(), isNull);
    });

    test('coverFile returns file only when it exists', () {
      final dir = Directory.systemTemp.createTempSync('nxbook_doc_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final imgDir = Directory('${dir.path}/img')..createSync(recursive: true);
      File('${imgDir.path}/cover.png').writeAsBytesSync([1, 2, 3]);
      final doc = BookDocument(
        manifest: const BookManifest(
          bookId: 'b',
          fingerprint: 'f',
          title: 't',
          kind: BookKind.comic,
          coverFile: 'img/cover.png',
          createdAtMs: 0,
        ),
        directory: dir.path,
      );
      expect(doc.coverFile()?.path, '${imgDir.path}/cover.png');
    });
  });

  group('normalizeCloudRoots', () {
    test('normalizes slashes, dedupes and drops nested subdirectories', () {
      final roots = normalizeCloudRoots([
        '/漫画/',
        '漫画',
        '//小说//',
        '/漫画/海贼王',
        '/漫画/海贼王/第1卷',
        '  ',
        '/root/',
      ]);
      expect(roots, ['/root', '/小说', '/漫画']);
    });

    test('root slash covers every other root', () {
      final roots = normalizeCloudRoots(['/a/b', '/', '/a']);
      expect(roots, ['/']);
    });

    test('keeps sibling prefixes intact', () {
      final roots = normalizeCloudRoots(['/a', '/ab', '/a/b']);
      expect(roots, ['/ab', '/a']);
    });
  });

  group('ReaderSettings', () {
    test('JSON round-trip preserves every field', () {
      const settings = ReaderSettings(
        textFontSize: 22,
        textLineHeight: 2.0,
        textThemeIndex: 2,
        textSerif: false,
        comicMode: ComicReadingMode.vertical,
        comicRtl: true,
        comicPageFlip: false,
        keepScreenOn: false,
      );
      final decoded = ReaderSettings.fromJson(settings.toJson());
      expect(decoded.textFontSize, 22);
      expect(decoded.textLineHeight, 2.0);
      expect(decoded.textThemeIndex, 2);
      expect(decoded.textSerif, isFalse);
      expect(decoded.comicMode, ComicReadingMode.vertical);
      expect(decoded.comicRtl, isTrue);
      expect(decoded.comicPageFlip, isFalse);
      expect(decoded.keepScreenOn, isFalse);
    });

    test('defaults and unknown comic mode fall back safely', () {
      final decoded = ReaderSettings.fromJson(const {
        'comicMode': 'weird',
      });
      expect(decoded.comicMode, ComicReadingMode.horizontal);
      expect(decoded.comicPageFlip, isTrue);
      expect(decoded.textFontSize, 18);
      expect(decoded.textLineHeight, 1.8);
      expect(decoded.textSerif, isTrue);
      expect(decoded.keepScreenOn, isTrue);
    });

    test('ReaderThemePalette.byIndex clamps out-of-range indices', () {
      expect(ReaderThemePalette.byIndex(0).name, '夜间');
      expect(ReaderThemePalette.byIndex(-1).name, '夜间');
      expect(ReaderThemePalette.byIndex(999).name, '夜间');
      expect(ReaderThemePalette.byIndex(1).name, '纸白');
    });
  });

  group('createCloudEbookSource', () {
    final createdAt = DateTime.utc(2026, 1, 1);
    final tokenStore = BaiduTokenStore();
    final oauth = BaiduOAuthService(config: BaiduConfig.fromEnv);

    ServerConfig serverOf(ServerType type) => ServerConfig(
          id: 'srv-${type.name}',
          name: type.displayName,
          type: type,
          url: '',
          username: 'u',
          userId: 'uid',
          accessToken: 'token',
          createdAt: createdAt,
        );

    test('returns BaiduEbookSource for baiduPan servers', () {
      final source = createCloudEbookSource(
        server: serverOf(ServerType.baiduPan),
        tokenStore: tokenStore,
        oauth: oauth,
      );
      expect(source, isNotNull);
      expect(source!.driveName, '百度网盘');
      expect(source.serverId, 'srv-baiduPan');
    });

    test('returns null for unsupported server types', () {
      for (final type in [
        ServerType.emby,
        ServerType.jellyfin,
        ServerType.plex,
        ServerType.webdav,
        ServerType.smb,
      ]) {
        final source = createCloudEbookSource(
          server: serverOf(type),
          tokenStore: tokenStore,
          oauth: oauth,
        );
        expect(source, isNull, reason: '$type should not be supported yet');
      }
    });
  });
}
