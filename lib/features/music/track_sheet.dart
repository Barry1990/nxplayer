import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/music/music_scraper.dart';
import '../../domain/music/music_models.dart';
import 'music_enrichment_providers.dart';
import 'music_library_providers.dart';
import 'music_playback_providers.dart';
import 'music_widgets.dart';

// ---------------------------------------------------------------------------
// 交互入口
// ---------------------------------------------------------------------------

Future<void> showTrackActions(
  BuildContext context,
  MusicTrack track, {
  String? playlistId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => _TrackActionSheet(
      hostContext: context,
      trackId: track.id,
      fallback: track,
      playlistId: playlistId,
    ),
  );
}

Future<void> showTrackInfoSheet(BuildContext context, MusicTrack track) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => _TrackInfoSheet(trackId: track.id, fallback: track),
  );
}

void _toast(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

// ---------------------------------------------------------------------------
// 歌曲操作面板
// ---------------------------------------------------------------------------

class _TrackActionSheet extends ConsumerWidget {
  final BuildContext hostContext;
  final String trackId;
  final MusicTrack fallback;
  final String? playlistId;

  const _TrackActionSheet({
    required this.hostContext,
    required this.trackId,
    required this.fallback,
    this.playlistId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lookup = ref.watch(musicTrackLookupProvider);
    final track = lookup[trackId] ?? fallback;
    final isFavorite = ref.watch(
      musicLibraryProvider.select(
        (l) => l.userData.favoriteIds.contains(track.id),
      ),
    );
    final pinned = ref.watch(
      musicLibraryProvider.select(
        (l) => l.userData.pinnedCacheIds.contains(track.id),
      ),
    );

    void close() => Navigator.of(context).pop();

    return _SheetShell(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 14, 12),
            child: Row(
              children: [
                MusicCover(track: track, size: 48, radius: 10, iconSize: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${track.displayArtist} · ${track.displayAlbum}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTheme.border),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ActionRow(
                    icon: Icons.play_arrow_rounded,
                    label: '立即播放',
                    onTap: () {
                      close();
                      unawaited(
                        ref
                            .read(musicPlaybackProvider.notifier)
                            .playTracks([track]),
                      );
                    },
                  ),
                  _ActionRow(
                    icon: Icons.queue_play_next_rounded,
                    label: '下一首播放',
                    onTap: () {
                      close();
                      unawaited(
                        ref.read(musicPlaybackProvider.notifier).playNext(track),
                      );
                      _toast(hostContext, '已添加到下一首播放');
                    },
                  ),
                  _ActionRow(
                    icon: Icons.playlist_add_rounded,
                    label: '加入播放队列',
                    onTap: () {
                      close();
                      unawaited(
                        ref.read(musicPlaybackProvider.notifier).addToQueue(track),
                      );
                      _toast(hostContext, '已加入播放队列');
                    },
                  ),
                  _ActionRow(
                    icon: isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: isFavorite ? AppTheme.primary : null,
                    label: isFavorite ? '取消喜欢' : '喜欢',
                    onTap: () {
                      close();
                      unawaited(
                        ref
                            .read(musicLibraryProvider.notifier)
                            .toggleFavorite(track.id),
                      );
                    },
                  ),
                  _ActionRow(
                    icon: Icons.playlist_add_check_rounded,
                    label: '加入歌单',
                    onTap: () {
                      close();
                      showModalBottomSheet<void>(
                        context: hostContext,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        barrierColor: Colors.black.withValues(alpha: 0.62),
                        builder: (_) => _PlaylistPickerSheet(track: track),
                      );
                    },
                  ),
                  if (playlistId != null)
                    _ActionRow(
                      icon: Icons.playlist_remove_rounded,
                      label: '从歌单移除',
                      onTap: () {
                        close();
                        unawaited(
                          ref
                              .read(musicLibraryProvider.notifier)
                              .removeFromPlaylist(playlistId!, track.id),
                        );
                        _toast(hostContext, '已从歌单移除');
                      },
                    ),
                  _ActionRow(
                    icon: Icons.download_done_rounded,
                    label: pinned ? '取消固定缓存' : '固定保留缓存',
                    subtitle: pinned ? '恢复参与 LRU 自动清理' : '不参与缓存自动淘汰',
                    color: pinned ? AppTheme.primarySoft : null,
                    onTap: () {
                      close();
                      unawaited(
                        ref
                            .read(musicLibraryProvider.notifier)
                            .setPinnedCache(track.id, !pinned),
                      );
                      _toast(hostContext, pinned ? '已取消固定缓存' : '已固定保留缓存');
                    },
                  ),
                  _ActionRow(
                    icon: Icons.delete_outline_rounded,
                    label: '删除本地缓存',
                    color: AppTheme.danger,
                    onTap: () {
                      close();
                      unawaited(
                        ref
                            .read(musicAudioCacheProvider(track.serverId))
                            .deleteTrack(track.id),
                      );
                      _toast(hostContext, '已删除该曲目的本地缓存');
                    },
                  ),
                  _ActionRow(
                    icon: Icons.info_outline_rounded,
                    label: '歌曲信息与纠错',
                    onTap: () {
                      close();
                      Future<void>.delayed(const Duration(milliseconds: 80), () {
                        if (hostContext.mounted) {
                          showTrackInfoSheet(hostContext, track);
                        }
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? subtitle;
  final Color? color;
  final VoidCallback onTap;

  const _ActionRow({
    required this.icon,
    required this.label,
    this.subtitle,
    this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = color ?? AppTheme.textPrimary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 21, color: fg == AppTheme.textPrimary ? AppTheme.textSecondary : fg),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textTertiary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetShell extends StatelessWidget {
  final Widget child;

  const _SheetShell({required this.child});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: Container(
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppTheme.borderStrong, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 30,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Material(
              color: Colors.transparent,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  // 内部子面板各自管理滚动，避免外层无界 SingleChildScrollView 引发嵌套滚动与手势抢占。
                  Flexible(child: child),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 歌单选择面板
// ---------------------------------------------------------------------------

class _PlaylistPickerSheet extends ConsumerWidget {
  final MusicTrack track;

  const _PlaylistPickerSheet({required this.track});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(musicLibraryProvider);
    final playlists = library.userData.playlists;
    final notifier = ref.read(musicLibraryProvider.notifier);

    Future<void> addTo(String playlistId, String name) async {
      final messenger = ScaffoldMessenger.of(context);
      await notifier.addToPlaylist(playlistId, [track.id]);
      if (!context.mounted) return;
      Navigator.of(context).pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已添加到歌单「$name」')));
    }

    Future<void> createAndAdd() async {
      final name = await _promptPlaylistName(context, title: '新建歌单');
      if (name == null || name.trim().isEmpty) return;
      if (!context.mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final playlist = await notifier.createPlaylist(name, trackIds: [track.id]);
      if (!context.mounted) return;
      Navigator.of(context).pop();
      if (playlist != null) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('已创建歌单「${playlist.name}」并添加到歌单')),
          );
      }
    }

    return _SheetShell(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            const Text(
              '加入歌单',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    _ActionRow(
                      icon: Icons.add_rounded,
                      label: '新建歌单',
                      color: AppTheme.primary,
                      onTap: createAndAdd,
                    ),
                    for (final p in playlists)
                      _ActionRow(
                        icon: Icons.queue_music_rounded,
                        label: p.name,
                        subtitle: '${p.trackIds.length} 首歌曲',
                        onTap: () => addTo(p.id, p.name),
                      ),
                    if (playlists.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 14),
                        child: Text(
                          '还没有歌单，先新建一个吧',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textTertiary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
        ),
      ),
    );
  }
}

Future<String?> _promptPlaylistName(
  BuildContext context, {
  required String title,
  String? initial,
}) {
  final controller = TextEditingController(text: initial ?? '');
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 17)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(
            hintText: '歌单名称',
            counterText: '',
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      );
    },
  );
}

// ---------------------------------------------------------------------------
// 歌曲信息与纠错
// ---------------------------------------------------------------------------

class _TrackInfoSheet extends ConsumerStatefulWidget {
  final String trackId;
  final MusicTrack fallback;

  const _TrackInfoSheet({required this.trackId, required this.fallback});

  @override
  ConsumerState<_TrackInfoSheet> createState() => _TrackInfoSheetState();
}

class _TrackInfoSheetState extends ConsumerState<_TrackInfoSheet> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action, String doneMessage) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) _toast(context, doneMessage);
    } catch (e) {
      if (mounted) _toast(context, '操作失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editMetadata(MusicTrack track) async {
    final result = await showDialog<_ManualEditResult>(
      context: context,
      builder: (_) => _EditMetadataDialog(track: track),
    );
    if (result == null) return;
    await _run(
      () => ref.read(musicEnrichmentProvider.notifier).saveManualEdit(
            track,
            title: result.title,
            artist: result.artist,
            album: result.album,
            albumArtist: result.albumArtist,
            trackNo: result.trackNo,
            discNo: result.discNo,
            year: result.year,
            genre: result.genre,
          ),
      '已保存手动编辑（后续自动刮削不会覆盖）',
    );
  }

  Future<void> _manualMatch(MusicTrack track) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _ScrapeSearchDialog(trackId: track.id, fallback: track),
    );
  }

  Future<void> _editLyric(MusicTrack track) async {
    final store = ref.read(musicCatalogStoreProvider);
    final current = store.loadLyric(track.serverId, track.fsId);
    final raw = current?.raw ?? current?.plainText ?? '';
    final controller = TextEditingController(text: raw);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('编辑歌词', style: TextStyle(fontSize: 17)),
          content: SizedBox(
            width: 480,
            child: TextField(
              controller: controller,
              maxLines: 12,
              minLines: 8,
              decoration: const InputDecoration(
                hintText: '粘贴 LRC 同步歌词或纯文本歌词\n[00:12.34]第一句歌词',
              ),
              style: const TextStyle(fontSize: 13, height: 1.5),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text.trim().isNotEmpty),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    if (saved != true) return;
    final text = controller.text.trim();
    await _run(() async {
      final ok = await ref
          .read(musicEnrichmentProvider.notifier)
          .setLyric(track, text, source: 'manual');
      if (!ok) throw StateError('歌词内容为空或无法解析');
    }, '歌词已更新');
  }

  Future<void> _clearLyric(MusicTrack track) async {
    await _run(
      () => ref.read(musicEnrichmentProvider.notifier).clearLyric(track),
      '歌词已清除（7 天内不会自动重新匹配）',
    );
  }

  Future<void> _rescrape(MusicTrack track) async {
    await _run(
      () => ref.read(musicEnrichmentProvider.notifier).enrichTrack(track),
      '已完成重新刮削',
    );
  }

  @override
  Widget build(BuildContext context) {
    final lookup = ref.watch(musicTrackLookupProvider);
    final track = lookup[widget.trackId] ?? widget.fallback;
    final palette = Theme.of(context).colorScheme;

    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: _SheetShell(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.86,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 8, 10),
                child: Row(
                  children: [
                    MusicCover(track: track, size: 56, radius: 12, iconSize: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${track.displayArtist} · ${track.displayAlbum}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              MusicBadge(
                                track.qualityLabel,
                                color: AppTheme.accentGold,
                              ),
                              if (track.manualOverride)
                                const MusicBadge(
                                  '手动编辑',
                                  color: AppTheme.success,
                                ),
                              if (track.scrapeSource != null)
                                MusicBadge(
                                  '刮削 ${musicSourceLabel(track.scrapeSource)}',
                                  color: palette.primary,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 21,
                        color: AppTheme.textSecondary,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppTheme.border),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_busy)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 10),
                          child: LinearProgressIndicator(minHeight: 2.4),
                        ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed:
                                _busy ? null : () => _editMetadata(track),
                            icon: const Icon(Icons.edit_rounded, size: 17),
                            label: const Text('编辑元数据'),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _manualMatch(track),
                            icon: const Icon(Icons.travel_explore_rounded,
                                size: 17),
                            label: const Text('手动匹配'),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _editLyric(track),
                            icon: const Icon(Icons.lyrics_rounded, size: 17),
                            label: const Text('编辑歌词'),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _rescrape(track),
                            icon: const Icon(Icons.autorenew_rounded, size: 17),
                            label: const Text('重新刮削'),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          if (track.lyricSource != null)
                            OutlinedButton.icon(
                              onPressed:
                                  _busy ? null : () => _clearLyric(track),
                              icon: const Icon(Icons.delete_sweep_rounded,
                                  size: 17),
                              label: const Text('清除歌词'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.danger,
                                side: BorderSide(
                                  color: AppTheme.danger.withValues(alpha: 0.4),
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      const _SectionLabel('元数据'),
                      _InfoRow('标题', track.title ?? '—'),
                      _InfoRow('歌手', track.artist ?? '—'),
                      _InfoRow('专辑', track.album ?? '—'),
                      _InfoRow(
                        '专辑艺人',
                        (track.albumArtist?.trim().isNotEmpty ?? false)
                            ? track.albumArtist!
                            : '—',
                      ),
                      _InfoRow(
                        '音轨 / 碟片',
                        '${track.trackNo ?? '—'} / ${track.discNo ?? '—'}',
                      ),
                      _InfoRow('年份', '${track.year ?? '—'}'),
                      _InfoRow(
                        '流派',
                        (track.genre?.trim().isNotEmpty ?? false)
                            ? track.genre!
                            : '—',
                      ),
                      const SizedBox(height: 12),
                      const _SectionLabel('文件与音质'),
                      _InfoRow('文件名', track.name),
                      _InfoRow('路径', track.path),
                      _InfoRow(
                        '大小',
                        formatBytes(track.size).isEmpty
                            ? '—'
                            : formatBytes(track.size),
                      ),
                      _InfoRow('时长', formatMusicDuration(track.duration)),
                      _InfoRow(
                        '码率',
                        formatBitrate(track.bitrate).isEmpty
                            ? '—'
                            : formatBitrate(track.bitrate),
                      ),
                      _InfoRow(
                        '采样率',
                        track.sampleRate != null
                            ? '${(track.sampleRate! / 1000).toStringAsFixed(1)} kHz'
                            : '—',
                      ),
                      _InfoRow(
                        '位深',
                        track.bitDepth != null ? '${track.bitDepth} bit' : '—',
                      ),
                      _InfoRow('声道', '${track.channels ?? '—'}'),
                      const SizedBox(height: 12),
                      const _SectionLabel('来源'),
                      _InfoRow(
                        '刮削来源',
                        track.scrapeSource == null
                            ? '—'
                            : '${musicSourceLabel(track.scrapeSource)}'
                                '${track.matchConfidence != null ? ' · 匹配度 ${(track.matchConfidence! * 100).toStringAsFixed(0)}%' : ''}',
                      ),
                      _InfoRow(
                        '歌词来源',
                        musicSourceLabel(track.lyricSource),
                      ),
                      _InfoRow(
                        '封面来源',
                        musicSourceLabel(track.coverSource),
                      ),
                      _InfoRow(
                        '内嵌标签',
                        track.tagsProbed ? '已解析' : '待解析',
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: AppTheme.textTertiary,
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textTertiary,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textPrimary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 手动编辑元数据对话框
// ---------------------------------------------------------------------------

class _ManualEditResult {
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final int? trackNo;
  final int? discNo;
  final int? year;
  final String? genre;

  const _ManualEditResult({
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    this.trackNo,
    this.discNo,
    this.year,
    this.genre,
  });
}

class _EditMetadataDialog extends StatefulWidget {
  final MusicTrack track;

  const _EditMetadataDialog({required this.track});

  @override
  State<_EditMetadataDialog> createState() => _EditMetadataDialogState();
}

class _EditMetadataDialogState extends State<_EditMetadataDialog> {
  late final TextEditingController _title;
  late final TextEditingController _artist;
  late final TextEditingController _album;
  late final TextEditingController _albumArtist;
  late final TextEditingController _trackNo;
  late final TextEditingController _discNo;
  late final TextEditingController _year;
  late final TextEditingController _genre;
  String? _titleError;

  @override
  void initState() {
    super.initState();
    final t = widget.track;
    _title = TextEditingController(text: t.title ?? t.displayTitle);
    _artist = TextEditingController(text: t.artist ?? '');
    _album = TextEditingController(text: t.album ?? '');
    _albumArtist = TextEditingController(text: t.albumArtist ?? '');
    _trackNo = TextEditingController(text: t.trackNo?.toString() ?? '');
    _discNo = TextEditingController(text: t.discNo?.toString() ?? '');
    _year = TextEditingController(text: t.year?.toString() ?? '');
    _genre = TextEditingController(text: t.genre ?? '');
  }

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    _album.dispose();
    _albumArtist.dispose();
    _trackNo.dispose();
    _discNo.dispose();
    _year.dispose();
    _genre.dispose();
    super.dispose();
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = '标题不能为空');
      return;
    }
    Navigator.of(context).pop(
      _ManualEditResult(
        title: title,
        artist: _artist.text.trim(),
        album: _album.text.trim(),
        albumArtist: _albumArtist.text.trim(),
        trackNo: int.tryParse(_trackNo.text.trim()),
        discNo: int.tryParse(_discNo.text.trim()),
        year: int.tryParse(_year.text.trim()),
        genre: _genre.text.trim().isEmpty ? null : _genre.text.trim(),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool numeric = false,
    String? errorText,
  }) {
    return TextField(
      controller: controller,
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        errorText: errorText,
        isDense: true,
      ),
      style: const TextStyle(fontSize: 14, color: AppTheme.textPrimary),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑元数据', style: TextStyle(fontSize: 17)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _field('标题', _title, errorText: _titleError),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: _field('歌手', _artist)),
                  const SizedBox(width: 10),
                  Expanded(child: _field('专辑', _album)),
                ],
              ),
              const SizedBox(height: 10),
              _field('专辑艺人', _albumArtist),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: _field('音轨号', _trackNo, numeric: true)),
                  const SizedBox(width: 10),
                  Expanded(child: _field('碟片号', _discNo, numeric: true)),
                  const SizedBox(width: 10),
                  Expanded(child: _field('年份', _year, numeric: true)),
                ],
              ),
              const SizedBox(height: 10),
              _field('流派', _genre),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 手动匹配（在线搜索候选）
// ---------------------------------------------------------------------------

class _ScrapeSearchDialog extends ConsumerStatefulWidget {
  final String trackId;
  final MusicTrack fallback;

  const _ScrapeSearchDialog({required this.trackId, required this.fallback});

  @override
  ConsumerState<_ScrapeSearchDialog> createState() => _ScrapeSearchDialogState();
}

class _ScrapeSearchDialogState extends ConsumerState<_ScrapeSearchDialog> {
  late final TextEditingController _title;
  late final TextEditingController _artist;
  List<MusicScrapeCandidate> _candidates = const [];
  bool _searching = false;
  bool _applying = false;
  bool _searched = false;
  String? _error;

  MusicTrack get _track =>
      ref.read(musicTrackLookupProvider)[widget.trackId] ?? widget.fallback;

  @override
  void initState() {
    super.initState();
    final t = _track;
    _title = TextEditingController(text: t.displayTitle);
    _artist = TextEditingController(text: t.hasKnownArtist ? t.artist! : '');
    WidgetsBinding.instance.addPostFrameCallback((_) => _search());
  }

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_searching) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final results =
          await ref.read(musicEnrichmentProvider.notifier).searchCandidates(
                _track,
                titleOverride: _title.text.trim(),
                artistOverride: _artist.text.trim(),
              );
      if (!mounted) return;
      setState(() {
        _candidates = results;
        _searching = false;
        _searched = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '搜索失败：$e';
        _searching = false;
        _searched = true;
      });
    }
  }

  Future<void> _apply(MusicScrapeCandidate candidate) async {
    if (_applying) return;
    setState(() => _applying = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(musicEnrichmentProvider.notifier)
          .applyCandidate(_track, candidate);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('已应用匹配结果（后续自动刮削不会覆盖）')),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _applying = false;
        _error = '应用失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('手动匹配', style: TextStyle(fontSize: 17)),
      content: SizedBox(
        width: 540,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _title,
                    decoration: const InputDecoration(
                      labelText: '歌名',
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 13.5),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _artist,
                    decoration: const InputDecoration(
                      labelText: '歌手',
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 13.5),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _searching || _applying ? null : _search,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: const Text('搜索'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.danger,
                  ),
                ),
              ),
            Expanded(
              child: _searching
                  ? const Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                    )
                  : _candidates.isEmpty
                      ? Center(
                          child: Text(
                            _searched ? '没有找到匹配的候选，请调整歌名或歌手后重试' : '输入歌名/歌手后点击搜索',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textTertiary,
                            ),
                          ),
                        )
                      : ListView.separated(
                          itemCount: _candidates.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, color: AppTheme.border),
                          itemBuilder: (context, index) {
                            final c = _candidates[index];
                            return _CandidateTile(
                              candidate: c,
                              disabled: _applying,
                              onTap: () => _apply(c),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _applying ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _CandidateTile extends StatelessWidget {
  final MusicScrapeCandidate candidate;
  final bool disabled;
  final VoidCallback onTap;

  const _CandidateTile({
    required this.candidate,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = candidate;
    final subtitle = [
      if ((c.artist ?? '').trim().isNotEmpty) c.artist!.trim(),
      if ((c.album ?? '').trim().isNotEmpty) c.album!.trim(),
      if (c.year != null && c.year! > 0) '${c.year}',
      if (c.durationMs != null && c.durationMs! > 0)
        formatMusicDuration(Duration(milliseconds: c.durationMs!)),
    ].join(' · ');
    return InkWell(
      onTap: disabled ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      MusicBadge(
                        musicSourceLabel(c.source),
                        color: AppTheme.accentGold,
                      ),
                    ],
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                  if (c.hasLyric || c.hasCover) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 5,
                      runSpacing: 3,
                      children: [
                        if (c.hasLyric)
                          MusicBadge(
                            c.hasSyncedLyric ? '同步歌词' : '歌词',
                            color: AppTheme.success,
                          ),
                        if (c.hasCover)
                          const MusicBadge('封面', color: AppTheme.primarySoft),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: AppTheme.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 供其他页面复用：弹出新建歌单对话框。
Future<MusicPlaylist?> promptCreateMusicPlaylist(
  BuildContext context,
  WidgetRef ref,
) async {
  final name = await _promptPlaylistName(context, title: '新建歌单');
  if (name == null || name.trim().isEmpty) return null;
  return ref.read(musicLibraryProvider.notifier).createPlaylist(name);
}

/// 供其他页面复用：重命名歌单对话框。
Future<String?> promptRenameMusicPlaylist(
  BuildContext context, {
  required String initial,
}) {
  return _promptPlaylistName(context, title: '重命名歌单', initial: initial);
}
