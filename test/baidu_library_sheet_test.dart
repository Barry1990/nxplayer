import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/local_storage.dart';
import 'package:nxplayer/domain/models/server_config.dart';
import 'package:nxplayer/features/app_providers.dart';
import 'package:nxplayer/features/baidu/baidu_library_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('媒体库目录弹层：从授权目录导入、移除并保存返回', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorage.create();
    final server = ServerConfig(
      id: 'baidu-test',
      name: '百度网盘',
      type: ServerType.baiduPan,
      url: 'pan.baidu.com',
      username: 'user',
      userId: 'uk-1',
      accessToken: '',
      createdAt: DateTime.utc(2026, 1, 1),
      authorizedPaths: const ['/电影', '/漫画'],
    );
    bool? result;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [localStorageProvider.overrideWithValue(storage)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => BaiduLibrarySheet(server: server),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('尚未配置媒体库'), findsOneWidget);

    await tester.tap(find.text('按目录名从授权目录导入'));
    await tester.pumpAndSettle();
    expect(find.text('电影'), findsOneWidget);
    expect(find.text('漫画'), findsOneWidget);
    expect(
      storage.loadCloudLibraries(server.id).map((e) => e.path).toSet(),
      {'/电影', '/漫画'},
    );

    await tester.tap(find.byTooltip('移除').first);
    await tester.pumpAndSettle();
    expect(storage.loadCloudLibraries(server.id).length, 1);

    await tester.tap(find.text('保存并扫描'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('添加目录进入目录浏览视图', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorage.create();
    final server = ServerConfig(
      id: 'baidu-test-browse',
      name: '百度网盘',
      type: ServerType.baiduPan,
      url: 'pan.baidu.com',
      username: 'user',
      userId: 'uk-1',
      accessToken: '',
      createdAt: DateTime.utc(2026, 1, 1),
      authorizedPaths: const ['/电影'],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [localStorageProvider.overrideWithValue(storage)],
        child: MaterialApp(
          home: Scaffold(
            body: BaiduLibrarySheet(server: server),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('添加目录'));
    await tester.pump();
    expect(find.text('选择网盘目录'), findsOneWidget);
    expect(find.text('绑定当前目录'), findsOneWidget);
    expect(find.text('/电影'), findsOneWidget);
  });

  testWidgets('小屏设备类型选择弹层不溢出并可完成绑定', (tester) async {
    tester.view.physicalSize = const Size(360, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // 安全存储未配置令牌：目录读取会快速失败并保持可绑定状态
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        null,
      );
    });
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorage.create();
    final server = ServerConfig(
      id: 'baidu-test-small',
      name: '百度网盘',
      type: ServerType.baiduPan,
      url: 'pan.baidu.com',
      username: 'user',
      userId: 'uk-1',
      accessToken: '',
      createdAt: DateTime.utc(2026, 1, 1),
      authorizedPaths: const ['/电影'],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [localStorageProvider.overrideWithValue(storage)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => BaiduLibrarySheet(server: server),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加目录'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('绑定当前目录'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('选择媒体类型'), findsOneWidget);
    expect(find.text('推荐'), findsOneWidget);

    await tester.tap(find.text('电子书'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('媒体库目录'), findsOneWidget);
    final saved = storage.loadCloudLibraries(server.id);
    expect(saved.single.path, '/电影');
    expect(saved.single.type.label, '电子书');
  });
}
