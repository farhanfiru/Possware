import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/restaurant_settings_service.dart';
import '../../core/services/whatsapp_billing_service.dart';
import '../../core/services/whatsapp_settings_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/receipt_printer.dart';
import '../../core/utils/shop_registry.dart';
import '../../data/models/bill.dart';
import '../../data/models/bill_item.dart';
import '../../providers/auth_provider.dart';
import '../../providers/pos_provider.dart';
import 'payment_dialog.dart';

class BillReceiptDialog extends StatefulWidget {
  final Bill bill;
  final bool showEditButton;

  const BillReceiptDialog({
    super.key,
    required this.bill,
    this.showEditButton = false,
  });

  @override
  State<BillReceiptDialog> createState() => _BillReceiptDialogState();
}

class _BillReceiptDialogState extends State<BillReceiptDialog> {
  static final Map<String, String> _staffNameCache = {};
  String? _resolvedStaffName;
  bool _isSendingWhatsApp = false;

  Future<void> _handleSendWhatsAppBill(BuildContext context, Bill bill) async {
    final messenger = ScaffoldMessenger.of(context);
    final auth = Provider.of<AuthProvider?>(context, listen: false);
    final staffName = _resolvedStaffName ?? auth?.profile?.fullName ?? auth?.currentUser?.email?.split('@').first ?? 'Cashier';
    final existingPhone = bill.customerPhone?.trim() ?? '';

    if (existingPhone.isNotEmpty && existingPhone.length >= 10) {
      setState(() => _isSendingWhatsApp = true);
      final res = await WhatsAppBillingService().sendBill(
        bill: bill,
        phone: existingPhone,
        billedBy: staffName,
      );
      if (mounted) setState(() => _isSendingWhatsApp = false);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.success ? AppTheme.cashGreen : const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    // Prompt for WhatsApp phone number
    final phoneCtrl = TextEditingController();
    final shouldSend = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.chat_bubble_outline_rounded, color: Color(0xFF10B981), size: 22),
            SizedBox(width: 10),
            Text('Send WhatsApp Bill', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Bill #${bill.displayBillNumber} - Total: ${Formatters.printCurrency(bill.totalAmount)}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Customer WhatsApp Mobile',
                hintText: 'e.g. 9876543210',
                prefixText: '+91 ',
                prefixIcon: const Icon(Icons.phone_outlined, size: 18),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.send_rounded, size: 16),
            label: const Text('Send Bill'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (shouldSend == true && phoneCtrl.text.trim().isNotEmpty) {
      setState(() => _isSendingWhatsApp = true);
      final res = await WhatsAppBillingService().sendBill(
        bill: bill,
        phone: phoneCtrl.text.trim(),
        billedBy: staffName,
      );
      if (mounted) setState(() => _isSendingWhatsApp = false);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.success ? AppTheme.cashGreen : const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _resolveStaffName();
  }

  Future<void> _resolveStaffName() async {
    final staffId = widget.bill.createdBy;
    if (staffId == null || staffId.trim().isEmpty) return;

    if (_staffNameCache.containsKey(staffId)) {
      if (mounted) setState(() => _resolvedStaffName = _staffNameCache[staffId]);
      return;
    }

    try {
      final auth = Provider.of<AuthProvider?>(context, listen: false);
      if (auth?.currentUser?.id == staffId && auth?.profile?.fullName != null) {
        final name = auth!.profile!.fullName;
        _staffNameCache[staffId] = name;
        if (mounted) setState(() => _resolvedStaffName = name);
        return;
      }

      final res = await Supabase.instance.client
          .from('profiles')
          .select('full_name, email')
          .eq('id', staffId)
          .maybeSingle()
          .timeout(const Duration(seconds: 4));

      if (res != null) {
        final name = (res['full_name'] as String?)?.trim();
        final email = (res['email'] as String?)?.trim();
        final resolved = (name != null && name.isNotEmpty)
            ? name
            : ((email != null && email.isNotEmpty) ? email.split('@').first : 'Staff');
        _staffNameCache[staffId] = resolved;
        if (mounted) setState(() => _resolvedStaffName = resolved);
      }
    } catch (_) {
      // Keep null or fallback gracefully
    }
  }

  Widget _buildPaymentBadge(Bill bill) {
    if (bill.isCancelled) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFFECACA), width: 0.8),
        ),
        child: const Text(
          'CANCELLED',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: Color(0xFFDC2626),
            letterSpacing: 0.5,
          ),
        ),
      );
    }

    if (!bill.isPaid) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF3E0),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFFFB74D), width: 0.8),
        ),
        child: const Text(
          'UNPAID',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: Color(0xFFE65100),
            letterSpacing: 0.5,
          ),
        ),
      );
    }

    final method = bill.paymentMethod.toUpperCase();
    Color bg;
    Color fg;
    String label;

    switch (method) {
      case 'GPAY':
        bg = const Color(0xFFE3F2FD);
        fg = const Color(0xFF1976D2);
        label = 'GPAY';
        break;
      case 'CASH':
        bg = const Color(0xFFE8F5E9);
        fg = const Color(0xFF2E7D32);
        label = 'CASH';
        break;
      case 'SPLIT':
        bg = const Color(0xFFEDE7F6);
        fg = const Color(0xFF5E35B1);
        label = 'SPLIT';
        break;
      default:
        bg = const Color(0xFFE3F2FD);
        fg = const Color(0xFF1976D2);
        label = method;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: fg,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bill = widget.bill;
    final pos = Provider.of<PosProvider?>(context, listen: false);
    final auth = Provider.of<AuthProvider?>(context, listen: false);
    final isAdmin = auth?.isAdmin ?? false;

    // Resolve split cash & gpay amounts
    double cashAmt = bill.splitCashAmount;
    double gpayAmt = bill.splitGPayAmount;
    if (cashAmt == 0 && gpayAmt == 0) {
      final cached = PosProvider.localPaymentsCache[bill.id];
      if (cached != null) {
        for (final p in cached) {
          final m = (p['payment_method'] ?? '').toString().toUpperCase();
          final a = (p['amount'] as num?)?.toDouble() ?? 0.0;
          if (m == 'CASH') {
            cashAmt += a;
          } else {
            gpayAmt += a;
          }
        }
      }
    }

    final mq = MediaQuery.of(context);
    final screenHeight = mq.size.height;
    final isLandscape = mq.orientation == Orientation.landscape || mq.size.width > mq.size.height;
    final isCompactHeight = isLandscape || screenHeight < 700;

    final dialogHeight = isLandscape
        ? (screenHeight * 0.78).clamp(360.0, 480.0)
        : (screenHeight * 0.78).clamp(500.0, 750.0);

    return Dialog(
      backgroundColor: AppTheme.surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: isLandscape ? 12 : 24,
      ),
      child: SizedBox(
        width: 450,
        height: dialogHeight,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 18,
            vertical: isCompactHeight ? 12 : 16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Circular Icon (Blue Receipt Icon)
              Center(
                child: Container(
                  width: isCompactHeight ? 36 : 46,
                  height: isCompactHeight ? 36 : 46,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE3F2FD),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.receipt_long_rounded,
                    color: const Color(0xFF1976D2),
                    size: isCompactHeight ? 20 : 25,
                  ),
                ),
              ),
              SizedBox(height: isCompactHeight ? 4 : 8),

              // Title: "Bill Details"
              Center(
                child: Text(
                  'Bill Details',
                  style: TextStyle(
                    fontSize: isCompactHeight ? 16 : 19,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              const SizedBox(height: 2),

              // Subtitle: "Bill #..."
              Center(
                child: Text(
                  'Bill #${bill.displayBillNumber}${bill.currentVersion > 1 ? ' • Rev ${bill.currentVersion}' : ''}',
                  style: TextStyle(
                    fontSize: isCompactHeight ? 12 : 13.5,
                    color: AppTheme.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(height: isCompactHeight ? 8 : 12),

              // Scrollable Details Card Container
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceLight,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Restaurant Brand & Contact Header
                          ListenableBuilder(
                            listenable: RestaurantSettingsService(),
                            builder: (context, _) {
                              final store = RestaurantSettingsService();
                              return Column(
                                children: [
                                  Text(
                                    store.restaurantName.toUpperCase(),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.6,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                  if (store.tagline.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      store.tagline,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontStyle: FontStyle.italic,
                                        fontWeight: FontWeight.w500,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  ],
                                  if (store.phone.isNotEmpty || store.address.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      [if (store.phone.isNotEmpty) 'Ph: ${store.phone}', if (store.address.isNotEmpty) store.address].join(' • '),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  ],
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 9),
                                    child: Divider(height: 1, color: AppTheme.surfaceBorder),
                                  ),
                                ],
                              );
                            },
                          ),

                          // Date & Time Row
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Date & Time:',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF475569),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Flexible(
                                child: Text(
                                  Formatters.formatDateTime(bill.printedAt ?? bill.createdAt),
                                  textAlign: TextAlign.right,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 9),

                          // Payment Mode Row
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Payment Mode:',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF475569),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              _buildPaymentBadge(bill),
                            ],
                          ),
                          const SizedBox(height: 9),

                          // Order Type
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Order Type:',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF475569),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                bill.orderType ?? 'Dine In',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),

                          // Staff Name (Billed By)
                          if (bill.createdBy != null && bill.createdBy!.isNotEmpty) ...[
                            const SizedBox(height: 9),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Billed By:',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF475569),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.person_rounded, size: 14, color: AppTheme.primary),
                                    const SizedBox(width: 5),
                                    Text(
                                      _resolvedStaffName ??
                                          (bill.createdBy!.length > 8
                                              ? '${bill.createdBy!.substring(0, 8)}...'
                                              : bill.createdBy!),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],

                          // Customer Info (if available)
                          if (bill.customerName != null && bill.customerName!.isNotEmpty) ...[
                            const SizedBox(height: 9),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Customer:',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF475569),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '${bill.customerName!} ${bill.customerPhone != null ? '(${bill.customerPhone})' : ''}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ],

                          // Dining Table (only for Dine In)
                          if (bill.orderType?.toLowerCase() == 'dine in' &&
                              bill.tableDisplay != null &&
                              bill.tableDisplay!.isNotEmpty &&
                              bill.tableDisplay != 'N/A') ...[
                            const SizedBox(height: 9),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Dining Table:',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF475569),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  bill.tableDisplay!,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.primary,
                                  ),
                                ),
                              ],
                            ),
                          ],

                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 11),
                            child: Divider(height: 1, color: AppTheme.surfaceBorder),
                          ),

                          // Items List Grouped by Shop
                          () {
                            final Map<String, List<BillItem>> itemsByShop = {};
                            for (final item in bill.items) {
                              final sName = ShopRegistry.resolve(item.shopId, item.shopName);
                              itemsByShop.putIfAbsent(sName, () => []).add(item);
                            }

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: itemsByShop.entries.map((shopEntry) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Shop Header Section
                                    Container(
                                      margin: const EdgeInsets.only(top: 8, bottom: 5),
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF1F5F9),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: const Color(0xFFE2E8F0)),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.storefront_rounded,
                                            size: 13,
                                            color: AppTheme.primary,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            shopEntry.key.toUpperCase(),
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.primary,
                                              letterSpacing: 0.5,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    // Items under this shop
                                    ...shopEntry.value.map((item) {
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    item.productName,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: AppTheme.textPrimary,
                                                    ),
                                                    maxLines: 2,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                  Text(
                                                    '${item.quantity} × ${Formatters.currency(item.unitPrice)}',
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      color: AppTheme.textSecondary,
                                                      fontWeight: FontWeight.w600,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              Formatters.currency(item.subtotal),
                                              style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.textPrimary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }),
                                  ],
                                );
                              }).toList(),
                            );
                          }(),

                          // Discount breakdown if present
                          if (bill.discount > 0) ...[
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Subtotal:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                                Text(Formatters.currency(bill.subtotal),
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Discount:', style: TextStyle(fontSize: 12.5, color: Colors.green, fontWeight: FontWeight.w700)),
                                Text('- ${Formatters.currency(bill.discount)}',
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Colors.green)),
                              ],
                            ),
                          ],

                          // Extra charges (Parcel only if present)
                          if (bill.parcelCharge > 0) ...[
                            const SizedBox(height: 5),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Parcel / Packing:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                                Text('+ ${Formatters.currency(bill.parcelCharge)}',
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
                              ],
                            ),
                          ],

                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 11),
                            child: Divider(height: 1, color: AppTheme.surfaceBorder),
                          ),

                          // Total Amount Row
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Total Amount:',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              Text(
                                Formatters.currency(bill.totalAmount),
                                style: const TextStyle(
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.primary,
                                ),
                              ),
                            ],
                          ),

                          // Split Details (if Split Payment)
                          if (bill.isPaid && bill.paymentMethod.toUpperCase() == 'SPLIT') ...[
                            const SizedBox(height: 5),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text(
                                  'Cash: ${Formatters.currency(cashAmt)}  •  GPay: ${Formatters.currency(gpayAmt)}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ],

                          // Unpaid Note & Quick Pay Option
                          if (!bill.isPaid) ...[
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF8E1),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFFFE082), width: 0.9),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.info_outline_rounded, size: 14, color: Color(0xFFE65100)),
                                  const SizedBox(width: 6),
                                  const Expanded(
                                    child: Text(
                                      'Payment pending at Counter',
                                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFBF360C)),
                                    ),
                                  ),
                                  if (pos != null)
                                    InkWell(
                                      onTap: () {
                                        Navigator.pop(context);
                                        showDialog(
                                          context: context,
                                          builder: (_) => PaymentDialog(bill: bill, posProvider: pos),
                                        );
                                      },
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                        child: Text(
                                          'Collect Now →',
                                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppTheme.primary),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],

                          // Edit Bill (if requested & unpaid)
                          if (widget.showEditButton && !bill.isPaid && !bill.isCancelled && !bill.isRefunded) ...[
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: InkWell(
                                onTap: () {
                                  pos?.reopenBillForEdit(bill);
                                  Navigator.pop(context);
                                },
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  child: Text(
                                    'Edit Bill in POS ✎',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppTheme.primary),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              SizedBox(height: isCompactHeight ? 8 : 12),

              // Admin Cancel Bill Button (Exclusively for Admins on non-cancelled bills)
              if (isAdmin && !bill.isCancelled) ...[
                SizedBox(
                  width: double.infinity,
                  height: isCompactHeight ? 38 : 44,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFDC2626),
                      backgroundColor: const Color(0xFFFEF2F2),
                      side: const BorderSide(color: Color(0xFFFCA5A5), width: 1.2),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      elevation: 0,
                    ),
                    icon: const Icon(Icons.cancel_outlined, size: 18, color: Color(0xFFDC2626)),
                    label: const Text(
                      'CANCEL BILL (ADMIN)',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: 0.3),
                    ),
                    onPressed: () async {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          title: Row(
                            children: [
                              const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 24),
                              const SizedBox(width: 8),
                              Expanded(child: Text('Cancel Bill #${bill.displayBillNumber}?')),
                            ],
                          ),
                          content: Text(
                            'Are you sure you want to cancel this bill for ${Formatters.currency(bill.totalAmount)}?\n\n'
                            '• This action is exclusive to administrators.\n'
                            '• The bill amount will be voided and excluded from Daily Sales totals.\n'
                            '• This action cannot be undone.',
                            style: const TextStyle(fontSize: 13, height: 1.4),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Keep Bill', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFDC2626),
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                elevation: 0,
                              ),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Yes, Cancel Bill', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                      );

                      if (confirm == true && context.mounted && pos != null) {
                        final nav = Navigator.of(context);
                        final messenger = ScaffoldMessenger.of(context);
                        final ok = await pos.adminCancelBill(bill);
                        if (context.mounted) {
                          nav.pop();
                          messenger.clearSnackBars();
                          messenger.showSnackBar(
                            SnackBar(
                              behavior: SnackBarBehavior.floating,
                              dismissDirection: DismissDirection.horizontal,
                              showCloseIcon: true,
                              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              content: Text(
                                ok
                                    ? '✓ Bill #${bill.displayBillNumber} has been cancelled by Admin.'
                                    : '✗ Failed to cancel bill: ${pos.errorMessage ?? "Unknown error"}',
                              ),
                              backgroundColor: ok ? AppTheme.cashGreen : const Color(0xFFDC2626),
                              duration: const Duration(milliseconds: 2500),
                            ),
                          );
                        }
                      }
                    },
                  ),
                ),
                SizedBox(height: isCompactHeight ? 6 : 10),
              ],

              // Bottom Action Buttons: [ 🖨 Print Bill ], [ 💬 WhatsApp Bill ] and [ Close ]
              Consumer<WhatsAppSettingsService>(
                builder: (context, wsService, _) {
                  final isWhatsAppBillingActive = wsService.isBillingEnabled;
                  return Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: isCompactHeight ? 40 : 46,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.textPrimary,
                              backgroundColor: Colors.white,
                              side: const BorderSide(color: AppTheme.surfaceBorder, width: 1.1),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              elevation: 0,
                            ),
                            icon: const Icon(Icons.print_outlined, size: 18),
                            label: const Text(
                              'Print Bill',
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold),
                            ),
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              final res = await ReceiptPrinter.printBill(bill);
                              messenger.clearSnackBars();
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(res.message),
                                  backgroundColor: res.success ? AppTheme.cashGreen : Colors.orange.shade800,
                                  duration: const Duration(milliseconds: 2000),
                                  showCloseIcon: true,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      if (isWhatsAppBillingActive) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: isCompactHeight ? 40 : 46,
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF065F46),
                                backgroundColor: const Color(0xFFECFDF5),
                                side: const BorderSide(color: Color(0xFFA7F3D0), width: 1.1),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                elevation: 0,
                              ),
                              icon: _isSendingWhatsApp
                                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF059669)))
                                  : const Icon(Icons.chat_bubble_outline_rounded, size: 17, color: Color(0xFF059669)),
                              label: Text(
                                _isSendingWhatsApp ? 'Sending...' : 'WhatsApp Bill',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                              ),
                              onPressed: _isSendingWhatsApp ? null : () => _handleSendWhatsAppBill(context, bill),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: isCompactHeight ? 40 : 46,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              elevation: 0,
                            ),
                            onPressed: () => Navigator.pop(context),
                            child: const Text(
                              'Close',
                              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
