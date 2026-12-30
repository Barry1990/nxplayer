import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/storage/backup_service.dart';
import 'package:nxplayer/core/storage/local_storage.dart';
import 'package:nxplayer/domain/models/cloud_library.dart';
import 'package:nxplayer/domain/models/player_settings.dart';
import 'package:nxplayer/domain/models/server_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('导出 JSON 剥离敏感凭据，恢复时保留本机现有 Token 与 TMDB Key', () async {
    SharedPreferences.setMockInitialValues({});
    final source = await LocalStorage.create();
    final server = ServerConfig(
      id: 'emby_1',
      name: '客厅 Emby',
      type: ServerType.emby,
      url: 'http://192.168.1.10:8096',
      username: 'barry',
      userId: 'u1',
      accessToken: 'TOP_SECRET_TOKEN',
      createdAt: DateTime(2026, 1, 1),
    );
    await source.saveServers([server]);
    await source.saveActiveServerId(server.id);
    await source.saveCloudLibraries(server.id, const [
      CloudLibrary(name: '电影', path: '/Movies', type: CloudMediaType.video),
    ]);
    await source.savePlayerSettings(
      const PlayerSettings(cacheSizeMb: 128, defaultSpeed: 1.25),
    );
    await source.saveTmdbSettingsRaw(
      jsonEncode({
        'apiKey': 'TOP_SECRET_TMDB',
        'apiBase': 'https://proxy.example/3',
      }),
    );
    await source.saveBaiduProgressRaw(server.id, '{"123":{"positionSec":90}}');

    final exported = BackupService.exportJson(source, appVersion: '1.0.0 (1)');
    expect(exported, isNot(contains('TOP_SECRET_TOKEN')));
    expect(exported, isNot(contains('TOP_SECRET_TMDB')));
    expect(exported, contains('客厅 Emby'));
    expect(exported, contains('https://proxy.example/3'));

    // 恢复到已有本机 Token 与 apiKey 的目标存储
    SharedPreferences.setMockInitialValues({});
    final target = await LocalStorage.create();
    await target.saveServers([server.copyWith(accessToken: 'LOCAL_TOKEN')]);
    await target.saveTmdbSettingsRaw(jsonEncode({'apiKey': 'LOCAL_TMDB_KEY'}));

    final summary = await BackupService.importJson(target, exported);
    expect(summary.serverCount, 1);
    expect(summary.libraryCount, 1);
    expect(summary.progressEntryCount, 1);
    expect(summary.settingsUpdated, isTrue);

    expect(target.loadServers().single.accessToken, 'LOCAL_TOKEN');
    final tmdb = jsonDecode(target.loadTmdbSettingsRaw()!) as Map<String, dynamic>;
    expect(tmdb['apiKey'], 'LOCAL_TMDB_KEY');
    expect(tmdb['apiBase'], 'https://proxy.example/3');
    expect(target.loadPlayerSettings().cacheSizeMb, 128);
    expect(target.loadCloudLibraries(server.id).single.path, '/Movies');
  });

  test('非法备份 JSON 抛出可读异常', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorage.create();
    expect(
      () => BackupService.importJson(storage, 'not json'),
      throwsA(isA<BackupFormatException>()),
    );
    expect(
      () => BackupService.importJson(
        storage,
        jsonEncode({'app': 'other', 'schemaVersion': 1}),
      ),
      throwsA(isA<BackupFormatException>()),
    );
  });
}
