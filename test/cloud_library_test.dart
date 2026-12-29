import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/local_storage.dart';
import 'package:nxplayer/domain/models/cloud_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('cloud_library', () {
    test('路径规范化与目录判断', () {
      expect(normalizeCloudPath(' /媒体//电影/ '), '/媒体/电影');
      expect(normalizeCloudPath('媒体/电影'), '/媒体/电影');
      expect(normalizeCloudPath(''), '/');
      expect(normalizeCloudPath('/'), '/');
      expect(cloudPathBasename('/媒体/电影'), '电影');
      expect(cloudPathBasename('/'), '网盘根目录');
      expect(cloudPathUnderRoot('/媒体/电影', '/媒体'), isTrue);
      expect(cloudPathUnderRoot('/媒体/电影', '/'), isTrue);
      expect(cloudPathUnderRoot('/媒体2/电影', '/媒体'), isFalse);
    });

    test('根目录列表去重并移除被父目录覆盖的子目录', () {
      expect(normalizeCloudRootPaths(['/媒体/', '/媒体/电影', '/漫画']).toSet(), {
        '/媒体',
        '/漫画',
      });
      expect(normalizeCloudRootPaths(['/资源', '/']), ['/']);
      expect(normalizeCloudRootPaths(const []), isEmpty);
    });

    test('按目录名猜测媒体类型', () {
      expect(guessCloudMediaType('电影'), CloudMediaType.video);
      expect(guessCloudMediaType('TV Shows'), CloudMediaType.video);
      expect(guessCloudMediaType('动漫'), CloudMediaType.video);
      expect(guessCloudMediaType('电子书'), CloudMediaType.ebook);
      expect(guessCloudMediaType('漫画'), CloudMediaType.ebook);
      expect(guessCloudMediaType('My Books'), CloudMediaType.ebook);
      expect(guessCloudMediaType('音乐'), CloudMediaType.music);
      expect(guessCloudMediaType('My Music'), CloudMediaType.music);
      expect(guessCloudMediaType('学习资料'), CloudMediaType.mixed);
      expect(guessCloudMediaType(''), CloudMediaType.mixed);
    });

    test('归一化去重与按类型解析扫描根目录', () {
      final libs = normalizeCloudLibraries([
        const CloudLibrary(name: '', path: '/影视/', type: CloudMediaType.video),
        const CloudLibrary(name: '重复', path: '/影视', type: CloudMediaType.ebook),
        const CloudLibrary(name: '书库', path: '/电子书', type: CloudMediaType.ebook),
        const CloudLibrary(name: '综合', path: '/综合', type: CloudMediaType.mixed),
        const CloudLibrary(name: '音乐', path: '/音乐', type: CloudMediaType.music),
      ]);
      expect(
        libs.map((e) => e.path).toList(),
        ['/影视', '/电子书', '/综合', '/音乐'],
      );
      expect(libs.first.name, '影视');
      expect(
        mediaLibraryRoots(libs, CloudMediaType.video).toSet(),
        {'/影视', '/综合'},
      );
      expect(
        mediaLibraryRoots(libs, CloudMediaType.ebook).toSet(),
        {'/电子书', '/综合'},
      );
      expect(
        mediaLibraryRoots(libs, CloudMediaType.music).toSet(),
        {'/综合', '/音乐'},
      );
    });

    test('从授权目录生成默认媒体库并过滤超出授权范围的目录', () {
      final auto = librariesFromAuthorizedPaths([
        '/电影/',
        '/漫画',
        '/我的资源',
        '/音乐',
      ]);
      expect(
        {for (final l in auto) l.path: l.type},
        {
          '/电影': CloudMediaType.video,
          '/漫画': CloudMediaType.ebook,
          '/我的资源': CloudMediaType.mixed,
          '/音乐': CloudMediaType.music,
        },
      );

      final scoped = filterCloudLibrariesUnderRoots(auto, ['/电影', '/漫画']);
      expect(scoped.map((e) => e.path).toSet(), {'/电影', '/漫画'});
      expect(filterCloudLibrariesUnderRoots(auto, ['/']).length, auto.length);
    });

    test('JSON 序列化与缺省字段容错', () {
      const lib = CloudLibrary(
        name: '电影',
        path: '/电影',
        type: CloudMediaType.video,
      );
      expect(CloudLibrary.fromJson(lib.toJson()), lib);

      final fallback = CloudLibrary.fromJson({'path': '/x'});
      expect(fallback.name, 'x');
      expect(fallback.type, CloudMediaType.mixed);
    });
  });

  group('LocalStorage cloud libraries', () {
    test('按服务器隔离读写与清除媒体库', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await LocalStorage.create();
      expect(storage.loadCloudLibraries('s1'), isEmpty);

      await storage.saveCloudLibraries('s1', [
        const CloudLibrary(name: '电影', path: '/电影/', type: CloudMediaType.video),
        const CloudLibrary(name: '漫画', path: '/漫画', type: CloudMediaType.ebook),
      ]);
      final loaded = storage.loadCloudLibraries('s1');
      expect(loaded.length, 2);
      expect(loaded.first.path, '/电影');
      expect(storage.loadCloudLibraries('s2'), isEmpty);

      await storage.clearCloudLibraries('s1');
      expect(storage.loadCloudLibraries('s1'), isEmpty);
    });

    test('损坏数据回退为空列表', () async {
      SharedPreferences.setMockInitialValues({
        'nxplayer_cloud_libraries_s1': 'not json',
      });
      final storage = await LocalStorage.create();
      expect(storage.loadCloudLibraries('s1'), isEmpty);
    });
  });
}
