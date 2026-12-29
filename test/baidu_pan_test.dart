import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/local_storage.dart';
import 'package:nxplayer/data/baidupan/baidu_catalog.dart';
import 'package:nxplayer/data/baidupan/baidu_config.dart';
import 'package:nxplayer/data/baidupan/baidu_oauth.dart';
import 'package:nxplayer/data/baidupan/baidu_pan_client.dart';
import 'package:nxplayer/data/baidupan/baidu_pan_provider.dart';
import 'package:nxplayer/data/baidupan/baidu_token_manager.dart';
import 'package:nxplayer/data/baidupan/baidu_token_store.dart';
import 'package:nxplayer/domain/baidupan/media_name_parser.dart';
import 'package:nxplayer/domain/models/cloud_library.dart';
import 'package:nxplayer/domain/models/media_item.dart';
import 'package:nxplayer/domain/models/server_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('media_name_parser', () {
    test('解析剧集 SxxEyy 与常见技术标签', () {
      final parsed = parseMediaName('Show.Name.S01E02.1080p.WEB-DL.x264.AAC.mp4');

      expect(parsed.title, 'Show Name');
      expect(parsed.season, 1);
      expect(parsed.episode, 2);
      expect(parsed.isEpisode, isTrue);
      expect(parsed.year, isNull);
      expect(parsed.techInfo.resolution, '1080P');
      expect(parsed.techInfo.videoCodec, 'H.264');
      expect(parsed.techInfo.audioLabel, 'AAC');
      expect(parsed.techInfo.container, 'MP4');
    });

    test('解析电影年份、4K HDR10 Atmos', () {
      final parsed = parseMediaName(
        '流浪地球.2019.2160p.HDR10.DDP5.1.Atmos.x265-GROUP.mkv',
      );

      expect(parsed.title, '流浪地球');
      expect(parsed.year, 2019);
      expect(parsed.episode, isNull);
      expect(parsed.isEpisode, isFalse);
      expect(parsed.techInfo.resolution, '4K');
      expect(parsed.techInfo.dynamicRange, 'HDR10');
      expect(parsed.techInfo.videoCodec, 'H.265');
      expect(parsed.techInfo.audioLabel, 'Atmos');
      expect(parsed.techInfo.container, 'MKV');
    });

    test('解析中文季/集（含中文数字）', () {
      final parsed = parseMediaName('三体 第一季 第08集.mkv');
      expect(parsed.title, '三体');
      expect(parsed.season, 1);
      expect(parsed.episode, 8);

      final parsed2 = parseMediaName('某剧 第二季 第十二集.mp4');
      expect(parsed2.title, '某剧');
      expect(parsed2.season, 2);
      expect(parsed2.episode, 12);
    });

    test('解析动画发布组与 " - 03 " 集数', () {
      final parsed = parseMediaName(
        '[SubsPlease] Frieren - 03 (1080p) [ABCD1234].mkv',
      );
      expect(parsed.title, 'Frieren');
      expect(parsed.episode, 3);
      expect(parsed.techInfo.resolution, '1080P');
    });

    test('解析电影括号年份并移除中文标签', () {
      final parsed = parseMediaName('星际穿越 (2014).mkv');
      expect(parsed.title, '星际穿越');
      expect(parsed.year, 2014);

      final parsed2 = parseMediaName('流浪地球2.2023.4K.国语中字.mkv');
      expect(parsed2.title, '流浪地球2');
      expect(parsed2.year, 2023);
      expect(parsed2.techInfo.resolution, '4K');
    });

    test('中文数字转换', () {
      expect(chineseNumeralToInt('十'), 10);
      expect(chineseNumeralToInt('十二'), 12);
      expect(chineseNumeralToInt('二十'), 20);
      expect(chineseNumeralToInt('二十一'), 21);
      expect(chineseNumeralToInt('一百零五'), 105);
      expect(chineseNumeralToInt('abc'), isNull);
    });

    test('解析 AAC5.1 与方括号发布组后缀', () {
      final parsed = parseMediaName(
        'The.Lion.King.1994.2160p.4K.BluRay.x265.10bit.AAC5.1-[YTS.MX].mkv',
      );
      expect(parsed.title, 'The Lion King');
      expect(parsed.year, 1994);
      expect(parsed.techInfo.resolution, '4K');
      expect(parsed.techInfo.videoCodec, 'H.265');
      expect(parsed.techInfo.audioLabel, 'AAC');
    });

    test('解析圆括号内发布组与多标签后缀', () {
      final parsed = parseMediaName(
        'Frozen (2013) (2160p BluRay x265 10bit HDR Tigole).mkv',
      );
      expect(parsed.title, 'Frozen');
      expect(parsed.year, 2013);
      expect(parsed.techInfo.resolution, '4K');
      expect(parsed.techInfo.videoCodec, 'H.265');
      expect(parsed.techInfo.dynamicRange, 'HDR');

      final parsed2 = parseMediaName(
        'Frozen (2013) (2160p BluRay x265 10bit HDR AAC 7.1 Tigole).mkv',
      );
      expect(parsed2.title, 'Frozen');
      expect(parsed2.techInfo.audioLabel, 'AAC');
    });

    test('带年份的剧集文件名', () {
      final parsed = parseMediaName('绝命毒师.2023.S02E05.720p.mkv');
      expect(parsed.title, '绝命毒师');
      expect(parsed.year, 2023);
      expect(parsed.season, 2);
      expect(parsed.episode, 5);
      expect(parsed.techInfo.resolution, '720P');
    });

    test('集数标记后的分集标题不进入剧名', () {
      final parsed = parseMediaName('Bluey - S03E46 - Slide.mkv');
      expect(parsed.title, 'Bluey');
      expect(parsed.season, 3);
      expect(parsed.episode, 46);

      final parsed2 = parseMediaName('Bluey - S03E07 - Mini Bluey.mkv');
      expect(parsed2.title, 'Bluey');
      expect(parsed2.season, 3);
      expect(parsed2.episode, 7);

      final parsed3 = parseMediaName('三体 第一季 第08集 红岸.mkv');
      expect(parsed3.title, '三体');
      expect(parsed3.season, 1);
      expect(parsed3.episode, 8);
    });
  });

  group('baidu_catalog', () {
    const records = [
      BaiduVideoRecord(
        fsId: 101,
        path: '/资源/剧集/三体/Season 1/三体.S01E02.mkv',
        name: '三体.S01E02.mkv',
        root: '/资源',
        size: 1000,
        mtime: 100,
        thumbUrl: 'http://thumb/1',
      ),
      BaiduVideoRecord(
        fsId: 100,
        path: '/资源/剧集/三体/Season 1/三体.S01E01.mkv',
        name: '三体.S01E01.mkv',
        root: '/资源',
        size: 1000,
        mtime: 90,
        thumbUrl: 'http://thumb/2',
      ),
      BaiduVideoRecord(
        fsId: 103,
        path: '/资源/剧集/三体/Season 2/三体.S02E01.mkv',
        name: '三体.S02E01.mkv',
        root: '/资源',
        size: 1000,
        mtime: 110,
      ),
      BaiduVideoRecord(
        fsId: 201,
        path: '/资源/电影/流浪地球.2019.2160p.mkv',
        name: '流浪地球.2019.2160p.mkv',
        root: '/资源',
        size: 2000,
        mtime: 150,
      ),
    ];

    test('ID 编解码可逆', () {
      const root = '/我的资源/电视剧';
      expect(baiduLibraryRoot(baiduLibraryId(root)), root);

      const key = '/资源/剧集/三体';
      expect(baiduSeriesKey(baiduSeriesId(key)), key);

      final seasonId = baiduSeasonId(key, 2);
      final parsedSeason = parseBaiduSeasonId(seasonId);
      expect(parsedSeason, isNotNull);
      expect(parsedSeason!.seriesKey, key);
      expect(parsedSeason.season, 2);

      expect(parseBaiduPlayableId(baiduPlayableId(987654)), 987654);
    });

    test('归一化授权根目录：去重、移除子目录', () {
      expect(normalizeBaiduRoots(['/我的资源/', '我的资源/']), ['/我的资源']);
      expect(normalizeBaiduRoots(['/a/b', '/a']), ['/a']);
      expect(normalizeBaiduRoots(['/a', '/b', '/a/c']).toSet(), {'/a', '/b'});
      expect(normalizeBaiduRoots(['/']), ['/']);
      expect(normalizeBaiduRoots(const []), ['/']);
    });

    test('剧集分组、季排序与同剧集 fsId 列表', () {
      final index = BaiduCatalogIndex.build(
        videos: records,
        configuredRoots: const ['/资源'],
      );

      expect(index.roots, ['/资源']);
      expect(index.libraryNames['/资源'], '资源');
      expect(index.allSeries.length, 1);
      expect(index.allMovies.length, 1);

      final series = index.allSeries.first;
      expect(series.title, '三体');
      expect(series.key, '/资源/剧集/三体');
      expect(series.posterUrl, 'http://thumb/2');
      expect(series.seasons, [1, 2]);
      expect(
        series.episodes.map((e) => e.record.fsId).toList(),
        [100, 101, 103],
      );

      expect(index.siblingFsIdsFor(100), [100, 101, 103]);
      expect(index.siblingFsIdsFor(201), [201]);
    });

    test('构建 MediaItem 并叠加本地进度', () {
      final index = BaiduCatalogIndex.build(
        videos: records,
        configuredRoots: const ['/资源'],
      );
      final series = index.allSeries.first;
      final movie = index.allMovies.first;
      final progress = {
        100: const BaiduProgressEntry(
          positionMs: 60000,
          updatedAtMs: 1000,
          durationMs: 600000,
        ),
        101: const BaiduProgressEntry(
          positionMs: 0,
          updatedAtMs: 2000,
          played: true,
          durationMs: 600000,
        ),
        201: const BaiduProgressEntry(
          positionMs: 600000,
          updatedAtMs: 3000,
          played: true,
          durationMs: 600000,
        ),
      };

      final ep1 = buildBaiduEpisodeItem(series.episodes.first, series, progress);
      expect(ep1.id, 'bpfile_100');
      expect(ep1.type, MediaType.episode);
      expect(ep1.name, '三体');
      expect(ep1.seriesId, baiduSeriesId('/资源/剧集/三体'));
      expect(ep1.seasonId, baiduSeasonId('/资源/剧集/三体', 1));
      expect(ep1.seriesName, '三体');
      expect(ep1.parentIndexNumber, 1);
      expect(ep1.indexNumber, 1);
      expect(ep1.episodeLabel, 'S1 E01');
      expect(ep1.runTimeTicks, 600000 * 10000);
      expect(ep1.playbackPositionTicks, 60000 * 10000);
      expect(ep1.progressFraction, closeTo(0.1, 0.0001));
      expect(ep1.shouldResume, isTrue);
      expect(ep1.played, isFalse);

      final ep2 = buildBaiduEpisodeItem(series.episodes[1], series, progress);
      expect(ep2.played, isTrue);
      expect(ep2.playbackPositionTicks, 0);

      final movieItem = buildBaiduMovieItem(movie, progress);
      expect(movieItem.id, 'bpfile_201');
      expect(movieItem.name, '流浪地球');
      expect(movieItem.productionYear, 2019);
      expect(movieItem.played, isTrue);
      expect(movieItem.playbackPositionTicks, 0);
      expect(movieItem.techInfo?.resolution, '4K');
      expect(movieItem.techInfo?.sizeBytes, 2000);

      final seriesItem = buildBaiduSeriesItem(series);
      expect(seriesItem.id, baiduSeriesId('/资源/剧集/三体'));
      expect(seriesItem.type, MediaType.series);
      expect(seriesItem.name, '三体');

      final seasonItem = buildBaiduSeasonItem(series, 2);
      expect(seasonItem.name, '第 2 季');
      expect(seasonItem.type, MediaType.season);
      expect(seasonItem.indexNumber, 2);
    });

    test('根目录直属文件的剧集回退使用文件名标题', () {
      final index = BaiduCatalogIndex.build(
        videos: const [
          BaiduVideoRecord(
            fsId: 1,
            path: '/剧集/Show.S01E01.mkv',
            name: 'Show.S01E01.mkv',
            root: '/剧集',
            size: 10,
            mtime: 1,
          ),
        ],
        configuredRoots: const ['/剧集'],
      );
      final series = index.allSeries.first;
      expect(series.title, 'Show');
      expect(series.key, '/剧集#Show');
    });

    test('带分集标题的文件仍能归并出干净的剧名', () {
      final index = BaiduCatalogIndex.build(
        videos: const [
          BaiduVideoRecord(
            fsId: 11,
            path: '/tvs/Bluey (2018)/Season 03/Bluey - S03E46 - Slide.mkv',
            name: 'Bluey - S03E46 - Slide.mkv',
            root: '/tvs',
            size: 10,
            mtime: 1,
          ),
          BaiduVideoRecord(
            fsId: 12,
            path: '/tvs/Bluey (2018)/Season 03/Bluey - S03E07 - Mini Bluey.mkv',
            name: 'Bluey - S03E07 - Mini Bluey.mkv',
            root: '/tvs',
            size: 10,
            mtime: 2,
          ),
        ],
        configuredRoots: const ['/tvs'],
      );
      final series = index.allSeries.first;
      expect(series.title, 'Bluey');
      expect(series.key, '/tvs/Bluey (2018)');
    });
  });

  group('Baidu cache & progress models', () {
    test('BaiduCatalogCache JSON round-trip', () {
      final cache = BaiduCatalogCache(
        scannedAtMs: 123,
        roots: const ['/资源'],
        videos: const [
          BaiduVideoRecord(
            fsId: 1,
            path: '/资源/a.mp4',
            name: 'a.mp4',
            root: '/资源',
            size: 100,
            mtime: 10,
            thumbUrl: 'http://t',
            durationMs: 1000,
            width: 1920,
            height: 1080,
          ),
        ],
      );
      final decoded = BaiduCatalogCache.fromJson(cache.toJson());
      expect(decoded.scannedAtMs, 123);
      expect(decoded.roots, ['/资源']);
      expect(decoded.videos.length, 1);
      expect(decoded.videos.first.fsId, 1);
      expect(decoded.videos.first.durationMs, 1000);
      expect(decoded.videos.first.width, 1920);
      expect(decoded.videos.first.thumbUrl, 'http://t');
    });

    test('BaiduProgressEntry JSON round-trip 与进度比例', () {
      const entry = BaiduProgressEntry(
        positionMs: 30000,
        updatedAtMs: 999,
        played: false,
        durationMs: 120000,
      );
      final decoded = BaiduProgressEntry.fromJson(entry.toJson());
      expect(decoded.positionMs, 30000);
      expect(decoded.updatedAtMs, 999);
      expect(decoded.played, isFalse);
      expect(decoded.durationMs, 120000);
      expect(decoded.progressFraction(null), closeTo(0.25, 0.0001));
      expect(decoded.progressFraction(60000), closeTo(0.5, 0.0001));
    });
  });

  group('LocalStorage baidu cache/progress', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
    });

    test('读写与清除百度缓存和进度', () async {
      final storage = await LocalStorage.create();
      expect(storage.loadBaiduCacheRaw('b1'), isNull);

      await storage.saveBaiduCacheRaw('b1', '{"version":1}');
      expect(storage.loadBaiduCacheRaw('b1'), '{"version":1}');
      expect(storage.loadBaiduCacheRaw('b2'), isNull);

      await storage.clearBaiduCache('b1');
      expect(storage.loadBaiduCacheRaw('b1'), isNull);

      await storage.saveBaiduProgressRaw('b1', '{}');
      expect(storage.loadBaiduProgressRaw('b1'), '{}');
      await storage.clearBaiduProgress('b1');
      expect(storage.loadBaiduProgressRaw('b1'), isNull);
    });
  });

  group('ServerConfig baiduPan', () {
    test('OAuth 配置可序列化且判定已认证/SVIP', () {
      final config = ServerConfig(
        id: 'baidu_1',
        name: '百度网盘',
        type: ServerType.baiduPan,
        url: 'pan.baidu.com',
        username: '测试用户',
        userId: 'uk-1',
        accessToken: '',
        createdAt: DateTime.utc(2026, 12, 28),
        authorizedPaths: const ['/我的资源', '/电影'],
        avatarUrl: 'https://avatar',
        vipType: 2,
      );

      expect(config.isAuthenticated, isTrue);
      expect(config.isSvip, isTrue);
      expect(config.type.displayName, '百度网盘');

      final decoded = ServerConfig.fromJson(config.toJson());
      expect(decoded, equals(config));
      expect(decoded.authorizedPaths, ['/我的资源', '/电影']);
      expect(decoded.avatarUrl, 'https://avatar');
      expect(decoded.vipType, 2);

      final unauth = config.copyWith(userId: '');
      expect(unauth.isAuthenticated, isFalse);
    });
  });

  group('BaiduPanProvider 媒体库定向扫描', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    ServerConfig buildServer(String id) {
      return ServerConfig(
        id: id,
        name: '百度网盘',
        type: ServerType.baiduPan,
        url: 'pan.baidu.com',
        username: 'user',
        userId: 'uk-1',
        accessToken: '',
        createdAt: DateTime.utc(2026, 1, 1),
        authorizedPaths: const ['/资源', '/电影'],
      );
    }

    BaiduCloudFile videoFile(int fsId, String root, String name) {
      return BaiduCloudFile(
        fsId: fsId,
        path: '$root/$name',
        name: name,
        size: 10,
        mtime: 1,
        category: 1,
        isDir: false,
      );
    }

    test('配置媒体库后只扫描影视/混合库并使用库名称', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.create();
      final server = buildServer('b1');
      await storage.saveCloudLibraries(server.id, [
        const CloudLibrary(name: '我的电影', path: '/影视', type: CloudMediaType.video),
        const CloudLibrary(name: '书库', path: '/电子书', type: CloudMediaType.ebook),
        const CloudLibrary(name: '综合', path: '/综合', type: CloudMediaType.mixed),
        const CloudLibrary(name: '歌单', path: '/音乐', type: CloudMediaType.music),
      ]);
      final client = _FakeBaiduClient((root) => [
            videoFile(root == '/影视' ? 11 : 12, root, '流浪地球.2019.mkv'),
          ]);
      final provider = BaiduPanProvider(
        config: server,
        client: client,
        tokenManager: client.tokenManager,
        storage: storage,
      );

      final result = await provider.rescan();

      expect(client.requestedRoots.toSet(), {'/影视', '/综合'});
      expect(result.totalVideos, 2);
      expect(result.roots.toSet(), {'/影视', '/综合'});

      final libraries = await provider.getLibraries();
      final names = {
        for (final lib in libraries) baiduLibraryRoot(lib.id): lib.name,
      };
      expect(names, {'/影视': '我的电影', '/综合': '综合'});
      expect(storage.loadBaiduCacheRaw(server.id), contains('/影视'));
    });

    test('仅配置电子书/音乐库时视频扫描为空', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.create();
      final server = buildServer('b2');
      await storage.saveCloudLibraries(server.id, [
        const CloudLibrary(name: '书库', path: '/电子书', type: CloudMediaType.ebook),
        const CloudLibrary(name: '歌单', path: '/音乐', type: CloudMediaType.music),
      ]);
      final client = _FakeBaiduClient((root) => [videoFile(31, root, 'a.2019.mkv')]);
      final provider = BaiduPanProvider(
        config: server,
        client: client,
        tokenManager: client.tokenManager,
        storage: storage,
      );

      final result = await provider.rescan();

      expect(client.requestedRoots, isEmpty);
      expect(result.totalVideos, 0);
      expect(await provider.getLibraries(), isEmpty);
    });

    test('未配置媒体库时回退扫描全部授权目录', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.create();
      final server = buildServer('b3');
      final client = _FakeBaiduClient(
        (root) => [videoFile(root == '/资源' ? 21 : 22, root, 'a.2019.mkv')],
      );
      final provider = BaiduPanProvider(
        config: server,
        client: client,
        tokenManager: client.tokenManager,
        storage: storage,
      );

      final result = await provider.rescan();

      expect(client.requestedRoots.toSet(), {'/资源', '/电影'});
      expect(result.totalVideos, 2);
      final libraries = await provider.getLibraries();
      final names = {
        for (final lib in libraries) baiduLibraryRoot(lib.id): lib.name,
      };
      expect(names, {'/资源': '资源', '/电影': '电影'});
    });
  });
}

class _FakeBaiduClient extends BaiduPanClient {
  final List<String> requestedRoots = [];
  final List<BaiduCloudFile> Function(String root) responder;

  _FakeBaiduClient(this.responder)
      : super(
          tokenManager: BaiduTokenManager(
            serverId: 'test',
            store: BaiduTokenStore(),
            oauth: BaiduOAuthService(
              config: const BaiduConfig(
                appKey: '',
                secretKey: '',
                redirectUri: '',
              ),
            ),
          ),
        );

  @override
  Future<BaiduCategoryPage> categoryListVideos(
    String parentPath, {
    int start = 0,
    int limit = 1000,
  }) async {
    requestedRoots.add(parentPath);
    final files = responder(parentPath);
    return BaiduCategoryPage(
      files: files,
      nextStart: start + files.length,
      hasMore: false,
    );
  }
}
