import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';

import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/content/content_providers.dart';
import 'package:kontaa/services/content/app_content.dart';

/// The dashboard's header card: greeting, school, quick actions, and the
/// illustration published from the admin panel (App content page).
///
/// Until one is published, or while it downloads, the bundled dashboard
/// illustration fills the slot, so the card never looks empty.
class DashboardHero extends StatelessWidget {
  const DashboardHero({
    super.key,
    required this.schoolName,
    required this.trailing,
    required this.actions,
  });

  final String schoolName;

  /// Shown at the end of the title row (the live-updates badge).
  final Widget trailing;

  /// The quick-action buttons.
  final Widget actions;

  static String greeting(DateTime now) {
    final hour = now.hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${greeting(now)} · ${DateFormat('EEEE d MMMM').format(now)}',
          style: theme.textTheme.labelLarge?.copyWith(
            color: AppColors.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                schoolName.isEmpty ? 'Your school' : schoolName,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Padding(padding: const EdgeInsets.only(top: 6), child: trailing),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Here is how your stock looks today.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 16),
        actions,
      ],
    );

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.14)),
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            AppColors.surface,
            AppColors.primary.withValues(alpha: 0.05),
          ],
        ),
      ),
      padding: const EdgeInsets.all(20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Side by side on a desktop window; stacked on a narrow one.
          if (constraints.maxWidth >= 720) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(flex: 6, child: text),
                const SizedBox(width: 24),
                const Expanded(
                  flex: 4,
                  child: DashboardIllustrationSlot(height: 190),
                ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const DashboardIllustrationSlot(height: 140),
              const SizedBox(height: 16),
              text,
            ],
          );
        },
      ),
    );
  }
}

/// The placeholder the admin panel fills: the published illustration, or the
/// bundled one.
class DashboardIllustrationSlot extends ConsumerWidget {
  const DashboardIllustrationSlot({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final content = ref.watch(appContentProvider);
    final published = content.content.illustration;
    final file = published?.file;

    final Widget image;
    if (!content.loaded) {
      // A moment's blank beats flashing the default before the published one.
      image = SizedBox(height: height);
    } else if (published != null && file != null) {
      image = _published(published, height);
    } else {
      image = _fallback(height);
    }

    return Semantics(
      image: true,
      label: published?.alt.isNotEmpty == true
          ? published!.alt
          : 'Illustration',
      child: SizedBox(
        height: height,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: KeyedSubtree(
            key: ValueKey(file?.path ?? (content.loaded ? 'default' : 'blank')),
            child: Center(child: image),
          ),
        ),
      ),
    );
  }

  static Widget _fallback(double height) => Image.asset(
    Illustrations.dashboardBanner,
    height: height + 100,
    fit: BoxFit.cover,
  );

  static Widget _published(DashboardIllustration illustration, double height) {
    final file = illustration.file!;
    if (illustration.isSvg) {
      return SvgPicture.file(
        file,
        height: height,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => SizedBox(height: height),
      );
    }
    return Image.file(
      file,
      height: height,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      // A damaged download falls back to the bundled art, never a red box.
      errorBuilder: (_, _, _) => _fallback(height),
    );
  }
}
