import 'dart:async';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'core/storage/local_index_store.dart';
import 'core/storage/local_storage.dart';
import 'core/storage/secure_secrets_store.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/device_form.dart';
import 'core/utils/app_logger.dart';
import 'data/ebooks/book_cache_manager.dart';
import 'data/music/music_audio_handler.dart';
import 'data/music/music_catalog_store.dart';
import 'features/app_providers.dart';
import 'features/music/music_playback_providers.dart';
import 'features/router.dart';

Future<void> main() async {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      FlutterError.onError = (details) {
        AppLogger.e(
          'FlutterError',
          details.exceptionAsString(),
          details.exception,
          details.stack,
        );
        FlutterError.presentError(details);
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        AppLogger.e('PlatformError', '未捕获异步异常', error, stack);
        return true;
      };

      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(AppTheme.overlayStyle);
      MediaKit.ensureInitialized();
      await DeviceForm.init();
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
      } catch (e, st) {
        // 桌面 / 测试环境不支持后台音频服务时降级忽略，仅记录日志
        AppLogger.w('Startup', 'AudioService 初始化跳过: $e');
        AppLogger.d('Startup', st.toString());
      }
      final indexStore = await LocalIndexStore.createDefault();
      final storage = await LocalStorage.create(
        secretsStore: SecureSecretsStore(),
        indexStore: indexStore,
      );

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
    },
    (error, stack) {
      AppLogger.e('ZoneError', '未捕获区域异常', error, stack);
    },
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
      scrollBehavior: const CinemaScrollBehavior(),
      routerConfig: router,
    );
  }
}
