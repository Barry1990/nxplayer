import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/cloud/cloud_ebook_source_factory.dart';
import '../../data/ebooks/book_cache_manager.dart';
import '../../data/ebooks/ebook_library_service.dart';
import '../../domain/ebooks/book_document.dart';
import '../../domain/ebooks/cloud_ebook_source.dart';
import '../../domain/ebooks/ebook_models.dart';
import '../../domain/models/reader_settings.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';

final bookCacheManagerProvider = Provider<BookCacheManager>((ref) {
  return BookCacheManager();
});

final ebookLibraryServiceProvider = Provider<EbookLibraryService>((ref) {
  return EbookLibraryService(ref.watch(localStorageProvider));
});

/// 当前活跃服务器的电子书来源（百度网盘等，未来扩展 123/115）
final activeEbookSourceProvider = Provider<CloudEbookSource?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null || !server.isAuthenticated) return null;
  return createCloudEbookSource(
    server: server,
    tokenStore: ref.watch(baiduTokenStoreProvider),
    oauth: ref.watch(baiduOAuthProvider),
  );
});

class EbookLibraryState {
  final String? serverId;
  final List<EbookEntry> entries;
  final Map<String, EbookProgress> progress;
  final int scannedAtMs;
  final bool scanning;
  final int scannedCount;
  final String? error;

  const EbookLibraryState({
    this.serverId,
    this.entries = const [],
    this.progress = const {},
    this.scannedAtMs = 0,
    this.scanning = false,
    this.scannedCount = 0,
    this.error,
  });

  bool get isEmpty => entries.isEmpty;

  List<EbookEntry> get resumeEntries {
    final items = entries
        .where((e) {
          final p = progress[e.id];
          return p != null && p.updatedAtMs > 0 && !p.finished;
        })
        .toList();
    items.sort((a, b) {
      final pa = progress[a.id]?.updatedAtMs ?? 0;
      final pb = progress[b.id]?.updatedAtMs ?? 0;
      return pb.compareTo(pa);
    });
    return items;
  }

  EbookEntry? entryById(String id) {
    for (final e in entries) {
      if (e.id == id) return e;
    }
    return null;
  }

  EbookLibraryState copyWith({
    String? serverId,
    List<EbookEntry>? entries,
    Map<String, EbookProgress>? progress,
    int? scannedAtMs,
    bool? scanning,
    int? scannedCount,
    String? error,
    bool clearError = false,
  }) {
    return EbookLibraryState(
      serverId: serverId ?? this.serverId,
      entries: entries ?? this.entries,
      progress: progress ?? this.progress,
      scannedAtMs: scannedAtMs ?? this.scannedAtMs,
      scanning: scanning ?? this.scanning,
      scannedCount: scannedCount ?? this.scannedCount,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class EbookLibraryNotifier extends Notifier<EbookLibraryState> {
  bool _scanRunning = false;

  @override
  EbookLibraryState build() {
    final server = ref.watch(activeServerProvider);
    if (server == null) return const EbookLibraryState();
    final service = ref.watch(ebookLibraryServiceProvider);
    final catalog = service.loadCatalog(server.id);
    return EbookLibraryState(
      serverId: server.id,
      entries: catalog.entries,
      progress: service.loadProgress(server.id),
      scannedAtMs: catalog.scannedAtMs,
    );
  }

  EbookLibraryService get _service => ref.read(ebookLibraryServiceProvider);

  /// 重新加载当前服务器本地目录缓存
  void reload() {
    final server = ref.read(activeServerProvider);
    if (server == null) {
      state = const EbookLibraryState();
      return;
    }
    final catalog = _service.loadCatalog(server.id);
    state = state.copyWith(
      serverId: server.id,
      entries: catalog.entries,
      progress: _service.loadProgress(server.id),
      scannedAtMs: catalog.scannedAtMs,
    );
  }

  /// 扫描指定服务器的电子书（视频扫描完成后可复用）
  Future<EbookScanOutcome?> scanServer(
    ServerConfig server, {
    void Function(int scanned)? onEbookProgress,
  }) async {
    final source = createCloudEbookSource(
      server: server,
      tokenStore: ref.read(baiduTokenStoreProvider),
      oauth: ref.read(baiduOAuthProvider),
    );
    if (source == null) return null;

    final isActive = ref.read(activeServerProvider)?.id == server.id;
    if (isActive) {
      state = state.copyWith(scanning: true, scannedCount: 0, clearError: true);
    }
    try {
      final outcome = await _service.scan(
        server: server,
        source: source,
        onProgress: (p) {
          onEbookProgress?.call(p.scanned);
          if (isActive && ref.read(activeServerProvider)?.id == server.id) {
            state = state.copyWith(scannedCount: p.scanned);
          }
        },
      );
      if (ref.read(activeServerProvider)?.id == server.id) {
        final catalog = _service.loadCatalog(server.id);
        state = state.copyWith(
          entries: catalog.entries,
          scannedAtMs: catalog.scannedAtMs,
          scanning: false,
          scannedCount: outcome.totalBooks,
        );
      }
      return outcome;
    } catch (e) {
      if (isActive && ref.read(activeServerProvider)?.id == server.id) {
        state = state.copyWith(scanning: false, error: '$e');
      }
      rethrow;
    }
  }

  /// 书架页手动刷新
  Future<void> rescan() async {
    if (_scanRunning) return;
    final server = ref.read(activeServerProvider);
    if (server == null) return;
    _scanRunning = true;
    try {
      await scanServer(server);
    } finally {
      _scanRunning = false;
    }
  }

  /// 书籍首次打开后回填封面/标题/页数等元信息到目录
  Future<void> registerOpenedBook(EbookEntry entry, BookDocument doc) async {
    final serverId = entry.serverId;
    if (state.serverId != serverId) return;
    final manifest = doc.manifest;
    final updated = entry.copyWith(
      coverFile: manifest.coverFile,
      title: manifest.title.isNotEmpty ? manifest.title : entry.title,
      author: manifest.author,
      pageCount: manifest.kind == BookKind.comic
          ? manifest.pages.length
          : manifest.chapters.length,
      kind: manifest.kind,
    );
    if (updated == entry) return;
    final nextEntries = [
      for (final e in state.entries) e.id == entry.id ? updated : e,
    ];
    state = state.copyWith(entries: nextEntries);
    await _service.updateEntryMeta(serverId, updated);
  }

  Future<void> saveProgress(String entryId, EbookProgress progress) async {
    final serverId = state.serverId;
    if (serverId == null) return;
    final next = {...state.progress, entryId: progress};
    state = state.copyWith(progress: next);
    await _service.saveProgress(serverId, next);
  }
}

final ebookLibraryProvider =
    NotifierProvider<EbookLibraryNotifier, EbookLibraryState>(
  EbookLibraryNotifier.new,
);

/// 阅读器设置（全局持久化）
class ReaderSettingsNotifier extends Notifier<ReaderSettings> {
  @override
  ReaderSettings build() {
    final raw = ref.watch(localStorageProvider).loadReaderSettingsRaw();
    if (raw == null || raw.isEmpty) return ReaderSettings.defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return ReaderSettings.fromJson(decoded);
      }
    } catch (_) {
      // 损坏设置回退默认值
    }
    return ReaderSettings.defaults;
  }

  Future<void> update(ReaderSettings Function(ReaderSettings) transform) async {
    final next = transform(state);
    state = next;
    await ref
        .read(localStorageProvider)
        .saveReaderSettingsRaw(jsonEncode(next.toJson()));
  }
}

final readerSettingsProvider =
    NotifierProvider<ReaderSettingsNotifier, ReaderSettings>(
  ReaderSettingsNotifier.new,
);
