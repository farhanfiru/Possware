import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/services/offline_sync_service.dart';
import '../../core/services/printer_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../providers/pos_provider.dart';
import 'active_orders_screen.dart';
import 'bill_history_screen.dart';
import 'payment_counter_screen.dart';
import 'pos_screen.dart';
import 'printer_settings_screen.dart';
import 'table_management_screen.dart';

class MainLayoutScreen extends StatefulWidget {
  const MainLayoutScreen({super.key});

  @override
  State<MainLayoutScreen> createState() => _MainLayoutScreenState();
}

class _MainLayoutScreenState extends State<MainLayoutScreen> {
  int _currentTabIndex = 0;
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _currentTabIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _triggerTabRefresh(int index) {
    final pos = context.read<PosProvider>();
    switch (index) {
      case 0:
        pos.loadProducts();
        pos.loadShops();
        pos.loadTables();
        break;
      case 1:
        pos.loadTables();
        pos.loadActiveOrders();
        break;
      case 2:
        pos.loadActiveOrders();
        pos.loadTables();
        break;
      case 3:
        pos.loadRecentBills();
        break;
      case 4:
        pos.loadRecentBills();
        break;
    }
  }

  void _switchToTab(int index) {
    if (_currentTabIndex != index) {
      setState(() => _currentTabIndex = index);
      if (_pageController.hasClients) {
        _pageController.animateToPage(
          index,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
        );
      }
    }
    _triggerTabRefresh(index);
  }

  @override
  Widget build(BuildContext context) {
    final pos = context.watch<PosProvider>();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 768;

        return Scaffold(
          resizeToAvoidBottomInset: true,
          backgroundColor: AppTheme.background,
          // Compact top header (separate for mobile vs desktop)
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(isMobile ? 54 : 64),
            child: isMobile
                ? _buildMobileHeader(context, pos)
                : _buildDesktopHeader(context, pos),
          ),
          body: Column(
            children: [
              // Visible Sync Error Banner (Alerts cashier when background sync hits repeated failures)
              ListenableBuilder(
                listenable: OfflineSyncService(),
                builder: (context, _) {
                  final syncService = OfflineSyncService();
                  if (!syncService.hasSyncErrors) return const SizedBox.shrink();
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    color: const Color(0xFFDC2626),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            syncService.lastSyncErrorMessage ?? 'Sync paused: An item failed repeated retries. Please check connection.',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => syncService.drainQueue(),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: Colors.white.withAlpha(45),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('Retry Now', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  );
                },
              ),
              Expanded(
                child: PageView(
                  controller: _pageController,
                  physics: const ClampingScrollPhysics(),
                  onPageChanged: (index) {
                    setState(() => _currentTabIndex = index);
                    _triggerTabRefresh(index);
                  },
                  children: [
                    _KeepAliveWrapper(child: const PosScreen()),
                    _KeepAliveWrapper(child: TableManagementScreen(onSwitchToPos: () => _switchToTab(0))),
                    _KeepAliveWrapper(child: ActiveOrdersScreen(onSwitchToPos: () => _switchToTab(0))),
                    _KeepAliveWrapper(child: PaymentCounterScreen(onSwitchToPos: () => _switchToTab(0))),
                    const _KeepAliveWrapper(child: BillHistoryScreen()),
                  ],
                ),
              ),
            ],
          ),
          // Bottom Navigation Bar only shown on Mobile
          bottomNavigationBar: isMobile ? _buildMobileBottomNav(pos) : null,
        );
      },
    );
  }

  // --------------------------------------------------------------------------
  // Mobile Header - Clean Modern POS Top Bar
  // --------------------------------------------------------------------------
  Widget _buildMobileHeader(BuildContext context, PosProvider pos) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 0.8)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Brand Monogram & Name
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.asset(
                      'assets/images/logo.png',
                      width: 32,
                      height: 32,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: AppTheme.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'CFC',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 11,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CFC Food Court',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      Text(
                        'Multi-Shop Terminal',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              // Status Badges & Quick Action
              Row(
                children: [
                  // Active Order Pill (if any and order is truly active/open)
                  if (pos.currentActiveOrderId != null &&
                      pos.currentActiveOrderNumber != null &&
                      pos.activeOrders.any((o) =>
                          o.id == pos.currentActiveOrderId ||
                          o.orderNumber == pos.currentActiveOrderNumber ||
                          o.displayOrderNumber == pos.currentActiveOrderNumber))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '#${pos.currentActiveOrderNumber}',
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ),

                  // Top Right Printer Status Badge (small, minimal)
                  const _PrinterStatusHeaderBadge(),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Desktop Header
  // --------------------------------------------------------------------------
  Widget _buildDesktopHeader(BuildContext context, PosProvider pos) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(bottom: BorderSide(color: AppTheme.surfaceBorder, width: 0.9)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            // Brand / Logo
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/images/logo.png',
                    width: 38,
                    height: 38,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.primaryBorder, width: 0.8),
                      ),
                      child: const Icon(Icons.receipt_long_rounded, color: AppTheme.primary, size: 20),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'CFC RESTAURANT POS',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    Text(
                      '5 Shops Unified Food Court',
                      style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(width: 28),

            // Center Navigation Tabs
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildDesktopNavTab(0, 'POS Terminal', Icons.point_of_sale_rounded),
                    const SizedBox(width: 6),
                    _buildDesktopNavTab(
                      1,
                      'Tables',
                      Icons.table_restaurant_rounded,
                      badgeCount: pos.tables.where((t) => t.isOccupied || t.isMerged).length,
                    ),
                    const SizedBox(width: 6),
                    _buildDesktopNavTab(
                      2,
                      'Active Orders',
                      Icons.receipt_long_rounded,
                      badgeCount: pos.activeOrders.length,
                    ),
                    const SizedBox(width: 6),
                    _buildDesktopNavTab(
                      3,
                      'Payments',
                      Icons.payment_rounded,
                      badgeCount: pos.unpaidBills.length,
                    ),
                    const SizedBox(width: 6),
                    _buildDesktopNavTab(4, 'Daily Sales', Icons.storefront_rounded),
                  ],
                ),
              ),
            ),

            // Right Status & Clock
            Row(
              children: [
                // Isolated Live Clock (does not rebuild parent)
                const _LiveClockWidget(),

                const SizedBox(width: 14),

                // Top Right Printer Status Badge (small, minimal)
                const _PrinterStatusHeaderBadge(isCompact: true),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopNavTab(int index, String label, IconData icon, {int? badgeCount}) {
    final isSelected = _currentTabIndex == index;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _switchToTab(index),
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7.5),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0F172A) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: isSelected ? Colors.white : AppTheme.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected ? Colors.white : AppTheme.textPrimary,
                  letterSpacing: -0.1,
                ),
              ),
              if (badgeCount != null && badgeCount > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: isSelected ? AppTheme.primary : const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: isSelected ? Colors.white : AppTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Mobile Thumb-Friendly Bottom Navigation Bar (~56px)
  // --------------------------------------------------------------------------
  Widget _buildMobileBottomNav(PosProvider pos) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0x0E000000), width: 0.8)),
        boxShadow: [
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 18,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              _buildBottomNavItem(
                index: 0,
                label: 'POS',
                icon: Icons.point_of_sale_rounded,
              ),
              _buildBottomNavItem(
                index: 1,
                label: 'Tables',
                icon: Icons.table_restaurant_rounded,
                badgeCount: pos.tables.where((t) => t.isOccupied || t.isMerged).length,
              ),
              _buildBottomNavItem(
                index: 2,
                label: 'Orders',
                icon: Icons.receipt_long_rounded,
                badgeCount: pos.activeOrders.length,
              ),
              _buildBottomNavItem(
                index: 3,
                label: 'Payments',
                icon: Icons.payment_rounded,
                badgeCount: pos.unpaidBills.length,
              ),
              _buildBottomNavItem(
                index: 4,
                label: 'Daily Sales',
                icon: Icons.storefront_rounded,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomNavItem({
    required int index,
    required String label,
    required IconData icon,
    int? badgeCount,
  }) {
    final isSelected = _currentTabIndex == index;

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _switchToTab(index),
          splashColor: AppTheme.primaryLight,
          highlightColor: Colors.transparent,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    padding: EdgeInsets.symmetric(
                      horizontal: isSelected ? 12 : 6,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected ? AppTheme.primary.withAlpha(15) : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: AnimatedScale(
                      scale: isSelected ? 1.05 : 1.0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        icon,
                        size: 20,
                        color: isSelected ? AppTheme.primary : const Color(0xFF94A3B8),
                      ),
                    ),
                  ),
                  if (badgeCount != null && badgeCount > 0)
                    Positioned(
                      top: -2,
                      right: isSelected ? 4 : -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: AppTheme.primary,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.primary.withAlpha(60),
                              blurRadius: 3,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                        constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                        alignment: Alignment.center,
                        child: Text(
                          '$badgeCount',
                          style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: Colors.white),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
                  letterSpacing: -0.1,
                  color: isSelected ? AppTheme.primary : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveClockWidget extends StatefulWidget {
  const _LiveClockWidget();

  @override
  State<_LiveClockWidget> createState() => _LiveClockWidgetState();
}

class _LiveClockWidgetState extends State<_LiveClockWidget> {
  late Timer _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          Formatters.formatTime(_now),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textPrimary),
        ),
        Text(
          Formatters.formatDate(_now),
          style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
        ),
      ],
    );
  }
}

class _PrinterStatusHeaderBadge extends StatelessWidget {
  final bool isCompact;

  const _PrinterStatusHeaderBadge({this.isCompact = false});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PrinterService(),
      builder: (context, _) {
        final printerSvc = PrinterService();
        final isConnected = printerSvc.isReadyToPrint;

        return InkWell(
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()),
            );
          },
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
            decoration: BoxDecoration(
              color: isConnected ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isConnected ? const Color(0xFF86EFAC) : const Color(0xFFCBD5E1),
                width: 0.9,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.print_rounded,
                  size: 14,
                  color: isConnected ? const Color(0xFF16A34A) : const Color(0xFF64748B),
                ),
                const SizedBox(width: 4),
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: isConnected ? const Color(0xFF16A34A) : const Color(0xFFEF4444),
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _KeepAliveWrapper extends StatefulWidget {
  final Widget child;
  const _KeepAliveWrapper({required this.child});

  @override
  State<_KeepAliveWrapper> createState() => _KeepAliveWrapperState();
}

class _KeepAliveWrapperState extends State<_KeepAliveWrapper> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
