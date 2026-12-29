import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/domain/music/lyric_parser.dart';
import 'package:nxplayer/domain/music/music_models.dart';
import 'package:nxplayer/domain/music/music_path_parser.dart';

MusicTrack _track({
  required int fsId,
  String name = '01 - 歌名.flac',
  String path = '/音乐/歌手/专辑/01 - 歌名.flac',
  String format = 'FLAC',
  String? title,
  String? artist,
  String? album,
  String? albumArtist,
  int? trackNo,
  int? discNo,
  int? year,
  int? durationMs,
  int? bitrate,
  int? sampleRate,
  int? bitDepth,
}) {
  return MusicTrack(
    id: MusicTrack.buildId(fsId),
    serverId: 'srv',
    fsId: fsId,
    name: name,
    path: path,
    root: '/音乐',
    size: 1000,
    mtime: 1000,
    format: format,
    title: title,
    artist: artist,
    album: album,
    albumArtist: albumArtist,
    trackNo: trackNo,
    discNo: discNo,
    year: year,
    durationMs: durationMs,
    bitrate: bitrate,
    sampleRate: sampleRate,
    bitDepth: bitDepth,
  );
}

void main() {
  group('音频文件类型判断', () {
    test('识别常见音频扩展名（忽略大小写）', () {
      expect(isSupportedAudioFileName('song.MP3'), isTrue);
      expect(isSupportedAudioFileName('hi-res.FLAC'), isTrue);
      expect(isSupportedAudioFileName('track.wav'), isTrue);
      expect(isSupportedAudioFileName('a.ape'), isTrue);
      expect(isSupportedAudioFileName('a.dsf'), isTrue);
      expect(isSupportedAudioFileName('cover.jpg'), isFalse);
      expect(isSupportedAudioFileName('noext'), isFalse);
      expect(audioExtensionOf('song.MP3'), 'mp3');
    });

    test('去掉扩展名保留原文件名', () {
      expect(stripAudioExtension('01. 七里香.flac'), '01. 七里香');
      expect(stripAudioExtension('noext'), 'noext');
      expect(stripAudioExtension('.hidden'), '.hidden');
    });
  });

  group('parseMusicPath 路径推断', () {
    test('歌手/专辑/曲号标准结构', () {
      final parsed = parseMusicPath(
        path: '/音乐/周杰伦/七里香/01 - 七里香.flac',
        root: '/音乐',
        fileName: '01 - 七里香.flac',
      );
      expect(parsed.title, '七里香');
      expect(parsed.artist, '周杰伦');
      expect(parsed.album, '七里香');
      expect(parsed.trackNo, 1);
      expect(parsed.discNo, isNull);
    });

    test('文件名内含歌手 - 歌名，根目录扁平存放', () {
      final parsed = parseMusicPath(
        path: '/我的音乐/周杰伦 - 晴天.mp3',
        root: '/我的音乐',
        fileName: '周杰伦 - 晴天.mp3',
      );
      expect(parsed.title, '晴天');
      expect(parsed.artist, '周杰伦');
      expect(parsed.album, isNull);
      expect(parsed.trackNo, isNull);
    });

    test('多碟目录与曲号', () {
      final parsed = parseMusicPath(
        path: '/音乐/艺人/专辑/CD2/03 曲目.flac',
        root: '/音乐',
        fileName: '03 曲目.flac',
      );
      expect(parsed.title, '曲目');
      expect(parsed.trackNo, 3);
      expect(parsed.discNo, 2);
      expect(parsed.album, '专辑');
      expect(parsed.artist, '艺人');
    });

    test('文件名中的碟号前缀与点号分隔曲号', () {
      final parsed = parseMusicPath(
        path: '/下载/周杰伦/叶惠美/CD1/CD1 - 01. 以父之名.flac',
        root: '/下载',
        fileName: 'CD1 - 01. 以父之名.flac',
      );
      expect(parsed.discNo, 1);
      expect(parsed.trackNo, 1);
      expect(parsed.title, '以父之名');
      expect(parsed.album, '叶惠美');
      expect(parsed.artist, '周杰伦');
    });

    test('不误伤以数字开头的歌名', () {
      final parsed = parseMusicPath(
        path: '/音乐/7 Years.mp3',
        root: '/音乐',
        fileName: '7 Years.mp3',
      );
      expect(parsed.trackNo, isNull);
      expect(parsed.title, '7 Years');
    });

    test('无根目录时剥离绝对路径前缀', () {
      final parsed = parseMusicPath(
        path: '/随便/某个目录/某人/某专辑/05、某歌.mp3',
        root: '/',
        fileName: '05、某歌.mp3',
      );
      expect(parsed.title, '某歌');
      expect(parsed.trackNo, 5);
      expect(parsed.album, '某专辑');
      expect(parsed.artist, '某人');
    });
  });

  group('parseLrc 歌词解析', () {
    test('解析同步歌词、多时间戳与排序', () {
      const raw = '''
[ti:测试]
[ar:歌手]
[00:02.50]第二行
[00:01.00][00:10.00]第一行
[00:05.000]第三行
''';
      final lyric = parseLrc(raw, source: 'netease');
      expect(lyric.isSynced, isTrue);
      expect(lyric.lines.length, 4);
      expect(lyric.lines[0].text, '第一行');
      expect(lyric.lines[0].time, const Duration(seconds: 1));
      expect(lyric.lines[1].text, '第二行');
      expect(lyric.lines[1].time, const Duration(milliseconds: 2500));
      expect(lyric.lines[2].text, '第三行');
      expect(lyric.lines[2].time, const Duration(seconds: 5));
      expect(lyric.lines[3].text, '第一行');
      expect(lyric.lines[3].time, const Duration(seconds: 10));
      expect(lyric.source, 'netease');
    });

    test('offset 正值让歌词提前', () {
      const raw = '[offset:500]\n[00:10.00]你好\n';
      final lyric = parseLrc(raw);
      expect(lyric.lines.single.time, const Duration(milliseconds: 9500));
    });

    test('翻译歌词按时间戳对齐（允许 ±30ms 误差）', () {
      const raw = '[00:10.00]Hello\n[00:20.00]World\n';
      const trans = '[00:10.02]你好\n[00:20.00]世界\n';
      final lyric = parseLrc(raw, translationRaw: trans);
      expect(lyric.lines[0].translation, '你好');
      expect(lyric.lines[1].translation, '世界');
    });

    test('无时间戳回退为纯文本并去除元信息行', () {
      const raw = '[ti:标题]\n第一行\n第二行\n';
      final lyric = parseLrc(raw);
      expect(lyric.isSynced, isFalse);
      expect(lyric.isEmpty, isFalse);
      expect(lyric.plainText, '第一行\n第二行');
    });

    test('空歌词为空', () {
      final lyric = parseLrc('   \n\n');
      expect(lyric.isEmpty, isTrue);
    });

    test('lineIndexAt 返回当前行下标', () {
      final lyric = parseLrc(
        '[00:01.00]A\n[00:03.00]B\n[00:05.00]C\n',
      );
      expect(lyric.lineIndexAt(const Duration(milliseconds: 500)), -1);
      expect(lyric.lineIndexAt(const Duration(seconds: 1)), 0);
      expect(lyric.lineIndexAt(const Duration(milliseconds: 2999)), 0);
      expect(lyric.lineIndexAt(const Duration(seconds: 3)), 1);
      expect(lyric.lineIndexAt(const Duration(seconds: 30)), 2);
    });

    test('copyWithOffset 整体平移时间轴', () {
      final lyric = parseLrc('[00:01.00]A\n[00:03.00]B\n');
      final shifted = lyric.copyWithOffset(500);
      expect(shifted.lines[0].time, const Duration(milliseconds: 1500));
      expect(shifted.lines[1].time, const Duration(milliseconds: 3500));
      expect(lyric.copyWithOffset(0), same(lyric));
    });

    test('JSON 编解码往返', () {
      final lyric = parseLrc(
        '[00:01.00]Hello\n[00:03.00]World\n',
        translationRaw: '[00:01.00]你好\n',
        source: 'lrclib',
      );
      final decoded = MusicLyric.decode(lyric.encode());
      expect(decoded.lines.length, 2);
      expect(decoded.lines.first.translation, '你好');
      expect(decoded.lines.last.text, 'World');
      expect(decoded.source, 'lrclib');
    });

    test('parseLrcMeta 提取元信息', () {
      final meta = parseLrcMeta('[ti:晴天]\n[ar:周杰伦]\n[al:叶惠美]\n[00:00.00]x');
      expect(meta['ti'], '晴天');
      expect(meta['ar'], '周杰伦');
      expect(meta['al'], '叶惠美');
    });
  });

  group('曲目模型与聚合', () {
    test('封面与显示名兜底', () {
      final track = _track(fsId: 1, name: '01 - 七里香.flac', artist: '周杰伦');
      expect(track.displayTitle, '01 - 七里香');
      expect(track.displayArtist, '周杰伦');
      expect(track.displayAlbum, '专辑');
      expect(track.qualityLabel, 'FLAC');
    });

    test('音质徽章', () {
      expect(
        _track(fsId: 1, bitDepth: 24).qualityLabel,
        'Hi-Res',
      );
      expect(
        _track(fsId: 1, format: 'MP3', bitrate: 320000).qualityLabel,
        'MP3 320K',
      );
      expect(_track(fsId: 1, format: 'MP3', bitrate: 128000).qualityLabel, 'MP3');
      expect(
        _track(fsId: 1, format: 'WAV', sampleRate: 96000).qualityLabel,
        'Hi-Res WAV',
      );
    });

    test('专辑键：有标签按艺人归一化，否则按目录', () {
      final tagged = musicAlbumKey(
        path: '/音乐/a/b/1.flac',
        album: 'Fantasy',
        artist: 'Jay',
      );
      final taggedDifferentDir = musicAlbumKey(
        path: '/其他目录/2.flac',
        album: 'Fantasy  ',
        artist: 'jay',
      );
      expect(tagged, taggedDifferentDir);
      final untagged = musicAlbumKey(path: '/音乐/周杰伦/七里香/1.flac');
      expect(untagged, 'dir:/音乐/周杰伦/七里香');
    });

    test('buildMusicAlbums 按碟号与曲号排序', () {
      final tracks = [
        _track(fsId: 3, trackNo: 3, album: '七里香', artist: '周杰伦'),
        _track(fsId: 1, trackNo: 1, album: '七里香', artist: '周杰伦'),
        _track(fsId: 5, trackNo: 2, discNo: 2, album: '七里香', artist: '周杰伦'),
        _track(fsId: 2, trackNo: 2, discNo: 1, album: '七里香', artist: '周杰伦'),
      ];
      final albums = buildMusicAlbums(tracks);
      expect(albums.length, 1);
      expect(
        albums.single.tracks.map((t) => t.fsId).toList(),
        [1, 2, 3, 5],
      );
      expect(albums.single.artist, '周杰伦');
    });

    test('buildMusicArtists 未知歌手排在最后', () {
      final tracks = [
        _track(fsId: 1, artist: null),
        _track(fsId: 2, artist: '周杰伦', album: '七里香'),
      ];
      final albums = buildMusicAlbums(tracks);
      final artists = buildMusicArtists(tracks, albums);
      expect(artists.map((a) => a.name).toList(), ['周杰伦', '未知歌手']);
      expect(artists.first.albums.length, 1);
    });

    test('MusicTrack JSON 往返保留元数据', () {
      final track = _track(
        fsId: 9,
        title: '七里香',
        artist: '周杰伦',
        album: '七里香',
        trackNo: 1,
        year: 2004,
        durationMs: 299000,
        bitDepth: 24,
        sampleRate: 96000,
      ).copyWith(lyricSource: 'netease', coverSource: 'qq', manualOverride: true);
      final decoded = MusicTrack.fromJson(track.toJson());
      expect(decoded.title, '七里香');
      expect(decoded.artist, '周杰伦');
      expect(decoded.year, 2004);
      expect(decoded.duration, const Duration(milliseconds: 299000));
      expect(decoded.lyricSource, 'netease');
      expect(decoded.coverSource, 'qq');
      expect(decoded.manualOverride, isTrue);
      expect(decoded.copyWith(clearLyricSource: true).lyricSource, isNull);
    });

    test('MusicCatalogCache 过滤无效曲目', () {
      final cache = MusicCatalogCache(
        scannedAtMs: 1,
        roots: const ['/音乐'],
        tracks: [
          _track(fsId: 1),
          MusicTrack.fromJson(const {'id': '', 'fsId': 0}),
        ],
      );
      final decoded = MusicCatalogCache.fromJson(cache.toJson());
      expect(decoded.tracks.length, 1);
      expect(decoded.roots, ['/音乐']);
    });
  });

  group('用户数据与设置持久化', () {
    test('MusicUserData JSON 往返', () {
      final data = MusicUserData(
        favoriteIds: const {'mt_1', 'mt_2'},
        playlists: [
          MusicPlaylist(
            id: 'pl_1',
            name: '通勤',
            trackIds: const ['mt_1'],
            createdAtMs: 10,
            updatedAtMs: 10,
          ),
        ],
        lastPlayedAtMs: const {'mt_1': 123},
        playCounts: const {'mt_1': 3},
        recentIds: const ['mt_1', 'mt_2'],
        pinnedCacheIds: const {'mt_2'},
        queueIds: const ['mt_1', 'mt_2'],
        currentTrackId: 'mt_2',
        positionMs: 5000,
        shuffle: true,
        repeat: MusicRepeatMode.one,
      );
      final decoded = MusicUserData.fromJson(data.toJson());
      expect(decoded.favoriteIds, {'mt_1', 'mt_2'});
      expect(decoded.playlists.single.name, '通勤');
      expect(decoded.playlists.single.trackIds, ['mt_1']);
      expect(decoded.recentIds, ['mt_1', 'mt_2']);
      expect(decoded.pinnedCacheIds, {'mt_2'});
      expect(decoded.currentTrackId, 'mt_2');
      expect(decoded.repeat, MusicRepeatMode.one);
      expect(decoded.playCounts['mt_1'], 3);
    });

    test('MusicPlaylist copyWith 更新时间与曲目', () {
      const playlist = MusicPlaylist(
        id: 'pl',
        name: 'old',
        trackIds: ['mt_1'],
        createdAtMs: 1,
        updatedAtMs: 1,
      );
      final next = playlist.copyWith(name: 'new', trackIds: ['mt_1', 'mt_2'], updatedAtMs: 2);
      expect(next.id, 'pl');
      expect(next.name, 'new');
      expect(next.trackIds, ['mt_1', 'mt_2']);
      expect(next.createdAtMs, 1);
      expect(next.updatedAtMs, 2);
    });

    test('MusicSettings 默认值与容错解析', () {
      const defaults = MusicSettings.defaults;
      expect(defaults.cacheOnPlay, isTrue);
      expect(defaults.cacheMaxBytes, 1024 * 1024 * 1024);
      expect(defaults.lyricFontSize, 20);
      expect(defaults.lyricOffsetMs, 0);
      final decoded = MusicSettings.fromJson(const {
        'cacheOnPlay': false,
        'sourceQq': false,
        'lyricFontSize': 24,
        'lyricOffsetMs': -300,
      });
      expect(decoded.cacheOnPlay, isFalse);
      expect(decoded.sourceNetease, isTrue);
      expect(decoded.sourceQq, isFalse);
      expect(decoded.lyricFontSize, 24);
      expect(decoded.lyricOffsetMs, -300);
      expect(decoded.cacheMaxBytes, defaults.cacheMaxBytes);
    });

    test('MusicPlaybackSnapshot JSON 往返', () {
      const snap = MusicPlaybackSnapshot(
        queueIds: ['mt_1', 'mt_2'],
        currentTrackId: 'mt_1',
        positionMs: 42000,
        shuffle: true,
        repeat: MusicRepeatMode.off,
      );
      final decoded = MusicPlaybackSnapshot.fromJson(snap.toJson());
      expect(decoded.queueIds, ['mt_1', 'mt_2']);
      expect(decoded.currentTrackId, 'mt_1');
      expect(decoded.positionMs, 42000);
      expect(decoded.shuffle, isTrue);
      expect(decoded.repeat, MusicRepeatMode.off);
    });
  });
}
