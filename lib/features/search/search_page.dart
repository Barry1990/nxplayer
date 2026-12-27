import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';
import '../widgets/poster_card.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  List<MediaItem> _results = [];
  bool _searching = false;
  String? _error;
  String _lastQuery = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _results = [];
        _lastQuery = '';
        _error = null;
        _searching = false;
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 350), () {
      _runSearch(trimmed);
    });
  }

  Future<void> _runSearch(String query) async {
    final provider = ref.read(mediaServerProvider);
    if (provider == null) return;

    setState(() {
      _searching = true;
      _error = null;
      _lastQuery = query;
    });

    try {
      final items = await provider.searchItems(query: query);
      if (!mounted || query != _lastQuery) return;
      setState(() {
        _results = items;
        _searching = false;
      });
    } catch (e) {
      if (!mounted || query != _lastQuery) return;
      setState(() {
        _error = '$e';
        _searching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasServer = ref.watch(mediaServerProvider) != null;

    return Scaffold(
      appBar: AppBar(title: const Text('搜索')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
            child: TextField(
              controller: _controller,
              enabled: hasServer,
              onChanged: _onQueryChanged,
              onSubmitted: _runSearch,
              decoration: InputDecoration(
                hintText: hasServer ? '搜索电影、剧集或单集...' : '请先在服务器页连接 Emby',
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  color: AppTheme.primary,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: const BorderSide(color: AppTheme.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: const BorderSide(color: AppTheme.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide:
                      const BorderSide(color: AppTheme.primary, width: 1.4),
                ),
                suffixIcon: _controller.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _controller.clear();
                          _onQueryChanged('');
                        },
                      )
                    : null,
              ),
            ),
          ),
          Expanded(
            child: _searching
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Text(
                          '搜索失败：$_error',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                      )
                    : _lastQuery.isEmpty
                        ? const Center(
                            child: Text(
                              '输入关键词搜索你的 Emby 媒体库',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          )
                        : _results.isEmpty
                            ? Center(
                                child: Text(
                                  '没有找到与 "$_lastQuery" 相关的内容',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              )
                            : LayoutBuilder(
                                builder: (context, constraints) {
                                  final crossAxisCount =
                                      (constraints.maxWidth / 155)
                                          .floor()
                                          .clamp(2, 8);
                                  return GridView.builder(
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      8,
                                      20,
                                      96,
                                    ),
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: crossAxisCount,
                                      crossAxisSpacing: 16,
                                      mainAxisSpacing: 20,
                                      childAspectRatio: 0.52,
                                    ),
                                    itemCount: _results.length,
                                    itemBuilder: (context, index) {
                                      final item = _results[index];
                                      return PosterCard(
                                        item: item,
                                        onTap: () {
                                          if (item.type == MediaType.episode) {
                                            context.push(
                                              '/player/${item.id}',
                                              extra: {
                                                'item': item,
                                                'startTicks': item.shouldResume
                                                    ? item.playbackPositionTicks
                                                    : 0,
                                              },
                                            );
                                          } else {
                                            context.push('/item/${item.id}');
                                          }
                                        },
                                      );
                                    },
                                  );
                                },
                              ),
          ),
        ],
      ),
    );
  }
}
