import 'package:flutter/material.dart';
import '../../data/models/order.dart';
import '../../providers/pos_provider.dart';

class OrderTypeSelector extends StatelessWidget {
  final PosProvider pos;
  final bool isCompact;

  const OrderTypeSelector({
    super.key,
    required this.pos,
    this.isCompact = false,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: pos,
      builder: (context, _) {
        return Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0), width: 0.8),
          ),
          child: Row(
            children: [
              Expanded(
                child: _buildTypeCard(
                  type: OrderType.dineIn,
                  label: 'Dine In',
                  icon: Icons.restaurant_rounded,
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: _buildTypeCard(
                  type: OrderType.walkIn,
                  label: 'Walk-in',
                  icon: Icons.directions_walk_rounded,
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: _buildTypeCard(
                  type: OrderType.parcel,
                  label: 'Parcel',
                  icon: Icons.inventory_2_outlined,
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: _buildTypeCard(
                  type: OrderType.delivery,
                  label: 'Delivery',
                  icon: Icons.delivery_dining_rounded,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTypeCard({
    required OrderType type,
    required String label,
    required IconData icon,
  }) {
    final isSelected = pos.orderType == type;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => pos.setOrderType(type),
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: EdgeInsets.symmetric(
            horizontal: isCompact ? 2 : 6,
            vertical: isCompact ? 7 : 8,
          ),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0F172A) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isSelected
                ? [
                    const BoxShadow(
                      color: Color(0x180F172A),
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: isCompact ? 13 : 15,
                color: isSelected ? Colors.white : const Color(0xFF64748B),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: isCompact ? 10.5 : 11.5,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                      color: isSelected ? Colors.white : const Color(0xFF64748B),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
