import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/data/emby/emby_provider.dart';
import 'package:nxplayer/domain/models/media_item.dart';
import 'package:nxplayer/domain/models/server_config.dart';

class _FakeHttpClientAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) onFetch;

  _FakeHttpClientAdapter(this.onFetch);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      onFetch(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  late EmbyProvider provider;

  setUp(() {
    provider = EmbyProvider(
      config: ServerConfig(
        id: 'srv-1',
        name: 'Home Emby',
        type: ServerType.emby,
        url: 'https://media.example.com/emby/',
        username: 'demo',
        userId: 'u1',
        accessToken: 'tok123',
        createdAt: DateTime.utc(2026, 1, 1),
      ),
      deviceId: 'dev-uuid-1',
      deviceName: 'Windows',
    );
  });

  group('EmbyProvider URL and headers', () {
    test('normalizeServerUrl trims trailing slashes and adds http://', () {
      expect(
        EmbyProvider.normalizeServerUrl('192.168.1.10:8096///'),
        'http://192.168.1.10:8096',
      );
      expect(
        EmbyProvider.normalizeServerUrl(' https://nas.local/emby/ '),
        'https://nas.local/emby',
      );
    });

    test('buildAuthHeader includes Client, Device, DeviceId, Version, Token', () {
      final header = EmbyProvider.buildAuthHeader(
        deviceName: 'Windows',
        deviceId: 'dev-uuid-1',
        userId: 'u1',
        token: 'tok123',
      );

      expect(header, startsWith('MediaBrowser '));
      expect(header, contains('Client="nxplayer"'));
      expect(header, contains('Device="Windows"'));
      expect(header, contains('DeviceId="dev-uuid-1"'));
      expect(header, contains('UserId="u1"'));
      expect(header, contains('Token="tok123"'));
    });

    test('buildDirectPlayUrl preserves reverse proxy path and static=true', () {
      final url = provider.buildDirectPlayUrl(
        itemId: 'item-42',
        mediaSourceId: 'src-99',
      );
      final uri = Uri.parse(url);

      expect(uri.scheme, 'https');
      expect(uri.host, 'media.example.com');
      expect(uri.path, '/emby/Videos/item-42/stream');
      expect(uri.queryParameters['static'], 'true');
      expect(uri.queryParameters['MediaSourceId'], 'src-99');
      expect(uri.queryParameters['api_key'], 'tok123');
    });

    test('buildExternalSubtitleUrl normalizes subrip to srt', () {
      final url = provider.buildExternalSubtitleUrl(
        itemId: 'item-42',
        mediaSourceId: 'src-99',
        streamIndex: 3,
        codec: 'subrip',
      );
      final uri = Uri.parse(url);

      expect(uri.path, '/emby/Videos/item-42/src-99/Subtitles/3/Stream.srt');
      expect(uri.queryParameters['api_key'], 'tok123');
    });
  });

  group('EmbyProvider JSON parsing', () {
    test('parseMediaItem maps movie fields and thumbnail params', () {
      final item = provider.parseMediaItem({
        'Id': 'm1',
        'Name': 'Interstellar',
        'Type': 'Movie',
        'Overview': 'Space epic',
        'ProductionYear': 2014,
        'CommunityRating': 8.7,
        'RunTimeTicks': 101400000000,
        'Genres': ['Sci-Fi', 'Drama'],
        'ImageTags': {'Primary': 'tag1'},
        'BackdropImageTags': ['bg1'],
        'UserData': {
          'PlaybackPositionTicks': 1000000000,
          'Played': false,
        },
      });

      expect(item.id, 'm1');
      expect(item.type, MediaType.movie);
      expect(item.productionYear, 2014);
      expect(item.communityRating, 8.7);
      expect(item.genres, ['Sci-Fi', 'Drama']);
      expect(item.posterUrl, contains('maxWidth=400'));
      expect(item.posterUrl, contains('api_key=tok123'));
      expect(item.backdropUrl, contains('maxWidth=1280'));
      expect(item.shouldResume, isTrue);
    });

    test('parsePlaybackInfo extracts direct play URL and external subtitle', () {
      final info = provider.parsePlaybackInfo('item-42', {
        'PlaySessionId': 'sess-1',
        'MediaSources': [
          {
            'Id': 'src-99',
            'Name': '4K Remux',
            'Container': 'mkv',
            'Bitrate': 50000000,
            'Size': 21474836480,
            'MediaStreams': [
              {
                'Type': 'Audio',
                'Index': 1,
                'DisplayTitle': 'TrueHD Atmos',
                'Language': 'eng',
                'Codec': 'truehd',
                'IsDefault': true,
              },
              {
                'Type': 'Subtitle',
                'Index': 2,
                'DisplayTitle': '简体中文 (内封)',
                'Language': 'chi',
                'Codec': 'ass',
                'IsExternal': false,
              },
              {
                'Type': 'Subtitle',
                'Index': 3,
                'DisplayTitle': '简体中文 (外挂)',
                'Language': 'chi',
                'Codec': 'subrip',
                'IsExternal': true,
              },
            ],
          }
        ],
      });

      expect(info.playSessionId, 'sess-1');
      final source = info.primarySource!;
      expect(source.directPlayUrl, contains('static=true'));
      expect(source.audioTracks.length, 1);
      expect(source.subtitleTracks.length, 2);
      expect(source.externalSubtitles.length, 1);
      expect(
        source.externalSubtitles.first.externalUrl,
        contains('/Subtitles/3/Stream.srt'),
      );
    });

    test('parsePlaybackInfo prefers absolute DirectStreamUrl', () {
      final info = provider.parsePlaybackInfo('item-42', {
        'PlaySessionId': 'sess-2',
        'MediaSources': [
          {
            'Id': 'src-abs',
            'DirectStreamUrl': 'https://cdn.example.com/video.mkv?sig=abc',
          }
        ],
      });

      expect(
        info.primarySource!.directPlayUrl,
        'https://cdn.example.com/video.mkv?sig=abc',
      );
    });

    test('parsePlaybackInfo resolves relative DirectStreamUrl without doubling /emby', () {
      final infoWithPrefix = provider.parsePlaybackInfo('item-42', {
        'PlaySessionId': 'sess-3',
        'MediaSources': [
          {
            'Id': 'src-rel-1',
            'DirectStreamUrl': '/emby/Videos/item-42/stream?static=true&MediaSourceId=src-rel-1',
          }
        ],
      });
      final uri1 = Uri.parse(infoWithPrefix.primarySource!.directPlayUrl);
      expect(uri1.path, '/emby/Videos/item-42/stream');
      expect(uri1.queryParameters['api_key'], 'tok123');

      final infoWithoutPrefix = provider.parsePlaybackInfo('item-42', {
        'PlaySessionId': 'sess-4',
        'MediaSources': [
          {
            'Id': 'src-rel-2',
            'DirectStreamUrl': '/Videos/item-42/stream?static=true&MediaSourceId=src-rel-2',
          }
        ],
      });
      final uri2 = Uri.parse(infoWithoutPrefix.primarySource!.directPlayUrl);
      expect(uri2.path, '/emby/Videos/item-42/stream');
      expect(uri2.queryParameters['api_key'], 'tok123');
    });

    test('playbackHeaders returns X-Emby-Authorization', () {
      final headers = provider.playbackHeaders;
      expect(headers['X-Emby-Authorization'], contains('Token="tok123"'));
      expect(headers['X-Emby-Authorization'], contains('Client="nxplayer"'));
    });

    test('getPlaybackInfo falls back to item MediaSources on timeout', () async {
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
        if (options.path.contains('/PlaybackInfo')) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
          );
        }
        return ResponseBody.fromString(
          jsonEncode({
            'MediaSources': [
              {'Id': 'src-fallback', 'Name': 'Cached Source'}
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final fallbackProvider = EmbyProvider(
        config: provider.config,
        deviceId: 'dev-uuid-1',
        deviceName: 'Windows',
        dio: dio,
      );

      final info = await fallbackProvider.getPlaybackInfo('item-77');
      expect(info.primarySource!.id, 'src-fallback');
      expect(info.primarySource!.directPlayUrl, contains('MediaSourceId=src-fallback'));
    });

    test('getPlaybackInfo falls back to direct URL if both PlaybackInfo and item detail fail', () async {
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      });

      final fallbackProvider = EmbyProvider(
        config: provider.config,
        deviceId: 'dev-uuid-1',
        deviceName: 'Windows',
        dio: dio,
      );

      final info = await fallbackProvider.getPlaybackInfo('item-88');
      expect(info.primarySource!.id, 'item-88');
      expect(info.primarySource!.directPlayUrl, contains('/emby/Videos/item-88/stream'));
      expect(info.primarySource!.directPlayUrl, contains('static=true'));
    });

    test('parsePlaybackInfo parses MediaSource RunTimeTicks into duration', () {
      final info = provider.parsePlaybackInfo('item-hls', {
        'PlaySessionId': 'sess-hls',
        'MediaSources': [
          {
            'Id': 'src-hls',
            'Name': 'HLS Video',
            'Container': 'hls',
            'RunTimeTicks': 36000000000, // 1 hour
          }
        ],
      });

      expect(info.primarySource!.duration, const Duration(hours: 1));
    });

    test('parsePlaybackInfo falls back to TranscodingUrl when SupportsDirectPlay is false', () {
      final info = provider.parsePlaybackInfo('item-hls-2', {
        'PlaySessionId': 'sess-hls-2',
        'MediaSources': [
          {
            'Id': 'src-hls-2',
            'SupportsDirectPlay': false,
            'TranscodingUrl': '/emby/Videos/item-hls-2/master.m3u8?MediaSourceId=src-hls-2',
          }
        ],
      });

      final uri = Uri.parse(info.primarySource!.directPlayUrl);
      expect(uri.path, '/emby/Videos/item-hls-2/master.m3u8');
      expect(uri.queryParameters['api_key'], 'tok123');
    });

    test('parsePlaybackInfo prefers TranscodingUrl for hls container even when DirectStreamUrl exists', () {
      final info = provider.parsePlaybackInfo('item-hls-3', {
        'PlaySessionId': 'sess-hls-3',
        'MediaSources': [
          {
            'Id': 'src-hls-3',
            'Container': 'hls',
            'SupportsDirectPlay': true,
            'DirectStreamUrl': '/emby/Videos/item-hls-3/stream?static=true',
            'TranscodingUrl': '/emby/Videos/item-hls-3/master.m3u8?MediaSourceId=src-hls-3&PlaySessionId=sess-hls-3',
          }
        ],
      });

      final uri = Uri.parse(info.primarySource!.directPlayUrl);
      expect(uri.path, '/emby/Videos/item-hls-3/master.m3u8');
      expect(uri.queryParameters['api_key'], 'tok123');
    });

    test('parseMediaItem extracts logoUrl, tagline, studios, people, and techInfo badges', () {
      final item = provider.parseMediaItem({
        'Id': 'm-4k',
        'Name': 'Dune: Part Two',
        'Type': 'Movie',
        'Taglines': ['Long live the fighters.'],
        'OfficialRating': 'PG-13',
        'Studios': [
          {'Name': 'Legendary Pictures'},
          {'Name': 'Warner Bros.'},
        ],
        'ImageTags': {
          'Primary': 'p1',
          'Logo': 'l1',
        },
        'People': [
          {
            'Id': 'person-1',
            'Name': 'Denis Villeneuve',
            'Type': 'Director',
            'PrimaryImageTag': 'img1',
          },
          {
            'Id': 'person-2',
            'Name': 'Timothée Chalamet',
            'Role': 'Paul Atreides',
            'Type': 'Actor',
          },
        ],
        'MediaSources': [
          {
            'Container': 'mkv',
            'Bitrate': 68000000,
            'Size': 42000000000,
            'MediaStreams': [
              {
                'Type': 'Video',
                'Width': 3840,
                'Height': 2160,
                'Codec': 'hevc',
                'VideoRangeType': 'HDR10',
              },
              {
                'Type': 'Audio',
                'Codec': 'dts',
                'Channels': 6,
                'IsDefault': true,
              },
            ],
          }
        ],
      });

      expect(item.logoUrl, contains('/Items/m-4k/Images/Logo'));
      expect(item.tagline, 'Long live the fighters.');
      expect(item.officialRating, 'PG-13');
      expect(item.studios, ['Legendary Pictures', 'Warner Bros.']);
      expect(item.people.length, 2);
      expect(item.people.first.isDirector, isTrue);
      expect(item.people.first.imageUrl, contains('/Items/person-1/Images/Primary'));
      expect(item.people.last.role, 'Paul Atreides');
      expect(item.techInfo?.badges, ['4K', 'HDR10', 'HEVC', 'DTS 5.1', 'MKV']);
    });
  });
}
