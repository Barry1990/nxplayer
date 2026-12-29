import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../app_providers.dart';
import '../settings/settings_widgets.dart';
import 'music_enrichment_providers.dart';
import 'music_library_providers.dart';
import 'music_playback_providers.dart';
import 'music_widgets.dart';

const List<int> _kCacheOptionMb = [256, 512, 1024, 2048, 4096, 10240];
const List<double> _kLyricFontSizes = [16, 18, 20, 22, 24, 26];
const List<int> _kLyricOffsetsMs = [
  -1000,
  -500,
  -300,
  -100,
  0,
  100,
  300,
  500,
  1000,
];

/// 音乐设置：边听边缓存、刮削来源、歌词显示与音乐库扫描。
class MusicSettingsPage extends ConsumerStatefulWidget {
  const MusicSettingsPage({super.key});

  @override
  ConsumerState<MusicSettingsPage> createState() => _MusicSettingsPageState();
}

class _MusicSettingsPageState extends ConsumerState<MusicSettingsPage> {
  int? _cacheBytes;
  String? _cacheServerId;
  bool _loadingCache = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshCache());
  }

  Future<void> _refreshCache() async {
    final serverId = ref.read(activeServerProvider)?.id;
    _cacheServerId = serverId;
    if (serverId == null) {
      if (mounted) setState(() => _cacheBytes = 0);
      return;
    }
    if (_loadingCache) return;
    _loadingCache = true;
    try {
      final bytes = await ref.read(musicAudioCacheProvider(serverId)).totalBytes();
      if (!mounted) return;
      setState(() => _cacheBytes = bytes);
    } catch (_) {
      if (mounted) setState(() => _cacheBytes = 0);
    } finally {
      _loadingCache = false;
    }
  }

  Future<void> _pickCacheCap(int currentBytes) async {
    final picked = await showSettingsOptionPicker<int>(
      context: context,
      title: '缓存空间上限',
      selected: currentBytes,
      options: [
        for (final mb in _kCacheOptionMb)
          (
            value: mb * 1024 * 1024,
            label: mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB',
            subtitle: mb == 1024 ? '默认' : null,
          ),
      ],
    );
    if (picked == null) return;
    await ref
        .read(musicSettingsProvider.notifier)
        .update((s) => s.copyWith(cacheMaxBytes: picked));
  }

  Future<void> _clearCache() async {
    final serverId = ref.read(activeServerProvider)?.id;
    if (serverId == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清除音频缓存'),
        content: const Text('将删除已缓存的音频文件，不会影响网盘中的原始音乐。下次播放会重新边听边缓存。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(musicAudioCacheProvider(serverId)).clear();
      await _refreshCache();
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('音频缓存已清除')));
    } catch (e) {
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('清除失败：$e')));
    }
  }

  Future<void> _pickLyricFontSize(double current) async {
    final picked = await showSettingsOptionPicker<double>(
      context: context,
      title: '歌词字体大小',
      selected: current,
      options: [
        for (final size in _kLyricFontSizes)
          (
            value: size,
            label: '${size.toInt()}',
            subtitle: size == 20 ? '默认' : null,
          ),
      ],
    );
    if (picked == null) return;
    await ref
        .read(musicSettingsProvider.notifier)
        .update((s) => s.copyWith(lyricFontSize: picked));
  }

  Future<void> _pickLyricOffset(int current) async {
    final picked = await showSettingsOptionPicker<int>(
      context: context,
      title: '歌词时间偏移',
      selected: current,
      options: [
        for (final offset in _kLyricOffsetsMs)
          (
            value: offset,
            label: offset == 0
                ? '不偏移'
                : '${offset > 0 ? '+' : ''}$offset ms',
            subtitle: offset > 0
                ? '歌词延后显示'
                : (offset < 0 ? '歌词提前显示' : null),
          ),
      ],
    );
    if (picked == null) return;
    await ref
        .read(musicSettingsProvider.notifier)
        .update((s) => s.copyWith(lyricOffsetMs: picked));
  }

  Future<void> _rescanLibrary() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final outcome = await ref.read(musicLibraryProvider.notifier).rescan();
      final hint = outcome?.hint;
      final count = ref.read(musicLibraryProvider).tracks.length;
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(hint?.message ?? '扫描完成，共 $count 首歌曲')),
        );
      if (hint == null) {
        unawaited(ref.read(musicEnrichmentProvider.notifier).ensureEnriched());
      }
    } catch (e) {
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('扫描失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(musicSettingsProvider);
    final library = ref.watch(musicLibraryProvider);
    final enrichment = ref.watch(musicEnrichmentProvider);
    final playback = ref.watch(musicPlaybackProvider);
    final activeServerId = ref.watch(activeServerProvider)?.id;

    if (activeServerId != _cacheServerId && !_loadingCache) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refreshCache());
      });
    }

    final notifier = ref.read(musicSettingsProvider.notifier);
    final usedBytes = _cacheBytes;
    final cacheSubtitle = usedBytes == null
        ? '正在统计缓存占用…'
        : usedBytes <= 0
            ? '当前没有音频缓存'
            : '已占用 ${formatBytes(usedBytes)}';
    final offset = settings.lyricOffsetMs;
    final offsetLabel =
        offset == 0 ? '不偏移' : '${offset > 0 ? '+' : ''}$offset ms';
    final scanning = library.scanning;
    final sleepLabel = playback.sleepRemaining != null
        ? '剩余 ${formatSleepRemaining(playback.sleepRemaining!)}'
        : (playback.sleepAfterTrack ? '播完当前歌曲后停止' : '未开启');

    return SettingsSubPage(
      title: '音乐设置',
      children: [
        const SettingsSectionTitle('缓存与播放'),
        SettingsGroup(
          children: [
            SettingsSwitchTile(
              icon: Icons.offline_pin_rounded,
              iconColor: AppTheme.primary,
              title: '边听边缓存',
              subtitle: '流式播放时同步缓存音频，二次播放无需重新下载',
              value: settings.cacheOnPlay,
              onChanged: (v) => unawaited(
                notifier.update((s) => s.copyWith(cacheOnPlay: v)),
              ),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.sd_storage_rounded,
              iconColor: AppTheme.accentGold,
              title: '缓存空间上限',
              subtitle: '超出上限后自动清理最久未播放的缓存',
              trailing: SettingsValueTrailing(
                _formatCacheCap(settings.cacheMaxBytes),
              ),
              onTap: () => unawaited(_pickCacheCap(settings.cacheMaxBytes)),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.cleaning_services_rounded,
              title: '清除音频缓存',
              subtitle: cacheSubtitle,
              trailing: TextButton(
                onPressed: (usedBytes ?? 0) > 0
                    ? () => unawaited(_clearCache())
                    : null,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.danger,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('清除', style: TextStyle(fontSize: 13)),
              ),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.bedtime_outlined,
              iconColor: AppTheme.primarySoft,
              title: '定时关闭',
              subtitle: '到点自动暂停播放，也可在当前歌曲播完后停止',
              trailing: SettingsValueTrailing(sleepLabel),
              onTap: () => showMusicSleepTimerSheet(context),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('刮削与歌词'),
        SettingsGroup(
          children: [
            SettingsSwitchTile(
              icon: Icons.auto_awesome_rounded,
              iconColor: AppTheme.primarySoft,
              title: '自动刮削',
              subtitle: '内嵌标签、同目录文件缺失时，在线补全歌曲信息、封面与歌词',
              value: settings.scrapeEnabled,
              onChanged: (v) => unawaited(
                notifier.update((s) => s.copyWith(scrapeEnabled: v)),
              ),
            ),
            const SettingsGroupDivider(),
            SettingsSwitchTile(
              icon: Icons.music_note_rounded,
              title: '网易云音乐',
              subtitle: '搜索歌曲信息、封面与歌词',
              value: settings.sourceNetease,
              onChanged: (v) => unawaited(
                notifier.update((s) => s.copyWith(sourceNetease: v)),
              ),
            ),
            const SettingsGroupDivider(),
            SettingsSwitchTile(
              icon: Icons.library_music_rounded,
              title: 'QQ 音乐',
              subtitle: '搜索歌曲信息、封面与歌词',
              value: settings.sourceQq,
              onChanged: (v) =>
                  unawaited(notifier.update((s) => s.copyWith(sourceQq: v))),
            ),
            const SettingsGroupDivider(),
            SettingsSwitchTile(
              icon: Icons.lyrics_rounded,
              title: 'LRCLIB',
              subtitle: '开源歌词库，提供带时间轴的同步歌词',
              value: settings.sourceLrclib,
              onChanged: (v) =>
                  unawaited(notifier.update((s) => s.copyWith(sourceLrclib: v))),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.refresh_rounded,
              iconColor: AppTheme.accentGold,
              title: '重新刮削全部',
              subtitle: enrichment.running
                  ? '正在补全 ${enrichment.done}/${enrichment.total}'
                  : '忽略已有刮削缓存，重新匹配全部歌曲的封面与歌词',
              trailing: enrichment.running
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: enrichment.running
                  ? null
                  : () => unawaited(
                      ref.read(musicEnrichmentProvider.notifier).rescanAll(),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('歌词显示'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.format_size_rounded,
              title: '歌词字体大小',
              subtitle: '正在播放页同步歌词的字号',
              trailing: SettingsValueTrailing(
                '${settings.lyricFontSize.round()}',
              ),
              onTap: () =>
                  unawaited(_pickLyricFontSize(settings.lyricFontSize)),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.timer_outlined,
              title: '歌词时间偏移',
              subtitle: '正值让歌词延后，负值让歌词提前',
              trailing: SettingsValueTrailing(offsetLabel),
              onTap: () => unawaited(_pickLyricOffset(settings.lyricOffsetMs)),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('音乐库'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.library_music_rounded,
              iconColor: AppTheme.primary,
              title: '重新扫描音乐库',
              subtitle: scanning
                  ? '正在扫描… 已发现 ${library.scannedCount} 首'
                  : '当前共 ${library.tracks.length} 首歌曲，重新读取网盘授权目录',
              trailing: scanning
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: scanning ? null : () => unawaited(_rescanLibrary()),
            ),
          ],
        ),
      ],
    );
  }
}

String _formatCacheCap(int bytes) {
  const gb = 1024 * 1024 * 1024;
  if (bytes >= gb && bytes % gb == 0) return '${bytes ~/ gb} GB';
  return '${bytes ~/ (1024 * 1024)} MB';
}
