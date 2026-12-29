import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/baidupan/baidu_pan_provider.dart';
import '../../data/scraping/tmdb_config.dart';
import '../app_providers.dart';
import 'settings_widgets.dart';

/// 刮削与元数据子页面：TMDB API Key、重新刮削、接口域名与缓存清理。
class MetadataSettingsPage extends ConsumerWidget {
  const MetadataSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tmdbConfig = ref.watch(tmdbConfigProvider);
    final tmdbSettings = ref.watch(tmdbSettingsProvider);
    final scrapeStatus = ref.watch(scrapeStatusProvider);

    return SettingsSubPage(
      title: '刮削与元数据',
      children: [
        const SettingsSectionTitle('TMDB 刮削'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.movie_filter_rounded,
              iconColor: AppTheme.primary,
              title: 'TMDB API Key',
              subtitle: tmdbConfig.isConfigured
                  ? (tmdbSettings.apiKey.trim().isEmpty &&
                          tmdbConfig.apiKeyFromEnv
                      ? '已通过构建配置注入，将自动刮削海报、简介、评分与演员'
                      : '已配置，将自动刮削海报、简介、评分与演员')
                  : '未配置：填写免费的 TMDB API Key 后自动获取海报、简介、评分与演员',
              trailing: SettingsValueTrailing(
                tmdbConfig.isConfigured ? '已配置' : '未配置',
              ),
              onTap: () => _editTmdbKey(context, ref, tmdbConfig),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.cloud_sync_rounded,
              title: '重新刮削全部',
              subtitle: scrapeStatus.running
                  ? _scrapeProgressText(scrapeStatus)
                  : '按当前配置重新匹配全部影片与剧集（覆盖现有刮削结果）',
              trailing: scrapeStatus.running
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: () => _rescrapeAll(context, ref),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.tune_rounded,
              title: 'TMDB 接口与图片域名',
              subtitle:
                  '${tmdbConfig.normalizedApiBase}\n${tmdbConfig.normalizedImageBase}',
              onTap: () => _editTmdbEndpoints(context, ref, tmdbConfig),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.delete_outline_rounded,
              title: '清除刮削缓存',
              subtitle: '删除已抓取的海报、简介与演员缓存，下次访问时重新刮削',
              onTap: () => _clearScrapeCache(context, ref),
            ),
          ],
        ),
      ],
    );
  }

  String _scrapeProgressText(ScrapeStatus status) {
    if (status.total <= 0) return '正在准备刮削…';
    final current = (status.currentTitle ?? '').trim();
    final suffix = current.isEmpty ? '' : ' · $current';
    return '正在刮削 ${status.done}/${status.total}（匹配 ${status.matched}，未识别 ${status.notFound}）$suffix';
  }

  Future<void> _editTmdbKey(
    BuildContext context,
    WidgetRef ref,
    TmdbConfig config,
  ) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => _TmdbKeySheet(
        initialValue: ref.read(tmdbSettingsProvider).apiKey,
        envConfigured: config.apiKeyFromEnv,
      ),
    );
    if (result == null) return;
    await ref.read(tmdbSettingsProvider.notifier).update(apiKey: result);
    if (!context.mounted) return;
    ref.invalidate(homeFeedProvider);
    final enabled = ref.read(tmdbConfigProvider).isConfigured;
    if (enabled) {
      final controller = ref.read(scrapeStatusProvider.notifier);
      Future<void>.microtask(() => unawaited(controller.ensureScraped()));
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          enabled ? 'TMDB API Key 已保存，即将自动开始刮削' : '已清除 TMDB API Key',
        ),
      ),
    );
  }

  Future<void> _editTmdbEndpoints(
    BuildContext context,
    WidgetRef ref,
    TmdbConfig config,
  ) async {
    final result = await showModalBottomSheet<({String apiBase, String imageBase})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => _TmdbEndpointSheet(
        apiBase: config.normalizedApiBase,
        imageBase: config.normalizedImageBase,
      ),
    );
    if (result == null) return;
    await ref.read(tmdbSettingsProvider.notifier).update(
          apiBase: result.apiBase,
          imageBase: result.imageBase,
        );
    if (!context.mounted) return;
    ref.invalidate(homeFeedProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('TMDB 接口域名已更新')),
    );
  }

  Future<void> _rescrapeAll(BuildContext context, WidgetRef ref) async {
    if (!ref.read(tmdbConfigProvider).isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写 TMDB API Key')),
      );
      return;
    }
    final provider = ref.read(mediaServerProvider);
    if (provider is! BaiduPanProvider) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前媒体源不支持 TMDB 刮削')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重新刮削全部？'),
        content: const Text('将重新搜索匹配全部影片与剧集，并覆盖已缓存的刮削结果（手动设置不受影响）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('开始刮削'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    unawaited(ref.read(scrapeStatusProvider.notifier).ensureScraped(force: true));
  }

  Future<void> _clearScrapeCache(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清除刮削缓存？'),
        content: const Text('将移除已保存的海报、简介、评分与演员信息，已配置 TMDB 时下次访问会重新刮削。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final server = ref.read(activeServerProvider);
    if (server == null) return;
    await ref.read(localStorageProvider).clearScrapeCache(server.id);
    ref.invalidate(mediaServerProvider);
    ref.invalidate(homeFeedProvider);
    ref.invalidate(itemDetailProvider);
    ref.invalidate(seasonsProvider);
    ref.invalidate(episodesProvider);
    ref.invalidate(similarItemsProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已清除刮削缓存')),
    );
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 4,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(99),
      ),
    );
  }
}

class _SheetFrame extends StatelessWidget {
  const _SheetFrame({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 10 + bottomInset),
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 10),
                  const Center(child: _SheetHandle()),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  const Divider(height: 1, color: AppTheme.border),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                    child: child,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TmdbKeySheet extends StatefulWidget {
  const _TmdbKeySheet({
    required this.initialValue,
    required this.envConfigured,
  });

  final String initialValue;
  final bool envConfigured;

  @override
  State<_TmdbKeySheet> createState() => _TmdbKeySheetState();
}

class _TmdbKeySheetState extends State<_TmdbKeySheet> {
  late final TextEditingController _controller;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: 'TMDB API Key',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            obscureText: _obscure,
            style: const TextStyle(
              fontSize: 14.5,
              color: AppTheme.textPrimary,
            ),
            decoration: InputDecoration(
              hintText: '粘贴 v3 API Key 或 v4 Read Access Token',
              hintStyle: const TextStyle(
                fontSize: 14,
                color: AppTheme.textTertiary,
              ),
              filled: true,
              fillColor: AppTheme.surfaceHigh,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 13,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            widget.envConfigured
                ? '构建时已注入 TMDB_API_KEY；此处留空则继续使用构建配置。'
                : '在 themoviedb.org 免费申请 API Key 后粘贴到这里，配置完成会自动开始刮削。',
            style: const TextStyle(
              fontSize: 12,
              height: 1.45,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              if (_controller.text.trim().isNotEmpty ||
                  widget.initialValue.trim().isNotEmpty)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(''),
                  child: const Text(
                    '清除',
                    style: TextStyle(color: AppTheme.danger),
                  ),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text(
                  '取消',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () =>
                    Navigator.of(context).pop(_controller.text.trim()),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('保存'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TmdbEndpointSheet extends StatefulWidget {
  const _TmdbEndpointSheet({
    required this.apiBase,
    required this.imageBase,
  });

  final String apiBase;
  final String imageBase;

  @override
  State<_TmdbEndpointSheet> createState() => _TmdbEndpointSheetState();
}

class _TmdbEndpointSheetState extends State<_TmdbEndpointSheet> {
  late final TextEditingController _apiController;
  late final TextEditingController _imageController;

  @override
  void initState() {
    super.initState();
    _apiController = TextEditingController(text: widget.apiBase);
    _imageController = TextEditingController(text: widget.imageBase);
  }

  @override
  void dispose() {
    _apiController.dispose();
    _imageController.dispose();
    super.dispose();
  }

  static String _normalized(String value, String defaultBase) {
    var v = value.trim();
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    if (v.isEmpty) return '';
    return v == defaultBase ? '' : v;
  }

  void _save() {
    Navigator.of(context).pop((
      apiBase: _normalized(_apiController.text, TmdbConfig.defaultApiBase),
      imageBase: _normalized(
        _imageController.text,
        TmdbConfig.defaultImageBase,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: 'TMDB 接口与图片域名',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _endpointField(
            label: 'API 域名',
            hint: TmdbConfig.defaultApiBase,
            controller: _apiController,
          ),
          const SizedBox(height: 14),
          _endpointField(
            label: '图片域名',
            hint: TmdbConfig.defaultImageBase,
            controller: _imageController,
          ),
          const SizedBox(height: 10),
          const Text(
            '默认直连 api.tmdb.org 与 image.tmdb.org；如需反代可填写自定义域名，留空恢复默认。',
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(
                  (apiBase: '', imageBase: ''),
                ),
                child: const Text(
                  '恢复默认域名',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              ),
              const Spacer(),
              FilledButton(
                onPressed: _save,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('保存'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _endpointField({
    required String label,
    required String hint,
    required TextEditingController controller,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 7),
        TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          autocorrect: false,
          style: const TextStyle(fontSize: 14, color: AppTheme.textPrimary),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(
              fontSize: 13,
              color: AppTheme.textTertiary,
            ),
            filled: true,
            fillColor: AppTheme.surfaceHigh,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ],
    );
  }
}
