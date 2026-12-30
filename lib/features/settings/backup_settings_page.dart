import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/backup_service.dart';
import '../../core/theme/app_theme.dart';
import '../app_providers.dart';
import '../ebooks/ebook_providers.dart';
import '../music/music_library_providers.dart';
import 'settings_widgets.dart';

/// 本地配置备份与恢复子页面（导出内容自动剥离明文令牌与 API Key）。
class BackupSettingsPage extends ConsumerStatefulWidget {
  const BackupSettingsPage({super.key});

  @override
  ConsumerState<BackupSettingsPage> createState() => _BackupSettingsPageState();
}

class _BackupSettingsPageState extends ConsumerState<BackupSettingsPage> {
  final TextEditingController _inputController = TextEditingController();
  bool _importing = false;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _exportToClipboard() async {
    final storage = ref.read(localStorageProvider);
    final version = ref.read(appVersionProvider).value;
    final json = BackupService.exportJson(storage, appVersion: version);
    await Clipboard.setData(ClipboardData(text: json));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制脱敏备份 JSON 到剪贴板')),
    );
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('剪贴板为空')),
      );
      return;
    }
    _inputController.text = text;
  }

  Future<void> _importFromInput() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final storage = ref.read(localStorageProvider);
      final summary = await BackupService.importJson(
        storage,
        _inputController.text,
      );
      ref.invalidate(serverListProvider);
      ref.invalidate(activeServerIdProvider);
      ref.invalidate(playerSettingsProvider);
      ref.invalidate(readerSettingsProvider);
      ref.invalidate(musicSettingsProvider);
      ref.invalidate(tmdbSettingsProvider);
      if (!mounted) return;
      _inputController.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已恢复：服务器 ${summary.serverCount} 个 · '
            '目录绑定 ${summary.libraryCount} 项 · '
            '进度 ${summary.progressEntryCount} 组',
          ),
        ),
      );
    } on BackupFormatException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复失败：${e.message}')),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSubPage(
      title: '备份与恢复',
      children: [
        const SettingsSectionTitle('导出'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.upload_file_rounded,
              iconColor: AppTheme.primary,
              title: '复制备份 JSON 到剪贴板',
              subtitle: '包含服务器列表、目录绑定、播放/阅读/音乐设置与进度；已自动剔除令牌与 API Key',
              onTap: _exportToClipboard,
            ),
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('恢复'),
        SettingsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _inputController,
                    maxLines: 6,
                    style: const TextStyle(fontSize: 12.5, height: 1.4),
                    decoration: InputDecoration(
                      hintText: '在此粘贴导出的 nxplayer 备份 JSON',
                      filled: true,
                      fillColor: AppTheme.surfaceHigh,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppTheme.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _importing ? null : _pasteFromClipboard,
                        icon: const Icon(Icons.content_paste_rounded, size: 18),
                        label: const Text('粘贴剪贴板'),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _importing ? null : _importFromInput,
                          icon: const Icon(Icons.restore_rounded, size: 18),
                          label: Text(_importing ? '恢复中...' : '恢复配置'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
