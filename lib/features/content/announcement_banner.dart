import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/content/content_providers.dart';
import 'package:kontaa/services/content/app_content.dart';

/// The announcement strip at the top of every screen, pushed from the admin
/// panel. Shows the newest first; with several, arrows page through them.
class AnnouncementBanner extends ConsumerStatefulWidget {
  const AnnouncementBanner({super.key});

  @override
  ConsumerState<AnnouncementBanner> createState() => _AnnouncementBannerState();
}

class _AnnouncementBannerState extends ConsumerState<AnnouncementBanner> {
  int _index = 0;

  static ({Color colour, IconData icon}) _style(AnnouncementKind kind) =>
      switch (kind) {
        AnnouncementKind.update => (
          colour: AppColors.primary,
          icon: LucideIcons.sparkles,
        ),
        AnnouncementKind.warning => (
          colour: AppColors.warning,
          icon: LucideIcons.triangleAlert,
        ),
        AnnouncementKind.success => (
          colour: AppColors.success,
          icon: LucideIcons.circleCheck,
        ),
        AnnouncementKind.info => (
          colour: AppColors.info,
          icon: LucideIcons.megaphone,
        ),
      };

  Future<void> _openLink(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) return;
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('Could not open $url')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = ref.watch(appContentProvider.select((s) => s.visible));
    if (visible.isEmpty) return const SizedBox.shrink();
    final index = _index.clamp(0, visible.length - 1);
    final announcement = visible[index];
    final languages = ref.watch(preferredLanguagesProvider);
    final language = announcement.languageFor(languages);
    final text = announcement.translations[language]!;
    final style = _style(announcement.kind);
    final theme = Theme.of(context);

    return Directionality(
      textDirection: AppAnnouncement.directionOf(language),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: Container(
          key: ValueKey(announcement.dismissKey),
          width: double.infinity,
          decoration: BoxDecoration(
            color: style.colour.withValues(alpha: 0.10),
            border: Border(
              bottom: BorderSide(color: style.colour.withValues(alpha: 0.30)),
              left: BorderSide(color: style.colour, width: 4),
            ),
          ),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
          child: Row(
            children: [
              Icon(style.icon, size: 18, color: style.colour),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      if (text.title.isNotEmpty)
                        TextSpan(
                          text: text.body.isNotEmpty
                              ? '${text.title}  '
                              : text.title,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      if (text.body.isNotEmpty) TextSpan(text: text.body),
                    ],
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppColors.textPrimary,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (announcement.linkUrl.isNotEmpty) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _openLink(announcement.linkUrl),
                  style: TextButton.styleFrom(foregroundColor: style.colour),
                  child: Text(
                    announcement.linkLabel.isNotEmpty
                        ? announcement.linkLabel
                        : 'Open',
                  ),
                ),
              ],
              if (visible.length > 1) ...[
                IconButton(
                  tooltip: 'Previous',
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      setState(() => _index = (index - 1) % visible.length),
                  icon: const Icon(LucideIcons.chevronLeft, size: 18),
                ),
                Text(
                  '${index + 1} of ${visible.length}',
                  style: theme.textTheme.labelSmall,
                ),
                IconButton(
                  tooltip: 'Next',
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      setState(() => _index = (index + 1) % visible.length),
                  icon: const Icon(LucideIcons.chevronRight, size: 18),
                ),
              ],
              if (announcement.dismissible)
                IconButton(
                  tooltip: 'Dismiss',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => ref
                      .read(appContentProvider.notifier)
                      .dismiss(announcement),
                  icon: const Icon(LucideIcons.x, size: 18),
                )
              else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}
