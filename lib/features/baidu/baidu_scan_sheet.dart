import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/baidupan/baidu_exceptions.dart';
import '../../data/baidupan/baidu_pan_provider.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';
import '../ebooks/ebook_providers.dart';
import '../music/music_enrichment_providers.dart';
import '../music/music_library_providers.dart';

enum _ScanPhase { scanning, done, error }

/// 重新扫描百度网盘授权目录（通过同一服务端实例写入本地缓存）。
///
/// 返回 `true` 表示扫描完成，返回 `'reauth'` 表示需要重新授权。
class BaiduRescanSheet extends ConsumerStatefulWidget {
  final ServerConfig server;

  const BaiduRescanSheet({super.key, required this.server});

  @override
  ConsumerState<BaiduRescanSheet> createState() => _BaiduRescanSheetState();
}

class _BaiduRescanSheetState extends ConsumerState<BaiduRescanSheet> {
  _ScanPhase _phase = _ScanPhase.scanning;
  String _scanRoot = '';
  int _scanPage = 0;
  int _scanned = 0;
  int _totalVideos = 0;
  bool _scanningBooks = false;
  int _bookScanned = 0;
  int _totalBooks = 0;
  bool _scanningMusic = false;
  int _musicScanned = 0;
  int _totalMusic = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    setState(() {
      _phase = _ScanPhase.scanning;
      _error = null;
      _scanned = 0;
      _scanPage = 0;
      _scanRoot = '';
      _scanningBooks = false;
      _bookScanned = 0;
      _totalBooks = 0;
      _scanningMusic = false;
      _musicScanned = 0;
      _totalMusic = 0;
    });
    final provider = createBaiduPanProvider(
      config: widget.server,
      storage: ref.read(localStorageProvider),
      tokenStore: ref.read(baiduTokenStoreProvider),
      oauth: ref.read(baiduOAuthProvider),
    );
    try {
      final result = await provider.rescan(
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _scanned = p.scanned;
            _scanPage = p.page;
            _scanRoot = p.root;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _scanningBooks = true;
        _bookScanned = 0;
      });
      var totalBooks = 0;
      try {
        final outcome = await ref
            .read(ebookLibraryProvider.notifier)
            .scanServer(
              widget.server,
              onEbookProgress: (count) {
                if (!mounted) return;
                setState(() => _bookScanned = count);
              },
            );
        totalBooks = outcome?.totalBooks ?? 0;
      } catch (_) {
        // 电子书扫描失败不影响网盘视频索引更新
      }
      if (!mounted) return;
      setState(() {
        _scanningMusic = true;
        _musicScanned = 0;
      });
      var totalMusic = 0;
      try {
        final outcome = await ref
            .read(musicLibraryProvider.notifier)
            .scanServer(
              widget.server,
              onProgress: (count) {
                if (!mounted) return;
                setState(() => _musicScanned = count);
              },
            );
        totalMusic = outcome.totalTracks;
        if (totalMusic > 0 && mounted) {
          Future<void>.microtask(() {
            unawaited(
              ref.read(musicEnrichmentProvider.notifier).ensureEnriched(),
            );
          });
        }
      } catch (_) {
        // 音乐扫描失败不影响视频与电子书索引更新
      }
      if (!mounted) return;
      setState(() {
        _phase = _ScanPhase.done;
        _totalVideos = result.totalVideos;
        _totalBooks = totalBooks;
        _totalMusic = totalMusic;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _ScanPhase.error;
        _error = e is BaiduAuthException || e is BaiduApiException
            ? '$e'
            : '扫描失败：$e';
      });
    }
  }

  bool get _needsReauth {
    final message = _error ?? '';
    return message.contains('重新授权') || message.contains('已失效');
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(
          top: BorderSide(color: AppTheme.borderStrong, width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '重新扫描 · ${widget.server.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 21,
                      color: AppTheme.textSecondary,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              const Text(
                '重新读取授权目录下的视频与电子书文件列表，更新影片、剧集与书架索引',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 22),
              ..._buildBody(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBody() {
    switch (_phase) {
      case _ScanPhase.scanning:
        return [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
            decoration: BoxDecoration(
              color: AppTheme.surfaceHigh,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.border, width: 0.8),
            ),
            child: Column(
              children: [
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.6),
                ),
                const SizedBox(height: 14),
                Text(
                  _scanningMusic
                      ? '正在扫描网盘音乐…'
                      : (_scanningBooks ? '正在扫描网盘电子书…' : '正在扫描网盘视频…'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _scanningMusic
                      ? '正在查找 MP3 / FLAC / WAV 等音频文件\n已发现 $_musicScanned 首'
                      : (_scanningBooks
                          ? '正在查找 .mobi / .azw3 漫画与电子书\n已发现 $_bookScanned 本'
                          : (_scanRoot.isEmpty
                              ? '正在连接网盘读取目录'
                              : '目录 $_scanRoot · 第 $_scanPage 页\n已发现 $_scanned 个视频')),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.textSecondary,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ];
      case _ScanPhase.done:
        return [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 20),
            decoration: BoxDecoration(
              color: AppTheme.surfaceHigh,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.border, width: 0.8),
            ),
            child: Column(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: AppTheme.success.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: AppTheme.success,
                    size: 26,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  '扫描完成',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '共发现 $_totalVideos 个视频、$_totalBooks 本电子书、$_totalMusic 首歌曲，已更新本地索引',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('完成', style: TextStyle(fontSize: 15)),
            ),
          ),
        ];
      case _ScanPhase.error:
        return [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.danger.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.danger.withValues(alpha: 0.3),
                width: 0.7,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 17,
                  color: AppTheme.danger,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error ?? '扫描失败，请重试',
                    style: const TextStyle(
                      color: AppTheme.danger,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _start,
              child: const Text('重试', style: TextStyle(fontSize: 15)),
            ),
          ),
          if (_needsReauth) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(context).pop('reauth'),
              child: const Text('前往重新授权'),
            ),
          ],
        ];
    }
  }
}
