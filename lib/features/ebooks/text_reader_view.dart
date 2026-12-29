import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ebooks/chapter_html_parser.dart';
import '../../domain/ebooks/book_document.dart';
import '../../domain/ebooks/ebook_models.dart';
import '../../domain/models/reader_settings.dart';
import 'ebook_providers.dart';

/// 文字电子书阅读器：自定义 XHTML 块级排版渲染、主题/字号/行距/衬线设置、
/// 目录跳转、章节进度记忆与文本选择。
class TextReaderView extends ConsumerStatefulWidget {
  final BookDocument document;
  final String title;
  final EbookProgress? initialProgress;
  final ValueChanged<EbookProgress> onProgress;
  final VoidCallback onExit;

  const TextReaderView({
    super.key,
    required this.document,
    required this.title,
    this.initialProgress,
    required this.onProgress,
    required this.onExit,
  });

  @override
  ConsumerState<TextReaderView> createState() => _TextReaderViewState();
}

class _TextReaderViewState extends ConsumerState<TextReaderView> {
  late int _chapter;
  List<Map<String, dynamic>>? _blocks;
  bool _loading = true;
  String? _error;
  int _loadToken = 0;

  late final ScrollController _scroll;
  bool _chromeVisible = true;
  Timer? _hideTimer;
  Timer? _progressTimer;
  double _pendingFraction = 0;

  Offset? _pointerDownPos;
  DateTime? _pointerDownAt;

  BookManifest get _manifest => widget.document.manifest;
  int get _chapterCount => _manifest.chapters.length;

  @override
  void initState() {
    super.initState();
    final initialChapter =
        (widget.initialProgress?.chapter ?? 0).clamp(0, _chapterCount - 1);
    _chapter = initialChapter;
    _pendingFraction = widget.initialProgress?.chapterFraction ?? 0;
    _scroll = ScrollController()..addListener(_onScroll);
    _loadChapter(initialChapter, restoreFraction: _pendingFraction);
    _scheduleAutoHide();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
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

  Future<void> _loadChapter(
    int index, {
    double restoreFraction = 0,
  }) async {
    if (_chapterCount == 0) return;
    final target = index.clamp(0, _chapterCount - 1);
    final token = ++_loadToken;
    _progressTimer?.cancel();
    setState(() {
      _chapter = target;
      _loading = true;
      _error = null;
      _blocks = null;
    });
    try {
      final file = widget.document.chapterFile(target);
      final html = await file.readAsString();
      final baseDir = widget.document.directory;
      final blocks = await Isolate.run(() => parseChapterBlocks(html, baseDir));
      if (!mounted || token != _loadToken) return;
      setState(() {
        _blocks = blocks;
        _loading = false;
      });
      _restoreScroll(restoreFraction);
      _emitProgress();
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _error = '章节加载失败：$e';
        _loading = false;
      });
    }
  }

  void _restoreScroll(double fraction) {
    if (fraction <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final max = _scroll.position.maxScrollExtent;
      if (max <= 0) return;
      _scroll.jumpTo(max * fraction.clamp(0.0, 1.0));
    });
  }

  void _onScroll() {
    _progressTimer?.cancel();
    _progressTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) _emitProgress();
    });
  }

  double get _chapterFraction {
    if (!_scroll.hasClients) return 0;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return 0;
    return (_scroll.offset / max).clamp(0.0, 1.0);
  }

  void _emitProgress() {
    final total = _chapterCount;
    if (total == 0) return;
    final frac = _chapterFraction;
    final global = ((_chapter + frac) / total).clamp(0.0, 1.0);
    widget.onProgress(
      EbookProgress(
        chapter: _chapter,
        chapterFraction: frac,
        fraction: global,
        finished: _chapter >= total - 1 && frac > 0.985,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void _goToChapter(int index, {double fraction = 0}) {
    if (index < 0 || index >= _chapterCount) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _loadChapter(index, restoreFraction: fraction);
  }

  void _scrollBy(double delta) {
    if (!_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final target = (_scroll.offset + delta).clamp(0.0, max);
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final page = MediaQuery.sizeOf(context).height * 0.82;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.space) {
      _scrollBy(page);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.pageUp) {
      _scrollBy(-page);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _goToChapter(_chapter - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _goToChapter(_chapter + 1);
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
    final settings = ref.watch(readerSettingsProvider);
    final palette = ReaderThemePalette.byIndex(settings.textThemeIndex);

    return Scaffold(
      backgroundColor: Color(palette.background),
      body: Focus(
        autofocus: true,
        onKeyEvent: (node, event) => _handleKeyEvent(node, event),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildContent(palette, settings),
            _buildTopBar(palette, settings),
            _buildBottomBar(palette, settings),
          ],
        ),
      ),
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointerDownPos = event.position;
    _pointerDownAt = DateTime.now();
  }

  void _onPointerUp(PointerUpEvent event) {
    final down = _pointerDownPos;
    final at = _pointerDownAt;
    _pointerDownPos = null;
    _pointerDownAt = null;
    if (down == null || at == null) return;
    final elapsed = DateTime.now().difference(at).inMilliseconds;
    if (elapsed > 260) return;
    if ((event.position - down).distance > 12) return;
    _toggleChrome();
  }

  Widget _buildContent(
    ReaderThemePalette palette,
    ReaderSettings settings,
  ) {
    final bg = Color(palette.background);
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: Color(palette.text).withValues(alpha: 0.7),
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.menu_book_outlined,
                size: 40,
                color: Color(palette.muted),
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(palette.text), fontSize: 14),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => _loadChapter(_chapter),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    final blocks = _blocks ?? const <Map<String, dynamic>>[];
    final topInset = MediaQuery.paddingOf(context).top;
    final textStyle = _bodyTextStyle(palette, settings);

    return Listener(
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerUp,
      behavior: HitTestBehavior.translucent,
      child: SelectionArea(
        child: ListView.builder(
          controller: _scroll,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: EdgeInsets.fromLTRB(
            22,
            topInset + 30,
            22,
            MediaQuery.paddingOf(context).bottom + 48,
          ),
          itemCount: blocks.length + 1,
          itemBuilder: (context, index) {
            if (index == blocks.length) {
              return _buildChapterFooter(palette, bg);
            }
            return _buildBlock(
              blocks[index],
              palette,
              settings,
              textStyle,
            );
          },
        ),
      ),
    );
  }

  TextStyle _bodyTextStyle(
    ReaderThemePalette palette,
    ReaderSettings settings,
  ) {
    final serif = settings.textSerif;
    return TextStyle(
      fontSize: settings.textFontSize.toDouble(),
      height: settings.textLineHeight,
      color: Color(palette.text),
      fontFamily: serif ? 'Georgia' : null,
      fontFamilyFallback: serif
          ? const ['Songti SC', 'Noto Serif CJK SC', 'Noto Serif', 'serif']
          : null,
      letterSpacing: 0.2,
    );
  }

  Widget _buildChapterFooter(ReaderThemePalette palette, Color bg) {
    final hasPrev = _chapter > 0;
    final hasNext = _chapter < _chapterCount - 1;
    final textColor = Color(palette.text);
    final muted = Color(palette.muted);
    return Padding(
      padding: const EdgeInsets.only(top: 34, bottom: 10),
      child: Column(
        children: [
          Text(
            '第 ${_chapter + 1} / $_chapterCount 章 · 完',
            style: TextStyle(
              fontSize: 12.5,
              color: muted,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: hasPrev ? () => _goToChapter(_chapter - 1) : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: textColor,
                    side: BorderSide(color: muted.withValues(alpha: 0.4)),
                  ),
                  icon: const Icon(Icons.chevron_left_rounded, size: 18),
                  label: const Text('上一章'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: hasNext ? () => _goToChapter(_chapter + 1) : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: Color(palette.text),
                    foregroundColor: bg,
                  ),
                  icon: const Icon(Icons.chevron_right_rounded, size: 18),
                  label: const Text('下一章'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBlock(
    Map<String, dynamic> block,
    ReaderThemePalette palette,
    ReaderSettings settings,
    TextStyle baseStyle,
  ) {
    final type = block['type'] as String? ?? 'paragraph';
    final spans = (block['spans'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final paletteMuted = Color(palette.muted);
    final accent = Color(palette.text).withValues(alpha: 0.72);

    switch (type) {
      case 'hr':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Divider(
            height: 1,
            thickness: 0.8,
            color: paletteMuted.withValues(alpha: 0.35),
          ),
        );
      case 'image':
        final src = block['src'] as String? ?? '';
        final file = File(src);
        if (src.isEmpty || !file.existsSync()) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Center(
            child: Image.file(
              file,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        );
      case 'heading':
        final level = (block['level'] as num?)?.toInt() ?? 2;
        final scale = switch (level) {
          1 => 1.55,
          2 => 1.32,
          3 => 1.16,
          _ => 1.06,
        };
        final style = baseStyle.copyWith(
          fontSize: baseStyle.fontSize! * scale,
          fontWeight: FontWeight.w700,
          height: 1.35,
        );
        return Padding(
          padding: EdgeInsets.only(top: level <= 2 ? 22 : 16, bottom: 10),
          child: Text.rich(_buildTextSpan(spans, style, accent)),
        );
      case 'quote':
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.only(left: 14),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: paletteMuted.withValues(alpha: 0.55),
                width: 3,
              ),
            ),
          ),
          child: Text.rich(
            _buildTextSpan(
              spans,
              baseStyle.copyWith(color: paletteMuted),
              accent,
            ),
          ),
        );
      case 'bullet':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, top: 1),
                child: Text('•', style: baseStyle.copyWith(fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(_buildTextSpan(spans, baseStyle, accent)),
              ),
            ],
          ),
        );
      case 'pre':
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: paletteMuted.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text.rich(
              _buildTextSpan(
                spans,
                baseStyle.copyWith(
                  fontFamily: 'monospace',
                  fontSize: (baseStyle.fontSize ?? 16) * 0.86,
                  height: 1.55,
                ),
                accent,
              ),
            ),
          ),
        );
      case 'paragraph':
      default:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text.rich(_buildTextSpan(spans, baseStyle, accent)),
        );
    }
  }

  TextSpan _buildTextSpan(
    List<Map<String, dynamic>> spans,
    TextStyle base,
    Color accent,
  ) {
    final children = <InlineSpan>[];
    for (final s in spans) {
      final text = s['t'] as String? ?? '';
      if (text.isEmpty) continue;
      final underline = s['u'] == true;
      final strike = s['s'] == true;
      TextDecoration? decoration;
      if (underline && strike) {
        decoration = TextDecoration.combine([
          TextDecoration.underline,
          TextDecoration.lineThrough,
        ]);
      } else if (underline) {
        decoration = TextDecoration.underline;
      } else if (strike) {
        decoration = TextDecoration.lineThrough;
      }
      final mono = s['m'] == true;
      final link = s['l'] == true;
      children.add(
        TextSpan(
          text: text,
          style: base.copyWith(
            fontWeight: s['b'] == true ? FontWeight.w700 : null,
            fontStyle: s['i'] == true ? FontStyle.italic : null,
            decoration: decoration,
            decorationColor: base.color,
            fontFamily: mono ? 'monospace' : null,
            color: link ? accent : null,
          ),
        ),
      );
    }
    return TextSpan(style: base, children: children);
  }

  Color _barForeground(ReaderThemePalette palette) => Color(palette.text);

  Widget _buildTopBar(
    ReaderThemePalette palette,
    ReaderSettings settings,
  ) {
    final bg = Color(palette.background);
    final fg = _barForeground(palette);
    final muted = Color(palette.muted);
    final title = _chapterCount > 0 && _chapter < _chapterCount
        ? _manifest.chapters[_chapter].title
        : widget.title;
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
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [bg.withValues(alpha: 0.97), bg.withValues(alpha: 0)],
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 12, 16),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '返回',
                      icon: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        color: fg,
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
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: fg,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '第 ${_chapter + 1} / $_chapterCount 章 · ${widget.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: muted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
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

  Widget _buildBottomBar(
    ReaderThemePalette palette,
    ReaderSettings settings,
  ) {
    final bg = Color(palette.background);
    final fg = _barForeground(palette);
    final muted = Color(palette.muted);
    final progress = _chapterCount == 0
        ? 0.0
        : ((_chapter + _chapterFraction) / _chapterCount).clamp(0.0, 1.0);

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !_chromeVisible,
        child: AnimatedOpacity(
          opacity: _chromeVisible ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [bg.withValues(alpha: 0.97), bg.withValues(alpha: 0)],
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 2.6,
                                backgroundColor: muted.withValues(alpha: 0.24),
                                valueColor: AlwaysStoppedAnimation<Color>(fg),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '${(progress * 100).toStringAsFixed(0)}%',
                            style: TextStyle(
                              color: muted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _BarButton(
                          icon: Icons.skip_previous_rounded,
                          label: '上一章',
                          color: _chapter > 0 ? fg : muted.withValues(alpha: 0.4),
                          onTap: _chapter > 0
                              ? () => _goToChapter(_chapter - 1)
                              : null,
                        ),
                        _BarButton(
                          icon: Icons.list_rounded,
                          label: '目录',
                          color: fg,
                          onTap: _openToc,
                        ),
                        _BarButton(
                          icon: Icons.text_fields_rounded,
                          label: '排版',
                          color: fg,
                          onTap: _openSettings,
                        ),
                        _BarButton(
                          icon: Icons.skip_next_rounded,
                          label: '下一章',
                          color: _chapter < _chapterCount - 1
                              ? fg
                              : muted.withValues(alpha: 0.4),
                          onTap: _chapter < _chapterCount - 1
                              ? () => _goToChapter(_chapter + 1)
                              : null,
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

  Future<void> _openToc() async {
    _hideTimer?.cancel();
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (context) => _TocSheet(
        chapters: _manifest.chapters,
        currentChapter: _chapter,
      ),
    );
    if (!mounted) return;
    if (selected != null && selected != _chapter) {
      _goToChapter(selected);
    }
    if (_chromeVisible) _scheduleAutoHide();
  }

  Future<void> _openSettings() async {
    _hideTimer?.cancel();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (context) => const _ReaderSettingsSheet(),
    );
    if (!mounted) return;
    if (_chromeVisible) _scheduleAutoHide();
  }
}

class _BarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  const _BarButton({
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 28,
      highlightColor: Colors.transparent,
      splashColor: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 21, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TocSheet extends StatelessWidget {
  final List<BookChapter> chapters;
  final int currentChapter;

  const _TocSheet({
    required this.chapters,
    required this.currentChapter,
  });

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.42,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFF12141B),
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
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
                padding: const EdgeInsets.fromLTRB(18, 12, 12, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '目录 · 共 ${chapters.length} 章',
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
                child: ListView.builder(
                  controller: scrollController,
                  itemCount: chapters.length,
                  itemExtent: 48,
                  itemBuilder: (context, index) {
                    final selected = index == currentChapter;
                    final chapter = chapters[index];
                    return InkWell(
                      onTap: () => Navigator.of(context).pop(index),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        alignment: Alignment.centerLeft,
                        decoration: BoxDecoration(
                          color: selected
                              ? const Color(0xFFFF7A2F).withValues(alpha: 0.12)
                              : null,
                          border: Border(
                            bottom: BorderSide(
                              color: Colors.white.withValues(alpha: 0.05),
                              width: 0.6,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 38,
                              child: Text(
                                '${index + 1}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: selected
                                      ? const Color(0xFFFF9A5C)
                                      : Colors.white38,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                chapter.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: selected
                                      ? const Color(0xFFFF9A5C)
                                      : Colors.white.withValues(alpha: 0.82),
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (selected)
                              const Icon(
                                Icons.play_arrow_rounded,
                                size: 17,
                                color: Color(0xFFFF9A5C),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ReaderSettingsSheet extends ConsumerWidget {
  const _ReaderSettingsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(readerSettingsProvider);
    final notifier = ref.read(readerSettingsProvider.notifier);

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF12141B),
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '阅读排版',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),
              const _SettingLabel('主题'),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var i = 0; i < ReaderThemePalette.palettes.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: _ThemeSwatch(
                        palette: ReaderThemePalette.palettes[i],
                        selected: settings.textThemeIndex == i,
                        onTap: () => notifier.update(
                          (s) => s.copyWith(textThemeIndex: i),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  const _SettingLabel('字号'),
                  const Spacer(),
                  Text(
                    '${settings.textFontSize}',
                    style: const TextStyle(
                      color: Color(0xFFFF9A5C),
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: settings.textFontSize.toDouble().clamp(14, 30),
                min: 14,
                max: 30,
                divisions: 16,
                onChanged: (v) => notifier.update(
                  (s) => s.copyWith(textFontSize: v.round()),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const _SettingLabel('行距'),
                  const Spacer(),
                  Text(
                    settings.textLineHeight.toStringAsFixed(2),
                    style: const TextStyle(
                      color: Color(0xFFFF9A5C),
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Slider(
                value: settings.textLineHeight.clamp(1.3, 2.4),
                min: 1.3,
                max: 2.4,
                divisions: 11,
                onChanged: (v) => notifier.update(
                  (s) => s.copyWith(
                    textLineHeight: (v * 10).round() / 10,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const _SettingLabel('衬线字体'),
                  const Spacer(),
                  Switch(
                    value: settings.textSerif,
                    onChanged: (v) => notifier.update(
                      (s) => s.copyWith(textSerif: v),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingLabel extends StatelessWidget {
  final String text;

  const _SettingLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: Colors.white70,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  final ReaderThemePalette palette;
  final bool selected;
  final VoidCallback onTap;

  const _ThemeSwatch({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Color(palette.background),
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? const Color(0xFFFF9A5C)
                    : Colors.white.withValues(alpha: 0.18),
                width: selected ? 2.2 : 1,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              '文',
              style: TextStyle(
                color: Color(palette.text),
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            palette.name,
            style: TextStyle(
              fontSize: 10.5,
              color: selected
                  ? const Color(0xFFFF9A5C)
                  : Colors.white54,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
