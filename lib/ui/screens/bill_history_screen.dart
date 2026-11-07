import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/shop_registry.dart';
import '../../data/models/bill.dart';
import '../../providers/pos_provider.dart';
import '../widgets/bill_receipt_dialog.dart';
import 'printer_settings_screen.dart';

class BillHistoryScreen extends StatefulWidget {
  const BillHistoryScreen({super.key});

  @override
  State<BillHistoryScreen> createState() => _BillHistoryScreenState();
}

class _BillHistoryScreenState extends State<BillHistoryScreen> {
  DateTime _selectedDate = PosProvider.computeBusinessDayCutoff();
  List<Bill>? _historicalBills;
  Map<String, dynamic>? _historicalSummary;
  bool _isLoadingHistory = false;
  // 0 = Shop Daily Sales (Counter/Dine-in/Parcel), 1 = Delivery Boy Sales
  int _selectedSalesTab = 0;
  // Shop Filter: 'ALL', 'Thejaj', 'Fruvia', 'Chai Latte', 'Smoocho'
  String _selectedShopFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<PosProvider>().loadRecentBills();
      }
    });
  }

  bool get _isToday {
    final todayCutoff = PosProvider.computeBusinessDayCutoff();
    return _selectedDate.year == todayCutoff.year &&
        _selectedDate.month == todayCutoff.month &&
        _selectedDate.day == todayCutoff.day;
  }

  bool _isDeliveryBill(Bill b) {
    if (b.orderType?.toUpperCase() == 'DELIVERY') return true;
    if (b.deliveryAddress != null && b.deliveryAddress!.trim().isNotEmpty) return true;
    if (b.deliveryNotes != null && b.deliveryNotes!.toUpperCase().contains('DELIVERY')) return true;
    return false;
  }

  Future<void> _changeDate(DateTime newDate) async {
    setState(() {
      _selectedDate = newDate;
      if (_isToday) {
        _historicalSummary = null;
      }
    });
    if (_isToday) {
      await context.read<PosProvider>().loadRecentBills();
    } else {
      setState(() => _isLoadingHistory = true);
      final pos = context.read<PosProvider>();
      final summaryFuture = pos.fetchDailySummary(newDate);
      final billsFuture = pos.fetchBillsForDate(newDate);
      final results = await Future.wait([summaryFuture, billsFuture]);
      if (mounted) {
        setState(() {
          _historicalSummary = results[0] as Map<String, dynamic>?;
          _historicalBills = results[1] as List<Bill>?;
          _isLoadingHistory = false;
        });
      }
    }
  }

  Future<void> _refreshCurrentData() async {
    if (_isToday) {
      _historicalSummary = null;
      await context.read<PosProvider>().loadRecentBills();
    } else {
      setState(() => _isLoadingHistory = true);
      final pos = context.read<PosProvider>();
      final summaryFuture = pos.fetchDailySummary(_selectedDate);
      final billsFuture = pos.fetchBillsForDate(_selectedDate);
      final results = await Future.wait([summaryFuture, billsFuture]);
      if (mounted) {
        setState(() {
          _historicalSummary = results[0] as Map<String, dynamic>?;
          _historicalBills = results[1] as List<Bill>?;
          _isLoadingHistory = false;
        });
      }
    }
  }

  int? _extractBillSequence(String billNum) {
    final parts = billNum.split('-');
    if (parts.length >= 2) {
      return int.tryParse(parts[1]);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final pos = context.watch<PosProvider>();
    final allBills = _isToday ? pos.cloudBills : (_historicalBills ?? []);

    // Filter by tab: 0 = Shop Sales, 1 = Delivery Boy Sales (used strictly for KPI calculation)
    final tabBills = allBills.where((b) {
      final isDel = _isDeliveryBill(b);
      return _selectedSalesTab == 0 ? !isDel : isDel;
    }).toList();

    // All registered bills for the day are shown together in the bills section below:
    final sortedBillsList = List<Bill>.from(allBills);
    sortedBillsList.sort((a, b) {
      final aSeq = _extractBillSequence(a.displayBillNumber);
      final bSeq = _extractBillSequence(b.displayBillNumber);
      if (aSeq != null && bSeq != null && aSeq != bSeq) {
        return bSeq.compareTo(aSeq);
      }
      final aTime = a.printedAt ?? a.createdAt;
      final bTime = b.printedAt ?? b.createdAt;
      return bTime.compareTo(aTime);
    });

    // Filter non-cancelled bills for sales calculation
    final activeBills = tabBills.where((b) => !b.isCancelled).toList();

    double totalRevenue = 0.0;
    double totalPaid = 0.0;
    double totalDue = 0.0;
    double totalCash = 0.0;
    double totalOnline = 0.0;

    // Multi-Shop Sales Breakdown for the day
    final Map<String, double> shopSalesMap = {
      'Thejaj': 0.0,
      'Fruvia': 0.0,
      'Chai Latte': 0.0,
      'Smoocho': 0.0,
    };
    final Map<String, int> shopItemCountMap = {
      'Thejaj': 0,
      'Fruvia': 0,
      'Chai Latte': 0,
      'Smoocho': 0,
    };
    final Map<String, int> shopBillCountMap = {
      'Thejaj': 0,
      'Fruvia': 0,
      'Chai Latte': 0,
      'Smoocho': 0,
    };

    for (final bill in activeBills) {
      totalRevenue += bill.totalAmount;
      totalPaid += bill.paidAmount;
      if (bill.isUnpaid || bill.isPartiallyPaid) {
        totalDue += (bill.totalAmount - bill.paidAmount);
      }

      // Shop item breakdowns (proportional discount deduction)
      final Set<String> shopsInThisBill = {};
      final bSubtotal = bill.subtotal > 0
          ? bill.subtotal
          : bill.items.fold(0.0, (sum, it) => sum + it.subtotal);
      final bDiscount = bill.discount;

      for (final item in bill.items) {
        final sName = ShopRegistry.resolve(item.shopId, item.shopName);
        double netSubtotal = item.subtotal;
        if (bDiscount > 0 && bSubtotal > 0) {
          final itemDiscount = (item.subtotal / bSubtotal) * bDiscount;
          netSubtotal = (item.subtotal - itemDiscount).clamp(0.0, double.infinity);
        }
        shopSalesMap[sName] = (shopSalesMap[sName] ?? 0.0) + netSubtotal;
        shopItemCountMap[sName] = (shopItemCountMap[sName] ?? 0) + item.quantity;
        shopsInThisBill.add(sName);
      }
      for (final s in shopsInThisBill) {
        shopBillCountMap[s] = (shopBillCountMap[s] ?? 0) + 1;
      }

      // Track payment methods
      if (bill.isPaid || bill.paidAmount > 0) {
        if (bill.cashAmount > 0 || bill.upiAmount > 0) {
          totalCash += bill.cashAmount;
          totalOnline += bill.upiAmount;
        } else if (bill.payments.isNotEmpty) {
          for (final p in bill.payments) {
            final method = p.paymentMethod.toUpperCase();
            if (method == 'CASH') {
              totalCash += p.amount;
            } else if (method == 'GPAY' || method == 'UPI' || method == 'CARD') {
              totalOnline += p.amount;
            } else {
              totalCash += p.amount;
            }
          }
        } else {
          // Fallback if neither columns nor payments table records exist
          final m = bill.paymentMethod.toUpperCase();
          if (m == 'GPAY' || m == 'UPI' || m == 'CARD') {
            totalOnline += bill.paidAmount;
          } else if (m == 'SPLIT') {
            final c = bill.splitCashAmount;
            final g = bill.splitGPayAmount;
            if (c > 0 || g > 0) {
              totalCash += c;
              totalOnline += g;
            } else {
              totalCash += bill.paidAmount;
            }
          } else {
            totalCash += bill.paidAmount;
          }
        }
      }
    }

    // For past dates, adopt pre-aggregated Supabase views for guaranteed speed and precision
    final ds = _historicalSummary?['daily_sales'] as Map<String, dynamic>?;
    final dss = _historicalSummary?['daily_shop_sales'] as List<dynamic>?;
    if (!_isToday && ds != null && _selectedSalesTab == 0) {
      totalRevenue = (ds['total_revenue'] as num?)?.toDouble() ?? totalRevenue;
      totalPaid = (ds['total_collected'] as num?)?.toDouble() ?? totalPaid;
      totalCash = (ds['cash_amount'] as num?)?.toDouble() ?? totalCash;
      totalOnline = (ds['upi_amount'] as num?)?.toDouble() ?? totalOnline;
      totalDue = (totalRevenue - totalPaid).clamp(0.0, double.infinity);
    }
    if (!_isToday && dss != null && dss.isNotEmpty && _selectedSalesTab == 0) {
      for (final row in dss) {
        final sName = row['shop_name']?.toString() ?? '';
        if (sName.isNotEmpty) {
          shopSalesMap[sName] = (row['total_sales'] as num?)?.toDouble() ?? (shopSalesMap[sName] ?? 0.0);
          shopItemCountMap[sName] = (row['total_items'] as num?)?.toInt() ?? (shopItemCountMap[sName] ?? 0);
          shopBillCountMap[sName] = (row['bill_count'] as num?)?.toInt() ?? (shopBillCountMap[sName] ?? 0);
        }
      }
    }

    // Filter displayed bills list by selected shop
    final filteredBillsList = sortedBillsList.where((b) {
      if (_selectedShopFilter == 'ALL') return true;
      return b.items.any((item) =>
          ShopRegistry.resolve(item.shopId, item.shopName).toLowerCase() ==
          _selectedShopFilter.toLowerCase());
    }).toList();

    // Adjust revenue and bill count when filtering by shop
    final double displayRevenue = _selectedShopFilter == 'ALL'
        ? totalRevenue
        : (shopSalesMap[_selectedShopFilter] ?? 0.0);
    final int displayBillCount = _selectedShopFilter == 'ALL'
        ? tabBills.length
        : (shopBillCountMap[_selectedShopFilter] ?? 0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 700;

        return Scaffold(
          backgroundColor: AppTheme.background,
          body: RefreshIndicator(
            onRefresh: _refreshCurrentData,
            color: AppTheme.primary,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.all(isMobile ? 12 : 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top Header with Actions & Date Navigation
                  _buildHeader(context, pos, isMobile),
                  const SizedBox(height: 10),

                  // Date Picker Toolbar (< Previous Day | Current Date | Next Day > | Today)
                  _buildDateNavigationToolbar(isMobile),
                  const SizedBox(height: 10),

                  // Sales Category Tabs: [ 🏪 Shop Daily Sales ] vs [ 🛵 Delivery Boy Sales ]
                  _buildSalesTabsSelector(allBills),
                  const SizedBox(height: 12),

                  // Multi-Shop Sales Filter & Live Breakdown Selector
                  _buildShopFilterSelector(shopSalesMap, totalRevenue, isMobile),
                  const SizedBox(height: 12),

                  // KPI Overview Cards for Selected Tab & Shop
                  _buildKpiGrid(
                    totalRevenue: displayRevenue,
                    totalPaid: totalPaid,
                    totalDue: totalDue,
                    totalCash: totalCash,
                    totalOnline: totalOnline,
                    billCount: displayBillCount,
                    isMobile: isMobile,
                    shopFilter: _selectedShopFilter,
                    itemCountSold: _selectedShopFilter != 'ALL' ? (shopItemCountMap[_selectedShopFilter] ?? 0) : null,
                  ),
                  const SizedBox(height: 14),

                  // Registered Bills List (Filtered by shop if selected)
                  if (_isLoadingHistory)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: CircularProgressIndicator(color: AppTheme.primary),
                      ),
                    )
                  else
                    _buildBillsListView(context, filteredBillsList, isMobile),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // --------------------------------------------------------------------------
  // Header
  // --------------------------------------------------------------------------
  Widget _buildHeader(BuildContext context, PosProvider pos, bool isMobile) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Daily Sales',
                style: TextStyle(
                  fontSize: isMobile ? 18 : 22,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _isToday
                    ? 'Business Day: ${Formatters.formatDate(_selectedDate)} • Today\'s Registered Bills'
                    : 'Business Day: ${Formatters.formatDate(_selectedDate)} • Historical Record',
                style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
              ),
            ],
          ),
        ),

        // Action: Printer Settings shortcut
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            side: const BorderSide(color: AppTheme.surfaceBorder, width: 0.9),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            backgroundColor: AppTheme.surface,
          ),
          icon: const Icon(Icons.print_rounded, size: 16, color: AppTheme.primary),
          label: Text(
            isMobile ? 'Printer' : 'Printer Settings',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
          ),
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()),
            );
          },
        ),
        const SizedBox(width: 8),

        IconButton(
          icon: const Icon(Icons.refresh_rounded, size: 22, color: AppTheme.textPrimary),
          tooltip: 'Refresh Data',
          onPressed: _refreshCurrentData,
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // Date Navigation Toolbar
  // --------------------------------------------------------------------------
  Widget _buildDateNavigationToolbar(bool isMobile) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
      ),
      child: Row(
        children: [
          // Previous Day button
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded, size: 22),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            tooltip: 'Previous Day',
            onPressed: () {
              _changeDate(_selectedDate.subtract(const Duration(days: 1)));
            },
          ),

          // Date Selector Button
          Expanded(
            child: InkWell(
              onTap: () async {
                final todayCutoff = PosProvider.computeBusinessDayCutoff();
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _selectedDate,
                  firstDate: DateTime(2024, 1, 1),
                  lastDate: todayCutoff,
                  helpText: 'Select Business Sales Date',
                );
                if (picked != null) {
                  _changeDate(picked);
                }
              },
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.calendar_today_rounded, size: 14, color: AppTheme.primary),
                    const SizedBox(width: 6),
                    Text(
                      _isToday
                          ? 'Today (${Formatters.formatDate(_selectedDate)})'
                          : Formatters.formatDate(_selectedDate),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.arrow_drop_down_rounded, size: 18, color: AppTheme.textSecondary),
                  ],
                ),
              ),
            ),
          ),

          // Next Day button
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded, size: 22),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            tooltip: 'Next Day',
            onPressed: _isToday
                ? null
                : () {
                    _changeDate(_selectedDate.add(const Duration(days: 1)));
                  },
          ),

          if (!_isToday) ...[
            const SizedBox(width: 4),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => _changeDate(PosProvider.computeBusinessDayCutoff()),
              child: const Text(
                'Today',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.primary),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Two Tabs: [ Shop Daily Sales ] & [ Delivery Boy Sales ]
  // --------------------------------------------------------------------------
  Widget _buildSalesTabsSelector(List<Bill> allBills) {
    final shopBills = allBills.where((b) => !_isDeliveryBill(b)).toList();
    final deliveryBills = allBills.where((b) => _isDeliveryBill(b)).toList();

    final shopActiveCount = shopBills.where((b) => !b.isCancelled).length;
    final shopCancelledCount = shopBills.where((b) => b.isCancelled).length;

    final deliveryActiveCount = deliveryBills.where((b) => !b.isCancelled).length;
    final deliveryCancelledCount = deliveryBills.where((b) => b.isCancelled).length;

    final shopSubtitle = shopCancelledCount > 0
        ? '$shopActiveCount bills ($shopCancelledCount cancelled)'
        : '$shopActiveCount bills (Counter/Dine-In/Parcel)';

    final deliverySubtitle = deliveryCancelledCount > 0
        ? '$deliveryActiveCount orders ($deliveryCancelledCount cancelled)'
        : '$deliveryActiveCount orders (Delivery App & Driver)';

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 0.8),
      ),
      child: Row(
        children: [
          // Tab 0: Shop Daily Sales
          Expanded(
            child: _buildSalesTabOption(
              title: 'Shop Daily Sales',
              subtitle: shopSubtitle,
              icon: Icons.storefront_rounded,
              isSelected: _selectedSalesTab == 0,
              onTap: () => setState(() => _selectedSalesTab = 0),
            ),
          ),
          const SizedBox(width: 6),

          // Tab 1: Delivery Boy Sales
          Expanded(
            child: _buildSalesTabOption(
              title: 'Delivery Boy Sales',
              subtitle: deliverySubtitle,
              icon: Icons.delivery_dining_rounded,
              isSelected: _selectedSalesTab == 1,
              onTap: () => setState(() => _selectedSalesTab = 1),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSalesTabOption({
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: Colors.black.withAlpha(10),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: isSelected ? AppTheme.primaryLight : const Color(0xFFE2E8F0),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                size: 18,
                color: isSelected ? AppTheme.primary : AppTheme.textSecondary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                      color: isSelected ? AppTheme.primary : AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10,
                      color: isSelected ? AppTheme.primary.withAlpha(200) : AppTheme.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Multi-Shop Sales Filter & Live Breakdown Selector
  // --------------------------------------------------------------------------
  Widget _buildShopFilterSelector(Map<String, double> shopSalesMap, double totalRevenue, bool isMobile) {
    final shops = ['ALL', 'Thejaj', 'Fruvia', 'Chai Latte', 'Smoocho'];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: Row(
        children: shops.map((shop) {
          final isSelected = _selectedShopFilter == shop;
          final isAll = shop == 'ALL';
          final amount = isAll ? totalRevenue : (shopSalesMap[shop] ?? 0.0);
          final colors = isAll
              ? (
                  bg: isSelected ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                  border: isSelected ? const Color(0xFF0F172A) : const Color(0xFFE2E8F0),
                  text: isSelected ? Colors.white : AppTheme.textPrimary,
                )
              : ShopRegistry.getShopColors(shop);

          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              onTap: () => setState(() => _selectedShopFilter = shop),
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: isAll
                      ? (isSelected ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC))
                      : (isSelected ? colors.bg : Colors.white),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected
                        ? (isAll ? const Color(0xFF0F172A) : colors.text)
                        : colors.border.withAlpha(140),
                    width: isSelected ? 1.6 : 0.9,
                  ),
                  boxShadow: isSelected
                      ? [
                          BoxShadow(
                            color: Colors.black.withAlpha(12),
                            blurRadius: 4,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isAll) ...[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: colors.text,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      isAll ? 'All Shops' : shop,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                        color: isAll
                            ? (isSelected ? Colors.white : AppTheme.textPrimary)
                            : (isSelected ? colors.text : AppTheme.textPrimary),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: isAll
                            ? (isSelected ? Colors.white.withAlpha(40) : const Color(0xFFE2E8F0))
                            : colors.border.withAlpha(110),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '₹${amount.toStringAsFixed(0)}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: isAll
                              ? (isSelected ? Colors.white : AppTheme.textPrimary)
                              : colors.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // KPI Metrics Grid: UNPAID UP, CASH COLLECTED DOWN
  // --------------------------------------------------------------------------
  Widget _buildKpiGrid({
    required double totalRevenue,
    required double totalPaid,
    required double totalDue,
    required double totalCash,
    required double totalOnline,
    required int billCount,
    required bool isMobile,
    String shopFilter = 'ALL',
    int? itemCountSold,
  }) {
    final isShop = _selectedSalesTab == 0;
    final isSpecificShop = shopFilter != 'ALL';

    final totalSalesLabel = isSpecificShop
        ? '${shopFilter.toUpperCase()} SALES'
        : (isShop
            ? (_isToday ? 'SHOP TOTAL SALES' : 'SHOP TOTAL SALES')
            : (_isToday ? 'DELIVERY TOTAL SALES' : 'DELIVERY TOTAL SALES'));

    final totalSubtitle = isSpecificShop
        ? '$billCount bills · ${itemCountSold ?? 0} items sold'
        : '$billCount bills registered';

    final unpaidLabel = isShop ? 'SHOP UNPAID / DUE' : 'DELIVERY PENDING DUE';
    final onlineLabel = isShop ? 'GPAY / UPI / CARDS' : 'DELIVERY GPAY / ONLINE';
    final cashLabel = isShop ? 'COUNTER CASH' : 'DELIVERY BOY CASH';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
      ),
      child: Column(
        children: [
          // Row 1: TOTAL SALES (Left) and UNPAID / PENDING DUE (Right)
          Row(
            children: [
              Expanded(
                child: _buildMetricTile(
                  label: totalSalesLabel,
                  value: '₹${totalRevenue.toStringAsFixed(2)}',
                  subtitle: totalSubtitle,
                  valueColor: isSpecificShop
                      ? ShopRegistry.getShopColors(shopFilter).text
                      : AppTheme.textPrimary,
                  icon: isSpecificShop
                      ? Icons.storefront_rounded
                      : (isShop ? Icons.account_balance_wallet_rounded : Icons.delivery_dining_rounded),
                  iconColor: isSpecificShop
                      ? ShopRegistry.getShopColors(shopFilter).text
                      : AppTheme.primary,
                ),
              ),
              Container(width: 1, height: 44, color: AppTheme.surfaceBorder),
              Expanded(
                child: _buildMetricTile(
                  label: unpaidLabel,
                  value: '₹${totalDue.toStringAsFixed(2)}',
                  subtitle: totalDue > 0
                      ? (isShop ? 'Collect at counter' : 'Pending driver collection')
                      : 'All settled',
                  valueColor: totalDue > 0 ? Colors.amber.shade900 : AppTheme.textSecondary,
                  icon: Icons.pending_actions_rounded,
                  iconColor: totalDue > 0 ? Colors.amber.shade800 : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const Divider(height: 16, color: AppTheme.surfaceBorder),

          // Row 2: GPAY / UPI / CARDS (Left) and CASH COLLECTED (Right)
          Row(
            children: [
              Expanded(
                child: _buildMetricTile(
                  label: onlineLabel,
                  value: '₹${totalOnline.toStringAsFixed(2)}',
                  subtitle: 'Online settlements',
                  valueColor: AppTheme.upiBlue,
                  icon: Icons.qr_code_2_rounded,
                  iconColor: AppTheme.upiBlue,
                ),
              ),
              Container(width: 1, height: 44, color: AppTheme.surfaceBorder),
              Expanded(
                child: _buildMetricTile(
                  label: cashLabel,
                  value: '₹${totalCash.toStringAsFixed(2)}',
                  subtitle: isShop ? 'Physical register' : 'Driver cash collected',
                  valueColor: AppTheme.cashGreen,
                  icon: isShop ? Icons.payments_rounded : Icons.account_balance_wallet_outlined,
                  iconColor: AppTheme.cashGreen,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetricTile({
    required String label,
    required String value,
    required String subtitle,
    required Color valueColor,
    required IconData icon,
    required Color iconColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: iconColor.withAlpha(22),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 18, color: iconColor),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: AppTheme.textSecondary),
                ),
                Text(
                  value,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: valueColor),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 9.5, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Bills List View
  // --------------------------------------------------------------------------
  Widget _buildBillsListView(BuildContext context, List<Bill> bills, bool isMobile) {
    final isShop = _selectedSalesTab == 0;

    if (bills.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(color: AppTheme.primaryLight, shape: BoxShape.circle),
                child: Icon(
                  isShop ? Icons.history_toggle_off_rounded : Icons.delivery_dining_rounded,
                  size: 36,
                  color: AppTheme.primary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                isShop
                    ? (_isToday ? 'No shop bills found for today' : 'No shop bills for ${Formatters.formatDate(_selectedDate)}')
                    : (_isToday ? 'No delivery orders found for today' : 'No delivery orders for ${Formatters.formatDate(_selectedDate)}'),
                style: const TextStyle(color: AppTheme.textPrimary, fontSize: 15, fontWeight: FontWeight.w700),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                isShop
                    ? 'Counter and Dine-in bills synced to Supabase will appear here.'
                    : 'Orders assigned to delivery boys synced to Supabase will appear here.',
                style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: bills.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final bill = bills[index];
        return _buildBillCard(context, bill, isMobile);
      },
    );
  }

  Widget _buildBillCard(BuildContext context, Bill bill, bool isMobile) {
    Color statusBg = Colors.orange.shade50;
    Color statusText = Colors.orange.shade900;
    String statusLabel = 'PRINTED · UNPAID';

    if (bill.isPaid) {
      statusBg = Colors.green.shade50;
      statusText = Colors.green.shade800;
      statusLabel = 'PAID · ${bill.paymentMethod}';
    } else if (bill.isPartiallyPaid) {
      statusBg = Colors.amber.shade50;
      statusText = Colors.amber.shade900;
      statusLabel = 'PARTIALLY PAID';
    } else if (bill.isVoidPending) {
      statusBg = Colors.purple.shade50;
      statusText = Colors.purple.shade900;
      statusLabel = 'VOID PENDING';
    } else if (bill.isRefundPending) {
      statusBg = Colors.red.shade50;
      statusText = Colors.red.shade900;
      statusLabel = 'REFUND PENDING';
    } else if (bill.isCancelled) {
      statusBg = Colors.red.shade50;
      statusText = Colors.red.shade800;
      statusLabel = 'CANCELLED';
    } else if (bill.isRefunded) {
      statusBg = Colors.red.shade50;
      statusText = Colors.red.shade800;
      statusLabel = 'REFUNDED';
    }

    final isDelivery = _isDeliveryBill(bill);

    // Calculate shop share of this bill if a specific shop is selected
    double shopShareOfBill = 0.0;
    int shopItemCount = 0;
    if (_selectedShopFilter != 'ALL') {
      for (final it in bill.items) {
        if (ShopRegistry.resolve(it.shopId, it.shopName).toLowerCase() == _selectedShopFilter.toLowerCase()) {
          shopShareOfBill += it.subtotal;
          shopItemCount += it.quantity;
        }
      }
    }

    return Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          showDialog(
            context: context,
            builder: (_) => BillReceiptDialog(
              bill: bill,
              showEditButton: false,
            ),
          );
        },
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 16, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: isDelivery ? AppTheme.primaryLight : AppTheme.surfaceLight,
                  borderRadius: const BorderRadius.all(Radius.circular(10)),
                ),
                child: Icon(
                  isDelivery ? Icons.delivery_dining_rounded : Icons.receipt_rounded,
                  color: AppTheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '#${bill.displayBillNumber}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.textPrimary),
                          ),
                        ),
                        if (isDelivery) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryLight,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'DELIVERY',
                              style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.bold, color: AppTheme.primary),
                            ),
                          ),
                        ],
                        // Only show revision badge if bill was modified (v2, v3, etc.)
                        if (bill.currentVersion > 1) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade50,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: Colors.amber.shade300, width: 0.6),
                            ),
                            child: Text(
                              'Rev ${bill.currentVersion}',
                              style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                            ),
                          ),
                        ],
                        if (bill.tableDisplay != null && bill.tableDisplay != 'N/A' && !isDelivery) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryLight,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              bill.tableDisplay!,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 9.5, color: AppTheme.primary),
                            ),
                          ),
                        ],
                        if (bill.customerPhone != null && bill.customerPhone!.isNotEmpty) ...[
                          const SizedBox(width: 5),
                          Text(
                            '• ${bill.customerPhone}',
                            style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${Formatters.formatTime(bill.printedAt ?? bill.createdAt)} • ${bill.items.length} items',
                      style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                    ),
                    if (isDelivery && bill.deliveryAddress != null && bill.deliveryAddress!.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          const Icon(Icons.location_on_outlined, size: 11, color: AppTheme.textSecondary),
                          const SizedBox(width: 2),
                          Expanded(
                            child: Text(
                              bill.deliveryAddress!.trim(),
                              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10.5),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '₹${bill.totalAmount.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: bill.isCancelled ? Colors.grey.shade500 : AppTheme.textPrimary,
                      decoration: bill.isCancelled ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  if (_selectedShopFilter != 'ALL' && shopShareOfBill > 0) ...[
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: ShopRegistry.getShopColors(_selectedShopFilter).bg,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: ShopRegistry.getShopColors(_selectedShopFilter).border, width: 0.7),
                      ),
                      child: Text(
                        '$_selectedShopFilter: ₹${shopShareOfBill.toStringAsFixed(0)} ($shopItemCount)',
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.bold,
                          color: ShopRegistry.getShopColors(_selectedShopFilter).text,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      statusLabel,
                      style: TextStyle(color: statusText, fontSize: 9, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
