import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_view/photo_view.dart';

import '../../domain/ebooks/book_document.dart';
import '../../domain/ebooks/ebook_models.dart';
import '../../domain/models/reader_settings.dart';
import 'ebook_providers.dart';
import 'page_flip_gallery.dart';

/// 漫画阅读器：支持缩放/平移、横向翻页（含日漫右到左）、双页、纵向连续滚动、
/// 页码滑块、缩略图跳页、邻页预加载与阅读进度同步。
class ComicReaderView extends ConsumerStatefulWidget {
  final BookDocument document;
  final String title;
  final EbookProgress? initialProgress;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onExit;

  const ComicReaderView({
    super.key,
    required this.document,
    required this.title,
    this.initialProgress,
    required this.onPageChanged,
    required this.onExit,
  });

  @override
  ConsumerState<ComicReaderView> createState() => _ComicReaderViewState();
}

class _ComicReaderViewState extends ConsumerState<ComicReaderView> {
  int _page = 0;
  bool _chromeVisible = true;
  Timer? _hideTimer;

  PageController? _horizontalController;
  PageController? _doubleController;
  ScrollController? _verticalScroll;

  double _verticalWidth = 0;
  List<double> _verticalPrefix = const [0];
  bool _verticalRestorePending = false;

  BookManifest get _manifest => widget.document.manifest;
  int get _pageCount => _manifest.pages.length;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialProgress?.page ?? 0;
    _page = initial.clamp(0, _pageCount > 0 ? _pageCount - 1 : 0);
    _initControllers(_page);
    _scheduleAutoHide();
  }

  void _initControllers(int page) {
    _horizontalController?.dispose();
    _doubleController?.dispose();
    _verticalScroll?.dispose();
    _horizontalController = PageController(initialPage: page);
    _doubleController = PageController(initialPage: page ~/ 2);
    _verticalScroll = ScrollController()..addListener(_onVerticalScroll);
    _verticalRestorePending = true;
  }

  void _resetControllersFor(int page) {
    final oldHorizontal = _horizontalController;
    final oldDouble = _doubleController;
    final oldVertical = _verticalScroll;
    _page = page.clamp(0, _pageCount > 0 ? _pageCount - 1 : 0);
    _horizontalController = PageController(initialPage: _page);
    _doubleController = PageController(initialPage: _page ~/ 2);
    _verticalScroll = ScrollController()..addListener(_onVerticalScroll);
    _verticalRestorePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldHorizontal?.dispose();
      oldDouble?.dispose();
      oldVertical?.dispose();
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _horizontalController?.dispose();
    _doubleController?.dispose();
    _verticalScroll?.dispose();
    super.dispose();
  }

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _chromeVisible) {
        setState(() => _chromeVisible = false);
      }
    });
  }

  void _toggleChrome() {
    HapticFeedback.selectionClick();
    setState(() => _chromeVisible = !_chromeVisible);
    if (_chromeVisible) _scheduleAutoHide();
  }

  void _preloadAround(int page) {
    for (final offset in const [-1, 1, 2]) {
      final index = page + offset;
      if (index < 0 || index >= _pageCount) continue;
      final file = widget.document.pageFile(index);
      if (!file.existsSync()) continue;
      FileImage(file).resolve(ImageConfiguration.empty);
    }
  }

  void _setPage(int page, {bool persist = true}) {
    if (page < 0 || page >= _pageCount) return;
    if (page != _page) {
      setState(() => _page = page);
      _preloadAround(page);
    }
    if (persist) widget.onPageChanged(_page);
  }

  void _jumpToPage(int page) {
    final target = page.clamp(0, _pageCount - 1);
    final settings = ref.read(readerSettingsProvider);
    switch (settings.comicMode) {
      case ComicReadingMode.horizontal:
        _horizontalController?.jumpToPage(target);
        _setPage(target);
      case ComicReadingMode.doublePage:
        _doubleController?.jumpToPage(target ~/ 2);
        _setPage((target ~/ 2) * 2);
      case ComicReadingMode.vertical:
        if (!_verticalScroll!.hasClients) return;
        final offset = _offsetForPage(target);
        _verticalScroll!.jumpTo(
          offset.clamp(0.0, _verticalScroll!.position.maxScrollExtent),
        );
        _setPage(target);
    }
  }

  void _turnPage(int delta) {
    final settings = ref.read(readerSettingsProvider);
    const duration = Duration(milliseconds: 300);
    const curve = Curves.easeOutCubic;
    if (settings.comicMode == ComicReadingMode.doublePage) {
      final spreadCount = (_pageCount + 1) ~/ 2;
      if (spreadCount <= 0) return;
      final current = (_doubleController?.page?.round() ?? _page ~/ 2) + delta;
      final target = current.clamp(0, spreadCount - 1);
      final controller = _doubleController;
      if (controller != null && controller.hasClients) {
        controller.animateToPage(target, duration: duration, curve: curve);
      } else {
        controller?.jumpToPage(target);
      }
      _setPage(target * 2);
    } else {
      final target = (_page + delta).clamp(0, _pageCount - 1);
      if (target == _page) return;
      final controller = _horizontalController;
      if (controller != null && controller.hasClients) {
        controller.animateToPage(target, duration: duration, curve: curve);
      } else {
        controller?.jumpToPage(target);
      }
      _setPage(target);
    }
  }

  // ---------------------------------------------------------------------------
  // 纵向连续滚动布局计算（基于图片真实尺寸，精确定位与恢复进度）
  // ---------------------------------------------------------------------------

  void _ensureVerticalLayout(double width) {
    if (width <= 0 || _pageCount == 0) return;
    if (_verticalWidth == width &&
        _verticalPrefix.length == _pageCount + 1) {
      return;
    }
    _verticalWidth = width;
    final prefix = List<double>.filled(_pageCount + 1, 0);
    for (var i = 0; i < _pageCount; i++) {
      prefix[i + 1] = prefix[i] + width * _manifest.pageHeightRatio(i);
    }
    _verticalPrefix = prefix;
    _verticalRestorePending = true;
  }

  double _offsetForPage(int page) {
    if (page <= 0 || _verticalPrefix.length <= 1) return 0;
    final index = page.clamp(0, _verticalPrefix.length - 1);
    return _verticalPrefix[index];
  }

  int _pageForOffset(double offset) {
    if (_verticalPrefix.length <= 1) return 0;
    var lo = 0;
    var hi = _pageCount - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_verticalPrefix[mid] <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  void _onVerticalScroll() {
    final controller = _verticalScroll;
    if (controller == null || !controller.hasClients) return;
    if (_verticalPrefix.length <= 1) return;
    final page = _pageForOffset(controller.offset);
    if (page != _page) _setPage(page);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final settings = ref.read(readerSettingsProvider);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      _turnPage(settings.comicRtl ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _turnPage(settings.comicRtl ? 1 : -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.space) {
      _turnPage(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _turnPage(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      widget.onExit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ReaderSettings>(readerSettingsProvider, (prev, next) {
      if (prev == null) return;
      if (prev.comicMode != next.comicMode ||
          (prev.comicRtl != next.comicRtl &&
              next.comicMode != ComicReadingMode.vertical)) {
        _resetControllersFor(_page);
      }
    });

    final settings = ref.watch(readerSettingsProvider);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: (node, event) => _handleKeyEvent(node, event),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildContent(settings),
            _buildTopBar(settings),
            _buildBottomBar(settings),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(ReaderSettings settings) {
    switch (settings.comicMode) {
      case ComicReadingMode.horizontal:
        return _buildHorizontal(settings);
      case ComicReadingMode.doublePage:
        return _buildDoublePage(settings);
      case ComicReadingMode.vertical:
        return _buildVertical();
    }
  }

  Widget _pageLoading(BuildContext context, ImageChunkEvent? event) {
    return const Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: Colors.white38,
        ),
      ),
    );
  }

  Widget _pageError(BuildContext context, Object error, StackTrace? stack) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, size: 40, color: Colors.white38),
          SizedBox(height: 10),
          Text(
            '页面加载失败',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildHorizontal(ReaderSettings settings) {
    if (_pageCount == 0) return const SizedBox.shrink();
    final rtl = settings.comicRtl;
    return PageFlipGallery(
      itemCount: _pageCount,
      controller: _horizontalController!,
      reverse: rtl,
      flipEnabled: settings.comicPageFlip,
      scrollPhysics: const BouncingScrollPhysics(),
      onPageChanged: (index) {
        _setPage(index);
      },
      builder: (context, index) => _buildHorizontalPage(context, index),
      turningBuilder: (context, index) =>
          _buildHorizontalTurningPage(context, index),
    );
  }

  Widget _buildHorizontalPage(BuildContext context, int index) {
    final file = widget.document.pageFile(index);
    if (!file.existsSync()) {
      return ClipRect(
        child: PhotoView.customChild(
          backgroundDecoration: const BoxDecoration(color: Colors.black),
          disableGestures: true,
          onTapUp: (_, _, _) => _toggleChrome(),
          child: _pageError(context, 'missing', null),
        ),
      );
    }
    return ClipRect(
      child: PhotoView(
        imageProvider: FileImage(file),
        loadingBuilder: _pageLoading,
        backgroundDecoration: const BoxDecoration(color: Colors.black),
        gaplessPlayback: true,
        wantKeepAlive: true,
        initialScale: PhotoViewComputedScale.contained,
        minScale: PhotoViewComputedScale.contained,
        maxScale: PhotoViewComputedScale.covered * 3,
        filterQuality: FilterQuality.medium,
        onTapUp: (_, _, _) => _toggleChrome(),
        errorBuilder: _pageError,
      ),
    );
  }

  /// 翻页动画使用的静态页面（无缩放交互，保证渲染开销低）
  Widget _buildHorizontalTurningPage(BuildContext context, int index) {
    final file = widget.document.pageFile(index);
    if (!file.existsSync()) {
      return _pageError(context, 'missing', null);
    }
    return Image.file(
      file,
      fit: BoxFit.contain,
      alignment: Alignment.center,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: _pageError,
    );
  }

  Widget _buildDoublePage(ReaderSettings settings) {
    if (_pageCount == 0) return const SizedBox.shrink();
    final rtl = settings.comicRtl;
    final spreadCount = (_pageCount + 1) ~/ 2;
    return PageFlipGallery(
      itemCount: spreadCount,
      controller: _doubleController!,
      reverse: rtl,
      flipEnabled: settings.comicPageFlip,
      spineFlip: true,
      scrollPhysics: const BouncingScrollPhysics(),
      onPageChanged: (spread) {
        _setPage(spread * 2);
      },
      builder: (context, spread) => ClipRect(
        child: PhotoView.customChild(
          backgroundDecoration: const BoxDecoration(color: Colors.black),
          minScale: PhotoViewComputedScale.contained,
          initialScale: PhotoViewComputedScale.contained,
          maxScale: PhotoViewComputedScale.contained * 3,
          onTapUp: (_, _, _) => _toggleChrome(),
          child: _buildSpreadContent(context, spread, rtl),
        ),
      ),
      turningBuilder: (context, spread) =>
          _buildSpreadContent(context, spread, rtl),
      turningBackBuilder: (context, spread) =>
          _buildSpreadContent(context, spread, rtl),
    );
  }

  Widget _buildSpreadContent(BuildContext context, int spread, bool rtl) {
    final first = spread * 2;
    final second = first + 1;
    final hasSecond = second < _pageCount;
    final pages = hasSecond ? [first, second] : [first];
    final ordered = rtl ? pages.reversed.toList() : pages;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final index in ordered)
            Expanded(
              child: Image.file(
                widget.document.pageFile(index),
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: _pageError,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVertical() {
    if (_pageCount == 0) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        _ensureVerticalLayout(width);
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final cacheWidth = (width * dpr).round().clamp(320, 2400);

        if (_verticalRestorePending) {
          _verticalRestorePending = false;
          final target = _offsetForPage(_page);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final controller = _verticalScroll;
            if (!mounted || controller == null || !controller.hasClients) {
              return;
            }
            final clamped = target.clamp(
              0.0,
              controller.position.maxScrollExtent,
            );
            if ((controller.offset - clamped).abs() > 0.5) {
              controller.jumpTo(clamped);
            }
          });
        }

        return ListView.builder(
          controller: _verticalScroll,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          scrollCacheExtent: const ScrollCacheExtent.pixels(2000),
          itemCount: _pageCount,
          itemExtentBuilder: (index, dimensions) {
            final extentWidth = dimensions.crossAxisExtent > 0
                ? dimensions.crossAxisExtent
                : width;
            return extentWidth * _manifest.pageHeightRatio(index);
          },
          itemBuilder: (context, index) {
            final height = width * _manifest.pageHeightRatio(index);
            final file = widget.document.pageFile(index);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleChrome,
              child: SizedBox(
                height: height,
                width: width,
                child: file.existsSync()
                    ? Image.file(
                        file,
                        fit: BoxFit.contain,
                        alignment: Alignment.center,
                        gaplessPlayback: true,
                        cacheWidth: cacheWidth,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: _pageError,
                      )
                    : _pageError(context, 'missing', null),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTopBar(ReaderSettings settings) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !_chromeVisible,
        child: AnimatedOpacity(
          opacity: _chromeVisible ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xCC000000), Color(0x00000000)],
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 12, 18),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '返回',
                      icon: const Icon(
                        Icons.arrow_back_ios_new_rounded,
                        color: Colors.white,
                        size: 21,
                      ),
                      onPressed: widget.onExit,
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '第 ${_page + 1} / $_pageCount 页',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (settings.comicMode != ComicReadingMode.vertical)
                      IconButton(
                        tooltip: settings.comicPageFlip
                            ? '翻书页效果：开'
                            : '翻书页效果：关',
                        icon: Icon(
                          Icons.auto_stories_rounded,
                          color: settings.comicPageFlip
                              ? const Color(0xFFFF9A5C)
                              : Colors.white60,
                          size: 20,
                        ),
                        onPressed: () {
                          ref.read(readerSettingsProvider.notifier).update(
                                (s) => s.copyWith(
                                  comicPageFlip: !s.comicPageFlip,
                                ),
                              );
                          _scheduleAutoHide();
                        },
                      ),
                    IconButton(
                      tooltip: '页面缩略图',
                      icon: const Icon(
                        Icons.grid_view_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      onPressed: _openThumbnails,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(ReaderSettings settings) {
    return Positioned(
      // 保留在屏幕底部，随 Chrome 显示/隐藏
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_chromeVisible,
        child: AnimatedOpacity(
          opacity: _chromeVisible ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0xE6000000), Color(0x00000000)],
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 22, 14, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 2.5,
                              thumbShape:
                                  const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                              overlayShape:
                                  const RoundSliderOverlayShape(overlayRadius: 13),
                              activeTrackColor: Colors.white,
                              inactiveTrackColor: Colors.white24,
                              thumbColor: Colors.white,
                              overlayColor: Colors.white24,
                            ),
                            child: Slider(
                              value: _page.toDouble().clamp(
                                    0,
                                    (_pageCount - 1).clamp(0, double.infinity)
                                        .toDouble(),
                                  ),
                              min: 0,
                              max: (_pageCount - 1).clamp(0, double.infinity)
                                  .toDouble(),
                              onChanged: _pageCount <= 1
                                  ? null
                                  : (value) {
                                      final target = value.round();
                                      if (target != _page) {
                                        _jumpToPage(target);
                                        _scheduleAutoHide();
                                      }
                                    },
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 62,
                          child: Text(
                            '${_page + 1}/$_pageCount',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              _ModeChip(
                                icon: Icons.swap_horiz_rounded,
                                label: '横向',
                                selected: settings.comicMode ==
                                    ComicReadingMode.horizontal,
                                onTap: () => _changeMode(
                                  ComicReadingMode.horizontal,
                                ),
                              ),
                              const SizedBox(width: 8),
                              _ModeChip(
                                icon: Icons.swap_vert_rounded,
                                label: '纵向',
                                selected: settings.comicMode ==
                                    ComicReadingMode.vertical,
                                onTap: () => _changeMode(
                                  ComicReadingMode.vertical,
                                ),
                              ),
                              const SizedBox(width: 8),
                              _ModeChip(
                                icon: Icons.menu_book_rounded,
                                label: '双页',
                                selected: settings.comicMode ==
                                    ComicReadingMode.doublePage,
                                onTap: () => _changeMode(
                                  ComicReadingMode.doublePage,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (settings.comicMode != ComicReadingMode.vertical)
                          _ModeChip(
                            icon: Icons.compare_arrows_rounded,
                            label: settings.comicRtl ? '日漫右起' : '左起',
                            selected: settings.comicRtl,
                            onTap: () {
                              ref.read(readerSettingsProvider.notifier).update(
                                    (s) => s.copyWith(comicRtl: !s.comicRtl),
                                  );
                              _scheduleAutoHide();
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _changeMode(ComicReadingMode mode) {
    ref
        .read(readerSettingsProvider.notifier)
        .update((s) => s.copyWith(comicMode: mode));
    _scheduleAutoHide();
  }

  Future<void> _openThumbnails() async {
    _hideTimer?.cancel();
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (context) => _ThumbnailSheet(
        document: widget.document,
        currentPage: _page,
      ),
    );
    if (!mounted) return;
    if (selected != null) {
      _jumpToPage(selected);
    }
    if (_chromeVisible) _scheduleAutoHide();
  }
}

class _ModeChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModeChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? Colors.black : Colors.white,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.black : Colors.white,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThumbnailSheet extends StatelessWidget {
  final BookDocument document;
  final int currentPage;

  const _ThumbnailSheet({
    required this.document,
    required this.currentPage,
  });

  @override
  Widget build(BuildContext context) {
    final count = document.manifest.pages.length;
    final height = MediaQuery.sizeOf(context).height * 0.72;
    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: Color(0xFF12141B),
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '页面缩略图 · 共 $count 页',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white60,
                      size: 21,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 108,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.68,
                ),
                itemCount: count,
                itemBuilder: (context, index) {
                  final selected = index == currentPage;
                  final file = document.pageFile(index);
                  return GestureDetector(
                    onTap: () => Navigator.of(context).pop(index),
                    child: Column(
                      children: [
                        Expanded(
                          child: Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E222D),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: selected
                                    ? const Color(0xFFFF7A2F)
                                    : Colors.white10,
                                width: selected ? 2 : 0.6,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: file.existsSync()
                                ? Image.file(
                                    file,
                                    fit: BoxFit.cover,
                                    cacheWidth: 180,
                                    gaplessPlayback: true,
                                    errorBuilder: (_, _, _) => const Icon(
                                      Icons.broken_image_outlined,
                                      color: Colors.white24,
                                      size: 22,
                                    ),
                                  )
                                : const Icon(
                                    Icons.broken_image_outlined,
                                    color: Colors.white24,
                                    size: 22,
                                  ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected
                                ? const Color(0xFFFF9A5C)
                                : Colors.white54,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
