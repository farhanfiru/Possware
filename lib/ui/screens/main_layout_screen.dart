import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/services/offline_sync_service.dart';
import '../../core/services/restaurant_settings_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/user_profile.dart';
import '../../providers/auth_provider.dart';
import '../../providers/pos_provider.dart';
import 'active_orders_screen.dart';
import 'bill_history_screen.dart';
import 'customers_screen.dart';
import 'login_screen.dart';
import 'menu_management_screen.dart';
import 'payment_counter_screen.dart';
import 'pos_screen.dart';
import 'printer_settings_screen.dart';
import 'promotions_screen.dart';
import 'staff_management_screen.dart';
import 'table_management_screen.dart';
import 'whatsapp_settings_screen.dart';

class PosLayoutTabItem {
  final String sectionKey;
  final String label;
  final String mobileLabel;
  final IconData icon;
  final Widget Function(VoidCallback switchToPos) builder;
  final int Function(PosProvider pos, AuthProvider auth)? badgeGetter;

  const PosLayoutTabItem({
    required this.sectionKey,
    required this.label,
    required this.mobileLabel,
    required this.icon,
    required this.builder,
    this.badgeGetter,
  });
}

class MainLayoutScreen extends StatefulWidget {
  const MainLayoutScreen({super.key});

  @override
  State<MainLayoutScreen> createState() => _MainLayoutScreenState();
}

class _MainLayoutScreenState extends State<MainLayoutScreen> {
  int _currentTabIndex = 0;
  late final PageController _pageController;

  static final List<PosLayoutTabItem> _allLayoutTabs = [
    PosLayoutTabItem(
      sectionKey: UserProfile.sectionPos,
      label: 'POS Terminal',
      mobileLabel: 'POS',
      icon: Icons.point_of_sale_rounded,
      builder: (_) => const PosScreen(),
    ),
    PosLayoutTabItem(
      sectionKey: UserProfile.sectionTables,
      label: 'Tables',
      mobileLabel: 'Tables',
      icon: Icons.table_restaurant_rounded,
      builder: (switchToPos) => TableManagementScreen(onSwitchToPos: switchToPos),
      badgeGetter: (pos, auth) => pos
          .getTablesForUser(assignedFloor: auth.assignedFloor, isAdmin: auth.isAdmin)
          .where((t) => t.isOccupied || t.isMerged)
          .length,
    ),
    PosLayoutTabItem(
      sectionKey: UserProfile.sectionActiveOrders,
      label: 'Active Orders',
      mobileLabel: 'Orders',
      icon: Icons.receipt_long_rounded,
      builder: (switchToPos) => ActiveOrdersScreen(onSwitchToPos: switchToPos),
      badgeGetter: (pos, auth) => pos.getActiveOrdersForUser(
        userId: auth.currentUser?.id,
        terminalPrefix: auth.terminalPrefix,
        isAdmin: auth.isAdmin,
      ).length,
    ),
    PosLayoutTabItem(
      sectionKey: UserProfile.sectionPayments,
      label: 'Payments',
      mobileLabel: 'Payments',
      icon: Icons.payment_rounded,
      builder: (switchToPos) => PaymentCounterScreen(onSwitchToPos: switchToPos),
      badgeGetter: (pos, auth) => pos.getUnpaidBillsForUser(
        userId: auth.currentUser?.id,
        terminalPrefix: auth.terminalPrefix,
        isAdmin: auth.isAdmin,
      ).length,
    ),
    PosLayoutTabItem(
      sectionKey: UserProfile.sectionDailySales,
      label: 'Daily Sales',
      mobileLabel: 'Daily Sales',
      icon: Icons.storefront_rounded,
      builder: (_) => const BillHistoryScreen(),
    ),
    PosLayoutTabItem(
      sectionKey: UserProfile.sectionCustomers,
      label: 'Customers',
      mobileLabel: 'Customers',
      icon: Icons.people_alt_rounded,
      builder: (_) => const CustomersScreen(),
    ),
  ];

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

  void _triggerTabRefreshForSection(String sectionKey) {
    final pos = context.read<PosProvider>();
    switch (sectionKey) {
      case UserProfile.sectionPos:
        pos.loadProducts();
        pos.loadShops();
        pos.loadTables();
        break;
      case UserProfile.sectionTables:
        pos.loadTables();
        pos.loadActiveOrders();
        break;
      case UserProfile.sectionActiveOrders:
        pos.loadActiveOrders();
        pos.loadTables();
        break;
      case UserProfile.sectionPayments:
        pos.loadRecentBills();
        break;
      case UserProfile.sectionDailySales:
        pos.loadRecentBills();
        break;
      case UserProfile.sectionCustomers:
        break;
    }
  }

  void _switchToTab(int index, List<PosLayoutTabItem> visibleTabs) {
    if (visibleTabs.isEmpty) return;
    final targetIndex = index.clamp(0, visibleTabs.length - 1);
    if (_currentTabIndex != targetIndex) {
      setState(() => _currentTabIndex = targetIndex);
      if (_pageController.hasClients) {
        _pageController.jumpToPage(targetIndex);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _triggerTabRefreshForSection(visibleTabs[targetIndex].sectionKey);
      }
    });
  }

  void _switchToPosTab(List<PosLayoutTabItem> visibleTabs) {
    final posIdx = visibleTabs.indexWhere((t) => t.sectionKey == UserProfile.sectionPos);
    if (posIdx != -1) {
      _switchToTab(posIdx, visibleTabs);
    }
  }

  void _confirmLogout(BuildContext context) {
    final nav = Navigator.of(context);
    final auth = context.read<AuthProvider>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.logout_rounded, color: Color(0xFFDC2626), size: 22),
            SizedBox(width: 8),
            Text('Sign Out', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: const Text(
          'Are you sure you want to sign out from this POS terminal?',
          style: TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              context.read<PosProvider>().clearUserSession();
              await auth.signOut();
              if (mounted) {
                nav.pushAndRemoveUntil(
                  PageRouteBuilder(
                    transitionDuration: const Duration(milliseconds: 250),
                    pageBuilder: (_, __, ___) => const LoginScreen(),
                    transitionsBuilder: (_, a, __, c) => FadeTransition(opacity: a, child: c),
                  ),
                  (route) => false,
                );
              }
            },
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }

  void _showRestaurantSettingsDialog(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const _RestaurantSettingsDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pos = context.watch<PosProvider>();
    final auth = context.watch<AuthProvider>();
    final profile = auth.profile;

    pos.setAuthUserContext(
      userId: auth.currentUser?.id,
      terminalPrefix: auth.terminalPrefix,
      assignedFloor: auth.assignedFloor,
      isAdmin: auth.isAdmin,
      canSettleBills: auth.canSettleBills,
    );

    final List<PosLayoutTabItem> visibleTabs = _allLayoutTabs.where((tab) {
      if (profile == null) return true;
      return profile.canAccess(tab.sectionKey);
    }).toList();

    final safeTabs = visibleTabs.isNotEmpty ? visibleTabs : [_allLayoutTabs.first];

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
                ? _buildMobileHeader(context, pos, auth)
                : _buildDesktopHeader(context, pos, auth, safeTabs),
          ),
          body: Column(
            children: [
              // Visible Sync Error Banner (Alerts cashier when background sync hits repeated failures)
              ListenableBuilder(
                listenable: OfflineSyncService(),
                builder: (context, _) {
                  final syncService = OfflineSyncService();
                  if (!syncService.hasSyncErrors &&
                      !(syncService.pendingCount > 0 && !syncService.isOnline)) {
                    return const SizedBox.shrink();
                  }
                  if (!syncService.hasSyncErrors) {
                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      color: const Color(0xFFD97706),
                      child: Row(
                        children: [
                          const Icon(Icons.cloud_off_rounded, color: Colors.white, size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Offline mode: ${syncService.pendingCount} pending order/bill sync(s) saved locally.',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(
                            onPressed: () => syncService.drainQueue(),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              backgroundColor: Colors.white.withAlpha(45),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('Sync Now', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    );
                  }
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
                        const SizedBox(width: 4),
                        GestureDetector(
                          onTap: () => syncService.clearSyncError(),
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(Icons.close_rounded, color: Colors.white, size: 18),
                          ),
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
                    if (_currentTabIndex != index) {
                      setState(() => _currentTabIndex = index);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) {
                          _triggerTabRefreshForSection(safeTabs[index].sectionKey);
                        }
                      });
                    }
                  },
                  children: safeTabs.map((tab) {
                    return _KeepAliveWrapper(
                      child: tab.builder(() => _switchToPosTab(safeTabs)),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
          // Bottom Navigation Bar only shown on Mobile
          bottomNavigationBar: isMobile ? _buildMobileBottomNav(pos, auth, safeTabs) : null,
        );
      },
    );
  }

  // --------------------------------------------------------------------------
  // Mobile Header - Clean Modern POS Top Bar
  // --------------------------------------------------------------------------
  Widget _buildMobileHeader(BuildContext context, PosProvider pos, AuthProvider auth) {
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

                  const SizedBox(width: 8),

                  // User Avatar Popup Menu
                  PopupMenuButton<String>(
                    tooltip: 'User Menu',
                    padding: EdgeInsets.zero,
                    icon: CircleAvatar(
                      radius: 14,
                      backgroundColor: auth.isAdmin ? const Color(0xFF0F172A) : AppTheme.primary,
                      child: Icon(
                        auth.isAdmin ? Icons.shield_rounded : Icons.person_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                    onSelected: (val) {
                      if (val == 'restaurant_settings') {
                        _showRestaurantSettingsDialog(context);
                      } else if (val == 'staff') {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const StaffManagementScreen()),
                        );
                      } else if (val == 'menu_management') {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const MenuManagementScreen()),
                        );
                      } else if (val == 'promotions') {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const PromotionsScreen()),
                        );
                      } else if (val == 'whatsapp_settings') {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const WhatsAppSettingsScreen()),
                        );
                      } else if (val == 'printers') {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()),
                        );
                      } else if (val == 'logout') {
                        _confirmLogout(context);
                      }
                    },
                    itemBuilder: (ctx) => [
                      PopupMenuItem(
                        enabled: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              auth.profile?.fullName ?? 'User',
                              style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.black, fontSize: 13),
                            ),
                            Text(
                              auth.isAdmin ? 'Role: Administrator' : 'Role: Staff',
                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                      if (auth.isAdmin) ...[
                        const PopupMenuItem(
                          value: 'restaurant_settings',
                          child: Row(
                            children: [
                              Icon(Icons.storefront_outlined, size: 18),
                              SizedBox(width: 8),
                              Text('Store & Bill Details', style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'staff',
                          child: Row(
                            children: [
                              Icon(Icons.people_outline_rounded, size: 18),
                              SizedBox(width: 8),
                              Text('Staff & Permissions', style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'menu_management',
                          child: Row(
                            children: [
                              Icon(Icons.restaurant_menu_rounded, size: 18),
                              SizedBox(width: 8),
                              Text('Menu Management', style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'promotions',
                          child: Row(
                            children: [
                              Icon(Icons.campaign_outlined, size: 18),
                              SizedBox(width: 8),
                              Text('Promotions', style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'whatsapp_settings',
                          child: Row(
                            children: [
                              Icon(Icons.chat_bubble_outline_rounded, size: 18, color: Color(0xFF10B981)),
                              SizedBox(width: 8),
                              Text('WhatsApp Gateway & Billing', style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                        ),
                      ],
                      const PopupMenuItem(
                        value: 'printers',
                        child: Row(
                          children: [
                            Icon(Icons.print_outlined, size: 18),
                            SizedBox(width: 8),
                            Text('Printer Settings', style: TextStyle(fontSize: 12.5)),
                          ],
                        ),
                      ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'logout',
                        child: Row(
                          children: [
                            Icon(Icons.logout_rounded, size: 18, color: Color(0xFFDC2626)),
                            SizedBox(width: 8),
                            Text('Sign Out', style: TextStyle(color: Color(0xFFDC2626), fontSize: 12.5, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ],
                  ),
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
  Widget _buildDesktopHeader(
    BuildContext context,
    PosProvider pos,
    AuthProvider auth,
    List<PosLayoutTabItem> visibleTabs,
  ) {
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
                      'POSWARE POS',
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
                    for (int i = 0; i < visibleTabs.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      _buildDesktopNavTab(
                        i,
                        visibleTabs[i].label,
                        visibleTabs[i].icon,
                        badgeCount: visibleTabs[i].badgeGetter?.call(pos, auth),
                        onTap: () => _switchToTab(i, visibleTabs),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Right Status, User Profile & Clock
            Row(
              children: [
                // Isolated Live Clock (does not rebuild parent)
                const _LiveClockWidget(),

                const SizedBox(width: 14),

                // User Role Badge & Name Pill
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: auth.isAdmin ? const Color(0xFF0F172A) : AppTheme.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          auth.isAdmin ? 'ADMIN' : 'STAFF',
                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        auth.profile?.fullName ?? 'User',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 8),

                // Settings Dropdown Menu replacing the logout icon
                PopupMenuButton<String>(
                  tooltip: 'Settings',
                  offset: const Offset(0, 42),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  icon: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: const Icon(Icons.settings_outlined, size: 18, color: Color(0xFF334155)),
                  ),
                  onSelected: (val) {
                    if (val == 'restaurant_settings') {
                      _showRestaurantSettingsDialog(context);
                    } else if (val == 'staff') {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const StaffManagementScreen()),
                      );
                    } else if (val == 'menu_management') {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MenuManagementScreen()),
                      );
                    } else if (val == 'promotions') {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PromotionsScreen()),
                      );
                    } else if (val == 'whatsapp_settings') {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const WhatsAppSettingsScreen()),
                      );
                    } else if (val == 'printers') {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()),
                      );
                    } else if (val == 'logout') {
                      _confirmLogout(context);
                    }
                  },
                  itemBuilder: (ctx) => [
                    if (auth.isAdmin) ...[
                      const PopupMenuItem(
                        value: 'restaurant_settings',
                        child: Row(
                          children: [
                            Icon(Icons.storefront_outlined, size: 18, color: Color(0xFF334155)),
                            SizedBox(width: 10),
                            Text('Store Info', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'staff',
                        child: Row(
                          children: [
                            Icon(Icons.people_outline_rounded, size: 18, color: Color(0xFF334155)),
                            SizedBox(width: 10),
                            Text('Staff', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'menu_management',
                        child: Row(
                          children: [
                            Icon(Icons.restaurant_menu_rounded, size: 18, color: Color(0xFF334155)),
                            SizedBox(width: 10),
                            Text('Menu Management', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'promotions',
                        child: Row(
                          children: [
                            Icon(Icons.campaign_outlined, size: 18, color: Color(0xFF334155)),
                            SizedBox(width: 10),
                            Text('Promotions', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'whatsapp_settings',
                        child: Row(
                          children: [
                            Icon(Icons.chat_bubble_outline_rounded, size: 18, color: Color(0xFF10B981)),
                            SizedBox(width: 10),
                            Text('WhatsApp Gateway & Billing', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ],
                    const PopupMenuItem(
                      value: 'printers',
                      child: Row(
                        children: [
                          Icon(Icons.print_outlined, size: 18, color: Color(0xFF334155)),
                          SizedBox(width: 10),
                          Text('Printer Settings', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'logout',
                      child: Row(
                        children: [
                          Icon(Icons.logout_rounded, size: 18, color: Color(0xFFDC2626)),
                          SizedBox(width: 10),
                          Text('Sign Out', style: TextStyle(color: Color(0xFFDC2626), fontSize: 13, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopNavTab(
    int index,
    String label,
    IconData icon, {
    int? badgeCount,
    required VoidCallback onTap,
  }) {
    final isSelected = _currentTabIndex == index;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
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
  Widget _buildMobileBottomNav(PosProvider pos, AuthProvider auth, List<PosLayoutTabItem> visibleTabs) {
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
              for (int i = 0; i < visibleTabs.length; i++)
                _buildBottomNavItem(
                  index: i,
                  label: visibleTabs[i].mobileLabel,
                  icon: visibleTabs[i].icon,
                  badgeCount: visibleTabs[i].badgeGetter?.call(pos, auth),
                  onTap: () => _switchToTab(i, visibleTabs),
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
    required VoidCallback onTap,
  }) {
    final isSelected = _currentTabIndex == index;

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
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

// ----------------------------------------------------------------------------
// Restaurant & Bill Header Configuration Dialog (Admin Only)
// ----------------------------------------------------------------------------
class _RestaurantSettingsDialog extends StatefulWidget {
  const _RestaurantSettingsDialog();

  @override
  State<_RestaurantSettingsDialog> createState() => _RestaurantSettingsDialogState();
}

class _RestaurantSettingsDialogState extends State<_RestaurantSettingsDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _taglineController;
  late final TextEditingController _addressController;
  late final TextEditingController _footerController;

  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final store = RestaurantSettingsService().settings;
    _nameController = TextEditingController(text: store.restaurantName)..addListener(_onFieldChanged);
    _phoneController = TextEditingController(text: store.phone)..addListener(_onFieldChanged);
    _taglineController = TextEditingController(text: store.tagline)..addListener(_onFieldChanged);
    _addressController = TextEditingController(text: store.address)..addListener(_onFieldChanged);
    _footerController = TextEditingController(text: store.footerMessage)..addListener(_onFieldChanged);
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _nameController.removeListener(_onFieldChanged);
    _phoneController.removeListener(_onFieldChanged);
    _taglineController.removeListener(_onFieldChanged);
    _addressController.removeListener(_onFieldChanged);
    _footerController.removeListener(_onFieldChanged);

    _nameController.dispose();
    _phoneController.dispose();
    _taglineController.dispose();
    _addressController.dispose();
    _footerController.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final res = await RestaurantSettingsService().updateSettings(
      name: _nameController.text,
      phone: _phoneController.text,
      tagline: _taglineController.text,
      address: _addressController.text,
      footerMessage: _footerController.text,
    );

    if (!mounted) return;

    setState(() => _isSaving = false);

    if (res.success) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(res.message ?? 'Restaurant details saved and synced!')),
            ],
          ),
          backgroundColor: const Color(0xFF16A34A),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      setState(() => _errorMessage = res.message ?? 'Failed to update settings.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final previewName = _nameController.text.trim().isEmpty ? 'RESTAURANT NAME' : _nameController.text.trim().toUpperCase();
    final previewTagline = _taglineController.text.trim();
    final previewPhone = _phoneController.text.trim();
    final previewAddress = _addressController.text.trim();
    final previewFooter = _footerController.text.trim().isEmpty ? '*** THANK YOU! VISIT AGAIN ***' : _footerController.text.trim();

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.storefront_rounded, color: AppTheme.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Restaurant & Bill Details',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                        ),
                        Text(
                          'Synced across all tablets • Appears on printed receipts',
                          style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF94A3B8)),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCA5A5)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 16, color: Color(0xFFDC2626)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // Scrollable Form & Live Preview
              Expanded(
                child: SingleChildScrollView(
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Live Thermal Receipt Header Preview Card
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.print_outlined, size: 13, color: Color(0xFF64748B)),
                                  const SizedBox(width: 5),
                                  Text(
                                    'LIVE THERMAL BILL PREVIEW',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.grey.shade600,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              const Divider(height: 1, thickness: 0.8, color: Color(0xFFCBD5E1)),
                              const SizedBox(height: 8),
                              Text(
                                previewName,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  fontFamily: 'monospace',
                                  color: Color(0xFF0F172A),
                                  letterSpacing: 0.5,
                                ),
                              ),
                              if (previewTagline.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  previewTagline,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontStyle: FontStyle.italic,
                                    fontFamily: 'monospace',
                                    color: Color(0xFF475569),
                                  ),
                                ),
                              ],
                              if (previewAddress.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  previewAddress,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                    color: Color(0xFF475569),
                                  ),
                                ),
                              ],
                              if (previewPhone.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  'Phone: $previewPhone',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              const Text(
                                '- - - - - - - - - - - - - - - - - - - -',
                                style: TextStyle(color: Color(0xFF94A3B8), fontFamily: 'monospace', fontSize: 11),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                previewFooter,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Form Inputs
                        const Text(
                          'Restaurant / Food Court Name *',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _nameController,
                          decoration: InputDecoration(
                            hintText: 'e.g. CFC FOOD COURT',
                            prefixIcon: const Icon(Icons.store_rounded, size: 18),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) {
                              return 'Restaurant name is required';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),

                        const Text(
                          'Contact Phone Number (Printed on Bill)',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _phoneController,
                          keyboardType: TextInputType.phone,
                          decoration: InputDecoration(
                            hintText: 'e.g. +91 98765 43210',
                            prefixIcon: const Icon(Icons.phone_rounded, size: 18),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        const SizedBox(height: 12),

                        const Text(
                          'Tagline / Subtitle (Optional)',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _taglineController,
                          decoration: InputDecoration(
                            hintText: 'e.g. Chembikkal Food Court',
                            prefixIcon: const Icon(Icons.format_quote_rounded, size: 18),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        const SizedBox(height: 12),

                        const Text(
                          'Store Address (Optional)',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _addressController,
                          decoration: InputDecoration(
                            hintText: 'e.g. Near Bus Stand, Kondotty',
                            prefixIcon: const Icon(Icons.location_on_outlined, size: 18),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        const SizedBox(height: 12),

                        const Text(
                          'Bill Footer Note (Optional)',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _footerController,
                          decoration: InputDecoration(
                            hintText: '*** THANK YOU! VISIT AGAIN ***',
                            prefixIcon: const Icon(Icons.favorite_outline_rounded, size: 18),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // Actions
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0F172A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: _isSaving ? null : _handleSave,
                    child: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.cloud_upload_outlined, size: 16),
                              SizedBox(width: 6),
                              Text('Save & Sync to All Tablets', style: TextStyle(fontWeight: FontWeight.bold)),
                            ],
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
