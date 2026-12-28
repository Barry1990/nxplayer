import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/local_storage.dart';
import 'package:nxplayer/data/baidupan/baidu_catalog.dart';
import 'package:nxplayer/data/scraping/scrape_store.dart';
import 'package:nxplayer/data/scraping/scraper.dart';
import 'package:nxplayer/data/scraping/tmdb_client.dart';
import 'package:nxplayer/data/scraping/tmdb_config.dart';
import 'package:nxplayer/domain/baidupan/media_name_parser.dart';
import 'package:nxplayer/domain/scraping/media_matcher.dart';
import 'package:nxplayer/domain/scraping/scrape_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeTmdbClient extends TmdbClient {
  final List<ScrapeCandidate> candidates;
  final Map<String, dynamic>? movieData;
  final Map<String, dynamic>? tvData;
  final Map<int, Map<String, dynamic>> seasonData;

  _FakeTmdbClient({
    this.candidates = const [],
    this.movieData,
    this.tvData,
    this.seasonData = const {},
  }) : super(
          config: const TmdbConfig(
            apiKey: 'test-key',
            apiBase: TmdbConfig.defaultApiBase,
            imageBase: TmdbConfig.defaultImageBase,
          ),
        );

  @override
  Future<List<ScrapeCandidate>> searchWithFallback(
    String query, {
    required bool isTv,
    int? year,
  }) async {
    return candidates;
  }

  @override
  Future<Map<String, dynamic>> movieDetail(int tmdbId) async {
    if (movieData == null) {
      throw const TmdbException('not found', statusCode: 404);
    }
    return movieData!;
  }

  @override
  Future<Map<String, dynamic>> tvDetail(int tmdbId) async {
    if (tvData == null) {
      throw const TmdbException('not found', statusCode: 404);
    }
    return tvData!;
  }

  @override
  Future<Map<String, dynamic>> tvSeason(int tmdbId, int seasonNumber) async {
    final data = seasonData[seasonNumber];
    if (data == null) {
      throw const TmdbException('not found', statusCode: 404);
    }
    return data;
  }
}

void main() {
  group('media_matcher', () {
    test('normalizeTitle 处理变音符、&、标点与空白', () {
      expect(normalizeTitle('Amélie'), 'amelie');
      expect(normalizeTitle('Fast & Furious'), 'fast and furious');
      expect(normalizeTitle('  The.Lion.King: 1994! '), 'the lion king 1994');
      expect(normalizeTitle('流浪地球2'), '流浪地球2');
    });

    test('yearFromDate 提取年份', () {
      expect(yearFromDate('1994-06-15'), 1994);
      expect(yearFromDate(''), isNull);
      expect(yearFromDate(null), isNull);
      expect(yearFromDate('abcd-01-01'), isNull);
    });

    test('The 前缀可被忽略', () {
      const candidate = ScrapeCandidate(id: 1, title: 'Lion King');
      final score = scoreCandidate(query: 'The Lion King', candidate: candidate);
      expect(score, closeTo(1.0, 0.05));
    });

    test('The Lion King 1994 优先于 2019 真人版', () {
      const candidates = [
        ScrapeCandidate(id: 8587, title: 'The Lion King', year: 1994),
        ScrapeCandidate(id: 420818, title: 'The Lion King', year: 2019),
      ];
      final best = pickBestCandidate(
        query: 'The Lion King',
        year: 1994,
        candidates: candidates,
      );
      expect(best, isNotNull);
      expect(best!.candidate.id, 8587);
      expect(best.score, greaterThan(kAutoMatchThreshold));
    });

    test('流浪地球2 优先于 流浪地球', () {
      const candidates = [
        ScrapeCandidate(id: 1, title: '流浪地球', year: 2019),
        ScrapeCandidate(id: 2, title: '流浪地球2', year: 2023),
      ];
      final best = pickBestCandidate(
        query: '流浪地球2',
        year: 2023,
        candidates: candidates,
      );
      expect(best!.candidate.id, 2);
      expect(best.score, greaterThan(0.9));
    });

    test('不相关标题低于阈值返回 null', () {
      const candidates = [
        ScrapeCandidate(id: 1, title: 'Interstellar', year: 2014),
      ];
      final best = pickBestCandidate(
        query: '三体',
        year: 2023,
        candidates: candidates,
      );
      expect(best, isNull);
    });

    test('年份相差较大时扣分', () {
      const candidate = ScrapeCandidate(id: 1, title: 'Frozen', year: 2010);
      final withWrongYear = scoreCandidate(
        query: 'Frozen',
        year: 2020,
        candidate: candidate,
      );
      final withRightYear = scoreCandidate(
        query: 'Frozen',
        year: 2010,
        candidate: candidate,
      );
      expect(withWrongYear, lessThan(withRightYear - 0.3));
    });
  });

  group('TmdbConfig', () {
    test('空配置使用默认域名且未配置', () {
      final config = TmdbConfig.resolve(
        settings: const TmdbSettings(),
        env: const TmdbConfig(
          apiKey: '',
          apiBase: TmdbConfig.defaultApiBase,
          imageBase: TmdbConfig.defaultImageBase,
        ),
      );
      expect(config.isConfigured, isFalse);
      expect(config.normalizedApiBase, TmdbConfig.defaultApiBase);
      expect(config.normalizedImageBase, TmdbConfig.defaultImageBase);
      expect(config.usesBearerToken, isFalse);
    });

    test('运行时设置覆盖 env 并去除尾部斜杠', () {
      const env = TmdbConfig(
        apiKey: 'env-key',
        apiBase: 'https://env.example/3',
        imageBase: 'https://env.example/t/p',
      );
      const settings = TmdbSettings(
        apiKey: '  user-key  ',
        apiBase: 'https://proxy.example/3/',
        imageBase: '',
      );
      final config = TmdbConfig.resolve(settings: settings, env: env);
      expect(config.apiKey, 'user-key');
      expect(config.normalizedApiBase, 'https://proxy.example/3');
      expect(config.normalizedImageBase, 'https://env.example/t/p');
      expect(config.isConfigured, isTrue);
    });

    test('v4 JWT 识别为 Bearer Token，v3 Key 不识别', () {
      const v4 = TmdbConfig(
        apiKey: 'eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJ4In0.signature',
        apiBase: TmdbConfig.defaultApiBase,
        imageBase: TmdbConfig.defaultImageBase,
      );
      const v3 = TmdbConfig(
        apiKey: 'abcdef0123456789',
        apiBase: TmdbConfig.defaultApiBase,
        imageBase: TmdbConfig.defaultImageBase,
      );
      expect(v4.usesBearerToken, isTrue);
      expect(v3.usesBearerToken, isFalse);
    });

    test('TmdbSettings JSON 忽略空字段', () {
      const settings = TmdbSettings(apiKey: 'k', apiBase: 'https://a/3');
      final json = settings.toJson();
      expect(json['apiKey'], 'k');
      expect(json['apiBase'], 'https://a/3');
      expect(json.containsKey('imageBase'), isFalse);
      final decoded = TmdbSettings.fromJson(json);
      expect(decoded.apiKey, 'k');
      expect(decoded.imageBase, '');
    });
  });

  group('ScrapeEntry', () {
    test('URL 拼接与绝对地址直通', () {
      expect(
        tmdbImageUrl('/abc.jpg', 'https://image.tmdb.org/t/p', 'w500'),
        'https://image.tmdb.org/t/p/w500/abc.jpg',
      );
      expect(
        tmdbImageUrl('abc.jpg', 'https://image.tmdb.org/t/p/', 'w185'),
        'https://image.tmdb.org/t/p/w185/abc.jpg',
      );
      expect(
        tmdbImageUrl('https://cdn/x.jpg', 'https://image.tmdb.org/t/p', 'w500'),
        'https://cdn/x.jpg',
      );
      expect(tmdbImageUrl(null, 'https://image.tmdb.org/t/p', 'w500'), isNull);
    });

    test('JSON 往返保留剧集与分集信息', () {
      final entry = ScrapeEntry(
        tmdbId: 1396,
        isTv: true,
        title: '绝命毒师',
        originalTitle: 'Breaking Bad',
        overview: '简介',
        tagline: '标语',
        year: 2008,
        rating: 8.9,
        runtimeMinutes: 45,
        posterPath: '/p.jpg',
        backdropPath: '/b.jpg',
        logoPath: '/l.png',
        genres: const ['剧情', '犯罪'],
        studios: const ['AMC'],
        people: const [
          ScrapePerson(name: 'Vince Gilligan', type: 'Director'),
          ScrapePerson(
            name: 'Bryan Cranston',
            role: 'Walter White',
            profilePath: '/c.jpg',
          ),
        ],
        seasons: const {
          1: ScrapeSeason(name: '第 1 季', posterPath: '/s1.jpg', airDate: '2008-01-20'),
        },
        episodes: const {
          1: {
            1: ScrapeEpisode(
              name: 'Pilot',
              overview: '第一集',
              stillPath: '/e1.jpg',
              runtimeMinutes: 58,
            ),
          },
        },
        recommendationIds: const [60059],
        sourceTitle: '绝命毒师',
        sourceYear: 2008,
        confidence: 0.92,
        matchedAtMs: 1700000000000,
      );

      final encoded = jsonEncode(entry.toJson());
      final decoded = ScrapeEntry.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );

      expect(decoded.isMatched, isTrue);
      expect(decoded.tmdbId, 1396);
      expect(decoded.isTv, isTrue);
      expect(decoded.title, '绝命毒师');
      expect(decoded.rating, 8.9);
      expect(decoded.genres, ['剧情', '犯罪']);
      expect(decoded.people.first.type, 'Director');
      expect(decoded.people[1].role, 'Walter White');
      expect(decoded.season(1)?.name, '第 1 季');
      expect(decoded.episode(1, 1)?.name, 'Pilot');
      expect(decoded.episode(1, 1)?.runtimeMinutes, 58);
      expect(decoded.recommendationIds, [60059]);
      expect(
        decoded.posterUrl('https://img/t/p'),
        'https://img/t/p/w500/p.jpg',
      );
      expect(decoded.searchAliases, ['绝命毒师', 'Breaking Bad', '绝命毒师']);
      expect(decoded.coversEpisodes({1: {1}}), isTrue);
      expect(decoded.coversEpisodes({1: {1, 2}}), isFalse);
      final person = decoded.people[1].toPersonInfo('https://img/t/p');
      expect(person.imageUrl, 'https://img/t/p/w185/c.jpg');
    });

    test('notFound 条目不视为已匹配', () {
      final entry = ScrapeEntry.notFound(
        isTv: false,
        sourceTitle: '未知电影',
        sourceYear: 2020,
        nowMs: 123,
      );
      expect(entry.isMatched, isFalse);
      expect(entry.notFound, isTrue);
      final decoded = ScrapeEntry.fromJson(entry.toJson());
      expect(decoded.notFound, isTrue);
      expect(decoded.isMatched, isFalse);
      expect(decoded.sourceTitle, '未知电影');
      expect(decoded.sourceYear, 2020);
    });
  });

  group('Scraper', () {
    test('空标题直接返回未找到且不请求客户端', () async {
      final client = _FakeTmdbClient(
        candidates: const [ScrapeCandidate(id: 1, title: 'X')],
      );
      final scraper = Scraper(client: client);
      final entry = await scraper.scrape(
        const ScrapeTarget(key: 'movie:1', isTv: false, title: '   '),
      );
      expect(entry.notFound, isTrue);
    });

    test('电影抓取：海报、演职员、Logo 优先级与推荐', () async {
      final client = _FakeTmdbClient(
        candidates: const [
          ScrapeCandidate(
            id: 8587,
            title: '狮子王',
            originalTitle: 'The Lion King',
            year: 1994,
            posterPath: '/search.jpg',
          ),
        ],
        movieData: {
          'id': 8587,
          'title': '狮子王',
          'original_title': 'The Lion King',
          'overview': '小狮子辛巴的故事',
          'tagline': '王者归来',
          'release_date': '1994-06-15',
          'vote_average': 8.3,
          'runtime': 88,
          'poster_path': '/poster.jpg',
          'backdrop_path': '/backdrop.jpg',
          'genres': [
            {'name': '动画'},
            {'name': '家庭'},
          ],
          'production_companies': [
            {'name': 'Walt Disney Pictures'},
          ],
          'images': {
            'logos': [
              {'file_path': '/logo_en.png', 'iso_639_1': 'en'},
              {'file_path': '/logo_zh.svg', 'iso_639_1': 'zh'},
              {'file_path': '/logo_zh.png', 'iso_639_1': 'zh'},
            ],
          },
          'credits': {
            'crew': [
              {'name': 'Roger Allers', 'job': 'Director'},
              {'name': 'Rob Minkoff', 'job': 'Director'},
              {'name': 'Someone', 'job': 'Producer'},
            ],
            'cast': [
              {'name': 'Matthew Broderick', 'character': 'Simba', 'profile_path': '/m.jpg'},
              {'name': 'James Earl Jones', 'character': 'Mufasa'},
            ],
          },
          'recommendations': {
            'results': [
              {'id': 8587},
              {'id': 1000},
              {'id': 1001},
            ],
          },
        },
      );
      final scraper = Scraper(client: client);
      final entry = await scraper.scrape(
        const ScrapeTarget(
          key: 'movie:42',
          isTv: false,
          title: 'The Lion King',
          year: 1994,
        ),
      );

      expect(entry.isMatched, isTrue);
      expect(entry.tmdbId, 8587);
      expect(entry.isTv, isFalse);
      expect(entry.title, '狮子王');
      expect(entry.originalTitle, 'The Lion King');
      expect(entry.year, 1994);
      expect(entry.rating, 8.3);
      expect(entry.runtimeMinutes, 88);
      expect(entry.posterPath, '/poster.jpg');
      expect(entry.backdropPath, '/backdrop.jpg');
      expect(entry.logoPath, '/logo_zh.png');
      expect(entry.genres, ['动画', '家庭']);
      expect(entry.studios, ['Walt Disney Pictures']);
      expect(entry.people[0].name, 'Roger Allers');
      expect(entry.people[0].type, 'Director');
      expect(entry.people[1].name, 'Rob Minkoff');
      expect(entry.people[2].name, 'Matthew Broderick');
      expect(entry.people[2].type, 'Actor');
      expect(entry.people[2].role, 'Simba');
      expect(entry.recommendationIds, [1000, 1001]);
      expect(entry.sourceTitle, 'The Lion King');
      expect(entry.sourceYear, 1994);
      expect(entry.confidence, greaterThan(kAutoMatchThreshold));
    });

    test('剧集抓取只缓存本地需要的分集', () async {
      final client = _FakeTmdbClient(
        candidates: const [
          ScrapeCandidate(id: 1396, title: '绝命毒师', year: 2008),
        ],
        tvData: {
          'id': 1396,
          'name': '绝命毒师',
          'original_name': 'Breaking Bad',
          'overview': '化学老师制毒',
          'first_air_date': '2008-01-20',
          'vote_average': 8.9,
          'episode_run_time': [45],
          'poster_path': '/tv_poster.jpg',
          'networks': [
            {'name': 'AMC'},
          ],
          'created_by': [
            {'name': 'Vince Gilligan'},
          ],
          'seasons': [
            {
              'season_number': 1,
              'name': '第 1 季',
              'overview': '第一季简介',
              'poster_path': '/s1.jpg',
              'air_date': '2008-01-20',
            },
            {
              'season_number': 2,
              'name': '第 2 季',
            },
          ],
          'credits': {
            'cast': [
              {'name': 'Bryan Cranston', 'character': 'Walter White'},
            ],
          },
        },
        seasonData: const {
          1: {
            'episodes': [
              {'episode_number': 1, 'name': 'Pilot', 'still_path': '/e1.jpg', 'runtime': 58},
              {'episode_number': 2, 'name': 'Cat in the Bag', 'still_path': '/e2.jpg', 'runtime': 48},
              {'episode_number': 3, 'name': 'Not Wanted'},
            ],
          },
        },
      );
      final scraper = Scraper(client: client);
      final entry = await scraper.scrape(
        const ScrapeTarget(
          key: 'series:/tv#绝命毒师',
          isTv: true,
          title: '绝命毒师',
          year: 2008,
          wantedEpisodes: {
            1: {1, 2},
          },
        ),
      );

      expect(entry.isMatched, isTrue);
      expect(entry.isTv, isTrue);
      expect(entry.runtimeMinutes, 45);
      expect(entry.people.first.name, 'Vince Gilligan');
      expect(entry.people.first.type, 'Director');
      expect(entry.people.any((p) => p.name == 'Bryan Cranston'), isTrue);
      expect(entry.studios, ['AMC']);
      expect(entry.season(1)?.name, '第 1 季');
      expect(entry.season(2), isNull);
      expect(entry.episode(1, 1)?.name, 'Pilot');
      expect(entry.episode(1, 1)?.runtimeMinutes, 58);
      expect(entry.episode(1, 2)?.name, 'Cat in the Bag');
      expect(entry.episode(1, 3), isNull);
      expect(entry.coversEpisodes({1: {1, 2}}), isTrue);
    });

    test('详情 404 时返回未找到', () async {
      final client = _FakeTmdbClient(
        candidates: const [
          ScrapeCandidate(id: 99, title: 'Some Movie', year: 2020),
        ],
      );
      final scraper = Scraper(client: client);
      final entry = await scraper.scrape(
        const ScrapeTarget(
          key: 'movie:1',
          isTv: false,
          title: 'Some Movie',
          year: 2020,
        ),
      );
      expect(entry.notFound, isTrue);
      expect(entry.isMatched, isFalse);
    });
  });

  group('baidu_catalog TMDB 叠加', () {
    final record = const BaiduVideoRecord(
      fsId: 100,
      path: '/movies/the.lion.king.mkv',
      name: 'The.Lion.King.1994.2160p.AAC5.1-[YTS.MX].mkv',
      root: '/movies',
      size: 1024 * 1024 * 1024,
      mtime: 1700000000,
      thumbUrl: 'https://pan.baidu.com/thumb/100.jpg',
      durationMs: 5000000,
    );

    test('电影叠加海报、简介、评分、演员与年份', () {
      final parsed = parseMediaName(record.name);
      final meta = const ScrapeEntry(
        tmdbId: 8587,
        isTv: false,
        title: '狮子王',
        overview: '小狮子辛巴的故事',
        tagline: '王者归来',
        year: 1994,
        rating: 8.3,
        posterPath: '/poster.jpg',
        backdropPath: '/backdrop.jpg',
        logoPath: '/logo.png',
        genres: ['动画'],
        studios: ['Disney'],
        people: [
          ScrapePerson(name: 'Matthew Broderick', role: 'Simba', profilePath: '/m.jpg'),
        ],
        sourceTitle: 'The Lion King',
        sourceYear: 1994,
        matchedAtMs: 1,
      );
      final item = buildBaiduMovieItem(
        BaiduMovieEntry(record: record, parsed: parsed),
        const {},
        meta: meta,
        imageBase: 'https://img/t/p',
      );

      expect(item.name, '狮子王');
      expect(item.overview, '小狮子辛巴的故事');
      expect(item.tagline, '王者归来');
      expect(item.productionYear, 1994);
      expect(item.communityRating, 8.3);
      expect(item.posterUrl, 'https://img/t/p/w500/poster.jpg');
      expect(item.backdropUrl, 'https://img/t/p/w1280/backdrop.jpg');
      expect(item.logoUrl, 'https://img/t/p/w500/logo.png');
      expect(item.genres, ['动画']);
      expect(item.studios, ['Disney']);
      expect(item.people.single.name, 'Matthew Broderick');
      expect(item.people.single.role, 'Simba');
      expect(item.people.single.imageUrl, 'https://img/t/p/w185/m.jpg');
    });

    test('未匹配时回退百度缩略图与解析标题', () {
      final parsed = parseMediaName(record.name);
      final item = buildBaiduMovieItem(
        BaiduMovieEntry(record: record, parsed: parsed),
        const {},
      );

      expect(item.name, parsed.title);
      expect(item.overview, isNull);
      expect(item.communityRating, isNull);
      expect(item.posterUrl, record.thumbUrl);
      expect(item.backdropUrl, record.thumbUrl);
      expect(item.people, isEmpty);
    });

    test('剧集与分集叠加 TMDB 海报、名称与时长', () {
      final episode1 = BaiduEpisodeEntry(
        record: const BaiduVideoRecord(
          fsId: 201,
          path: '/tv/breaking.bad.s01e01.mkv',
          name: 'Breaking.Bad.S01E01.1080p.mkv',
          root: '/tv/Breaking Bad',
          size: 100,
          mtime: 1,
        ),
        parsed: parseMediaName('Breaking.Bad.S01E01.1080p.mkv'),
        season: 1,
        episode: 1,
      );
      final series = BaiduSeriesEntry(
        key: '/tv#Breaking Bad',
        root: '/tv',
        title: 'Breaking Bad',
        year: 2008,
        posterUrl: null,
        latestMtime: 1,
        episodes: [episode1],
      );
      const meta = ScrapeEntry(
        tmdbId: 1396,
        isTv: true,
        title: '绝命毒师',
        originalTitle: 'Breaking Bad',
        overview: '化学老师制毒',
        year: 2008,
        rating: 8.9,
        posterPath: '/tv_poster.jpg',
        backdropPath: '/tv_backdrop.jpg',
        people: [
          ScrapePerson(name: 'Vince Gilligan', type: 'Director'),
        ],
        seasons: {
          1: ScrapeSeason(name: '第 1 季', posterPath: '/s1.jpg'),
        },
        episodes: {
          1: {
            1: ScrapeEpisode(
              name: 'Pilot',
              overview: '第一集',
              stillPath: '/e1.jpg',
              runtimeMinutes: 58,
            ),
          },
        },
        sourceTitle: 'Breaking Bad',
        sourceYear: 2008,
        matchedAtMs: 1,
      );

      final seriesItem = buildBaiduSeriesItem(
        series,
        meta: meta,
        imageBase: 'https://img/t/p',
      );
      expect(seriesItem.name, '绝命毒师');
      expect(seriesItem.overview, '化学老师制毒');
      expect(seriesItem.communityRating, 8.9);
      expect(seriesItem.posterUrl, 'https://img/t/p/w500/tv_poster.jpg');
      expect(seriesItem.backdropUrl, 'https://img/t/p/w1280/tv_backdrop.jpg');
      expect(seriesItem.people.single.name, 'Vince Gilligan');

      final seasonItem = buildBaiduSeasonItem(
        series,
        1,
        meta: meta,
        imageBase: 'https://img/t/p',
      );
      expect(seasonItem.name, '第 1 季');
      expect(seasonItem.posterUrl, 'https://img/t/p/w500/s1.jpg');
      expect(seasonItem.seriesName, '绝命毒师');

      final episodeItem = buildBaiduEpisodeItem(
        episode1,
        series,
        const {},
        meta: meta,
        imageBase: 'https://img/t/p',
      );
      expect(episodeItem.name, 'Pilot');
      expect(episodeItem.overview, '第一集');
      expect(episodeItem.seriesName, '绝命毒师');
      expect(episodeItem.posterUrl, 'https://img/t/p/w780/e1.jpg');
      expect(episodeItem.runTimeTicks, 58 * 60000 * 10000);
    });
  });

  group('ScrapeStore', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
    });

    test('写入后重新加载仍可读取，清除后为空', () async {
      final storage = await LocalStorage.create();
      final store = ScrapeStore(storage: storage, serverId: 'baidu_1');
      const entry = ScrapeEntry(
        tmdbId: 8587,
        isTv: false,
        title: '狮子王',
        posterPath: '/poster.jpg',
        sourceTitle: 'The Lion King',
        sourceYear: 1994,
        matchedAtMs: 123,
      );
      await store.put('movie:100', entry);
      expect(store.get('movie:100')?.title, '狮子王');
      expect(store.matchedEntries.length, 1);

      final reloaded = ScrapeStore(storage: storage, serverId: 'baidu_1');
      expect(reloaded.get('movie:100')?.tmdbId, 8587);
      expect(
        reloaded.get('movie:100')?.posterUrl('https://img/t/p'),
        'https://img/t/p/w500/poster.jpg',
      );

      await reloaded.clear();
      expect(reloaded.all, isEmpty);
      expect(storage.loadScrapeCacheRaw('baidu_1'), isNull);
    });
  });
}
