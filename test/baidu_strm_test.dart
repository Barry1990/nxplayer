import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/data/baidupan/baidu_catalog.dart';
import 'package:nxplayer/domain/models/cloud_library.dart';

void main() {
  test('CloudMediaType.strm 正确识别并与 mixed 隔离', () {
    expect(guessCloudMediaType('emby_strm'), CloudMediaType.strm);
    expect(CloudMediaType.fromName('strm'), CloudMediaType.strm);

    const mixed = CloudLibrary(
      name: '综合',
      path: '/data',
      type: CloudMediaType.mixed,
    );
    expect(mixed.covers(CloudMediaType.video), isTrue);
    expect(mixed.covers(CloudMediaType.strm), isFalse);

    const strm = CloudLibrary(
      name: 'STRM',
      path: '/qnap/data/emby_local',
      type: CloudMediaType.strm,
    );
    expect(strm.covers(CloudMediaType.strm), isTrue);
    expect(strm.covers(CloudMediaType.video), isFalse);
  });

  test('BaiduVideoRecord 支持持久化 targetRef 并用 .strm 文件名作为番号标题', () {
    const rec = BaiduVideoRecord(
      fsId: 777,
      path: '/qnap/data/emby_local/ADN-796.strm',
      name: 'ADN-796.strm',
      root: '/qnap/data/emby_local',
      size: 64,
      mtime: 1700000000,
      targetRef: 'http://192.168.2.99:8098/media_1d2362d7e86c/master.m3u8',
    );
    final restored = BaiduVideoRecord.fromJson(rec.toJson());
    expect(restored.targetRef, rec.targetRef);

    final index = BaiduCatalogIndex.build(
      videos: [restored],
      configuredRoots: const ['/qnap/data/emby_local'],
    );
    final item = buildBaiduMovieItem(index.allMovies.single, const {});
    expect(item.name, 'ADN-796');
  });
}
