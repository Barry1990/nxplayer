import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../data/cloud/cloud_ebook_source_factory.dart';
import '../../data/ebooks/book_cache_manager.dart';
import '../../domain/ebooks/book_document.dart';
import '../../domain/ebooks/ebook_models.dart';
import '../app_providers.dart';
import '../music/music_playback_providers.dart';
import 'comic_reader_view.dart';
import 'ebook_providers.dart';
import 'text_reader_view.dart';

/// 阅读页：负责打开书籍（缓存命中秒开 / 下载解析带进度）、恢复阅读进度、
/// 持久化进度、常亮与沉浸式系统栏，并把具体渲染交给漫画/文字阅读器。
class ReaderPage extends ConsumerStatefulWidget {
  final String entryId;

  const ReaderPage({super.key, required this.entryId});

  @override
  ConsumerState<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends ConsumerState<ReaderPage> {
  EbookEntry? _entry;
  BookDocument? _document;
  EbookProgress? _initialProgress;
  BookOpenProgress? _openProgress;
  String? _error;
  bool _opening = false;

  Timer? _saveTimer;
  EbookProgress? _pendingProgress;
  EbookLibraryNotifier? _libraryNotifier;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(readerSettingsProvider);
    if (settings.keepScreenOn) {
      WakelockPlus.enable().catchError((_) {});
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 进入阅读器时停止音乐并隐藏迷你播放条
      unawaited(ref.read(musicPlaybackProvider.notifier).stop());
      _start();
    });
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    final pending = _pendingProgress;
    final notifier = _libraryNotifier;
    if (pending != null && _entry != null && notifier != null) {
      final entryId = _entry!.id;
      // 退出时立即落盘最后一次进度
      Future<void>.microtask(() {
        notifier.saveProgress(entryId, pending);
      });
    }
    WakelockPlus.disable().catchError((_) {});
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(AppTheme.overlayStyle);
    super.dispose();
  }

  Future<void> _start() async {
    if (_opening) return;
    _opening = true;
    final library = ref.read(ebookLibraryProvider);
    var entry = library.entryById(widget.entryId);
    if (entry == null) {
      // 可能目录尚未加载完成，重读一次本地缓存
      ref.read(ebookLibraryProvider.notifier).reload();
      entry = ref.read(ebookLibraryProvider).entryById(widget.entryId);
    }
    if (entry == null) {
      setState(() {
        _error = '未在书架中找到该书籍，请返回书架重新扫描';
        _opening = false;
      });
      return;
    }
    final progressMap = ref.read(ebookLibraryProvider).progress;
    final progress = progressMap[entry.id];

    setState(() {
      _entry = entry;
      _initialProgress = progress;
      _error = null;
      _document = null;
      _openProgress = null;
    });

    final cacheManager = ref.read(bookCacheManagerProvider);
    final cached = cacheManager.loadCached(entry);
    if (cached != null) {
      _onDocumentReady(entry, cached);
      _opening = false;
      return;
    }

    final servers = ref.read(serverListProvider);
    final serverMatches = servers
        .where((s) => s.id == entry!.serverId)
        .toList();
    final server = serverMatches.isEmpty ? null : serverMatches.first;
    if (server == null) {
      setState(() {
        _error = '该书籍所属的网盘服务器已被移除';
        _opening = false;
      });
      return;
    }

    final source = createCloudEbookSource(
      server: server,
      tokenStore: ref.read(baiduTokenStoreProvider),
      oauth: ref.read(baiduOAuthProvider),
    );
    if (source == null) {
      setState(() {
        _error = '当前网盘类型暂不支持电子书阅读';
        _opening = false;
      });
      return;
    }

    try {
      final doc = await cacheManager.openBook(
        entry: entry,
        source: source,
        onProgress: (p) {
          if (!mounted) return;
          setState(() => _openProgress = p);
        },
      );
      if (!mounted) return;
      _onDocumentReady(entry, doc);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
      });
    } finally {
      _opening = false;
    }
  }

  void _onDocumentReady(EbookEntry entry, BookDocument doc) {
    final updatedEntry = entry.copyWith(
      coverFile: doc.manifest.coverFile,
      title: doc.manifest.title.isNotEmpty ? doc.manifest.title : entry.title,
      author: doc.manifest.author,
      pageCount: doc.manifest.kind == BookKind.comic
          ? doc.manifest.pages.length
          : doc.manifest.chapters.length,
      kind: doc.manifest.kind,
    );
    setState(() {
      _entry = updatedEntry;
      _document = doc;
      _error = null;
    });
    // 回填封面与元信息到书架目录，便于下次展示
    _libraryNotifier ??= ref.read(ebookLibraryProvider.notifier);
    final notifier = _libraryNotifier!;
    Future<void>.microtask(() async {
      try {
        await notifier.registerOpenedBook(entry, doc);
      } catch (_) {
        // 元信息回填失败不影响阅读
      }
    });
  }

  void _queueProgress(EbookProgress progress) {
    _pendingProgress = progress;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 450), () {
      final entry = _entry;
      final pending = _pendingProgress;
      if (entry == null || pending == null) return;
      _pendingProgress = null;
      _libraryNotifier ??= ref.read(ebookLibraryProvider.notifier);
      _libraryNotifier!.saveProgress(entry.id, pending);
    });
  }

  void _onComicPage(int page) {
    final doc = _document;
    if (doc == null) return;
    final total = doc.manifest.pages.length;
    if (total <= 0) return;
    final clamped = page.clamp(0, total - 1);
    _queueProgress(
      EbookProgress(
        page: clamped,
        fraction: (clamped + 1) / total,
        finished: clamped >= total - 1,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void _onTextProgress(EbookProgress progress) {
    _queueProgress(progress);
  }

  void _exit() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/books');
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = _document;
    if (doc != null && _entry != null) {
      final title = doc.manifest.title.trim().isNotEmpty
          ? doc.manifest.title.trim()
          : _entry!.displayTitle;
      if (doc.manifest.kind == BookKind.comic) {
        return ComicReaderView(
          document: doc,
          title: title,
          initialProgress: _initialProgress,
          onPageChanged: _onComicPage,
          onExit: _exit,
        );
      }
      return TextReaderView(
        document: doc,
        title: title,
        initialProgress: _initialProgress,
        onProgress: _onTextProgress,
        onExit: _exit,
      );
    }

    if (_error != null) {
      return _buildError();
    }
    return _buildLoading();
  }

  Widget _buildError() {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: AppTheme.danger.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.menu_book_rounded,
                      color: AppTheme.danger,
                      size: 30,
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    '无法打开这本书',
                    style: TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _error ?? '未知错误',
                    textAlign: TextAlign.center,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      OutlinedButton(
                        onPressed: _exit,
                        child: const Text('返回书架'),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: () {
                          _opening = false;
                          _start();
                        },
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoading() {
    final entry = _entry;
    final cover = entry == null ? null : BookCacheManager.cachedCoverFile(entry);
    final progress = _openProgress;
    final stage = progress?.stage ?? BookOpenStage.resolving;
    final title = entry?.displayTitle ?? '正在打开书籍';

    String stageText() {
      switch (stage) {
        case BookOpenStage.resolving:
          return '正在获取下载直链…';
        case BookOpenStage.downloading:
          final total = progress?.totalBytes ?? 0;
          final received = progress?.receivedBytes ?? 0;
          if (total > 0) {
            return '正在下载 ${_formatBytes(received)} / ${_formatBytes(total)}';
          }
          return '正在下载 ${_formatBytes(received)}';
        case BookOpenStage.parsing:
          return '正在解析漫画页面与章节…';
        case BookOpenStage.ready:
          return '准备就绪';
      }
    }

    double? fraction;
    if (stage == BookOpenStage.downloading) {
      final total = progress?.totalBytes ?? 0;
      if (total > 0) fraction = progress?.fraction;
    } else if (stage == BookOpenStage.resolving) {
      fraction = null;
    }

    return Scaffold(
      backgroundColor: const Color(0xFF08090D),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (cover != null)
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
              child: Opacity(
                opacity: 0.36,
                child: Image.file(
                  cover,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.2),
                  const Color(0xFF08090D).withValues(alpha: 0.94),
                ],
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 12, 0),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '返回',
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: AppTheme.textPrimary,
                          size: 21,
                        ),
                        onPressed: _exit,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 34),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (cover != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                width: 128,
                                height: 180,
                                decoration: BoxDecoration(
                                  color: AppTheme.surfaceHigh,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.09),
                                    width: 0.8,
                                  ),
                                ),
                                child: Image.file(
                                  cover,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) =>
                                      const SizedBox.shrink(),
                                ),
                              ),
                            )
                          else
                            Container(
                              width: 108,
                              height: 148,
                              decoration: BoxDecoration(
                                gradient: AppTheme.brandGradient,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.auto_stories_rounded,
                                color: Color(0xFF1C0C02),
                                size: 40,
                              ),
                            ),
                          const SizedBox(height: 26),
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppTheme.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            stageText(),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 22),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: SizedBox(
                              width: 220,
                              height: 4,
                              child: LinearProgressIndicator(
                                value: fraction,
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.12),
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  AppTheme.primary,
                                ),
                              ),
                            ),
                          ),
                          if (stage == BookOpenStage.downloading &&
                              (progress?.bytesPerSecond ?? 0) > 0) ...[
                            const SizedBox(height: 10),
                            Text(
                              '${_formatBytes(progress!.bytesPerSecond)}/s'
                              '${progress.totalBytes > 0 ? ' · ${(progress.fraction * 100).toStringAsFixed(0)}%' : ''}',
                              style: const TextStyle(
                                color: AppTheme.textTertiary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                          const SizedBox(height: 26),
                          const Text(
                            '首次打开会下载并解析原文件，之后将秒开并支持离线阅读',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppTheme.textTertiary,
                              fontSize: 11.5,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _formatBytes(num bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '${bytes.round()} B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}
