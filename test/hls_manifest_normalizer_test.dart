import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/data/player_mpv/hls_manifest_normalizer.dart';

void main() {
  group('HlsManifestNormalizer.isPotentialHls', () {
    test('detects hls by container, url, or tiny manifest size', () {
      expect(
        HlsManifestNormalizer.isPotentialHls(
          url: 'http://nas:8096/Videos/1/stream?static=true',
          container: 'hls',
        ),
        isTrue,
      );
      expect(
        HlsManifestNormalizer.isPotentialHls(
          url: 'http://nas:8096/videos/index.m3u8?api_key=abc',
        ),
        isTrue,
      );
      expect(
        HlsManifestNormalizer.isPotentialHls(
          url: 'http://nas:8096/Videos/1/stream?static=true',
          sizeBytes: 12000,
        ),
        isTrue,
      );
      expect(
        HlsManifestNormalizer.isPotentialHls(
          url: 'http://nas:8096/Videos/1/stream?static=true',
          container: 'mkv',
          sizeBytes: 20 * 1024 * 1024 * 1024,
        ),
        isFalse,
      );
    });
  });

  group('HlsManifestNormalizer.normalizeMediaPlaylist', () {
    test('injects VOD type, appends ENDLIST, and resolves relative URIs with same-origin api_key', () {
      const playlist = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:10
#EXT-X-KEY:METHOD=AES-128,URI="enc.key"
#EXT-X-MAP:URI="init.mp4"
#EXTINF:10.0,
seg_0001.ts
#EXTINF:10.0,
https://cdn.other.example/seg_0002.ts?sig=xyz
''';
      final baseUri = Uri.parse(
        'https://media.example.com/emby/videos/123/index.m3u8?api_key=secret123',
      );

      final result = HlsManifestNormalizer.normalizeMediaPlaylist(
        content: playlist,
        baseUri: baseUri,
      );

      expect(result, contains('#EXT-X-PLAYLIST-TYPE:VOD'));
      expect(result.trimRight(), endsWith('#EXT-X-ENDLIST'));
      expect(
        result,
        contains(
          'URI="https://media.example.com/emby/videos/123/enc.key?api_key=secret123"',
        ),
      );
      expect(
        result,
        contains(
          'URI="https://media.example.com/emby/videos/123/init.mp4?api_key=secret123"',
        ),
      );
      expect(
        result,
        contains(
          'https://media.example.com/emby/videos/123/seg_0001.ts?api_key=secret123',
        ),
      );
      // 外链 CDN 不应泄漏 api_key
      expect(
        result,
        contains('https://cdn.other.example/seg_0002.ts?sig=xyz'),
      );
      expect(
        result,
        isNot(contains('cdn.other.example/seg_0002.ts?sig=xyz&api_key=')),
      );
    });

    test('replaces EVENT playlist type with VOD and does not duplicate ENDLIST', () {
      const playlist = '''
#EXTM3U
#EXT-X-PLAYLIST-TYPE:EVENT
#EXTINF:6.0,
001.ts
#EXT-X-ENDLIST
''';
      final result = HlsManifestNormalizer.normalizeMediaPlaylist(
        content: playlist,
        baseUri: Uri.parse('http://localhost:8096/v/index.m3u8'),
      );

      expect(result, contains('#EXT-X-PLAYLIST-TYPE:VOD'));
      expect(result, isNot(contains('#EXT-X-PLAYLIST-TYPE:EVENT')));
      expect(RegExp('#EXT-X-ENDLIST').allMatches(result).length, 1);
    });

    test('injects VERSION and TARGETDURATION computed from max EXTINF when missing', () {
      const playlist = '''
#EXTM3U
#EXTINF:12.4,
seg1.ts
#EXTINF:24.1,
seg2.ts
''';
      final result = HlsManifestNormalizer.normalizeMediaPlaylist(
        content: playlist,
        baseUri: Uri.parse('http://localhost:8096/v/index.m3u8'),
      );

      expect(result, contains('#EXT-X-VERSION:3'));
      expect(result, contains('#EXT-X-TARGETDURATION:25'));
      expect(result, contains('#EXT-X-PLAYLIST-TYPE:VOD'));
      expect(result.trimRight(), endsWith('#EXT-X-ENDLIST'));
    });
  });

  group('HlsManifestNormalizer.selectBestVariantUrl', () {
    test('picks variant with highest BANDWIDTH', () {
      const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=640x360
360p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080
1080p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
720p/index.m3u8
''';
      final url = HlsManifestNormalizer.selectBestVariantUrl(
        masterContent: master,
        baseUri: Uri.parse('https://media.example.com/hls/master.m3u8?api_key=tok'),
      );

      expect(
        url,
        'https://media.example.com/hls/1080p/index.m3u8?api_key=tok',
      );
    });
  });
}
