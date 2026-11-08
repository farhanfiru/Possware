import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/services/local_storage_service.dart';
import '../core/services/offline_sync_service.dart';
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

  void notify() => notifyListeners();

  // Real-time and data states
  bool _isLoading = true;
  String? _errorMessage;
  bool _isProcessingBilling = false;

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
    final cutoff = computeBusinessDayCutoff();
    final Map<String, Bill> result = {};
    for (final b in _recentBills) {
      if (!b.createdAt.toLocal().isBefore(cutoff) || (b.remainingAmount > 0)) {
        result[b.id] = b;
      }
    }
    for (final b in LocalStorageService().getBills()) {
      if (!b.createdAt.toLocal().isBefore(cutoff) || (b.remainingAmount > 0)) {
        result.putIfAbsent(b.id, () => b);
      }
    }
    final list = result.values.toList();
    list.sort((a, b) => (b.printedAt ?? b.createdAt).compareTo(a.printedAt ?? a.createdAt));
    return list;
  }

  List<VoidRefundRequest> get pendingApprovals => _pendingApprovals;
  Bill? get activeBillForEdit => _activeBillForEdit;

  List<Bill> get unpaidBills {
    final Map<String, Bill> result = {};
    for (final b in _recentBills) {
      if (!b.isCancelled && !b.isRefunded && !b.isPaid && (b.isUnpaid || b.isPartiallyPaid || b.remainingAmount > 0)) {
        result[b.id] = b;
      }
    }
    for (final b in LocalStorageService().getBills()) {
      if (!b.isCancelled && !b.isRefunded && !b.isPaid && (b.isUnpaid || b.isPartiallyPaid || b.remainingAmount > 0)) {
        result.putIfAbsent(b.id, () => b);
      }
    }
    final list = result.values.toList();
    list.sort((a, b) => (b.printedAt ?? b.createdAt).compareTo(a.printedAt ?? a.createdAt));
    return list;
  }
  List<Bill> get paidBills => todayBills.where((b) => b.isPaid).toList();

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

  // Filtered Products for selected shop and category
  List<Product> get filteredProducts {
    if (_selectedShop == null) return [];
    return _allProducts.where((p) {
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
        .where((p) => p.shopId == _selectedShop!.id)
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
      _selectedTable = _tables.firstWhere((t) => t.isAvailable, orElse: () => _tables.first);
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
          .neq('is_active', false)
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
        _selectedTable = _tables.firstWhere(
          (t) => t.isAvailable,
          orElse: () => _tables.first,
        );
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
    final item = _cart[index];
    return item.quantity > item.minQuantity;
  }

  bool canRemoveItem(int index) {
    if (index < 0 || index >= _cart.length) return false;
    return _cart[index].minQuantity == 0;
  }

  void updateItemQuantity(int index, int delta) {
    if (index < 0 || index >= _cart.length) return;
    final item = _cart[index];

    // Enforce immutability: Cannot decrease below locked baseline
    if (delta < 0 && item.quantity <= item.minQuantity) {
      return;
    }

    final newQty = item.quantity + delta;

    if (newQty <= 0) {
      if (item.minQuantity > 0) return; // Cannot delete locked item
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

      final now = DateTime.now();
      final localOrder = OrderModel(
        id: orderId,
        orderNumber: orderNumber,
        orderType: _orderType,
        status: 'OPEN',
        customerName: customerNameController.text.trim().isEmpty ? null : customerNameController.text.trim(),
        customerPhone: customerPhoneController.text.trim().isEmpty ? null : customerPhoneController.text.trim(),
        deliveryAddress: deliveryAddressController.text.trim().isEmpty ? null : deliveryAddressController.text.trim(),
        deliveryNotes: effectiveNotes,
        subtotal: subtotal,
        discount: _discount,
        tax: _tax,
        parcelCharge: effectiveParcelCharge,
        totalAmount: totalAmount,
        createdAt: now,
        items: List.from(_cart),
        tableDisplay: _orderType == OrderType.dineIn ? _selectedTable?.tableName : null,
      );

      // 1. Save to in-memory active orders & local storage immediately (Zero lag!)
      _activeOrders.removeWhere((o) => o.id == orderId);
      _activeOrders.insert(0, localOrder);
      LocalStorageService().upsertOrder(localOrder);

      // Phase 5: Strictly commit the assigned sequence floor now that it is persisted locally
      if (isNewOrderNumber) {
        final parts = orderNumber.split('-');
        if (parts.length >= 2) {
          final seq = int.tryParse(parts[1]);
          if (seq != null) {
            await OfflineSyncService().commitBillSequence(seq);
          }
        }
      }

      // 2. Synchronize table occupancy in local system immediately!
      if (_orderType == OrderType.dineIn && _selectedTable != null) {
        syncTableOccupancyFromActiveOrders();
      }

      // 3. Reset cart and active order so POS terminal is instantly ready for next order
      if (resetCart) {
        _clearCartInternal();
        _currentActiveOrderId = null;
        _currentActiveOrderNumber = null;
        _currentActiveSessionId = null;
        _selectedTable = null;
      }

      _isLoading = false;
      _errorMessage = null;
      notifyListeners();

      // 4. Background remote sync to Supabase (zero waiting for staff)
      scheduleMicrotask(() async {
        await _syncOrderToRemote(localOrder);
      });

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

      // 2. Remove order from active orders and mark terminal so it is never re-imported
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

      // 3. Create or update cancelled bill so bill numbers are never skipped in Daily Sales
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

      _recentBills.removeWhere((b) => b.orderId == order.id || b.id == billId);
      _recentBills.insert(0, cancelledBill);

      _cloudBills.removeWhere((b) => b.orderId == order.id || b.id == billId);
      _cloudBills.insert(0, cancelledBill);

      await LocalStorageService().upsertBill(cancelledBill);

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

          await _syncBillToRemote(cancelledBill);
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
  Future<bool> closeOrder(OrderModel order) async {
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
        String bNum;
        if (order.orderNumber.trim().isNotEmpty) {
          bNum = Bill.formatBillNumber(order.orderNumber, order.createdAt);
        } else {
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

      // 1. Immediately update local in-memory & disk cache (Instant 0ms latency)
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

      _recentBills.removeWhere((b) => b.orderId == order.id || b.id == finalBill.id);
      _recentBills.insert(0, finalBill);
      _cloudBills.removeWhere((b) => b.orderId == order.id || b.id == finalBill.id);
      _cloudBills.insert(0, finalBill);
      await LocalStorageService().upsertBill(finalBill);

      // Immediately free table in memory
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

      // 2. Cloud Updates:
      // Always mark the order as COMPLETED and push the generated Bill to Supabase
      // so other terminals, Payments, and Daily Sales see it immediately!
      bool orderUpdateSucceeded = false;
      bool billSyncSucceeded = false;

      if (OfflineSyncService().isOnline && hasSupabaseClient) {
        try {
          await _supabase.from('orders').update({
            'status': 'COMPLETED',
            'completed_at': nowUtcStr,
          }).eq('id', order.id).timeout(const Duration(seconds: 4));
          orderUpdateSucceeded = true;
        } catch (_) {}

        try {
          await _syncBillToRemote(finalBill);
          billSyncSucceeded = true;
        } catch (_) {}
      }

      if (!orderUpdateSucceeded || !billSyncSucceeded) {
        await OfflineSyncService().enqueue('CLOSE_ORDER', {
          'order_id': order.id,
          'status': 'COMPLETED',
          'bill': finalBill.toJson(),
        });
      }

      // Delivery orders must sync full order so Delivery Boy app receives customer address & items
      if (order.orderType == OrderType.delivery) {
        if (OfflineSyncService().isOnline && hasSupabaseClient) {
          try {
            await _syncOrderToRemote(closedOrder);
          } catch (_) {}
        }
      } else {
        // For Dine-In / Walk-In / Parcel:
        // Free table in Supabase so other terminals see it available immediately
        if (OfflineSyncService().isOnline && hasSupabaseClient) {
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
      }

      await LocalStorageService().saveTables(_tables);
      _isLoading = false;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[PosProvider] closeOrder error: $e');
      return false;
    } finally {
      _closingOrderIds.remove(order.id);
    }
  }

  Future<void> _syncBillToRemote(Bill bill) async {
    try {
      if (!OfflineSyncService().isOnline || !hasSupabaseClient) return;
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

      await _supabase.from('bills').upsert({
        'id': bill.id,
        'bill_number': bill.billNumber,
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
        'created_at': bill.createdAt.toUtc().toIso8601String(),
        'printed_at': (bill.printedAt ?? bill.createdAt).toUtc().toIso8601String(),
      }, onConflict: 'id').timeout(const Duration(seconds: 4));

      if (bill.items.isNotEmpty) {
        // Clean up any previously inserted items for this bill before re-inserting, to prevent duplicate items
        try {
          await _supabase.from('bill_items').delete().eq('bill_id', bill.id).timeout(const Duration(seconds: 4));
        } catch (_) {}

        final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
        final bItemsData = bill.items.map((i) {
          final trimmedPid = i.productId?.trim();
          final pid = (trimmedPid != null &&
                  trimmedPid.isNotEmpty &&
                  !trimmedPid.startsWith('CUSTOM') &&
                  uuidRegex.hasMatch(trimmedPid))
              ? trimmedPid
              : null;
          final sid = (i.shopId.trim().isNotEmpty && i.shopId.length > 10)
              ? i.shopId.trim()
              : '11111111-1111-1111-1111-111111111101';
          return {
            'id': i.id,
            'bill_id': bill.id,
            'shop_id': sid,
            'product_id': pid,
            'product_name': i.productName,
            'quantity': i.quantity,
            'unit_price': i.unitPrice,
            'subtotal': i.subtotal,
          };
        }).toList();
        await _supabase.from('bill_items').upsert(bItemsData, onConflict: 'id').timeout(const Duration(seconds: 4));
      }

      if (bill.isPaid && bill.remainingAmount <= 0) {
        LocalStorageService().deleteBill(bill.id);
        if (bill.orderId.isNotEmpty) {
          LocalStorageService().deleteBill(bill.orderId);
        }
      } else {
        // Ensure unsettled bills are always preserved in local storage
        LocalStorageService().upsertBill(bill);
      }
    } catch (e) {
      debugPrint('[PosProvider] _syncBillToRemote error: $e');
    }
  }

  Future<void> _syncOrderToRemote(OrderModel order) async {
    try {
      // Phase 2: Check current local state at send time (not the stale snapshot when scheduled)
      // If the order has already been closed/completed or cancelled locally, do NOT push OPEN status!
      final isLocallyTerminal = LocalStorageService().closedOrCancelledOrderIds.contains(order.id) ||
          _recentBills.any((b) => b.orderId == order.id);

      final latestLocalOrder = _activeOrders.where((o) => o.id == order.id).firstOrNull ??
          LocalStorageService().getOrders().where((o) => o.id == order.id).firstOrNull;

      String effectiveStatus = order.status;
      if (isLocallyTerminal) {
        effectiveStatus = (latestLocalOrder?.status == 'CANCELLED') ? 'CANCELLED' : 'COMPLETED';
      } else if (latestLocalOrder != null) {
        effectiveStatus = latestLocalOrder.status;
      }

      if (!OfflineSyncService().isOnline || !hasSupabaseClient) {
        _enqueueOrderSync(order.copyWith(status: effectiveStatus));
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
      debugPrint('[PosProvider] Background sync order error: $e, enqueuing offline.');
      _enqueueOrderSync(order);
    }
  }

  void _enqueueOrderSync(OrderModel order) {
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
          };
        })
        .toList();

    OfflineSyncService().enqueue('SAVE_ORDER', {
      'order': orderData,
      'items': itemsToInsert,
    });
  }
}
