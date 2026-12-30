import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/hls_key_store.dart';
import 'package:nxplayer/data/baidupan/baidu_catalog.dart';
import 'package:nxplayer/data/baidupan/local_hls_proxy.dart';

void main() {
  const sampleM3u8 = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:180
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-PLAYLIST-TYPE:VOD
#EXT-X-KEY:METHOD=AES-128,URI="http://192.168.2.99/m3u8_keys/master.key",IV=0x5f7fcac54c3174fd1ca576ac83fdc5cc
#EXTINF:180.180000,
seg_0000.ts
#EXTINF:180.180000,
seg_0001.ts
#EXTINF:19.085733,
seg_0002.ts
#EXT-X-ENDLIST
''';

  test('HlsKeyStore.parseHexKey 正确校验并解析 16 字节 AES-128 密钥', () {
    final parsed = HlsKeyStore.parseHexKey(
      '0x00112233 44556677:8899aabb-ccddeeff',
    );
    expect(parsed, isNotNull);
    expect(parsed!.length, 16);
    expect(parsed.first, 0x00);
    expect(parsed.last, 0xff);

    expect(HlsKeyStore.parseHexKey('too_short'), isNull);
    expect(HlsKeyStore.parseHexKey('zz112233445566778899aabbccddeeff'), isNull);
  });

  test('rewriteBaiduHlsPlaylist 重写 KEY URI 与分片 URI 并保留 IV', () {
    final segs = extractHlsSegments(sampleM3u8);
    expect(segs, ['seg_0000.ts', 'seg_0001.ts', 'seg_0002.ts']);

    final rewritten = rewriteBaiduHlsPlaylist(
      content: sampleM3u8,
      keyUrl: 'http://127.0.0.1:12345/hls/key/s1',
      segmentUrlBuilder: (seg) => 'http://127.0.0.1:12345/hls/seg/s1/$seg',
    );

    expect(
      rewritten,
      contains(
        '#EXT-X-KEY:METHOD=AES-128,URI="http://127.0.0.1:12345/hls/key/s1",IV=0x5f7fcac54c3174fd1ca576ac83fdc5cc',
      ),
    );
    expect(rewritten, contains('http://127.0.0.1:12345/hls/seg/s1/seg_0000.ts'));
    expect(rewritten, contains('http://127.0.0.1:12345/hls/seg/s1/seg_0002.ts'));
    expect(rewritten, contains('#EXT-X-PLAYLIST-TYPE:VOD'));
    expect(rewritten, contains('#EXT-X-ENDLIST'));
  });

  test('LocalHlsProxy 能返回重写后的 playlist 与 16 字节本地密钥', () async {
    final proxy = LocalHlsProxy();
    addTearDown(proxy.dispose);

    final dummyKey = Uint8List.fromList(List<int>.generate(16, (i) => i));
    final playlistUrl = await proxy.registerSession(
      rawPlaylist: sampleM3u8,
      fsIdBySegmentName: {
        'seg_0000.ts': 100,
        'seg_0001.ts': 101,
        'seg_0002.ts': 102,
      },
      dlinksByFsId: const {},
      fetchDlinksBatch: (_) async => const {},
      ensureToken: () async => 'dummy',
      keyBytes: dummyKey,
    );

    final http = HttpClient();
    addTearDown(() => http.close(force: true));

    final pReq = await http.getUrl(Uri.parse(playlistUrl));
    final pRes = await pReq.close();
    expect(pRes.statusCode, 200);
    final body = await pRes.transform(const SystemEncoding().decoder).join();
    expect(body, contains('/hls/seg/'));
    expect(body, contains('/hls/key/'));
    expect(body, contains('/100'));

    final keyMatch = RegExp(r'URI="([^"]+)"').firstMatch(body)!;
    final kReq = await http.getUrl(Uri.parse(keyMatch.group(1)!));
    final kRes = await kReq.close();
    expect(kRes.statusCode, 200);
    final keyBytes = await kRes.fold<List<int>>([], (a, b) => a..addAll(b));
    expect(keyBytes, dummyKey);
  });

  test('resolveHlsTitleFromPath 遇到 media_<hex> 不再向上误取 cloud_upload', () {
    expect(
      resolveHlsTitleFromPath(
        '/data/cloud_upload/media_1d2362d7e86c/index.m3u8',
        root: '/data',
      ),
      isNull,
    );
    expect(
      resolveHlsTitleFromPath(
        '/影视/ADN-796/hls/index.m3u8',
        root: '/影视',
      ),
      'ADN-796',
    );
  });

  test('pickBestHlsVariantRef 正确从 master.m3u8 解析 index.m3u8', () {
    const master = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=9721813,AVERAGE-BANDWIDTH=8453751,RESOLUTION=1920x1080
index.m3u8
''';
    expect(pickBestHlsVariantRef(master), 'index.m3u8');
  });
}
