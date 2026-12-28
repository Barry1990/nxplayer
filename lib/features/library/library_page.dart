import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';
import '../widgets/glass_surface.dart';
import '../widgets/poster_card.dart';
import '../widgets/skeleton.dart';

class LibraryPage extends ConsumerStatefulWidget {
  final String libraryId;
  final String libraryName;

  const LibraryPage({
    super.key,
    required this.libraryId,
    required this.libraryName,
  });

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  static const int _pageSize = 30;
  final ScrollController _scrollController = ScrollController();

  final List<MediaItem> _items = [];
  MediaSortOption _sort = MediaSortOption.dateCreatedDesc;
  int _totalCount = 0;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetchFirstPage();
    // 后台刮削完成后静默刷新海报/标题
    ref.listenManual(scrapeRevisionProvider, (_, _) {
      if (!mounted || _loading) return;
      _fetchFirstPage(silent: true);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 300) {
      _fetchMore();
    }
  }

  Future<void> _fetchFirstPage({bool silent = false}) async {
    final provider = ref.read(mediaServerProvider);
    if (provider == null) return;

    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final page = await provider.getItems(
        libraryId: widget.libraryId,
        startIndex: 0,
        limit: _pageSize,
        sort: _sort,
      );
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _totalCount = page.totalCount;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _fetchMore() async {
    if (_loading || _loadingMore || _items.length >= _totalCount) return;
    final provider = ref.read(mediaServerProvider);
    if (provider == null) return;

    setState(() => _loadingMore = true);
    try {
      final page = await provider.getItems(
        libraryId: widget.libraryId,
        startIndex: _items.length,
        limit: _pageSize,
        sort: _sort,
      );
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _totalCount = page.totalCount;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _showSortSheet() async {
    final selected = await showModalBottomSheet<MediaSortOption>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (context) {
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFF141821),
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            border: Border(
              top: BorderSide(color: Color(0x24FFFFFF), width: 0.8),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: Text(
                  '排序方式',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                    color: Colors.white,
                  ),
                ),
              ),
              for (final opt in MediaSortOption.values)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 2),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        Navigator.of(context).pop(opt);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 13,
                        ),
                        decoration: BoxDecoration(
                          color: opt == _sort
                              ? AppTheme.primary.withValues(alpha: 0.12)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: opt == _sort
                                ? AppTheme.primary.withValues(alpha: 0.45)
                                : Colors.transparent,
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                opt.label,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: opt == _sort
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: opt == _sort
                                      ? AppTheme.primarySoft
                                      : Colors.white,
                                ),
                              ),
                            ),
                            if (opt == _sort)
                              const Icon(
                                Icons.check_circle_rounded,
                                size: 20,
                                color: AppTheme.primary,
                              )
                            else
                              const SizedBox(width: 20),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              SizedBox(height: bottomInset + 12),
            ],
          ),
        );
      },
    );
    if (selected == null || selected == _sort) return;
    setState(() => _sort = selected);
    _fetchFirstPage();
  }

  Widget _buildSortButton(bool isMobile) {
    final glassDecoration = BoxDecoration(
      shape: BoxShape.circle,
      color: const Color(0x7310131C),
      border: Border.all(
        color: Colors.white.withValues(alpha: 0.16),
        width: 0.8,
      ),
    );
    if (isMobile) {
      return Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Tooltip(
          message: '排序',
          child: Material(
            color: Colors.transparent,
            child: InkResponse(
              onTap: _showSortSheet,
              radius: 24,
              child: Container(
                width: 38,
                height: 38,
                decoration: glassDecoration,
                child: const Icon(
                  Icons.swap_vert_rounded,
                  size: 19,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return PopupMenuButton<MediaSortOption>(
      tooltip: '排序',
      initialValue: _sort,
      offset: const Offset(0, 44),
      color: AppTheme.surfaceHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppTheme.borderStrong, width: 0.8),
      ),
      icon: Container(
        width: 38,
        height: 38,
        decoration: glassDecoration,
        child: const Icon(
          Icons.swap_vert_rounded,
          size: 19,
          color: Colors.white,
        ),
      ),
      padding: EdgeInsets.zero,
      onSelected: (value) {
        if (value == _sort) return;
        setState(() => _sort = value);
        _fetchFirstPage();
      },
      itemBuilder: (context) => MediaSortOption.values
          .map(
            (opt) => PopupMenuItem(
              value: opt,
              height: 44,
              child: Row(
                children: [
                  Icon(
                    opt == _sort ? Icons.check_rounded : Icons.circle_outlined,
                    size: 18,
                    color: opt == _sort
                        ? AppTheme.primary
                        : AppTheme.textTertiary,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    opt.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: opt == _sort
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: opt == _sort
                          ? AppTheme.primary
                          : AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }

  int _columnsFor(double width) {
    if (width >= 1040) return (width / 150).floor().clamp(6, 10);
    if (width >= 720) return (width / 150).floor().clamp(4, 6);
    if (width >= 520) return 4;
    if (width >= 340) return 3;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 720;
    final hPad = isMobile ? 16.0 : 24.0;
    final spacing = isMobile ? 12.0 : 16.0;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: isMobile ? 0 : null,
        leading: Padding(
          padding: const EdgeInsets.all(8),
          child: GlassIconButton(
            icon: Icons.arrow_back_rounded,
            size: 38,
            onPressed: () => context.pop(),
          ),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              widget.libraryName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (_totalCount > 0)
              Text(
                '$_totalCount 部作品',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.textTertiary,
                  letterSpacing: 0.1,
                ),
              ),
          ],
        ),
        toolbarHeight: 58,
        actions: [
          _buildSortButton(isMobile),
          if (!isMobile) const SizedBox(width: 6),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final cols = _columnsFor(constraints.maxWidth);
          final itemWidth =
              (constraints.maxWidth - hPad * 2 - spacing * (cols - 1)) / cols;
          final mainExtent = itemWidth * 1.5 + 44;

          Widget grid(List<MediaItem> items) {
            return RefreshIndicator(
              color: AppTheme.primary,
              backgroundColor: AppTheme.surfaceHigh,
              onRefresh: _fetchFirstPage,
              child: GridView.builder(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                ),
                padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 32),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: spacing,
                  mainAxisSpacing: 16,
                  mainAxisExtent: mainExtent,
                ),
                itemCount: items.length + (_loadingMore ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index >= items.length) {
                    return const Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                    );
                  }
                  final item = items[index];
                  return PosterCard(
                    item: item,
                    onTap: () => context.push('/item/${item.id}'),
                  );
                },
              ),
            );
          }

          if (_loading) {
            return PosterGridSkeleton(
              crossAxisCount: cols,
              padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 32),
              spacing: spacing,
            );
          }
          if (_error != null) {
            return EmptyStateView(
              icon: Icons.cloud_off_rounded,
              title: '加载媒体库失败',
              message: _error,
              actionLabel: '重试',
              onAction: _fetchFirstPage,
            );
          }
          if (_items.isEmpty) {
            return const EmptyStateView(
              icon: Icons.movie_outlined,
              title: '该媒体库暂无内容',
              message: '尝试切换排序方式，或稍后下拉刷新',
            );
          }
          return grid(_items);
        },
      ),
    );
  }
}
