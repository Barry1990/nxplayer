import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/storage/local_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../data/baidupan/baidu_exceptions.dart';
import '../../data/baidupan/baidu_oauth.dart';
import '../../data/baidupan/baidu_pan_client.dart';
import '../../data/baidupan/baidu_pan_provider.dart';
import '../../data/baidupan/baidu_token_manager.dart';
import '../../data/baidupan/baidu_token_store.dart';
import '../../domain/models/cloud_library.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';
import '../ebooks/ebook_providers.dart';
import '../music/music_enrichment_providers.dart';
import '../music/music_library_providers.dart';

class BaiduAuthResult {
  final ServerConfig config;
  final bool scanned;
  final int totalVideos;
  final int totalBooks;
  final String? warning;

  const BaiduAuthResult({
    required this.config,
    required this.scanned,
    this.totalVideos = 0,
    this.totalBooks = 0,
    this.warning,
  });
}

enum _AuthPhase { intro, authorizing, scanning, error }

/// 百度网盘授权弹层：OAuth 授权 → 获取账号信息 → 首次扫描授权目录。
class BaiduAuthSheet extends ConsumerStatefulWidget {
  final ServerConfig? existing;

  const BaiduAuthSheet({super.key, this.existing});

  @override
  ConsumerState<BaiduAuthSheet> createState() => _BaiduAuthSheetState();
}

class _BaiduAuthSheetState extends ConsumerState<BaiduAuthSheet> {
  _AuthPhase _phase = _AuthPhase.intro;
  String _stage = 'waiting_browser';
  String _scanRoot = '';
  int _scanPage = 0;
  int _scanned = 0;
  bool _scanningBooks = false;
  int _bookScanned = 0;
  bool _scanningMusic = false;
  int _musicScanned = 0;
  String? _error;
  ServerConfig? _config;
  Completer<void>? _cancelCompleter;

  @override
  void dispose() {
    final cancel = _cancelCompleter;
    if (cancel != null && !cancel.isCompleted) {
      cancel.complete();
    }
    super.dispose();
  }

  Future<void> _start() async {
    final previous = _cancelCompleter;
    if (previous != null && !previous.isCompleted) previous.complete();
    final cancel = Completer<void>();
    _cancelCompleter = cancel;

    setState(() {
      _phase = _AuthPhase.authorizing;
      _stage = 'waiting_browser';
      _error = null;
      _config = null;
      _scanned = 0;
      _scanPage = 0;
      _scanRoot = '';
    });

    final oauth = ref.read(baiduOAuthProvider);
    final tokenStore = ref.read(baiduTokenStoreProvider);
    final storage = ref.read(localStorageProvider);
    final serverId = widget.existing?.id ?? 'baidu_${const Uuid().v4()}';

    try {
      final token = await oauth.authorize(
        cancel: cancel.future,
        onStage: (stage) {
          if (!mounted) return;
          setState(() => _stage = stage);
        },
      );
      if (!mounted) return;

      await tokenStore.write(serverId, token);
      await _syncLibraries(storage, serverId, token.authorizedPaths);

      final info = await _fetchUserInfo(
        serverId: serverId,
        tokenStore: tokenStore,
        oauth: oauth,
      );
      if (!mounted) return;

      final uk = info.uk.trim().isNotEmpty ? info.uk.trim() : 'baidu_$serverId';
      final displayName = (widget.existing?.name.trim().isNotEmpty ?? false)
          ? widget.existing!.name.trim()
          : info.displayName;
      final config = ServerConfig(
        id: serverId,
        name: displayName,
        type: ServerType.baiduPan,
        url: 'pan.baidu.com',
        username: info.displayName,
        userId: uk,
        accessToken: '',
        createdAt: widget.existing?.createdAt ?? DateTime.now(),
        authorizedPaths: token.authorizedPaths,
        avatarUrl: info.avatarUrl.isEmpty ? null : info.avatarUrl,
        vipType: info.vipType,
      );

      setState(() {
        _config = config;
        _phase = _AuthPhase.scanning;
        _scanned = 0;
        _scanPage = 0;
        _scanRoot = '';
      });
      await _runScan(
        config: config,
        storage: storage,
        tokenStore: tokenStore,
        oauth: oauth,
      );
    } catch (e) {
      if (!mounted) return;
      if (e is BaiduAuthException && e.message == '已取消授权') {
        setState(() => _phase = _AuthPhase.intro);
        return;
      }
      setState(() {
        _phase = _AuthPhase.error;
        _error = _messageOf(e);
      });
    }
  }

  /// 首次授权时按目录名自动生成媒体库；重新授权时裁剪超出新授权范围的目录。
  Future<void> _syncLibraries(
    LocalStorage storage,
    String serverId,
    List<String> authorizedPaths,
  ) async {
    final existing = storage.loadCloudLibraries(serverId);
    if (existing.isEmpty) {
      final auto = librariesFromAuthorizedPaths(authorizedPaths);
      if (auto.isNotEmpty) {
        await storage.saveCloudLibraries(serverId, auto);
      }
      return;
    }
    final scoped = filterCloudLibrariesUnderRoots(existing, authorizedPaths);
    if (scoped.length != existing.length) {
      await storage.saveCloudLibraries(serverId, scoped);
    }
  }

  Future<BaiduUserInfo> _fetchUserInfo({
    required String serverId,
    required BaiduTokenStore tokenStore,
    required BaiduOAuthService oauth,
  }) async {
    try {
      final manager = BaiduTokenManager(
        serverId: serverId,
        store: tokenStore,
        oauth: oauth,
      );
      final client = BaiduPanClient(tokenManager: manager);
      return await client.uinfo();
    } on BaiduApiException {
      // uinfo 接口权限不可用时允许继续，使用占位账号信息
      return const BaiduUserInfo(
        uk: '',
        baiduName: '',
        netdiskName: '百度网盘',
        avatarUrl: '',
        vipType: 0,
      );
    }
  }

  Future<void> _runScan({
    required ServerConfig config,
    required LocalStorage storage,
    required BaiduTokenStore tokenStore,
    required BaiduOAuthService oauth,
  }) async {
    setState(() {
      _phase = _AuthPhase.scanning;
      _error = null;
      _scanned = 0;
      _scanPage = 0;
      _scanRoot = '';
      _scanningBooks = false;
      _bookScanned = 0;
      _scanningMusic = false;
      _musicScanned = 0;
    });
    final provider = createBaiduPanProvider(
      config: config,
      storage: storage,
      tokenStore: tokenStore,
      oauth: oauth,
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
              config,
              onEbookProgress: (count) {
                if (!mounted) return;
                setState(() => _bookScanned = count);
              },
            );
        totalBooks = outcome?.totalBooks ?? 0;
      } catch (_) {
        // 电子书扫描失败不影响影视库授权完成
      }
      if (!mounted) return;
      setState(() {
        _scanningMusic = true;
        _musicScanned = 0;
      });
      try {
        final outcome = await ref
            .read(musicLibraryProvider.notifier)
            .scanServer(
              config,
              onProgress: (count) {
                if (!mounted) return;
                setState(() => _musicScanned = count);
              },
            );
        if (outcome.totalTracks > 0 && mounted) {
          Future<void>.microtask(() {
            unawaited(
              ref.read(musicEnrichmentProvider.notifier).ensureEnriched(),
            );
          });
        }
      } catch (_) {
        // 音乐扫描失败不影响影视库与电子书授权完成
      }
      if (!mounted) return;
      Navigator.of(context).pop(
        BaiduAuthResult(
          config: config,
          scanned: true,
          totalVideos: result.totalVideos,
          totalBooks: totalBooks,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _AuthPhase.error;
        _error = '扫描失败：${_messageOf(e)}';
      });
    }
  }

  void _retry() {
    final config = _config;
    if (config != null) {
      _runScan(
        config: config,
        storage: ref.read(localStorageProvider),
        tokenStore: ref.read(baiduTokenStoreProvider),
        oauth: ref.read(baiduOAuthProvider),
      );
      return;
    }
    _start();
  }

  void _skipScan() {
    final config = _config;
    if (config == null) return;
    Navigator.of(context).pop(
      BaiduAuthResult(
        config: config,
        scanned: false,
        warning: '已授权，但尚未完成扫描，可在服务器卡片中重新扫描',
      ),
    );
  }

  void _close() {
    final cancel = _cancelCompleter;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
    Navigator.of(context).pop();
  }

  String _messageOf(Object e) {
    if (e is BaiduAuthException) return e.message;
    if (e is BaiduApiException) return e.message;
    return '$e';
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    final configured = ref.watch(baiduConfigProvider).isConfigured;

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
                      isEditing ? '重新授权百度网盘' : '连接百度网盘',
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
                    onPressed: _close,
                  ),
                ],
              ),
              const SizedBox(height: 2),
              const Text(
                '授权指定目录后，将按媒体库目录类型定向扫描其中的影视与电子书（.mobi / .azw3），通过 SVIP 直链流畅播放与阅读',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 22),
              if (!configured) ...[
                _buildErrorBox('当前安装包未注入百度网盘应用凭证（BAIDU_APP_KEY / BAIDU_SECRET_KEY），请重新构建安装'),
              ] else
                ..._buildBody(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBody() {
    switch (_phase) {
      case _AuthPhase.intro:
        return [
          _buildIntro(),
          const SizedBox(height: 20),
          SizedBox(
            height: 50,
            child: FilledButton.icon(
              onPressed: _start,
              icon: const Icon(Icons.open_in_browser_rounded, size: 19),
              label: Text(
                widget.existing != null ? '重新授权' : '前往浏览器授权',
                style: const TextStyle(fontSize: 15),
              ),
            ),
          ),
        ];
      case _AuthPhase.authorizing:
        return [
          _buildProgress(
            spinner: true,
            title: _stageTitle(),
            subtitle: '如未自动跳转浏览器，请返回桌面手动打开系统浏览器完成授权；若浏览器停留在 127.0.0.1 地址加载中，直接切回本应用即可继续',
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 46,
            child: OutlinedButton(
              onPressed: _close,
              child: const Text('取消授权'),
            ),
          ),
        ];
      case _AuthPhase.scanning:
        return [
          _buildProgress(
            spinner: true,
            title: _scanningMusic
                ? '正在扫描网盘音乐…'
                : (_scanningBooks ? '正在扫描网盘电子书…' : '正在扫描网盘视频…'),
            subtitle: _scanningMusic
                ? '正在查找 MP3 / FLAC / WAV 等音频文件\n已发现 $_musicScanned 首'
                : (_scanningBooks
                    ? '正在查找 .mobi / .azw3 漫画与电子书\n已发现 $_bookScanned 本'
                    : (_scanRoot.isEmpty
                        ? '正在连接网盘读取目录，请保持应用在前台'
                        : '目录 $_scanRoot · 第 $_scanPage 页\n已发现 $_scanned 个视频（仅读取文件列表，不会下载视频）')),
          ),
          const SizedBox(height: 18),
          const Text(
            '首次扫描完成后会缓存目录索引，后续进入应用无需重复扫描',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppTheme.textTertiary, height: 1.4),
          ),
        ];
      case _AuthPhase.error:
        final canSkip = _config != null;
        return [
          _buildErrorBox(_error ?? '操作失败，请重试'),
          const SizedBox(height: 20),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _retry,
              child: Text(
                canSkip ? '重试扫描' : '重试授权',
                style: const TextStyle(fontSize: 15),
              ),
            ),
          ),
          if (canSkip) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: _skipScan,
              child: const Text('保存并稍后扫描'),
            ),
          ],
        ];
    }
  }

  String _stageTitle() {
    switch (_stage) {
      case 'exchanging':
        return '正在获取授权凭证…';
      default:
        return '请在浏览器中登录并完成授权…';
    }
  }

  Widget _buildIntro() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const [
          Row(
            children: [
              Icon(Icons.cloud_outlined, size: 22, color: AppTheme.primarySoft),
              SizedBox(width: 10),
              Text(
                '百度网盘 · 目录授权',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
          SizedBox(height: 12),
          _BulletLine('点击下方按钮跳转系统浏览器，使用百度账号登录并选择要授权的目录'),
          SizedBox(height: 8),
          _BulletLine('授权后可在服务器菜单「媒体库目录」中为影视 / 电子书 / 音乐指定子目录，扫描更快更精准'),
          SizedBox(height: 8),
          _BulletLine('授权有效期 30 天，过期后会自动刷新，无需重复登录'),
          SizedBox(height: 8),
          _BulletLine('播放使用百度网盘下载直链，SVIP 账号可享高速播放'),
        ],
      ),
    );
  }

  Widget _buildProgress({
    required bool spinner,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border, width: 0.8),
      ),
      child: Column(
        children: [
          if (spinner)
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.6),
            ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecondary,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBox(String message) {
    return Container(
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
              message,
              style: const TextStyle(
                color: AppTheme.danger,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BulletLine extends StatelessWidget {
  final String text;

  const _BulletLine(this.text);

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Icon(Icons.circle, size: 5, color: AppTheme.primarySoft),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecondary,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}
