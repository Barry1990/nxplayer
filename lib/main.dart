import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'core/storage/local_storage.dart';
import 'core/theme/app_theme.dart';
import 'data/ebooks/book_cache_manager.dart';
import 'data/music/music_audio_handler.dart';
import 'data/music/music_catalog_store.dart';
import 'features/app_providers.dart';
import 'features/music/music_playback_providers.dart';
import 'features/router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(AppTheme.overlayStyle);
  MediaKit.ensureInitialized();
  await BookCacheManager.ensureInitialized();
  await MusicCatalogStore.ensureInitialized();
  MusicAudioHandler? audioHandler;
  try {
    audioHandler = await AudioService.init<MusicAudioHandler>(
      builder: () => MusicAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.nxplayer.nxplayer.music',
        androidNotificationChannelName: '音乐播放',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  } catch (_) {
    // 桌面 / 测试环境不支持后台音频服务时忽略
  }
  final storage = await LocalStorage.create();

  runApp(
    ProviderScope(
      overrides: [
        localStorageProvider.overrideWithValue(storage),
        if (audioHandler != null)
          musicAudioHandlerProvider.overrideWithValue(audioHandler),
      ],
      child: const NxPlayerApp(),
    ),
  );
}

class NxPlayerApp extends ConsumerWidget {
  const NxPlayerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'nxplayer',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      routerConfig: router,
    );
  }
}
