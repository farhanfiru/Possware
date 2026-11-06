import 'package:flutter/material.dart';
import 'shimmer_box.dart';

class ProductCardSkeleton extends StatelessWidget {
  const ProductCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x0E000000), width: 0.8),
        boxShadow: const [
          BoxShadow(
            color: Color(0x05000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // 1. Top Title Placeholders
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShimmerBox(width: 90, height: 13, borderRadius: 6),
              SizedBox(height: 5),
              ShimmerBox(width: 55, height: 11, borderRadius: 5),
            ],
          ),

          // 2. Middle Row: Category capsule badge & Price
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ShimmerBox(width: 48, height: 16, borderRadius: 10),
              ShimmerBox(width: 40, height: 15, borderRadius: 6),
            ],
          ),

          // 3. Bottom Button Pill
          ShimmerBox(width: double.infinity, height: 32, borderRadius: 20),
        ],
      ),
    );
  }
}

class ProductGridSkeleton extends StatelessWidget {
  final int crossAxisCount;
  final double childAspectRatio;
  final EdgeInsets padding;

  const ProductGridSkeleton({
    super.key,
    required this.crossAxisCount,
    this.childAspectRatio = 0.98,
    this.padding = const EdgeInsets.all(12),
  });

  @override
  Widget build(BuildContext context) {
    return ShimmerEffect(
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          childAspectRatio: childAspectRatio,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: crossAxisCount * 4,
        itemBuilder: (_, __) => const ProductCardSkeleton(),
      ),
    );
  }
}

