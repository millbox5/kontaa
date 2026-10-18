import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import 'package:rssms/core/theme/app_colors.dart';

/// Shimmer colors that read correctly on light and dark surfaces.
({Color base, Color highlight}) shimmerColors(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (
    base: dark ? AppColors.surfaceAltDark : AppColors.surfaceAlt,
    highlight: dark ? const Color(0xFF343434) : const Color(0xFFF7F7F7),
  );
}

/// One shimmering placeholder block.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 14,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = shimmerColors(context);
    return Shimmer.fromColors(
      baseColor: colors.base,
      highlightColor: colors.highlight,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: colors.base,
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
  }
}

/// A placeholder list row that mirrors an [EntryRow] (title + subtitle bars).
class SkeletonTile extends StatelessWidget {
  const SkeletonTile({
    super.key,
    this.titleWidth = 0.55,
    this.subtitleWidth = 0.35,
    this.trailing = false,
  });

  final double titleWidth;
  final double subtitleWidth;
  final bool trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: titleWidth,
                  child: const SkeletonBox(height: 14),
                ),
                const SizedBox(height: 8),
                FractionallySizedBox(
                  widthFactor: subtitleWidth,
                  child: const SkeletonBox(height: 12),
                ),
              ],
            ),
          ),
          if (trailing) ...[
            const SizedBox(width: 16),
            const SkeletonBox(width: 48, height: 12),
          ],
        ],
      ),
    );
  }
}

/// A placeholder card that mirrors a [SectionCard] full of list rows.
class SectionCardSkeleton extends StatelessWidget {
  const SectionCardSkeleton({super.key, this.rows = 6});

  final int rows;

  @override
  Widget build(BuildContext context) {
    final colors = shimmerColors(context);

    return Card(
      elevation: 0,
      color: Theme.of(context).brightness == Brightness.dark
          ? AppColors.surfaceDark
          : AppColors.surface,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Shimmer.fromColors(
          baseColor: colors.base,
          highlightColor: colors.highlight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SkeletonBox(width: 140, height: 18),
              const SizedBox(height: 16),
              for (var i = 0; i < rows; i++) ...[
                if (i > 0) const Divider(height: 1),
                SkeletonTile(trailing: i.isEven),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Default placeholder for list screens while their data loads.
class ListSkeleton extends StatelessWidget {
  const ListSkeleton({super.key, this.rows = 6, this.cards = 1});

  final int rows;
  final int cards;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      physics: const NeverScrollableScrollPhysics(),
      children: [for (var i = 0; i < cards; i++) SectionCardSkeleton(rows: rows)],
    );
  }
}

/// Placeholder shaped like the dashboard: metric tiles plus a list card.
class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = shimmerColors(context);

    return ListView(
      padding: const EdgeInsets.all(16),
      physics: const NeverScrollableScrollPhysics(),
      children: [
        Shimmer.fromColors(
          baseColor: colors.base,
          highlightColor: colors.highlight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SkeletonBox(width: 180, height: 24, radius: 10),
              const SizedBox(height: 16),
              const SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: NeverScrollableScrollPhysics(),
                child: Row(
                  children: [
                    _MetricSkeleton(),
                    SizedBox(width: 12),
                    _MetricSkeleton(),
                    SizedBox(width: 12),
                    _MetricSkeleton(),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SkeletonBox(
                width: double.infinity,
                height: 140,
                radius: 16,
              ),
              const SizedBox(height: 12),
              SkeletonBox(
                width: double.infinity,
                height: 180,
                radius: 16,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MetricSkeleton extends StatelessWidget {
  const _MetricSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 168,
      height: 112,
      decoration: BoxDecoration(
        color: shimmerColors(context).base,
        borderRadius: BorderRadius.zero,
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.06),
              borderRadius: BorderRadius.zero,
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 88,
                height: 16,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.zero,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: 56,
                height: 12,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.zero,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
