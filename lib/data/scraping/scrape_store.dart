import 'dart:convert';

import '../../core/storage/local_storage.dart';
import '../../domain/scraping/scrape_entry.dart';

/// 单个媒体源的刮削结果缓存（以 `movie:<fsId>` / `series:<key>` 为键）。
class ScrapeStore {
  static const int currentVersion = 1;

  final LocalStorage storage;
  final String serverId;

  Map<String, ScrapeEntry>? _entries;

  ScrapeStore({required this.storage, required this.serverId});

  Map<String, ScrapeEntry> _load() {
    final cached = _entries;
    if (cached != null) return cached;
    final map = <String, ScrapeEntry>{};
    final raw = storage.loadScrapeCacheRaw(serverId);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final entries = decoded['entries'];
          if (entries is Map<String, dynamic>) {
            entries.forEach((key, value) {
              if (value is Map<String, dynamic>) {
                map[key] = ScrapeEntry.fromJson(value);
              }
            });
          }
        }
      } catch (_) {
        map.clear();
      }
    }
    _entries = map;
    return map;
  }

  ScrapeEntry? get(String key) => _load()[key];

  Map<String, ScrapeEntry> get all => Map.unmodifiable(_load());

  Iterable<ScrapeEntry> get matchedEntries =>
      _load().values.where((e) => e.isMatched);

  Future<void> put(String key, ScrapeEntry entry) async {
    _load()[key] = entry;
    await _persist();
  }

  Future<void> clear() async {
    _entries = {};
    await storage.clearScrapeCache(serverId);
  }

  Future<void> _persist() async {
    final entries = _load();
    final encoded = jsonEncode({
      'version': currentVersion,
      'entries': {for (final e in entries.entries) e.key: e.value.toJson()},
    });
    await storage.saveScrapeCacheRaw(serverId, encoded);
  }
}
