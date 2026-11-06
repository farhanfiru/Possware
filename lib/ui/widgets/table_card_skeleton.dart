import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'shimmer_box.dart';

class TableCardSkeleton extends StatelessWidget {
  const TableCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(4),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Top Row: Table Name & Capacity
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ShimmerBox(width: 65, height: 16, borderRadius: 6),
              ShimmerBox(width: 45, height: 12, borderRadius: 5),
            ],
          ),

          // Middle Info
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShimmerBox(width: 80, height: 13, borderRadius: 5),
              SizedBox(height: 6),
              ShimmerBox(width: 50, height: 14, borderRadius: 6),
            ],
          ),

          // Bottom Action Button
          ShimmerBox(width: double.infinity, height: 36, borderRadius: 8),
        ],
      ),
    );
  }
}

class TableGridSkeleton extends StatelessWidget {
  final int crossAxisCount;
  final double childAspectRatio;
  final double spacing;

  const TableGridSkeleton({
    super.key,
    required this.crossAxisCount,
    this.childAspectRatio = 1.05,
    this.spacing = 10,
  });

  @override
  Widget build(BuildContext context) {
    return ShimmerEffect(
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          childAspectRatio: childAspectRatio,
          crossAxisSpacing: spacing,
          mainAxisSpacing: spacing,
        ),
        itemCount: crossAxisCount * 3,
        itemBuilder: (_, __) => const TableCardSkeleton(),
      ),
    );
  }
}

