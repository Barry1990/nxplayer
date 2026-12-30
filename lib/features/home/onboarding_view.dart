import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// 首次使用 / 未连接媒体源时的分步引导视图。
class OnboardingView extends StatelessWidget {
  final VoidCallback onAddSource;
  final VoidCallback onOpenSettings;

  const OnboardingView({
    super.key,
    required this.onAddSource,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 112),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/branding/logo_lockup_transparent.png',
                  width: 240,
                  fit: BoxFit.contain,
                ),
                const SizedBox(height: 12),
                const Text(
                  '硬解影视 · 电子书与漫画 · 流式音乐',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 13.5,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 28),
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppTheme.border, width: 0.8),
                  ),
                  child: const Column(
                    children: [
                      _StepRow(
                        index: '1',
                        title: '添加媒体源',
                        subtitle: '连接 Emby 服务器，或授权百度网盘账号',
                      ),
                      SizedBox(height: 14),
                      _StepRow(
                        index: '2',
                        title: '绑定目录与扫描',
                        subtitle: '为网盘目录指定「影视 / 电子书 / 音乐 / 混合」后开始扫描',
                      ),
                      SizedBox(height: 14),
                      _StepRow(
                        index: '3',
                        title: '自动刮削元数据（可选）',
                        subtitle: '前往设置填写 TMDB API Key，自动匹配海报、简介与分集',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: onAddSource,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('添加媒体源'),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: onOpenSettings,
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: const Text('前往设置'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  final String index;
  final String title;
  final String subtitle;

  const _StepRow({
    required this.index,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppTheme.primary.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: AppTheme.primary.withValues(alpha: 0.45),
              width: 0.8,
            ),
          ),
          child: Text(
            index,
            style: const TextStyle(
              color: AppTheme.primarySoft,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12.5,
                  height: 1.38,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
