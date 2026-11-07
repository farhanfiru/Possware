import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/order.dart';
import '../../providers/pos_provider.dart';
import 'bill_receipt_dialog.dart';
import 'order_type_selector.dart';

class CartSummaryPanel extends StatelessWidget {
  final PosProvider pos;
  final bool isBottomSheet;
  final VoidCallback? onClose;

  const CartSummaryPanel({
    super.key,
    required this.pos,
    this.isBottomSheet = false,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: pos,
      builder: (context, _) {
        final cartByShop = pos.cartByShop;

        return Container(
          color: AppTheme.surface,
      child: Column(
        children: [
          // Cart Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              color: AppTheme.surface,
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 0.8)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.receipt_long_rounded, color: Color(0xFF0F172A), size: 18),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _getCartTitle(pos),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                            letterSpacing: -0.2,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          '${pos.cart.length} ${pos.cart.length == 1 ? 'item' : 'items'} in order',
                          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (pos.cart.isNotEmpty && pos.activeBillForEdit == null)
                      IconButton(
                        icon: const Icon(Icons.delete_sweep_outlined, color: Color(0xFF94A3B8), size: 21),
                        tooltip: 'Clear Cart',
                        visualDensity: VisualDensity.compact,
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Clear Cart'),
                              content: const Text('Remove all items from current order?'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Clear'),
                                ),
                              ],
                            ),
                          );
                          if (confirm == true) {
                            pos.clearCart();
                          }
                        },
                      ),
                    if (isBottomSheet && onClose != null)
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                        visualDensity: VisualDensity.compact,
                        onPressed: onClose,
                      ),
                  ],
                ),
              ],
            ),
          ),

          // Scrollable Cart Body: Top Options (Table/Customer info) + Cart Items
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                // Order Type Selector & Dining Table / Delivery Options
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: const BoxDecoration(
                    color: AppTheme.surface,
                    border: Border(bottom: BorderSide(color: AppTheme.surfaceBorder, width: 0.8)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      OrderTypeSelector(pos: pos, isCompact: true),
                      if (pos.orderType == OrderType.dineIn) ...[
                        _buildCartTableSelector(context, pos),
                        _buildCustomerQuickDetails(context, pos),
                      ] else if (pos.orderType == OrderType.parcel) ...[
                        _buildCartParcelSection(context, pos),
                        _buildCustomerQuickDetails(context, pos),
                      ] else if (pos.orderType == OrderType.walkIn) ...[
                        _buildCustomerQuickDetails(context, pos),
                      ] else if (pos.orderType == OrderType.delivery) ...[
                        _buildCartDeliverySection(context, pos),
                      ],
                    ],
                  ),
                ),

                // Items List (Shop Grouped)
                if (pos.cart.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: const BoxDecoration(
                              color: Color(0xFFF1F5F9),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.shopping_bag_outlined, size: 32, color: Color(0xFF94A3B8)),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Order is empty',
                            style: TextStyle(
                              color: AppTheme.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Tap dishes from the menu to add',
                            style: TextStyle(color: AppTheme.textSecondary, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Column(
                      children: cartByShop.entries.map((group) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Shop Header Badge
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              margin: const EdgeInsets.only(top: 8, bottom: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.storefront_rounded, size: 12, color: Color(0xFF64748B)),
                                  const SizedBox(width: 4),
                                  Text(
                                    group.key.toUpperCase(),
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.4,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Items for this shop
                            ...group.value.map((item) {
                              final itemIndex = pos.cart.indexOf(item);
                              return _buildCartRow(context, pos, item, itemIndex);
                            }),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
              ],
            ),
          ),

          // Cart Footer & Summary
          _buildCartFooter(context, pos),
        ],
      ),
    );
      },
    );
  }

  String _getCartTitle(PosProvider pos) {
    if (pos.orderType == OrderType.dineIn) {
      if (pos.selectedTable != null) {
        return 'DINE IN • ${pos.selectedTable!.tableName.toUpperCase()}';
      }
      return 'DINE IN ORDER';
    }
    return '${pos.orderType.displayName.toUpperCase()} ORDER';
  }

  Widget _buildCartRow(
    BuildContext context,
    PosProvider pos,
    dynamic item,
    int index,
  ) {
    final canDecrease = pos.canDecreaseQuantity(index);
    final isLocked = item.isLocked;

    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isLocked ? const Color(0xFFFDE68A) : const Color(0xFFE2E8F0),
          width: 0.8,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x05000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.productName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          letterSpacing: -0.2,
                          color: AppTheme.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isLocked) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFFDE68A), width: 0.7),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.lock_outline_rounded, size: 9, color: Color(0xFFD97706)),
                            const SizedBox(width: 2),
                            Text(
                              'BILLED (${item.minQuantity})',
                              style: const TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFB45309),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  Formatters.currency(item.subtotal),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${Formatters.currency(item.unitPrice)} each',
                style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
              // Tactile Stepper Pill
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0), width: 0.8),
                ),
                padding: const EdgeInsets.all(2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildQtyButton(
                      icon: Icons.remove,
                      onTap: canDecrease ? () => pos.updateItemQuantity(index, -1) : null,
                      isEnabled: canDecrease,
                      tooltip: canDecrease ? null : 'Billed items cannot be removed',
                    ),
                    Container(
                      constraints: const BoxConstraints(minWidth: 28),
                      alignment: Alignment.center,
                      child: Text(
                        '${item.quantity}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    _buildQtyButton(
                      icon: Icons.add,
                      onTap: () => pos.updateItemQuantity(index, 1),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (item.notes != null && (item.notes as String).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Note: ${item.notes}',
                style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontStyle: FontStyle.italic),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQtyButton({
    required IconData icon,
    VoidCallback? onTap,
    bool isEnabled = true,
    String? tooltip,
  }) {
    final button = Material(
      color: isEnabled ? Colors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            boxShadow: isEnabled
                ? const [
                    BoxShadow(
                      color: Color(0x0A000000),
                      blurRadius: 2,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Icon(
            icon,
            size: 14,
            color: isEnabled ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
          ),
        ),
      ),
    );

    if (tooltip != null) {
      return Tooltip(message: tooltip, child: button);
    }
    return button;
  }

  Widget _buildCartFooter(BuildContext context, PosProvider pos) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(top: BorderSide(color: AppTheme.surfaceBorder, width: 0.9)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Subtotal
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Subtotal', style: TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
                Text(
                  Formatters.currency(pos.subtotal),
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppTheme.textPrimary),
                ),
              ],
            ),
            if (pos.discount > 0) ...[
              const SizedBox(height: 4),
              InkWell(
                onTap: () => _showDiscountDialog(context, pos),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: const [
                          Text('Discount', style: TextStyle(color: Colors.green, fontSize: 13, fontWeight: FontWeight.w600)),
                          SizedBox(width: 4),
                          Icon(Icons.edit_rounded, size: 13, color: Colors.green),
                        ],
                      ),
                      Row(
                        children: [
                          Text(
                            '- ${Formatters.currency(pos.discount)}',
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: Colors.green),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => pos.setDiscount(0.0),
                            child: const Icon(Icons.close_rounded, size: 15, color: Colors.red),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ] else if (pos.cart.isNotEmpty) ...[
              const SizedBox(height: 3),
              Align(
                alignment: Alignment.centerRight,
                child: InkWell(
                  onTap: () => _showDiscountDialog(context, pos),
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Icon(Icons.local_offer_outlined, size: 13, color: AppTheme.primary),
                        SizedBox(width: 4),
                        Text('Add Discount', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.primary)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            if (pos.tax > 0) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Tax', style: TextStyle(color: Colors.orange, fontSize: 13)),
                  Text(
                    '+ ${Formatters.currency(pos.tax)}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: Colors.orange),
                  ),
                ],
              ),
            ],
            if (pos.orderType == OrderType.parcel && pos.parcelCharge > 0) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Parcel Charge', style: TextStyle(color: AppTheme.orderParcel, fontSize: 13, fontWeight: FontWeight.w600)),
                  Text(
                    '+ ${Formatters.currency(pos.parcelCharge)}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppTheme.orderParcel),
                  ),
                ],
              ),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1),
            ),
            // Total Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TOTAL',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        letterSpacing: 0.6,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    Text(
                      'Inc. taxes & charges',
                      style: TextStyle(
                        fontSize: 10,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
                Text(
                  Formatters.currency(pos.totalAmount),
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 22,
                    letterSpacing: -0.5,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // SAVE ORDER: Shown for all order types (Dine In, Walkin, Parcel, Delivery) when drafting a fresh order
            if (pos.activeBillForEdit == null) ...[
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: pos.isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.bookmark_rounded, size: 20),
                  label: Text(
                    pos.isLoading ? 'SAVING ORDER...' : 'SAVE ORDER',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, letterSpacing: 0.5),
                  ),
                  onPressed: (pos.cart.isEmpty || pos.isLoading)
                      ? null
                      : () async {
                          if (pos.orderType == OrderType.dineIn && pos.selectedTable == null) {
                            showDialog(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Row(
                                  children: [
                                    Icon(Icons.table_restaurant_rounded, color: Colors.redAccent),
                                    SizedBox(width: 8),
                                    Text('Table Required', style: TextStyle(fontSize: 16)),
                                  ],
                                ),
                                content: const Text('Please select a dining table for Dine-In order before saving.'),
                                actions: [
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary),
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text('OK'),
                                  ),
                                ],
                              ),
                            );
                            return;
                          }

                          final messenger = ScaffoldMessenger.of(context);
                          final nav = Navigator.of(context);
                          final closeCallback = onClose;
                          final isSheet = isBottomSheet;

                          final phone = pos.customerPhoneController.text.trim();
                          if (phone.isNotEmpty && (phone.length != 10 || !RegExp(r'^\d{10}$').hasMatch(phone))) {
                            messenger.clearSnackBars();
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text('Customer Phone must be exactly 10 digits.'),
                                backgroundColor: Colors.redAccent,
                                duration: Duration(milliseconds: 2000),
                                showCloseIcon: true,
                              ),
                            );
                            return;
                          }

                          if (pos.orderType == OrderType.delivery) {
                            if (!_validateDeliveryFields(context)) return;
                          }

                          final ok = await pos.saveOrder();
                          if (ok) {
                            // Dismiss bottom sheet cleanly once order is saved
                            if (isSheet) {
                              if (closeCallback != null) {
                                closeCallback();
                              } else {
                                nav.maybePop();
                              }
                            }
                            messenger.clearSnackBars();
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text('Order saved successfully! Ready for next order.'),
                                backgroundColor: AppTheme.primary,
                                duration: Duration(milliseconds: 2000),
                                showCloseIcon: true,
                              ),
                            );
                          } else {
                            messenger.clearSnackBars();
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(pos.errorMessage ?? 'Failed to save order.'),
                                backgroundColor: Colors.red.shade800,
                                duration: const Duration(milliseconds: 2200),
                                showCloseIcon: true,
                              ),
                            );
                          }
                        },
                ),
              ),
            ],

            // Action: PRINT BILL (only when updating an existing bill)
            if (pos.activeBillForEdit != null)
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: pos.isProcessingBilling
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.print_rounded, size: 20),
                  label: Text(
                    pos.isProcessingBilling
                        ? 'PRINTING BILL...'
                        : (pos.activeBillForEdit != null ? 'PRINT UPDATED BILL' : 'PRINT BILL'),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, letterSpacing: 0.5),
                  ),
                onPressed: (pos.cart.isEmpty || pos.isProcessingBilling)
                    ? null
                    : () async {
                        if (pos.orderType == OrderType.dineIn && pos.selectedTable == null) {
                          showDialog(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Row(
                                children: [
                                  Icon(Icons.table_restaurant_rounded, color: Colors.redAccent),
                                  SizedBox(width: 8),
                                  Text('Table Required', style: TextStyle(fontSize: 16)),
                                ],
                              ),
                              content: const Text('Please select a dining table for Dine-In order.'),
                              actions: [
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary),
                                  onPressed: () => Navigator.pop(ctx),
                                  child: const Text('OK'),
                                ),
                              ],
                            ),
                          );
                          return;
                        }

                        final phone = pos.customerPhoneController.text.trim();
                        if (phone.isNotEmpty && (phone.length != 10 || !RegExp(r'^\d{10}$').hasMatch(phone))) {
                          final m = ScaffoldMessenger.of(context);
                          m.clearSnackBars();
                          m.showSnackBar(
                            const SnackBar(
                              content: Text('Customer Phone must be exactly 10 digits.'),
                              backgroundColor: Colors.redAccent,
                              duration: Duration(milliseconds: 2000),
                              showCloseIcon: true,
                            ),
                          );
                          return;
                        }

                        if (pos.orderType == OrderType.delivery) {
                          if (!_validateDeliveryFields(context)) return;
                        }

                        final bill = await pos.printBill();
                        if (context.mounted) {
                          if (bill != null) {
                            if (isBottomSheet && onClose != null) {
                              onClose!();
                            }
                            showDialog(
                              context: context,
                              builder: (_) => BillReceiptDialog(bill: bill),
                            );
                          } else if (pos.errorMessage != null) {
                            final m = ScaffoldMessenger.of(context);
                            m.clearSnackBars();
                            m.showSnackBar(
                              SnackBar(
                                content: Text(pos.errorMessage!),
                                backgroundColor: Colors.red.shade700,
                                duration: const Duration(milliseconds: 2200),
                                showCloseIcon: true,
                              ),
                            );
                          }
                        }
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Dine-In Table Selector in Cart Summary Panel
  Widget _buildCartTableSelector(BuildContext context, PosProvider pos) {
    if (pos.tables.isEmpty) {
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: AppTheme.surfaceLight,
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Text('No tables configured', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.table_restaurant_rounded,
                    size: 14,
                    color: pos.selectedTable == null ? const Color(0xFFE11D48) : const Color(0xFF0F172A),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    pos.selectedTable == null
                        ? 'Select Dining Table *'
                        : 'Table: ${pos.selectedTable!.tableName}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: pos.selectedTable == null ? const Color(0xFFE11D48) : const Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: pos.tables.length,
              separatorBuilder: (context, index) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final table = pos.tables[index];
                final isSelected = pos.selectedTable?.id == table.id;
                final isOccupied = table.isOccupied || table.isMerged;

                String displayLabel = table.tableName;
                if (displayLabel.toUpperCase().startsWith('TABLE ')) {
                  displayLabel = 'T${displayLabel.substring(6).trim()}';
                }

                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () {
                      if (isOccupied && (pos.currentActiveOrderId == null || table.activeOrderId != pos.currentActiveOrderId)) {
                        final m = ScaffoldMessenger.of(context);
                        m.clearSnackBars();
                        m.showSnackBar(
                          SnackBar(
                            content: Text('${table.tableName} is occupied by Order #${table.displayOrderNumber.isNotEmpty ? table.displayOrderNumber : (table.activeOrderNumber ?? "Active")}. Select another table or edit that order in Active Orders.'),
                            backgroundColor: Colors.orange.shade900,
                            duration: const Duration(milliseconds: 2200),
                            showCloseIcon: true,
                          ),
                        );
                        return;
                      }
                      pos.selectTable(table);
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? const Color(0xFF0F172A)
                            : (isOccupied ? const Color(0xFFFFFBEB) : Colors.white),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFF0F172A)
                              : (isOccupied ? const Color(0xFFFDE68A) : const Color(0xFFE2E8F0)),
                          width: isSelected ? 1.4 : 0.9,
                        ),
                        boxShadow: [
                          if (isSelected)
                            const BoxShadow(
                              color: Color(0x180F172A),
                              blurRadius: 4,
                              offset: Offset(0, 1),
                            ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isSelected) ...[
                            const Icon(Icons.check_rounded, size: 12, color: Colors.white),
                            const SizedBox(width: 4),
                          ] else if (isOccupied) ...[
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: Color(0xFFD97706),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Text(
                            table.isMerged ? '$displayLabel+' : displayLabel,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                              color: isSelected
                                  ? Colors.white
                                  : (isOccupied ? const Color(0xFFB45309) : const Color(0xFF1E293B)),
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
        ],
      ),
    );
  }

  // Parcel / Packaging Information in Cart Summary Panel
  Widget _buildCartParcelSection(BuildContext context, PosProvider pos) {
    final quickAmounts = [0.0, 10.0, 20.0, 30.0, 50.0];

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.orderParcel.withAlpha(80), width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.inventory_2_outlined, size: 14, color: AppTheme.orderParcel),
                  SizedBox(width: 5),
                  Text(
                    'Parcel / Packing Charge',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.orderParcel.withAlpha(25),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  Formatters.currency(pos.parcelCharge),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.orderParcel,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ...quickAmounts.map((amt) {
                  final isSelected = pos.parcelCharge == amt;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InkWell(
                      onTap: () => pos.setParcelCharge(amt),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: isSelected ? AppTheme.orderParcel : AppTheme.surface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isSelected ? AppTheme.orderParcel : AppTheme.surfaceBorder,
                            width: 0.9,
                          ),
                        ),
                        child: Text(
                          amt == 0 ? '₹0' : '₹${amt.toInt()}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: isSelected ? Colors.white : AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
                const SizedBox(width: 6),
                // Custom Edit Button
                InkWell(
                  onTap: () async {
                    final controller = TextEditingController(text: pos.parcelCharge.toStringAsFixed(0));
                    final customVal = await showDialog<double>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Custom Parcel Charge', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        content: TextField(
                          controller: controller,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            prefixText: '₹ ',
                            hintText: 'Enter charge (e.g. 15)',
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancel'),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary),
                            onPressed: () {
                              final val = double.tryParse(controller.text.trim()) ?? 0.0;
                              Navigator.pop(ctx, val);
                            },
                            child: const Text('Set'),
                          ),
                        ],
                      ),
                    );
                    if (customVal != null) {
                      pos.setParcelCharge(customVal);
                    }
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.edit, size: 11, color: AppTheme.textSecondary),
                        SizedBox(width: 3),
                        Text('Custom', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Delivery Customer Information in Cart Summary Panel
  Widget _buildCartDeliverySection(BuildContext context, PosProvider pos) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceLight,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.surfaceBorder, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.delivery_dining_rounded, size: 15, color: AppTheme.primary),
              SizedBox(width: 5),
              Text(
                'Delivery Information *',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primary),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Customer Name (Required for delivery)
          TextField(
            controller: pos.customerNameController,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              hintText: 'Customer Name (Required) *',
              prefixIcon: const Icon(Icons.person_outline_rounded, size: 16, color: AppTheme.primary),
              isDense: true,
              filled: true,
              fillColor: AppTheme.surface,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
              ),
            ),
            style: const TextStyle(fontSize: 12, color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 6),

          // Customer Mobile Number (Exactly 10 digits required)
          TextField(
            controller: pos.customerPhoneController,
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(10),
            ],
            decoration: InputDecoration(
              hintText: 'Customer Phone (10 Digits Required) *',
              prefixIcon: const Icon(Icons.phone_rounded, size: 16, color: AppTheme.primary),
              isDense: true,
              filled: true,
              fillColor: AppTheme.surface,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
              ),
            ),
            style: const TextStyle(fontSize: 12, color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 6),

          // Delivery Address (Required)
          TextField(
            controller: pos.deliveryAddressController,
            decoration: InputDecoration(
              hintText: 'Delivery address / Location (Required) *',
              prefixIcon: const Icon(Icons.location_on_outlined, size: 16, color: AppTheme.primary),
              isDense: true,
              filled: true,
              fillColor: AppTheme.surface,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
              ),
            ),
            style: const TextStyle(fontSize: 12, color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 6),

          // Landmark or notes (Optional)
          TextField(
            controller: pos.deliveryNotesController,
            decoration: InputDecoration(
              hintText: 'Landmark or delivery notes (optional)',
              prefixIcon: const Icon(Icons.notes_rounded, size: 16, color: AppTheme.textSecondary),
              isDense: true,
              filled: true,
              fillColor: AppTheme.surface,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
              ),
            ),
            style: const TextStyle(fontSize: 12, color: AppTheme.textPrimary),
          ),
        ],
      ),
    );
  }

  bool _validateDeliveryFields(BuildContext context) {
    if (pos.orderType != OrderType.delivery) return true;

    final name = pos.customerNameController.text.trim();
    final phone = pos.customerPhoneController.text.trim();
    final address = pos.deliveryAddressController.text.trim();

    String? error;
    if (name.isEmpty) {
      error = 'Please enter Customer Name for Delivery order.';
    } else if (!RegExp(r'^\d{10}$').hasMatch(phone)) {
      error = 'Customer Phone must be exactly 10 digits for Delivery order.';
    } else if (address.isEmpty) {
      error = 'Please enter Delivery Address / Location for Delivery order.';
    }

    if (error != null) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Row(
            children: [
              Icon(Icons.delivery_dining_rounded, color: Colors.redAccent),
              SizedBox(width: 8),
              Text('Delivery Details Required', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Text(error!),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return false;
    }
    return true;
  }


  Widget _buildCustomerQuickDetails(BuildContext context, PosProvider pos) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.person_outline_rounded, size: 14, color: Color(0xFF64748B)),
              const SizedBox(width: 5),
              const Text(
                'Customer Info (Optional)',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
              ),
              const Spacer(),
              if (pos.customerNameController.text.isNotEmpty || pos.customerPhoneController.text.isNotEmpty)
                InkWell(
                  onTap: () => pos.clearCustomerDetails(),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Text('Clear', style: TextStyle(fontSize: 10, color: Color(0xFFEF4444), fontWeight: FontWeight.bold)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: TextField(
                  controller: pos.customerNameController,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    hintText: 'Customer Name',
                    isDense: true,
                    filled: true,
                    fillColor: AppTheme.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
                    ),
                  ),
                  style: const TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 6,
                child: TextField(
                  controller: pos.customerPhoneController,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(10),
                  ],
                  decoration: InputDecoration(
                    hintText: 'Phone (10 Digits)',
                    prefixText: '+91 ',
                    prefixStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textSecondary),
                    isDense: true,
                    filled: true,
                    fillColor: AppTheme.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: const BorderSide(color: AppTheme.surfaceBorder, width: 0.8),
                    ),
                  ),
                  style: const TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showDiscountDialog(BuildContext context, PosProvider pos) async {
    final subtotal = pos.subtotal;
    if (subtotal <= 0) return;

    final remainder10 = subtotal % 10;
    final remainder5 = subtotal % 5;
    final roundTo10Discount = remainder10 > 0 ? remainder10 : 0.0;
    final roundTo5Discount = remainder5 > 0 ? remainder5 : 0.0;

    final controller = TextEditingController(
      text: pos.discount > 0
          ? (pos.discount.truncateToDouble() == pos.discount
              ? pos.discount.toInt().toString()
              : pos.discount.toStringAsFixed(2))
          : '',
    );

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.local_offer_rounded, color: Colors.green, size: 22),
            SizedBox(width: 8),
            Text('Bill Discount', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Subtotal: ${Formatters.currency(subtotal)}',
                style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              if (roundTo10Discount > 0 || roundTo5Discount > 0) ...[
                const Text('Quick Round-off:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textPrimary)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (roundTo10Discount > 0)
                      ActionChip(
                        backgroundColor: Colors.green.shade50,
                        side: BorderSide(color: Colors.green.shade300),
                        label: Text(
                          'Round to ₹${(subtotal - roundTo10Discount).toStringAsFixed(0)} (-₹${roundTo10Discount.toStringAsFixed(0)})',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.green.shade800),
                        ),
                        onPressed: () {
                          controller.text = roundTo10Discount.toStringAsFixed(0);
                        },
                      ),
                    if (roundTo5Discount > 0 && roundTo5Discount != roundTo10Discount)
                      ActionChip(
                        backgroundColor: Colors.green.shade50,
                        side: BorderSide(color: Colors.green.shade300),
                        label: Text(
                          'Round to ₹${(subtotal - roundTo5Discount).toStringAsFixed(0)} (-₹${roundTo5Discount.toStringAsFixed(0)})',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.green.shade800),
                        ),
                        onPressed: () {
                          controller.text = roundTo5Discount.toStringAsFixed(0);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              const Text('Quick Presets:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textPrimary)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [5, 10, 20, 50, 100].where((p) => p < subtotal).map((amt) {
                  return ActionChip(
                    label: Text('₹$amt', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    onPressed: () => controller.text = '$amt',
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  prefixText: '₹ ',
                  labelText: 'Custom Discount Amount',
                  hintText: 'Enter discount',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => controller.clear(),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (pos.discount > 0)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () {
                pos.setDiscount(0.0);
                Navigator.pop(ctx);
              },
              child: const Text('Remove Discount'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final val = double.tryParse(controller.text.trim()) ?? 0.0;
              pos.setDiscount(val.clamp(0.0, subtotal));
              Navigator.pop(ctx);
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }
}
