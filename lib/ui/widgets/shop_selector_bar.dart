import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/pos_provider.dart';

class ShopSelectorBar extends StatelessWidget {
  final PosProvider pos;

  const ShopSelectorBar({super.key, required this.pos});

  @override
  Widget build(BuildContext context) {
    if (pos.shops.isEmpty) {
      return const SizedBox.shrink();
    }

    final int count = pos.shops.length;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x080F172A),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(count, (index) {
            final shop = pos.shops[index];
            final isSelected = pos.selectedShop?.id == shop.id;
            final shortName = AppTheme.getShopShortName(index, shop.name);
            final shopColor = AppTheme.getShopColor(index);
            final shopEmoji = AppTheme.getShopEmoji(index, shop.name);

            // Calculate in-cart items count for this shop
            final inCartCount = pos.cart
                .where((item) => item.shopId == shop.id)
                .fold<int>(0, (sum, item) => sum + item.quantity);

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => pos.selectShop(shop),
                  borderRadius: BorderRadius.circular(10),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    padding: EdgeInsets.symmetric(
                      horizontal: isSelected ? 14 : 11,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected ? shopColor : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected ? shopColor : const Color(0xFFE2E8F0),
                        width: isSelected ? 1.4 : 0.9,
                      ),
                      boxShadow: isSelected
                          ? [
                              BoxShadow(
                                color: shopColor.withAlpha(90),
                                blurRadius: 8,
                                offset: const Offset(0, 3),
                              ),
                            ]
                          : null,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Shop Emoji Icon
                        Text(
                          shopEmoji,
                          style: const TextStyle(fontSize: 14),
                        ),
                        const SizedBox(width: 6),
                        // Shop Name
                        Text(
                          shortName,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: isSelected ? Colors.white : const Color(0xFF334155),
                            letterSpacing: -0.1,
                          ),
                        ),
                        // Cart Badge if items selected from this shop
                        if (inCartCount > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: isSelected ? Colors.white : shopColor,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x1F000000),
                                  blurRadius: 3,
                                  offset: Offset(0, 1),
                                ),
                              ],
                            ),
                            child: Text(
                              '$inCartCount',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                color: isSelected ? shopColor : Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
