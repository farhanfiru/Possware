import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/services/local_storage_service.dart';
import '../core/services/offline_sync_service.dart';
import '../core/services/printer_service.dart';
import '../core/services/whatsapp_billing_service.dart';
import '../core/services/whatsapp_settings_service.dart';
import '../core/utils/app_logger.dart';
import '../core/utils/receipt_printer.dart';
import '../core/utils/shop_registry.dart';
import '../core/utils/uuid_util.dart';
import '../data/models/bill.dart';
import '../data/models/bill_item.dart';
import '../data/models/dining_table.dart';
import '../data/models/order.dart';
import '../data/models/order_item.dart';
import '../data/models/product.dart';
import '../data/models/shop.dart';
import '../data/models/void_refund_request.dart';
import '../data/models/delivery_order.dart';
import '../data/models/payment_record.dart';

part 'pos_provider_tables.dart';
part 'pos_provider_delivery.dart';
part 'pos_provider_billing.dart';

enum AppRole {
  posStaff,
  deliveryPartner,
}

class PosProvider extends ChangeNotifier {
  SupabaseClient get _supabase => Supabase.instance.client;

  bool get hasSupabaseClient {
    try {
      Supabase.instance.client;
      return true;
    } catch (_) {
      return false;
    }
  }

  List<Bill>? _memoizedTodayBills;
  List<Bill>? _memoizedUnpaidBills;
  List<Bill>? _memoizedPaidBills;

  void invalidateBillCaches() {
    _memoizedTodayBills = null;
    _memoizedUnpaidBills = null;
    _memoizedPaidBills = null;
  }

  @override
  void notifyListeners() {
    invalidateBillCaches();
    super.notifyListeners();
  }

  void notify() => notifyListeners();

  // Real-time and data states
  bool _isLoading = true;
  String? _errorMessage;
  bool _isProcessingBilling = false;

  // Active Auth Context (tracks current staff/admin session for data partitioning)
  String? _authUserId;
  String? _authTerminalPrefix;
  String? _authAssignedFloor;
  bool _authIsAdmin = false;
  bool _authCanSettleBills = false;

  String? get authUserId => _authUserId;
  String? get authTerminalPrefix => _authTerminalPrefix;
  String? get authAssignedFloor => _authAssignedFloor;
  bool get authIsAdmin => _authIsAdmin;
  bool get authCanSettleBills => _authCanSettleBills;

  void setAuthUserContext({
    String? userId,
    String? terminalPrefix,
    String? assignedFloor,
    bool isAdmin = false,
    bool canSettleBills = false,
    bool notify = false,
  }) {
    final changed = _authUserId != userId ||
        _authTerminalPrefix != terminalPrefix ||
        _authAssignedFloor != assignedFloor ||
        _authIsAdmin != isAdmin ||
        _authCanSettleBills != canSettleBills;
    _authUserId = userId;
    _authTerminalPrefix = terminalPrefix;
    _authAssignedFloor = assignedFloor;
    _authIsAdmin = isAdmin;
    _authCanSettleBills = canSettleBills;

    // Reset selected table if it doesn't belong to newly logged-in user's assigned floor
    if (!isAdmin && assignedFloor != null && assignedFloor.isNotEmpty && assignedFloor.toLowerCase() != 'all' && assignedFloor.toLowerCase() != 'all floors') {
      if (_selectedTable != null && _selectedTable!.floor.trim().toLowerCase() != assignedFloor.trim().toLowerCase()) {
        _selectedTable = null;
      }
    }
    if (changed && notify) {
      notifyListeners();
    }
  }

  /// Clears in-memory active orders, cart, bills and session data when user logs out,
  /// preventing staff1's data from appearing in staff2's session.
  void clearUserSession() {
    _clearCartInternal();
    _currentActiveOrderId = null;
    _currentActiveOrderNumber = null;
    _currentActiveSessionId = null;
    _selectedTable = null;
    _activeOrders.clear();
    _recentBills.clear();
    _cloudBills.clear();
    _authUserId = null;
    _authTerminalPrefix = null;
    _authAssignedFloor = null;
    _authIsAdmin = false;
    _authCanSettleBills = false;
    notifyListeners();
  }

  // App Role: POS Staff vs Delivery Partner
  AppRole _currentRole = AppRole.posStaff;
  AppRole get currentRole => _currentRole;
  void setRole(AppRole role) {
    _currentRole = role;
    if (role == AppRole.deliveryPartner) {
      loadDeliveryOrders();
    }
    notifyListeners();
  }

  List<Shop> _shops = [];
  Shop? _selectedShop;
  List<Product> _allProducts = [];
  List<DiningTable> _tables = [];
  List<OrderModel> _activeOrders = [];
  List<Bill> _recentBills = [];
  List<Bill> _cloudBills = [];
  List<VoidRefundRequest> _pendingApprovals = [];
  List<DeliveryOrder> _activeDeliveryOrders = [];
  List<DeliveryOrder> _completedDeliveryOrders = [];

  List<DeliveryOrder> get activeDeliveryOrders => _activeDeliveryOrders;
  List<DeliveryOrder> get completedDeliveryOrders => _completedDeliveryOrders;

  // Active bill being edited (for creating Version 2, 3...)
  Bill? _activeBillForEdit;

  // Filtering
  String _productSearchQuery = '';
  String _selectedCategory = 'ALL';

  // Current Order / Cart State
  OrderType _orderType = OrderType.dineIn;
  DiningTable? _selectedTable;
  String? _currentActiveOrderId;
  String? _currentActiveOrderNumber;
  String? _currentActiveSessionId;

  // Delivery Customer Info
  final TextEditingController customerNameController = TextEditingController();
  final TextEditingController customerPhoneController = TextEditingController();
  final TextEditingController deliveryAddressController = TextEditingController();
  final TextEditingController deliveryNotesController = TextEditingController();

  int _paymentEventCount = 0;
  int get paymentEventCount => _paymentEventCount;

  static final Map<String, List<Map<String, dynamic>>> localPaymentsCache = {};

  // Cart Items
  final List<OrderItem> _cart = [];
  double _discount = 0.0;
  double _tax = 0.0;
  double _parcelCharge = 0.0;

  // Phase 5 Re-entrancy Guards: Prevent double-tapping / concurrent sequence generation
  bool _isSavingOrder = false;
  final Set<String> _closingOrderIds = {};

  // Realtime subscription
  RealtimeChannel? _tablesChannel;
  RealtimeChannel? _billsChannel;
  RealtimeChannel? _productsChannel;
  RealtimeChannel? _shopsChannel;
  RealtimeChannel? _ordersChannel;
  RealtimeChannel? _orderItemsChannel;

  // Getters
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get isProcessingBilling => _isProcessingBilling;

  /// Dismiss the red error banner manually.
  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  List<Shop> get shops => _shops;
  Shop? get selectedShop => _selectedShop;
  List<DiningTable> get tables => _tables;
  List<OrderModel> get activeOrders => _activeOrders;
  List<Bill> get recentBills => _recentBills;

  /// Bills strictly fetched from Supabase cloud for the current business day.
  /// Used by Daily Sales screen so the user can verify that bills have reached Supabase.
  List<Bill> get cloudBills => List.unmodifiable(_cloudBills);

  /// Business day cutoff: Daily at 3:00 AM (night shifts past midnight belong to previous calendar day)
  static DateTime computeBusinessDayCutoff([DateTime? target]) {
    final now = (target ?? DateTime.now()).toLocal();
    return now.hour < 3
        ? DateTime(now.year, now.month, now.day - 1, 3, 0, 0)
        : DateTime(now.year, now.month, now.day, 3, 0, 0);
  }

  /// Bills belonging strictly to the current business day (on or after 3:00 AM) or unsettled
  List<Bill> get todayBills {
    if (_memoizedTodayBills != null) return _memoizedTodayBills!;
    final cutoff = computeBusinessDayCutoff();
    final Map<String, Bill> result = {};
    for (final b in _recentBills) {
      if (!b.createdAt.toLocal().isBefore(cutoff) || (b.remainingAmount > 0)) {
        result[b.id] = b;
      }
    }
    // Only check local storage if offline or to include pending offline queue items
    if (!OfflineSyncService().isOnline) {
      for (final b in LocalStorageService().getBills()) {
        if (!b.createdAt.toLocal().isBefore(cutoff) || (b.remainingAmount > 0)) {
          result.putIfAbsent(b.id, () => b);
        }
      }
    } else {
      final pendingOfflineIds = OfflineSyncService().queue
          .where((q) => q['action'] == 'CLOSE_ORDER' || q['action'] == 'RECORD_PAYMENT' || q['action'] == 'SAVE_BILL')
          .map((q) {
            final p = q['payload'] as Map<String, dynamic>?;
            return (p?['bill_id'] ?? (p?['bill'] as Map?)?['id'] ?? (p?['full_bill'] as Map?)?['id']) as String?;
          })
          .whereType<String>()
          .toSet();
      if (pendingOfflineIds.isNotEmpty) {
        for (final b in LocalStorageService().getBills()) {
          if (pendingOfflineIds.contains(b.id)) {
            result.putIfAbsent(b.id, () => b);
          }
        }
      }
    }
    final list = result.values.toList();
    list.sort((a, b) => (b.printedAt ?? b.createdAt).compareTo(a.printedAt ?? a.createdAt));
    _memoizedTodayBills = list;
    return list;
  }

  List<VoidRefundRequest> get pendingApprovals => _pendingApprovals;
  Bill? get activeBillForEdit => _activeBillForEdit;

  List<Bill> get unpaidBills {
    if (_memoizedUnpaidBills != null) return _memoizedUnpaidBills!;
    final Map<String, Bill> result = {};
    for (final b in _recentBills) {
      if (!b.isCancelled && !b.isRefunded && !b.isPaid && (b.isUnpaid || b.isPartiallyPaid || b.remainingAmount > 0)) {
        result[b.id] = b;
      }
    }
    if (!OfflineSyncService().isOnline) {
      for (final b in LocalStorageService().getBills()) {
        if (!b.isCancelled && !b.isRefunded && !b.isPaid && (b.isUnpaid || b.isPartiallyPaid || b.remainingAmount > 0)) {
          result.putIfAbsent(b.id, () => b);
        }
      }
    } else {
      final pendingOfflineIds = OfflineSyncService().queue
          .where((q) => q['action'] == 'CLOSE_ORDER' || q['action'] == 'RECORD_PAYMENT' || q['action'] == 'SAVE_BILL')
          .map((q) {
            final p = q['payload'] as Map<String, dynamic>?;
            return (p?['bill_id'] ?? (p?['bill'] as Map?)?['id'] ?? (p?['full_bill'] as Map?)?['id']) as String?;
          })
          .whereType<String>()
          .toSet();
      if (pendingOfflineIds.isNotEmpty) {
        for (final b in LocalStorageService().getBills()) {
          if (pendingOfflineIds.contains(b.id) && !b.isCancelled && !b.isPaid) {
            result.putIfAbsent(b.id, () => b);
          }
        }
      }
    }
    final list = result.values.toList();
    list.sort((a, b) => (b.printedAt ?? b.createdAt).compareTo(a.printedAt ?? a.createdAt));
    _memoizedUnpaidBills = list;
    return list;
  }
  List<Bill> get paidBills {
    if (_memoizedPaidBills != null) return _memoizedPaidBills!;
    _memoizedPaidBills = todayBills.where((b) => b.isPaid).toList();
    return _memoizedPaidBills!;
  }

  OrderType get orderType => _orderType;
  DiningTable? get selectedTable => _selectedTable;
  String? get currentActiveOrderId => _currentActiveOrderId;
  String? get currentActiveOrderNumber => _currentActiveOrderNumber;
  String? get currentActiveSessionId => _currentActiveSessionId;

  List<OrderItem> get cart => List.unmodifiable(_cart);
  double get discount => _discount;
  double get tax => _tax;
  double get parcelCharge => _parcelCharge;

  void setParcelCharge(double charge) {
    _parcelCharge = charge.clamp(0.0, double.infinity);
    notifyListeners();
  }

  String get productSearchQuery => _productSearchQuery;
  String get selectedCategory => _selectedCategory;

  double get subtotal => _cart.fold(0.0, (sum, item) => sum + item.subtotal);
  double get totalAmount =>
      (subtotal - _discount + _tax + (_orderType == OrderType.parcel ? _parcelCharge : 0.0))
          .clamp(0.0, double.infinity);
  int get totalItemCount => _cart.fold(0, (sum, item) => sum + item.quantity);

  // Filtered Products for selected shop and category (only active products displayed in POS Terminal)
  List<Product> get filteredProducts {
    if (_selectedShop == null) return [];
    return _allProducts.where((p) {
      if (!p.isActive) return false;
      if (p.shopId != _selectedShop!.id) return false;
      if (_selectedCategory != 'ALL' && p.category != _selectedCategory) return false;
      if (_productSearchQuery.isNotEmpty) {
        final q = _productSearchQuery.toLowerCase();
        return p.name.toLowerCase().contains(q) ||
            (p.description != null && p.description!.toLowerCase().contains(q)) ||
            (p.sku != null && p.sku!.toLowerCase().contains(q));
      }
      return true;
    }).toList();
  }

  List<Product> get allProducts => _allProducts;

  List<String> get currentShopCategories {
    if (_selectedShop == null) return ['ALL'];
    final cats = _allProducts
        .where((p) => p.shopId == _selectedShop!.id && p.isActive)
        .map((p) => p.category)
        .toSet()
        .toList();
    cats.sort();
    return ['ALL', ...cats];
  }

  // Grouped cart items by Shop for receipt & clear multi-shop display
  Map<String, List<OrderItem>> get cartByShop {
    final Map<String, List<OrderItem>> grouped = {};
    for (final item in _cart) {
      final name = item.shopName ??
          _shops.firstWhere((s) => s.id == item.shopId, orElse: () => Shop(
                id: item.shopId,
                name: 'Shop',
                code: 'SH',
                status: 'ACTIVE',
                displayOrder: 1,
                createdAt: DateTime.now(),
              )).name;
      grouped.putIfAbsent(name, () => []).add(item);
    }
    return grouped;
  }

  PosProvider() {
    init();
  }

  Future<void> init() async {
    _isLoading = true;
    _errorMessage = null;

    // 1. Immediately hydrate from LocalStorageService (Zero-latency instant display!)
    final local = LocalStorageService();
    final cachedShops = local.getShops();
    final cachedProducts = local.getProducts();
    final cachedTables = local.getTables();
    final cachedBills = local.getBills();
    final cachedOrders = local.getOrders();

    if (cachedShops.isNotEmpty) {
      _shops = List.from(cachedShops);
      for (final s in _shops) {
        ShopRegistry.registerShop(s.id, s.name);
      }
    }
    if (cachedProducts.isNotEmpty) _allProducts = List.from(cachedProducts);
    if (cachedTables.isNotEmpty) _tables = List.from(cachedTables);
    if (cachedBills.isNotEmpty) _recentBills = List.from(cachedBills);
    if (cachedOrders.isNotEmpty) {
      final billedIds = _recentBills.map((b) => b.orderId).where((id) => id.isNotEmpty).toSet();
      _activeOrders = cachedOrders.where((o) => o.isOpen && !billedIds.contains(o.id)).toList();
    }

    // Sync table occupancy immediately from cached active orders
    syncTableOccupancyFromActiveOrders();

    if (_shops.isNotEmpty && _selectedShop == null) {
      _selectedShop = _shops.first;
    }
    if (_tables.isNotEmpty && _selectedTable == null) {
      if (_authAssignedFloor != null && _authAssignedFloor!.isNotEmpty && _authAssignedFloor!.toLowerCase() != 'all' && _authAssignedFloor!.toLowerCase() != 'all floors') {
        final floorTables = _tables.where((t) => t.floor.trim().toLowerCase() == _authAssignedFloor!.trim().toLowerCase()).toList();
        _selectedTable = floorTables.where((t) => t.isAvailable).firstOrNull;
      }
    }

    // Stop loading indicator immediately so UI is completely visible and usable
    _isLoading = false;
    notifyListeners();

    // Phase 4: Hook background sync success callback to refetch and overwrite local cache with Supabase authoritative data
    OfflineSyncService().onSyncSuccess = () async {
      await Future.wait([
        loadTables(),
        loadActiveOrders(),
        loadRecentBills(),
        loadDeliveryOrders(),
      ]);
      notifyListeners();
    };

    // 2. Asynchronously refresh remote data from Supabase in background
    _refreshRemoteData();
  }

  Future<void> _refreshRemoteData() async {
    try {
      if (!hasSupabaseClient) {
        OfflineSyncService().markOffline();
        return;
      }

      // Phase 4 Reconnect Contract: Flush offline queue first before pulling fresh snapshot!
      await OfflineSyncService().drainQueue();

      // 1. Load latest menu (shops & products) and cache locally
      await Future.wait([
        loadShops(),
        loadProducts(),
      ]);

      // 2. Load active transactional data (now authoritatively updated with our flushed queue)
      await Future.wait([
        loadTables(),
        loadActiveOrders(),
        loadRecentBills(),
        loadDeliveryOrders(),
      ]);

      _setupRealtime();
      _errorMessage = null;
      OfflineSyncService().markOnline();
    } catch (_) {
      // Offline fallback: do not wipe cached data, simply mark offline
      OfflineSyncService().markOffline();
    } finally {
      notifyListeners();
    }
  }

  void _setupRealtime() {
    try {
      _tablesChannel = _supabase
          .channel('public:dining_tables')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'dining_tables',
            callback: (payload) {
              loadTables();
              loadActiveOrders();
            },
          )
          .subscribe();

      _billsChannel = _supabase
          .channel('public:bills')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'bills',
            callback: (payload) {
              loadRecentBills();
              loadActiveOrders();
            },
          )
          .subscribe();

      // Realtime menu updates: when menu changes in Supabase, update UI & cache locally
      _productsChannel = _supabase
          .channel('public:products')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'products',
            callback: (payload) {
              loadProducts();
            },
          )
          .subscribe();

      _shopsChannel = _supabase
          .channel('public:shops')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'shops',
            callback: (payload) {
              loadShops();
            },
          )
          .subscribe();

      // Realtime order updates: when any order is created, completed or closed, refresh immediately!
      _ordersChannel = _supabase
          .channel('public:orders')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'orders',
            callback: (payload) {
              loadActiveOrders();
              loadTables();
            },
          )
          .subscribe();

      // Realtime order items updates: when items are inserted/updated, update active orders immediately!
      _orderItemsChannel = _supabase
          .channel('public:order_items')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'order_items',
            callback: (payload) {
              loadActiveOrders();
            },
          )
          .subscribe();
    } catch (_) {}
  }

  @override
  void dispose() {
    _tablesChannel?.unsubscribe();
    _billsChannel?.unsubscribe();
    _productsChannel?.unsubscribe();
    _shopsChannel?.unsubscribe();
    _ordersChannel?.unsubscribe();
    _orderItemsChannel?.unsubscribe();
    customerNameController.dispose();
    customerPhoneController.dispose();
    deliveryAddressController.dispose();
    deliveryNotesController.dispose();
    super.dispose();
  }

  // --------------------------------------------------------------------------
  // Data Loaders
  // --------------------------------------------------------------------------
  Future<void> loadShops() async {
    if (!OfflineSyncService().isOnline || !hasSupabaseClient) {
      if (_shops.isEmpty) {
        _shops = LocalStorageService().getShops();
        if (_shops.isNotEmpty && _selectedShop == null) {
          _selectedShop = _shops.first;
        }
      }
      return;
    }

    try {
      final response = await _supabase
          .from('shops')
          .select('*')
          .eq('status', 'ACTIVE')
          .order('display_order', ascending: true)
          .timeout(const Duration(milliseconds: 2000));

      final fetched = (response as List).map((json) => Shop.fromJson(json)).toList();
      if (fetched.isNotEmpty) {
        _shops = fetched;
        for (final s in _shops) {
          ShopRegistry.registerShop(s.id, s.name);
        }
        await LocalStorageService().saveShops(_shops);
        if (_selectedShop == null || !_shops.any((s) => s.id == _selectedShop!.id)) {
          _selectedShop = _shops.first;
        }
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[PosProvider] loadShops offline fallback: $e');
      OfflineSyncService().markOffline();
      if (_shops.isEmpty) {
        _shops = LocalStorageService().getShops();
        if (_shops.isNotEmpty && _selectedShop == null) {
          _selectedShop = _shops.first;
        }
      }
    }
  }

  Future<void> loadProducts() async {
    if (!OfflineSyncService().isOnline || !hasSupabaseClient) {
      if (_allProducts.isEmpty) {
        _allProducts = LocalStorageService().getProducts();
      }
      return;
    }

    try {
      final response = await _supabase
          .from('products')
          .select('*')
          .order('name', ascending: true)
          .timeout(const Duration(milliseconds: 2000));

      final List<Product> fetched = [];
      for (final item in (response as List)) {
        try {
          fetched.add(Product.fromJson(Map<String, dynamic>.from(item)));
        } catch (itemErr) {
          debugPrint('[PosProvider] Error parsing product item: $itemErr');
        }
      }
      _allProducts = fetched;
      await LocalStorageService().saveProducts(_allProducts);
      notifyListeners();
    } catch (e) {
      debugPrint('[PosProvider] loadProducts offline fallback: $e');
      OfflineSyncService().markOffline();
      if (_allProducts.isEmpty) {
        _allProducts = LocalStorageService().getProducts();
      }
    }
  }

  Future<void> loadActiveOrders() async {
    try {
      // 1. In offline mode, rely on local cached orders that are open
      if (!OfflineSyncService().isOnline || !hasSupabaseClient) {
        final terminalIds = LocalStorageService().closedOrCancelledOrderIds;
        final localOpenOrders = LocalStorageService()
            .getOrders()
            .where((o) => o.isOpen && !terminalIds.contains(o.id))
            .toList();
        for (final lo in localOpenOrders) {
          if (!_activeOrders.any((a) => a.id == lo.id)) {
            _activeOrders.add(lo);
          }
        }
        _activeOrders.removeWhere((o) => terminalIds.contains(o.id));
        syncTableOccupancyFromActiveOrders();
        notifyListeners();
        return;
      }

      // 2. Query Supabase authoritatively for open orders
      final cutoff = computeBusinessDayCutoff();
      final response = await _supabase
          .from('orders')
          .select('*, order_items(*)')
          .inFilter('status', ['OPEN', 'IN_PROGRESS', 'READY'])
          .gte('created_at', cutoff.toUtc().toIso8601String())
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 8));

      final remoteOrders = (response as List).map((json) {
        var order = OrderModel.fromJson(json);

        // Safety Net: Never overwrite existing valid items with an empty list from a network race!
        if (order.items.isEmpty && order.totalAmount > 0) {
          final localMatch = _activeOrders.where((a) => a.id == order.id && a.items.isNotEmpty).firstOrNull ??
              LocalStorageService().getOrders().where((o) => o.id == order.id && o.items.isNotEmpty).firstOrNull;
          if (localMatch != null) {
            order = order.copyWith(items: localMatch.items);
          }
        }

        if (order.orderType == OrderType.dineIn && (order.tableDisplay == null || order.tableDisplay!.isEmpty)) {
          final tblName = getTableForOrder(order);
          if (tblName != null) {
            return order.copyWith(tableDisplay: tblName);
          }
        }
        return order;
      }).toList();

      final remoteOrderIds = remoteOrders.map((r) => r.id).toSet();

      // Find orders that have pending terminal actions in the offline queue (closing, payment, cancel)
      final pendingTerminalOrderIds = OfflineSyncService().queue
          .where((q) => q['action'] == 'CLOSE_ORDER' || q['action'] == 'RECORD_PAYMENT' || q['action'] == 'CANCEL_ORDER')
          .map((q) {
            final payload = q['payload'] as Map?;
            return (payload?['order_id'] ?? (payload?['bill'] as Map?)?['order_id'] ?? (payload?['full_bill'] as Map?)?['order_id'] ?? payload?['orderId']) as String?;
          })
          .whereType<String>()
          .toSet();

      // Phase 3 Reconcile: If Supabase authoritatively returns an order as OPEN,
      // un-blacklist it from local storage, EXCEPT if this device is currently closing it in the queue!
      final allowableOpenOrderIds = remoteOrderIds.difference(pendingTerminalOrderIds);
      LocalStorageService().reconcileWithRemoteOpenOrders(allowableOpenOrderIds);

      // If any remote order arrived with empty items due to insert race condition, re-fetch items directly
      final ordersNeedingItems = remoteOrders.where((ro) => ro.items.isEmpty && ro.totalAmount > 0).toList();
      if (ordersNeedingItems.isNotEmpty) {
        for (final ro in ordersNeedingItems) {
          try {
            final itmsResp = await _supabase
                .from('order_items')
                .select('*')
                .eq('order_id', ro.id)
                .timeout(const Duration(seconds: 3));
            if (itmsResp.isNotEmpty) {
              final fetchedItems = itmsResp
                  .map((it) => OrderItem.fromJson(Map<String, dynamic>.from(it)))
                  .toList();
              final idx = remoteOrders.indexWhere((r) => r.id == ro.id);
              if (idx >= 0) {
                remoteOrders[idx] = ro.copyWith(items: fetchedItems);
              }
            }
          } catch (_) {}
        }
      }

      // Billed orders: Any order that already has an associated bill (PAID OR UNPAID) is closed from Active Orders and is in Payments!
      final allBills = [
        ..._recentBills,
        ...LocalStorageService().getBills(),
      ];
      final billedOrderIds = allBills
          .map((b) => b.orderId)
          .where((id) => id.isNotEmpty)
          .toSet();
      billedOrderIds.addAll(pendingTerminalOrderIds);

      // Check remote bills for any order currently marked billed in Supabase
      if (remoteOrderIds.isNotEmpty) {
        try {
          final billsCheck = await _supabase
              .from('bills')
              .select('order_id')
              .inFilter('order_id', remoteOrderIds.toList())
              .timeout(const Duration(seconds: 4));
          for (final b in (billsCheck as List)) {
            final oid = b['order_id'] as String?;
            if (oid != null && oid.isNotEmpty) {
              billedOrderIds.add(oid);
              LocalStorageService().markOrderTerminal(oid);
            }
          }
        } catch (_) {}
      }

      // Self-heal: Clean any orders from terminal blacklist that have no bill locally or remotely.
      // Never touches orders that have pending sync queue actions or were explicitly cancelled!
      final cancelledOrderIds = <String>{};
      for (final q in OfflineSyncService().queue) {
        if (q['action'] == 'CANCEL_ORDER') {
          final p = q['payload'] as Map?;
          final oid = p?['order_id'] as String?;
          if (oid != null && oid.isNotEmpty) cancelledOrderIds.add(oid);
        }
      }
      for (final o in LocalStorageService().getOrders()) {
        if (o.status == 'CANCELLED') cancelledOrderIds.add(o.id);
      }
      for (final ro in remoteOrders) {
        if (ro.status == 'CANCELLED') cancelledOrderIds.add(ro.id);
      }

      LocalStorageService().purgeOrphanTerminalOrders(
        knownBilledOrderIds: billedOrderIds,
        pendingQueueOrderIds: pendingTerminalOrderIds,
        cancelledOrderIds: cancelledOrderIds,
      );

      // Filter: only orders that do not yet have a bill remain in Active Orders
      final validRemoteOrders = remoteOrders.where((r) => !billedOrderIds.contains(r.id)).toList();

      // Merge: remote orders from Supabase are authoritative
      final Map<String, OrderModel> merged = {};
      for (final ro in validRemoteOrders) {
        merged[ro.id] = ro;
      }

      // Preserve unsynced offline orders created locally that are still in sync queue
      final pendingOfflineOrderIds = OfflineSyncService().queue
          .where((q) => q['action'] == 'SAVE_ORDER')
          .map((q) => (q['payload']['order'] as Map?)?['id'] as String?)
          .whereType<String>()
          .toSet();

      for (final lo in _activeOrders) {
        final isLocalPendingOffline = lo.id.startsWith('OFFLINE_') || pendingOfflineOrderIds.contains(lo.id);
        if (isLocalPendingOffline && lo.isOpen && !billedOrderIds.contains(lo.id)) {
          if (!merged.containsKey(lo.id)) {
            merged[lo.id] = lo;
          }
        }
      }

      _activeOrders = merged.values.toList();
      // Overwrite local disk cache with authoritative active orders
      await LocalStorageService().saveOrders(_activeOrders);
      syncTableOccupancyFromActiveOrders();

      // If POS terminal is drafting or viewing an order that is no longer active, clear it
      if (_currentActiveOrderId != null || _currentActiveOrderNumber != null) {
        final isOpenActive = _activeOrders.any((o) =>
            o.id == _currentActiveOrderId ||
            (o.orderNumber.isNotEmpty &&
                (_currentActiveOrderNumber == o.orderNumber ||
                    _currentActiveOrderNumber == o.displayOrderNumber ||
                    _currentActiveOrderNumber!.endsWith(o.displayOrderNumber) ||
                    o.orderNumber.endsWith(_currentActiveOrderNumber!))));
        if (!isOpenActive) {
          _clearCartInternal();
          _currentActiveOrderId = null;
          _currentActiveOrderNumber = null;
          _currentActiveSessionId = null;
          _selectedTable = null;
        }
      }

      notifyListeners();
    } catch (e) {
      debugPrint('[PosProvider] loadActiveOrders offline fallback: $e');
      OfflineSyncService().markOffline();
      if (_activeOrders.isEmpty) {
        _activeOrders = LocalStorageService().getOrders().where((o) => o.isOpen).toList();
        syncTableOccupancyFromActiveOrders();
        notifyListeners();
      }
    }
  }



  // --------------------------------------------------------------------------
  // Navigation & Filtering
  // --------------------------------------------------------------------------
  void selectShop(Shop shop) {
    _selectedShop = shop;
    _selectedCategory = 'ALL';
    notifyListeners();
  }

  void selectCategory(String category) {
    _selectedCategory = category;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    _productSearchQuery = query;
    notifyListeners();
  }

  void setOrderType(OrderType type) {
    if (_orderType == type) return;
    _orderType = type;
    if (_orderType == OrderType.parcel) {
      if (_parcelCharge == 0.0) _parcelCharge = 10.0;
    } else {
      _parcelCharge = 0.0; // Strictly 0 for Dine In, Walk In, and Delivery
    }
    if (_orderType != OrderType.dineIn) {
      _selectedTable = null;
      // Cart items and active order ID are preserved so switching from Dine-In to Parcel/Takeaway does not clear the cart!
    } else {
      if (_selectedTable == null && _tables.isNotEmpty) {
        if (_authAssignedFloor != null && _authAssignedFloor!.isNotEmpty && _authAssignedFloor!.toLowerCase() != 'all' && _authAssignedFloor!.toLowerCase() != 'all floors') {
          final floorTables = _tables.where((t) => t.floor.trim().toLowerCase() == _authAssignedFloor!.trim().toLowerCase()).toList();
          _selectedTable = floorTables.where((t) => t.isAvailable).firstOrNull;
        }
      }
    }
    notifyListeners();
  }



  /// Reopens an existing order directly into the POS cart with zero delay
  void reopenOrder(OrderModel order) {
    _currentActiveOrderId = order.id;
    _currentActiveOrderNumber = order.orderNumber;
    _currentActiveSessionId = order.tableSessionId;
    _orderType = order.orderType;
    _parcelCharge = order.parcelCharge;

    customerNameController.text = order.customerName ?? '';
    customerPhoneController.text = order.customerPhone ?? '';
    deliveryAddressController.text = order.deliveryAddress ?? '';
    deliveryNotesController.text = order.orderType == OrderType.parcel
        ? OrderModel.parseParcelNotes(order.deliveryNotes).cleanNotes
        : (order.deliveryNotes ?? '');

    _cart.clear();
    for (final item in order.items) {
      _cart.add(item);
    }
    _discount = order.discount;
    _tax = order.tax;

    // Resolve matching dining table if Dine In
    if (order.orderType == OrderType.dineIn) {
      DiningTable? matchedTable;
      if (order.tableDisplay != null && order.tableDisplay!.trim().isNotEmpty) {
        final oTbl = order.tableDisplay!.trim().toLowerCase();
        for (final t in _tables) {
          final tName = t.tableName.trim().toLowerCase();
          if (oTbl == tName || oTbl.contains(tName) || tName.contains(oTbl)) {
            matchedTable = t;
            break;
          }
        }
      }
      if (matchedTable == null) {
        for (final t in _tables) {
          if (t.activeOrderId != null && t.activeOrderId == order.id) {
            matchedTable = t;
            break;
          }
        }
      }
      _selectedTable = matchedTable ?? (_tables.isNotEmpty ? _tables.first : null);
    } else {
      _selectedTable = null;
    }

    _errorMessage = null;
    notifyListeners();
  }

  Future<void> reopenOrderById(String orderId) async {
    // 1. Immediately check local in-memory active orders first (Zero lag)
    final memoryOrder = _activeOrders.where((o) => o.id == orderId).firstOrNull;
    if (memoryOrder != null) {
      reopenOrder(memoryOrder);
      return;
    }

    // 2. Check local disk storage
    try {
      final diskOrders = LocalStorageService().getOrders();
      final diskOrder = diskOrders.where((o) => o.id == orderId).firstOrNull;
      if (diskOrder != null) {
        reopenOrder(diskOrder);
        return;
      }
    } catch (_) {}

    // 3. Fallback to Supabase remote query
    try {
      _isLoading = true;
      notifyListeners();

      final response = await _supabase
          .from('orders')
          .select('*, order_items(*)')
          .eq('id', orderId)
          .single()
          .timeout(const Duration(seconds: 4));

      final remoteOrder = OrderModel.fromJson(response);
      reopenOrder(remoteOrder);
    } catch (e) {
      _errorMessage = 'Could not reopen order: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // --------------------------------------------------------------------------
  // Multi-Shop Cart Operations
  // --------------------------------------------------------------------------
  void addToCart(Product product, {String? notes}) {
    final existingIndex = _cart.indexWhere(
      (item) => item.productId == product.id && item.notes == notes,
    );

    if (existingIndex >= 0) {
      _cart[existingIndex].quantity += 1;
      _cart[existingIndex].subtotal = _cart[existingIndex].quantity * _cart[existingIndex].unitPrice;
    } else {
      final shop = _shops.firstWhere(
        (s) => s.id == product.shopId,
        orElse: () => Shop(
          id: product.shopId,
          name: 'Shop',
          code: 'SH',
          status: 'ACTIVE',
          displayOrder: 1,
          createdAt: DateTime.now(),
        ),
      );

      _cart.add(OrderItem(
        shopId: product.shopId,
        shopName: shop.name,
        productId: product.id,
        productName: product.name,
        quantity: 1,
        unitPrice: product.price,
        subtotal: product.price,
        notes: notes,
      ));
    }
    notifyListeners();
  }

  bool canDecreaseQuantity(int index) {
    if (index < 0 || index >= _cart.length) return false;
    return true; // Staff can decrease or remove items on open orders
  }

  bool canRemoveItem(int index) {
    if (index < 0 || index >= _cart.length) return false;
    return true; // Staff can remove items from open orders
  }

  void updateItemQuantity(int index, int delta) {
    if (index < 0 || index >= _cart.length) return;
    final item = _cart[index];

    final newQty = item.quantity + delta;

    if (newQty <= 0) {
      _cart.removeAt(index);
    } else {
      item.quantity = newQty;
      item.subtotal = newQty * item.unitPrice;
    }
    notifyListeners();
  }

  void updateItemNotes(int index, String notes) {
    if (index < 0 || index >= _cart.length) return;
    _cart[index].notes = notes.trim().isEmpty ? null : notes.trim();
    notifyListeners();
  }

  void setDiscount(double value) {
    _discount = value.clamp(0.0, subtotal);
    notifyListeners();
  }

  void setTax(double value) {
    _tax = value.clamp(0.0, double.infinity);
    notifyListeners();
  }

  void _clearCartInternal() {
    _cart.clear();
    _discount = 0.0;
    _tax = 0.0;
    _parcelCharge = 0.0;
    customerNameController.clear();
    customerPhoneController.clear();
    deliveryAddressController.clear();
    deliveryNotesController.clear();
  }

  void clearCustomerDetails() {
    customerNameController.clear();
    customerPhoneController.clear();
    notifyListeners();
  }

  void clearCart() {
    _clearCartInternal();
    _currentActiveOrderId = null;
    _currentActiveOrderNumber = null;
    _selectedTable = null;
    notifyListeners();
  }

  // --------------------------------------------------------------------------
  // Save / Keep Active Order
  // --------------------------------------------------------------------------
  Future<bool> saveOrder({bool resetCart = true}) async {
    if (_isSavingOrder) return false;

    if (_cart.isEmpty) {
      _errorMessage = 'Cannot save an empty order.';
      notifyListeners();
      return false;
    }

    if (_orderType == OrderType.dineIn) {
      if (_selectedTable == null) {
        _errorMessage = 'Please select a dining table for Dine-In order.';
        notifyListeners();
        return false;
      }

      // Floor validation: Staff assigned to a floor cannot place orders on a different floor
      if (!_authIsAdmin && _authAssignedFloor != null && _authAssignedFloor!.isNotEmpty && _authAssignedFloor!.toLowerCase() != 'all' && _authAssignedFloor!.toLowerCase() != 'all floors') {
        if (_selectedTable!.floor.trim().toLowerCase() != _authAssignedFloor!.trim().toLowerCase()) {
          _errorMessage = 'Table ${_selectedTable!.tableName} is on ${_selectedTable!.floor}. You are assigned to $_authAssignedFloor. Please select a table on your floor.';
          _selectedTable = null;
          notifyListeners();
          return false;
        }
      }

      // Check if table is already occupied by a different active order
      final occupiedByOther = _activeOrders.where((o) {
        if (!o.isOpen || o.orderType != OrderType.dineIn || o.id == _currentActiveOrderId) {
          return false;
        }
        if (o.tableDisplay != null && o.tableDisplay!.trim().isNotEmpty) {
          final curTbl = _selectedTable!.tableName.trim().toLowerCase();
          final ordTbl = o.tableDisplay!.trim().toLowerCase();
          if (curTbl == ordTbl) return true;
          if (curTbl.replaceAll('table ', 't') == ordTbl.replaceAll('table ', 't')) return true;
          if (ordTbl.contains(curTbl)) return true;
        }
        return false;
      }).firstOrNull;

      if (occupiedByOther != null) {
        _errorMessage =
            'Table ${_selectedTable!.tableName} is currently occupied by Order #${occupiedByOther.displayOrderNumber}. Please select another table or edit that order.';
        notifyListeners();
        return false;
      }

      // Live remote check if online: avoid race condition if another staff just claimed this table
      if (OfflineSyncService().isOnline && hasSupabaseClient) {
        try {
          final curTbl = _selectedTable!.tableName.trim();
          final shortTbl = curTbl.toLowerCase().replaceAll('table ', 't');

          // Direct check on dining_tables
          final tblCheck = await _supabase
              .from('dining_tables')
              .select('status')
              .eq('table_name', curTbl)
              .maybeSingle()
              .timeout(const Duration(seconds: 2));
          if (tblCheck != null && tblCheck['status'] == 'OCCUPIED' && _currentActiveOrderId == null) {
            _errorMessage = 'Table $curTbl is currently OCCUPIED! Please select another table.';
            await loadTables();
            await loadActiveOrders();
            notifyListeners();
            return false;
          }

          // Direct check on orders
          final remoteConflict = await _supabase
              .from('orders')
              .select('id, order_number, table_display')
              .eq('status', 'OPEN')
              .neq('id', _currentActiveOrderId ?? '00000000-0000-0000-0000-000000000000')
              .or('table_display.ilike.$curTbl,table_display.ilike.$shortTbl')
              .maybeSingle()
              .timeout(const Duration(seconds: 2));

          if (remoteConflict != null) {
            final conflictNum = remoteConflict['order_number'] ?? 'active order';
            _errorMessage =
                'Table $curTbl was just occupied by Order #$conflictNum! Please select another table.';
            await loadActiveOrders();
            await loadTables();
            notifyListeners();
            return false;
          }
        } catch (_) {}
      }
    }

    final phone = customerPhoneController.text.trim();
    if (phone.isNotEmpty && !RegExp(r'^\d{10}$').hasMatch(phone)) {
      _errorMessage = 'Customer Phone must be exactly 10 digits.';
      notifyListeners();
      return false;
    }

    if (_orderType == OrderType.delivery) {
      if (customerNameController.text.trim().isEmpty) {
        _errorMessage = 'Customer Name is required for Delivery orders.';
        notifyListeners();
        return false;
      }
      if (!RegExp(r'^\d{10}$').hasMatch(phone)) {
        _errorMessage = 'Customer Phone must be exactly 10 digits for Delivery orders.';
        notifyListeners();
        return false;
      }
      if (deliveryAddressController.text.trim().isEmpty) {
        _errorMessage = 'Delivery Address / Location is required for Delivery orders.';
        notifyListeners();
        return false;
      }
    }

    _isSavingOrder = true;
    try {
      _isLoading = true;
      notifyListeners();

      final effectiveParcelCharge = _orderType == OrderType.parcel ? _parcelCharge : 0.0;
      final effectiveNotes = deliveryNotesController.text.trim().isEmpty ? null : deliveryNotesController.text.trim();

      final orderId = _currentActiveOrderId ?? UuidUtil.newUuid();
      final bool isNewOrderNumber = _currentActiveOrderNumber == null;
      final orderNumber = _currentActiveOrderNumber ?? await OfflineSyncService().generateOfflineBillNumber(
        knownOrders: _activeOrders,
        knownBills: _recentBills,
        commitSequence: false, // Phase 5: Don't advance counter until write to disk succeeds
      );

      _currentActiveOrderId = orderId;
      _currentActiveOrderNumber = orderNumber;

      // Find existing order snapshot before this save to calculate accurate KOT delta:
      final existingOrder = _activeOrders.where((o) => o.id == orderId).firstOrNull ??
          LocalStorageService().getOrders().where((o) => o.id == orderId).firstOrNull;

      final List<OrderItem> kotDeltaItems = [];
      final List<OrderItem> kotCancelledItems = [];
      bool isRunningOrder = existingOrder != null;

      for (final cartItem in _cart) {
        int previousQty = 0;
        if (existingOrder != null) {
          final match = existingOrder.items.where((i) {
            final sameProduct = (i.productId != null && cartItem.productId != null && i.productId == cartItem.productId) ||
                (i.productName.trim().toLowerCase() == cartItem.productName.trim().toLowerCase());
            final sameNotes = (i.notes ?? '').trim() == (cartItem.notes ?? '').trim();
            return sameProduct && sameNotes;
          }).firstOrNull;
          if (match != null) {
            previousQty = match.printedQuantity > 0 ? match.printedQuantity : match.quantity;
          }
        } else if (cartItem.printedQuantity > 0) {
          previousQty = cartItem.printedQuantity;
        }

        final deltaQty = cartItem.quantity - previousQty;
        if (deltaQty > 0) {
          kotDeltaItems.add(cartItem.copyWith(
            quantity: deltaQty,
          ));
        } else if (deltaQty < 0) {
          kotCancelledItems.add(cartItem.copyWith(
            quantity: deltaQty.abs(),
          ));
        }
      }

      // Check for items in existing order that were completely removed from cart
      if (existingOrder != null) {
        for (final prevItem in existingOrder.items) {
          final stillInCart = _cart.any((i) {
            final sameProduct = (i.productId != null && prevItem.productId != null && i.productId == prevItem.productId) ||
                (i.productName.trim().toLowerCase() == prevItem.productName.trim().toLowerCase());
            final sameNotes = (i.notes ?? '').trim() == (prevItem.notes ?? '').trim();
            return sameProduct && sameNotes;
          });
          if (!stillInCart) {
            final prevQty = prevItem.printedQuantity > 0 ? prevItem.printedQuantity : prevItem.quantity;
            if (prevQty > 0) {
              kotCancelledItems.add(prevItem.copyWith(quantity: prevQty));
            }
          }
        }
      }

      // Update printedQuantity and minQuantity for all items to match current quantity
      final updatedCartItems = _cart.map((i) {
        return i.copyWith(
          printedQuantity: i.quantity,
          minQuantity: i.quantity,
        );
      }).toList();

      final now = DateTime.now();
      final localOrder = OrderModel(
        id: orderId,
        orderNumber: orderNumber,
        orderType: _orderType,
        status: 'OPEN',
        customerName: customerNameController.text.trim().isEmpty ? null : customerNameController.text.trim().toLowerCase(),
        customerPhone: customerPhoneController.text.trim().isEmpty ? null : customerPhoneController.text.trim(),
        deliveryAddress: deliveryAddressController.text.trim().isEmpty ? null : deliveryAddressController.text.trim(),
        deliveryNotes: effectiveNotes,
        subtotal: subtotal,
        discount: _discount,
        tax: _tax,
        parcelCharge: effectiveParcelCharge,
        totalAmount: totalAmount,
        createdBy: _supabase.auth.currentUser?.id,
        createdAt: now,
        items: updatedCartItems,
        tableDisplay: _orderType == OrderType.dineIn ? _selectedTable?.tableName : null,
      );

      // 1. For Dine-In when online: Synchronously claim the table on Supabase FIRST!
      // This guarantees atomic serialization so if another staff claims the table simultaneously,
      // this device will be rejected BEFORE we clear the cart or commit sequences!
      if (_orderType == OrderType.dineIn && OfflineSyncService().isOnline && hasSupabaseClient) {
        try {
          await _syncOrderToRemote(localOrder);
        } catch (e) {
          final errStr = e.toString();
          // DO NOT clear cart! Keep cart completely intact with all selected items and table.
          // DO NOT clear _currentActiveOrderNumber so the generated sequence number is NOT wasted and will be reused.
          await loadActiveOrders();
          await loadTables();

          if (errStr.contains('TABLE_ALREADY_OCCUPIED')) {
            final match = RegExp(r'TABLE_ALREADY_OCCUPIED:\s*([^\n]+)').firstMatch(errStr);
            _errorMessage = match != null
                ? match.group(1)
                : 'Table ${_selectedTable?.tableName ?? ""} was just occupied by another order! Please choose another table.';
          } else if (errStr.contains('idx_unique_active_dine_in_table') ||
              errStr.contains('duplicate key value') ||
              errStr.contains('unique constraint')) {
            _errorMessage = 'Table ${_selectedTable?.tableName ?? ""} is already occupied by an active order! Please select a different table.';
          } else {
            _errorMessage = 'Could not save table order: $errStr';
          }
          _isLoading = false;
          _isSavingOrder = false;
          notifyListeners();
          return false;
        }
      }

      // 2. Commit the assigned sequence now that the order successfully committed:
      if (isNewOrderNumber) {
        final parts = orderNumber.split('-');
        if (parts.length >= 2) {
          final seq = int.tryParse(parts[1]);
          if (seq != null) {
            await OfflineSyncService().commitBillSequence(seq);
          }
        }
      }

      // 3. Save to in-memory active orders & local storage
      _activeOrders.removeWhere((o) => o.id == orderId);
      _activeOrders.insert(0, localOrder);
      LocalStorageService().upsertOrder(localOrder);

      // 4. Synchronize table occupancy in local system
      if (_orderType == OrderType.dineIn && _selectedTable != null) {
        syncTableOccupancyFromActiveOrders();
      }

      // 5. Reset cart only after order save is 100% confirmed
      if (resetCart) {
        _clearCartInternal();
        _currentActiveOrderId = null;
        _currentActiveOrderNumber = null;
        _currentActiveSessionId = null;
        _selectedTable = null;
      } else {
        _cart.clear();
        _cart.addAll(updatedCartItems);
      }

      _isLoading = false;
      _errorMessage = null;
      notifyListeners();

      // 4. Synchronously enqueue SAVE_ORDER to disk BEFORE returning so an order number
      // can never be committed without its order payload safely persisted for sync.
      // OfflineSyncService().enqueue() automatically triggers drainQueue() when online.
      await _enqueueOrderSync(localOrder);

      // 5. Automatically send Kitchen Order Ticket (KOT) directly if KOT printer is assigned
      if (PrinterService().hasKotPrinter) {
        // 5a. New / increased items to cook
        if (kotDeltaItems.isNotEmpty) {
          scheduleMicrotask(() async {
            try {
              await PrinterService().printKot(
                localOrder,
                deltaItems: kotDeltaItems,
                isRunningOrder: isRunningOrder,
              );
            } catch (e) {
              debugPrint('[PosProvider] Auto KOT print warning: $e');
            }
          });
        }
        // 5b. Cancelled / reduced items to STOP cooking
        if (kotCancelledItems.isNotEmpty) {
          scheduleMicrotask(() async {
            try {
              await PrinterService().printKotItemCancellation(
                localOrder,
                cancelledItems: kotCancelledItems,
              );
            } catch (e) {
              debugPrint('[PosProvider] Auto KOT item cancellation warning: $e');
            }
          });
        }
      }

      return true;
    } catch (e) {
      _errorMessage = 'Failed to save order: $e';
      _isLoading = false;
      notifyListeners();
      return false;
    } finally {
      _isSavingOrder = false;
    }
  }

  /// Cancels an open order: frees the table, removes from active orders, and updates Supabase
  Future<bool> cancelOrder(OrderModel order) async {
    try {
      _isLoading = true;
      notifyListeners();

      // 1. Find and free the associated dining table
      DiningTable? targetTable;
      if (order.orderType == OrderType.dineIn) {
        targetTable = _tables.where((t) {
          if (order.tableDisplay != null && order.tableDisplay!.isNotEmpty) {
            final oTbl = order.tableDisplay!.trim().toLowerCase();
            final tName = t.tableName.trim().toLowerCase();
            if (oTbl == tName || oTbl.contains(tName)) return true;
          }
          return t.activeOrderId == order.id;
        }).firstOrNull;
      }

      // Free table locally
      if (targetTable != null) {
        final tIdx = _tables.indexWhere((t) => t.id == targetTable!.id);
        if (tIdx >= 0) {
          _tables[tIdx] = _tables[tIdx].copyWith(
            status: 'AVAILABLE',
            activeOrderId: null,
            activeOrderNumber: null,
            activeOrderTotal: null,
            activeSessionId: null,
          );
        }
      }

      // 2. Create or update cancelled bill so bill numbers are never skipped in Daily Sales
      final foundBill = _recentBills.where((b) => b.orderId == order.id).firstOrNull ??
          _cloudBills.where((b) => b.orderId == order.id).firstOrNull ??
          LocalStorageService().getBills().where((b) => b.orderId == order.id).firstOrNull;

      final billId = foundBill?.id ?? UuidUtil.newUuid();
      final bNum = (foundBill?.billNumber != null && foundBill!.billNumber.isNotEmpty)
          ? foundBill.billNumber
          : (order.orderNumber.trim().isNotEmpty
              ? Bill.formatBillNumber(order.orderNumber, order.createdAt)
              : await OfflineSyncService().generateOfflineBillNumber(
                  knownBills: _recentBills,
                  knownOrders: _activeOrders,
                ));

      final cutoff = computeBusinessDayCutoff(order.createdAt);
      final bizDateStr =
          '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

      final cancelledBill = Bill(
        id: billId,
        billNumber: bNum,
        orderId: order.id,
        orderNumber: order.orderNumber,
        orderType: order.orderType.displayName,
        subtotal: order.subtotal,
        discount: order.discount,
        tax: order.tax,
        parcelCharge: order.orderType == OrderType.parcel ? order.parcelCharge : 0.0,
        totalAmount: order.totalAmount,
        paidAmount: 0.0,
        cashAmount: 0.0,
        upiAmount: 0.0,
        businessDate: bizDateStr,
        currentVersion: foundBill?.currentVersion ?? 1,
        status: 'CANCELLED',
        paymentMethod: 'CANCELLED',
        paymentStatus: 'CANCELLED',
        tableDisplay: order.tableDisplay,
        customerName: order.customerName,
        customerPhone: order.customerPhone,
        deliveryAddress: order.deliveryAddress,
        deliveryNotes: order.deliveryNotes,
        createdBy: foundBill?.createdBy ?? order.createdBy ?? _authUserId ?? _supabase.auth.currentUser?.id,
        createdAt: foundBill?.createdAt ?? order.createdAt,
        printedAt: foundBill?.printedAt ?? order.createdAt,
        items: (foundBill != null && foundBill.items.isNotEmpty)
            ? foundBill.items
            : order.items
                .map((i) => BillItem(
                      id: UuidUtil.newUuid(),
                      billId: billId,
                      shopId: i.shopId,
                      shopName: i.shopName,
                      productId: i.productId,
                      productName: i.productName,
                      quantity: i.quantity,
                      unitPrice: i.unitPrice,
                      subtotal: i.subtotal,
                    ))
                .toList(),
      );

      // Step 1: Secure disk write first before updating in-memory state or active orders
      await LocalStorageService().upsertBill(cancelledBill);

      // Step 2: ONLY AFTER disk write succeeds, update in-memory bills
      _recentBills.removeWhere((b) => b.orderId == order.id || b.id == billId);
      _recentBills.insert(0, cancelledBill);

      _cloudBills.removeWhere((b) => b.orderId == order.id || b.id == billId);
      _cloudBills.insert(0, cancelledBill);

      // Step 3: Remove order from active orders and mark terminal
      _activeOrders.removeWhere((o) => o.id == order.id);
      LocalStorageService().markOrderTerminal(order.id);
      LocalStorageService().deleteOrder(order.id);

      // If POS was drafting this order, clear cart
      if (_currentActiveOrderId == order.id) {
        _clearCartInternal();
        _currentActiveOrderId = null;
        _currentActiveOrderNumber = null;
        _currentActiveSessionId = null;
        _selectedTable = null;
      }

      syncTableOccupancyFromActiveOrders();
      LocalStorageService().saveTables(_tables);

      // 4. Update Supabase
      if (OfflineSyncService().isOnline && hasSupabaseClient) {
        try {
          await _supabase.from('orders').update({
            'status': 'CANCELLED',
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          }).eq('id', order.id).timeout(const Duration(seconds: 4));

          if (targetTable != null) {
            await _supabase.from('dining_tables').update({
              'status': 'AVAILABLE',
            }).eq('id', targetTable.id).timeout(const Duration(seconds: 4));
          } else if (order.tableDisplay != null && order.tableDisplay!.isNotEmpty) {
            await _supabase.from('dining_tables').update({
              'status': 'AVAILABLE',
            }).ilike('table_name', order.tableDisplay!).timeout(const Duration(seconds: 4));
          }

          final synced = await _syncBillToRemote(cancelledBill);
          if (!synced) {
            OfflineSyncService().enqueue('CANCEL_ORDER', {
              'order_id': order.id,
              'table_id': targetTable?.id,
              'bill': cancelledBill.toJson(),
            });
          }
        } catch (e) {
          debugPrint('[PosProvider] cancelOrder remote error: $e');
          OfflineSyncService().enqueue('CANCEL_ORDER', {
            'order_id': order.id,
            'table_id': targetTable?.id,
            'bill': cancelledBill.toJson(),
          });
        }
      } else {
        OfflineSyncService().enqueue('CANCEL_ORDER', {
          'order_id': order.id,
          'table_id': targetTable?.id,
          'bill': cancelledBill.toJson(),
        });
      }

      // 5. Automatically send Cancellation KOT to Kitchen so kitchen immediately stops preparing
      if (PrinterService().hasKotPrinter && order.items.isNotEmpty) {
        scheduleMicrotask(() async {
          try {
            await PrinterService().printKotCancellation(order);
          } catch (e) {
            debugPrint('[PosProvider] Auto Cancellation KOT print error: $e');
          }
        });
      }

      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[PosProvider] cancelOrder error: $e');
      _errorMessage = 'Failed to cancel order: $e';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Closes an order in Active Orders: explicitly pushes to Supabase, frees table, and moves bill to Payments
  Future<bool> closeOrder(OrderModel order, {String? billedBy}) async {
    if (_closingOrderIds.contains(order.id)) return false;
    _closingOrderIds.add(order.id);
    try {
      final now = DateTime.now();
      final nowUtcStr = now.toUtc().toIso8601String();

      // Find the dining table associated with this order (if Dine In)
      DiningTable? targetTable;
      if (order.orderType == OrderType.dineIn) {
        targetTable = _tables.where((t) {
          if (order.tableDisplay != null && order.tableDisplay!.isNotEmpty) {
            final oTbl = order.tableDisplay!.trim().toLowerCase();
            final tName = t.tableName.trim().toLowerCase();
            if (oTbl == tName || oTbl.contains(tName)) return true;
          }
          return t.activeOrderId == order.id;
        }).firstOrNull;
      }

      // Ensure Bill exists with format DDMM-001
      Bill finalBill;
      final foundBill = _recentBills.where((b) => b.orderId == order.id).firstOrNull ??
          LocalStorageService().getBills().where((b) => b.orderId == order.id).firstOrNull;

      if (foundBill != null) {
        finalBill = foundBill;
      } else {
        String bNum = '';
        if (order.orderNumber.trim().isNotEmpty) {
          final candidate = Bill.formatBillNumber(order.orderNumber, order.createdAt);
          final isCandidateTaken = _recentBills.any((b) => b.billNumber == candidate && b.orderId != order.id) ||
              LocalStorageService().getBills().any((b) => b.billNumber == candidate && b.orderId != order.id);
          if (!isCandidateTaken) {
            bNum = candidate;
          }
        }
        if (bNum.isEmpty) {
          bNum = await OfflineSyncService().generateOfflineBillNumber(
            knownBills: _recentBills,
            knownOrders: _activeOrders,
          );
        }
        final billId = UuidUtil.newUuid();
        final effectiveParcelCharge = order.orderType == OrderType.parcel ? order.parcelCharge : 0.0;

        // Safety Net: Guard against empty items if order had a non-zero total
        var effectiveItems = order.items;
        if (effectiveItems.isEmpty && order.totalAmount > 0) {
          final localMatch = _activeOrders.where((a) => a.id == order.id && a.items.isNotEmpty).firstOrNull ??
              LocalStorageService().getOrders().where((o) => o.id == order.id && o.items.isNotEmpty).firstOrNull;
          if (localMatch != null && localMatch.items.isNotEmpty) {
            effectiveItems = localMatch.items;
          } else if (hasSupabaseClient && OfflineSyncService().isOnline) {
            try {
              final itmsResp = await _supabase
                  .from('order_items')
                  .select('*')
                  .eq('order_id', order.id)
                  .timeout(const Duration(seconds: 3));
              if (itmsResp.isNotEmpty) {
                effectiveItems = (itmsResp as List)
                    .map((it) => OrderItem.fromJson(Map<String, dynamic>.from(it)))
                    .toList();
              }
            } catch (_) {}
          }
        }

        final cutoff = computeBusinessDayCutoff(now);
        final bizDateStr =
            '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

        finalBill = Bill(
          id: billId,
          billNumber: bNum,
          orderId: order.id,
          orderNumber: order.orderNumber,
          orderType: order.orderType.displayName,
          subtotal: order.subtotal,
          discount: order.discount,
          tax: order.tax,
          parcelCharge: effectiveParcelCharge,
          totalAmount: order.totalAmount,
          paidAmount: 0.0,
          businessDate: bizDateStr,
          currentVersion: 1,
          status: 'PRINTED',
          paymentMethod: 'PENDING',
          paymentStatus: 'UNPAID',
          tableDisplay: order.tableDisplay,
          customerName: order.customerName,
          customerPhone: order.customerPhone,
          deliveryAddress: order.deliveryAddress,
          deliveryNotes: order.deliveryNotes,
          createdBy: order.createdBy ?? _authUserId ?? _supabase.auth.currentUser?.id,
          createdAt: now,
          items: effectiveItems
              .map((i) => BillItem(
                    id: UuidUtil.newUuid(),
                    billId: billId,
                    shopId: i.shopId,
                    shopName: i.shopName,
                    productId: i.productId,
                    productName: i.productName,
                    quantity: i.quantity,
                    unitPrice: i.unitPrice,
                    subtotal: i.subtotal,
                  ))
              .toList(),
        );
      }

      // Step 1: Secure the Bill on local disk first
      await LocalStorageService().upsertBill(finalBill);

      // Step 2: Guaranteed Offline-First: Enqueue CLOSE_ORDER before order is deleted locally
      await OfflineSyncService().enqueue('CLOSE_ORDER', {
        'order_id': order.id,
        'status': 'COMPLETED',
        'bill': finalBill.toJson(),
      });

      // Step 3: ONLY AFTER disk & queue write succeeds, update in-memory bills (prevents ghost bills in Payments)
      _recentBills.removeWhere((b) => b.orderId == order.id || b.id == finalBill.id);
      _recentBills.insert(0, finalBill);
      _cloudBills.removeWhere((b) => b.orderId == order.id || b.id == finalBill.id);
      _cloudBills.insert(0, finalBill);

      // Step 4: ONLY AFTER bill is securely saved and enqueued, mark order completed & remove from active orders
      _activeOrders.removeWhere((o) => o.id == order.id);
      final closedOrder = order.copyWith(status: 'COMPLETED', completedAt: now);
      LocalStorageService().markOrderTerminal(order.id);
      await LocalStorageService().removeOrder(order.id);

      // If POS terminal was drafting or viewing this closed order, reset active order reference & cart
      final isMatchingOrderNum = _currentActiveOrderNumber != null && (
        _currentActiveOrderNumber == order.orderNumber ||
        _currentActiveOrderNumber == order.displayOrderNumber ||
        _currentActiveOrderNumber!.endsWith(order.displayOrderNumber) ||
        order.orderNumber.endsWith(_currentActiveOrderNumber!)
      );
      if (_currentActiveOrderId == order.id || isMatchingOrderNum) {
        _clearCartInternal();
        _currentActiveOrderId = null;
        _currentActiveOrderNumber = null;
        _currentActiveSessionId = null;
        _selectedTable = null;
      }

      // Free table in memory
      if (targetTable != null) {
        final tIdx = _tables.indexWhere((t) => t.id == targetTable!.id);
        if (tIdx >= 0) {
          _tables[tIdx] = _tables[tIdx].copyWith(
            status: 'AVAILABLE',
            activeOrderId: null,
            activeSessionId: null,
          );
        }
      }
      syncTableOccupancyFromActiveOrders();
      await LocalStorageService().saveTables(_tables);

      _isLoading = false;
      _errorMessage = null;
      notifyListeners();

      // Step 4: Background Cloud Sync: Ensure order exists, sync bill, free table in Supabase
      scheduleMicrotask(() async {
        if (!OfflineSyncService().isOnline || !hasSupabaseClient) return;
        try {
          // Always ensure the parent order header exists in Supabase so the bills table foreign key succeeds!
          await _ensureOrderHeaderInSupabase(closedOrder, nowUtcStr);

          // Now push the bill to Supabase
          final billSynced = await _syncBillToRemote(finalBill);
          if (!billSynced) {
            AppLogger.info('[PosProvider] _syncBillToRemote returned false in closeOrder background sync; sync queue will retry.');
          }

          if (order.orderType == OrderType.delivery) {
            try {
              await _syncOrderToRemote(closedOrder);
            } catch (_) {}
          } else {
            try {
              if (targetTable != null) {
                await _supabase.from('dining_tables').update({
                  'status': 'AVAILABLE',
                }).eq('id', targetTable.id).timeout(const Duration(seconds: 3));
              } else if (order.tableDisplay != null && order.tableDisplay!.isNotEmpty) {
                await _supabase.from('dining_tables').update({
                  'status': 'AVAILABLE',
                }).ilike('table_name', order.tableDisplay!).timeout(const Duration(seconds: 3));
              }
            } catch (_) {}
          }
        } catch (e) {
          AppLogger.error('[PosProvider] closeOrder background cloud sync warning: $e');
        }
      });

      // Automatically print customer bill directly if a bill printer is assigned
      if (PrinterService().hasBillPrinter) {
        scheduleMicrotask(() async {
          try {
            final resolvedBill = _recentBills.where((b) => b.id == finalBill.id || b.orderId == order.id).firstOrNull ??
                LocalStorageService().getBills().where((b) => b.id == finalBill.id || b.orderId == order.id).firstOrNull ??
                finalBill;
            await PrinterService().printBill(resolvedBill);
          } catch (e) {
            debugPrint('[PosProvider] Auto Bill print warning: $e');
          }
        });
      }

      // Automatically send customer bill directly to WhatsApp if enabled and customer phone exists
      if (WhatsAppSettingsService().isBillingEnabled) {
        final phone = (finalBill.customerPhone ?? order.customerPhone ?? '').trim();
        if (phone.isNotEmpty && phone.length >= 10) {
          scheduleMicrotask(() async {
            try {
              final resolvedBill = _recentBills.where((b) => b.id == finalBill.id || b.orderId == order.id).firstOrNull ??
                  LocalStorageService().getBills().where((b) => b.id == finalBill.id || b.orderId == order.id).firstOrNull ??
                  finalBill;
              await WhatsAppBillingService().sendBill(
                bill: resolvedBill,
                phone: phone,
                billedBy: billedBy,
              );
            } catch (e) {
              debugPrint('[PosProvider] Auto WhatsApp bill send warning: $e');
            }
          });
        }
      }

      return true;
    } catch (e) {
      AppLogger.error('[PosProvider] closeOrder error: $e');
      _errorMessage = 'Could not close order: $e';
      _isLoading = false;
      notifyListeners();
      return false;
    } finally {
      _closingOrderIds.remove(order.id);
    }
  }

  Future<void> _ensureOrderHeaderInSupabase(OrderModel order, String nowUtcStr) async {
    final cutoff = computeBusinessDayCutoff(order.createdAt);
    final bizDateStr =
        '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

    final ordPayload = <String, dynamic>{
      'id': order.id,
      'order_number': order.orderNumber,
      'order_type': order.orderType.dbValue,
      'status': 'COMPLETED',
      'completed_at': (order.completedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'business_date': bizDateStr,
      'subtotal': order.subtotal,
      'discount': order.discount,
      'tax': order.tax,
      'total_amount': order.totalAmount,
      'updated_at': nowUtcStr,
    };
    if (order.tableDisplay != null && order.tableDisplay!.isNotEmpty) {
      ordPayload['table_display'] = order.tableDisplay;
    }
    if (order.customerName != null && order.customerName!.isNotEmpty) {
      ordPayload['customer_name'] = order.customerName;
    }
    if (order.customerPhone != null && order.customerPhone!.isNotEmpty) {
      ordPayload['customer_phone'] = order.customerPhone;
    }
    if (order.deliveryAddress != null && order.deliveryAddress!.isNotEmpty) {
      ordPayload['delivery_address'] = order.deliveryAddress;
    }
    if (order.deliveryNotes != null && order.deliveryNotes!.isNotEmpty) {
      ordPayload['delivery_notes'] = order.deliveryNotes;
    }

    await _supabase.from('orders').upsert(ordPayload, onConflict: 'id').timeout(const Duration(seconds: 4));
  }

  /// Returns active orders partitioned for the logged in staff / terminal.
  /// Admin can see all active orders.
  List<OrderModel> getActiveOrdersForUser({String? userId, String? terminalPrefix, bool isAdmin = false}) {
    if (isAdmin || _authIsAdmin) return List.unmodifiable(_activeOrders);
    final targetUid = userId ?? _authUserId;
    final targetPrefix = (terminalPrefix ?? _authTerminalPrefix)?.toUpperCase();
    final staffFloor = _authAssignedFloor;

    return List.unmodifiable(_activeOrders.where((o) {
      // 1. Order created by this user
      if (targetUid != null && o.createdBy != null && o.createdBy == targetUid) return true;
      // 2. Order matching this staff's terminal prefix
      if (targetPrefix != null && targetPrefix.isNotEmpty && o.orderNumber.toUpperCase().contains('-$targetPrefix')) return true;
      // 3. Any active OPEN Dine-In order on this staff's assigned floor (enables multi-staff collaboration on running tables!)
      if (o.isOpen && o.orderType == OrderType.dineIn && o.tableDisplay != null && o.tableDisplay!.isNotEmpty) {
        if (staffFloor == null ||
            staffFloor.trim().isEmpty ||
            staffFloor.trim().toLowerCase() == 'all' ||
            staffFloor.trim().toLowerCase() == 'all floors') {
          return true;
        }
        final tbl = _tables.where((t) {
          final tName = t.tableName.trim().toLowerCase();
          final oTbl = o.tableDisplay!.trim().toLowerCase();
          return tName == oTbl || tName == oTbl.replaceAll('table ', 't') || tName.replaceAll('table ', 't') == oTbl;
        }).firstOrNull;
        if (tbl != null && tbl.floor.trim().toLowerCase() == staffFloor.trim().toLowerCase()) {
          return true;
        }
      }
      return false;
    }));
  }

  /// Returns dining tables partitioned by the logged-in staff member's assigned floor.
  /// Admin can view all tables across all floors.
  List<DiningTable> getTablesForUser({String? assignedFloor, bool isAdmin = false}) {
    if (isAdmin || _authIsAdmin) return List.unmodifiable(_tables);
    final floor = assignedFloor ?? _authAssignedFloor;
    if (floor == null ||
        floor.trim().isEmpty ||
        floor.trim().toLowerCase() == 'all' ||
        floor.trim().toLowerCase() == 'all floors') {
      return List.unmodifiable(_tables);
    }
    final filtered = _tables.where((t) => t.floor.trim().toLowerCase() == floor.trim().toLowerCase()).toList();
    return List.unmodifiable(filtered.isNotEmpty ? filtered : _tables);
  }

  /// Admin method: Update a dining table's assigned floor
  Future<bool> updateTableFloor(String tableId, String newFloor) async {
    final idx = _tables.indexWhere((t) => t.id == tableId);
    if (idx < 0) return false;
    _tables[idx] = _tables[idx].copyWith(floor: newFloor);
    notifyListeners();
    await LocalStorageService().saveTables(_tables);
    if (OfflineSyncService().isOnline && hasSupabaseClient) {
      try {
        await _supabase
            .from('dining_tables')
            .update({'floor': newFloor})
            .eq('id', tableId)
            .timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    return true;
  }

  /// Determines if a bill belongs to the specified/current staff or terminal.
  /// Always returns true for Administrator or Cashier staff with Payments permission.
  bool isBillForUser(Bill b, {String? userId, String? terminalPrefix, bool isAdmin = false, bool canSettleBills = false}) {
    if (isAdmin || _authIsAdmin || canSettleBills || _authCanSettleBills) return true;
    final uid = userId ?? _authUserId;
    final term = (terminalPrefix ?? _authTerminalPrefix)?.toUpperCase();

    // 1. Direct creator UUID match (highest fidelity)
    if (uid != null && uid.isNotEmpty && b.createdBy != null && b.createdBy == uid) {
      return true;
    }

    // 2. Terminal identifier match (e.g. '1411-A001' belongs to terminal 'A')
    if (term != null && term.isNotEmpty) {
      if (b.billNumber.toUpperCase().contains('-$term')) return true;
      if (b.orderNumber != null && b.orderNumber!.toUpperCase().contains('-$term')) return true;
    }

    // If no credentials supplied at all, fallback to true
    if ((uid == null || uid.isEmpty) && (term == null || term.isEmpty)) {
      return true;
    }

    return false;
  }

  /// Returns today's bills partitioned for the logged in staff / terminal.
  List<Bill> getTodayBillsForUser({String? userId, String? terminalPrefix, bool isAdmin = false, bool canSettleBills = false}) {
    return todayBills
        .where((b) => isBillForUser(b, userId: userId, terminalPrefix: terminalPrefix, isAdmin: isAdmin, canSettleBills: canSettleBills))
        .toList();
  }

  /// Returns unpaid bills partitioned for the logged in staff / terminal.
  List<Bill> getUnpaidBillsForUser({String? userId, String? terminalPrefix, bool isAdmin = false, bool canSettleBills = false}) {
    return unpaidBills
        .where((b) => isBillForUser(b, userId: userId, terminalPrefix: terminalPrefix, isAdmin: isAdmin, canSettleBills: canSettleBills))
        .toList();
  }

  /// Returns paid bills partitioned for the logged in staff / terminal.
  List<Bill> getPaidBillsForUser({String? userId, String? terminalPrefix, bool isAdmin = false, bool canSettleBills = false}) {
    return paidBills
        .where((b) => isBillForUser(b, userId: userId, terminalPrefix: terminalPrefix, isAdmin: isAdmin, canSettleBills: canSettleBills))
        .toList();
  }

  Future<bool> _syncBillToRemote(Bill bill) async {
    try {
      if (!OfflineSyncService().isOnline || !hasSupabaseClient) return false;
      final cutoff = computeBusinessDayCutoff(bill.createdAt);
      final bizDateStr = '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

      double cashAmt = bill.cashAmount;
      double upiAmt = bill.upiAmount;
      if (cashAmt == 0.0 && upiAmt == 0.0 && bill.paidAmount > 0) {
        final pm = bill.paymentMethod.toUpperCase();
        if (pm == 'SPLIT') {
          cashAmt = bill.splitCashAmount;
          upiAmt = bill.splitGPayAmount;
        } else if (pm == 'UPI' || pm == 'GPAY' || pm == 'CARD') {
          upiAmt = bill.paidAmount;
        } else {
          cashAmt = bill.paidAmount;
        }
      }

      String effectiveBillId = bill.id;
      String effectiveBillNumber = bill.billNumber;

      final billUpsertData = <String, dynamic>{
        'id': effectiveBillId,
        'bill_number': effectiveBillNumber,
        'order_id': bill.orderId.isNotEmpty ? bill.orderId : null,
        'business_date': bizDateStr,
        'subtotal': bill.subtotal,
        'discount': bill.discount,
        'tax': bill.tax,
        'total_amount': bill.totalAmount,
        'paid_amount': bill.paidAmount,
        'cash_amount': cashAmt,
        'upi_amount': upiAmt,
        'status': bill.status,
        'payment_status': bill.paymentStatus,
        'payment_method': bill.paymentMethod == 'GPAY' ? 'UPI' : bill.paymentMethod,
        if ((bill.createdBy ?? _supabase.auth.currentUser?.id) != null)
          'created_by': bill.createdBy ?? _supabase.auth.currentUser?.id,
        'created_at': bill.createdAt.toUtc().toIso8601String(),
        'printed_at': (bill.printedAt ?? bill.createdAt).toUtc().toIso8601String(),
      };

      try {
        await _supabase.from('bills').upsert(billUpsertData, onConflict: 'id').timeout(const Duration(seconds: 4));
      } catch (e) {
        final errStr = e.toString().toLowerCase();
        if ((errStr.contains('23503') || errStr.contains('foreign key') || errStr.contains('bills_order_id_fkey')) && bill.orderId.isNotEmpty) {
          // Foreign key auto-recovery: If parent order does not exist in orders table, create it and retry
          try {
            final ordType = OrderTypeExtension.resolveDbOrderType(bill.orderType);
            await _supabase.from('orders').upsert({
              'id': bill.orderId,
              'order_number': bill.orderNumber ?? bill.billNumber,
              'order_type': ordType,
              'status': 'COMPLETED',
              'total_amount': bill.totalAmount,
              'subtotal': bill.subtotal,
              'created_at': bill.createdAt.toUtc().toIso8601String(),
              'completed_at': (bill.printedAt ?? bill.createdAt).toUtc().toIso8601String(),
            }, onConflict: 'id').timeout(const Duration(seconds: 4));
            await _supabase.from('bills').upsert(billUpsertData, onConflict: 'id').timeout(const Duration(seconds: 4));
          } catch (_) {
            rethrow;
          }
        } else if (errStr.contains('bills_order_id_key')) {
          // Bill already exists for this order in Supabase: adopt its ID and update it
          try {
            final existing = await _supabase
                .from('bills')
                .select('id, bill_number')
                .eq('order_id', bill.orderId)
                .maybeSingle()
                .timeout(const Duration(seconds: 3));
            if (existing != null && existing['id'] != null) {
              effectiveBillId = existing['id'] as String;
              if (existing['bill_number'] != null && existing['bill_number'].toString().isNotEmpty) {
                effectiveBillNumber = existing['bill_number'] as String;
              }
              billUpsertData['id'] = effectiveBillId;
              billUpsertData['bill_number'] = effectiveBillNumber;
              await _supabase.from('bills').upsert(billUpsertData, onConflict: 'id').timeout(const Duration(seconds: 3));
            }
          } catch (_) {
            rethrow;
          }
        } else if (errStr.contains('bills_bill_number_key') ||
            errStr.contains('bills_bill_number_business_date_key') ||
            errStr.contains('duplicate key value violates unique constraint')) {
          // Duplicate bill number: find highest sequential number for today and assign next
          try {
            final cutoffIso = cutoff.toUtc().toIso8601String();
            final existingBills = await _supabase
                .from('bills')
                .select('bill_number')
                .or('business_date.eq.$bizDateStr,created_at.gte.$cutoffIso')
                .timeout(const Duration(seconds: 4));
            int maxN = 0;
            String existingTerm = _authTerminalPrefix ?? '';
            for (final row in (existingBills as List)) {
              final bStr = row['bill_number']?.toString() ?? '';
              final parts = bStr.split('-');
              final numPart = parts.length > 1 ? parts.last : parts.first;
              final digits = numPart.replaceAll(RegExp(r'[^0-9]'), '');
              final n = int.tryParse(digits);
              if (n != null && n > maxN) {
                maxN = n;
                final letters = numPart.replaceAll(RegExp(r'[^A-Z]'), '');
                if (letters.isNotEmpty) existingTerm = letters;
              }
            }
            final now = bill.createdAt;
            final dd = now.day.toString().padLeft(2, '0');
            final mm = now.month.toString().padLeft(2, '0');
            effectiveBillNumber = '$dd$mm-$existingTerm${(maxN + 1).toString().padLeft(3, '0')}';
            billUpsertData['bill_number'] = effectiveBillNumber;
            await _supabase.from('bills').upsert(billUpsertData, onConflict: 'id').timeout(const Duration(seconds: 4));
          } catch (_) {
            rethrow;
          }
        } else {
          rethrow;
        }
      }

      if (bill.items.isNotEmpty) {
        // Clean up any previously inserted items for this bill before re-inserting, to prevent duplicate items
        try {
          await _supabase.from('bill_items').delete().eq('bill_id', effectiveBillId).timeout(const Duration(seconds: 4));
        } catch (_) {}

        final bItemsData = OfflineSyncService.sanitizeAndMergeBillItems(
          bill.items.map((i) => {
            'id': i.id,
            'shop_id': i.shopId,
            'product_id': i.productId,
            'product_name': i.productName,
            'quantity': i.quantity,
            'unit_price': i.unitPrice,
            'subtotal': i.subtotal,
          }),
          effectiveBillId,
        );
        await _supabase.from('bill_items').upsert(bItemsData, onConflict: 'id').timeout(const Duration(seconds: 4));
      }

      final persistedBill = (effectiveBillId != bill.id || effectiveBillNumber != bill.billNumber)
          ? bill.copyWith(id: effectiveBillId, billNumber: effectiveBillNumber)
          : bill;

      if (persistedBill.isPaid && persistedBill.remainingAmount <= 0) {
        LocalStorageService().deleteBill(persistedBill.id);
        if (persistedBill.orderId.isNotEmpty) {
          LocalStorageService().deleteBill(persistedBill.orderId);
        }
      } else {
        // Ensure unsettled bills are always preserved in local storage
        LocalStorageService().upsertBill(persistedBill);
      }
      return true;
    } catch (e) {
      debugPrint('[PosProvider] _syncBillToRemote error: $e');
      return false;
    }
  }

  Future<void> _syncOrderToRemote(OrderModel order) async {
    try {
      // Phase 2: Check current local state at send time (not the stale snapshot when scheduled)
      // Restrict COMPLETED rewrite strictly to orders that actually have a bill or queued close/payment!
      final hasBillLocally = _recentBills.any((b) => b.orderId == order.id) ||
          LocalStorageService().getBills().any((b) => b.orderId == order.id);
      final hasQueuedClose = OfflineSyncService().queue.any((q) =>
          (q['action'] == 'CLOSE_ORDER' || q['action'] == 'RECORD_PAYMENT') &&
          ((q['payload']?['order_id'] == order.id) ||
              ((q['payload']?['bill'] as Map?)?['order_id'] == order.id)));
      final hasQueuedCancel = OfflineSyncService().queue.any((q) =>
          q['action'] == 'CANCEL_ORDER' && q['payload']?['order_id'] == order.id);
      final latestLocalOrder = _activeOrders.where((o) => o.id == order.id).firstOrNull ??
          LocalStorageService().getOrders().where((o) => o.id == order.id).firstOrNull;
      final isLocallyCancelled = (latestLocalOrder?.status == 'CANCELLED') || hasQueuedCancel;

      String effectiveStatus = order.status;
      if (isLocallyCancelled) {
        effectiveStatus = 'CANCELLED';
      } else if (hasBillLocally || hasQueuedClose) {
        effectiveStatus = 'COMPLETED';
      } else if (latestLocalOrder != null) {
        effectiveStatus = latestLocalOrder.status;
      }

      if (!OfflineSyncService().isOnline || !hasSupabaseClient) {
        await _enqueueOrderSync(order.copyWith(status: effectiveStatus));
        return;
      }

      String? effectiveNotes = order.deliveryNotes;
      // Strip any legacy [TABLE:xxx] or [PARCEL:xxx] tags from delivery_notes — delivery_notes is only for real delivery notes
      if (effectiveNotes != null) {
        effectiveNotes = effectiveNotes
            .replaceAll(RegExp(r'\[TABLE:[^\]]+\]', caseSensitive: false), '')
            .replaceAll(RegExp(r'\[PARCEL(?::[0-9.]*)?\]', caseSensitive: false), '')
            .trim();
        if (effectiveNotes.isEmpty) effectiveNotes = null;
      }

      final cutoff = computeBusinessDayCutoff(order.createdAt);
      final bizDateStr =
          '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

      final orderData = {
        'id': order.id,
        'order_number': order.orderNumber,
        'order_type': order.orderType.dbValue,
        'status': effectiveStatus,
        if (effectiveStatus == 'COMPLETED')
          'completed_at': (order.completedAt ?? DateTime.now()).toUtc().toIso8601String(),
        'business_date': bizDateStr,
        'table_display': order.tableDisplay,
        'customer_name': order.customerName,
        'customer_phone': order.customerPhone,
        'delivery_address': order.deliveryAddress,
        'delivery_notes': effectiveNotes,
        'subtotal': order.subtotal,
        'discount': order.discount,
        'tax': order.tax,
        'total_amount': order.totalAmount,
        if ((order.createdBy ?? _supabase.auth.currentUser?.id) != null)
          'created_by': order.createdBy ?? _supabase.auth.currentUser?.id,
        'created_at': order.createdAt.toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      final itemsToInsert = order.items
          .map((item) {
            final pid = (item.productId != null &&
                    item.productId!.trim().isNotEmpty &&
                    !item.productId!.startsWith('CUSTOM'))
                ? item.productId!.trim()
                : null;
            final sid = (item.shopId.trim().isNotEmpty && item.shopId.length > 10)
                ? item.shopId.trim()
                : '11111111-1111-1111-1111-111111111101';
            return {
              'id': UuidUtil.newUuid(),
              'order_id': order.id,
              'shop_id': sid,
              'product_id': pid,
              'product_name': item.productName,
              'quantity': item.quantity,
              'unit_price': item.unitPrice,
              'subtotal': item.subtotal,
              'notes': item.notes,
              'printed_quantity': item.printedQuantity,
            };
          })
          .toList();

      // Phase 1 Atomic RPC: Save order header and all items in ONE database transaction
      await _supabase.rpc('save_order_transaction', params: {
        'p_order': orderData,
        'p_items': itemsToInsert,
      }).timeout(const Duration(seconds: 10));

      // If Dine In: explicitly update dining_tables to OCCUPIED in Supabase
      if (order.orderType == OrderType.dineIn && order.tableDisplay != null && order.tableDisplay!.isNotEmpty) {
        try {
          await _supabase
              .from('dining_tables')
              .update({'status': 'OCCUPIED'})
              .ilike('table_name', order.tableDisplay!)
              .timeout(const Duration(seconds: 3));
        } catch (_) {}
      }
    } catch (e) {
      final errStr = e.toString();
      if (errStr.contains('TABLE_ALREADY_OCCUPIED') ||
          errStr.contains('idx_unique_active_dine_in_table') ||
          errStr.contains('duplicate key value') ||
          errStr.contains('unique constraint') ||
          errStr.contains('table_status_enum') ||
          errStr.contains('42804')) {
        rethrow;
      }
      debugPrint('[PosProvider] Background sync order error: $e, enqueuing offline.');
      await _enqueueOrderSync(order);
    }
  }

  Future<void> _enqueueOrderSync(OrderModel order) async {
    final cutoff = computeBusinessDayCutoff(order.createdAt);
    final bizDateStr =
        '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';
    final nowIso = DateTime.now().toUtc().toIso8601String();

    final orderData = {
      'id': order.id,
      'order_number': order.orderNumber,
      'order_type': order.orderType.dbValue,
      'status': order.status,
      'business_date': bizDateStr,
      'table_display': order.tableDisplay,
      'customer_name': order.customerName,
      'customer_phone': order.customerPhone,
      'delivery_address': order.deliveryAddress,
      'delivery_notes': order.deliveryNotes,
      'subtotal': order.subtotal,
      'discount': order.discount,
      'tax': order.tax,
      'total_amount': order.totalAmount,
      'created_at': order.createdAt.toUtc().toIso8601String(),
      'updated_at': nowIso,
    };

    final itemsToInsert = order.items
        .map((item) {
          final pid = (item.productId != null &&
                  item.productId!.trim().isNotEmpty &&
                  !item.productId!.startsWith('CUSTOM'))
              ? item.productId!.trim()
              : null;
          final sid = (item.shopId.trim().isNotEmpty && item.shopId.length > 10)
              ? item.shopId.trim()
              : '11111111-1111-1111-1111-111111111101';
          return {
            'id': UuidUtil.newUuid(),
            'order_id': order.id,
            'shop_id': sid,
            'product_id': pid,
            'product_name': item.productName,
            'quantity': item.quantity,
            'unit_price': item.unitPrice,
            'subtotal': item.subtotal,
            'notes': item.notes,
            'printed_quantity': item.printedQuantity,
          };
        })
        .toList();

    await OfflineSyncService().enqueue('SAVE_ORDER', {
      'order': orderData,
      'items': itemsToInsert,
    });
  }
}
