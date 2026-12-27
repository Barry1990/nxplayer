import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';
import '../widgets/poster_card.dart';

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

  Future<void> _fetchFirstPage() async {
    final provider = ref.read(mediaServerProvider);
    if (provider == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.libraryName),
        actions: [
          PopupMenuButton<MediaSortOption>(
            tooltip: '排序',
            initialValue: _sort,
            icon: const Icon(Icons.sort_rounded),
            onSelected: (value) {
              if (value == _sort) return;
              setState(() => _sort = value);
              _fetchFirstPage();
            },
            itemBuilder: (context) => MediaSortOption.values
                .map(
                  (opt) => PopupMenuItem(
                    value: opt,
                    child: Text(opt.label),
                  ),
                )
                .toList(),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '加载失败：$_error',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _fetchFirstPage,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                )
              : _items.isEmpty
                  ? const Center(
                      child: Text(
                        '该媒体库暂无内容',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _fetchFirstPage,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final crossAxisCount =
                              (constraints.maxWidth / 155).floor().clamp(2, 8);
                          return GridView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: crossAxisCount,
                              crossAxisSpacing: 16,
                              mainAxisSpacing: 20,
                              childAspectRatio: 0.52,
                            ),
                            itemCount: _items.length + (_loadingMore ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (index >= _items.length) {
                                return const Center(
                                  child: CircularProgressIndicator(),
                                );
                              }
                              final item = _items[index];
                              return PosterCard(
                                item: item,
                                onTap: () => context.push('/item/${item.id}'),
                              );
                            },
                          );
                        },
                      ),
                    ),
    );
  }
}
