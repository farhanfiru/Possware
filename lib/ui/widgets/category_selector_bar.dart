import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/pos_provider.dart';

class CategorySelectorBar extends StatelessWidget {
  final PosProvider pos;
  final bool isMobile;

  const CategorySelectorBar({
    super.key,
    required this.pos,
    this.isMobile = false,
  });

  @override
  Widget build(BuildContext context) {
    final categories = pos.currentShopCategories;

    // Resolve active shop theme color to accent categories
    final shopIndex = pos.shops.indexWhere((s) => s.id == pos.selectedShop?.id);
    final shopColor = AppTheme.getShopColor(shopIndex >= 0 ? shopIndex : 0);

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 14, vertical: 4),
      child: Row(
        children: [
          // Search Input Field
          Expanded(
            flex: isMobile ? 4 : 3,
            child: Container(
              height: 38,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFCBD5E1), width: 1.0),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x060F172A),
                    blurRadius: 4,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'Search dishes...',
                  hintStyle: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.textSecondary),
                  suffixIcon: pos.productSearchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 14),
                          padding: EdgeInsets.zero,
                          onPressed: () => pos.setSearchQuery(''),
                        )
                      : null,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
                style: const TextStyle(fontSize: 12.5, color: AppTheme.textPrimary, fontWeight: FontWeight.w600),
                onChanged: pos.setSearchQuery,
              ),
            ),
          ),

          const SizedBox(width: 8),

          // Categories Scrollable List (Prominent popping pill tabs)
          Expanded(
            flex: isMobile ? 6 : 7,
            child: SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: categories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (context, index) {
                  final cat = categories[index];
                  final isSelected = pos.selectedCategory == cat;

                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => pos.selectCategory(cat),
                      borderRadius: BorderRadius.circular(10),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        padding: EdgeInsets.symmetric(
                          horizontal: isSelected ? 15 : 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected ? const Color(0xFF0F172A) : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected ? const Color(0xFF0F172A) : const Color(0xFFCBD5E1),
                            width: isSelected ? 1.4 : 1.0,
                          ),
                          boxShadow: isSelected
                              ? const [
                                  BoxShadow(
                                    color: Color(0x240F172A),
                                    blurRadius: 6,
                                    offset: Offset(0, 2),
                                  ),
                                ]
                              : const [
                                  BoxShadow(
                                    color: Color(0x050F172A),
                                    blurRadius: 3,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                        ),
                        alignment: Alignment.center,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isSelected) ...[
                              Container(
                                width: 6,
                                height: 6,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  color: shopColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                            Text(
                              cat,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w700,
                                color: isSelected ? Colors.white : const Color(0xFF475569),
                                letterSpacing: -0.1,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
