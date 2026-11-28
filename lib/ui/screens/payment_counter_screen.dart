import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/receipt_printer.dart';
import '../../core/services/local_storage_service.dart';
import '../../data/models/bill.dart';
import '../../providers/auth_provider.dart';
import '../../providers/pos_provider.dart';
import '../widgets/bill_receipt_dialog.dart';
import '../widgets/payment_dialog.dart';

class PaymentCounterScreen extends StatefulWidget {
  final VoidCallback? onSwitchToPos;

  const PaymentCounterScreen({super.key, this.onSwitchToPos});

  @override
  State<PaymentCounterScreen> createState() => _PaymentCounterScreenState();
}

class _PaymentCounterScreenState extends State<PaymentCounterScreen> {
  String _searchQuery = '';
  String _selectedFilter = 'UNPAID'; // 'UNPAID' or 'PAID'
  final Set<String> _printingBillIds = {};

  @override
  Widget build(BuildContext context) {
    final pos = context.watch<PosProvider>();
    final auth = context.watch<AuthProvider>();

    // If staff does not have permission to settle bills, restrict default to PAID today
    if (!auth.canSettleBills && _selectedFilter == 'UNPAID') {
      _selectedFilter = 'PAID';
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 768;

        return Scaffold(
          backgroundColor: const Color(0xFFF1F5F9), // Slate-100 canvas for high card contrast
          body: Padding(
            padding: EdgeInsets.all(isMobile ? 12 : 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Top Header & Search Bar
                _buildTopBar(context, pos, auth, isMobile),
                const SizedBox(height: 12),

                // 2. Filter Pills: UNPAID, PAID TODAY
                _buildFilterPills(pos, auth),
                const SizedBox(height: 14),

                // 3. Bills List
                Expanded(
                  child: _buildBillsList(context, pos, auth, isMobile),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopBar(BuildContext context, PosProvider pos, AuthProvider auth, bool isMobile) {
    final canSettle = auth.canSettleBills;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Payment Counter',
                      style: TextStyle(
                        fontSize: isMobile ? 20 : 24,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    if (!canSettle) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFBFDBFE), width: 0.8),
                        ),
                        child: const Text(
                          'Reprint Only',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF1D4ED8)),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  canSettle
                      ? 'Print bill & collect payment • Cash, GPay & Split'
                      : 'Search & reprint previous bills • View-only mode',
                  style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
              ],
            ),
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 22, color: AppTheme.textPrimary),
              tooltip: 'Refresh Bills',
              onPressed: () {
                pos.loadRecentBills();
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        // Search Bar
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppTheme.cardBorder),
            boxShadow: AppTheme.shadowSoft,
          ),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'Search bill #, table, customer phone or name...',
              hintStyle: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
              prefixIcon: const Icon(Icons.search_rounded, size: 20, color: AppTheme.primary),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18, color: AppTheme.textMuted),
                      onPressed: () => setState(() => _searchQuery = ''),
                    )
                  : null,
              filled: true,
              fillColor: Colors.transparent,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            onChanged: (val) => setState(() => _searchQuery = val.trim().toLowerCase()),
          ),
        ),
      ],
    );
  }

  Widget _buildFilterPills(PosProvider pos, AuthProvider auth) {
    final allCount = pos.getTodayBillsForUser(
      userId: auth.currentUser?.id,
      terminalPrefix: auth.terminalPrefix,
      isAdmin: auth.isAdmin,
    ).length;
    final unpaidCount = pos.getUnpaidBillsForUser(
      userId: auth.currentUser?.id,
      terminalPrefix: auth.terminalPrefix,
      isAdmin: auth.isAdmin,
    ).length;
    final paidCount = pos.getPaidBillsForUser(
      userId: auth.currentUser?.id,
      terminalPrefix: auth.terminalPrefix,
      isAdmin: auth.isAdmin,
    ).length;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          if (auth.canSettleBills) ...[
            _buildFilterChip('UNPAID', 'Unpaid ($unpaidCount)', isAlert: unpaidCount > 0),
            const SizedBox(width: 8),
          ],
          _buildFilterChip('PAID', 'Paid Today ($paidCount)'),
          const SizedBox(width: 8),
          _buildFilterChip('ALL', 'All Bills ($allCount)'),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String key, String label, {bool isAlert = false}) {
    final isSelected = _selectedFilter == key;

    return InkWell(
      onTap: () => setState(() => _selectedFilter = key),
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? const Color(0xFF0F172A) : Colors.transparent,
            width: 1,
          ),
          boxShadow: isSelected
              ? const [
                  BoxShadow(
                    color: Color(0x180F172A),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isAlert && !isSelected) ...[
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(right: 6),
                decoration: const BoxDecoration(
                  color: Color(0xFFE11D48),
                  shape: BoxShape.circle,
                ),
              ),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                color: isSelected ? Colors.white : const Color(0xFF475569),
                letterSpacing: 0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBillsList(BuildContext context, PosProvider pos, AuthProvider auth, bool isMobile) {
    List<Bill> bills;
    if (_selectedFilter == 'PAID') {
      bills = pos.getPaidBillsForUser(
        userId: auth.currentUser?.id,
        terminalPrefix: auth.terminalPrefix,
        isAdmin: auth.isAdmin,
      );
    } else if (_selectedFilter == 'ALL') {
      bills = pos.getTodayBillsForUser(
        userId: auth.currentUser?.id,
        terminalPrefix: auth.terminalPrefix,
        isAdmin: auth.isAdmin,
      );
    } else {
      bills = pos.getUnpaidBillsForUser(
        userId: auth.currentUser?.id,
        terminalPrefix: auth.terminalPrefix,
        isAdmin: auth.isAdmin,
      );
    }

    if (_searchQuery.isNotEmpty) {
      bills = bills.where((b) {
        final bNum = b.billNumber.toLowerCase();
        final dispNum = b.displayBillNumber.toLowerCase();
        final oNum = (b.orderNumber ?? '').toLowerCase();
        final table = (b.tableDisplay ?? '').toLowerCase();
        final cName = (b.customerName ?? '').toLowerCase();
        final cPhone = (b.customerPhone ?? '').toLowerCase();
        final itemMatch = b.items.any((i) => i.productName.toLowerCase().contains(_searchQuery));

        return bNum.contains(_searchQuery) ||
            dispNum.contains(_searchQuery) ||
            oNum.contains(_searchQuery) ||
            table.contains(_searchQuery) ||
            cName.contains(_searchQuery) ||
            cPhone.contains(_searchQuery) ||
            itemMatch;
      }).toList();
    }

    return RefreshIndicator(
      onRefresh: () async {
        await pos.loadRecentBills();
      },
      color: AppTheme.primary,
      child: bills.isEmpty
          ? LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _selectedFilter == 'PAID' ? Icons.receipt_long_outlined : Icons.check_circle_outline_rounded,
                          size: 48,
                          color: AppTheme.textMuted,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _searchQuery.isNotEmpty
                              ? 'No bills matching your search.'
                              : (_selectedFilter == 'PAID'
                                  ? 'No bills paid today yet.'
                                  : 'No unpaid bills! All payments are clear.'),
                          style: const TextStyle(fontSize: 14, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          : ListView.separated(
              physics: const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.only(top: 4, bottom: 40),
              itemCount: bills.length,
              separatorBuilder: (context, index) => const SizedBox(height: 16),
              itemBuilder: (context, index) {
                final bill = bills[index];
                return _buildBillCard(context, pos, auth, bill, isMobile);
              },
            ),
    );
  }

  Widget _buildBillCard(BuildContext context, PosProvider pos, AuthProvider auth, Bill bill, bool isMobile) {
    final isPrinting = _printingBillIds.contains(bill.id);

    final List<String> itemDescriptions = [];
    if (bill.items.isNotEmpty) {
      for (final item in bill.items) {
        itemDescriptions.add('${item.productName} × ${item.quantity}');
      }
    } else if (bill.orderId.isNotEmpty) {
      final matchedOrd = pos.activeOrders.where((o) => o.id == bill.orderId).firstOrNull ??
          LocalStorageService().getOrders().where((o) => o.id == bill.orderId).firstOrNull;
      if (matchedOrd != null && matchedOrd.items.isNotEmpty) {
        for (final item in matchedOrd.items) {
          itemDescriptions.add('${item.productName} × ${item.quantity}');
        }
      }
    }

    Color statusBg = Colors.orange.shade50;
    Color statusText = Colors.orange.shade900;
    String statusLabel = 'UNPAID';

    if (bill.isPaid) {
      statusBg = Colors.green.shade50;
      statusText = Colors.green.shade800;
      statusLabel = 'PAID • ${bill.paymentMethod}';
    } else if (bill.isPartiallyPaid) {
      statusBg = Colors.amber.shade50;
      statusText = Colors.amber.shade900;
      statusLabel = 'PARTIALLY PAID';
    } else if (bill.isCancelled) {
      statusBg = Colors.grey.shade100;
      statusText = Colors.grey.shade800;
      statusLabel = 'CANCELLED';
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: bill.isPaid ? const Color(0xFFA7F3D0) : const Color(0xFFCBD5E1),
          width: 1.4,
        ),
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
          // Header Bar (Visually sets this bill apart as its own distinct ticket)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: bill.isPaid ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
              border: const Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1.2)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Text(
                      'Bill #${bill.displayBillNumber}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (bill.hasDifferentOrderNumber) ...[
                      const SizedBox(width: 8),
                      Text(
                        '(Order #${bill.displayOrderNumber})',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                      ),
                    ],
                    if (bill.currentVersion > 1) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.amber.shade300, width: 0.8),
                        ),
                        child: Text(
                          'Rev ${bill.currentVersion}',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () {
                        showDialog(
                          context: context,
                          builder: (_) => BillReceiptDialog(bill: bill),
                        );
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(4.0),
                        child: Icon(Icons.receipt_long_rounded, size: 16, color: Colors.blueGrey.shade400),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: statusBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: bill.isPaid ? const Color(0xFF86EFAC) : Colors.orange.shade200,
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: statusText,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Bill Body
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [

          // Row 2: Table (if Dine In), Order Type, Created Time
          Row(
            children: [
              if (bill.tableDisplay != null && bill.tableDisplay!.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryLight,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.table_restaurant_rounded, size: 13, color: AppTheme.primary),
                      const SizedBox(width: 4),
                      Text(
                        bill.tableDisplay!,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.primary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Text(
                bill.orderType ?? 'Dine In',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
              ),
              if (bill.isParcel && bill.parcelCharge > 0) ...[
                const SizedBox(width: 8),
                Text(
                  '+ ₹${bill.parcelCharge.toStringAsFixed(0)} Pack',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.orderParcel),
                ),
              ],
              const Spacer(),
              Text(
                Formatters.formatTime(bill.printedAt ?? bill.createdAt),
                style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
              ),
            ],
          ),

          if (bill.customerName != null || bill.customerPhone != null) ...[
            const SizedBox(height: 5),
            Row(
              children: [
                const Icon(Icons.person_outline_rounded, size: 13, color: AppTheme.textMuted),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${bill.customerName ?? ''} ${bill.customerPhone != null ? '(${bill.customerPhone})' : ''}'.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                  ),
                ),
              ],
            ),
          ],

          if (bill.deliveryAddress != null && bill.deliveryAddress!.trim().isNotEmpty) ...[
            const SizedBox(height: 3),
            Row(
              children: [
                const Icon(Icons.location_on_outlined, size: 13, color: AppTheme.primary),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    bill.deliveryAddress!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: AppTheme.textSecondary),
                  ),
                ),
              ],
            ),
          ],

          // Items Summary Description
          if (itemDescriptions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: itemDescriptions.map((desc) {
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xFFCBD5E1), width: 0.8),
                    ),
                    child: Text(
                      desc,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],

          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1),
          ),

          // Row 3: Financial Details & Action Controls
          if (isMobile) ...[
            // Mobile layout
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TOTAL: ${Formatters.currency(bill.totalAmount)}',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: AppTheme.textPrimary),
                    ),
                    if (!bill.isPaid && bill.remainingAmount > 0)
                      Text(
                        'Due: ${Formatters.currency(bill.remainingAmount)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primary),
                      ),
                  ],
                ),
                // Print bill button
                _buildPrintBillButton(context, bill, isPrinting),
              ],
            ),
            if (!bill.isPaid && !bill.isCancelled && auth.canSettleBills) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _buildPayButton(
                      label: 'Cash',
                      icon: Icons.payments_rounded,
                      color: const Color(0xFF15803D),
                      bgColor: const Color(0xFFF0FDF4),
                      borderColor: const Color(0xFF86EFAC),
                      onPressed: () => _quickPay(context, pos, bill, 'CASH'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildPayButton(
                      label: 'GPay',
                      icon: Icons.account_balance_wallet_rounded,
                      color: const Color(0xFF0369A1),
                      bgColor: const Color(0xFFF0F9FF),
                      borderColor: const Color(0xFF7DD3FC),
                      onPressed: () => _quickPay(context, pos, bill, 'GPAY'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0F172A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        elevation: 0,
                      ),
                      child: const Text('Split', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (_) => PaymentDialog(bill: bill, posProvider: pos, isSplitOnly: true),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ] else ...[
            // Desktop / Tablet layout
            Row(
              children: [
                // Financial Info
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'TOTAL: ${Formatters.currency(bill.totalAmount)}',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AppTheme.textPrimary),
                    ),
                    if (!bill.isPaid && bill.remainingAmount > 0)
                      Text(
                        'Due: ${Formatters.currency(bill.remainingAmount)}',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.primary),
                      ),
                  ],
                ),
                const Spacer(),

                // Prominent PRINT BILL Button (Print before payment)
                _buildPrintBillButton(context, bill, isPrinting),
                const SizedBox(width: 12),

                // Payment Options (for Unpaid bills)
                if (!bill.isPaid && !bill.isCancelled && auth.canSettleBills) ...[
                  _buildPayButton(
                    label: 'Cash',
                    icon: Icons.payments_rounded,
                    color: const Color(0xFF15803D),
                    bgColor: const Color(0xFFF0FDF4),
                    borderColor: const Color(0xFF86EFAC),
                    onPressed: () => _quickPay(context, pos, bill, 'CASH'),
                  ),
                  const SizedBox(width: 8),
                  _buildPayButton(
                    label: 'GPay',
                    icon: Icons.account_balance_wallet_rounded,
                    color: const Color(0xFF0369A1),
                    bgColor: const Color(0xFFF0F9FF),
                    borderColor: const Color(0xFF7DD3FC),
                    onPressed: () => _quickPay(context, pos, bill, 'GPAY'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      elevation: 0,
                    ),
                    child: const Text('Split / Custom', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (_) => PaymentDialog(bill: bill, posProvider: pos, isSplitOnly: true),
                      );
                    },
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    ),
  ],
),
);
  }

  Widget _buildPrintBillButton(BuildContext context, Bill bill, bool isPrinting) {
    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        elevation: 0,
      ),
      icon: isPrinting
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            )
          : const Icon(Icons.print_rounded, size: 16),
      label: Text(
        isPrinting ? 'PRINTING...' : 'PRINT BILL',
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.3),
      ),
      onPressed: isPrinting ? null : () => _printBillReceipt(context, bill),
    );
  }

  Widget _buildPayButton({
    required String label,
    required IconData icon,
    required Color color,
    required Color bgColor,
    required Color borderColor,
    required VoidCallback onPressed,
  }) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        side: BorderSide(color: borderColor, width: 1.2),
        backgroundColor: bgColor,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(icon, size: 15),
      label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
      onPressed: onPressed,
    );
  }

  Future<void> _printBillReceipt(BuildContext context, Bill bill) async {
    setState(() => _printingBillIds.add(bill.id));
    try {
      final res = await ReceiptPrinter.printBill(bill);
      if (context.mounted) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.clearSnackBars();
        messenger.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            dismissDirection: DismissDirection.horizontal,
            showCloseIcon: true,
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            content: Text(res.message),
            backgroundColor: res.success ? Colors.green.shade800 : Colors.redAccent,
            duration: const Duration(milliseconds: 2000),
            action: SnackBarAction(
              label: 'PREVIEW',
              textColor: Colors.white,
              onPressed: () {
                messenger.hideCurrentSnackBar();
                showDialog(
                  context: context,
                  builder: (_) => BillReceiptDialog(bill: bill),
                );
              },
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _printingBillIds.remove(bill.id));
      }
    }
  }

  Future<void> _quickPay(BuildContext context, PosProvider pos, Bill bill, String method) async {
    final auth = context.read<AuthProvider>();
    if (!auth.canSettleBills) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Access restricted: You do not have permission to settle bills.')),
        );
      }
      return;
    }

    final amount = bill.remainingAmount;
    final ok = await pos.recordPayment(
      billId: bill.id,
      payments: [
        {
          'method': method,
          'amount': amount,
        }
      ],
    );

    if (context.mounted && ok) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          dismissDirection: DismissDirection.horizontal,
          showCloseIcon: true,
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          duration: const Duration(milliseconds: 2000),
          content: Row(
            children: [
              Icon(
                method == 'CASH' ? Icons.payments_rounded : Icons.account_balance_wallet_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Bill #${bill.displayBillNumber} paid ₹${amount.toStringAsFixed(0)} via $method'),
              ),
            ],
          ),
          backgroundColor: Colors.green.shade800,
          action: SnackBarAction(
            label: 'PRINT',
            textColor: Colors.white,
            onPressed: () {
              messenger.hideCurrentSnackBar();
              ReceiptPrinter.printBill(bill);
            },
          ),
        ),
      );
    }
  }
}
