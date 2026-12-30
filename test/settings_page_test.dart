import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/local_storage.dart';
import 'package:nxplayer/domain/models/player_settings.dart';
import 'package:nxplayer/features/app_providers.dart';
import 'package:nxplayer/features/ebooks/ebook_providers.dart';
import 'package:nxplayer/features/settings/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorage.create();
    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(storage),
        appVersionProvider.overrideWith((ref) async => '1.0.0 (1)'),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('设置主页只展示分类入口，不再平铺全部设置项', (tester) async {
    await pumpSettings(tester);

    expect(find.text('播放设置'), findsOneWidget);
    expect(find.text('阅读设置'), findsOneWidget);
    expect(find.text('刮削与元数据'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('播放内核与硬解码'), findsNothing);
    expect(find.text('网络预读缓存大小'), findsNothing);
    expect(find.text('TMDB API Key'), findsNothing);
  });

  testWidgets('播放设置子页面可切换硬解码与缓存大小', (tester) async {
    final container = await pumpSettings(tester);

    await tester.tap(find.text('播放设置'));
    await tester.pumpAndSettle();
    expect(find.text('播放内核与硬解码'), findsOneWidget);
    expect(find.text('网络预读缓存大小'), findsOneWidget);

    await tester.tap(find.text('软件解码（CPU）'));
    await tester.pumpAndSettle();
    expect(
      container.read(playerSettingsProvider).hwDecMode,
      HwDecMode.software,
    );

    await tester.tap(find.text('网络预读缓存大小'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('128 MB'));
    await tester.pumpAndSettle();
    expect(container.read(playerSettingsProvider).cacheSizeMb, 128);
  });

  testWidgets('阅读设置子页面可修改排版与漫画选项', (tester) async {
    final container = await pumpSettings(tester);

    await tester.tap(find.text('阅读设置'));
    await tester.pumpAndSettle();
    expect(find.text('文字排版'), findsOneWidget);
    expect(find.text('漫画阅读'), findsOneWidget);

    // 第一个开关为「衬线字体」
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(container.read(readerSettingsProvider).textSerif, isFalse);

    await tester.tap(find.text('翻页模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('双页'));
    await tester.pumpAndSettle();
    expect(
      container.read(readerSettingsProvider).comicMode.label,
      '双页',
    );
  });

  testWidgets('刮削与元数据、关于分别进入独立子页面', (tester) async {
    await pumpSettings(tester);

    await tester.tap(find.text('刮削与元数据'));
    await tester.pumpAndSettle();
    expect(find.text('TMDB API Key'), findsOneWidget);
    expect(find.text('重新刮削全部'), findsOneWidget);
    expect(find.text('清除刮削缓存'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未获 TMDB 认可'), findsOneWidget);
    expect(find.textContaining('LRCLIB'), findsOneWidget);
    expect(find.textContaining('版本 1.0.0 (1)'), findsOneWidget);
    expect(find.text('开源许可'), findsOneWidget);
    expect(find.text('复制诊断日志'), findsOneWidget);
  });
}
