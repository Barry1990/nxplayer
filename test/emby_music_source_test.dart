import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/data/music/emby_music_source.dart';
import 'package:nxplayer/domain/models/server_config.dart';

class _StubAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _StubAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

void main() {
  final server = ServerConfig(
    id: 'emby_m1',
    name: 'Home Emby',
    type: ServerType.emby,
    url: 'http://192.168.1.20:8096/',
    username: 'barry',
    userId: 'user_1',
    accessToken: 'tok_abc',
    createdAt: DateTime(2026, 1, 1),
  );

  test('scanAudioPage 解析 Emby Audio 列表、虚拟路径与时长码率', () async {
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((options) async {
      expect(options.path, 'http://192.168.1.20:8096/Users/user_1/Items');
      expect(options.queryParameters['IncludeItemTypes'], 'Audio');
      return ResponseBody.fromString(
        jsonEncode({
          'TotalRecordCount': 2,
          'Items': [
            {
              'Id': '1024',
              'Name': '夜曲',
              'AlbumArtist': '周杰伦',
              'Album': '十一月的萧邦',
              'Path': '/music/jay/01 - 夜曲.flac',
              'RunTimeTicks': 2270000000,
              'DateCreated': '2026-01-02T00:00:00.000Z',
              'MediaSources': [
                {'Container': 'flac', 'Size': 25000000, 'Bitrate': 880000},
              ],
            },
          ],
        }),
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
    });

    final source = EmbyMusicSource(config: server, dio: dio);
    final page = await source.scanAudioPage(root: '/', start: 0, limit: 1);

    expect(page.files.length, 1);
    expect(page.hasMore, isTrue);
    expect(page.nextStart, 1);
    final f = page.files.single;
    expect(f.fsId, 1024);
    expect(f.name, '01 - 夜曲.flac');
    expect(f.path, '/周杰伦/十一月的萧邦/01 - 夜曲.flac');
    expect(f.size, 25000000);

    final metas = await source.probeFileMetas([1024]);
    expect(metas[1024]?.durationMs, 227000);
    expect(metas[1024]?.bitrate, 880000);

    final grant = await source.resolveDlink(1024);
    expect(
      grant?.url,
      'http://192.168.1.20:8096/Audio/1024/stream?static=true&api_key=tok_abc',
    );
  });

  test('stableEmbyFsId 兼容数字与非数字 ID', () {
    expect(stableEmbyFsId('42'), 42);
    final guidHash = stableEmbyFsId('a1b2c3d4-e5f6');
    expect(guidHash, greaterThan(0));
    expect(stableEmbyFsId('a1b2c3d4-e5f6'), guidHash);
  });
}
