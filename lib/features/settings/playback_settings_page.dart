import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/hls_key_store.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/player_settings.dart';
import '../app_providers.dart';
import 'settings_widgets.dart';

/// 播放设置摘要用的短标签。
String hwDecModeShortLabel(HwDecMode mode) {
  switch (mode) {
    case HwDecMode.autoSafe:
      return '硬解直出';
    case HwDecMode.autoCopySafe:
      return '硬解兼容';
    case HwDecMode.software:
      return '软解';
  }
}

/// 播放设置子页面：播放内核硬解码、网络预读缓存、默认倍速与 HLS 解密密钥。
class PlaybackSettingsPage extends ConsumerStatefulWidget {
  const PlaybackSettingsPage({super.key});

  @override
  ConsumerState<PlaybackSettingsPage> createState() =>
      _PlaybackSettingsPageState();
}

class _PlaybackSettingsPageState extends ConsumerState<PlaybackSettingsPage> {
  bool _hlsKeyLoaded = false;
  bool _hlsKeyConfigured = false;

  @override
  void initState() {
    super.initState();
    _refreshHlsKeyStatus();
  }

  Future<void> _refreshHlsKeyStatus() async {
    final store = ref.read(hlsKeyStoreProvider);
    await store.ensureLoaded();
    if (!mounted) return;
    setState(() {
      _hlsKeyLoaded = true;
      _hlsKeyConfigured = store.isConfigured;
    });
  }

  Future<void> _pickCacheSize(int current) async {
    final picked = await showSettingsOptionPicker<int>(
      context: context,
      title: '网络预读缓存大小',
      selected: current,
      options: [
        for (final mb in PlayerSettings.availableCacheSizesMb)
          (
            value: mb,
            label: '$mb MB',
            subtitle: mb >= 128
                ? '适合高码率 4K / 公网串流'
                : (mb >= 64 ? '平衡流畅度与内存占用' : '节省内存，适合低码率'),
          ),
      ],
    );
    if (picked != null && picked != current) {
      await ref.read(playerSettingsProvider.notifier).updateCacheSizeMb(picked);
    }
  }

  Future<void> _pickSpeed(double current) async {
    final picked = await showSettingsOptionPicker<double>(
      context: context,
      title: '默认播放倍速',
      selected: current,
      options: [
        for (final speed in PlayerSettings.availableSpeeds)
          (
            value: speed,
            label: '${speed}x',
            subtitle: speed == 1.0 ? '标准速度' : null,
          ),
      ],
    );
    if (picked != null && picked != current) {
      await ref.read(playerSettingsProvider.notifier).updateDefaultSpeed(picked);
    }
  }

  Future<void> _editHlsKey() async {
    final controller = TextEditingController();
    final store = ref.read(hlsKeyStoreProvider);
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'HLS AES-128 解密密钥',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                '输入 16 字节密钥的 32 位十六进制字符串（用于解密百度网盘加密 m3u8），仅保存于系统安全存储。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(
                  hintText: '例如：00112233445566778899aabbccddeeff',
                  filled: true,
                  fillColor: AppTheme.surfaceHigh,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: AppTheme.border),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (store.isConfigured) ...[
                    OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop('clear'),
                      child: const Text('清除'),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop('save'),
                      child: const Text('保存密钥'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );

    if (!mounted) {
      controller.dispose();
      return;
    }

    if (action == 'clear') {
      await store.clear();
      await _refreshHlsKeyStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              HlsKeyStore.hasEnvKey
                  ? '已清除本地覆盖密钥（仍使用构建期注入密钥）'
                  : '已清除 HLS 解密密钥',
            ),
          ),
        );
      }
    } else if (action == 'save') {
      final raw = controller.text;
      final ok = await store.saveHex(raw);
      await _refreshHlsKeyStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ok ? '已保存 HLS AES-128 解密密钥' : '密钥格式无效，需为 32 位十六进制字符'),
          ),
        );
      }
    }
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(playerSettingsProvider);

    return SettingsSubPage(
      title: '播放设置',
      children: [
        const SettingsSectionTitle('播放内核与硬解码'),
        SettingsGroup(
          children: [
            for (var i = 0; i < HwDecMode.values.length; i++) ...[
              _HwDecTile(
                mode: HwDecMode.values[i],
                selected: settings.hwDecMode == HwDecMode.values[i],
                onTap: () => ref
                    .read(playerSettingsProvider.notifier)
                    .updateHwDecMode(HwDecMode.values[i]),
              ),
              if (i < HwDecMode.values.length - 1)
                const SettingsGroupDivider(),
            ],
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('缓冲与倍速'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.sd_storage_outlined,
              title: '网络预读缓存大小',
              subtitle: '公网高码率 4K 建议调至 128 MB 以上',
              onTap: () => _pickCacheSize(settings.cacheSizeMb),
              trailing: SettingsValueTrailing('${settings.cacheSizeMb} MB'),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.speed_rounded,
              title: '默认播放倍速',
              subtitle: '新打开的视频将按此倍速播放',
              onTap: () => _pickSpeed(settings.defaultSpeed),
              trailing: SettingsValueTrailing('${settings.defaultSpeed}x'),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('加密播放（HLS）'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.vpn_key_outlined,
              iconColor: AppTheme.accentGold,
              title: 'HLS 解密密钥（AES-128）',
              subtitle: !_hlsKeyLoaded
                  ? '正在读取密钥状态...'
                  : (_hlsKeyConfigured
                      ? '已配置（16 字节），直连百度网盘 m3u8 时自动本地解密'
                      : '未配置；播放加密 m3u8 时将沿用清单内的 Key 地址'),
              trailing: SettingsValueTrailing(
                _hlsKeyConfigured ? '已配置' : '未配置',
              ),
              onTap: _editHlsKey,
            ),
          ],
        ),
      ],
    );
  }
}

class _HwDecTile extends StatelessWidget {
  final HwDecMode mode;
  final bool selected;
  final VoidCallback onTap;

  const _HwDecTile({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: selected
                    ? AppTheme.primary.withValues(alpha: 0.16)
                    : AppTheme.surfaceHigh,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected
                      ? AppTheme.primary.withValues(alpha: 0.48)
                      : AppTheme.border,
                  width: 0.8,
                ),
              ),
              child: Icon(
                Icons.memory_rounded,
                size: 18,
                color: selected ? AppTheme.primarySoft : AppTheme.textSecondary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    mode.label,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    mode.description,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: selected ? AppTheme.primary : AppTheme.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}
