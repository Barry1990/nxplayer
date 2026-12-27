import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/domain/models/media_item.dart';
import 'package:nxplayer/domain/models/player_settings.dart';
import 'package:nxplayer/domain/models/server_config.dart';

void main() {
  group('ServerConfig', () {
    test('JSON round-trip preserves all fields', () {
      final createdAt = DateTime.utc(2026, 12, 27, 14, 0);
      final config = ServerConfig(
        id: 'srv-1',
        name: '家庭 Emby',
        type: ServerType.emby,
        url: 'http://192.168.1.10:8096',
        username: 'admin',
        userId: 'user-123',
        accessToken: 'token-xyz',
        createdAt: createdAt,
      );

      final json = config.toJson();
      final decoded = ServerConfig.fromJson(json);

      expect(decoded, equals(config));
      expect(decoded.isAuthenticated, isTrue);
    });

    test('isAuthenticated is false when token or userId is empty', () {
      final config = ServerConfig(
        id: 'srv-2',
        name: 'Test',
        type: ServerType.emby,
        url: 'http://localhost:8096',
        username: 'alice',
        userId: '',
        accessToken: '',
        createdAt: DateTime.utc(2026, 1, 1),
      );

      expect(config.isAuthenticated, isFalse);
    });
  });

  group('PlayerSettings', () {
    test('JSON round-trip preserves settings and mpv hwdec mapping', () {
      const settings = PlayerSettings(
        hwDecMode: HwDecMode.autoCopySafe,
        cacheSizeMb: 128,
        defaultSpeed: 1.5,
      );

      final decoded = PlayerSettings.fromJson(settings.toJson());
      expect(decoded, equals(settings));
      expect(decoded.hwDecMode.mpvValue, 'auto-copy-safe');
      expect(HwDecMode.autoSafe.mpvValue, 'auto-safe');
      expect(HwDecMode.software.mpvValue, 'no');
    });

    test('fromJson clamps out-of-range cache and speed', () {
      final decoded = PlayerSettings.fromJson({
        'hwDecMode': 'unknown_mode',
        'cacheSizeMb': 9999,
        'defaultSpeed': 0.1,
      });

      expect(decoded.hwDecMode, HwDecMode.autoSafe);
      expect(decoded.cacheSizeMb, 512);
      expect(decoded.defaultSpeed, 0.5);
    });
  });

  group('MediaItem', () {
    test('shouldResume returns true only between 5s and 95%', () {
      const shortPos = MediaItem(
        id: '1',
        name: 'Movie',
        type: MediaType.movie,
        runTimeTicks: 6000000000, // 10 min
        playbackPositionTicks: 20000000, // 2s
      );
      expect(shortPos.shouldResume, isFalse);

      const midPos = MediaItem(
        id: '2',
        name: 'Movie',
        type: MediaType.movie,
        runTimeTicks: 6000000000, // 10 min
        playbackPositionTicks: 3000000000, // 5 min
      );
      expect(midPos.shouldResume, isTrue);
      expect(midPos.progressFraction, closeTo(0.5, 0.001));

      const nearEnd = MediaItem(
        id: '3',
        name: 'Movie',
        type: MediaType.movie,
        runTimeTicks: 6000000000, // 10 min
        playbackPositionTicks: 5800000000, // 96.7%
      );
      expect(nearEnd.shouldResume, isFalse);
    });
  });
}
