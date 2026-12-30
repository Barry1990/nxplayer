import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../data/ebooks/book_cache_manager.dart';
import '../../domain/ebooks/ebook_models.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';
import '../widgets/glass_surface.dart';
import '../widgets/skeleton.dart';
import 'ebook_providers.dart';

/// 云盘电子书书架：展示扫描到的 .mobi / .azw3 漫画与电子书，
/// 支持继续阅读、筛选、扫描进度提示与封面/进度展示。
class BookshelfPage extends ConsumerStatefulWidget {
  const BookshelfPage({super.key});

  @override
  ConsumerState<BookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends ConsumerState<BookshelfPage> {
  BookKind? _filter;

  Future<void> _rescan() async {
    try {
      await ref.read(ebookLibraryProvider.notifier).rescan();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('扫描失败：$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = ref.watch(activeServerProvider);
    final source = ref.watch(activeEbookSourceProvider);
    final library = ref.watch(ebookLibraryProvider);
    final supported = source != null;

    final scanning = library.scanning;
    final entries = library.entries;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('我的书架'),
        actions: [
          if (supported)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: GlassIconButton(
                icon: Icons.refresh_rounded,
                tooltip: '扫描电子书',
                size: 38,
                primary: !scanning && entries.isEmpty,
                onPressed: scanning ? () {} : _rescan,
              ),
            ),
        ],
      ),
      body: server == null
          ? EmptyStateView(
              icon: Icons.auto_stories_outlined,
              title: '还没有连接网盘',
              message: '连接百度网盘后即可扫描其中的 .mobi / .azw3\n漫画与电子书，并享受丝滑阅读体验',
              actionLabel: '前往连接',
              onAction: () => context.go('/servers'),
            )
          : !supported
              ? EmptyStateView(
                  icon: Icons.menu_book_outlined,
                  title: '当前服务器暂不支持电子书',
                  message: '电子书阅读目前支持百度网盘\n未来将扩展更多云盘来源',
                  actionLabel: '切换服务器',
                  onAction: () => context.go('/servers'),
                )
              : entries.isEmpty
                  ? (scanning
                      ? _ScanningPlaceholder(scanned: library.scannedCount)
                      : EmptyStateView(
                          icon: Icons.menu_book_outlined,
                          title: '书架还是空的',
                          message: library.error != null
                              ? '扫描失败：${library.error}'
                              : '扫描网盘授权目录下的 .mobi / .azw3 文件\n首次阅读会自动下载并解析，之后秒开支持离线阅读',
                          actionLabel: '扫描电子书',
                          onAction: _rescan,
                        ))
                  : _buildShelf(
                      server: server,
                      library: library,
                      allEntries: entries,
                    ),
    );
  }

  Widget _buildShelf({
    required ServerConfig server,
    required EbookLibraryState library,
    required List<EbookEntry> allEntries,
  }) {
    final counts = <BookKind, int>{
      for (final k in BookKind.values)
        k: allEntries.where((e) => e.kind == k).length,
    };
    final filtered = _filter == null
        ? allEntries
        : allEntries.where((e) => e.kind == _filter).toList();
    final resume = library.resumeEntries.take(12).toList();

    return RefreshIndicator(
      onRefresh: _rescan,
      color: AppTheme.primary,
      backgroundColor: AppTheme.surfaceHigh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: _ServerHeader(
              server: server,
              scanning: library.scanning,
              scannedCount: library.scannedCount,
              totalBooks: allEntries.length,
              error: library.error,
            ),
          ),
          if (resume.isNotEmpty)
            SliverToBoxAdapter(
              child: _ResumeStrip(
                entries: resume,
                progress: library.progress,
              ),
            ),
          SliverToBoxAdapter(
            child: _FilterBar(
              filter: _filter,
              total: allEntries.length,
              comicCount: counts[BookKind.comic] ?? 0,
              textCount: counts[BookKind.text] ?? 0,
              onChanged: (value) => setState(() => _filter = value),
            ),
          ),
          if (filtered.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 64),
                child: Center(
                  child: Text(
                    '该分类下暂无书籍',
                    style: TextStyle(
                      color: AppTheme.textTertiary,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                6,
                16,
                MediaQuery.paddingOf(context).bottom + 96,
              ),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 132,
                  mainAxisSpacing: 18,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.53,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final entry = filtered[index];
                    return _BookCard(
                      entry: entry,
                      progress: library.progress[entry.id],
                      onTap: () {
                        context.push('/reader/${entry.id}');
                      },
                    );
                  },
                  childCount: filtered.length,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ScanningPlaceholder extends StatelessWidget {
  final int scanned;

  const _ScanningPlaceholder({required this.scanned});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 30,
              height: 30,
              child: CircularProgressIndicator(strokeWidth: 2.6),
            ),
            const SizedBox(height: 18),
            const Text(
              '正在扫描网盘中的电子书…',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '已发现 $scanned 本 .mobi / .azw3 文件\n扫描完成后会缓存书架目录',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerHeader extends StatelessWidget {
  final ServerConfig server;
  final bool scanning;
  final int scannedCount;
  final int totalBooks;
  final String? error;

  const _ServerHeader({
    required this.server,
    required this.scanning,
    required this.scannedCount,
    required this.totalBooks,
    this.error,
  });

  @override
  Widget build(BuildContext context) {
    final isBaidu = server.type == ServerType.baiduPan;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.border, width: 0.8),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    isBaidu ? Icons.cloud_rounded : Icons.folder_rounded,
                    size: 18,
                    color: AppTheme.primarySoft,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              server.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (server.isSvip) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.accentGold.withValues(
                                  alpha: 0.16,
                                ),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Text(
                                'SVIP',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.accentGold,
                                  height: 1.25,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        scanning
                            ? '正在扫描… 已发现 $scannedCount 本'
                            : '共 $totalBooks 本电子书 · 下拉可重新扫描',
                        style: const TextStyle(
                          color: AppTheme.textTertiary,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => context.go('/servers'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.primarySoft,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    '切换',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          if (scanning) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: const LinearProgressIndicator(minHeight: 2.4),
            ),
          ],
          if (error != null && !scanning) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: AppTheme.danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.danger.withValues(alpha: 0.3),
                  width: 0.7,
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 16,
                    color: AppTheme.danger,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      error!,
                      style: const TextStyle(
                        color: AppTheme.danger,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ResumeStrip extends StatelessWidget {
  final List<EbookEntry> entries;
  final Map<String, EbookProgress> progress;

  const _ResumeStrip({required this.entries, required this.progress});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Text(
              '继续阅读',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          SizedBox(
            height: 168,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final p = progress[entry.id];
                return _ResumeCard(
                  entry: entry,
                  progress: p,
                  onTap: () => context.push('/reader/${entry.id}'),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ResumeCard extends StatelessWidget {
  final EbookEntry entry;
  final EbookProgress? progress;
  final VoidCallback onTap;

  const _ResumeCard({
    required this.entry,
    required this.progress,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fraction = (progress?.fraction ?? 0).clamp(0.0, 1.0);
    return SizedBox(
      width: 92,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _BookCover(entry: entry, radius: 10),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(10),
                      ),
                      child: LinearProgressIndicator(
                        value: fraction > 0 ? fraction : null,
                        minHeight: 3,
                        backgroundColor: Colors.black45,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          AppTheme.primary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              entry.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  final BookKind? filter;
  final int total;
  final int comicCount;
  final int textCount;
  final ValueChanged<BookKind?> onChanged;

  const _FilterBar({
    required this.filter,
    required this.total,
    required this.comicCount,
    required this.textCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          _FilterChip(
            label: '全部 $total',
            selected: filter == null,
            onTap: () => onChanged(null),
          ),
          const SizedBox(width: 8),
          _FilterChip(
            label: '漫画 $comicCount',
            icon: Icons.auto_stories_rounded,
            selected: filter == BookKind.comic,
            onTap: () => onChanged(BookKind.comic),
          ),
          const SizedBox(width: 8),
          _FilterChip(
            label: '电子书 $textCount',
            icon: Icons.menu_book_rounded,
            selected: filter == BookKind.text,
            onTap: () => onChanged(BookKind.text),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? AppTheme.primary.withValues(alpha: 0.18)
          : AppTheme.surfaceHigh,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? AppTheme.primary.withValues(alpha: 0.5)
                  : AppTheme.border,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 13,
                  color: selected ? AppTheme.primary : AppTheme.textSecondary,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppTheme.primary : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BookCard extends StatelessWidget {
  final EbookEntry entry;
  final EbookProgress? progress;
  final VoidCallback onTap;

  const _BookCard({
    required this.entry,
    required this.progress,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final hasProgress = p != null && p.updatedAtMs > 0;
    final fraction = hasProgress ? p.fraction.clamp(0.0, 1.0) : 0.0;
    final finished = hasProgress && p.finished;

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _BookCover(entry: entry, radius: 12),
                if (entry.kind != null)
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.58),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12),
                          width: 0.5,
                        ),
                      ),
                      child: Text(
                        entry.kind!.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
                if (hasProgress)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5.5,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        finished
                            ? '已读完'
                            : '${(fraction * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
                if (hasProgress && !finished)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(12),
                      ),
                      child: LinearProgressIndicator(
                        value: fraction,
                        minHeight: 3.2,
                        backgroundColor: Colors.black45,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          AppTheme.primary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          Text(
            entry.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              height: 1.28,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            entry.author?.trim().isNotEmpty == true
                ? entry.author!.trim()
                : '${entry.format.label} · ${_formatSize(entry.size)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.textTertiary,
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  static String _formatSize(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class _BookCover extends StatelessWidget {
  final EbookEntry entry;
  final double radius;

  const _BookCover({required this.entry, required this.radius});

  static const _gradients = [
    [Color(0xFF2B3A67), Color(0xFF1B2238)],
    [Color(0xFF5A2E52), Color(0xFF241426)],
    [Color(0xFF1F4E4A), Color(0xFF102625)],
    [Color(0xFF6B3A26), Color(0xFF2A1810)],
    [Color(0xFF3A3F6B), Color(0xFF1B1D34)],
    [Color(0xFF2F5A3A), Color(0xFF15261B)],
  ];

  @override
  Widget build(BuildContext context) {
    final coverFile = BookCacheManager.cachedCoverFile(entry);
    final radiusBorder = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: radiusBorder,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radiusBorder,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.07),
            width: 0.6,
          ),
        ),
        child: coverFile != null && coverFile.existsSync()
            ? Image.file(
                coverFile,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _placeholder(),
              )
            : _placeholder(),
      ),
    );
  }

  Widget _placeholder() {
    final colors = _gradients[entry.id.hashCode.abs() % _gradients.length];
    final title = entry.displayTitle;
    final initial = title.isEmpty ? '书' : title.characters.first;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -10,
            bottom: -8,
            child: Icon(
              entry.kind == BookKind.comic
                  ? Icons.auto_stories_rounded
                  : Icons.menu_book_rounded,
              size: 66,
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          Center(
            child: Text(
              initial,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.82),
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
