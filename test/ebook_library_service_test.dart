import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/local_storage.dart';
import 'package:nxplayer/data/ebooks/ebook_library_service.dart';
import 'package:nxplayer/domain/ebooks/cloud_ebook_source.dart';
import 'package:nxplayer/domain/ebooks/ebook_models.dart';
import 'package:nxplayer/domain/models/cloud_library.dart';
import 'package:nxplayer/domain/models/server_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeEbookSource implements CloudEbookSource {
  @override
  final ServerConfig config;

  final List<CloudEbookFile> files;
  List<String> lastRoots = const [];

  @override
  final String driveName = 'FakeDrive';

  @override
  String get serverId => config.id;

  _FakeEbookSource(this.config, this.files);

  @override
  Future<List<CloudEbookFile>> scanEbookFiles({
    required List<String> roots,
    void Function(CloudScanProgress progress)? onProgress,
  }) async {
    lastRoots = List<String>.from(roots);
    for (var i = 0; i < files.length; i++) {
      onProgress?.call(
        CloudScanProgress(
          root: files[i].root,
          scanned: i + 1,
          page: 1,
        ),
      );
    }
    return files;
  }

  @override
  Future<CloudDownloadGrant> resolveDownload(EbookEntry entry) async {
    return const CloudDownloadGrant(url: 'https://example.com/book.mobi');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalStorage storage;
  late EbookLibraryService service;
  late ServerConfig server;

  CloudEbookFile file({
    required String id,
    required String name,
    int size = 100,
    int mtime = 1000,
    String root = '/漫画',
    EbookFormat format = EbookFormat.mobi,
  }) {
    return CloudEbookFile(
      remoteId: id,
      name: name,
      path: '$root/$name',
      size: size,
      mtime: mtime,
      root: root,
      format: format,
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await LocalStorage.create();
    service = EbookLibraryService(storage);
    server = ServerConfig(
      id: 'srv-baidu',
      name: '百度网盘',
      type: ServerType.baiduPan,
      url: '',
      username: 'user',
      userId: '10001',
      accessToken: '',
      createdAt: DateTime.utc(2026, 1, 1),
      authorizedPaths: const ['/漫画/', '/漫画/海贼王', '/小说'],
    );
  });

  test('scan normalizes roots, sorts entries and reports total', () async {
    final source = _FakeEbookSource(server, [
      file(id: '1', name: 'B.mobi', mtime: 2000),
      file(id: '2', name: 'A.mobi', mtime: 2000),
      file(id: '3', name: 'C.azw3', mtime: 3000, format: EbookFormat.azw3),
      file(id: '4', name: 'D.mobi', mtime: 1000, root: '/小说'),
    ]);
    final progress = <int>[];

    final outcome = await service.scan(
      server: server,
      source: source,
      onProgress: (p) => progress.add(p.scanned),
    );

    expect(outcome.totalBooks, 4);
    expect(outcome.roots, ['/小说', '/漫画']);
    expect(progress, [1, 2, 3, 4]);

    final catalog = service.loadCatalog(server.id);
    expect(catalog.roots, ['/小说', '/漫画']);
    expect(catalog.scannedAtMs, greaterThan(0));
    expect(
      catalog.entries.map((e) => e.name).toList(),
      ['C.azw3', 'A.mobi', 'B.mobi', 'D.mobi'],
    );
    final first = catalog.entries.first;
    expect(first.id, ebookEntryId(server.id, '3'));
    expect(first.serverId, server.id);
    expect(first.format, EbookFormat.azw3);
    expect(first.root, '/漫画');
  });

  test('scan roots follow configured media libraries when present', () async {
    await storage.saveCloudLibraries(server.id, [
      const CloudLibrary(name: '影视', path: '/视频', type: CloudMediaType.video),
      const CloudLibrary(name: '漫画', path: '/漫画', type: CloudMediaType.ebook),
      const CloudLibrary(name: '综合', path: '/综合', type: CloudMediaType.mixed),
      const CloudLibrary(name: '音乐', path: '/音乐', type: CloudMediaType.music),
    ]);
    final source = _FakeEbookSource(server, [
      file(id: '1', name: 'A.mobi', root: '/漫画'),
      file(id: '2', name: 'B.mobi', root: '/综合'),
    ]);

    final outcome = await service.scan(server: server, source: source);

    expect(source.lastRoots.toSet(), {'/漫画', '/综合'});
    expect(outcome.roots.toSet(), {'/漫画', '/综合'});
    expect(outcome.totalBooks, 2);
  });

  test('only video libraries yields empty ebook roots', () async {
    await storage.saveCloudLibraries(server.id, [
      const CloudLibrary(name: '影视', path: '/视频', type: CloudMediaType.video),
    ]);
    final source = _FakeEbookSource(server, []);

    final outcome = await service.scan(server: server, source: source);

    expect(source.lastRoots, isEmpty);
    expect(outcome.roots, isEmpty);
    expect(outcome.totalBooks, 0);
  });

  test('rescan preserves parsed metadata for unchanged files only', () async {
    final initial = _FakeEbookSource(server, [
      file(id: '1', name: 'Same.mobi', size: 100, mtime: 1000),
      file(id: '2', name: 'Changed.mobi', size: 100, mtime: 1000),
    ]);
    await service.scan(server: server, source: initial);
    final catalog = service.loadCatalog(server.id);
    final sameId = ebookEntryId(server.id, '1');
    final changedId = ebookEntryId(server.id, '2');

    for (final id in [sameId, changedId]) {
      final entry = catalog.entries.firstWhere((e) => e.id == id);
      await service.updateEntryMeta(
        server.id,
        entry.copyWith(
          title: '已解析:$id',
          author: '作者',
          pageCount: 120,
          kind: BookKind.comic,
          coverFile: 'img/img_00000.png',
        ),
      );
    }

    final rescanned = _FakeEbookSource(server, [
      file(id: '1', name: 'Same.mobi', size: 100, mtime: 1000),
      // 大小变化 => 元信息失效
      file(id: '2', name: 'Changed.mobi', size: 999, mtime: 1000),
      file(id: '5', name: 'New.mobi', size: 10, mtime: 4000),
    ]);
    final outcome = await service.scan(server: server, source: rescanned);
    expect(outcome.totalBooks, 3);

    final updated = service.loadCatalog(server.id);
    final same = updated.entries.firstWhere((e) => e.id == sameId);
    expect(same.title, '已解析:$sameId');
    expect(same.author, '作者');
    expect(same.pageCount, 120);
    expect(same.kind, BookKind.comic);
    expect(same.coverFile, 'img/img_00000.png');

    final changed = updated.entries.firstWhere((e) => e.id == changedId);
    expect(changed.title, isNull);
    expect(changed.author, isNull);
    expect(changed.pageCount, isNull);
    expect(changed.kind, isNull);
    expect(changed.coverFile, isNull);
    expect(changed.size, 999);
  });

  test('updateEntryMeta ignores unknown ids and keeps roots/scannedAt', () async {
    final source = _FakeEbookSource(server, [
      file(id: '1', name: 'A.mobi'),
    ]);
    await service.scan(server: server, source: source);
    final before = service.loadCatalog(server.id);

    final unknown = EbookEntry(
      id: 'bk_missing',
      serverId: server.id,
      remoteId: '404',
      name: 'X.mobi',
      path: '/漫画/X.mobi',
      format: EbookFormat.mobi,
      size: 1,
      mtime: 1,
      root: '/漫画',
    );
    await service.updateEntryMeta(server.id, unknown);
    final afterUnknown = service.loadCatalog(server.id);
    expect(afterUnknown.entries, hasLength(1));
    expect(afterUnknown.entries.single.id, before.entries.single.id);

    final target = before.entries.single;
    await service.updateEntryMeta(
      server.id,
      target.copyWith(title: '新标题', kind: BookKind.text),
    );
    final afterKnown = service.loadCatalog(server.id);
    expect(afterKnown.scannedAtMs, before.scannedAtMs);
    expect(afterKnown.roots, before.roots);
    expect(afterKnown.entries.single.title, '新标题');
    expect(afterKnown.entries.single.kind, BookKind.text);
  });

  test('progress persistence round-trips and ignores corrupt data', () async {
    final id = ebookEntryId(server.id, '1');
    await service.saveProgress(server.id, {
      id: const EbookProgress(
        page: 12,
        chapter: 1,
        chapterFraction: 0.4,
        fraction: 0.25,
        finished: false,
        updatedAtMs: 777,
      ),
    });
    final loaded = service.loadProgress(server.id);
    expect(loaded[id]?.page, 12);
    expect(loaded[id]?.chapter, 1);
    expect(loaded[id]?.chapterFraction, 0.4);
    expect(loaded[id]?.finished, isFalse);

    await storage.saveEbookProgressRaw(server.id, 'not json');
    expect(service.loadProgress(server.id), isEmpty);
    await storage.saveEbookCatalogRaw(server.id, 'not json');
    expect(service.loadCatalog(server.id).isEmpty, isTrue);
  });

  test('clearServer removes catalog and progress for that server only',
      () async {
    final source = _FakeEbookSource(server, [file(id: '1', name: 'A.mobi')]);
    await service.scan(server: server, source: source);
    await service.saveProgress(server.id, {
      ebookEntryId(server.id, '1'): const EbookProgress(page: 2),
    });

    await service.clearServer(server.id);
    expect(service.loadCatalog(server.id).isEmpty, isTrue);
    expect(service.loadProgress(server.id), isEmpty);
    expect(service.loadCatalog('other-server').isEmpty, isTrue);
  });
}
