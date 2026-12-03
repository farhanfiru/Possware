import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/shop_registry.dart';
import '../../data/models/order.dart';
import '../../providers/auth_provider.dart';
import '../../providers/pos_provider.dart';

class ActiveOrdersScreen extends StatefulWidget {
  final VoidCallback? onSwitchToPos;

  const ActiveOrdersScreen({super.key, this.onSwitchToPos});

  @override
  State<ActiveOrdersScreen> createState() => _ActiveOrdersScreenState();
}

class _ActiveOrdersScreenState extends State<ActiveOrdersScreen> {
  String _selectedFilter = 'ALL';
  final Set<String> _closingOrderIds = {};

  @override
  Widget build(BuildContext context) {
    final pos = context.watch<PosProvider>();
    final auth = context.watch<AuthProvider>();
    final isStaff = auth.isStaff;
    final currentUserId = auth.currentUser?.id;
    final staffTerminal = auth.terminalPrefix;

    final userActiveOrders = pos.getActiveOrdersForUser(
      userId: currentUserId,
      terminalPrefix: staffTerminal,
      isAdmin: auth.isAdmin,
    );

    int walkinCount = 0;
    int parcelCount = 0;
    int dineInCount = 0;
    int deliveryCount = 0;
    final List<OrderModel> activeOrders = [];

    for (final order in userActiveOrders) {
      if (order.orderType == OrderType.walkIn) {
        walkinCount++;
      } else if (order.orderType == OrderType.parcel) {
        parcelCount++;
      } else if (order.orderType == OrderType.dineIn) {
        dineInCount++;
      } else if (order.orderType == OrderType.delivery) {
        deliveryCount++;
      }

      bool matches = false;
      if (_selectedFilter == 'ALL') {
        matches = true;
      } else if (_selectedFilter == 'WALKIN') {
        matches = order.orderType == OrderType.walkIn;
      } else if (_selectedFilter == 'PARCEL') {
        matches = order.orderType == OrderType.parcel;
      } else if (_selectedFilter == 'DINE_IN') {
        matches = order.orderType == OrderType.dineIn;
      } else if (_selectedFilter == 'DELIVERY') {
        matches = order.orderType == OrderType.delivery;
      } else {
        matches = order.orderType.dbValue == _selectedFilter;
      }
      if (matches) activeOrders.add(order);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 600;

        return Scaffold(
          backgroundColor: const Color(0xFFF1F5F9), // Slate-100 canvas for crisp card pop
          body: Padding(
            padding: EdgeInsets.all(isMobile ? 14 : 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Active / Open Orders',
                            style: TextStyle(
                              fontSize: isMobile ? 20 : 24,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isStaff
                                ? '${userActiveOrders.length} Open Orders (Terminal $staffTerminal)'
                                : '${userActiveOrders.length} Open Orders across All Stations',
                            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 22, color: AppTheme.textPrimary),
                      tooltip: 'Refresh Active Orders',
                      onPressed: pos.loadActiveOrders,
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Order Type Filter Chips (Horizontal Scrollable for mobile)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Row(
                    children: [
                      _buildFilterChip('ALL', 'All (${userActiveOrders.length})'),
                      const SizedBox(width: 8),
                      _buildFilterChip(
                        'DINE_IN',
                        'Dine In ($dineInCount)',
                      ),
                      const SizedBox(width: 8),
                      _buildFilterChip(
                        'WALKIN',
                        'Walkin ($walkinCount)',
                      ),
                      const SizedBox(width: 8),
                      _buildFilterChip(
                        'PARCEL',
                        'Parcel ($parcelCount)',
                      ),
                      const SizedBox(width: 8),
                      _buildFilterChip(
                        'DELIVERY',
                        'Delivery ($deliveryCount)',
                      ),
                      const SizedBox(width: 16),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Active Orders List with Slide Down to Refresh
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      await pos.loadActiveOrders();
                      await pos.loadTables();
                    },
                    color: AppTheme.primary,
                    child: activeOrders.isEmpty
                        ? LayoutBuilder(
                            builder: (context, constraints) => SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                                child: Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(16),
                                        decoration: BoxDecoration(
                                          color: AppTheme.primaryLight,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(Icons.receipt_long_outlined, size: 36, color: AppTheme.primary),
                                      ),
                                      const SizedBox(height: 12),
                                      const Text(
                                        'No active orders in this filter',
                                        style: TextStyle(color: AppTheme.textPrimary, fontSize: 15, fontWeight: FontWeight.w700),
                                      ),
                                      const SizedBox(height: 4),
                                      const Text(
                                        'Orders saved for later will appear here',
                                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          )
                        : ListView.separated(
                            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                            padding: const EdgeInsets.only(top: 4, bottom: 40),
                            itemCount: activeOrders.length,
                            separatorBuilder: (context, index) => const SizedBox(height: 16),
                            itemBuilder: (context, index) {
                              final order = activeOrders[index];
                              return _buildOrderCard(context, pos, order, isMobile);
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFilterChip(String value, String label) {
    final isSelected = _selectedFilter == value;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _selectedFilter = value),
        borderRadius: BorderRadius.circular(22),
        splashColor: AppTheme.primaryLight,
        highlightColor: Colors.transparent,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7.5),
          decoration: BoxDecoration(
            color: isSelected ? AppTheme.primary : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: isSelected ? AppTheme.primary : Colors.transparent,
              width: 1,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: AppTheme.primary.withAlpha(50),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
              letterSpacing: -0.1,
              color: isSelected ? Colors.white : AppTheme.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOrderCard(BuildContext context, PosProvider pos, OrderModel order, bool isMobile) {
    final tableName = pos.getTableForOrder(order);
    final displayTag = '#${order.displayOrderNumber}';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFCBD5E1), width: 1.4),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0C0F172A),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
          BoxShadow(
            color: Color(0x040F172A),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Order Header Strip (Distinct visual banner separating this order from others)
          Container(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 16, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1.2)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFCBD5E1), width: 0.8),
                  ),
                  child: const Icon(Icons.receipt_long_rounded, color: Color(0xFF0F172A), size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Text(
                            displayTag,
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Color(0xFF0F172A), letterSpacing: -0.2),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFCBD5E1), width: 0.8),
                            ),
                            child: Text(
                              order.orderType.displayName.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF334155),
                              ),
                            ),
                          ),
                          if (order.orderType == OrderType.parcel && order.parcelCharge > 0) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.orderParcel.withAlpha(25),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: AppTheme.orderParcel.withAlpha(90), width: 0.8),
                              ),
                              child: Text(
                                '+ ₹${order.parcelCharge.toStringAsFixed(0)} Pack',
                                style: const TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.orderParcel,
                                ),
                              ),
                            ),
                          ],
                          if (tableName != null) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.brown.shade50,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: Colors.brown.shade200, width: 0.8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.table_restaurant_rounded, size: 11, color: Colors.brown.shade800),
                                  const SizedBox(width: 3),
                                  Text(
                                    tableName.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.brown.shade800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        Formatters.formatDateTime(order.createdAt),
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                Text(
                  Formatters.currency(
                    order.totalAmount > 0
                        ? order.totalAmount
                        : order.items.fold<double>(0.0, (sum, i) => sum + i.subtotal),
                  ),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0F172A),
                    letterSpacing: -0.3,
                  ),
                ),
              ],
            ),
          ),

          // Order Body
          Padding(
            padding: EdgeInsets.all(isMobile ? 14 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Metadata: Table & Customer info
                if (tableName != null || order.customerName != null) ...[
                  Row(
                    children: [
                      if (tableName != null) ...[
                        Icon(Icons.table_restaurant_rounded, size: 14, color: Colors.brown.shade700),
                        const SizedBox(width: 4),
                        Text(
                          tableName,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.brown.shade900),
                        ),
                        if (order.customerName != null) ...[
                          const SizedBox(width: 8),
                          const Text('•', style: TextStyle(color: AppTheme.textSecondary)),
                          const SizedBox(width: 8),
                        ],
                      ],
                      if (order.customerName != null) ...[
                        const Icon(Icons.person_outline, size: 14, color: AppTheme.textSecondary),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '${order.customerName} (${order.customerPhone ?? 'N/A'})',
                            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                ],

                // Items summary chips categorized by shop with styled shop badge
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  children: order.items.map((item) {
                    final shopName = ShopRegistry.resolve(item.shopId, item.shopName);
                    final shopColors = ShopRegistry.getShopColors(shopName);

                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                      decoration: BoxDecoration(
                        color: shopColors.bg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: shopColors.border, width: 0.8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '[$shopName]',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: shopColors.text,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${item.productName} × ${item.quantity}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),

                const SizedBox(height: 12),
                const Divider(height: 1, color: Color(0xFFE2E8F0)),
                const SizedBox(height: 10),

                // Action Buttons: CANCEL ORDER (Red) | EDIT ORDER | CLOSE ORDER
                Row(
                  children: [
              // 1. CANCEL ORDER (Red)
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                    side: const BorderSide(color: Color(0xFFFCA5A5), width: 1),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    backgroundColor: const Color(0xFFFEF2F2),
                  ),
                  icon: const Icon(Icons.cancel_outlined, size: 15, color: Color(0xFFDC2626)),
                  label: const Text(
                    'CANCEL',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFFDC2626)),
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text('Cancel Order #${order.displayOrderNumber}?'),
                        content: Text(
                          tableName != null
                              ? 'Are you sure you want to cancel this order for $tableName? The table will be freed and this order will be removed.'
                              : 'Are you sure you want to cancel Order #${order.displayOrderNumber}?',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('No, Keep'),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Yes, Cancel', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      final ok = await pos.cancelOrder(order);
                      if (ok) {
                        messenger.clearSnackBars();
                        messenger.showSnackBar(
                          SnackBar(
                            behavior: SnackBarBehavior.floating,
                            dismissDirection: DismissDirection.horizontal,
                            showCloseIcon: true,
                            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            content: Text('Order #${order.displayOrderNumber} has been cancelled.'),
                            backgroundColor: const Color(0xFFDC2626),
                            duration: const Duration(milliseconds: 2000),
                          ),
                        );
                      }
                    }
                  },
                ),
              ),
              const SizedBox(width: 6),
              // 2. EDIT ORDER
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                    side: const BorderSide(color: Color(0xFFE2E8F0), width: 1),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    backgroundColor: const Color(0xFFF8FAFC),
                  ),
                  icon: const Icon(Icons.edit_note_rounded, size: 16, color: Color(0xFF334155)),
                  label: const Text(
                    'EDIT',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                  ),
                  onPressed: () {
                    pos.reopenOrder(order);
                    if (widget.onSwitchToPos != null) {
                      widget.onSwitchToPos!();
                    }
                  },
                ),
              ),
              const SizedBox(width: 6),
              // 3. CLOSE ORDER
              Expanded(
                child: () {
                  final isClosing = _closingOrderIds.contains(order.id);
                  return ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: isClosing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.check_circle_rounded, size: 16),
                    label: Text(
                      isClosing ? 'CLOSING...' : 'CLOSE',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.3),
                    ),
                    onPressed: isClosing
                        ? null
                        : () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final auth = context.read<AuthProvider>();
                            final staffName = auth.profile?.fullName ?? auth.currentUser?.email ?? 'Cashier';
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Close Order?'),
                                content: Text(
                                  tableName != null
                                      ? 'Close Order #${order.displayOrderNumber} for $tableName? The table will be marked open and the bill will be moved to Payments.'
                                      : 'Close Order #${order.displayOrderNumber}? The bill will be moved to Payments.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('Cancel'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A)),
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('Close Order'),
                                  ),
                                ],
                              ),
                            );

                            if (confirm == true) {
                              setState(() => _closingOrderIds.add(order.id));
                              try {
                                final ok = await pos.closeOrder(order, billedBy: staffName);
                                if (mounted && ok) {
                                  messenger.clearSnackBars();
                                  messenger.showSnackBar(
                                    SnackBar(
                                      behavior: SnackBarBehavior.floating,
                                      dismissDirection: DismissDirection.horizontal,
                                      showCloseIcon: true,
                                      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                      content: Text(
                                        tableName != null
                                            ? '✓ Order #${order.displayOrderNumber} closed! $tableName is now open. Bill moved to Payments.'
                                            : '✓ Order #${order.displayOrderNumber} closed! Bill moved to Payments.',
                                      ),
                                      backgroundColor: AppTheme.cashGreen,
                                      duration: const Duration(milliseconds: 2000),
                                    ),
                                  );
                                }
                              } finally {
                                if (mounted) {
                                  setState(() => _closingOrderIds.remove(order.id));
                                }
                              }
                            }
                          },
                  );
                }(),
              ),
            ],
          ),
        ],
      ),
    ),
  ],
),
);
  }
}
